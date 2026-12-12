# Phase 5 Step 4 (Rust half): recordings the phone can trust

Implementation record, 2026-11-18. This follows the [Step 3 sync record](phase5-step3-implementation.md). It covers the Step 4 work that runs on Linux: everything Rust does with audio after a recorder produces it.

The iPhone recorder (microphone permission, the audio session, the encoder, calls and route changes) landed on 2026-12-10. It is described under [The Apple half](#the-apple-half-2026-12-10), with the gate split into Simulator and device checks.

## What this step adds

Before this step, the phone could mark "recording started" and "recording paused," but no audio existed anywhere. Now the Rust core can take ownership of audio files, check them, keep them in order, upload them when the connection allows, and delete them once the server has turned them into a transcript.

A segment is one stretch of recording for one patient, from a start tap to a pause, a patient switch, a consent change, or the end of the shift. A segment is cut into chunks of about 30–60 seconds. After this step:

- every chunk belongs to exactly one segment, and so to exactly one patient;
- chunks are numbered 0, 1, 2… with no gaps the server could stall on, and exactly one is marked final;
- nothing uploads until the segment has stopped and its start/stop events are on the server;
- a lost reply is retried with the same chunk identity, never a new one;
- after a crash, the recording is closed at the last moment the audio proves;
- the phone deletes its copy only after the server's assembled transcript arrives.

## The picture from the top

```mermaid
flowchart LR
    REC["Recorder (Swift on iPhone;<br/>a test recorder on Linux)"] -->|"writes name.partial,<br/>then renames"| DIR["Audio folder<br/>beside the SQLite file"]
    DIR -->|"scan: check, hash, number"| CORE["Rust core"]
    CORE --> LEDGER["Chunk ledger in SQLite<br/>IDs, times, SHA-256 — no audio, no URL"]
    LEDGER -->|"after the segment stops<br/>and its events are confirmed"| SYNC["Sync worker (Step 3)"]
    SYNC -->|"1 ask for upload URL"| API["API"]
    SYNC -->|"2 PUT bytes"| S3["Object storage"]
    SYNC -->|"3 complete"| API
    API --> Q["Queue"] --> W["Worker: transcribe,<br/>assemble, summarize"]
    W --> EVENTS["Server history:<br/>TranscriptReady"]
    EVENTS -->|"normal event sync"| CORE
    CORE -->|"transcript arrived"| DEL["Delete local files"]
```

## The hand-off: a folder, a name, a rename

We agreed that Swift records and encodes each chunk to a file and hands Rust only the finished chunk. The hand-off is the file itself; no audio or file path is passed as a function argument.

The core gives the recorder a folder when a segment starts: `<database file>.audio`, next to the SQLite file so it shares the same storage and file protection. The recorder writes each chunk under a temporary name ending in `.partial`. When the encoder has finished and flushed the file, the recorder renames it to:

```
<segment id>_<position>_<audio start ms>_<audio end ms>.<wav|m4a|ogg|mp3>
0198f1c0-…-7000_2_1763500120000_1763500150000.m4a
```

The rename is the moment of hand-off. The core then picks the file up the next time it scans: when Swift nudges it, after every pause or stop, and when the app opens.

Passing nothing across the bridge avoids a race. A chunk can finish at the same moment the clinician taps pause. If Swift had to call into Rust to deliver that chunk, the call would queue behind the pause, which is waiting for the recorder to stop. With a folder there is nothing to wait for: the recorder renames its last file before `stop()` returns, and the core scans right after.

The recorder must follow five rules. They are written into [audio.rs](../../crates/er-device/src/audio.rs):

1. A new segment ID for every start; never reuse one.
2. Positions start at 0, go up by one, and are renamed in that order.
3. Start and end times are the audio's own wall-clock capture times, not file times.
4. `stop()` returns only after every chunk, including the trailing partial one, is renamed into place.
5. Never touch a file after renaming it.

Rust decides which chunk is final; Swift does not. If the app is killed, Swift never gets the chance to say "this was the last one," so Rust has to be able to decide anyway. Doing it the same way every time keeps one rule.

## Follow one recording

Dr. Lee records Room 4 (ambient, consent granted), pauses, resumes, then switches to Hall 3 and dictates (solo):

| What happens | Files in the folder | Ledger |
|---|---|---|
| Start Room 4 at 10:01 | — | segment A1 begins |
| 10:02, 10:03 | `A1_0_…`, `A1_1_…` | two chunks, index 0 and 1, queued, not final |
| Pause at 10:03:20 | `A1_2_…` (flushed by stop) | index 2 added; A1 sealed; index 2 is final |
| Resume at 10:04 | — | new segment A2, indices restart at 0 |
| Switch to Hall 3 at 10:05 | `A2_0_…` | A2 sealed; index 0 is final |
| Solo dictation 10:06–10:07 | `B1_0_…`, `B1_1_…` | B1 sealed; index 1 is final |
| Next sync | (unchanged) | push the six start/stop events, then upload six chunks in order |
| Worker finishes | (unchanged) | server writes three TranscriptReady events |
| Next sync pulls them | folder empty | six chunks processed |

The end-to-end test runs exactly this sequence. The echo transcriber turns each WAV's payload back into words, so it can prove Room 4's first recording came back as `alpha / bravo / charlie` in that order.

## No chunk crosses a patient or a pause

A chunk is accepted only if it fits inside its segment:

- it starts no earlier than the segment's start, and ends no later than its stop (or now, while recording);
- it does not overlap the previous accepted chunk;
- it is at most five minutes long.

Control taps and the audio clock can disagree slightly, so each boundary allows two seconds of slack.

A file that arrives after its segment was sealed is refused as `late_chunk`. Nothing is appended to a closed segment. Switching patients, a consent change, and ending the shift all stop the segment the same way a pause does. A revocation therefore closes the recording at the revocation time, and later audio cannot be added to it.

The core also checks each file before taking ownership:

- it must be a real file, not a symlink;
- it must be non-empty and at most 16 MiB (the server's limit);
- it must be a structurally complete file of the type its extension claims.

The last check catches a mislabeled file, a truncated WAV, and an M4A whose index (`moov`) was never written. That last case is what a killed encoder usually leaves behind.

Refused files keep their reason in the ledger and stay on disk, so nothing disappears silently. Files the core does not recognize are left alone and counted: odd names, segments that never existed, and leftover `.partial` files.

While a segment is still recording, the core waits at a gap. If position 3 is renamed before position 2, nothing past 2 is taken until 2 arrives. Once the segment has stopped, a gap is permanent and is counted as a missing chunk.

## Uploading, and what is stored

Uploads use the Step 3 sync worker and its request budget. For each chunk the worker makes three calls:

1. **Upload URL:** ask the API for a 15-minute signed upload URL (`POST …/encounters/{segment}/audio`).
2. **Upload:** re-read the file, check that its length and SHA-256 still match what was checked at hand-off, and `PUT` it to object storage.
3. **Confirmation:** ask the API to verify the object and queue transcription (`POST /v1/audio/{chunk}/complete`).

The signed URL is a password for one upload, so it lives only inside that one network action and never reaches SQLite. The test reads the raw SQLite file and its write-ahead log to prove this.

Audio work for a patient starts only when two things are true:

- **The segment has stopped and been sealed.** Its final chunk is known.
- **The patient's queue of unsent events is empty.** The segment's start and stop events are already on the server. The server ignores a transcript for an encounter it has never heard of, so the order matters.

Chunks upload lowest index first, so the final chunk is always the last one sent.

## When a reply disappears

| What was lost | What the phone does next | Result on the server |
|---|---|---|
| The reply to the upload | The chunk still looks unsent, so it asks for a URL again (same chunk ID) and uploads again | Same row; the server's version binding keeps the first completed bytes |
| The reply to "complete" | Calls complete again with the same chunk ID | Same row; the worker ignores a duplicate job |
| The bytes never arrived (`409 chunk_not_uploaded`) or the row is missing (`404`) | Goes back to "upload" | One row |
| A permanent refusal for this chunk (other 400/409 codes) | Marks only that chunk refused, with the server's code | Other chunks and patients carry on |
| Offline, 401, 429, 5xx | Step 3's handling: refresh the token, back off, retry later | Nothing changes |

## After a crash

If the app dies mid-recording, Step 2 already reopened the patient as "interrupted." The question it left open was where the recording ended. Step 2 left that to the caller, with this note: "supplied by the Rust test harness now and the hardware manifest policy in Step 4."

The chunk files are that evidence. On reopen, the core collects every chunk renamed before the crash. `recover_interrupted(patient)` then closes the segment at the end of the last accepted chunk, or at the segment's start if there were none. It seals the segment with that chunk as final. A caller-supplied boundary earlier than that point is refused, because it would cut off audio the phone already holds. A leftover `.partial` file is counted and never uploaded.

## When the phone deletes audio

The server writes `TranscriptReady` for a segment only after every chunk of it has finished transcription. When that event arrives on the phone through normal sync, the chunks are marked processed and their files are deleted. The mark is saved first and the file deleted second, so a crash in between only leaves a file for the next pass to remove. This is the earliest moment the plan allows ("delete only after durable processing acknowledgment"). Step 9 can make retention longer; the rule lives in one function.

## A Step 3 bug the end-to-end test found

The first full run failed on the phone's second sync, after the worker had written its summary. The phone checks that each pulled event's server timestamp equals the time inside the event.

- **The cause:** The worker stamps its events with nanosecond times. Postgres keeps only microseconds, so the two differ by under a microsecond, and the phone rejected the page as corrupt.
- **The impact:** Every phone sync would have broken once the worker summarized anything. Step 3's tests never ran the worker.
- **The fix:** The phone now compares at microsecond precision and no coarser ([sync_core.rs](../../crates/er-device/src/sync_core.rs)). A unit test pins the boundary.

## The Apple half (2026-12-10)

The Rust half left the bridge unchanged. The Mac work added the bridge exports, the iPhone recorder, the record controls and hosted Simulator tests (T16–T18 in the [next-tasks plan](../planning/phase5/phase5-next-tasks.md)).

### The format (T16: implemented 2026-12-10; Zach chose the chunk length, and the codec awaits his confirmation)

| Choice | Decision | Why |
|---|---|---|
| Who encodes | Swift | The hand-off is a finished file; iOS ships the encoder |
| Format | AAC-LC, 16 kHz, mono, `.m4a` (`audio/mp4`) | Built into iOS, accepted by the API, no extra library. Opus in Ogg would need a statically linked encoder and muxer |
| Chunk length | 30 seconds | A kill loses at most the chunk being written. An hour is 120 chunks |
| Voice-activity detection | None in Phase 5 | Every second is kept, so no speech edge can be clipped. Silence costs upload and transcription time instead |
| Decoding check | A phone-encoded chunk through Deepgram (T19) | The local worker's echo transcriber and mock Deepgram can't prove a provider decodes iOS AAC |

[phase5.md D8](../planning/phase5/phase5.md#d8--real-audio-with-truthful-segment-boundaries) records the same decision.

### The bridge (interface version 4)

- **`CaptureAdapter`** is a UniFFI callback interface: `available()`, `start(patient_id, segment_id, solo, directory)` and `stop()`. Swift implements it.
  - `ErDevice.withRecorder(config:recorder:)` opens the core with it.
  - Without a recorder, recording stays unavailable, as before.
- **The recording commands:**
  - `start_capture`;
  - `pause(patient, at, reason)`, with a typed `PauseReason`: clinician, audio interrupted, audio route changed, media services reset, or recorder failed;
  - `collect_audio` (the nudge);
  - `audio_status` (counts only; the folder path never crosses the bridge);
  - `recover_interrupted`.
- **Unexpected callback errors.** An error Swift throws that isn't one of the declared kinds becomes `Internal`. Without that, UniFFI would panic on the core's thread and fault the device.
- **Production checks** still refuse the test recorder's `synthetic_wav` support in the shipped library.
- **Rust-side tests** ([capture_tests.rs](../../crates/er-ffi/src/capture_tests.rs)) drive a segment through the bridge and check two things: every stop path reaches the recorder with its own reason, and recorder refusals keep their type and record nothing.

### The recorder

```mermaid
flowchart LR
    MIC["MicrophoneInput<br/>(AVAudioEngine)"] --> REC
    SYN["SyntheticAudioInput<br/>(tone or on-device speech)"] --> REC
    REC["ChunkRecorder<br/>own serial queue"] -->|"AVAudioConverter<br/>to 16 kHz mono"| ENC["AAC-LC encoder<br/>(software)"]
    ENC -->|"name.partial"| FILE["close, fsync,<br/>rename (no overwrite)"]
    FILE --> DIR["Audio folder"]
    REC -.->|"chunk ready (nudge)"| CORE["Rust core"]
    REC -.->|"system stop"| SVC["Device service:<br/>pause with the reason"]
```

[ChunkRecorder.swift](../../ios/ErNoteKit/Sources/ErNoteKit/ChunkRecorder.swift) follows the five rules above.

**Threading.** Rust calls `available`, `start` and `stop` on its own command thread, while the Swift code that sent the command waits on the device service's queue. So the recorder:

- does everything on its own serial queue, at the same user-initiated QoS as Rust's thread (G3);
- bounds every wait: 10 seconds for a start, 15 for a stop. A start that finishes after Rust has given up is undone, so the microphone is never left on;
- refuses to be called on the main thread;
- answers `available()` from a cached value;
- never calls into the core while Rust waits. "Chunk ready" and "system stop" only schedule work.

**Times.**

- A chunk starts when its first buffer arrived, minus that buffer's length, and never before the previous chunk ended.
- It ends when its last buffer arrived.
- These are wall-clock capture times (rule 3), as close as the input's buffer size allows. The microphone tap asks for 4096-frame buffers, about 85 ms at 48 kHz.

**The encoder.**

- Apple's software AAC encoder keeps working in the background, even while another app holds the hardware codec.
- The file type is set explicitly, so the `.partial` name doesn't confuse it.
- An `.m4a` index is written only when the file closes. A kill therefore leaves an unplayable `.partial`, never a renamed file without its index.

**Stops the recorder didn't ask for.** Each of these ends the segment the same way:

- a call or another interruption beginning;
- a change of input device (not our own category change, and not an output-only change such as AirPods connecting for playback);
- an engine reconfiguration;
- a media-services reset;
- a write failure.

After any of them, the recorder renames the last chunk and reports the stop. The device service then pauses the patient at the end of the last audio, with the matching reason, but only if that segment is still the current one. The microphone is never restarted by itself (R3): the clinician resumes, and that starts a new segment.

**Permission and the audio session.**

- The app asks for microphone permission (`AVAudioApplication`) before it asks Rust to start, never from Rust's thread.
- The microphone input owns the session: the `.record` category, activated on start and released on stop.
- The app's Info.plist already declares the microphone purpose and the background audio mode.

**The app.**

- The Record page has Record/Resume, Pause and Recover. Its status line names the pause reason, such as "Stopped by a call or another app using the microphone".
- The header shows how many chunks are waiting to upload, waiting for a transcript, or need attention.
- Debug builds add a **Recording source** picker to the Development connection screen: the microphone, or synthetic speech. Synthetic speech is a fixed chest-pain dictation, rendered on the phone by `AVSpeechSynthesizer` and played through the real recorder at real-time pace.
- [ios-development.md](ios-development.md#step-4-recording) has the drill, including Deepgram.

## The Step 4 gate: Simulator and device

T18/G12 split the gate. The Simulator records from the Mac's microphone and can't reproduce calls, Bluetooth routes, locking or battery, so those checks need the phone.

Every **Passed** row was re-run from a clean tree at `5f53221` on 2026-12-11 (XCFramework manifest `source_dirty: false`), after the first clean pass at `96cb24b`. The details are under *Simulator evidence* in [ios-development.md](ios-development.md#simulator-evidence-xcode-272).

| Check | Where | Status (2026-12-10, updated 2026-12-11) |
|---|---|---|
| Chunks are 16 kHz mono AAC, ordered from 0, contiguous, playable, with the expected signal level | Simulator, hosted | **Passed** (`RecorderTests`) |
| No chunk crosses a pause, a resume, a patient switch or a consent revocation; each stop has its own reason | Simulator, hosted | **Passed** |
| Missing or declined consent can't start ambient capture and never reaches the input; solo works | Simulator, hosted (plus the Rust tests) | **Passed** |
| A system stop (simulated interruption) pauses with its reason; the input isn't restarted | Simulator, hosted | **Passed** |
| A slow recorder start is refused after its bound and released; the next start works | Simulator, hosted | **Passed** |
| The recorder refuses the main thread, a non-lowercase segment ID and a missing folder | Simulator, hosted | **Passed** |
| A kill mid-chunk: the store and folder copied while recording reopen as interrupted, and recovery collects every finished chunk, leaving only the `.partial` | Simulator, hosted | **Passed** |
| Synthetic speech reaches the chunks as audible audio | Simulator, hosted | **Passed** |
| Microphone permission paths and recording from the Mac's microphone | Simulator, after granting access | **Open: `MicrophoneInput` has not yet recorded anywhere.** On 2026-12-10, with only the iOS permission granted (`simctl`), CoreAudio aborted the test host inside `AVAudioEngine.inputNode` (`RPC timeout`) because Simulator lacks macOS microphone access. That grant needs Zach at the Mac. The test is now opt-in in the Simulator (`TEST_RUNNER_ER_MIC_TEST=1`) |
| Kill mid-chunk with `xcrun simctl terminate`, repeated, worst-case loss recorded | Simulator, `scripts/sim-kill-drill.py` (T19) | **Passed 2026-12-11** (twice, the second from the clean tree at `5f53221`): five real kills of the recording app per run, each relaunch checked and recovered. Worst loss 30.7 s with the shipped 30 s chunks, and 5.4 s with 5 s chunks: about one chunk, as designed. See [the kill drill](#the-kill-drill-2026-12-11) |
| Recording doesn't start on a nearly full phone, and says why | Simulator, hosted | **Passed 2026-12-11** (`testRecordingDoesNotStartOnANearlyFullPhone`) |
| Upload through the local HTTPS stack, then transcript, then local files deleted | Simulator, local stack | **Passed** with the worker's canned transcript (`testRecordedSpeechIsUploadedTranscribedAndReleased`): 8 s of synthetic speech in 5 s chunks, one assembled transcript, no audio left on the phone |
| A phone-encoded chunk transcribed by Deepgram | Local stack with `DEEPGRAM_API_KEY` (T19) | Open (Zach) |
| An hour-long recording, ordered and playable | Device | Open |
| Locking and backgrounding while recording | Device | Open |
| An incoming call; AirPods and other route changes; a media-services reset | Device | Open |
| Kills on the phone; protection class on chunk files (G1 recheck) | Device | Open. Since 2026-12-11 the device-only protection test records a synthetic tone first, so `check-device-apple.sh` checks a finished `.m4a` and a `.partial` as well |
| Thermal state and an untethered, screen-locked battery baseline | Device (T19) | Open (Zach) |

### The kill drill (2026-12-11)

`scripts/sim-kill-drill.py` ran on the iPhone 17 Simulator (iOS 27.2, Xcode 27.2). The first run used the XCFramework from `96cb24b` with the test code uncommitted. The second ran from a clean tree at `5f53221`. Each round:

- records a synthetic tone inside the app's own process;
- is ended with `xcrun simctl terminate` at a chosen point after a chunk boundary.

The next launch checks the files and recovers, then records again. The procedure is in [ios-development.md](ios-development.md#kill-drill-t19).

| Kill point after the last boundary | Chunk | Audio lost, first run | Audio lost, clean run at `5f53221` |
|---|---|---|---|
| 0.5 s (just after a chunk opens) | 5 s | 0.5–1.1 s | 0.5–0.9 s |
| 2.5 s (mid-chunk) | 5 s | 2.5–3.2 s | 2.5–3.1 s |
| 4.8 s (just before the boundary) | 5 s | 4.8–5.4 s | 0–0.6 s: the rename landed before the process died |
| 5.03 s (as the chunk is renamed) | 5 s | 0–1.0 s: the rename landed first | 0–0.6 s: likewise |
| 29.5 s (shipped length, just before the boundary) | 30 s | 29.5–30.5 s | 29.5–30.7 s |

The loss runs from the end of the last renamed chunk to the kill. The lower figure is when `terminate` was called, the upper when it returned, about 0.4–1.2 s later. Each kill left one or two finished chunks in its segment. In every round of both runs:

- every renamed chunk had its index and opened as AAC-LC, 16 kHz mono, as long as its name says;
- the only leftover was the one `.partial` at the next position, with no index;
- recovery accepted every finished chunk, none refused: 6 awaiting upload at the end of the first run, 7 at the end of the second;
- it counted each `.partial` as needing attention: 5 in each run.

The worst case is therefore the chunk length plus the time the kill takes. The phone kills remain open.

### Low storage and the privacy manifest (2026-12-11)

- **G5 found the manifest incomplete.** The Rust core imports Apple required-reason APIs: `stat`, `fstat`, `fstatat` and `lstat` (file timestamps), and `fstatfs` and `statfs` (disk space). The disk-space calls come from the bundled SQLite.
- **ErNoteKit now ships its own manifest** as a package resource, declaring `C617.1` and `E174.1`.
- **The disk-space reason is backed by real behavior.** Zach chose `E174.1` with a low-storage guard. `StorageCheck` refuses to start recording with less than 500 MB free, and the app says "iPhone storage is almost full…". 500 MB is Claude's default, for Zach to review; it is over 15 hours of audio at about 30 MB an hour.
- **The audit runs in two places:** `apple_bridge.py` against the Rust library, and `check-bridge-apple.sh` against the built app.
- The call sites and the audit are described in [ios-development.md](ios-development.md#privacy-manifests-g5).

**Measured size.** Apple's encoder at its default bitrate wrote about 42 KB per 5 seconds of synthetic speech, roughly 68 kbps. That makes a 30-second chunk about 250 KB and a recorded hour about 30 MB, well under the 16 MiB per-chunk limit. Setting the encoder to 32 kbps would roughly halve uploads; do that only if the Deepgram check and the battery run favor it.

### Known limits

- **A slow pause can lose the last chunk.**
  - The pause time is read just before the core handles the pause. The last chunk ends when the recorder actually stops.
  - If the core is busy for more than the two-second slack between those moments, the last chunk is refused as `outside_segment` and counted as needing attention.
  - It hasn't been seen in testing. The fix would be for the core to cap the boundary at the recorder's real stop time.
- **A resume followed at once by a pause** leaves a segment with no audio. It is counted, and still needs the server-side decision described below.
- **Leftover `.partial` files** from a kill are counted, kept and never uploaded, as before. Step 9's cleanup removes them. The kill drill left exactly one per kill.
- **Storage is checked only at the start.** A phone that fills up mid-recording still ends the segment as a write failure, which pauses the patient with "Stopped: a recording file couldn't be saved". A separate low-storage pause reason would need a bridge change.

## Files

| File | What it does |
|---|---|
| [er-device/src/audio.rs](../../crates/er-device/src/audio.rs) — new | The hand-off contract: file naming, size/length limits, container completeness checks. |
| [er-device/src/audio_core.rs](../../crates/er-device/src/audio_core.rs) — new | Scanning, checking and numbering chunks; sealing; crash-recovery boundary; deleting after transcripts; the audio status view. |
| [er-store/src/audio.rs](../../crates/er-store/src/audio.rs) — new | The chunk ledger: insert, seal, next work item, compare-and-set state changes, counts. |
| [er-store/src/db.rs](../../crates/er-store/src/db.rs) | SQLite schema version 3: the `device_audio_chunks` table. |
| [er-device/src/sync.rs](../../crates/er-device/src/sync.rs), [sync_core.rs](../../crates/er-device/src/sync_core.rs) | Upload and complete actions, refusal handling, scheduling after event delivery, and the timestamp fix. |
| [er-device/src/core.rs](../../crates/er-device/src/core.rs), [handle.rs](../../crates/er-device/src/handle.rs), [views.rs](../../crates/er-device/src/views.rs) | Audio folder, adapter signature, settle after stops and on open, evidence-checked recovery, test-only handle with a recorder, `AudioView`. |
| [ios/Config/Shared.xcconfig](../../ios/Config/Shared.xcconfig) | Simulator builds are Apple-silicon only, matching the XCFramework (Bridge Apple CI fix). |
| *Apple half (2026-12-10)* | |
| [er-ffi/src/device.rs](../../crates/er-ffi/src/device.rs), [lib.rs](../../crates/er-ffi/src/lib.rs) | `CaptureAdapter` callback interface, `with_recorder`, the recording commands, `PauseReason`, `AudioStatusDto`, interface version 4, unexpected callback errors as `Internal`. |
| [er-ffi/src/capture_tests.rs](../../crates/er-ffi/src/capture_tests.rs) — new | The bridge driven by a Rust recorder: stop reasons, typed refusals, version 4. |
| [er-device/src/core.rs](../../crates/er-device/src/core.rs), [handle.rs](../../crates/er-device/src/handle.rs) | Opening with a platform recorder is no longer test-only. |
| [scripts/apple_bridge.py](../../scripts/apple_bridge.py) | The production library check also refuses test capture support. |
| [ErNoteKit/…/ChunkRecorder.swift](../../ios/ErNoteKit/Sources/ErNoteKit/ChunkRecorder.swift) — new | The recorder: queue, bounded waits, conversion, AAC chunks, the rename hand-off, system stops. |
| [AudioInput.swift](../../ios/ErNoteKit/Sources/ErNoteKit/AudioInput.swift), [MicrophoneInput.swift](../../ios/ErNoteKit/Sources/ErNoteKit/MicrophoneInput.swift), [SyntheticAudioInput.swift](../../ios/ErNoteKit/Sources/ErNoteKit/SyntheticAudioInput.swift) — new | The input seam; the microphone and its audio session and notifications; the synthetic tone and on-device speech. |
| [DeviceService.swift](../../ios/ErNoteKit/Sources/ErNoteKit/DeviceService.swift), [RustDeviceService.swift](../../ios/ErNoteKit/Sources/ErNoteKit/RustDeviceService.swift) | Record, pause and recover; system stops become typed pauses; recorder and audio status in the snapshot. |
| [ios/ErNote/](../../ios/ErNote/) `ErNoteApp`, `WorkspaceModel`, `WorkspaceView`, `DevelopmentConnectionView` | The real recorder in the app; record controls; the Debug recording-source picker. |
| [ios/ErNoteTests/RecorderTests.swift](../../ios/ErNoteTests/RecorderTests.swift) — new | Hosted Simulator tests that drive the real recorder through the core. |
| *Kill drill, low storage and the privacy manifest (2026-12-11)* | |
| [scripts/sim-kill-drill.py](../../scripts/sim-kill-drill.py) — new | Ends the recording app with `simctl terminate` at chosen points in a chunk, checks what each kill left, and records the loss. |
| [RecorderTests.swift](../../ios/ErNoteTests/RecorderTests.swift) | `testKillDrill`, which the script drives, and the low-storage refusal test. |
| [WorkspaceModelTests.swift](../../ios/ErNoteTests/WorkspaceModelTests.swift) | The device-only protection test records first, so chunk files are checked too (G1 recheck). |
| [StorageCheck.swift](../../ios/ErNoteKit/Sources/ErNoteKit/StorageCheck.swift) — new, [ChunkRecorder.swift](../../ios/ErNoteKit/Sources/ErNoteKit/ChunkRecorder.swift), [RustDeviceService.swift](../../ios/ErNoteKit/Sources/ErNoteKit/RustDeviceService.swift), [DeviceService.swift](../../ios/ErNoteKit/Sources/ErNoteKit/DeviceService.swift), [WorkspaceModel.swift](../../ios/ErNote/WorkspaceModel.swift) | The free-space floor, checked before every start; `DeviceServiceError.storageLow` and its message. |
| [ErNoteKit PrivacyInfo.xcprivacy](../../ios/ErNoteKit/Sources/ErNoteKit/PrivacyInfo.xcprivacy) — new, [Package.swift](../../ios/ErNoteKit/Package.swift) | ErNoteKit's privacy manifest (file timestamp `C617.1`, disk space `E174.1`), shipped as a package resource. |
| [scripts/apple_bridge.py](../../scripts/apple_bridge.py), [test_apple_bridge.py](../../scripts/test_apple_bridge.py), [check-bridge-apple.sh](../../scripts/check-bridge-apple.sh) | The required-reason symbol audit (G5): the Rust library in the XCFramework build, and the built Release app in the Apple check. |

## Tests: what was actually exercised

- **[Store tests](../../crates/er-store/src/audio_tests.rs)** (3 new): uniqueness per file, position and index; exactly one final chunk at the highest index; no upload work for an unsealed segment; compare-and-set state changes; a rejected chunk keeps its index.
- **[Device tests](../../crates/er-device/src/audio_tests.rs)** (7 new, plus 2 in `audio.rs` and 1 for the timestamp fix). They use a recorder that writes real files with the `.partial`-then-rename pattern:
  - pause seals three ordered chunks, and resume starts again at index 0;
  - an hour of 60 one-minute chunks, renamed out of order, comes out contiguous with one final chunk;
  - patient switch, late file, before-start and after-pause files are all refused correctly;
  - mislabeled, empty, symlinked and over-long files are refused, and unknown files are left alone;
  - consent revocation seals at the revocation, blocks ambient restart, and still allows solo;
  - a crash mid-recording recovers at the last chunk;
  - files are deleted only after the transcript arrives.
- **[Real-pipeline tests](../../crates/er-server/tests/device_audio_gate.rs)** (2 new). They run against PostgreSQL, RustFS, ElasticMQ and the real worker with the echo transcriber:
  - the Room 4 / Hall 3 sequence above: server rows per encounter, no presigned URL in SQLite, correct assembled transcripts, files deleted on the phone;
  - lost upload reply, lost completion reply and missing object, each retried without a new chunk identity, with the original audio preserved.

| Check | Result on Linux |
|---|---|
| `er-store` unit tests | 12 pass (3 new) |
| `er-device` unit tests | 27 pass (10 new) |
| New real-pipeline tests | 2 pass |
| Step 3 real-server sync tests | 7 pass |
| `cargo fmt --check`, `cargo clippy --workspace --all-targets -D warnings` | Pass |
| `scripts/check-device-deps.sh` | Pass (both Apple target graphs) |
| `scripts/check-bridge-linux.sh` | Pass; generated bindings unchanged |
| `scripts/ci-services.sh` (full workspace on disposable services) | See the hand-off note |
| Xcode, simulator, physical iPhone | Not run here. The Simulator results for the Apple half are in [the Step 4 gate](#the-step-4-gate-simulator-and-device) and in [ios-development.md](ios-development.md#simulator-evidence-xcode-272) |

## Tradeoffs and open items

- **Uploads wait for a pause.** Step 3 deliberately blocks sync while recording. A long recording therefore uploads after it stops. An hour of one-minute chunks is about 120 API calls, which takes a few minutes under the 30-per-minute upload quota. Uploading during a recording would need that block relaxed for audio-only work.
- **A segment with no usable audio never gets a transcript.** For example, the microphone produced nothing, or every file was refused. The server only writes `TranscriptReady` when a final chunk exists, and the note cannot reach review while an encounter has no transcript. The audio view counts these segments. **Decision needed:** how such a segment should be closed. One option is a server-side "no audio captured" marker; uploading generated silence would be the other, but it fabricates audio.
- **A chunk refused after acceptance stalls its segment on the server.** Assembly waits for every index. The phone keeps the gap visible, but the server has no "this chunk is lost" call to let assembly continue with a gap marker. That is a small server addition worth making before real use.
- **Retention is minimal.** Phone audio is deleted at the earliest allowed point. Refused, unrecognized and leftover partial files stay on disk for Step 9's cleanup policy.
- **Hashing happens on the command thread.** It is fine for 30–60 second chunks (well under 2 MB). Much larger chunks would delay taps while a file is hashed.
- **Chunk status polling is unused.** The arrival of `TranscriptReady` already says every chunk of the segment finished, at no extra request cost. A per-chunk progress display would need polling.
