import Foundation
import SwiftUI
import ErNoteKit

@MainActor
struct WorkspaceView: View {
    @ObservedObject var model: WorkspaceModel
    @State private var patientLabel = ""
    @State private var complaint = ""
    #if DEBUG
    @StateObject private var connection = DevelopmentConnection()
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    switch model.availability {
                    case .syntheticPreview:
                        Text("Synthetic preview • changes are lost on restart")
                    case .coreUnavailable:
                        Text("Local storage is unavailable in this build.")
                    case .localCore:
                        Text("Local core • saved on this device • synthetic data only")
                    }
                    Text(model.snapshot.sync.message)
                    if model.snapshot.sync.queued > 0 { Text("Waiting to send: \(model.snapshot.sync.queued)") }
                    if model.snapshot.sync.awaitingConfirmation > 0 { Text("Waiting for confirmation: \(model.snapshot.sync.awaitingConfirmation)") }
                    Text("Preferences and pasted context are saved on this device.").font(.footnote)
                    Button("Synchronize") { Task { await model.synchronize() } }.disabled(!model.supportsSync || model.isWorking)
                    if let audio = model.snapshot.audio.message { Text(audio).font(.footnote) }
                    Text(model.supportsRecording
                         ? "Generation and EMR connections are unavailable."
                         : "Recording, generation, and EMR connections are unavailable.")
                        .font(.footnote)
                    if let error = model.commandError {
                        Text(error).foregroundStyle(.red)
                    }
                }

                Section("Shift") {
                    if model.snapshot.shiftID == nil {
                        Button("Start shift") { Task { await model.startShift() } }
                    } else {
                        Text("Shift open")
                        Button("End shift") { Task { await model.endShift() } }
                        Button("Clear patient selection") { Task { await model.clearSelection() } }
                        TextField("Patient label (required), e.g. Room 4", text: $patientLabel)
                        TextField("Chief complaint", text: $complaint)
                        Button("Add patient") {
                            Task {
                                let count = model.snapshot.patients.count
                                await model.createPatient(
                                    displayLabel: patientLabel,
                                    chiefComplaint: complaint
                                )
                                if model.snapshot.patients.count > count {
                                    patientLabel = ""
                                    complaint = ""
                                }
                            }
                        }
                        .disabled(
                            patientLabel.trimmingCharacters(
                                in: .whitespacesAndNewlines
                            ).isEmpty
                        )
                    }
                }.disabled(model.isWorking)

                Section("Patients") {
                    if model.snapshot.patients.isEmpty {
                        // A hint, not an action: secondary style so it doesn't read as a button.
                        Text(
                            model.snapshot.shiftID == nil
                                ? "Start a shift above to add patients."
                                : "Enter a patient label above, then tap Add patient."
                        )
                        .foregroundStyle(.secondary)
                    }
                    ForEach(model.snapshot.patients) { patient in
                        Button {
                            Task { await model.selectPatient(patient.id) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(patient.displayLabel)
                                    Text(patient.chiefComplaint)
                                        .font(.caption)
                                }
                                Spacer()
                                if model.snapshot.selectedPatientID == patient.id {
                                    Image(systemName: "checkmark")
                                        .accessibilityLabel("Selected patient")
                                }
                            }
                        }
                    }
                }

                if let patient = model.snapshot.patients.first(where: {
                    $0.id == model.snapshot.selectedPatientID
                }) {
                    PatientWorkspace(model: model, patient: patient)
                        .id(patient.id)
                }
            }
            .task { await model.load() }
            .navigationTitle("ER Note")
            .toolbar {
                NavigationLink("Preferences") {
                    PreferencesView(model: model)
                }
                #if DEBUG
                NavigationLink("Connection") {
                    DevelopmentConnectionView(connection: connection, model: model)
                }
                #endif
            }
        }
    }
}

@MainActor
private struct PatientWorkspace: View {
    @ObservedObject var model: WorkspaceModel
    let patient: PatientView
    @State private var page = "Note"
    @State private var category = ContextCategory.history
    @State private var contextText = ""
    #if DEBUG
    @State private var generationPreview = "Unavailable"
    #endif

    private var recorderLine: String {
        switch patient.recorder {
        case .unavailable:
            return model.supportsRecording ? "Microphone unavailable" : "Recording isn't available in this build."
        case .ready: return "Not recording"
        case .recording:
            return patient.captureMode == .ambient ? "● Recording (ambient)" : "● Recording (solo dictation)"
        case .pendingStop: return "Stopping…"
        case .interrupted: return "Recording interrupted when the app closed"
        case .waiting: return "Waiting"
        case .paused:
            switch patient.pauseReason {
            case "patient_switch": return "Stopped when you switched patients"
            case "consent_changed": return "Stopped because consent changed"
            case "shift_ended": return "Stopped when the shift ended"
            case "closed": return "Stopped when the app closed"
            case "audio_interrupted": return "Stopped by a call or another app using the microphone"
            case "audio_route_changed": return "Stopped because the microphone input changed"
            case "media_services_reset": return "Stopped because the phone's audio system restarted"
            case "recorder_failed": return "Stopped: a recording file couldn't be saved"
            case "reconciled_interruption": return "Recovered after the app closed"
            default: return "Paused"
            }
        }
    }

