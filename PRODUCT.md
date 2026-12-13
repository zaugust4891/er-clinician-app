# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

Native SwiftUI on iPhone, with an Apple Watch app (`ios/ErNoteWatch`) and a widget / lock-screen
surface (`ios/ErNoteWidget`). Clinical behavior lives in the Rust core, which ships as a UniFFI
XCFramework (`ErNoteKit`). Swift owns hardware and UI; Rust owns clinical rules, persistence and
API I/O (Phase 5 D2/D3). Android and iPad refinement are out of scope for now.

## Users

**Primary: emergency department clinicians.** That means attendings, residents, physician
assistants and nurse practitioners who document ED visits. Each one carries many patients at
once over a shift. A single visit is 5–15 separate interactions spread across hours: the initial
assessment, re-evaluations as results return, consultant calls and the disposition conversation.
They are interrupted constantly and pulled from room to room in quick succession. They often have
no free hand or attention to spare for the phone.

**First real user and validation target: Dr. Joey, an ED physician.** Joey's feedback shaped the
product, and the first real shift is Joey's. Joey's own iPhone and Apple Watch models and OS
versions are the support floor.

The job: get from the conversations and chart data of a whole ED visit to a reviewed, signed,
billable note, with the HPI and Medical Decision Making done. Clinicians today spend 1–2 hours per
shift writing notes. Joey's current workflow is an AI scribe for the HPI, then copying the note
into ChatGPT for the MDM. The product replaces that copy-and-paste loop.

## Product Purpose

E-mDm is ambient clinical documentation built for the discontinuous ED visit. It captures every
interaction across a patient's stay and turns them into one coherent note. It records ambient
audio (with patient consent) or solo dictation. It transcribes on the server and merges each
encounter's summary into the HPI. It then generates the MDM in one button from the accumulated
picture: results, medications, diagnoses, data reviewed and disposition.

Success means a clinician can work a real ED shift with it. Notes are drafted as the visit
happens, the MDM is a reviewed button press rather than a separate writing task, and nothing
clinical depends on the app if it fails.

## Positioning

- **Multi-encounter merging.** Abridge and DAX record one conversation. E-mDm records the whole
  visit and stitches the encounters together: encounter 2 adds to encounter 1 instead of
  overwriting it. Pause and resume is a visit workflow: work on another patient between segments,
  then resume on the same note.
- **MDM from chart data.** Joey called this "the game-changer": the MDM is generated from what
  is already documented plus the objective data. The clinician should not have to say it aloud.
- **Patient-anchored quick switch.** One tap on the phone or watch stops capture for the current
  patient and starts the next. The first patient's note updates in the background.

Joey's Epic and Abridge observations are user research, not verified competitive claims.
Multi-encounter capture alone is no longer treated as sufficient differentiation (Phase 5 §1).
The opportunity is a low-friction ED workflow that uses chart context without making the
clinician repeat it.

## Operating Context

- **The shift.** A shift has a roster of patients, one of them active at a time. Capture is
  ambient or dictation. A note moves through six phases: Registered, Encountering, Idle,
  Finalizing, Pending sign-off, Signed. Signing locks the note.
- **Consent.** Ambient consent is explicit for each patient visit. Unknown, declined or revoked
  consent blocks ambient capture and offers **Solo dictation**, which is clinician-only
  narration. Microphone permission and patient consent are separate things. California is an
  all-party-consent state, and the consent protocol is on the critical path to the first real
  shift.
- **Chart context.** Until there is an EMR read, chart context is entered manually or pasted:
  history, medications, vitals, labs, imaging, treatments and diagnoses. It keeps its source,
  freshness and patient/visit identity. New or corrected results are offered for a *reviewed* MDM
  refresh. The app never replaces the MDM silently.
- **Templates and saved prompts.** Per-section writing preferences, and saved prompts that
  produce separate derived documents (admission message, discharge instructions, custom). Derived
  documents never change the original note.
- **Export.** The EMR (Epic) stays the record of care. The app drafts, and the clinician reviews,
  signs, then copies or shares the note into the EMR. FHIR read is Phase 7; launch and write-back
  are later.
- **Environment.** Hospital Wi-Fi may inspect TLS or put up a captive portal, with cellular as
  the fallback. When offline, events queue on the device and sync later. The app can be killed
  and relaunched mid-shift without losing data.
- **Watch.** The watch shows the patient list, switches patients, starts, pauses, resumes and
  stops, and shows the acknowledged recorder state. The watch microphone is an optional spike,
  not a commitment.

## Capabilities and Constraints

