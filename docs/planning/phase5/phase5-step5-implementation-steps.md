# Phase 5 Step 5 — SwiftUI workflows: implementation steps

*Written 2026-12-10 against commit `a4d6b08` (clean tree). Companion to
[phase5.md](phase5.md) Step 5, [phase5-next-tasks.md](phase5-next-tasks.md) and the
[Mac gaps plan](phase5-mac-gaps-steps1-4.md).*

Step 5 replaces today's single-`Form` shell with the screens Dr. Joey will use on a shift.
This document breaks Step 5 into **eleven substeps (5.0–5.10)**. Each substep is a list of small
tasks with an owner and a "done when".

The order and grouping were chosen through three lenses, in this priority:

1. **Function.** What each screen is for, what it leads to, and the routes a clinician takes
   from the top of a shift to the bottom.
2. **Reuse.** Screens that are built from the same parts are grouped in the same substep, so a
   part is built once, with every variant it will need, instead of being rebuilt per screen.
3. **Design.** Colors, type, spacing and motion are defined once as named values, and every
   later substep only uses those names. The mockup look is a starting point, not a commitment.

**Owners** follow `phase5-next-tasks.md`: *Claude* = can be done in the repository now.
*Zach* = needs hardware, accounts, a decision or a sign-off. *Both* = Zach decides or runs it;
Claude drafts or implements.

## Summary

- The mockups hold about fifty artboards in eleven groups. They collapse into **about a dozen
  screens and eight sheets**, because most artboards are the same screen in a different state
  (empty, processing, offline, signed).
- The repeated visual elements collapse into **about two dozen components** in three layers.
  One banner component replaces roughly fourteen mockup elements; one patient row replaces four.
- Build order: decisions → design foundation → app shell → shift board → patient workspace →
  capture and consent → chart data → note, review, sign and export → preferences and derived
  documents → sign-in → accessibility, tests and the gate.
- Seven decisions are Zach's ([Decisions](#decisions-to-settle-substep-50)). Each has a
  recommended default, so work is not blocked while they are open. One of them (editing
  generated text before signing) needs server work and should be decided first.