    /// Why Record is disabled, when the reason isn't already on screen.
    private var recordHint: String? {
        guard model.supportsRecording, !patient.canRecord,
              patient.recorder == .ready || patient.recorder == .paused else { return nil }
        if patient.captureMode == .ambient && patient.consent != .granted {
            return "Ambient recording needs granted consent. Solo dictation doesn't."
        }
        return "Recording isn't available for this note now."
    }

    var body: some View {
        Section(patient.displayLabel) {
            Picker("Workspace", selection: $page) {
                Text("Record").tag("Record")
                Text("Note").tag("Note")
                Text("Chart").tag("Chart")
            }
            .pickerStyle(.segmented)
        }

        switch page {
        case "Record":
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
                    .font(.footnote)
                Text(recorderLine)
                    .accessibilityIdentifier("recorderStatus")
                if let hint = recordHint { Text(hint).font(.footnote).foregroundStyle(.secondary) }
                HStack {
                    Button(patient.recorder == .paused ? "Resume" : "Record") {
                        Task { await model.startRecording(for: patient.id) }
                    }
                    .disabled(!patient.canRecord || model.isWorking)
                    Button("Pause") { Task { await model.pauseRecording(for: patient.id) } }
                        .disabled(patient.recorder != .recording && patient.recorder != .pendingStop)
                }
                // Separate tap targets: a Form row would otherwise fire both buttons.
                .buttonStyle(.bordered)
                if patient.recorder == .paused {
                    Text("Resume starts a new segment on the same visit.").font(.footnote)
                }
                if patient.recorder == .interrupted {
                    Text("The app closed while recording. Recovery keeps every finished chunk and never restarts the microphone.")
                        .font(.footnote)
                    Button("Recover recording") { Task { await model.recoverRecording(for: patient.id) } }
                        .disabled(model.isWorking)
                }
            }
        case "Chart":
            Section("Chart context") {
                Text("EMR disconnected • manual and synthetic context only")
                ForEach(patient.objectiveLines, id: \.self) { Text($0) }
                ObjectiveEntry(model: model, patientID: patient.id)
                ForEach(patient.context) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.category.rawValue.capitalized).font(.headline)
                        Text(item.text)
                        Text(item.source).font(.caption)
                        if let observed = item.observedAt { Text(observed, style: .date).font(.caption) } else { Text("Clinical time unverified").font(.caption) }
                        if item.isStale { Text("Stale context") }
                        if item.needsReview { Text("Needs review") }
                    }
                }
                Picker("Category", selection: $category) {
                    ForEach(ContextCategory.allCases, id: \.self) { value in
                        Text(value.rawValue.capitalized).tag(value)
                    }
                }
                TextField("Manual context", text: $contextText, axis: .vertical)
                Button("Add context") {
                    let item = ContextItem(
                        category: category,
                        text: contextText,
                        source: "Clinician supplied — entered now; clinical time unverified",
                        observedAt: nil,
                        needsReview: true
                    )
                    Task {
                        await model.replaceContext(patient.context + [item], for: patient.id)
                        if model.snapshot.patients.first(where: {
                            $0.id == patient.id
                        })?.context.contains(where: { $0.id == item.id }) == true {
                            contextText = ""
                        }
                    }
                }
                .disabled(
                    contextText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        default:
            Section {
                NoteEditor(model: model, patientID: patient.id)
                if !patient.generatedSections.isEmpty {
                    DisclosureGroup("Generated sections") {
                        ForEach(patient.generatedSections, id: \.self) { Text($0) }
                    }
                }
                if patient.mdmIsStale {
                    Text("New context needs review. Existing note text is preserved.")
                }
                Button("Generate draft") {}
                    .disabled(true)
                if let draft = patient.separateDraft {
                    DisclosureGroup("Separate synthetic draft") {
                        Text(draft)
                        Text("This draft has not replaced the note.")
                            .font(.footnote)
                    }
                }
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
}

@MainActor
private struct ObjectiveEntry: View {
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    @State private var name = ""
    @State private var value = ""
    @State private var unit = ""
    var body: some View {
        DisclosureGroup("Add manual lab") {
            TextField("Lab name", text: $name)
            TextField("Value", text: $value).keyboardType(.numbersAndPunctuation)
            TextField("Unit", text: $unit)
            Button("Save lab") {
                guard let number = Double(value) else { return }
                Task { await model.recordObjective(.lab(name: name, value: number, unit: unit, abnormal: false), for: patientID) }
            }
            .disabled(name.isEmpty || value.isEmpty || unit.isEmpty)
        }
    }
}
