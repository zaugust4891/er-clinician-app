import SwiftUI
import ErNoteKit
import ErNoteDesign

struct AddPatientDraft {
    var complaint = ""
    var room = ""

    // er-device validates UTF-8 bytes. Never truncate a pasted complaint or change its case.
    var displayLabel: String { room.trimmingCharacters(in: .whitespacesAndNewlines) }

    var complaintError: String? {
        if complaint.utf8.contains(0) { return Copy.AddPatient.invalidCharacter }
        if complaint.utf8.count > 1_024 { return Copy.AddPatient.shortenComplaint }
        if complaint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return Copy.AddPatient.missing }
        return nil
    }

    var roomError: String? {
        if room.utf8.contains(0) { return Copy.AddPatient.invalidCharacter }
        if room.utf8.count > 128 { return Copy.AddPatient.shortenRoom }
        return nil
    }

    var issue: String? { complaintError ?? roomError }
}

struct AddPatientSheet: View {
    enum Intent { case record, createOnly }

    let liveStrip: LiveStrip
    let recordingAvailable: Bool
    let offline: Bool
    let failure: String?
    @State var draft = AddPatientDraft()
    @State var submitting: Intent?
    @State var showingFailure = false
    let create: (AddPatientDraft, Intent) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private var primary: Intent { recordingAvailable ? .record : .createOnly }

    private func action(_ intent: Intent) -> DockAction {
        let record = intent == .record
        let enabled = draft.issue == nil && (!record || recordingAvailable)
        return DockAction(
            record ? Copy.AddPatient.record : Copy.AddPatient.createOnly,
            kind: intent == primary ? .primary : .secondary,
            isEnabled: enabled,
            isWorking: submitting == intent
        ) {
            guard enabled, submitting == nil else { return }
            submitting = intent
            Task {
                if await create(draft, intent) {
                    AccessibilityNotification.Announcement(Copy.AddPatient.saved).post()
                } else {
                    submitting = nil
                    showingFailure = true
                }
            }
        }
    }

    private var dock: ActionDock {
        ActionDock(
            primary: action(primary),
            secondary: action(recordingAvailable ? .createOnly : .record),
            caption: draft.issue ?? (recordingAvailable ? Copy.AddPatient.recordHint : nil),
            stacked: true
        )
    }

    var body: some View {
        SheetScaffold(
            title: Copy.AddPatient.title,
            detents: typeSize.isAccessibilitySize ? [.large] : [.fraction(offline ? 0.8 : 0.68), .large],
            dock: dock, onCancel: { dismiss() }, banner: { liveStrip }
        ) {
            MultilineField(
                Copy.AddPatient.complaint, text: $draft.complaint,
                error: draft.complaint.isEmpty ? nil : draft.complaintError
            )
            LabeledField(
                Copy.AddPatient.room, text: $draft.room, prompt: Copy.AddPatient.roomExample,
                error: draft.roomError
            )
            .submitLabel(.done)
            if offline {
                Text(Copy.AddPatient.offline).typeRole(.meta).foregroundStyle(Palette.Ink.secondary)
            }
            if !recordingAvailable {
                StatusBanner(.info, title: Copy.Recorder.unavailable(buildSupportsRecording: false))
            }
        }
        // Keep the inactive dock neutral under the translucent system alert.
        .disabled(submitting != nil || showingFailure)
        // A banner at the top can be offscreen after scrolling to Create only.
        // Present each failed attempt, even when the service repeats the same error.
        .alert(Copy.AddPatient.saveFailed, isPresented: $showingFailure) {
            // Use the system's localized OK action.
        } message: {
            Text(failure ?? Copy.Failure.generic.message)
        }
        .tint(showingFailure ? Palette.Ink.primary : Palette.Accent.fill)
        .autocorrectionDisabled()
        .interactiveDismissDisabled(submitting != nil || !draft.complaint.isEmpty || !draft.room.isEmpty)
        .onChange(of: draft.issue) {
            if let issue = draft.issue { AccessibilityNotification.Announcement(issue).post() }
        }
    }
}

#if DEBUG
@MainActor
func addPatientPreview(
    _ draft: AddPatientDraft = .init(complaint: "Left ankle pain", room: "RM 4"),
    recording: Bool = true, offline: Bool = false, failure: String? = nil,
    submitting: AddPatientSheet.Intent? = nil, showingFailure: Bool = false
) -> some View {
    AddPatientSheet(
        liveStrip: LiveStrip(model: WorkspaceModel(service: FixtureDeviceService())),
        recordingAvailable: recording, offline: offline, failure: failure,
        draft: draft, submitting: submitting, showingFailure: showingFailure
    ) { _, _ in false }
    .designRoot()
}

#Preview("Empty") { addPatientPreview(.init()) }
#Preview("Ready") { addPatientPreview() }
#Preview("Saving locally") { addPatientPreview(submitting: .record) }
#Preview("Offline") { addPatientPreview(offline: true) }
#Preview("Save failed") { addPatientPreview(failure: Copy.Failure.storage.message, showingFailure: true) }
#Preview("No recorder") { addPatientPreview(recording: false) }
#Preview("Long room, largest text") {
    addPatientPreview(.init(complaint: "Left ankle pain", room: String(repeating: "A", count: 129)))
        .dynamicTypeSize(.accessibility5)
}
#endif
