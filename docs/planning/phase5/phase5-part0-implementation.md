# Phase 5 Part 0: Swift service foundation

Updated: 2026-11-09.

This document explains the first implemented portion of Phase 5 Part 0:
the ErNoteKit Swift package, its service interface, the development fixture
adapter, and its tests.

The detailed requirements are in
[the Part 0 implementation plan](../planning/phase5-part0-step1-step2-implementation-steps.md).
This foundation is partial progress toward Part 0, not completion of its
Xcode, simulator, physical-device, or account-provisioning gates.

## 1. What changed

Four files were added:

| File | Responsibility |
| --- | --- |
| [Package.swift](../../ios/ErNoteKit/Package.swift) | Defines the Swift library and test target. |
| [DeviceService.swift](../../ios/ErNoteKit/Sources/ErNoteKit/DeviceService.swift) | Defines presentation data and the interface a screen uses to read and change it. |
| [FixtureDeviceService.swift](../../ios/ErNoteKit/Sources/ErNoteKit/FixtureDeviceService.swift) | Implements that interface with development-only, in-memory synthetic data. |
| [FixtureDeviceServiceTests.swift](../../ios/ErNoteKit/Tests/ErNoteKitTests/FixtureDeviceServiceTests.swift) | Checks patient isolation, invalid identities, manual editing, and preservation of note text. |

The previously proposed WorkspaceModel.swift and NoteEditor.swift files
have not been applied. There is currently no SwiftUI screen, Xcode project,
Rust bridge, database, or server connection in this package.

## 2. Core design: screens depend on an interface

DeviceService is the boundary between the future SwiftUI screens and the
implementation that supplies their data.

A screen should ask the service to perform a command, then read its updated
snapshot. It should not need to know whether that service uses development
fixtures or a Rust core.

The current implementation is FixtureDeviceService. Step 2 will introduce
the Rust-backed adapter. That adapter will translate between these Swift
presentation types and the device core's actual commands and views.

This avoids putting the Rust note state machine into the Swift screens.
The fixture adapter supplies preview data; it is not an implementation of
clinical command validation.

## 3. Package.swift: the dependency boundary

ErNoteKit is a Swift library with one XCTest target. It has no external
package dependencies and no dependency on the Rust workspace.

The manifest declares iOS 17 and watchOS 10 as proposed deployment floors.
macOS 13 is included so the package can be tested on the development Mac;
it does not create a macOS application.

The Swift tools declaration is 5.9. That is the package manifest's minimum
tools version, not a claim about the installed Xcode version or the SDK
required for distribution.

Foundation supplies UUIDs and timestamps. SwiftUI and Combine are absent
from this package, keeping the service/data layer separate from screen
rendering.

## 4. DeviceService.swift: presentation data

### Independent state concepts

Several enums describe different aspects of a patient's workspace:

| Type | Meaning |
| --- | --- |
| ConsentStatus | Whether ambient consent is unknown, granted, or declined. |
| CaptureMode | Ambient capture or solo dictation. |
| RecorderStatus | Unavailable, paused, interrupted, or waiting presentation. |
| ServiceAvailability | A synthetic preview service or an unavailable core. |
| ContextCategory | History, medication, vital, lab, imaging, treatment, or diagnosis. |

Consent, capture mode, and recorder status are separate because they answer
different questions. A patient can have declined ambient consent while the
screen presents solo dictation and a paused recorder.

RecorderStatus is not the Rust NotePhase enum. Changing a fixture's
recorder status does not record audio or advance the domain state machine.

ServiceAvailability currently declares possible availability values.
There is no implemented unavailable-core adapter or application composition
root yet.

### ContextItem

ContextItem is a displayable chart/context entry. It contains:

- A stable identity and category.
- The text to display.
- A source label and observation timestamp.
- Independent flags for review status and stale data.

Source and freshness accompany the content so the future chart screen can
distinguish a synthetic or stale item from a current, reviewed observation.
These fields do not implement EMR connectivity or result reconciliation.

ContextItem's fields are immutable. A changed item is represented by a new
value; the service's replaceContext command replaces the patient's context
array.

### PatientView

PatientView groups the information needed to render one patient's
workspace:

- Identity, display label, and chief complaint.
- Consent, capture mode, and recorder presentation.
- Chart context.
- Editable note text.
- An MDM-staleness flag.
- An optional separate draft.