- **Working today (backend and CLI):** event-sourced notes, multi-encounter summarization,
  one-button MDM, disposition / meds / diagnoses / data-reviewed capture, plain-text export, and
  the server worker (Deepgram STT, Bedrock Claude). The device core and sync exist; the SwiftUI
  app is a functional shell (`Form`-based, no custom visual system yet).
- **Required for the first real shift (Phase 5):** watch controls (6A), templates and saved
  prompts with derived documents (7B), reviewed MDM refresh on new results (7B), wrong-patient
  reassignment before signing (8), consent per visit with solo fallback, offline queue, app lock
  and privacy shield, and TestFlight on Joey's devices.
- **Hard rules:**
  - Every generated note is reviewed and signed by the clinician before export.
  - Signed notes are immutable.
  - The microphone never auto-resumes on launch.
  - An interrupted recorder shows a stopped or recovery state, never a running timer.
  - De-identify before every model call.
  - No on-device STT or AI.
  - No live word-by-word transcript in this phase.
- **Domain vocabulary is fixed by the code:**
  - Phases: Registered, Encountering, Idle, Finalizing, Pending sign-off, Signed.
  - Capture modes: Ambient, Dictation (presented as Solo dictation).
  - Dispositions: Discharge, Admit, Transfer, AMA, LWBS.
  - Sections: HPI, Review of systems, Physical exam, Results reviewed, Medical decision making,
    Disposition.
- **Undecided:**
  - The primary quick-switch surface (phone, watch or lock screen) is chosen from dry-run usage.
  - Transcript and derived-document retention (compaction versus the immutable audit trail)
    awaits privacy/legal review.
  - Structured exam capture without verbalizing (G8) is deferred.
  - Whether the standalone paste-in MDM path ships as a product is open.
- **Phase 6** (design polish, dark mode, full visual design system) comes before the first real
  shift.

## Brand Commitments

- **Name:** E-mDm. The Xcode targets (`ErNote`) and the CLI banner ("Zamos") predate this
  decision. "Zamos" in `ui-mockups/` names an earlier exploration, not the product.
- **Voice (starting point, open to revision):** the voice rules in
  `ui-mockups/E-mDm-ui-design-system/Zamos-E-mDm-Design System/readme.md` §3 set the current
  direction:
  - Clinician to clinician. Address the clinician as *you*. The product never says *I* and
    never calls itself an assistant.
  - No exclamation marks and no emoji.
  - Generated text names its inputs ("Synthesized from encounters 1–3").
  - Locks are stated plainly.
  - Failures are described, not apologized for ("Server unreachable. 4 events queued locally.").
  - Numbers come before adjectives.
  - Domain terms are used verbatim.

  The mockup's visual style is **not** a binding commitment. It is unadopted exploration.
- **Required disclosure on exported notes:** "Note assisted by AI documentation tool. All content
  reviewed and approved by signing provider."

## Evidence on Hand

- Dr. Joey's feedback, two rounds, reconciled in `docs/product/doctor-feedback-gap-analysis.md`
  and `docs/planning/phase5/phase5.md` §1. This is the only clinician research so far.
- Earlier design exploration in `ui-mockups/E-mDm-ui-design-system/`: screens, a phone/watch UI
  kit and tokens.
- All data before the Real-Shift Gate is synthetic. There are no real users or customers yet,
  and no testimonials, outcome metrics, time-saved figures, pricing or approvals. Do not fabricate
  any of these. BAAs, the consent protocol and hospital approval are tracked as open in the
  Phase 5 approvals track.

## Product Principles

1. **The clinician signs; the app drafts.** Nothing generated reaches the record without review,
   and nothing changes silently: no MDM replacement and no edits after signing.
2. **Every second of audio belongs to the right patient.** Make the active patient, the capture
   state and the consent state unmistakable. Wrong-patient attribution is a stop criterion.
3. **Work with a glance and a tap, mid-shift.** Assume interruption, a busy hand and divided
   attention. Never require typing or verbal exam dictation to get value.
4. **State is truthful.** Recording, paused, queued, offline and failed are shown as they are,
   with counts. A recorder that isn't recording never looks like it is.
5. **Value doesn't hinge on discipline.** The MDM from chart data must pay off even when
   re-evaluations go unrecorded. Re-evaluation capture stays, but nothing depends on it.

## Accessibility & Inclusion

- Functional accessibility is Phase 5 work, not deferred polish: VoiceOver labels on every
  control and Dynamic Type support.
- Touch targets meet at least the iOS 44 pt minimum. Watch and lock-screen controls must work
  without looking closely.
- Recording and consent state must never rely on color alone.
- Respect Reduce Motion.