- Three findings change the plan, not just the look:
  1. **Opening a patient must not switch the microphone.** Today a tap on a patient calls
     `selectPatient`, and in the core that stops any running recording. Looking at room 4's note
     while recording room 7 has to be possible ([Viewing is not selecting](#viewing-is-not-selecting)).
  2. **Generated text cannot be edited in a way that reaches the export.** The only editor
     saves a separate scratch draft. No event records a clinician's correction to the HPI or MDM
     ([UI-5](#decisions-to-settle-substep-50)).
  3. **The Step 5 gate needs one piece of Step 7A.** "Simulator lifecycle without CLI
     intervention" includes generating an MDM, and the phone has no command to request one yet
     ([Order and dependencies](#order-and-dependencies)).

## Words used in this document

| Word | Plain meaning |
|---|---|
| Token | A named design value, such as "the color for live recording" or "the gap between cards". Screens use the name, never the raw value, so the look can change in one place. |
| Primitive | A small general-purpose part with no clinical meaning: a button, a card, a banner. |
| Clinical component | A part that shows one clinical thing: a patient row, a phase badge, a note section. |
| Scaffold | The fixed frame of a screen or sheet: title at the top, content in the middle, actions pinned at the bottom. |
| Sheet | A panel that slides up over the current screen for one short job, then goes away. |
| Fixture | Synthetic, in-memory data used to draw a screen before the real feature exists. Debug builds only. |
| Read model | Data the Rust core hands to Swift for display. Reading it changes nothing. |
| Capability | A yes/no fact about this build, such as "can request an MDM". Screens ask it instead of pretending. |
| Active patient | The patient the core has selected. Only this patient can be recorded. |
| Viewed patient | The patient whose workspace is on screen. May differ from the active patient. |

## Starting point

### What the app is today

- `ios/ErNote/WorkspaceView.swift` is one `Form`: status text, shift controls, a patient list, and
  a `PatientWorkspace` with a Record / Note / Chart picker. `NoteEditor.swift` edits a scratch
  draft. `PreferencesView.swift` lists and edits templates and saved prompts.
  `DevelopmentConnectionView.swift` is the Debug-only server and token screen.
- `WorkspaceModel` publishes one `DeviceSnapshot` and one shared `commandError` string.
- The Rust core is real: shifts, patients, consent, capture mode, recording through
  `ChunkRecorder`, chart context, objective data, definitions, sync and the audio ledger
  (bridge interface version 4).
- Tests are app-hosted unit tests (`ErNoteTests`, scheme `ErNoteSmoke`). **There is no UI test
  target**, and the Step 5 gate requires XCUITest.
- `project.pbxproj` is hand-written, one line per object with sequential identifiers. Every new
  Swift file needs three hand edits. Step 5 adds dozens of files, so this is addressed first
  (task 5.2.1).
- There are no shared colors, fonts or styles. The app's display name and navigation title still
  say "ER Note"; the product name is E-mDm.

### What the core already offers that no screen uses

These bridge calls exist and are tested in Rust. Step 5 only has to add them to the Swift
`DeviceService` protocol and call them.

| Bridge call | Screen that needs it | Substep |
|---|---|---|
| `recordMedication`, `recordDiagnosis`, `recordDataReviewed` | Add clinical information | 5.6 |
| `setDisposition` | Disposition picker | 5.6 |
| `reviewReady`, `sign`, `exportNote` | Review, sign, export | 5.7 |
| `syncConflicts`, `discardSyncConflict` | Conflict review (Step 3 left this screen to Step 5) | 5.7 |
| `definitionVersions`, `duplicateDefinition`, `restoreDefinition` | Template and prompt editor | 5.8 |
| `PatientDto.phase`, `NoteDto.dataReviewed`, `NoteDto.objectiveItems`, `NoteDto.encounterCount` | Dropped by `readSnapshot` today; needed by the board and workspace | 5.2 |

### What the screens need that the core does not expose yet

All of these are **read-only additions**: no new commands, no new events, no server change. Do
them as one batch so the bindings are regenerated and the XCFramework rebuilt once (task 5.2.2,
bridge interface version 5). If a field turns out to be costly, drop the screen element rather
than estimate the value in Swift.

| Addition | Source in the core | Used by |
|---|---|---|
| Patient created time and last-activity time | `PatientRecord.created_at`, latest event | Board meta line ("2 enc · 1h 26m") |
| Encounter list per patient: number, mode, start, stop, and where its audio is (recorded, uploaded, transcribed, failed), transcript ready, summarized | `Visit.segments`, the chunk ledger, the note's encounters | Overview list, encounter detail, pipeline meter, board status line |
| Note sections with version, generated time and source encounters | `PatientNote.section_history` (`NoteSectionVersion`) | "v4 · from encounters 1–2" under each section |
| Result flag (normal, abnormal, critical) and value/unit split | `ClinicalResult` | Chart data rows |
| Disposition kind, separate from its formatted text | `PatientNote.disposition` | Disposition row and tile |
| Time of the last successful sync | sync bookkeeping | Offline banner |

### Features that stay on fixtures until a later step

The screens are built in Step 5. They show real data when the named contract lands. Until then
they are driven by the Debug fixture service, and Release builds show a plain "not available in
this build" state. This is acceptance item 2 in `phase5.md`: fixture capabilities must never
look like connected production features.

| Feature | Real contract arrives in | Step 5 delivers |
|---|---|---|
| Request an MDM and watch the job | Step 7A (existing server endpoint; needs a device command) | Button, job states, failure state |
| "New results since this draft", candidate MDM, accept or keep | Step 7B | Banner, change feed, compare screen |
| Run a saved prompt, derived documents | Step 7B | Prompt picker, document reader, separate export |
| Late results for a signed note | Step 7B | Locked state and message |
| Editing a generated section | New contract, see UI-5 | Editor screen behind a capability |
| Unassigned or wrong-patient audio | Step 8 | A reserved "unassigned" variant on the encounter row |
| App lock and privacy cover | Step 9 | One root-level hook where the cover will go |
| Watch, Live Activity, lock screen | Step 6 | Shared tokens and display components the watch can import |

## What the mockups show

### Index of the mockup files

Folder: `ui-mockups/E-mDm-ui-design-system/Zamos_E-mDm_Screens_Design_Examples/`. The file names
are timestamps, so this table records what each one contains. `…10-14-51` is short for
`Screenshot from 2026-10-10 10-14-51.png`.

| File | Group | Artboards |
|---|---|---|
| `shift_board_2.png`, `shift_timeline.png` | 01 Shift board | Roster with live strip and filter chips; "last touched" timeline variant |
| `…10-14-51`, `…10-15-28`, `…10-15-40` | 01 Shift board | 1d empty; 1e processing (pipeline meter); 1f server unreachable |
| `patient_board.png`, `…10-15-55` | 02 Workspace | 2a Overview as "catch me up" (banner, change feed) |
| `note.png`, `…10-16-01` | 02 Workspace | 2b Overview with action dock |
| `…10-16-09`, `…10-16-13`, `…10-16-19` | 02 Workspace | 2c Chart data tab; 2d Note tab, draft not reviewed; 2e empty, registered |
| `…10-16-28`, `…10-16-32`, `…10-16-39` | 02 Workspace | 2f MDM running; 2g viewing one patient while recording another; 2h session expired |
| `…10-17-01` | 03 Add patient | 3a form; 3b creating; 3c server refused |
| `…10-17-08` | 04 Recording | 4a live; 4b just stopped; 4c microphone denied; 4d interrupted and relaunched; 4e upload failed, gap visible |
| `…10-17-24` | 05 Switch patient | 5a while recording; 5b idle; 5c only one patient |
| `…10-17-43` | 06 Chart data entry | 6a category picker; 6b lab; 6c medication; 6d reviewed data; 6e empty; 6f rejected, note signed |
| `…10-17-57` | 07 MDM from chart | 7a paste inputs; 7b PHI gate; 7c generating; 7d failed; 7e empty |
| `…10-18-19` | 08 Note review | 8a section cards; 8b inline provenance; 8c editing a section; 8d new result mid-review; 8e nothing to review |
| `…10-18-25` | 09 Sign and export | 9a sign confirmation; 9b signed; 9c export preview; 9d copied; 9e sign refused offline |
| `…10-18-32` | 10 End shift | 10a work outstanding; 10b all clear; 10c cannot verify offline |
| `…10-18-39` | 11 Journeys | Journey A (record, switch, return, generate, review, export); Journey B (paste chart) |
| `…10-17-35` | — | A 41-pixel icon scrap; ignore |

The sibling folder `Zamos-E-mDm-Design System/` holds the tokens (`tokens/*.css`), React
components (`components/`), and an earlier, simpler phone and watch kit (`ui_kits/`).

### Where the mockups no longer match the product

The mockups were drawn in October, before the device core existed. These points are stale and
must not be copied.

| Mockup says | Reality now | Effect on Step 5 |
|---|---|---|
| Registration is server-first and cannot happen offline (3b, 3c, 1f) | `add_patient` is local and durable; sync registers the patient later | 3b and 3c are not built. Add patient is instant. |
| "Durable device queueing is not implemented" (1f, 10c) | The outbox is durable (Step 3) | The offline banner states queued counts as facts, with no warning about loss. |
| Signing needs the server (9e) | `sign` is a local event that queues like any other | 9e is not built as drawn. The sign sheet shows "signed on this phone, not yet confirmed by the server" instead. |
| Capture mode "Dictation" | Presented as **Solo dictation** | Wording everywhere. |
| "Stop encounter 3", "Record again" | Pause ends a segment; Resume starts a new one on the same visit (`phase5.md` decision D11) | Buttons are **Record**, **Pause**, **Resume**. |
| Settings: "On-device transcription only" | Hard rule: no on-device speech-to-text | Remove. |
| Product name "Zamos" | **E-mDm** | Wording, display name, navigation title. |
| Short hex IDs, event counts, phase arrows, error type names on screen | Engineering annotations | Not shown to the clinician (see UI-7). |
| Lab sheet with reference low/high (6b) | `ObjectiveInput.lab` carries name, value, unit and an abnormal flag only | Build the four fields that exist. |

### Missing from the mockups

These are required by `phase5.md` and have no artboard. They are designed in the substep named.

| Missing | Why it matters | Substep |
|---|---|---|
| **Consent per visit**, and decline → solo dictation | Acceptance item 4; California all-party consent; XCUITest gate item | 5.5 |
| Pause reasons, and paused versus interrupted | Truthful recorder state (R3) | 5.5 |
| Templates and saved prompts | Joey's feedback item 3; XCUITest gate item | 5.8 |
| Derived documents (admission message, discharge instructions) | Must never replace the note; XCUITest gate item | 5.8 |
| Sign-in and account scope | `phase5.md` decision D9 | 5.9 |
| Sync conflict review | Left to Step 5 by the Step 3 record | 5.7 |
| Chart context categories beyond labs, imaging, vitals, medications (history, treatments) with source and freshness | Joey's feedback item 1; acceptance item 6 | 5.6 |
| The Debug mode label | "Show the mode in development builds" (`phase5.md` §2) | 5.2 |

## Function: screens and paths

### The map

Think of the app as a building. The shift board is the lobby. Each patient has a room with
three desks: Overview, Chart data and Note. Sheets are clipboards you pick up, fill in and put
back without leaving the room.

```mermaid
flowchart TD
  L[Launch gate<br/>storage check, sign-in or development mode] --> B[Shift board]

  B -->|Add patient| AP([Add patient sheet])
  AP -->|Create only| B
  AP -->|Create and record| CG
  B -->|tap a patient| W[Patient workspace<br/>Overview / Chart data / Note]
  B -->|live strip, or Switch| SW([Switch patient sheet])
  B -->|End shift| ES[End-shift closeout]
  B -->|gear| ST[Settings]
  B -->|status pill| SY[Sync and activity]

  W -->|Record or Resume| CG{Consent and<br/>microphone check}
  CG -->|unknown, declined, revoked| CS([Consent sheet])
  CS --> CG
  CG -->|granted, or solo dictation| R[Record screen]
  R -->|Pause| ED[Encounter detail<br/>pipeline, recovery, gap]
  R -->|Switch patient| SW
  SW -->|Select only| W
  SW -->|Switch and record| CG
  ED --> W

  W -->|Add data| AD([Add clinical information sheet])
  AD --> W
  W -->|Generate MDM| W
  W -->|Review draft| RV[Review note]
  RV -->|Edit a section| SE[Section editor]
  RV -->|Sign| SG([Sign sheet])
  SG --> DOC[Signed note and export]
  DOC -->|Run a saved prompt| DD[Derived document]
  ES -->|Sign now| RV

  ST --> TP[Templates and saved prompts]
  ST --> AC[Account]
  SY --> CF[Conflict review]
```

### Screens and sheets

| Screen or sheet | Purpose | Leads to | Mockup states folded in |
|---|---|---|---|
| Launch gate | Storage check; sign-in (Release) or development mode (Debug) | Shift board | 2h |
| Shift board | The roster; who is active; what needs attention; sync state | Everything | 1a, 1d, 1e, 1f, "Notes" tab |
| Add patient (sheet) | Chief complaint and room label | Board, or straight into recording | 3a |
| Switch patient (sheet) | Change the active patient, with or without recording | Workspace or record | 5a, 5b, 5c |
| End-shift closeout | What is unsigned or still processing before leaving | Review, or board with no shift | 10a, 10b, 10c |
| Patient workspace | One patient: header, three tabs, action dock | Record, add data, review | 2a–2g, 6e, 8e |
| Consent (sheet) | Record this visit's ambient consent, or choose solo | Record | none |
| Record screen | Live capture: who, how long, which mode | Encounter detail, switch | 4a, 4c |
| Encounter detail | What happened to one recording: saved, uploaded, transcribed, recovered, gap | Workspace, resume | 4b, 4d, 4e |
| Add clinical information (sheet) | Category picker, then one form per category | Workspace | 6a–6d, 6f |
| Review note | Read each section with its sources; mark ready | Section editor, sign | 8a, 8b, 8d |
| Section editor | Correct generated text (see UI-5) | Review | 8c |
| Sign (sheet) | Name what is being signed and what locks | Signed note | 9a |
| Signed note and export | Locked note, plain-text preview, copy and share | Board, derived document | 9b, 9c, 9d |
| Derived document | A separate generated document; never the note | Export | none |
| Settings | Account, sync, templates and prompts, about, Debug tools | Sub-screens | kit Settings |
| Templates and saved prompts | List, edit, versions, default | — | none |
| Sync and activity | Queued counts, last sync, audio waiting, conflicts | Conflict review | "Activity" tab |

### Paths from top to bottom

Each path is also an end-to-end test. The five marked **gate** are the XCUITest cases the Step 5
gate names.

| Path | Route |
|---|---|
| A. Ambient with consent | Board → add patient → consent granted → record → pause → add data and disposition → generate MDM → review → sign → export → end shift |
| B. Consent declined → solo (**gate**) | … → consent declined → ambient unavailable, reason shown → choose solo dictation → record |
| C. Pause, switch, return (**gate**) | Record patient 1 → switch and record patient 2 → pause → return to patient 1 → resume (a new encounter on the same note) |
| D. No recording at all | Add patient → add results, medications, diagnosis, disposition → generate MDM → review → sign. Principle 5: value must not depend on recording. |
| E. New result after the draft (**gate**: result review) | Result arrives → "new since this draft" → compare → accept or keep → review → sign |
| F. Template persistence (**gate**) | Settings → edit a section template → quit → relaunch → the saved version is still the default |
| G. Separate artifact (**gate**) | Note → run "Discharge instructions" → derived document → export it → the note is unchanged |
| H. Interruption | Phone call or app kill while recording → paused with the reason, or a recovery card on relaunch → recover → explicit resume |
| I. Offline | Server unreachable → banner with queued counts → local work continues → MDM waits |
| J. End shift with work outstanding | End shift → closeout lists unsigned notes → sign now, or end anyway |

### One primary action per moment

The action dock at the bottom of the workspace shows one primary action. It is decided by a
single pure function of note phase, recorder state, consent and capabilities (task 5.4.1). The
rules below come from the core's own guards (`capture_phase`, `review_ready`, `sign`), so the
dock never offers something the core would refuse.

| Note phase | Recorder | Primary action | Other actions |
|---|---|---|---|
| Registered | Ready | Record | Add data |
| Encountering | Recording | Pause | Switch patient |
| Idle | Paused or ready | Generate MDM, once there is something to generate from | Resume, Add data |
| Finalizing | — | Review draft | Resume (re-evaluation is allowed), Add data |
| Pending sign-off | — | Sign | Add data. Record is unavailable in this phase, and says why. |
| Signed | — | Copy note | Share, Run a saved prompt |
| any | Interrupted | Recover recording | — |

When ambient consent is not granted, **Record** stays visible, is disabled, and sits beside the
reason and a one-tap "Use solo dictation".

### Viewing is not selecting

In the core, `start_capture` only works for the selected patient, and `select_patient` stops any
running recording with the reason `patient_switch`. Today the shell calls `selectPatient` on
every tap, so opening another patient's note silently ends the current recording.

Step 5 separates the two:

- **Tapping a patient opens their workspace and selects nothing.** Reading and adding chart data
  already take an explicit patient ID.
- **Recording is the only thing that selects.** "Record" on a patient who is not active means
  "switch and record": select, re-check consent for *that* patient, then start.
- While the viewed patient is not the one being recorded, a **mismatch banner** sits at the top
  (mockup 2g): "Recording RM 7. You are reading RM 4." with **Pause RM 7** and
  **Switch recording to RM 4**.
- The **live strip** under the navigation bar always names the recorded patient, on every screen.

This is principle 2 in `PRODUCT.md`: every second of audio belongs to the right patient.

## Reuse: the component set

### Three layers

```text
Tokens       named colors, type roles, spacing, radii, motion, symbols
   ▼
Primitives   button, card, badge, banner, fact list, scaffolds, action dock, form kit …
   ▼
Clinical     phase badge, patient row, consent control, recorder view, pipeline meter,
components   encounter row, data row, note section card, document reader
   ▼
Screens      arrangements of the above; no raw colors, fonts or one-off styles
```

Tokens, primitives and the display-only clinical components live in a new local package,
**`ios/ErNoteDesign`**, with no Rust and no `ErNoteKit` dependency. They take plain values.
That lets the watch app and the widget import them in Step 6 while staying free of Rust
(`phase5.md` decision D1).

### One component instead of several

| Component | Variants | Mockup elements it replaces |
|---|---|---|
| **StatusBanner** (tone: info, caution, critical, success, live; title; body; detail; up to two actions) | inline, pinned | Offline strip (1f), "3 changes since draft" (2a), "Draft — not reviewed" (2d), "Generating MDM" (2f), mismatch banner (2g), microphone denied (4c), recovery notice (4d), "New information since this draft" (8d), "Signing locks the note" (9a), "Note signed" (9b), "Copied" (9d), "Every note is signed" (10b), "Counts are from the local replay" (10c), unattributed-audio toast |
| **FactList** (rows of tag + text; tag tone) | — | "What still works" YES/NO (1f, 4c), SAVED/LOST/OPEN (4d), "Now locked" (9b), DID/NOT (9d), RISK/SAFE (10c) |
| **PatientRow** | board, switcher, closeout | Board card (1a), switcher row (5a–5c), closeout card (10a), "done" row (10a). The "last touched" timeline board becomes a sort order, not a second component. |
| **PipelineMeter** (stages with done, active, waiting, failed, blocked) | bar, steps | Three-segment bar (1e, 10a), pipeline checklist (4b, 4e), job queued/running/done (7c). One model for audio, MDM jobs and derived-document jobs. |
| **RecorderView** | strip, row, hero | Live strip (1a), "Start capture" row (2b), full recording block (4a) |
| **NoteSectionCard** (empty, generating, content, stale, edited; collapsed or open) | — | "Note so far" (2b), section cards (2d, 2f), review cards (8a, 8b), stale MDM (8d), derived-document body |
| **DataRow** (icon, name, detail, value and unit, time, flag, source/review badges) | — | Lab, imaging, vital and medication rows (2c), change-feed entries (2a), stale-result card (8d). Seven categories, one row. |
| **EncounterRow** | — | Encounter rows (2a, 2b), timeline rows in the earlier kit. Reserves an "unassigned" variant for Step 8. |
| **TimelineList** (time gutter + any row) | — | Change feed (2a), "before the draft" list. It wraps DataRow and EncounterRow; it is not a new row. |
| **StatTile** | — | Results / Medications / Diagnoses / Disposition (2b), Signed / Unsigned / Processing (10a–10c) |
| **KeyValueList** | — | "What will be sent" (7b), sign summary (9a), shift summary (10b) |
| **SegmentBar** | underline, chip | Workspace tabs with counts (2a–2f), board filter chips (1a) |
| **SheetScaffold** | — | Add patient, switch patient, consent, add clinical information and its forms, sign, session expired, rejected-when-signed |
| **ScreenScaffold + ActionDock** | — | Every pushed screen: title (with an optional subtitle), scrolling content, one or two full-width actions pinned at the bottom with an optional caption. No eyebrow above the title (5.1 finish review). At accessibility text sizes only the primary action stays pinned; the caption and second action move to the end of the content |
| **EmptyState** | — | 1d, 2e, 6e, 7e, 8e |
| **Form kit** (labeled field, multiline field, segmented choice, toggle row, chip row, choice row, attestation row) | — | All of group 06, add patient (3a), disposition rows, the sign checkbox (9a) |
| **DocumentReader** (plain-text preview + copy and share bar) | — | Export preview (9c), derived documents |

### Where each component is built and reused

| Component | Built in | Reused in |
|---|---|---|
| Tokens, buttons, Card, Badge, StatusBanner, FactList, KeyValueList, StatTile, SegmentBar, EmptyState, scaffolds, ActionDock, form kit, TimelineList | 5.1 | every later substep |
| PhaseBadge, PatientRow, PipelineMeter (bar) | 5.3 | 5.4, 5.5, 5.7, Step 6 watch |
| PatientBanner, EncounterRow, NoteSectionCard (read-only) | 5.4 | 5.5, 5.7, 5.8 |
| ConsentControl, RecorderView, LevelMeter, PipelineMeter (steps) | 5.5 | 5.2 live-strip slot, 5.3 board, Step 6 |
| DataRow | 5.6 | 5.4 change feed, 5.7 stale banner |
| NoteSectionCard (full), DocumentReader | 5.7 | 5.8 derived documents |

This matrix is why the substeps are grouped as they are. The board, the switch sheet and the
closeout are one substep because all three are lists of `PatientRow`. Note review, sign, export
and derived documents share the section card and the document reader, so derived documents come
directly after the note.

## Design: grouping and suggested changes

### Token groups

Every visual decision belongs to exactly one group, defined once in 5.1.

| Group | Contents | Starting values |
|---|---|---|
| Surface | base, raised, card, inset, scrim | `tokens/colors.css` grounds |
| Line | hairline, card border, strong | `--line-1…3` |
| Ink | primary, secondary, meta, disabled, on-accent | `--ink-0…3`, adjusted below |
| Accent | fill, pressed, soft fill, text | cyan ramp |
| Signal | live, caution, ok, info — each with text, fill, soft fill, border | `--live`, `--caution`, `--ok`, `--info` |
| Phase | one signal per note phase | `--phase-*` map |
| Type roles | screen title, section header, title, headline, body, prose, label, button, data, large data, meta | `tokens/typography.css` roles |
| Metrics | spacing scale, gutter, radii, control heights, row heights | `tokens/spacing.css`, `effects.css` |
| Motion | four durations, one easing, the recording pulse, the generating sweep | `tokens/motion.css` |
| Symbols | one SF Symbol per meaning | the Lucide list in `readme.md` §5, mapped |

### What to keep from the mockups

- The dark "instrument" direction with one accent and four signal colors.
- One primary action per screen, full width, pinned at the bottom within thumb reach.
- Sheets for short jobs; the screen underneath stays visible and dimmed.
- Monospaced digits for anything measured: values, times, durations, counts.
- Plain lists of what still works and what does not, instead of a generic error.
- On the record screen, the patient label is the largest text on screen.

### Suggested changes

These are recommendations. Zach has said the look is open, and `PRODUCT.md` calls the mockup
style "unadopted exploration". Each change traces to a rule in `PRODUCT.md`.

| Change | Why |
|---|---|
| **System fonts first** (SF Pro; monospaced digits for data). Keep the type *roles*; defer Sora, Barlow Semi Condensed and JetBrains Mono. | Dynamic Type is Phase 5 work. System fonts scale for free; bundled fonts need per-role scaling, licensing records and testing. Because screens use roles, trying the custom fonts later is a one-file change. (UI-2) |
| **Nothing smaller than 13 pt.** Body text 17 pt at the default size. | The mockups set labels at 9–11 px. The product is used at a glance, mid-shift. |
| **Raise the meta text color.** Use the secondary ink for small text; keep the mockup's meta ink for placeholders only. | Measured contrast on the card color: primary 15.9:1, secondary 9.2:1, meta 4.55:1, disabled 2.49:1. Meta only just clears 4.5:1 and is used at the smallest sizes. On the blue info fill it drops to 4.17:1. |
| **Never color alone.** Every phase, flag and status gets a symbol and a word, including the compact squares in the switcher (5a, 5b) and the colored edge on result rows. | Accessibility rule in `PRODUCT.md`: recording and consent state must never rely on color alone. |
| **Uppercase only for short labels and buttons**, applied as a style, not typed in capitals. Clinical text and chief complaints stay exactly as captured. | Legibility, VoiceOver, and the voice rule that complaints are verbatim. |
| **Remove engineering detail from clinician screens**: short hex IDs, event and snapshot counts, phase arrows, error type names, environment variable names. Keep them in a Debug diagnostics screen. | Principle 3: glance and tap. These were design annotations. (UI-7) |
| **Drop the grid and scanline textures and the outer glow** for Step 5. Show "active" with a 2 pt accent border. | They cost contrast and build time. Phase 6 owns visual polish and can add them back. |
| **Define every color as a light and dark pair now; ship dark first.** | Adding the second appearance later means touching every color. Deciding the default is UI-1. |
| **Larger targets for the microphone.** 44 pt minimum everywhere; 52 pt for primary actions; 60 pt for Record and Pause. | Touch-target rule, and a hurried or gloved hand. |
| **No tab bar.** The board is the root. Settings sits behind a gear; "Notes" becomes a filter on the board; "Activity" becomes the sync screen behind the status pill. | Two of the four mockup tabs duplicate the board. Fewer layers to cross mid-shift. (UI-3) |
| **Two looping animations only, and both mean "recording".** With Reduce Motion on, they become static symbols. | Principle 4: a recorder that is not recording never looks like it is. |
| **A level meter only if it shows the real input level.** | Mockup 4a says "this is the microphone, not a decoration". See 5.5.5. |

### Definition of done for every screen

A screen is finished when all of these hold. Each substep's gate includes this list.

1. Built only from tokens and components. No raw colors, font sizes or one-off paddings.
2. Every state is drawn: empty, working, content, offline, failed, locked (signed), and
   "not available in this build".
3. Nothing is disabled without the reason visible beside it.
4. Every control has a VoiceOver label; status changes are announced; reading order is sensible.
5. Works at the largest Dynamic Type size without clipped or overlapping text.
6. No meaning carried by color alone; contrast meets 4.5:1 for text.
7. Copy follows the voice rules: no "I", no exclamation marks, no emoji, numbers before
   adjectives, failures described rather than apologized for, fixed domain vocabulary.
8. Has a preview for each state, and a hosted test for any logic that decides what is shown.
9. No patient label, transcript, prompt or token is written to a log.

## Decisions to settle (Substep 5.0)

Each has a recommended default. Work proceeds on the default if a decision is still open. All
are cheap to reverse **except UI-5**, which decides server work. They are numbered UI-1 to UI-7 so they are
not confused with the architecture decisions D1–D13 in `phase5.md`.

**All seven were decided by Zach on 2026-12-12.** The last column records the choice.

| # | Decision | Recommended default | Owner | Decided 2026-12-12 |
|---|---|---|---|---|
| UI-1 | Appearance: dark only, light only, or follow the system | Define color pairs; lock the app to dark until Phase 6 or until Joey's review says otherwise | Zach | **Follow the iPhone's Light/Dark setting, with an in-app override** (System / Light / Dark). Both appearances are tuned and tested from 5.1 on. This replaces the "lock to dark" default. |
| UI-2 | Fonts: system, or the three mockup families | System fonts through type roles; a one-day trial of the custom fonts after the gate | Zach | **Default adopted.** |
| UI-3 | Root navigation: four-tab bar as drawn, or board as the root | Board as the root, no tab bar | Zach | **Default adopted.** |
| UI-4 | Opening a patient does not select them; recording does | Adopt, as described in [Viewing is not selecting](#viewing-is-not-selecting) | Zach | **Adopted.** |
| UI-5 | **Can the clinician edit generated text before signing, and does the edit reach the export?** Today: no. Only a scratch draft exists, and `export_note` ignores it. Options: (a) ship the shift build without section editing — Joey corrects after pasting into Epic; (b) add a section-edit contract (event, sync, replay, export, and a rule for what regeneration does to an edited section). | (b), scheduled with Step 7B, because a clinician will not sign text they cannot correct. Step 5 builds the editor behind a capability. Until it is live, the scratch editor stays and is labelled "Scratch note — not part of the exported note". | Zach, with Joey | **(b), owned by Step 7B.** Every section can be edited by hand, and each manual edit is recorded as its own event. Recorded in `phase5.md` Step 7. Joey has not yet been asked. |
| UI-6 | Review granularity: per-section "mark reviewed" ticks (8a) or one note-level step | One step: **Mark ready to sign** (`review_ready`), then one attestation checkbox on the sign sheet. Per-section ticks need events that do not exist. | Zach | **Default adopted.** |
| UI-7 | Internal identifiers on screen | Hide. Room label plus chief complaint identify a patient; two patients with the same complaint and no room get "Patient 3" by roster position. | Zach | **Default adopted.** |

Also open, and owned elsewhere: the consent wording and policy version come from counsel
(approvals track). Step 5 keeps all consent copy in one place so it can be replaced without
touching screens. Mockup group 07 (paste a chart, generate an MDM with no patient on the roster)
is **not built in Step 5**: `PRODUCT.md` lists it as undecided, and path D covers the same need
for a patient on the shift.

- [x] **5.0.1 — Decide UI-5** (Zach, with Joey). *Done when:* the choice and, for (b), the step
  that owns the contract are written into `phase5.md`. *Done 2026-12-12:* (b), Step 7B; see
  `phase5.md` Step 7. Joey's confirmation is still to be collected at the next review.
- [x] **5.0.2 — Decide UI-1 to UI-4, UI-6 and UI-7** (Zach). One line each in this file. *Done when:* the table
  above shows the chosen value. *Done 2026-12-12.*
- [x] **5.0.3 — Confirm the display name** (Zach). "E-mDm" as the app's display name and
  navigation title; Xcode target names stay `ErNote`. *Done 2026-12-12:* the phone, watch and
  widget display names, the navigation title and the widget's gallery text now say E-mDm.

## Substeps

### Substep 5.1 — Design foundation: tokens, primitives, gallery

**Goal.** The parts bin. After this substep, no later task invents a color, a font size or a
button style.

**Why first.** Every screen depends on it, nothing in it depends on the core, and it is the
layer Phase 6 will restyle. Building it before any screen is what makes "re-skin by changing
tokens" true.

- [x] **5.1.1 — Create the `ErNoteDesign` package** (Claude). Local Swift package at
  `ios/ErNoteDesign`, platforms iOS 17 and watchOS 10, no dependencies. Link it into the phone
  target. Add it to `check-apple-shell.sh`. *Done when:* the phone builds in Debug and Release
  with the package linked and both Apple scripts pass.
- [x] **5.1.2 — Color tokens** (Claude). An asset catalog with a light and dark value for every
  Surface, Line, Ink, Accent, Signal and Phase token, exposed as named Swift values. Apply the
  raised meta ink. *Done when:* a unit test computes contrast for every text-on-surface pair the
  components use and fails below 4.5:1.
- [x] **5.1.3 — Type roles** (Claude). The eleven roles mapped to Dynamic Type text styles, with
  monospaced digits for the data roles and a 13 pt floor. *Done when:* the gallery renders every
  role at the default and the largest accessibility size.
- [x] **5.1.4 — Metrics, motion and haptics** (Claude). Spacing scale, gutter, radii, control
  heights (44 / 52 / 60), durations and one easing. A single helper returns "no animation" when
  Reduce Motion is on. One haptic for an acknowledged start and one for an acknowledged pause;
  never for an action the core has not confirmed.
- [x] **5.1.5 — Symbols** (Claude). One SF Symbol per meaning, in one file: record, pause,
  ambient, solo dictation, lab, imaging, vital, medication, diagnosis, history, consent states,
  the six phases, the five dispositions, sync states, copy, share.
- [x] **5.1.6 — Display primitives** (Claude). Buttons (primary, secondary, text, live), Card,
  Badge, StatusBanner, FactList, KeyValueList, StatTile, EmptyState, TimelineList.
- [x] **5.1.7 — Frame primitives** (Claude). ScreenScaffold, SheetScaffold, ActionDock (one or
  two actions, optional caption for a disabled reason), SegmentBar (underline and chip).
- [x] **5.1.8 — Form kit** (Claude). Labeled field with helper and error text, multiline field,
  segmented choice, toggle row, chip row, choice row with symbol and checkmark, attestation row.
  One validation pattern: the message appears under the field, and the submit action names what
  is missing.
- [x] **5.1.9 — Component gallery and previews** (Claude). A Debug-only gallery screen listing
  every component in every state, plus Xcode previews in dark, light, largest type and Reduce
  Motion.
- [x] **5.1.10 — One strings table and a voice check** (Claude). Move user-facing text into a
  String Catalog, including the messages now inside `ErNoteKit` (`SyncPresentation.message`,
  `AudioPresentation.message`) and the error text in `WorkspaceModel.perform`. A unit test fails
  on an exclamation mark, an emoji, "Oops", "Sorry" or a first-person "I" in any string.

**Gate.** The gallery shows every primitive in every state. Xcode's accessibility audit passes
on the gallery. A script check finds no literal color or font size outside `ErNoteDesign`.

**Status (2026-12-12, uncommitted).** Built in `ios/ErNoteDesign`. Delivered:

- **Package.** Linked into the phone target. The package's 29 tests pass in the iPhone 17
  Simulator (iOS 27.2, Xcode 27.2), and it builds for watchOS.
  `check-apple-shell.sh` now runs the literal check, the package tests and the watchOS build.
  `check-bridge-apple.sh` copies the package into its panic-test tree. Both scripts pass, which
  covers Debug and Release builds of the phone app and its 32 tests. Both were re-run after
  the finish-review fixes below and still pass.
- **Colors (UI-1).** All 36 colors have a light and a dark value. The app follows the iPhone,
  and `AppearancePreference` (System / Light / Dark, stored with `@AppStorage`) overrides it.
  The gallery has the switch; Settings gets it in 5.9. A test checks more than 60
  text-on-surface pairs at 4.5:1 in both appearances, and control outlines at 3:1. Because of
  `@AppStorage`, the app's privacy manifest now declares UserDefaults (reason CA92.1).
- **Type, metrics, motion, symbols.** 11 type roles. The 5.2 audit moved the smallest roles
  to Callout to keep a 13 pt minimum while supporting every Dynamic Type size. Metrics, motion (`Motion.animation` returns nil
  under Reduce Motion), two haptics and 48 symbols, each checked to exist on iOS 17.
- **Components.** The primitives, the frames and the form kit, with
  `FormCheck` for the "Missing: value and unit." caption.
- **Gallery.** Debug only, under **Components** in the toolbar or with the launch argument
  `-ErNoteDesignGallery <page>`. Previews cover dark, light, the largest text size and
  Reduce Motion.
- **Strings (5.1.10).** One String Catalog in the package. The messages from `ErNoteKit`
  (`SyncPresentation.message` and `AudioPresentation.message`, now removed) and from
  `WorkspaceModel.perform` moved into it, and `VoiceTests` checks every catalog string.
  The old `Form` shell's other literals ("Waiting to send:", "Synthetic preview • …") stay
  until 5.3 replaces those screens. The voice test does not see them.

- **Renders.** The Simulator's own screen capture draws blank on this Mac. `GallerySnapshotTests`
  therefore renders the index and all 16 pages inside the test process instead. It covers light,
  dark and accessibility size 5, and adds one frame per extra screen of scrolling. Set
  `TEST_RUNNER_ERNOTE_SNAPSHOT_DIR` to write the PNGs; without it the test skips. The renders
  exposed a real bug: an empty top `safeAreaInset` pushed every scaffold's content off-screen.
  It is fixed, and `ScaffoldLayoutTests` guards it.
- **Finish review fixes.**
  - The kicker role `eyebrow` became `sectionHeader`, a standalone group heading, and the
    ScreenScaffold row above no longer asks for an eyebrow.
  - At accessibility sizes, the dock pins only the primary action, the pinned banner keeps to
    one line, `StatTileGrid` drops to one column, and `SegmentBar` stacks.
  - A critical banner now sits on the card surface with a red border; the red tinted field is
    reserved for recording.
  - Segmented choices and chips are sentence case ("Match iPhone"); long button labels were
    shortened.
  - `RowGroup` gives grouped rows one container with dividers.

The UI test target added in 5.2.10 passed Apple's accessibility audit on the gallery index
and the five-patient board. The audit covers the visible screen at each launch.

Open:

- The finish review suggested **Increased Contrast** variants for the 36 colors (a bright
  resuscitation bay). Not done; it fits Phase 6 or a 5.9 settings pass.

Copy changed to meet the voice rules:

- "Please try again" became "Try again".
- "Stopping…" became "Stopping the recording".
- The "●" was dropped from the recording line. The recorder's state is still in its words.

### Substep 5.2 — App shell, state plumbing and test harness

**Goal.** The frame the screens plug into: how files join the build, what data Swift receives,
how navigation and errors work, and how UI tests start the app in a known state.

**Why here.** It is the last thing every screen substep depends on. Doing the read-model batch
now means the bindings are regenerated once, not once per screen.

- [x] **5.2.1 — Stop hand-editing the project file for every source file** (Both). Convert the
  `ErNote` and `ErNoteTests` groups to folder-synchronized groups (Xcode 16+ feature; the
  project's object version rises from 60), or move screens into a package target. Zach approves
  because it touches CI. Lay out `ios/ErNote/` as `App/`, `State/`, `Screens/<area>/`, `Debug/`.
  *Done when:* adding a Swift file needs no project-file edit, and both Apple scripts pass from
  a clean tree.
- [x] **5.2.2 — Read-model batch, bridge interface version 5** (Claude). The six additions in
  [What the screens need](#what-the-screens-need-that-the-core-does-not-expose-yet). Rust views,
  `er-ffi` records, tests, regenerated bindings, rebuilt XCFramework. No new commands or events.
  *Done when:* `check-bridge-linux.sh` and `check-bridge-apple.sh` pass, `check-device-deps.sh`
  is unchanged, and the manifest records `source_dirty: false`.
- [x] **5.2.3 — Richer Swift display records** (Claude). `PatientView` gains phase, times,
  encounters, structured sections, structured objective items and disposition. Remove
  `generatedSections: [String]` and `objectiveLines: [String]`. Add the unused bridge calls to
  `DeviceService` (table in [Starting point](#what-the-core-already-offers-that-no-screen-uses)).
- [x] **5.2.4 — Capabilities** (Claude). Replace the separate `supportsRecording`,
  `supportsSync` and `supportsGeneration` flags with one `DeviceCapabilities` value: recording,
  sync, MDM request, MDM refresh, derived documents, section editing, reassignment. The fixture
  service can turn each on; the Rust service turns one on only when its contract exists.
- [x] **5.2.5 — Presenters** (Claude). Pure functions from a snapshot to what a screen shows:
  roster rows, recorder presentation (including the pause-reason text now inside
  `WorkspaceView`), sync presentation, closeout counts. Views stay free of logic. *Done when:*
  each presenter has hosted tests.
- [x] **5.2.6 — Navigation state** (Claude). One router: a navigation path, one optional sheet,
  one optional full-screen cover. `viewedPatientID` lives here. Remove the select-on-tap call
  (UI-4).
- [x] **5.2.7 — Root view** (Claude). Launch gate; the storage-failure state; a Debug mode label
  ("Synthetic preview", "Local core", "Local server"); slots for the live strip and the sync
  pill; one overlay slot for Step 9's privacy cover.
- [x] **5.2.8 — Errors per action, not global** (Claude). Each command reports to the screen or
  sheet that issued it, as a StatusBanner, with the typed `FfiError` mapping kept. Today one
  shared `commandError` can show a recording failure inside the preference editor.
- [x] **5.2.9 — Fixture scenarios** (Claude). Named, seeded states in `FixtureDeviceService`:
  empty shift, five patients mid-shift, offline with a queue, MDM running, stale draft, pending
  sign-off, signed, derived document ready, sync conflict. Debug only.
- [x] **5.2.10 — UI test target** (Both). Add `ErNoteUITests` and a scheme. Two launch modes,
  chosen by launch argument in Debug builds only: (1) a fixture scenario by name; (2) the real
  core in a throwaway store with the synthetic audio input. Add the run to
  `check-apple-shell.sh`. *Done when:* a smoke test launches the "five patients" scenario and
  runs the accessibility audit.

**Gate.** The app launches to an empty board built from the scaffolds. Hosted tests and the UI
smoke test pass through the scripts. Interface version 5 has clean-tree Simulator evidence in
`ios-development.md`.

**Implementation notes (2026-12-13).** See [iOS development](../../ops/ios-development.md)
for launch arguments and evidence. Folder synchronization includes the phone, hosted tests and
UI tests. The board uses the 5.1 scaffolds with a basic roster and add sheet to keep the old
workflows reachable. The existing Record, Note and Chart forms are pushed by patient ID.
The active patient is independent of the navigation path. A Record action selects when
necessary and checks that patient's eligibility again before starting. The 5.3 filters,
pipeline and closeout screens remain separate work.

### Substep 5.3 — Shift board, add patient, switch patient, end shift

**Goal.** The lobby and its three sheets and screens. After this, a shift can be started, filled
and ended without the old `Form`.

Follow the [manual iPhone test](../../ops/phase5-step5-3-phone-test.md) for the
persistent-store shift and the fixture checks.

**Why these together.** All four are lists of patients with a phase and a status line. They
share PatientRow, PhaseBadge and the pipeline bar, and they are the entry to every path.

- [x] **5.3.1 — PhaseBadge** (Claude). Six phases, each with a symbol, a word and a signal
  color; full and compact variants; the compact one still has a symbol and a spoken label.
- [x] **5.3.2 — PatientRow** (Claude). Board, switcher and closeout variants from one view:
  room block, chief complaint as captured, meta line (encounters, elapsed), phase badge, and a
  one-line status ("recording 04:12", "MDM running", "draft awaiting review", "2 chunks waiting
  to upload"). The active patient gets the accent border and the word "Active".
  Preview all three with `-ErNoteDesignGallery patients`. Interface 5 reports chunk counts
  across the device. A live row says “Waiting to upload” when that patient's encounter has
  queued audio. The numbered example uses synthetic data.
- [x] **5.3.3 — Shift board** (Claude). States: no open shift (Start shift); empty (mockup 1d);
  roster (1a); rows still processing, with the pipeline bar (1e). Roster order is the core's
  order. *Done when:* each state has a preview and the board is driven only by presenters.
  `WorkspaceView` previews cover all four states. Launch `-ErNoteFixture processing` to inspect
  the bars. The board counts each processing patient once. Each row shows the oldest encounter
  with an audio issue first, otherwise the oldest pending encounter, plus a count of the others.
  Device-wide chunk counts stay in the sync summary.
- [x] **5.3.4 — Board filters** (Claude). All / Needs review / Signed, with counts. This
  replaces the mockup's Notes tab. Needs review includes Finalizing and Pending sign-off.
  Filters preserve roster order, the live recording strip and shift-wide totals. Starting a
  shift or adding a patient returns to All. Try `-ErNoteFixture fivePatients` for counts of
  5 / 2 / 1. The `WorkspaceView` previews also cover both filters with zero matches.
- [x] **5.3.5 — Sync status** (Claude). A status pill on the board, and a pinned StatusBanner
  for offline, network-blocked, sign-in-needed and conflict states, using the existing sync
  status codes. Counts are facts ("11 events queued"). No warning about data loss: the queue is
  durable. `SyncSummary` maps each core status code to a pill and, for those four codes only,
  a caution banner pinned under the recording strip. The recording strip stays on top. The
  banner gives counts in changes (UI-7) and the time of the last successful sync, including
  the date for earlier days. At accessibility sizes, the pinned strip uses a short title and
  the full notice scrolls with the board. VoiceOver reads the full notice once. **Pending**
  means work remains and does not imply a transfer is running. **Try again** appears only for
  offline and network-blocked. Both manual sync actions require a configured core, no recording
  or pending stop, no manual sync in progress, and an elapsed retry delay (`retryAtMs`). The
  sign-in banner states the next step in words until 5.9. Since 5.7.8 the conflict banner
  offers **Review** and the pill opens Sync and activity. `rejected`,
  `missing_on_server` and the rate-limit codes keep the pill and a detail line, with no
  banner. VoiceOver announces a change of status, not each count. The sync strings, including
  the old board literals, are now in the String Catalog. New fixtures: `networkBlocked`,
  `signInNeeded`.
- [x] **5.3.6 — Add patient sheet** (Claude). Chief complaint and room label; the core's limits
  (1,024 and 128 bytes) enforced in the form; **Create and record** and **Create only**. The
  patient exists locally at once; nothing waits on the server.
  The form checks UTF-8 bytes and keeps the complaint verbatim. A blank room uses the
  roster fallback. **Create only** returns to All. **Create and record** opens the new
  visit's Record tab using the ID from the local save. Until 5.5, the existing consent
  and mode controls lead to **Record** or **Switch and record**. Opening the tab leaves
  any live recording with its patient. A failed save keeps both fields for retry.
  Try `-ErNoteFixture offlineQueue` to add a patient while RM 7 is recording.
- [x] **5.3.7 — Switch patient sheet** (Claude). Recent first, then everyone else. **Select
  only** and **Switch and record**. While something is recording, a banner states that selecting
  anyone stops that recording first and that consent does not carry over.
  Open it from **Switch patient** on the board or **Switch** on any chart. Choosing a row
  changes nothing; only the two actions do. The sheet names the active patient and leaves
  them out of the list. *Recent* is the three patients with the latest activity, and a
  chart's own patient comes first and starts chosen. The order is fixed while the sheet is
  open, so a sync cannot move a row under a finger.
  - **Select only** opens the note. **Switch and record** opens the Record tab.
  - Without ambient consent, **Switch and record** opens that patient's consent controls.
    It neither selects them nor stops the live recording. Consent and solo dictation can both
    be set there while the other patient records. Only the recorded patient's mode is fixed.
  - A locked note can be selected but not recorded. An interrupted recording blocks both
    actions until it is recovered, as the core does; the banner opens that chart.
  - If the new recording cannot start, an alert says so and names the recording that stopped.
  - At accessibility text sizes nobody starts chosen, because the rows begin off screen. A
    short caption stays beside the pinned button; the full one follows the list.
  - Since 5.4.3 the sheet opens the chart on that patient's own tab, not always on the note.
    Missing consent opens **Consent and mode** instead of the old Record tab.
  - Try `-ErNoteFixture fivePatients` for a live recording, `interrupted` for the block
    and `storageLow` for the alert.
- [x] **5.3.8 — End-shift closeout** (Claude). Three tiles (signed, unsigned, processing); a
  "needs you before you leave" list of closeout rows with the blocking reason and a shortcut
  into review; a "done" list; **End shift** names how many notes stay unsigned. Offline variant
  says which counts are local.
  **Shift options → End shift** opens the full roster regardless of the board filter.
  Processing counts patients and can overlap the signing totals. Outstanding rows open the
  current Note tab, or the Record tab for an unfinished stop or interrupted recording.
  Back returns to closeout, and opening a note leaves the active recording alone. The end
  action warns when it will stop a recording and returns to the closed board after a
  successful local save. Use `processing`, `offlineQueue`, `closeoutComplete`, and
  `closeoutFailure` to check the [closeout variants](../../ops/phase5-step5-3-phone-test.md#c-check-end-shift-closeout-with-sample-data).
- [x] **5.3.9 — Tests** (Claude). Hosted tests for roster, filter and closeout presenters. UI
  test: start shift → add two patients → end shift.
  Presenter tests are in `BoardPresentationTests`, `PatientRowTests` and
  `CloseoutPresentationTests`. `testTwoPatientShiftSurvivesRelaunchOnDeviceCore` runs the gate
  below on the real core. It relaunches once with the shift open and once after it ends, and
  reopens its own store with `-ErNoteTestCoreStore`. Closeout has its own accessibility audit.
  The audit found that **End shift** was cut short at the two largest standard text sizes;
  `ActionDock` now keeps the height its text needs.

**Gate.** Start a shift, add patients, switch between them, end the shift, relaunch and see the
same state, all on the real core, with the [definition of done](#definition-of-done-for-every-screen).

### Substep 5.4 — Patient workspace and Overview

**Goal.** One patient's room: a header that says who this is and what state they are in, three
tabs, and a dock with the one right action.

**Why here.** Capture, chart data and the note are all tabs or actions inside this frame. The
frame and the action rules come first so those substeps only fill it in.

- [x] **5.4.1 — Primary-action rules** (Claude). The pure function behind the table in
  [One primary action per moment](#one-primary-action-per-moment), returning the action, the
  other actions, and a reason for anything disabled. *Done when:* a hosted test covers every
  combination of phase, recorder state, consent and capability.
  `WorkspaceActions` is the function and `WorkspaceActionsTests` is the sweep. Nothing on
  screen uses it until the dock in 5.4.3. It reuses `RecorderPresentation` for Record, so the
  dock, the Record tab and the switch sheet share one set of recording rules. Where the table
  is silent:
  - An idle note with nothing to generate from leads with **Resume**. **Generate MDM** stays
    in the list, disabled, with its reason. "Something" is the worker's own test: an HPI, a
    result, medication, diagnosis or data reviewed, or a disposition. Pasted context and the
    scratch note do not count.
  - A stop that did not finish keeps **Pause**, because a second pause completes it. Until
    then the core refuses edits on every note, so **Add data**, **Sign** and **Use solo
    dictation** are disabled and name the patient.
  - **Review draft** only opens the draft. The checks in `review_ready` belong to **Mark ready
    to sign** (5.7).
  - A note with an encounter still open elsewhere cannot be recorded. Before this task the
    switch sheet offered it, and the refusal came after the other recording had stopped.
  - A held change on this visit disables the actions the core would refuse, with its reason
    (since 5.7.8).
  - **Open for path D:** a patient with chart data and no recording stays Registered, and both
    the core and the worker accept an MDM request only from Idle. The dock therefore offers
    **Record** and **Add data** there. Step 7A has to allow the request before path D can work.
- [x] **5.4.2 — PatientBanner** (Claude). Room label, chief complaint, phase badge, consent
  state, elapsed time. This is the header of the workspace and of the record screen.
  It heads all three tabs of the current chart, and the record screen (5.5.4) reuses it.
  `ConsentToken` gives each consent state one symbol, word and tone for 5.5.1 to share. Red
  stays reserved for recording: declined and revoked are cautions, and unknown is neutral. The
  complaint is never shortened. VoiceOver reads the banner as one heading. Preview every state
  with `-ErNoteDesignGallery patientBanner`.
- [x] **5.4.3 — Workspace container** (Claude). Banner, SegmentBar tabs with counts (Overview,
  Chart data, Note), ActionDock. The selected tab is remembered per patient.
  `TabbedScaffold` is the frame and `PatientWorkspace` fills it. The banner scrolls away and the
  tabs stay under the navigation bar; at accessibility text sizes both scroll.
  - A chart opens on Overview the first time, then where it was left until the app closes.
    Closeout's **Review note** asks for the Note tab.
  - Chart data counts the entries that tab lists: results, medications, diagnoses, reviewed data
    and pasted context. Note counts generated sections. Zero is not drawn.
  - `WorkspaceDock` draws the first two actions from `WorkspaceActions`, with every reason beside
    them. An enabled **Switch and record** names the recording it stops.
  - **Generate MDM**, **Sign**, **Copy note**, **Share** and **Run a saved prompt** lead where the
    rules say, but stay disabled with "not available in this build" until 5.7.2, 5.7.6, 5.7.7 and
    5.8 add their screens. Remove each one from `WorkspaceDock.withScreen` as it lands (Generate
    MDM: removed in 5.7.2).
  - **Add data** opens the existing entry forms on the Chart data tab until 5.6.3.
  - The old Record tab is now **Consent and mode**, a screen above the chart. It opens from the
    Overview, **Create and record** and a switch that needs consent. 5.5 replaces it.
- [x] **5.4.4 — Overview tab** (Claude). "Note so far" (the HPI as a read-only section card with
  its sources); four StatTiles (results, medications, diagnoses, disposition — "not set" is
  stated, with why it matters to the MDM); the encounter list; the empty state for a registered
  patient with no audio (2e).
  `OverviewPresentation` decides what is shown and `NoteSectionCard` draws the HPI in full.
  - Chart data entered without a recording still shows its tiles, below the empty state (path D).
  - Results state "critical" and "abnormal" from the core's flags. A missing flag is never called
    normal. The mockup's "2 given in ED" and "primary set" are left out, because the snapshot has
    those facts only inside display text.
  - If any source encounter is unknown, the card gives a count, not a partial list.
  - The encounter list shows time, duration, number and mode. Status and the summary line are
    5.4.5.
  - Try `-ErNoteFixture chartData` (RM 4) for a full Overview, and `-ErNoteDesignGallery
    noteSection` for the card.
- [x] **5.4.5 — EncounterRow** (Claude). Start time, duration, mode with symbol and word, one
  status (recording, waiting to upload, transcribing, merged, interrupted, gap), and the summary
  line. A row opens the encounter detail built in 5.5.
  `EncounterRow` sits in a `TimelineList`, whose gutter carries the start time and duration.
  `EncounterStatusToken` gives each status one symbol, word and tone, and
  `OverviewPresentation.status` maps the core's audio code to it. Where the plan was silent:
  - The words are the board's. "Transcribing" is **Awaiting transcript**. The board now reads
    its upload, transcript, merge, recording, stopping and interrupted words from the same token,
    so progress and recorder states say the same thing in both places. Audio problems differ on
    purpose: the board sums them up as **Check audio**, and the row names which one it is.
  - Two statuses were added. **Awaiting merge** covers a transcript that is not yet in the note.
    **Stopping** covers a pause whose last part is still being saved. The gap splits into
    **Audio gap** (a refused or missing chunk) and **No audio saved** (a closed encounter with no
    chunks). **Recorded on another device** covers an encounter with no segment on this phone.
  - For the open encounter the recorder decides, not the audio code. The code can still say
    "recording" after the app has closed. Only a running recorder draws red.
  - A gap outranks **Merged**, because merged text with a missing piece needs a look. An audio
    code this build does not know draws no status rather than a guess.
  - The core has no summary per encounter. The line says which current sections used the
    encounter ("Used in HPI and Medical decision making"), from their source encounters, or
    "Part of the audio is missing." for a gap. A written summary needs a read-model field.
  - The row is display only until 5.5.7 wraps it in a link. A chevron that leads nowhere is not
    drawn. The Step 8 **Unassigned audio** status is reserved in the token and set by nothing.
  - Preview with `-ErNoteDesignGallery encounterRow`, or the `processing`, `interrupted` and
    `stopping` fixtures.
- [x] **5.4.6 — "Changes since this draft"** (Claude). When the fixture marks the draft stale,
  the Overview leads with the banner and a TimelineList of what arrived after it (2a). Which
  items are "after the draft" is decided by the core in Step 7B, never by comparing times in
  Swift.
  `PatientView.changesSinceDraft` (`DraftChange`) carries the list. Only the fixture fills it,
  and the Rust adapter leaves it empty until Step 7B. The Overview shows it in the order given.
  An encounter change carries only the encounter's ID. Its status and summary are read from the
  note's own encounter list, so the feed cannot show an older copy. An ID the note does not hold
  is neither drawn nor counted.
  - The `staleDraft` fixture's RM 12 has four changes: a consult, a troponin, a re-evaluation
    encounter and a medication. The troponin was drawn before the draft and resulted after it.
    A hosted test checks that the list is the service's, whatever the times say.
  - The banner is information, as in 2a. While another patient records, the recording mismatch
    caution sits directly above it, so the two must not read as one warning twice
    (5.4.7 keeps that banner a caution). The changes banner names the draft from the
    MDM section's own version, time and sources: "MDM version 2 was generated at 4:11 PM from
    encounter 1." A stale draft with no list says "New information since this draft" with no
    count and no feed. Without an MDM section it gives no message.
  - The feed sits under its own heading, **After the draft**, and the encounter list follows it as
    **Before the draft**, without the encounters already listed. The note so far and the tiles
    come after both.
  - Change rows use a first-cut `DataRow` (category symbol and word, the entry, and the
    abnormal or critical flag). Both flags are cautions, because red means recording. A critical
    flag is the solid badge and an abnormal one the soft badge, so critical outweighs abnormal
    by more than its symbol. 5.6.1 finishes the row.
  - `testEncounterAndDataRowAccessibility` audits both rows on their gallery pages, with no dock
    over them, in light and dark. The `chartData` workspace audit passes with the new rows. A
    vertical `fixedSize` on the rows had broken that audit's text-size sweep; it is gone.
  - The finalizing and stale chart audits, including the earlier contrast, clipping and
    Dynamic Type findings on iPhone 17 and iPhone 18 Pro, are tracked in 5.4.8 below.
  - **Open for 5.5.** While a stop is pending, the dock's Pause and the Encountering phase badge
    still draw in the recording red. This predates 5.4. The encounter row already says
    "Stopping" in caution. Make the dock and badge agree when 5.5 builds the capture flow.
- [x] **5.4.7 — Mismatch banner** (Claude). Shown whenever the viewed patient is not the one
  being recorded (2g), with both actions.
  - On all three tabs, `RecordingMismatch` compares visit IDs against the running recorder.
    The caution names both rooms and uses roster positions to distinguish matching labels.
    The live strip stays pinned. An interrupted or pending stop never triggers this warning.
  - **Pause RM 7** leaves the viewed chart and selection alone. **Switch recording to RM 4**
    shares the dock’s eligibility checks and disabled reason. A delayed tap rechecks the
    recording identity before selection and the target’s consent before and after selection.
    If the previous recording stopped and the next one failed to start, the error reports both.
- [x] **5.4.8 — Tests** (Claude). Hosted tests for the tab counts and Overview presenter.
  - `WorkspacePresentationTests` checks the header, tab counts, Overview and mismatch for
    every scenario, including a newly registered visit on the empty shift. It also covers
    duplicate rooms, revoked consent, a stale switch and a storage failure.
  - `ShellTests` checks all three tabs, both recording actions, the locked state, and the
    warning above a stale draft at the largest text size. `testDraftWorkspaceAccessibility`
    audits RM 12 with and without new information, in light and dark.
  - The light accent fill is a shade darker. White text on **Review draft** now measures
    6.39:1, up from 5.42:1. The dark fill is unchanged. The stacked recording actions take
    the full banner width, and the two room labels each have their own line.
  - On the iOS 27.2 Simulators the size sweep intermittently flagged the whole chart,
    including text that visibly grew in the screen recording. The affected screens varied
    between runs on the same build. The workspace audits now run Dynamic Type and clipping
    together. Multiple Dynamic Type findings trigger one repeat of both checks on the same
    screen. A single finding or any repeat failure fails the test. The iPhone 17 draft
    audit passed in both appearances, with a repeat for each stale draft.
  - The contrast attachment for RM 4’s longer HPI included the dock caption covering its
    last lines. The RM 4 audit pauses in place and checks that the paragraph is above the
    buttons before measuring contrast. Both RM 12 audits keep the recording running.
  - The repeat isolated a separate failure on the four stat tiles. `StatTileGrid` now
    measures every row when the text size changes, even if it falls below the viewport.
    The RM 4 and closeout audits both passed with this layout on iPhone 17.

**Gate.** Every fixture scenario opens to a correct workspace: right header, right tab counts,
right primary action, and the mismatch banner exactly when it applies.

### Substep 5.5 — Capture, consent and recovery

**Goal.** Everything between "Record" and a finished encounter, including every way recording
can be refused or stopped. This substep carries the product's highest-stakes rules.

**Why here.** The recorder and its core commands are already real (Step 4). This substep is the
first complete, real path — it replaces the three pickers and two buttons in the current shell —
and it is needed before chart data and the note have much to show.

- [x] **5.5.1 — ConsentControl and consent sheet** (Claude). Four states (unknown, granted,
  declined, revoked), each with a symbol and a word, and when it was recorded. Consent is per
  visit and is never copied from another patient. Declined, revoked and unknown explain that
  ambient recording is unavailable and offer solo dictation in one tap. All wording sits in one
  strings section, pending counsel's text; the policy version moves from a literal inside
  `RustDeviceService` to one named constant.
  - `ConsentControl` (ErNoteDesign) is one card. It shows the state as a badge with its symbol
    and word, and when it was recorded: "Recorded 2:14 PM", with the date if it was not today,
    or "Not recorded for this visit". Under the badge it says what that state allows, then
    lists the answers.
    - Before consent is given, the answers are Granted and Declined. Once given, they are
      Granted and Revoked, including after a withdrawal.
    - The current answer stays on screen, checked. Tapping it records nothing. Unknown is
      never offered as an answer.
  - Unknown, declined and revoked say that ambient recording is off or waits for everyone's
    agreement. While the mode is ambient and unlocked, they offer **Use solo dictation**.
  - Any answer but Granted pauses this patient's own recording, in either mode, as the core's
    `set_consent` does. That answer says so before the tap: "Pauses the RM 7 recording."
  - `ConsentSheet` replaces the pushed Consent and mode screen. `RecordingSetupView` is
    deleted, and `Route.recording` became `Router.Sheet.consent`.
    - It opens over the chart from three places: **Create and record**, **Switch and record**
      without consent, and the Overview row.
    - Answers and the mode save on tap, as in a settings list, so the sheet closes with **Done**.
    - Its dock holds **Record**, **Resume** or **Switch and record**, naming any recording the
      tap would stop. Starting a recording from the dock closes the sheet.
    - While this patient's own recording is open, the sheet has no dock and shows the
      recorder's line under the patient instead.
  - The answers lock, with the reason shown, exactly where the core refuses an answer: a signed
    note, this patient's interrupted recording, or any unsaved stop.
  - `ConsentPresentation` reads the patient by ID from the snapshot on every change, so nothing
    carries across patients. `PatientView.consentRecordedAt` comes from the core's
    `recorded_at_ms`.
  - The wording is in `Copy.Consent` and `Copy.Mode`, marked pending counsel.
    `ConsentPolicy.version` (ErNoteKit) replaces the literal in `RustDeviceService`. Change the
    constant and counsel's text together.
  - The fixture now refuses and pauses as the core does:
    - a signed note refuses every change;
    - a withdrawal pauses with `consent_changed`;
    - an interrupted segment or an unsaved stop gives Recovery.

    Previews therefore show only states the core can reach.
  - The Debug preview menu moved into the sheet, and the generation-preview picker was dropped.
- [x] **5.5.2 — Mode choice** (Claude). Ambient or Solo dictation, with the one-line meaning of
  solo ("clinician-only narration"). The choice is locked while anything is recording, and says
  so, because the core refuses a mode change then.
  - `ModeChoice` is a segmented Ambient or Solo dictation choice, with "Solo dictation is
    clinician-only narration." under it.
  - **The lock follows the core, not "while anything is recording".** The core's `set_mode`
    refuses a mode change only in these cases:
    - for the patient whose own segment is open (recording, interrupted or stopping);
    - for a signed note;
    - after the shift ends;
    - for every patient while any stop is unsaved.

    It accepts a change for other patients while one records. Path B depends on that: RM 9 is
    switched to solo while RM 2 records. The recording patient's choice says "The RM 7
    recording keeps the mode it started with. Pause it to change the mode." In the other cases
    it gives the signed, recovery or stopping reason.
  - A locked choice keeps its current option checked and readable. The segments no longer use
    the plain button style, which dimmed disabled buttons on top of their ink and took the
    locked current option below 4.5:1. `Ink.disabled` alone now sets the colors.
  - **Verification.**
    - `ConsentPresentationTests` covers 12 cases, one on the real core with a stamped answer.
    - `ConsentControlTests` covers 5.
    - Totals: 136 hosted tests (6 skipped) and 46 design tests (2 snapshot renders skipped).
      ErNote builds in Debug and Release, and the watchOS and widget builds succeed.
    - New `ShellTests`:
      - `testConsentGalleryAccessibility` (L and AX5);
      - `testConsentSheetAccessibility` (light and dark, while RM 7 records).
    - Updated `ShellTests`: the seven tests that went through the old screen, including the
      device-core decline → solo path.
    - The full UI suite on iPhone 17 ran 47 tests: 46 passed and none were skipped.
      `testOfflineBannerSitsUnderTheRecordingStrip` failed on a board this change does not
      touch:
      - On the first run, the Dynamic Type sweep flagged the whole board, the iOS 27.2 miss
        described in 5.4.8.
      - On a rerun just after midnight, "Last sync" carried the previous day's date and wrapped
        to two lines. That pushed the last row under the board's dock, where the audit measured
        its contrast against the dock.

      That test depends on the time of day, which predates 5.5.
    - `testConsentSheetAccessibility` timed out once in XCTest's per-call audit deadline, then
      passed on its own.
    - Two audit notes:
      - The system **Done** in any navigation bar is now exempt from the contrast and Dynamic
        Type checks, like **Cancel**. On the consent sheet it measures 6.12:1 in light and
        8.71:1 in dark.
      - The audit predicts "may be clipped at larger Dynamic Type sizes" for three uppercase
        labels on the consent card, with no size sweep run: AMBIENT CONSENT, CONSENT UNKNOWN
        and the gallery's BEFORE AN ANSWER. A full-width frame and a vertical `fixedSize`
        left the finding and the measured frame unchanged. The AX5 gallery capture shows all
        three whole. The two consent audits accept that finding for exactly those labels
        (`clippingAccepted`). Every other text is still checked, including the uppercase
        buttons.
    - The missing-patient empty state is now in the strings table, for both the chart and the
      sheet.
- [x] **5.5.3 — The pre-record check** (Claude). One function, in order: shift open and note not
  signed → for ambient, consent granted → microphone permission (`recorder.prepare()`) → select
  this patient → start. Each failure has its own message. iOS refusing the microphone (4c: "Open
  Settings", plus what still works) is never worded like a patient declining.
  - `WorkspaceModel.startRecording` is the one function, used by every Record, Resume and Switch
    and record. `RecordCheck.before` runs the snapshot steps: shift, patient, the recording a
    switch was shown to stop, then the dock's eligibility rules (`RecorderPresentation`), then
    consent. Then `DeviceService.prepareMicrophone()`, the snapshot steps again (the iOS prompt can
    stay up), selection, and start.
  - The microphone is now asked **before** selection, so a refusal stops no other recording.
    The phone storage check stays inside start, after selection, as before.
  - `RecordRefusal` gives each step its own words. The new ones are "No shift is open" and "The
    recording changed before this tap". A missing consent still opens the consent sheet.
  - `MicrophoneNotice` (4c) replaces the plain error wherever `ActionErrors` draws one. It shows the
    banner, a full-width **Open Settings**, and what still works. It says nothing about consent.
    `model.failures` records which failure it is.
  - Fixture `microphoneOff` refuses the microphone.
  - Errors scroll the chart to its top, not the notice's centre, so a tall notice starts below the
    tabs.
  - Each error is announced once (`model.shouldAnnounce`). A text-size change rebuilds the chart,
    and `ActionErrors` would otherwise announce it again.
- [x] **5.5.4 — Record screen** (Claude). RecorderView in its hero size: "Recording for", the
  patient label in the largest type, mode, elapsed time, **Pause**, **Switch patient**. The
  elapsed time is computed from the segment's start time in the snapshot. It is not a counter
  that keeps running by itself, so a stopped recorder cannot show a moving clock.
  - `RecorderView` (ErNoteDesign, hero size only; strip and row are 5.5.6) takes plain values.
    The patient comes first, in the new `heroData` role (Large Title, bold, the twelfth role and
    the largest), then the complaint. A status block follows, red only while recording, with the
    pulse, the word, the clock and "Ambient · Encounter 3".
  - The clock exists only for `.recording(since:)`. It is `Text(since, style: .timer)`, with no
    TimelineView and no counter. Stopped, stopping and interrupted show their reason instead.
    Previews and the gallery pass a fixed `now`. Gallery: `-ErNoteDesignGallery recorder`.
  - VoiceOver reads two elements: the heading "Recording for RM 7, <complaint>" (`recorderHero`)
    and the status (`recorderStatus`). "Recording for" is not a visible eyebrow, per the 5.1
    finish review. The bar has no title, because the hero already names the patient.
  - `RecordPresentation` maps the recorder, never the phase. Recording, stopping and interrupted
    use the workspace dock's rules: Pause and Switch patient, or Recover. Stopped leads with
    Resume or Switch and record (via the pre-record check), with its reason. When consent
    blocks it, Use solo dictation is offered.
  - `Route.recorder` sits above the chart (`Router.showRecorder`). Every start opens it: the
    workspace dock, the mismatch banner, the consent sheet's dock and the switch sheet. Back
    leads to the chart, on the tab it was left on, and then to the board.
  - The live strip is hidden on that patient's record screen.
  - **5.5.7 follow-up:** Pause keeps the visit open and replaces the clock with the encounter's
    audio progress.
  - **Verification:**
    - `RecordCheckTests`: 16 hosted tests. `RecorderViewTests`: 3 design tests.
    - Hosted, final run: RecordCheck, WorkspaceModel, SwitchPatient and WorkspacePresentation,
      66 tests (1 skipped). An earlier run with ConsentPresentation, Shell and WorkspaceActions
      added: 89 (1 skipped). Design package: 50 tests (2 skipped).
    - New `ShellTests`, light and dark, with the audit:
      - `testRecordScreenNamesThePatientAndPauseStopsTheClock` passes. That is 2 of 2 runs since the
        clock became `Text(.timer)` and the hero became two elements. Before that it flaked.
      - `testMicrophoneRefusalNamesTheSettingAndStopsNothing` passes every functional assertion,
        but **fails the audit's text-size sweep**. Every text on the chart is flagged, including
        texts this step didn't touch (Recording RM 7, Left ankle injury, the tabs). This happens
        whether the test runs first or after warm tests. A bisect was inconclusive: the banner alone
        passed once and failed once. Open for the 5.5 gate.
      - OPEN SETTINGS and WHAT STILL WORKS are in `clippingAccepted`, like the consent card's
        headers: the capture shows both whole, and the same full-width `ActionButton` wraps
        GENERATE MDM onto two lines at the largest size. The largest-text layout of the notice
        itself is unverified.
    - Updated for the new screen, all passing: `testSwitchAndRecordFromAChartStartsThatPatient`,
      `testDeclinedPatientIsRecordedSoloWhileAnotherRecordsOnDeviceCore`,
      `testMismatchFollowsTheChartUntilExplicitSwitch`. Also passing:
      `testARecordingThatCannotStartSaysWhatStopped`, `testGalleryAccessibility`.
    - The workspace audit's first sweep now uses the same exemptions as its repeat.
    - The full suite is deferred to the 5.5 gate.
- [x] **5.5.5 — Level meter** (Both). The hero reads the current segment's mono input from
  `ChunkRecorder` at up to 10 Hz. Silence reads zero. Stopped, stale or absent input hides the
  meter. Swift only, outside the clinical snapshot.
- [x] **5.5.6 — Live strip** (Claude). `RecorderView` adds strip and row sizes. The pinned strip
  shows patient, mode and segment time, except on its own record screen. A tap returns there
  without selecting or resuming. The latest local pause shows “Paused” and any known reason
  without a clock, even when a switch selected someone else.
  - **5.5.5–6 verification:** 23 hosted, 16 design and 4 targeted UI tests passed on Simulator
    with synthetic audio. Physical microphone verification remains open. Full regression at 5.5.
- [x] **5.5.7 — Encounter detail.** Pause and the chart's encounter links open the same detail.
  Recorded, uploaded, transcribed and merged reflect the core's audio status and note flags.
  Relaunch opens the interrupted encounter and **Recover recording** closes it with the microphone
  off. Recovery describes confirmed saved audio and any unfinished tail in words because the
  encounter snapshot carries no per-chunk counts or lost duration. A failed or missing chunk
  remains visible after **Resume** starts a new encounter.
  - 50 hosted tests and seven targeted Simulator UI tests passed, including Pause in light
    and dark, gap and Resume at the largest text size, and real-core relaunch recovery with
    synthetic audio. Full regression remains at the 5.5 gate.
- [x] **5.5.8 — Pause reasons** (Claude). Every reason code the core emits has clinician wording
  in the presenter, including `clinician_pause`, `patient_switch`, `consent_changed`,
  `shift_ended`, the three audio-system reasons, `recorder_failed` and
  `reconciled_interruption`. An unknown code shows "Paused".
  - `Copy.Recorder.pauseReasons` is one table of all twelve codes: `er-ffi` `PauseReason`, and
    the literals in `er-device` `core.rs` and `sync_core.rs`. New in this step: an explicit
    `clinician_pause`, plus `unfinished_segment` and `confirmed_server_boundary`, both of which
    the plan's list missed.
  - `clinician_pause` deliberately reads "Paused", so the clinician's own pause has no reason
    line. `unfinished_segment` uses the interrupted line, because the core sets it only while the
    recorder is interrupted.
  - `confirmed_server_boundary` is new copy: "Stopped: the server already shows this encounter
    ended". Sync sets it when the server has closed a segment the phone thought was still open.
  - **Verification:** `VoiceTests` passed, 12 design tests. They pin each code's wording, and the
    table is checked against that list. Hosted RecordCheck, EncounterDetail and
    ConsentPresentation passed, 36 tests. They include a new record-screen test that runs every
    core code. No UI test was run: the only visible change is the new
    `confirmed_server_boundary` line, and no UI test reaches that state.
- [x] **5.5.9 — Switch and record** (Claude). The switch sheet's second action runs the
  pre-record check for the destination patient. If the destination is not eligible, the old
  recording is already paused and the screen says so plainly.
  - The sheet now passes the recording its banner named (`switchPatient(…, switchingFrom:)`),
    like every other start. If that recording changed before the tap, the start is refused
    with "The recording changed before this tap" before anything is selected.
  - After the selection, `startRecording` runs `RecordCheck` again in place of the old guard,
    which reported every refusal as the generic failure. Each refusal now has its own words. A
    consent gap at that point is a worded refusal (`consentHint`), never the consent sheet,
    which would hide that the first recording stopped.
  - The model's error carries "The recording for RM 7 stopped." once. The alert uses it as is,
    and the RM 4 chart keeps the same words after the alert closes. `Failure.notRecording`
    no longer adds the prefix. The copy keeps "stopped", which matches the banner and the
    `patient_switch` reason. No strings changed.
  - **Verification:** three new `SwitchPatientTests` cover the prefix appearing once, the
    recording changing under the sheet, and the destination becoming ineligible after the
    selection. Hosted SwitchPatient, RecordCheck, ConsentPresentation and WorkspaceModel: 59
    passed, 1 skipped, including the real-core switch tests. UI tests:
    `testARecordingThatCannotStartSaysWhatStopped` now also asserts the chart's line and
    captures it. That test, `testSwitchAndRecordFromAChartStartsThatPatient`,
    `testMissingConsentOpensConsentAndLeavesTheRecordingAlone` and
    `testSwitchPatientOnDeviceCore` passed. The recheck after selection is shared by every start,
    so `testMismatchFollowsTheChartUntilExplicitSwitch` and
    `testDeclinedPatientIsRecordedSoloWhileAnotherRecordsOnDeviceCore` were run too, and passed.
    Full regression is at the 5.5 gate.
  - Open: a microphone refusal from the sheet is still a plain alert ("Patient not switched"),
    not the 4c notice with **Open Settings**.
- [x] **5.5.10 — Remove the fixture-only "waiting" recorder state, or define it** (Both). The
  core has no such state. Either delete it from Swift or record a decision to add it.
  - **Decision (2026-12-19): deleted.** Part 0 added the state before the core existed, from the
    Phase 5 brief's "paused/waiting" preview. Each meaning it could have is already in core data:
    - waiting on upload, transcript or merge: the pipeline statuses;
    - waiting for the microphone: Paused with an audio-system reason, or Unavailable;
    - waiting for results: Idle ("Between encounters"), and "New results" when the MDM is stale.
  - Swift `RecorderStatus` now has exactly the core's six cases. Removed with it: the fixture
    scenario and its **Waiting** menu item, the "Waiting" row status and processing ring, the
    Record hint branch, and `recorder.waiting` (key and string). The Part 0 doc is left as history.
  - **Verification:** `VoiceTests`, 12 design tests, including the key/table match.
    `FixtureDeviceServiceTests`, 4 tests. Hosted PatientRow, WorkspaceActions (the full
    combination sweep), WorkspaceModel, RecordCheck, BoardPresentation and
    WorkspacePresentation: 68 passed, 1 skipped. No UI test was run, because none uses the
    Debug preview menu.
- [x] **5.5.11 — Tests** (Claude). Hosted tests with the synthetic audio input for the
  pre-record check and the recorder presenter. UI tests for **path B** (consent declined → solo)
  and **path C** (pause, switch, return).
  - `RecordCheckTests.testAmbientStartAndRevocationOnDeviceCore` runs the workspace command
    against an isolated Rust store and a synthetic tone. Unknown and declined consent leave
    the input unopened. After a grant, the presenter shows the segment's clock and Pause.
    Revocation releases the input, clears the meter and clock, and blocks ambient Resume.
  - **Path B** (`testPathBDeclineThenRecordSoloOnDeviceCore`, dark) checks the disabled
    Record button and reason, takes the one-tap solo offer, verifies the decline is still
    selected and records encounter 1 in solo mode.
  - **Path C** (`testPathCSwitchPauseReturnAndResumeOnDeviceCore`, light) checks that the
    second visit needs its own consent while the first still records. Switch and record
    starts the second visit. After Pause and Select only, the first visit shows its switch
    reason and retains its grant. Resume records encounter 2 on that visit.
  - Both UI tests use `-ErNoteTestCore` and keep screenshots in the test result. The meter
    exposes a frequently updated, read-only value. On iOS 27.2 the live text sweep reported
    clipping across visibly intact labels. The two paths run the other accessibility checks
    live. The existing fixture recorder runs the full audit in both appearances, and
    `RecorderViewTests` measures the meter with steady input at standard and largest text.

**Gate.** On the Simulator with the real core and synthetic audio: ambient cannot start without
granted consent; decline offers solo and solo records; revoking consent while recording pauses
it; switching patients pauses the first and never carries consent; a killed app relaunches to a
recovery card, not a running clock. Paths B and C pass as UI tests.

**Gate run (2026-12-20).** The 5.5 recording checks passed on iPhone 17 Simulator,
iOS 27.2, Xcode 27.2 (27B52), with synthetic input. Both paths passed individually
and in the full run. `testRelaunchRecoversTheEncounterWithoutRestartingTheMicrophone`
verified recovery after termination and explicit Resume. No physical microphone was used.

`bash scripts/check-apple-shell.sh` ran in a clean temporary checkout with the 5.5.11
changes. The bridge check, design literal check, watchOS package build and all six
Debug/Release builds passed. Design tests had 50 passes and two gallery skips. Hosted
tests had 159 passes and six skips (physical device, microphone, scripted kill drill
and three server drills). The UI suite had **44 passes and 10 failing cases**.

- Two navigation tests passed on a targeted rerun after changing how they reach
  rows behind the dock. `testMismatchCanPauseFromLockedChartWithoutSelectingIt`
  uses the Signed filter. `testUnfinishedStopBlocksRecordingUntilSomeoneIsSelected`
  scrolls the row clear of Add patient and verifies the chart before opening Switch.
  The full suite was not repeated after these test-only changes.
- Eight existing accessibility audits failed again on the same build. Dynamic Type
  findings included the recording strip on the roster, offline board, consent sheet,
  switch sheet, closeout, draft workspace, patient workspace and microphone refusal.
  Clipping and contrast findings also remain open. See 5.10.2.
- The [overall Step 5 gate](#step-5-gate-checklist) remains open. The local-server
  lifecycle, result review, template persistence, separate export, account binding,
  complete state and accessibility checks and Joey's walkthrough still need evidence.
  The consent wording remains pending counsel review under R12.

### Substep 5.6 — Chart data and results

**Goal.** The clinician can put the whole objective picture on the note by hand, and read it
back with its source and freshness. This is the input the MDM is generated from.

**Why here.** It needs only the workspace frame and the form kit. It makes path D (no recording
at all) work, which is the product's main value claim.

- [x] **5.6.1 — DataRow** (Claude). One row for all seven categories: symbol, name, detail,
  value and unit in monospaced digits, time, a flag with a word (abnormal, critical), and small
  badges for source ("entered by hand"), "needs review" and "stale".
  5.4.6 built the first cut (`DataRow`, `DataCategoryToken`, `DataFlagToken`) with the symbol,
  the category word, the entry and the flag. This task adds the value and unit column and the
  badges, and uses it on the Chart data tab.
  - **Row.** Optional `value`, `unit`, `detail`, `time` and `badges`; the Overview call is
    unchanged. The value trails the name (`.data` role) and stacks at large sizes; time joins
    the category line. `DataBadgeToken`: review and stale are caution chips, "Entered by hand"
    is a quiet symbol and word (a chip on every row out-shouted the flags). `FlowLayout` moved
    to `Frames/` so badges wrap on watchOS too.
  - **Mapping** (`ChartDataPresentation`). A summary shaped like the core's result line
    ("name: value unit [abnormal]") is split into the name and the core's own figure text;
    any other shape is drawn whole. Only source `"manual"` reads "Entered by hand". An untimed
    result draws no time; untimed context says "Time unverified"; a time not today has its date.
  - **Tab.** Chart data draws every entry as a `DataRow`. Grouping, the source line and the
    empty state stay with 5.6.2, the forms with 5.6.3.
  - **Open.** The real core sends medications and diagnoses as source `"unspecified"`, so
    they show no source; the `chartData` fixture marks them `"manual"`. The gate's "each row
    shows its source" needs that decided. Vital names arrive as `HeartRate` (Rust `Debug`). The
    Overview change feed still passes the whole summary, so a real abnormal lab there reads
    "… abnormal" beside the Abnormal badge.
  - **Tests.** Passed: `EncounterRowTests`, `VoiceTests`, `ContrastTests`, `SymbolTests`,
    `WorkspacePresentationTests` (including a check against the real core), and UI tests
    `testEncounterAndDataRowAccessibility`, `testWorkspaceTabsCountAndAreRememberedPerPatient`,
    `testRegisteredPatientStartsEmptyAndAddDataOpensTheForms` and
    `testMismatchFollowsTheChartUntilExplicitSwitch`. `testWorkspaceAccessibility` fails without
    this change too (the paused strip at large Dynamic Type sizes; 5.10.2). Full suite deferred to the 5.5 gate.
- [x] **5.6.2 — Chart data tab.** Counted headings show populated categories in order
  (labs, imaging, vitals, medications, diagnoses, history, treatments, data reviewed).
  Context follows structured entries within each group. Unknown flags stay unmarked.
  “No chart connection. Entries are entered by hand.” stays with the tabs, which scroll at
  accessibility sizes. Empty charts use 6e. The existing forms remain until 5.6.3.
  - **Tests.** 33 targeted unit tests and 3 UI tests passed on the iPhone 17 Simulator.
    Full regression deferred to the 5.6 gate.
- [x] **5.6.3 — Add clinical information.** One patient-scoped sheet for labs, imaging,
  seven vital signs, ED or home medications, diagnoses and reviewed data with common starts.
  Back and failed saves keep drafts. Save returns to the picker for another entry. Done
  returns to Chart data.
  - **Tests.** 23 targeted unit tests and 3 UI tests passed on the iPhone 17 Simulator,
    including repeat saves on the local core. Full regression deferred to the 5.6 gate.
- [x] **5.6.4 — Pasted and manual context.** Add data → Chart context accepts typed or
  pasted text in all seven categories, including history and treatments. Source is required.
  Clinical time is optional and review is explicit. Tap a context row to edit. A version
  conflict reloads the latest entry and explains that the edit wasn’t saved.
  - **Tests.** 29 targeted unit tests and 4 UI tests passed across iPhone 17 and 18 Pro
    Simulators, including focused reruns after navigation fixes. Verified conflict handling
    and persistence on the local core. Full regression deferred to the 5.6 gate.
- [x] **5.6.5 — Disposition.** Add data → Disposition saves or replaces Discharge, Admit,
  Transfer, AMA or LWBS through `setDisposition` for the viewed visit. Only the selected
  fields are validated. Chart data shows the saved disposition separately from counted entries.
  - **Tests.** 33 targeted unit tests and 4 UI tests passed on iPhone Simulators, including
    local persistence and replacement. Full regression deferred to the 5.6 gate.
- [x] **5.6.6 — Signed chart data.** Empty and populated charts explain that results can
  no longer be added. Saved entries stay readable. Signing also locks an open entry sheet.
  - **Tests.** 23 targeted unit tests and 4 UI tests passed across iPhone 17 and 18 Pro
    Simulators, including a context-edit rerun. Full regression deferred to the 5.6 gate.
- [x] **5.6.7 — New and corrected results.** The board and Chart data tab flag results in
  the draft change list and explicit corrections. Corrections take priority and retain the
  “Corrected” marker after review. Fixture-driven until Step 7B.
  - **Tests.** 49 targeted unit tests and 4 UI tests passed across iPhone 17 and 18 Pro
    Simulators. Full regression deferred to the 5.6 gate.
- [x] **5.6.8 — Tests.** Hosted tests cover field validation and grouping after reopening
  the Rust store. Path D enters all eight categories and a disposition without recording,
  then checks them after relaunch. The HTTPS drill reads the visit from a second empty store.

**Gate.** Path D's data entry works on the real core for every category, survives relaunch, and
syncs to the local server. Each row shows its source.

**Gate run (2026-12-21) — open.** Path D passed on iPhone 17 Simulator. The local HTTPS
drill confirmed seven events in a second store (three results, medication, diagnosis,
reviewed data and disposition). History and treatment remain device-only under
`local_only_context`. Medications and diagnoses report `unspecified`, and reviewed data
has no row source.

Bridge, design checks and all six builds passed. Design tests had 52 passes and 2 skips.
After seeding the signed fixture’s context ID and time, the hosted rerun had 186 passes
and 7 skips. UI had 53 passes and 9 failures. The keyboard-focus case passed on rerun.
Eight existing accessibility audits remain open under 5.10.2.

### Substep 5.7 — Note, MDM, review, sign and export

**Goal.** From "there is enough to generate from" to a signed note on the clipboard.

**Why here.** It consumes everything before it. It shares its two main parts — the section card
and the document reader — with derived documents, which follow immediately.

- [x] **5.7.1 — Note tab.** Six cards in order (HPI, Review of systems, Physical exam,
  Results reviewed, Medical decision making, Disposition). Generated sections show versions
  and known sources. Reviewed entries and structured disposition have no generated provenance.
  The draft banner clears at review. Empty notes explain the next step. **Set disposition first**
  opens the visit’s form and returns to Note.
  - **Tests.** 32 targeted unit tests and 6 UI tests passed on the iPhone 17 Simulator.
    Full regression deferred to the 5.7 gate.
- [x] **5.7.2 — Generate MDM** (Claude). The button, its guard (the same conditions as the core:
  no recording in progress, something to generate from), and the job states drawn with
  PipelineMeter steps: queued, running, done, failed, waiting for a connection. While it runs,
  the MDM card shows the generating state and the clinician can leave. Fixture-driven until the
  Step 7A device command exists; then the capability turns on.
  - `DeviceService.requestMDM` and `PatientView.mdmJob` are new. The job statuses are the server's
    `queued`, `running`, `done` and `failed`, plus the phone's own `waiting_for_connection`.
    Only the fixture implements the request. It records the request and generates nothing.
    Without the command, the default refuses and `mdmRequest` stays off, so Release and the
    local core still say "not available in this build". Step 7A fills both.
  - Generate selects no one and leaves any recording alone. It lands on the MDM card, which
    draws Sent, Generating and Ready (the PipelineMeter bar), what the state means, and when
    the MDM was requested. Earlier text stays above the steps. A request still on the phone says
    "On this phone", never "Sent", here and on the board. A done request is the draft itself;
    done before the draft syncs says it is coming. A failure is final and shows fixed words,
    never the server's error, so Generate is offered again.
  - The guard is unchanged from 5.4.1 (Idle, evidence, no open request). A request waiting for
    a connection names that. A pending stop on another visit does not block it; 7A confirms.
  - Fixture scenario `mdmFailed` (RM 4). `mdmRunning` now also carries a running job.
  - **Tests.** 75 targeted unit tests (1 pre-existing skip), 54 design tests (2 skips) and 4
    fixture tests passed. Seven UI tests passed on the iPhone 17 Simulator, including the new
    request and failure paths. The `audit` helper's new `beside:` lets
    `testWorkspaceAccessibility` treat text under either dock button as covered. Without the
    old caption, the last tile row now sits half under both buttons. It and `testMicrophoneRefusalNamesTheSettingAndStopsNothing` still fail on
    the recording strip's Dynamic Type and clipping findings, exactly as on the base commit
    (5.10.2). Full regression deferred to the 5.7 gate.
- [x] **5.7.3 — Stale draft and candidate.** Note shares Overview’s change feed. In
  `staleDraft` (RM 12), **Compare MDM drafts** shows both versions and sources. Only
  **Use the new draft** replaces the MDM. **Keep the current one** dismisses the offer
  and retains the changes. Later edits block acceptance. Fixture-only until Step 7B.
  - **Tests.** 18 app unit tests, 12 design copy tests and 6 UI tests passed on iPhone 17
    Simulator, including a focused rerun. Full regression deferred to the 5.7 gate.
- [x] **5.7.4 — Review note.** On Note, **Review note** opens one section at a time with
  its sources. **Mark ready to sign** calls `reviewReady` for the viewed visit. A missing
  MDM, open encounter, pending transcript or unsaved stop disables it and explains why.
  - **Tests.** 16 app unit tests, 12 design copy tests and 8 UI tests passed on iPhone 17
    Simulator after focused reruns. The disposition test passed unchanged in isolation.
    Full regression deferred to the 5.7 gate.
- [x] **5.7.5 — Section editor.** **Review note** edits all six sections on fixtures with
  `sectionEditing`. Saves preserve sources, reject stale edits and require review again.
  Leaving with unsaved changes requires confirmation. Signed notes stay read-only.
  The real core keeps **Scratch note — not part of the exported note** until Step 7B
  adds durable section edits, sync and export.
  - **Tests.** 28 app unit tests, 12 design copy tests and 7 targeted UI tests passed
    across iPhone 17 and 18 Pro Simulators after focused reruns. Full regression
    deferred to the 5.7 gate.
- [x] **5.7.6 — Sign sheet.** Shows the patient, note version, sources and lock warning.
  One checkbox enables **Sign**. Device interface 6 rejects a changed version and signs
  locally, including offline. The sheet and Note show the signature as queued until sync
  reads back that visit’s Sign event from the server.
  - **Tests.** 3 Rust unit tests passed. On iPhone 18 Pro Simulator, 14 app unit tests,
    12 design copy tests and 4 targeted UI tests passed. Full regression deferred to the 5.7 gate.
- [x] **5.7.7 — Signed note and export.** A signed Note tab lists what works and what is
  locked. **Copy note** and **Share** open the exact `exportNote` text in DocumentReader. The
  copy stays on this phone and expires after 10 minutes. The sheet says so, and that nothing was
  sent to the EMR. Share leaves out the system Copy, which has neither limit. An unsigned note
  can't be exported.
  - The device core printed results as Rust debug text. It now uses the server's readable lines.
  - **Tests.** 1 Rust unit test passed. On iPhone 17 Simulator, 75 app unit tests (1 skip),
    including the exact text and AI disclosure line from the real core, and 10 targeted UI tests
    passed, the 4 signed-note ones again after final fixes. 53 design tests (2 skips) passed
    on iPhone 17e Simulator. Full regression deferred to the 5.7 gate.
  - ErNoteDesign stopped building for watchOS at 5.7.4 (`NoteSectionCard` uses
    `DisclosureGroup`). Fixed in 5.7.9: the card is iOS only.
- [x] **5.7.8 — Sync and activity, and conflict review.** The board's sync pill now opens
  **Sync and activity**: queued and unconfirmed changes, last successful sync, audio waiting to
  upload or transcribe, and links to encounters whose audio needs checking. **Sync now** says why
  it is waiting. Each visit with held changes opens its own review: what the change was, when, and
  why it no longer fits. **Discard this change** confirms first, naming the visit and the change.
  Nothing is merged automatically.
  - The device core (bridge interface version 7) now lists every held change on the phone with its
    kind, text and reason, including visits from ended shifts, which it already counted.
  - Closes the 5.4.1 gap: a held change disables edits, recording, consent and signing on its own
    visit, with the reason, and the chart links to the review. Pause is never blocked.
  - **Open: a held recording can't be discarded.** The segment stays in the visit's capture audit,
    so the server would refuse the audit (`audit_segment_mismatch`) and the visit's audio would
    never upload. The core refuses the discard and the screen says so. The visit stays held until
    the core can also retire the segment.
  - **Tests.** 60 Rust tests (`er-store`, `er-device`, `er-ffi`) and the bridge script passed.
    On iPhone 17 Simulator, 227 app unit tests (7 skipped), 54 design tests (2 skipped), 8
    ErNoteKit tests and 8 targeted UI tests passed, including audits and the largest text size.
    `testOfflineBannerSitsUnderTheRecordingStrip` failed only on the recording strip's text
    size and clipping, the open 5.10.2 item. No hosted test yet maps a real held change from
    Rust to Swift. The full regression waits for the 5.7 gate.
- [x] **5.7.9 — Tests.** Hosted tests cover the note and sign presenters, and
  `testEveryNoteStateIsDrawn` draws the real Note tab in 18 states. Two **path E** UI tests take
  a result that arrives after the draft through to a signed note: one accepts the new draft, one
  keeps the current one. `testAnMDMThatArrivedBySyncIsReviewedSignedLockedAndExported` runs the
  real core against the local HTTPS server.
  - **Fixed: an MDM that is generated but not yet synced.** The Note tab said it hadn't been
    generated and left **Generate MDM** on. It now says the draft arrives at the next sync, and
    the button is off with that reason.
  - **Open: path A.** The phone can't request an MDM until Step 7A is wired. The drill requests
    it from the server directly. Path A moves to 5.10.3.
  - **Open for Step 7A: a second MDM.** If a newer MDM is generated but not yet synced, the old
    draft still looks current. The job carries no version to compare with the draft's.

**Gate.** On fixtures: every note state is drawn and path E passes. On the real core: review and
sign work for a note whose MDM arrived by sync; the signed note is read-only everywhere; export
text matches the core's output exactly.

**Gate run (2026-12-26).** All gate conditions passed on iPhone 17 Simulator, iOS 27.2,
with synthetic data and mock providers. The full UI suite is not green (below).

- **Fixtures.** The 18 note states were drawn and their pictures reviewed. Both path E tests passed.
- **Real core.** The MDM came from the server's worker and reached the phone by sync. It was
  reviewed and signed there. Signing a stale version was refused. After signing, 12 kinds of
  change were refused on two phones, with nothing stored. The export text was identical on the
  phone, the server and the second phone.
- **Regression.** Rust: 444 passed, 1 ignored. App unit tests: 231 passed, 8 skipped (five server
  drills, device, microphone and kill drill). The five server drills passed separately against
  the local server. Design tests: 54 passed, 2 skipped. The bridge check, design literals, watchOS
  package build and all six Debug/Release builds passed.
- **`check-apple-shell.sh` did not finish.** It stopped at the unit tests, where
  `testKillMidChunkIsRecoveredFromTheFiles` failed while the Mac was sleeping on battery. That
  test then passed 5 of 5 repeats and the full unit rerun. The UI suite was run separately, in
  parts. The script can't pass until the audits below are fixed; a clean-tree pass is owed to 5.10.3.
- **UI suite: 77 of 85 passed**, counting reruns. The keyboard-focus case passed on rerun.
  `testEncounterRowsStateWhereTheirAudioIs` was tapping the dock over the third row; it now
  scrolls the row clear first. The other eight are the same accessibility audits that failed at
  the 5.5 gate (5.10.2), all on screens older than 5.7:
  - Text size, and usually clipping, on the recording strip, in all eight.
  - Contrast on text partly hidden by a pinned dock, in three. The colors themselves are fine.
  - Text size on nearly every line of the consent sheet, in both runs. No earlier record shows
    whether this is new, and the cause is not known.

### Substep 5.8 — Templates, saved prompts and derived documents

**Goal.** The clinician can shape how sections are written, keep reusable prompts, and get a
separate document — an admission message or discharge instructions — without touching the note.

**Why here.** The editor is forms from the form kit. The derived document is a section card and
the document reader from 5.7. Almost nothing new is built.

- [x] **5.8.1 — Settings root.** The board's gear opens **Settings**, with or without an open
  shift. It shows the account, links to **Sync and activity** (in that screen's words) and
  **Templates and saved prompts** (counted by kind), then the version and build mode. It has no
  switches. **Shift options** now holds only shift actions and shows only while a shift is open.
  - Debug builds add **Development connection**, **Component gallery** and a new **Diagnostics**
    screen: codes, counts and shortened IDs, never clinical text or a token.
  - The account reads **Not signed in** in a build without sign-in (5.9.1).
  - **Open: the appearance override.** 5.1 left it to 5.9, but no 5.9 task lists it. Release
    builds can't change it yet.
  - **Tests.** 57 app unit tests and 28 design tests passed across iPhone 17 and 18 Pro Simulators.
    On iPhone 18 Pro, 7 of 8 targeted UI tests passed, including the largest text size and the
    audit in both appearances, after a focused rerun: it first timed out on an overloaded Mac. `testFivePatientsAndReadWithoutSwitching` failed only on the recording
    strip's text size and clipping, the open 5.10.2 item. The Release build passed. Full
    regression deferred to the 5.8 gate.
- [x] **5.8.2 — Template and prompt list.** **Section templates** in note order, then **Saved
  prompts** by kind. Each row shows its name, version and **Default** when it is one; a prompt named
  differently from its kind also shows the kind. Each group has its own add action.
  - The fixed line reads "Saved on this phone. This build doesn't use them when it drafts a note."
    The second sentence goes when Step 7B applies templates.
  - New fixture: `savedDefinitions`.
  - **Tests.** 67 app unit tests (1 skipped) and 13 copy tests passed. 4 targeted UI tests passed on
    iPhone 17 and 18 Pro Simulators, including the audit in both appearances and the largest text
    size. The Release build passed. Full regression deferred to the 5.8 gate.
  - The unit pass is from a clean build folder. Build and test **ErNoteSmoke** in one step, as the
    gate script does: building **ErNoteUITests** in between made one storage-low test fail.
- [x] **5.8.3 — Editor.** A row or add action opens one sheet: section or kind (fixed after the
  first save), name, instructions and **Default**. **Save** adds a version. **Duplicate** opens the
  copy in place. An old version is read first, then **Restore** saves it as the newest. The fixed
  line reads "Saving does not run generation or change any note."
  - **Decided: a default covers one section.** HPI and Physical exam templates can each have one.
    Prompts keep one per kind. The switch names the default it replaces.
  - **Decided: Restore brings back the name and text only.** It used to bring back the old default
    choice too, which could change the default without saying so.
  - Both rules are in `er-device`, so rebuild the XCFramework. The bridge interface is unchanged.
  - A template's name is now separate from its section. Templates saved earlier still open and save.
  - `LabeledField` gained `wraps`, so a long name isn't cut at large text sizes.
  - **Open: removing one.** The core can archive a template or prompt, but no task adds the action.
  - **Tests.** 36 device-core, 10 bridge, 103 app unit (1 skipped) and 56 design tests (2 skipped)
    passed. 6 targeted UI tests passed across iPhone 17 and 18 Pro Simulators, including the audit in
    both appearances and the largest text size. The Release build passed. Full regression deferred to
    the 5.8 gate.
- [x] **5.8.4 — Run a saved prompt.** On a signed note, **Run a saved prompt** opens a sheet of
  saved prompts with none chosen. The request gets its own card on Note, under **Separate
  documents**: Sent, Generating, Ready, then the text with its prompt and note versions. The note's
  sections follow under their own heading, and the text for **Copy note** is unchanged.
  - Running a prompt never selects the visit, so another patient's recording continues.
  - A prompt with an open request can't be run again. Running a failed one replaces its card;
    finished documents stay.
  - With no saved prompts, the sheet leads to the prompt editor.
  - **Fixture-driven until Step 7B.** `runPrompt` and `derivedDocuments` are Swift only. On the real
    core the button is disabled and says "Saved prompts can't run in this build."
  - New fixture: `derivedDocumentFailed`. `derivedDocumentReady` now runs a prompt to the end.
  - **Tests.** 106 app unit (1 skipped), 4 fixture and 14 design tests passed. 17 targeted UI
    tests passed across iPhone 17 and 18 Pro Simulators, including the largest text size. The sheet's
    audit passed in both appearances without a recording strip, whose text size and clipping are the
    open 5.10.2 item. The document cards were audited for contrast only. The Release build passed.
    Full regression deferred to the 5.8 gate.
- [x] **5.8.5 — Derived document.** Each finished document on Note shows its status
  (**Not reviewed**, **Reviewed**, **Copied** or **Shared**) with the time when available,
  then its versions. It opens DocumentReader in a sheet headed by the prompt, its version and the
  note version, with the fixed line "This is a separate document. The note is unchanged."
  - **Decided: review comes first.** **Mark as reviewed** follows the text. **Copy** and **Share** are
    off until then, with the reason beside them.
  - Copy has the note's limits: this phone only, 10 minutes, nothing sent to the EMR. A share counts
    only when it finishes.
  - If the note is reopened or changes, the document can be read but not reviewed, copied or shared.
  - **Fixture-driven until Step 7B**, which must store the review and export with the document.
    `closeoutComplete` now has a finished document.
  - Review and export labels wrap. At accessibility sizes, copying scrolls to the receipt
    so the confirmation stays visible above the dock.
- [x] **5.8.6 — Tests.** Path F relaunches the real core and checks the default HPI template,
  its edited instructions and the original version. Path G runs **Discharge instructions** on
  fixtures, reviews and copies the new document, then compares the full signed note before
  and after. The earlier document stays unreviewed.

**Gate passed (2026-12-31).** Paths F and G passed on iPhone 17 Simulator, iOS 27.2, with
synthetic data. All 16 affected UI tests passed including reruns, both reader audits and the
largest text size. Unit tests passed across Rust (46), the app including fixtures (268, 8 skipped)
and design (54, 2 skipped). The 40 focused tests passed again after the reader changes.

### Substep 5.9 — Sign-in and account scope

**Goal.** A Release build opens with a real account, binds the local store to it, and keeps
working when the session expires mid-shift.

**Why late.** Debug builds already reach a server through the development connection, so no
earlier substep waits on this. It also depends on Cognito values that come from Zach's AWS
track; the screens and the token plumbing can be finished before those exist.

- [x] **5.9.1 — Sign-in screen and session states** (Claude). What the clinician sees depends on
  the session:
  - **Signed out.** The app shows only a sign-in screen: username and password. No patient
    information is visible until they sign in.
  - **Signed in.** The app works as normal.
  - **Session expired.** The clinician can keep working on what is saved on the phone. A sign-in
    sheet (mockup 2h) slides up over the screen they were on. It lists what still works, what waits
    until they sign in, and how much is queued to send. They choose **Sign in** or **Keep working
    offline**.
  - **When the sheet appears.** It opens by itself once each time the session expires. If another
    sheet is open, it waits for that one to close, so typed text isn't lost. After **Keep working
    offline**, the clinician can still sign in from the sync banner, Sync and activity, or Settings.
  - **Account turned off.** The same form, with a notice to contact the administrator.
  - `AccountSession` holds the state. The app owns it, because 5.9.3 picks the store from the account.
  - **Stub only until 5.9.2.** `-ErNoteSession <state>` draws each state in Debug. Release has no
    sign-in yet: it opens as before, and Settings says so.
  - **Mockup 2h is stale on signing.** Signing works offline, so the sheet lists it under what works.
  - **Decided for now: a disabled account.** An open workspace stays open, so a live recording is never
    hidden. At launch nothing opens. Access to local notes after that is a Step 9 policy.
  - **Owed to 5.9.2:** report an expired login and a disabled account to `AccountSession` (the core
    gives both, and a token timeout, the same status), and clear the core's old refusal after sign-in.
  - **Open for 5.9.5: MFA.** The pool requires a TOTP code outside the staging exception, and new users
    may have to change a temporary password. Neither step has a screen. `SignInResult` has room for them.
  - **Tests.** 41 app unit and 56 design tests (2 skipped) passed. 14 targeted UI tests passed on iPhone 17
    Simulator, including expiry behind an open sheet, the sign-in audit in both appearances and the
    largest text size. The Release build passed and contains no stub. Full regression deferred to the
    5.9 gate.
- [ ] **5.9.2 — Token source** (Claude). An Amplify-backed fetch inside the existing
  `BoundedTokenSource` (bounded wait, never on the main thread, typed timeout). Access tokens,
  not ID tokens. Keychain items readable after first unlock so sync can run while the phone is
  locked.
- [ ] **5.9.3 — Account binding and store scope** (Claude). After sign-in, call `/v1/me`, build
  the sync configuration from the server's answer, and open the core with a scope derived from
  that account in place of the fixed `"synthetic-development"`. A relaunch with no network opens
  the last account's store without a token. A scope mismatch shows the existing "different
  account" message and opens nothing.
- [ ] **5.9.4 — Sign out and account switch** (Claude). Closing the old core first. If anything
  is unsynced, the sheet says how much and offers **Sync first** or **Sign out and keep the data
  on this phone for this account**; nothing is deleted silently.
- [ ] **5.9.5 — Amplify configuration and dependency** (Zach). Pool and client values from the
  accepted operator record — never invented. Pin the dependency; re-run the privacy-manifest
  audit (T20) because a new SDK changes it. MFA policy is an open item in the handoff.
- [ ] **5.9.6 — Live sign-in check** (Zach). An approved synthetic Cognito user signs in on the
  Simulator and on the phone, syncs, is revoked, and the next sync shows "sign in to continue".

**Gate.** With a stubbed token fetch: every session state is drawn and a forced refresh (a 401)
completes without hanging. 5.9.5 and 5.9.6 are recorded separately as live evidence, as
`phase5.md` requires for anything that needs real Cognito.

### Substep 5.10 — Accessibility, state audit, tests and the Step 5 gate

**Goal.** Prove the whole thing, and put it in front of Joey.

- [ ] **5.10.1 — State audit** (Claude). A table of every screen against the seven states in the
  [definition of done](#definition-of-done-for-every-screen), each cell linked to a preview or
  marked not applicable with a reason.
- [ ] **5.10.2 — Accessibility pass** (Both). VoiceOver through paths A–C on the phone; the
  largest Dynamic Type size on every screen; Reduce Motion; the automated accessibility audit in
  every UI test. Zach runs the phone pass.
- [ ] **5.10.3 — The five gate UI tests** (Claude). Paths B, C, E, F and G green in
  `check-apple-shell.sh` from a clean tree, plus path A against the local server.
- [ ] **5.10.4 — Release-build honesty check** (Claude). A Release build contains no fixture
  code and shows "not available in this build" for every capability that is off. A script check
  confirms the fixture symbols are absent.
- [ ] **5.10.5 — Retire the old shell** (Claude). Delete the `Form`-based `WorkspaceView`, the
  old `NoteEditor` and `PreferencesView` once nothing references them. Update the source-file
  table in `ios-development.md`.
- [ ] **5.10.6 — Comprehension session with Joey** (Zach). Synthetic cases on the Simulator or a
  development build on the phone: paths A, B, C, D, E and G with no coaching. Record where he
  hesitates, what he taps first, and what he calls things. Feed UI-1 to UI-3 and UI-6.
- [ ] **5.10.7 — Records** (Claude). Write `docs/ops/phase5-step5-implementation.md` in the
  style of the Step 2–4 records. Update `phase5.md` Step 5, `CLAUDE.md`'s iOS paragraph and
  `PRODUCT.md`'s "functional shell" sentence.

**Gate.** The [Step 5 gate](#step-5-gate-checklist) below.

## Order and dependencies

```text
5.0 decisions
   │
   ▼
5.1 design foundation ─▶ 5.2 shell and plumbing ─▶ 5.3 board ─▶ 5.4 workspace
                              │                                    │
                              │                          ┌─────────┴─────────┐
                              │                          ▼                   ▼
                              │                    5.5 capture         5.6 chart data
                              │                          └─────────┬─────────┘
                              │                                    ▼
                              │              (UI-5 decided) ─▶ 5.7 note and sign ─▶ 5.8 preferences
                              │                                                          │
                              └─▶ 5.9 sign-in ───────────────────────────────────────────┴─▶ 5.10 gate
```

- **5.5 and 5.6 can run side by side** once 5.4 is done. They touch different tabs and different
  core commands.
- **5.9 can run any time after 5.2.** Only its two Zach tasks wait on AWS.
- **Step 7A's device command is needed before the gate, not before the screens.** The plan runs
  Step 7 after Step 5, but the Step 5 gate says "simulator lifecycle without CLI intervention",
  and a lifecycle includes an MDM. Recommended: do the small Step 7A slice — a device command
  that requests an MDM with a stable job ID, and job status in the snapshot — while 5.6 is being
  built, so 5.7 can turn the capability on. It is Rust and bridge work and is tracked under
  Step 7, not here. Everything else in 5.7 is built on fixtures.
- **The read-model batch (5.2.2) is Linux-side Rust work** and can start during 5.1.
- **Review status of the approvals track at each substep gate**, as R12 in `phase5.md` asks. The
  consent wording is the item that touches these screens.

## Step 5 gate checklist

From `phase5.md` Step 5, with where each line is met.

| Gate line | Met by |
|---|---|
| Simulator lifecycle without CLI intervention | 5.10.3, path A against the local server (needs the Step 7A slice above) |
| XCUITest: consent decline → solo | 5.5.11, path B |
| XCUITest: pause / switch / return | 5.5.11, path C |
| XCUITest: result review | 5.7.9, path E (fixtures until Step 7B) |
| XCUITest: template persistence | 5.8.6, path F |
| XCUITest: separate artifact export | 5.8.6, path G (fixtures until Step 7B) |
| Workflow comprehension with Joey, synthetic cases | 5.10.6 |
| Accessibility, and empty / loading / offline / error states | 5.10.1, 5.10.2, and the definition of done in every substep |
| Auth: development mode first, then Cognito; store scope bound after sign-in | 5.9; live Cognito evidence recorded separately |
| FFI calls stay off the main actor | Unchanged: every call still goes through `RustDeviceService`'s queues; 5.2.5 keeps views free of service calls |
| Fixture capabilities never appear as connected features | 5.2.4, 5.10.4 |

## Not in Step 5

- Watch controls, Live Activity and lock-screen surfaces (Step 6). Step 5 only makes the shared
  design package importable by those targets.
- Server contracts for MDM refresh, templates applied to generation, and derived documents
  (Step 7B). Step 5 builds their screens on fixtures.
- Assigning or discarding unattributed audio (Step 8). The earlier kit's assignment sheet is not
  built here.
- App lock, privacy cover, retention and deletion (Step 9).
- TestFlight and field checks (Step 10).
- The paste-a-chart MDM path with no roster patient (mockup group 07): undecided in `PRODUCT.md`.
- Full visual polish, custom fonts, textures, light-mode refinement and iPad layout (Phase 6).
- On-device speech-to-text or AI, and a live word-by-word transcript: excluded by hard rule.
