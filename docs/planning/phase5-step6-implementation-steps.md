# Phase 5 Step 6 — Apple Watch controls, Live Activity and watch microphone

Implementation guide for [Phase 5 Step 6](phase5/phase5.md#step-6--watch-and-lock-screen-interactions).
Baseline `c99947b`, 2026-12-31. **Planned. No Step 6 acceptance claimed.**

**6A must ship.** The clinician can see the roster and control the iPhone recorder from
the watch. The phone decides what changed. Only a matching acknowledgment earns a success
haptic. A locked iPhone shows limited, fresh recorder status.

**6B must be evaluated.** Prove or defer recording on the watch itself. Keep this work out of
the 6A release path. A documented deferral with hardware evidence is a valid outcome.

## How to run one task

Start at **S0**. For a later task, read the [shared contract](#shared-contract), the selected section and
its prerequisite records. Follow [Phase 5 D7](phase5/phase5.md#d7--watch-controls-first-microphone-capture-gets-a-separate-gate)
and D8–D11 if an older mockup or plan disagrees. Use **synthetic data and speech only**.

| Task | Depends on | Output | Where |
|---|---|---|---|
| [S0](#s0--define-the-control-cases-and-record-open-decisions) | Step 5 capture paths | Test cases, policy defaults and evidence sheet | Repo |
| [S1](#s1--build-the-shared-swift-protocol-and-state-reducer) | S0 | Small Swift message types and deterministic tests | Mac |
| [S2](#s2--guard-recorder-mutations-on-the-rust-owner-thread) | S0 | Conditional recorder operations on the Rust owner thread | Rust |
| [S3](#s3--expose-the-guarded-operation-to-the-phone) | S1, S2 | Typed phone bridge and service adapter | Rust + Mac |
| [S4](#s4--serialize-phone-decisions-and-reconcile-uncertain-replies) | S3 | Phone coordinator, authorization and duplicate handling | Mac |
| [S5](#s5--connect-watch-and-phone-with-watchconnectivity) | S4 | Immediate commands and state refresh over WatchConnectivity | Mac |
| [S6](#s6--deliver-the-watch-roster-and-recorder-controls) | S1 for previews, S5 for wiring | Watch roster, controls and acknowledgment feedback | Mac |
| [S7](#s7--show-truthful-recorder-status-on-the-locked-iphone) | S1, S4 | Live Activity and locked display | Mac |
| [S8](#s8--exercise-the-complete-6a-failure-matrix) | S5–S7 | Fault tests and installation checklist | Rust + Mac |
| [S9](#s9--prove-6a-on-paired-hardware) | S8 | **6A paired-device evidence** | Physical pair |
| [S10](#s10--prototype-short-watch-recordings-and-durable-transfer) | S0, S1, S5 | Isolated watch recording and file transfer prototype | Mac |
| [S11](#s11--validate-watch-files-and-import-once-on-the-phone) | S10, S3 | Validated, repeatable phone import in the prototype | Rust + Mac |
| [S12](#s12--record-the-6b-ship-or-defer-decision) | S10–S11 or measured platform blocker | **6B feasibility report and decision** | Physical pair |

Follow the [Phase 5 execution order](phase5/phase5.md#2-dependencies-and-execution-order).
The Step 7 phone generation loop comes before 6A integration in the roadmap. Contract tests
and previews can use the existing Step 5 phone workflows. No AWS deployment, new server
polling, EMR integration or real provider key is needed. Keep progressing on phone work
when paired devices are unavailable.

**Agent handoff.** Take one task at a time. Check `git status --short` and re-read the
named files at the current HEAD. Preserve unrelated edits. New names below are proposals.
Run the relevant [checks](#verification-commands) and report changed paths, test results,
skips, limitations and the next runnable ID. For partial work record the blocker and next
test under a progress note. Only after the task passes, append a heading of the form
`## Implementation record — S0` with the actual ID and evidence. The runner counts that
heading as complete.

For a fresh agent session, replace the ID in this prompt.

> Implement only S2 in `docs/planning/phase5-step6-implementation-steps.md`. Read the
> shared contract and prerequisite records first. Use synthetic data. Run the relevant
> verification commands. Report evidence, remaining blockers and the next runnable task.

This file lives directly under `docs/planning/` for [guide discovery](../../scripts/substep_crew_lib/guides.py).
Preview a single task from the repo root without starting an implementation run.

```bash
python3 scripts/substep_crew.py --phase 5 --step 6 --substep S0 --dry-run
```

The [runner](../substep-crew-code-tour.md) passes one numbered section to the agent.
Its automatic checks omit Xcode. Use a Mac with command access for bindings, Swift builds
and tests. A dry run, a clean diff or a Simulator build cannot close a physical gate.

## Shared contract

### Where to start reading

| Existing source | Consequence for Step 6 |
|---|---|
| [Xcode project](../../ios/ErNote.xcodeproj/project.pbxproj), [shared settings](../../ios/Config/Shared.xcconfig) | `ErNote` already embeds `ErNoteWatch` and `ErNoteWidget`. Keep the configured iOS 17 and watchOS 10 deployment targets unless separately changed. Verify Joey's actual hardware and OS. |
| [Watch app](../../ios/ErNoteWatch/ErNoteWatchApp.swift), [widget](../../ios/ErNoteWidget/ErNoteWidget.swift) | Replace the watch placeholder. Keep the existing static widget kind when adding the Live Activity. Both targets must stay free of `ErNoteKit`, UniFFI and Rust. |
| [Phone app](../../ios/ErNote/App/ErNoteApp.swift), [workspace](../../ios/ErNote/State/WorkspaceModel.swift), [preflight](../../ios/ErNote/State/RecordCheck.swift) | Use the one open phone service. Viewing a chart is independent of selection. Selection can stop another patient. A failed start can leave the destination selected. |
| [Swift adapter](../../ios/ErNoteKit/Sources/ErNoteKit/RustDeviceService.swift), [recorder](../../ios/ErNoteKit/Sources/ErNoteKit/ChunkRecorder.swift) | Keep blocking work on `RustSession`'s queue. `readSnapshot` reads every chart. Keep it off the reply path. Preserve the existing listener and recorder callbacks. |
| [Device views](../../crates/er-device/src/views.rs), [core](../../crates/er-device/src/core.rs), [owner thread](../../crates/er-device/src/handle.rs) | The device revision covers more than recording. Consent has a revision. Recording has a segment ID, with no dedicated revision today. A stale check in Swift alone races queued changes. |
| [Step 5 capture](phase5/phase5-step5-implementation-steps.md#substep-55--capture-consent-and-recovery), [Step 4 file contract](../ops/phase5-step4-implementation.md#the-hand-off-a-folder-a-name-a-rename) | Keep phone eligibility, truthful stop boundaries, final chunk handling and crash recovery. Resume creates a new segment on the same visit. |

### Actions and observable results

| Watch action | Phone behavior | Success requires |
|---|---|---|
| Browse, refresh, open a row | Read only | No selection, start, stop or success haptic |
| Select only | Validate destination and expected source, stop any named live segment, select destination | Destination selected, no live segment |
| Start | Require the selected visit, its explicit mode, eligibility and no active source | A newly committed segment with the phone recorder active for that ID |
| Pause / Stop | Close exactly the targeted live segment, flush and release the mic | Committed stop for that segment. Both use today's clinician pause semantics and keep the visit open |
| Resume | Recheck paused visit, mode, phase, permission and consent | Different segment ID, chunk index zero, same visit |
| Switch and record | Explicitly name source and destination. Preflight destination before stopping source, then recheck before start | Old segment closed, destination selected and recording in the requested mode |

**Defaults to validate in S0.** Offer separate Select only and Switch and record actions.
No automatic continuation on a row tap. Make Stop explicitly end the segment, never the
visit or shift. Keep consent and mode changes on the phone. Show the existing Solo dictation
choice when set and direct the clinician to the phone to change it. Never fall back to
solo automatically. Unknown, declined and revoked block ambient recording. Preserve immediate
stop on revocation even if storage fails. Do not restart on reconnect, unlock or launch.

### Message contract proposed for version 1

Use bounded, versioned data with fixed enums and opaque references. In the current device
model a patient record belongs to a shift visit. Resolve a visit by local shift ID plus
patient UUID, with a separate segment ID per encounter. Do not invent a server visit ID.
A phone-issued opaque handle can represent that pair on the wire. Never target a list index,
a room string or whichever chart happens to be open.

| Message | Minimum content |
|---|---|
| State | Protocol version, phone session ID, increasing publication sequence, observed time and expiry, shift reference, recording revision, selected visit, active visit/segment or explicit none, recorder status and source. Authorized rows add visit handle, short unique alias, mode, consent revision and eligibility or fixed reason. |
| Command | Version, session and shift, stable command UUID, action, target visit, expected selection and active visit/segment including explicit none, expected recording revision, target mode and consent revision, tap time and bounded expiry. |
| Reply | Version, session, command UUID, outcome, fixed reason if needed, resulting authoritative state or explicit unavailable. Distinguish applied, refused, stale, busy, partial and uncertain. |
| Refresh | Read-only request for current state, optionally querying an unresolved command UUID. A state update alone never acknowledges a tap. |

Keep ordering, authorization and liveness separate. A newer publication can have the same
recording revision. Reject a stale revision even if the patient has switched away and back.
Reject expired or implausibly future commands, cap validity on the phone and recheck after
queueing. Use the phone's execution time and actual audio boundaries. A watch timestamp
cannot move recorded bytes. Define and test named limits for message size, freshness,
clock skew, reply timeout and liveness. Record initial values as tunable choices.

**Privacy boundary.** On an authorized watch prefer stable, shift-local aliases the clinician
can match on the phone. Use a separate lock-screen payload with recorder status, freshness
and at most an approved nonidentifying alias. Default to status only when access is unknown
or locked. No raw labels, complaints, chart text, transcript, prompts, credentials or database
paths in messages, URLs, analytics, logs or test evidence. Keep the clinical database out of
App Groups. No direct API, provider or cloud session on the watch. An unknown or locked
app authorization state denies remote mutations. Continue to handle local safety stops.

## S0 — Define the control cases and record open decisions

**Input** — Shared contract above, [Step 5 switch tests](../../ios/ErNoteTests/SwitchPatientTests.swift)
and [Apple setup](../ops/ios-development.md). Repo work only.

1. Create `docs/ops/phase5-step6-implementation.md` with separate rows for code, Simulator,
   physical 6A, physical 6B and deferred Step 9/10 checks. Start untested rows as pending.
2. Define repeatable cases with two synthetic visits A and B. A has granted ambient consent.
   B starts declined, then uses explicitly chosen Solo dictation. Include B with granted
   ambient consent, a signed visit, no shift and a recovered interrupted segment.
3. Record the proposed action meanings, alias mapping, visibility while locked, app-lock
   authority, allowed actions per lock state and timeout choices. Distinguish a locked
   screen during an ongoing recording from an app authorization lock. If Step 5.9 or 9
   has no usable authority yet, use injected states in tests and deny unavailable access
   in production. Leave product decisions open for Zach and Joey where needed.
4. List the available physical pair and the actual support pair still to verify. Define
   the 6B trial duration, comparison recording and battery/quality criteria before trials.
   Limit the spike to short scripted recordings and one paired transfer path. If a device
   limitation rules out safe capture, record the reproduction in S12 and skip dependent
   integration work with that reason.

**Done when** each action has a starting state, expected phone selection and segment,
watch feedback and prohibited side effects. Include the partial switch example in S4.
Unknown hardware or policy stays explicit and does not prevent S1 or S2.

## S1 — Build the shared Swift protocol and state reducer

**Requires S0.** Read the shared contract. Own the proposed `ios/ErNoteCompanion` Swift
package, its tests, Xcode package references and build wiring.

1. Create a Foundation-only target for the control messages and a pure watch state reducer.
   Share the smaller ActivityKit attributes separately between phone and widget. Keep
   hardware frameworks, transport delegates, design and the phone service outside the codec.
2. Link only the needed products to each target. Add the package to the isolated project
   copy in `scripts/check-bridge-apple.sh` and its tests to `scripts/check-apple-shell.sh`.
   Use explicit source membership for new watch and widget files.
3. Inject clocks and a transport fake. Test round trips, malformed IDs, oversized inputs,
   unknown versions/actions, stale sequence numbers and session changes. Test that a late
   reply cannot roll back newer state or trigger a second haptic.

**Done when** the package tests run without a paired device, the phone and watch build
against the same types and the lock-screen encoding test rejects any roster or chart field.
Run the Mac checks below for changed targets.

## S2 — Guard recorder mutations on the Rust owner thread

**Requires S0.** Read the shared action table. Own `crates/er-device/src/{core,views,tests}.rs`
and focused modules as needed. Preserve the existing phone entry points.

1. Add a minimal control read model and one guarded operation executed as a single owner
   command. Validate before the first side effect. Include active shift membership, target,
   explicit expected selection and live segment, mode, consent revision and control revision.
   Check the phone-bounded deadline on dequeue and before a destination start. Reject
   pending-stop, interrupted or conflicting work where the existing core requires it.
2. Start with the device revision as a conservative expected recording revision **plus**
   explicit field checks. Measure unnecessary refusals under sync. If needed, introduce a
   narrower revision with tests for every change, including phone-originated operations,
   recovery and switching away and back. Never use note version alone.
3. Factor the existing start guards so a switch can test destination eligibility before
   changing selection. `ambient_eligible` and `solo_eligible` already require selection and an
   idle mic. Reuse `select_patient`, `start_capture` and `pause` semantics. Preserve the
   phase guard, including valid Finalizing re-evaluation and blocked PendingSignOff/Signed.
4. Return the outcome and resulting small view. A switch has multiple durable boundaries.
   If a later write or start fails, preserve what committed and report it. No rollback by
   restarting audio. Leave pending-stop retry and interrupted recovery available on phone.

**Done when** Rust tests prove an outdated request cannot stop a newer segment on the
same patient, a refused destination leaves A recording, a late start failure leaves A
stopped, and a valid resume produces one new segment. Include a phone mutation queued
ahead of a watch command, revocation, a failed save and reopen. Run the Rust checks.

## S3 — Expose the guarded operation to the phone

**Requires S1 and S2.** Own [the FFI](../../crates/er-ffi/src/device.rs), its capture tests,
`ios/ErNoteKit/Sources/ErNoteKit/` and hosted bridge tests. Read the shared message contract.

1. Export typed, flat request, view and outcome records through `ErDevice`. Keep the
   conditional check and mutation in **one** owner call. Map errors to fixed codes. No raw
   event injection, arbitrary stop strings or new watch binary dependency.
2. Bump the current device interface version (7 at this baseline), update version assertions
   in `capture_tests.rs` and `BridgeSmokeTests.swift`, regenerate production bindings with
   `bash scripts/generate-swift-bindings.sh --write` and check the generated diff.
3. Adapt `DeviceService` and `RustDeviceService` or a narrow companion interface. Use the
   existing serial session off MainActor. Map the core's consent revision and segment directly.
   Swift's current `PatientView` drops the revision. Avoid reading every note for each tap.
   The unavailable service refuses and synthetic fixtures stay Debug-only.
4. Share phone microphone and storage checks. A remote start requires permission already
   granted and a usable route. `MicrophoneInput.prepare()` can prompt, so handle an
   undetermined permission on the phone before accepting a remote start. Never require
   permission or free space to release the mic.

**Done when** Rust and hosted tests exercise the generated bridge with the real local
core and synthetic recorder, including stale, partial and unavailable outcomes. Run both
bridge checks below. Verify a cold service cannot open another clinical store for a tap.

## S4 — Serialize phone decisions and reconcile uncertain replies

**Requires S3.** Read the shared contract. Own the phone coordinator in `ios/ErNote/App/`,
its integration with `WorkspaceModel` and hosted tests. Use the same service as phone UI.

1. Issue a fresh session ID on launch and rotate it on scope, shift, authorization or
   pairing invalidation. Bind it to the actual phone session. Invalidate old handles,
   pending work and visible roster. Require an authorized refresh to establish a new session.
2. Validate session, version, size, action and deadline. Reserve the command ID **before**
   any asynchronous preparation. For an identical in-flight request join or return busy.
   For a completed duplicate return its original outcome with current state separately.
   Refuse a reused ID with different fields. Keep entries through command expiry, bound the
   cache and refuse overload. Reject pre-relaunch sessions even if the cache is empty.
3. Admit one remote mutation at a time. Recheck authority and expiry after every suspension
   and at dispatch. Ensure the guarded core operation checks expiry when dequeued. Fence
   scope teardown against late work. Keep local stop and revocation responsive. Never wait
   for the network, a full roster reload or the watch before stopping the microphone.
4. Publish the resulting state to both surfaces. Reconcile with actual recorder activity
   for the same segment. On a lost reply, offer read-only refresh. Never automatically
   resubmit a mutation with a fresh ID. Expired or superseded outcomes get no haptic.

**Required example.** A is live on segment a1. B is eligible. Switch and record commits
the stop and selection, then the microphone fails. Report “A stopped. B selected. Recording
didn’t start.” Repeating the same command must leave B silent. If B was already ineligible
at preflight, A must still be live.

**Done when** hosted tests cover both branches, concurrent duplicates, a lost reply after
commit, a delayed pause after A resumes on a2, lock during preflight, and sign-out or
relaunch with old commands. Assert segment and event counts alongside visible state.

## S5 — Connect watch and phone with WatchConnectivity

**Requires S4.** Own phone and watch session adapters and their fake-transport tests.
Read the shared contract and Apple's [transfer guide](https://developer.apple.com/documentation/watchconnectivity/transferring-data-with-watch-connectivity).

1. Configure and retain one [WCSession](https://developer.apple.com/documentation/watchconnectivity/wcsession)
   delegate per process. Handle activation, reachability changes, phone deactivation,
   pairing changes and reactivation. Route callbacks to the coordinator without blocking
   delegate queues. Complete each reply handler once, including on decode failure.
2. Use reachable `sendMessage` with reply and error handlers for explicit controls and
   fresh reads. Never use queued user info, files or application context for recorder
   **commands**. If unreachable before sending, fail visibly without a queued action.
   If delivery is uncertain after sending, show “Check iPhone” and reconcile by reading.
3. Use replaceable `updateApplicationContext` for minimal, expiring status or invalidation
   hints. Fetch the authorized roster live. Keep aliases in memory, clear them on lock,
   expiry or session loss and reject late updates from old sessions. Coalesce changes
   after phone actions, interruptions, recovery and consent edits. Refresh on watch wake.
4. Test phone wake with the actual service lifecycle. Reachability does not establish
   permission to start a microphone in the background. Test [continued recording](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/record)
   separately from a new background start. If the OS refuses, say “Open
   iPhone” and require a new action. Record restrictions by OS in S9.

**Done when** fake sessions can lose, duplicate, reorder and delay messages without a
second mutation, wrong acknowledgment or stale roster resurrection. Verify the phone
still works without a paired watch and with internet unavailable. Run Mac checks.

## S6 — Deliver the watch roster and recorder controls

**Requires S1 for previews and S5 for live behavior.** Own `ios/ErNoteWatch/`, shared
strings and watch presentation tests. Read the shared action table and [product guidance](../../PRODUCT.md).

1. Replace the placeholder with a stable ordered list, selected and recording indicators,
   active mode, consent eligibility and a focused control view. Match approved aliases
   on the phone. Handle missing and duplicate room labels without exposing free text.
   Freeze row identity under a tap. Opening a row changes nothing on the phone.
2. Provide Start, Pause, Resume, Stop, Select only and Switch and record. Label the source
   that will stop and the destination mode. Show refusal reasons, including consent,
   microphone, signed note, interrupted recovery and unfinished stop. Route corrective
   actions to the phone. Never grant consent on the watch.
3. Render disconnected, stale, pending, confirmed, refused, partial and uncertain states.
   Preserve the last confirmed state with its age while waiting. Disable conflicting taps.
   Play a success haptic once only for a matching, current, applied reply whose result
   satisfies the action table. Never vibrate success on transport receipt or a timer.
4. Reuse `ErNoteDesign` tokens and strings where watch-safe. Provide VoiceOver action and
   outcome labels, large text, Reduce Motion and text or symbol cues independent of color.
   Hide identifying information when inactive and in system previews.

**Done when** reducer and presentation tests cover every action, zero/one/many visits,
reordered rows, same-patient new segment, expired data and every failure state. Check the
smallest supported watch layout with large text. Verify Debug and Release watch builds.
Leave perceived haptic and wrist-down behavior to S9.

## S7 — Show truthful recorder status on the locked iPhone

**Requires S1 and S4.** Own `ios/ErNote/Info.plist`, the phone ActivityKit controller,
`ios/ErNoteWidget/`, shared activity attributes and tests. Read the shared privacy boundary.

1. Enable `NSSupportsLiveActivities` on the phone. Use a widget bundle containing the
   static widget and `ActivityConfiguration`. Provide lock-screen and Dynamic Island
   presentations, including compact and minimal variants. Use a separate allowlisted
   payload. Opening the app routes through authorization and never performs a mutation.
2. Drive one activity from confirmed phone capture. Check authorization, handle dismissal
   and reconcile existing activities at launch. Use a supported foreground
   [Activity request](https://developer.apple.com/documentation/activitykit/activity).
   Background updates to an existing activity and starting a new one are different cases.
   Surface unavailable status without changing recorder behavior. Test both cases.
3. Use fresh, segment-matched input frames for liveness, including silence. A moving clock,
   an old core flag or the amplitude of speech cannot prove capture. Track a last-confirmed
   time, coalesce updates and set [staleDate](https://developer.apple.com/documentation/activitykit/activitycontent/staledate)
   on every live update. On expiry show “Status unknown · Check iPhone” and remove the live
   indicator and running timer. Never extend freshness using a timer alone.
4. Publish stopping, paused, interrupted or recovery status promptly. End or replace
   obsolete content on stop, switch, revocation, shift end or scope loss. Prevent updates
   for A from repainting B. A killed process may never send an end update, so test the
   system's [stale presentation](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)
   and cleanup on next launch. Keep patient references out of all persisted attributes.

**Done when** clock-driven tests cover silent frames, frozen input, delayed updates, kill,
disabled activities and relaunch. Inspect rendered variants and serialized fields with
synthetic sentinel strings. Verify the widget builds without Rust. S9 proves locked behavior.

## S8 — Exercise the complete 6A failure matrix

**Requires S5–S7.** Own integration tests in `ios/ErNoteTests/`, relevant UI tests and
the S0 evidence sheet. Drive a fake paired transport through the real coordinator, local
core and `SyntheticAudioInput`. Extend the existing `RecorderTests`, `RecordCheckTests` and
`SwitchPatientTests` where practical.

| Inject | Assert on both surfaces and after reopening the core |
|---|---|
| A ambient → pause → B declined → B solo → switch back → resume A | No ambient bytes for B, no capture while waiting, distinct ordered segments, correct consent revisions and one final chunk per nonempty segment |
| Lost reply, duplicate in flight, retry after commit, old session after kill | At most one effect per command, no automatic restart or false success |
| A → B → A before delayed pause or switch, clock skew, queued expiry | No stop of the newer A segment, no backdating, no selection change |
| Revoke while live, permission denied, full disk, failed stop, failed destination start | Mic released on revoke, truthful pending or partial state, recoverable audio |
| Interruption, route change, media reset, phone kill | Stale or stopped indication, evidence-based recovery, explicit resume only |
| Lock, sign-out, new scope, shift end, watch replacement | No old roster, stale access, accepted old commands or leaked activity content |
| Phone offline with watch reachable, then reconnect | Local controls still work. Existing sync drains once per segment, with no watch-created server traffic |

Run the [local recording drill](../ops/ios-development.md#the-recording-drill-upload-transcript-release)
with synthetic speech and mock providers for the last row. Check chunk order and patient
binding through transcript delivery. Keep a separate checklist for real paired tests.

**Done when** the matrix links to executable tests or explicitly identified hardware rows,
the Rust and Mac checks pass, Release excludes fixtures and watch-mic prototype code, and
the physical drill can be repeated from the recorded build and setup. Keep 6A open.

## S9 — Prove 6A on paired hardware

**Requires S8 and a signed, installed physical pair.** Zach or the device operator runs
the drill. The agent prepares measurement hooks and records the results in the S0 sheet.
Use synthetic cases. Separate test hardware from Joey's actual models and OS versions.

1. Record commit, build configuration, phone and watch model/OS, permission state,
   connection conditions and trial mix. Verify a real microphone start from the watch,
   pause, resume, stop, select and switch. Compare foreground, background and locked
   behavior. Record any unavailable action and fallback. Do not count a refusal as success.
2. Measure **at least 30 reachable control trials** across those actions. Use one
   monotonic watch clock from tap to the matching success haptic invocation. Verify
   actual haptic delivery on wrist and distinguish the software timestamp from perceived
   feedback. Record every attempt, including drops, timeouts and missing haptics.
   Collect at least 30 acknowledged samples. Report failures separately and investigate
   them before sign-off. Do not filter slow successes or replace failed runs silently.
3. Sort durations in milliseconds. Nearest-rank p95 is sample `ceil(0.95 × n)`, counting
   from one (29th for 30). **Pass only below 1,000 ms.** Report count, p50, p95, maximum
   and failures by action and phone state. For the gate, include all eligible reachable
   trials in `n` and rank missing acknowledgments last as misses. If the p95 position is
   a miss, the gate fails. Keep deliberate fault injections separate.
4. Break the link before and after a tap. Replay duplicates and delayed commands across
   a local switch, pause/resume, revoke and relaunch. Inspect the phone timeline and
   chunk attribution. No silent change of patient or unexpected recording is acceptable.
5. Start on phone, lock while recording and verify continued audio and a fresh Live
   Activity. Interrupt, stall updates and kill the app. Observe visible staleness by the
   recorded deadline, redaction, cleanup and no automatic restart. Verify app-lock behavior
   separately. Exercise large text, VoiceOver and wrist-down return.

**Done when** the [6A gate](phase5/phase5.md#step-6--watch-and-lock-screen-interactions)
has traceable physical results for latency, control safety and locked liveness. Preserve
misses with a reproduction and next test. Without a pair report **pending hardware**.
Carry device coverage gaps into Steps 9–10 and record which quick-switch surface Joey used.

## S10 — Prototype short watch recordings and durable transfer

**Requires S0, S1 and S5.** Start the separate 6B feasibility track. Own isolated watch
capture, prototype configuration and transfer tests. Read [D7](phase5/phase5.md#d7--watch-controls-first-microphone-capture-gets-a-separate-gate).
Keep the prototype opt-in, excluded from shipping builds and independent of 6A.

1. Use native watch audio and an explicit permission prompt in the prototype. Start
   only with fresh phone authorization for the bound visit, source, mode and consent
   revision. Reserve one source at a time and fence competing phone starts, including
   after relaunch. Require a confirmed stop before handoff.
   Refuse offline starts. Stop on interruption, revoke, loss of authority or expiry.
   Reconnection may transfer sealed files but must never restart capture.
2. Test short synthetic ambient and solo segments. Write protected temporary files,
   seal them atomically and persist a recoverable manifest. Include schema version,
   stable segment and chunk IDs, index, final marker, source device reference, visit
   and scope binding, mode, consent revision, actual capture times, format, byte count
   and checksum. Keep partial files separate. Handle storage pressure and reboot.
3. Transfer sealed files using `WCSession.transferFile`. Reconcile outstanding transfers
   on restart. Retry with the same identities after disconnect or lost receipt. A transport
   completion does not authorize deletion. Retain the protected copy until the phone
   confirms durable receipt and retention policy allows removal.

**Done when** automated tests exercise the manifest lifecycle, duplicate callbacks,
loss of authorization, restart and handoff refusal. Document the physical scenarios for
S12. No direct cloud sync, Rust on watch, always-on capture or room detection.

## S11 — Validate watch files and import once on the phone

**Requires S10 and S3.** Own the prototype phone receiver, guarded import in
`er-device`, storage changes in `er-store` if needed, FFI and tests. Read the
[Step 4 handoff](../ops/phase5-step4-implementation.md#the-hand-off-a-folder-a-name-a-rename)
and [capture audit](../../crates/er-api/src/capture_audit.rs). The existing audit accepts
`watch` as a source. Today's `start_capture` opens phone hardware and stamps `phone`.

1. Move the [received temporary file](https://developer.apple.com/documentation/watchconnectivity/wcsessionfile/fileurl)
   to a protected, backup-excluded inbox under a phone-generated name before the delegate
   returns. Validate manifest bounds, checksum, format, chunk continuity, actual times,
   authorized source interval, patient, consent history, phase and scope before import.
   Quarantine conflicts for review. Never assign a late file to the current selection.
2. Import through a dedicated validated operation with stable IDs and source `watch`.
   Reuse event, audit, sealing, upload and transcript handling. Never simulate a live phone
   start or accept arbitrary events from Swift. Journal file and ledger changes so a crash
   between them can be reconciled. Identical retries return the existing receipt. Refuse
   conflicting bytes or attribution under the same identity.
3. Acknowledge only after durable validated storage and recoverable ledger state. Bind
   the receipt to the exact IDs and checksum. Test lost receipts and replay. Preserve
   [phone retention](../ops/phase5-step4-implementation.md#when-the-phone-deletes-audio)
   through downloaded transcript and any stricter Step 9 policy.

**Done when** synthetic imports survive crashes before and after acknowledgment, retries
produce one attributed encounter and upload sequence, and corrupt, overlapping, wrong-scope,
stale-consent and signed-target inputs cannot alter a note. Run Rust, bridge and local drill
checks. Keep integration isolated until S12.

## S12 — Record the 6B ship or defer decision

**Requires the S10–S11 prototype and physical pair, or a reproducible hardware limitation
that prevents further testing.** Use the S0 comparison criteria. Record each observation
in the Step 6 operations record. Missing access alone leaves this task pending.

| Trial | Evidence to retain |
|---|---|
| Matched short ambient and solo scripts on watch and phone | Models, OS, duration, placement, missing words, audible gaps, intelligibility and file playability |
| Wrist down, background, interruption, revoke and handoff both directions | Real stop times, gaps or overlap, resumed IDs, visible state and permission behavior |
| Disconnect after sealing, reconnect, duplicate file, lost receipt, restart either device | Counts sent, imported and acknowledged, checksum agreement, time to receipt and correct visit on phone |
| Repeated capture and transfer versus phone-only baseline | Duration, battery before/after on both devices, thermal state and workload |
| Protection and deletion | Locked access, backup exclusion, recovery from partial writes, retained failed work and cleanup after authorized receipt |

Use [paired hardware for file reception](https://developer.apple.com/documentation/watchconnectivity/wcsessiondelegate/session%28_%3Adidreceive%3A%29).
Keep raw audio and identifying data out of the record.

**Done when** the report links measured results, limitations and the decision owner.
**Defer** if a required behavior fails or cannot be supported. Record the blocker, follow-up
and retest criteria. Keep 6A enabled independently. **Ship** only after explicit opt-in,
acceptable quality and battery on supported hardware, reliable deduplicated import, consent,
source exclusion, protection and full retention tests. Re-run 6A with the extension enabled
and add watch files and handoff to the Step 9 soak and Step 10 synthetic rehearsal.
Update the [parent plan](phase5/phase5.md#step-6--watch-and-lock-screen-interactions)
with the two independent outcomes. Leave all unverified gates open.

## Verification commands

Run from the repository root. Use the smallest relevant check while editing, then the
matching gate for the finished task. Record the exact command and any skipped cases.

**Rust and generated interface**

```bash
cargo test --locked -p er-device -p er-ffi --no-default-features
cargo test --locked -p er-store
bash scripts/check-bridge-linux.sh
```

**Apple Silicon Mac** — follow [toolchain setup](../ops/ios-development.md#project-wiring-and-mac-checks)
for `DEVELOPER_DIR`, `EXPECTED_XCODE_VERSION`, `EXPECTED_XCODE_BUILD` and
`IOS_SIMULATOR_UDID`. The shell check builds the framework and all three targets in
Debug and Release, then runs hosted and UI tests. The bridge check also exercises Release,
privacy checks and the isolated panic build. Run them serially.

```bash
bash scripts/check-design-literals.sh
bash scripts/check-apple-shell.sh
bash scripts/check-bridge-apple.sh
```

**Physical pair** — use [signed device setup](../ops/ios-development.md#one-time-setup)
and record S9 and S12 separately. Do not commit local signing overrides, device identifiers
or test audio. Suggested per-trial fields follow.

```text
build | device models + OS | action | phone state | reachability | expected effect
observed effect | reply outcome | haptic observed | elapsed ms | pass/fail | evidence
```

## Implementation records

Append completed task records below. Keep physical results in the operations record and
link to them here. Code completion alone leaves both hardware gates pending.
