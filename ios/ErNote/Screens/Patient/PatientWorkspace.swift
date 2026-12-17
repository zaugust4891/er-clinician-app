import Foundation
import SwiftUI
import ErNoteDesign
import ErNoteKit

@MainActor
struct PatientWorkspace: View {
    @ObservedObject var model: WorkspaceModel
    let patient: PatientView
    let row: RosterRow
    enum Page: Hashable { case record, note, chart }
    @Binding var page: Page
    @State private var category = ContextCategory.history
    @State private var contextText = ""
    #if DEBUG
    @State private var generationPreview = "Unavailable"
    #endif

    private var recorder: RecorderPresentation {
        RecorderPresentation(patient, in: model.snapshot, capabilities: model.capabilities)
    }

    var body: some View {
        Section {
            PatientHeader(row: row)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Palette.Surface.raised)
                .listRowSeparator(.hidden)
            if let live = RecorderPresentation.current(model.snapshot), live.id != patient.id {
                StatusBanner(.caution, title: "Recording another patient", message: "Audio still belongs to \(live.label).",
                             primaryAction: .init("Pause \(live.label)") {
                    Task { await model.pauseRecording(for: live.id) }
                })
                ActionErrors(model: model, actions: [.recording(live.id)])
            }
            ActionErrors(model: model, actions: [.preview(patient.id)])
            Picker("Workspace", selection: $page) {
                Text("Record").tag(Page.record)
                Text("Note").tag(Page.note)
                Text("Chart").tag(Page.chart)
            }
            .pickerStyle(.segmented)
        }

        switch page {
        case .record:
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
        case .chart:
            Section("Chart context") {
                Text("EMR disconnected • manual and synthetic context only")
                ForEach(patient.objectiveItems, id: \.id) { Text($0.summary) }
                ActionErrors(model: model, actions: [.context(patient.id), .objective(patient.id)])
                ObjectiveEntry(model: model, patientID: patient.id)
                ForEach(patient.context) { item in
                    VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                        Text(item.category.rawValue.capitalized).typeRole(.headline)
                        Text(item.text)
                        Text(item.source).typeRole(.meta)
                        if let observed = item.observedAt { Text(observed, style: .date).typeRole(.meta) } else { Text("Clinical time unverified").typeRole(.meta) }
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
        case .note:
            Section {
                NoteEditor(model: model, patientID: patient.id)
                if !patient.sections.isEmpty {
                    DisclosureGroup("Generated sections") {
                        ForEach(patient.sections, id: \.section) { section in
                            Text(section.section.uppercased()).typeRole(.label)
                            Text(section.content).typeRole(.prose)
                        }
                    }
                }
                if patient.mdmIsStale {
                    Text("New context needs review. Existing note text is preserved.")
                }
                if let disposition = patient.dispositionText ?? patient.disposition { Text(disposition) }
                if patient.mdmRunning { ProgressView("Generating MDM") }
                if !model.capabilities.mdmRequest { Text(Copy.Action.mdmNotInBuild).typeRole(.meta) }
                if let draft = patient.separateDraft {
                    DisclosureGroup("Separate synthetic draft") {
                        Text(draft)
                        Text("This draft has not replaced the note.")
                            .typeRole(.meta)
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

/// Who this chart belongs to, with the visit's running clock. The record screen uses it too.
struct PatientHeader: View {
    let row: RosterRow

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { tick in
            PatientBanner(
                room: row.label, complaint: row.complaint, phase: row.phase,
                consent: row.consent, elapsed: row.elapsed(at: tick.date)
            )
        }
        .accessibilityIdentifier("patientBanner")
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