The identity, label, and complaint are fixed at construction in this
initial interface. The remaining fields can change in a returned view.

The main note and separate draft are distinct fields. A discharge preview
therefore does not need to replace the clinician's note.

The note is currently one String. Structured sections, revisions, merge
rules, and signed-note amendments have not been implemented.

### SavedPreference

SavedPreference holds an identity, section, instructions, and default flag.
It is enough to carry an editable preference through the service boundary.

It does not execute a prompt, generate content, enforce one default per
section, or provide versioned storage. Those responsibilities remain future
device-core and generation work.

### DeviceSnapshot

DeviceSnapshot contains the current shift ID, selected patient ID,
patient views, and preferences.

It is a Swift value describing the current presentation state. It is not
a persisted database checkpoint and is unrelated to the server's
checksum-protected note snapshots.

The data structures conform to Sendable and Equatable where declared.
Sendable describes their suitability for transfer between concurrency
contexts; Equatable allows comparisons in tests and future view logic.
Neither conformance provides persistence or automatic UI notifications.

## 5. DeviceService: commands and ownership

DeviceService is an @MainActor, class-bound protocol.

Main-actor isolation serializes access to this Swift-facing service and
fits its intended use by UI code. It does not make database or network
operations asynchronous. A future adapter must deliberately manage any
expensive work rather than block the UI.

The interface exposes:

- Service availability and recording/generation capabilities.
- A read-only snapshot property.
- Commands for shifts, patients, selection, consent, capture mode,
  context, manual note edits, and preferences.

Commands are declared throwing so a real adapter can report failures
through the same interface. The fixture implements some commands without
throwing because those particular in-memory operations cannot fail.

The snapshot property is read-only through the protocol. In the fixture,
public private(set) allows callers to read state while keeping service
mutations inside the adapter.

Because snapshots are value types, changing a caller's copy does not
update the service. Callers must issue a command to change its state.

DeviceService does not publish changes automatically. The proposed view
model will issue commands and refresh its published snapshot; that view
model is not implemented yet.

## 6. FixtureDeviceService: synthetic state only

The entire fixture implementation is enclosed in #if DEBUG. Release
compilation excludes the class and its preview controls.

The fixture starts with an empty DeviceSnapshot. It does not silently
create patients or a shift during initialization.

Its availability is syntheticPreview, and both supportsRecording and
supportsGeneration are false. A paused or waiting preview never changes
those capabilities.

### Command behavior

| Command | In-memory effect |
| --- | --- |
| startShift | Creates a local shift UUID only if none exists. Repeating it retains the same UUID. |
| createPatient | Creates a patient UUID, appends a PatientView, and selects that patient. |
| selectPatient | Confirms the ID exists, then changes selection. |
| setConsent | Updates only the identified patient's consent. |
| setCaptureMode | Updates only the identified patient's mode. |
| replaceContext | Replaces only the identified patient's context array. |
| updateNote | Replaces only the identified patient's note text. |
| savePreference | Removes a preference with the same ID, then appends the replacement. |

Patient-specific commands resolve the supplied UUID with index(of:).
An unknown identity throws unknownPatient before any mutation.

This lookup is the fixture's identity check. It is not clinical validation:
for example, the fixture does not require a shift before creating a patient
or enforce ambient-consent eligibility. Production rules belong in Rust.

### Preview behavior

PreviewScenario is available only on the concrete Debug fixture, outside
the DeviceService protocol. Ordinary screens can depend on the protocol
without acquiring development scenario-injection commands.

The available scenarios demonstrate:

- Declined ambient consent with solo dictation.
- Paused, interrupted, and waiting recorder presentation.
- A synthetic corrected lab result marked stale and needing review.
- An MDM-staleness indicator.
- A separate synthetic discharge draft.

The corrected-result scenario replaces the context array; it does not
merge a real result feed. Its timestamp is the Unix epoch, making its old
age explicit rather than suggesting a live result.

Scenarios can be combined and do not reset all other fields. They mutate
only the fields named by their scenario. A future preview picker should
make that behavior clear.

## 7. Manual note editing

The user requirement is that manual editing remain available at any point.

updateNote(_:for:) therefore has no consent, recorder, or generation-state
guard. It resolves the patient and assigns the supplied text, including
an empty string when the user clears the note.

Preview changes preserve manual text:

