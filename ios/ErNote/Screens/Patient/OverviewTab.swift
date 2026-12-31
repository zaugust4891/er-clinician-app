import SwiftUI
import ErNoteDesign
import ErNoteKit

/// The chart's first tab: what the note says so far, what the MDM has to work from, and the
/// recordings behind it.
struct OverviewTab: View {
    @ObservedObject var model: WorkspaceModel
    let patient: PatientView
    let openConsent: () -> Void

    var body: some View {
        let overview = OverviewPresentation(patient)
        let recorder = RecorderPresentation(patient, in: model.snapshot, capabilities: model.capabilities)
        // Consent is the next step when it is what stops Record, so it leads.
        let consentFirst = recorder.block == .consent

        // A stale draft leads with what the MDM has not seen yet, then what came before it (2a).
        let afterDraft = overview.changes.map { !$0.items.isEmpty } ?? false
        if let changes = overview.changes { changeFeed(changes) }
        if afterDraft { encounterList(overview) }
        if consentFirst { consentRow }
        if let note = overview.note {
            NoteSectionCard(
                Copy.Overview.note, text: note.text, source: note.source,
                placeholder: Copy.Overview.notePending
            )
            .accessibilityIdentifier("noteSoFar")
        }
        if overview.isEmpty {
            EmptyState(title: Copy.Overview.emptyTitle, message: Copy.Overview.emptyMessage)
        }
        if !overview.tiles.isEmpty {
            StatTileGrid {
                ForEach(overview.tiles) { tile in
                    StatTile(
                        label: tile.label, value: tile.value,
                        valueTone: tile.valueIsGap ? .caution : nil, detail: tile.detail,
                        detailSymbol: tile.needsAttention ? .caution : nil,
                        detailTone: tile.needsAttention ? .caution : nil
                    )
                }
            }
        }
        if !afterDraft { encounterList(overview) }
        if !consentFirst { consentRow }
    }

    /// The recordings, newest first.
    @ViewBuilder
    private func encounterList(_ overview: OverviewPresentation) -> some View {
        if !overview.encounters.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                heading(overview.encountersTitle)
                TimelineList(overview.encounters, stamp: stamp) { encounter in
                    EncounterLink(patientID: patient.id, encounter: encounter)
                }
            }
            .padding(.top, Metrics.Space.sm)
        }
    }

    /// The banner names the draft; the list is what the core says arrived after it, newest first.
    @ViewBuilder
    private func changeFeed(_ changes: OverviewPresentation.Changes) -> some View {
        // Information, as in 2a. The caution above it belongs to the recording, so two warnings
        // never read as one alert twice; a critical result carries its own solid flag.
        StatusBanner(.info, title: changes.title, message: changes.message)
            .accessibilityIdentifier("changesSinceDraft")
        if !changes.items.isEmpty {
            // The feed keeps a name once the banner scrolls away, and pairs with "Before the draft".
            VStack(alignment: .leading, spacing: 0) {
                heading(Copy.Overview.afterDraft)
                DraftChangeRows(patientID: patient.id, changes: changes)
            }
            .padding(.top, Metrics.Space.sm)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .typeRole(.title)
            .foregroundStyle(Palette.Ink.primary)
            .accessibilityAddTraits(.isHeader)
    }

    private func stamp(_ encounter: OverviewPresentation.Encounter) -> TimelineStamp {
        TimelineStamp(encounter.startedAt.formatted(date: .omitted, time: .shortened), detail: encounter.duration)
    }

    /// Opens this visit's consent sheet. Opening it selects nobody.
    private var consentRow: some View {
        let solo = patient.captureMode == .soloDictation
        return ChoiceRow(
            title: Copy.Workspace.recordingSetup,
            detail: Copy.consentTitle(RosterRow.token(patient.consent)) + " · " + Copy.Workspace.mode(solo: solo),
            symbol: solo ? .soloDictation : .ambient,
            action: openConsent
        )
        .accessibilityIdentifier("recordingSetup")
    }
}

/// Overview and Note show the same arrivals in the order supplied by the service.
struct DraftChangeRows: View {
    let patientID: UUID
    let changes: OverviewPresentation.Changes

