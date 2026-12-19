import SwiftUI
import ErNoteDesign
import ErNoteKit

/// One visit's ambient consent and mode, over that patient's chart: whose consent it is, the
/// answers, the mode, and the recording action.
///
/// Answers and the mode save as they are chosen, as in a settings list, so the sheet closes
/// with Done. Opening it selects nobody and leaves any recording alone. Only the dock's action
/// records, and it names any recording it would stop.
///
/// Everything is read from the snapshot by patient ID on every change. Nothing is copied into
/// local state, so one patient's consent can never be shown, or saved, for another.
@MainActor
struct ConsentSheet: View {
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    let close: () -> Void
    /// A recording started from the dock: on to its record screen.
    let showRecorder: () -> Void

    var body: some View {
        if let patient = model.snapshot.patients.first(where: { $0.id == patientID }) {
            let sheet = ConsentPresentation(patient, in: model.snapshot, capabilities: model.capabilities)
            SheetScaffold(
                title: Copy.Workspace.recordingSetup,
                dock: dock(sheet),
                close: .done, onCancel: close,
                banner: { LiveStrip(model: model) }
            ) {
                identity(sheet)
                ActionErrors(model: model, actions: [.recording(patientID), .consent(patientID), .mode(patientID)])
                ConsentControl(
                    consent: sheet.consent, recorded: sheet.recorded, mode: sheet.mode,
                    pausesRecording: sheet.pauses, lockedReason: sheet.consentLock,
                    onAnswer: { answer in Task { await model.setConsent(Self.status(answer), for: patientID) } },
                    onUseSolo: sheet.offersSolo ? { Task { await model.setCaptureMode(.soloDictation, for: patientID) } } : nil
                )
                ModeChoice(
                    selection: Binding(
                        get: { sheet.mode },
                        set: { mode in
                            Task { await model.setCaptureMode(mode == .soloDictation ? .soloDictation : .ambient, for: patientID) }
                        }
                    ),
                    lockedReason: sheet.modeLock
                )
                #if DEBUG
                if model.availability == .syntheticPreview {
                    SyntheticPreviews(model: model, patient: patient)
                }
                #endif
            }
            .onChange(of: sheet.consent) { _, consent in
                AccessibilityNotification.Announcement(consent.title).post()
            }
        } else {
            SheetScaffold(title: Copy.Workspace.recordingSetup, close: .done, onCancel: close) {
                EmptyState(title: Copy.Workspace.patientUnavailable, message: Copy.Workspace.patientUnavailableMessage)
            }
        }
    }

    /// Whose consent this is. Room and complaint, as the roster names them.
    private func identity(_ sheet: ConsentPresentation) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
            Text(verbatim: sheet.label)
                .typeRole(.largeData)
                .foregroundStyle(Palette.Ink.primary)
            Text(verbatim: sheet.complaint)
                .typeRole(.body)
                .foregroundStyle(Palette.Ink.secondary)
            // With no dock, the recorder's state stands where its action would be.
            if sheet.record == nil {
                Text(sheet.recorderLine)
                    .typeRole(.meta)
                    .foregroundStyle(Palette.Ink.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        // One heading, read as "RM 4, Left ankle injury".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [sheet.label, sheet.complaint, sheet.record == nil ? sheet.recorderLine : nil]
            .compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("consentPatient")
    }

    private func dock(_ sheet: ConsentPresentation) -> ActionDock? {
        guard let record = sheet.record else { return nil }
        return ActionDock(
            primary: DockAction(
                record.title, symbol: .record, kind: .live, isEnabled: record.isEnabled,
                isWorking: model.working.contains(.recording(patientID))
            ) {
                Task {
                    // Stops only the recording the caption named. A delayed tap rechecks it.
                    let result = await model.startRecording(for: patientID, switchingFrom: sheet.stopsRecordingID)
                    if result == .switched { showRecorder() }
                }
            },
            caption: sheet.caption,
            primarySize: .hero,
            pinnedCaption: sheet.pinnedCaption
        )
    }

    private static func status(_ consent: ConsentToken) -> ConsentStatus {
        switch consent {
        case .unknown: .unknown
        case .granted: .granted
        case .declined: .declined
        case .revoked: .revoked
        }
    }
}

#if DEBUG
/// Synthetic preview data only, in Debug builds on the fixture service. These controls change
/// the sample patient, never a real store.
private struct SyntheticPreviews: View {
    @ObservedObject var model: WorkspaceModel
    let patient: PatientView

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            Text(verbatim: "Synthetic previews")
                .typeRole(.sectionHeader)
                .foregroundStyle(Palette.Ink.secondary)
                .accessibilityAddTraits(.isHeader)
            ActionErrors(model: model, actions: [.preview(patient.id)])
            Menu {
                Button("Consent declined → solo") { model.preview(.consentDeclinedSolo, for: patient.id) }
                Button("Paused") { model.preview(.paused, for: patient.id) }
                Button("Interrupted") { model.preview(.interrupted, for: patient.id) }
                Button("Waiting") { model.preview(.waiting, for: patient.id) }
                Button("Corrected result") { model.preview(.correctedResult, for: patient.id) }
                Button("Stale MDM") { model.preview(.staleMdm, for: patient.id) }
                Button("Separate discharge draft") { model.preview(.dischargeDraft, for: patient.id) }
            } label: {
                Text(verbatim: "Preview patient state")
                    .typeRole(.body)
                    .frame(minHeight: Metrics.Control.minimum)
            }
            .tint(Palette.Accent.text)
            ActionButton("Append synthetic chart categories", kind: .text, usesSentenceCase: true) {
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
        }
        .padding(.top, Metrics.Space.md)
    }
}

@MainActor
private func consentPreview(
    _ scenario: FixtureDeviceService.Scenario = .fivePatients, at index: Int,
    capabilities: DeviceCapabilities? = nil, prepare: (FixtureDeviceService) -> Void = { _ in }
) -> some View {
    let fixture = FixtureDeviceService(scenario: scenario, capabilities: capabilities, referenceDate: .now)
    prepare(fixture)
    let model = WorkspaceModel(service: fixture)
    return ConsentSheet(model: model, patientID: model.snapshot.patients[index].id, close: {}, showRecorder: {})
        .designRoot()
}

#Preview("New visit, not asked") {
    consentPreview(.emptyShift, at: 0) { _ = $0.createPatient(displayLabel: "RM 9", chiefComplaint: "Left ankle pain") }
}
#Preview("Granted, another recording") { consentPreview(at: 1) }
#Preview("Declined, solo") {
    consentPreview(at: 1) { try? $0.preview(.consentDeclinedSolo, for: $0.snapshot.patients[1].id) }
}
#Preview("Revoked, another recording") {
    consentPreview(at: 1) { try? $0.setConsent(.revoked, for: $0.snapshot.patients[1].id) }
}
#Preview("Recording this patient") { consentPreview(at: 0) }
#Preview("Interrupted") { consentPreview(.interrupted, at: 0) }
#Preview("Another stop unsaved") { consentPreview(.stopping, at: 1) }
#Preview("Signed") { consentPreview(at: 4) }
#Preview("No recorder") { consentPreview(at: 1, capabilities: DeviceCapabilities()) }
#Preview("Largest text") {
    consentPreview(at: 1) { try? $0.setConsent(.declined, for: $0.snapshot.patients[1].id) }
        .dynamicTypeSize(.accessibility5)
}
#endif