- Stale-MDM preview changes mdmIsStale without replacing the note.
- Discharge preview writes separateDraft.
- Consent, recorder, and chart previews leave the note unchanged.

Manual editing is currently implemented at the service layer, not in a
visible editor. The pending NoteEditor proposal would connect a SwiftUI
TextEditor to this command.

There is no autosave-to-disk, note revision history, server synchronization,
or signed-note amendment workflow yet. The Rust adapter must preserve the
editing requirement while supplying those durable semantics.

## 8. How data flows

### Creating and selecting a patient

1. A caller creates the fixture service and calls startShift.
2. The service creates a local shift UUID if needed.
3. The caller supplies a display label and complaint to createPatient.
4. The service creates a patient UUID and appends a PatientView.
5. selectedPatientID is set to that new UUID.
6. The caller reads the updated DeviceSnapshot to render its state.

The fixture generates local identities only. It does not create a server
shift or establish an account/org binding. Later device work must map the
local shift identity to the server-generated shift identity.

### Editing a note

1. The caller supplies the target patient UUID and replacement text.
2. updateNote resolves that specific UUID.
3. If the UUID is unknown, the command throws without changing state.
4. Otherwise, the identified patient's note field is replaced.
5. The caller reads the snapshot and displays the new text.

The command uses the explicit patient UUID, not whichever patient happens
to be selected. This keeps edit routing independent of navigation state.

### Previewing a corrected result

1. Development controls call preview(.correctedResult, for: patientID).
2. The fixture resolves the patient.
3. It replaces that patient's context with the labelled synthetic result.
4. The result carries source, timestamp, stale, and review metadata.
5. The caller reads the snapshot to show those indicators.

No server event is emitted, no generation is requested, and the patient's
manual note remains unchanged.

### Lifetime of the data

Every mutation currently ends in the fixture's in-memory snapshot. There
is no subsequent database write, Rust call, event publication, or HTTP
request. Destroying the service loses its data.

## 9. Tests and their limits

Four tests were added:

| Test | Intended assertion |
| --- | --- |
| testSelectionAndPreviewStayWithTheirPatient | Selection and preview changes affect the intended patient while recording/generation remain unavailable. |
| testUnknownPatientDoesNotMutateSnapshot | Invalid selection and note-edit identities throw without changing the snapshot. |
| testNoteRemainsEditableThroughoutEveryPreview | Editing works through the protocol before and after every preview; previews preserve previous text, including an intentionally empty note. |
| testPreviewDraftDoesNotReplaceNote | A stale-MDM/discharge preview preserves the manual note and stores the draft separately. |

Tests run on the main actor, matching the service's isolation. They are
Debug-only because the fixture implementation is absent in Release.

They have not been compiled or executed in this session: the Linux host
has no Swift or Xcode installation. Source inspection does not establish
that Apple compilation or runtime tests pass.

On the development Mac, run:

    swift test --package-path ios/ErNoteKit
    swift build -c release --package-path ios/ErNoteKit

The Release build checks the package without its fixture implementation.
It does not prove that a phone, watch, widget, or signed application builds.

## 10. Connection to the existing Rust application

No Rust crate or existing server/CLI behavior changed in this edit.

The new Swift types are presentation types, not replacements for the
existing Rust PatientNote, NoteEvent, CaptureMode, repository, or shift
models. The future adapter must map them explicitly.

In particular:

- Swift recorder presentation is distinct from Rust note phase.
- Snapshot reads do not perform event replay.
- Swift note assignment does not yet create a durable Rust event.
- Fixture preferences do not apply prompts to generation.
- ContextItem is not an EMR adapter or clinical-result ingestion command.

Step 1 will establish the UniFFI boundary. Step 2 will attach a durable
device core and replace fixture mutations with validated Rust commands.

## 11. Remaining Part 0 work

The following parts of the implementation plan are still outstanding:

- The proposed SwiftUI view model/editor and remaining workflow screens.
- A Release composition root that represents unavailable core state.
- Xcode phone, watch, widget, and hosted-test targets and shared schemes.
- Protected Application Support storage bootstrap and backup exclusion.
- Permission text, privacy resources, and build configuration.
- Apple/Rust toolchain verification and the cross-compilation probe.
- Account ownership, signing, physical-device access, and setup records.
- Simulator builds and signed physical-device installation.

The four files documented here establish a service boundary and synthetic
data foundation. They do not constitute a runnable or durable phone app.