    var body: some View {
        TimelineList(changes.items, stamp: { item in
            let time = item.arrivedAt.formatted(date: .omitted, time: .shortened)
            guard case .encounter(let encounter) = item.row else { return TimelineStamp(time) }
            return TimelineStamp(time, detail: encounter.duration)
        }) { item in
            switch item.row {
            case .data(let category, let text, let flag):
                DataRow(category: category, text: text, flag: flag)
            case .encounter(let encounter):
                EncounterLink(patientID: patientID, encounter: encounter)
            }
        }
        .accessibilityIdentifier("changeFeed")
    }
}

private struct EncounterLink: View {
    let patientID: UUID
    let encounter: OverviewPresentation.Encounter

    var body: some View {
        NavigationLink(value: Router.Route.encounter(patientID, encounterID: encounter.id)) {
            HStack(spacing: Metrics.Space.sm) {
                EncounterRow(
                    number: encounter.number, solo: encounter.solo, status: encounter.status, summary: encounter.summary
                )
                Spacer(minLength: 0)
                Symbol.disclosure.image
                    .typeRole(.meta)
                    .foregroundStyle(Palette.Ink.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("encounterRow")
    }
}

#if DEBUG
/// - Parameter index: The roster position of the patient whose chart is open.
@MainActor
private func workspacePreview(
    _ scenario: FixtureDeviceService.Scenario = .fivePatients, at index: Int,
    tab: WorkspaceTab = .overview, capabilities: DeviceCapabilities? = nil,
    prepare: (FixtureDeviceService) -> Void = { _ in }
) -> some View {
    let fixture = FixtureDeviceService(scenario: scenario, capabilities: capabilities, referenceDate: .now)
    prepare(fixture)
    let model = WorkspaceModel(service: fixture)
    return NavigationStack {
        PatientWorkspace(
            model: model, patient: model.snapshot.patients[index], row: RosterRow.rows(model.snapshot)[index],
            tab: .constant(tab), showingDocuments: .constant(false), openConsent: {}, addData: {}, setDisposition: {},
            reviewNote: {}, signNote: {},
            exportNote: {}, runPrompt: {}, openDocument: { _ in }, compareMDM: { _ in }, editContext: { _ in }, switchPatient: {},
            reviewHeld: {}, showRecorder: {}
        )
        .safeAreaInset(edge: .top, spacing: 0) { LiveStrip(model: model) }
    }
    .designRoot()
}

#Preview("Registered, no audio") {
    workspacePreview(.emptyShift, at: 0) { _ = $0.createPatient(displayLabel: "RM 9", chiefComplaint: "Synthetic") }
}
#Preview("Recording") { workspacePreview(at: 0) }
#Preview("Idle, another recording") { workspacePreview(at: 1) }
#Preview("Idle, full chart") { workspacePreview(.chartData, at: 1) }
#Preview("Processing, no HPI") { workspacePreview(.processing, at: 1) }
#Preview("MDM running") { workspacePreview(.mdmRunning, at: 1) }
#Preview("Changes since the draft") { workspacePreview(.staleDraft, at: 2) }
#Preview("Separate document") { workspacePreview(.derivedDocumentReady, at: 4, tab: .note) }
#Preview("Document failed") { workspacePreview(.derivedDocumentFailed, at: 4, tab: .note) }
#Preview("Stale, no list") {
    workspacePreview(at: 2) { try? $0.preview(.staleMdm, for: $0.snapshot.patients[2].id) }
}
#Preview("Draft to review") { workspacePreview(at: 2) }
#Preview("Pending sign-off") { workspacePreview(at: 3) }
#Preview("Signed") { workspacePreview(at: 4) }
#Preview("Interrupted") { workspacePreview(.interrupted, at: 0) }
#Preview("Stopping") { workspacePreview(.stopping, at: 1) }
#Preview("Offline") { workspacePreview(.offlineQueue, at: 1) }
#Preview("Held change") { workspacePreview(.syncAttention, at: 3) }
#Preview("No recorder") { workspacePreview(at: 1, capabilities: DeviceCapabilities()) }
#Preview("Chart data") { workspacePreview(.chartData, at: 1, tab: .chart) }
#Preview("Note") { workspacePreview(at: 2, tab: .note) }
#Preview("Largest text") { workspacePreview(.chartData, at: 1).dynamicTypeSize(.accessibility5) }
#endif
