import Foundation
import SwiftUI
import ErNoteDesign
import ErNoteKit

/// Consent, mode and the recorder for one visit, opened from the Overview, from **Create and
/// record**, and from a switch that needs consent first.
///
/// 5.5 replaces it with the consent sheet and the record screen. Until then it keeps every
/// recording control the old Record tab had.
@MainActor
struct RecordingSetupView: View {
    @ObservedObject var model: WorkspaceModel
    let patient: PatientView
    let row: RosterRow
    #if DEBUG
    @State private var generationPreview = "Unavailable"
    #endif

    private var recorder: RecorderPresentation {
        RecorderPresentation(patient, in: model.snapshot, capabilities: model.capabilities)
    }

    var body: some View {
        Form {
            Section {
                PatientHeader(row: row)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Palette.Surface.raised)
                    .listRowSeparator(.hidden)
            }
            Section("Recording") {
                Picker("Ambient consent", selection: Binding(
                    get: { patient.consent },
                    set: { value in Task { await model.setConsent(value, for: patient.id) } }
                )) {
                    Text("Unknown").tag(ConsentStatus.unknown)
                    Text("Granted").tag(ConsentStatus.granted)
                    Text("Declined").tag(ConsentStatus.declined)
                    Text("Revoked").tag(ConsentStatus.revoked)
                }
                Picker("Mode", selection: Binding(
                    get: { patient.captureMode },
                    set: { value in Task { await model.setCaptureMode(value, for: patient.id) } }
                )) {
                    Text("Ambient").tag(CaptureMode.ambient)
                    Text("Solo dictation").tag(CaptureMode.soloDictation)
                }
                Text("Solo dictation means clinician-only narration.")
                    .typeRole(.meta)
                Text(recorder.line)
                    .accessibilityIdentifier("recorderStatus")
                if let hint = recorder.hint { Text(hint).typeRole(.meta).foregroundStyle(.secondary) }
                ActionErrors(model: model, actions: [.recording(patient.id), .mode(patient.id), .consent(patient.id), .recover(patient.id)])
                if patient.recorder == .recording || patient.recorder == .pendingStop {
                    Button("Pause") { Task { await model.pauseRecording(for: patient.id) } }
                } else if recorder.canStart {
                    Button(recorder.action) { Task { await model.startRecording(for: patient.id) } }
                        .disabled(model.isWorking)
                }
                if patient.recorder == .paused {
                    Text("Resume starts a new segment on the same visit.").typeRole(.meta)
                }
                if patient.recorder == .interrupted {
                    Text("The app closed while recording. Recovery keeps every finished chunk and never restarts the microphone.")
                        .typeRole(.meta)
                    Button("Recover recording") { Task { await model.recoverRecording(for: patient.id) } }
                        .disabled(model.isWorking)
                }
            }
            #if DEBUG
            if model.availability == .syntheticPreview {
                Section("Synthetic previews") {
                    Text("These controls change preview data only.")
                    Menu("Preview patient state") {
                        Button("Consent declined → solo") {
                            model.preview(.consentDeclinedSolo, for: patient.id)
                        }
                        Button("Paused") { model.preview(.paused, for: patient.id) }
                        Button("Interrupted") { model.preview(.interrupted, for: patient.id) }
                        Button("Waiting") { model.preview(.waiting, for: patient.id) }
                        Button("Corrected result") {
                            model.preview(.correctedResult, for: patient.id)
                        }
                        Button("Stale MDM") { model.preview(.staleMdm, for: patient.id) }
                        Button("Separate discharge draft") {
                            model.preview(.dischargeDraft, for: patient.id)
                        }
                    }
                    Button("Append synthetic chart categories") {
                        let items = ContextCategory.allCases.map {
                            ContextItem(
                                category: $0,
                                text: "Synthetic \($0.rawValue) example — not clinical data",
                                source: "Synthetic fixture — EMR disconnected",
                                observedAt: Date(timeIntervalSince1970: 0),
                                needsReview: true,
                                isStale: true
                            )
                        }
                        Task { await model.replaceContext(patient.context + items, for: patient.id) }
                    }
                    Picker("Generation preview", selection: $generationPreview) {
                        Text("Unavailable").tag("Unavailable")
                        Text("Offline").tag("Offline")
                        Text("Failed").tag("Failed")
                    }
                    Text("Synthetic generation status: \(generationPreview). Note remains editable.")
                }
            }
            #endif
        }
        // Not "Recording": nothing may be recording here.
        .navigationTitle(Copy.Workspace.recordingSetup)
        .navigationBarTitleDisplayMode(.inline)
    }
}

#if DEBUG
#Preview("Consent unknown") {
    let fixture = FixtureDeviceService(scenario: .emptyShift)
    _ = fixture.createPatient(displayLabel: "RM 9", chiefComplaint: "Synthetic")
    let model = WorkspaceModel(service: fixture)
    return NavigationStack {
        RecordingSetupView(model: model, patient: model.snapshot.patients[0], row: RosterRow.rows(model.snapshot)[0])
    }
    .designRoot()
}
#endif
