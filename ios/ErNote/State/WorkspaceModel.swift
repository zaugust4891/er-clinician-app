import Combine
import Foundation
import ErNoteDesign
import ErNoteKit

@MainActor
final class WorkspaceModel: ObservableObject {
    @Published private(set) var snapshot: DeviceSnapshot
    enum Action: Hashable {
        case load, startShift, endShift, clearSelection, createPatient, sync, source
        case select(UUID), consent(UUID), mode(UUID), recording(UUID), recover(UUID)
        case context(UUID), objective(UUID), preference(UUID), preferenceVersions(UUID), preview(UUID)
        case mdm(UUID), resolveMDM(UUID), review(UUID), editSection(UUID), sign(UUID), export(UUID)
        case runPrompt(UUID), reviewDocument(UUID), exportDocument(UUID), discardHeld(UUID)

        /// The visit it acts on. Nil for the shift, a preference or the phone.
        var patientID: UUID? {
            switch self {
            case .load, .startShift, .endShift, .clearSelection, .createPatient, .sync, .source, .preference,
                 .preferenceVersions: nil
            case .select(let id), .consent(let id), .mode(let id), .recording(let id), .recover(let id),
                 .context(let id), .objective(let id), .preview(let id), .mdm(let id), .resolveMDM(let id),
                 .review(let id), .editSection(let id), .sign(let id), .export(let id), .runPrompt(let id),
                 .reviewDocument(let id), .exportDocument(let id), .discardHeld(let id): id
            }
        }
    }
    @Published private(set) var errors: [Action: String] = [:]
    /// Which failure an error is, where the screen draws more than its words. Only the
    /// microphone notice (4c) uses it so far.
    @Published private(set) var failures: [Action: Copy.Failure] = [:]
    @Published private(set) var loaded = false
    func clearError(_ action: Action) {
        errors[action] = nil
        failures[action] = nil
        announced[action] = nil
    }

    /// Errors VoiceOver has already heard. A chart rebuilt by a text-size change draws its
    /// error again, and must not say it again.
    private var announced: [Action: String] = [:]

    /// True once for each error as it is shown.
    func shouldAnnounce(_ action: Action) -> Bool {
        guard let error = errors[action], announced[action] != error else { return false }
        announced[action] = error
        return true
    }

    @Published private(set) var noteErrors: [UUID: String] = [:]
    @Published private var noteDrafts: [UUID: String] = [:]

    @Published private(set) var working: Set<Action> = []
    var isWorking: Bool { !working.isEmpty }
    var capabilities: DeviceCapabilities { service.capabilities }
    @Published var boardFilter: BoardPresentation.Filter = .all
    var board: BoardPresentation {
        BoardPresentation(snapshot, availability: availability, capabilities: capabilities,
                          starting: working.contains(.startShift), filter: boardFilter,
                          synchronizing: working.contains(.sync))
    }

    private let service: any DeviceService
    /// The service's recorder, kept only so Debug builds can change its input.
    private let recorder: ChunkRecorder?

    func levelReader(for patient: PatientView) -> (@Sendable () -> Double?)? {
        guard patient.recorder == .recording, let segment = patient.encounters.last,
              segment.stoppedAtMs == nil else { return nil }
        return service.levelReader(for: segment.id)
    }

    init(service: any DeviceService, recorder: ChunkRecorder? = nil) {
        self.service = service
        self.recorder = recorder
        snapshot = service.snapshot
        service.onChange = { [weak self] in self?.refresh() }
    }

    #if DEBUG
    var modeLabel: String {
        switch availability {
        case .syntheticPreview: "Synthetic preview"
        case .localCore: capabilities.sync ? "Local server" : "Local core"
        case .coreUnavailable: "Storage unavailable"
        }
    }

    enum RecordingSource: String, CaseIterable, Identifiable {
        case microphone = "Microphone"
        case syntheticSpeech = "Synthetic speech"
        var id: String { rawValue }
    }
    @Published private(set) var recordingSource = RecordingSource.microphone

    /// A synthetic dictation, spoken by the device's speech synthesizer. Not patient data.
    static let syntheticScript = """
        Synthetic test patient, not a real person. Forty five year old with chest pressure \
        that started two hours ago while walking up stairs. The pain goes to the left arm, \
        with mild shortness of breath and no fever. Takes lisinopril for blood pressure. \
        On exam, heart rate ninety, lungs clear, no leg swelling. Plan: E K G, troponin, \
        chest x-ray, and aspirin given in the department.
        """

    /// Debug drills: record synthetic speech through the real recorder, encoder and
    /// upload path instead of the microphone (for example, to check Deepgram).
    func useRecordingSource(_ source: RecordingSource) async {
        guard let recorder else {
            errors[.source] = "This build has no recorder."
            return
        }
        do {
            let input: AudioInput = source == .microphone
                ? MicrophoneInput()
                : try await SyntheticAudioInput.speech(Self.syntheticScript)
            try recorder.replaceInput(input)
            recordingSource = source
            errors[.source] = nil
            snapshot = service.snapshot
        } catch FfiError.InvalidState where recorder.isRecording {
            errors[.source] = "Pause the recording before changing its source."
        } catch {
            errors[.source] = "The synthetic speech couldn't be prepared on this device."
        }
    }
    #endif

    var availability: ServiceAvailability { service.availability }
    func synchronize() async { await perform(.sync) { try await service.synchronize() } }
    func configureSync(_ configuration: SyncConfigDto, tokens: any AccessTokenSource) {
        service.configureSync(configuration, tokens: tokens)
        objectWillChange.send() // capabilities is computed, not published
    }

    func startShift() async {
        await perform(.startShift) {
            try await service.startShift()
            boardFilter = .all
        }
    }

    @discardableResult
    func createPatient(displayLabel: String, chiefComplaint: String) async -> UUID? {
        var createdID: UUID?
        await perform(.createPatient) {
            createdID = try await service.createPatient(
                displayLabel: displayLabel,
                chiefComplaint: chiefComplaint
            )
            // A newly registered patient would be hidden by either note filter.
            boardFilter = .all
        }
        return createdID
    }

    func selectPatient(_ id: UUID) async {
        await perform(.select(id)) { try await service.selectPatient(id) }
    }

    func setConsent(_ consent: ConsentStatus, for id: UUID) async {
        await perform(.consent(id)) { try await service.setConsent(consent, for: id) }
    }

    func setCaptureMode(_ mode: CaptureMode, for id: UUID) async {
        await perform(.mode(id)) { try await service.setCaptureMode(mode, for: id) }
    }

    /// The pre-record check, then the start (5.5.3). In order:
    /// 1. shift open, note recordable and, for ambient, consent granted (`RecordCheck`);
    /// 2. microphone access (`prepareMicrophone`), asked before anyone is selected, so iOS
    ///    refusing it stops no recording;
    /// 3. select this patient, which stops any other recording;
    /// 4. the same checks again on the new snapshot, then start.
    /// Each refusal leaves its own message under `.recording(id)`.
    @discardableResult
    func startRecording(for id: UUID, switchingFrom expected: UUID? = nil) async -> SwitchResult {
        var needsConsent = false
        var stopped: String?
        await perform(.recording(id)) {
            guard try canStart(id, expecting: expected) else {
                needsConsent = true
                return
            }
            guard await service.prepareMicrophone() else { throw RecordRefusal.microphone }
            // The permission prompt can stay up for a while. Nothing may have moved meanwhile.
            guard try canStart(id, expecting: expected) else {
                needsConsent = true
                return
            }
            let before = service.snapshot
            if before.selectedPatientID != id {
                let live = RecorderPresentation.current(before)
                try await service.selectPatient(id)
                if expected != nil { stopped = live?.label }
            }
            // Selection can stop another recorder. Run the check again after the switch, even on
            // a retry. Any other recording has stopped by now, so a refusal here is worded and
            // never opens consent, which would hide that stop (5.5.9).
            guard service.snapshot.selectedPatientID == id else { throw FfiError.InvalidState }
            guard try canStart(id, expecting: nil) else {
                throw RecordRefusal.ineligible(Copy.Recorder.consentHint)
            }
            try await service.startRecording(for: id)
        }
        if needsConsent { return .needsConsent }
        guard snapshot.selectedPatientID == id else { return .notSwitched }
        if snapshot.patients.first(where: { $0.id == id })?.recorder == .recording { return .switched }
        // Unlike the switch sheet, the workspace stays on the same chart after a failed start.
        if let stopped, let failure = errors[.recording(id)] {
            errors[.recording(id)] = Copy.SwitchPatient.stopped(stopped) + " " + failure
        }
        return .notRecording
    }

    /// `RecordCheck` on the service's current snapshot. False means consent comes first.
    private func canStart(_ id: UUID, expecting expected: UUID?) throws -> Bool {
        switch RecordCheck.before(id, in: service.snapshot, capabilities: service.capabilities, expecting: expected) {
        case .proceed: return true
        case .needsConsent: return false
        case .refused(let refusal): throw refusal
        }
    }

    enum SwitchResult: Equatable {
        case switched
        case needsConsent
        /// The active patient is unchanged.
        case notSwitched
        /// The patient is active, so any earlier recording has stopped, but theirs did not start.
        case notRecording
    }

    /// The switch sheet's two actions. The result comes from the acknowledged snapshot, because
    /// a start can fail after the selection already stopped the other recording.
    ///
    /// - Parameter live: The recording the sheet said would stop. Switch and record runs the
    ///   pre-record check against it, and a failed start names it in its error.
    func switchPatient(to id: UUID, recording: Bool, switchingFrom live: UUID? = nil) async -> SwitchResult {
        if recording { return await startRecording(for: id, switchingFrom: live) }
        await selectPatient(id)
        return snapshot.selectedPatientID == id ? .switched : .notSwitched
    }

    func pauseRecording(for id: UUID) async {
        await perform(.recording(id)) { try await service.pauseRecording(for: id) }
    }

    func recoverRecording(for id: UUID) async {
        await perform(.recover(id)) { try await service.recoverRecording(for: id) }
    }

    /// Asks for this visit's MDM without selecting it, so another visit's recording continues.
    func requestMDM(for id: UUID) async {
        await perform(.mdm(id)) { try await service.requestMDM(for: id) }
    }

    func resolveMDM(_ decision: MdmCandidate.Decision, candidateID: UUID, for id: UUID) async {
        await perform(.resolveMDM(id)) { try await service.resolveMDM(decision, candidateID: candidateID, for: id) }
    }

    /// Asks for a separate document from the version of the note on screen. True once the request
    /// is recorded. The note, the selection and any recording stay as they are.
    func runPrompt(_ prompt: SavedPreference, noteVersion: UInt64, for id: UUID) async -> Bool {
        var requested = false
        await perform(.runPrompt(id)) {
            try await service.runPrompt(prompt.id, version: prompt.version, noteVersion: noteVersion, for: id)
            requested = true
        }
        return requested
    }

    /// Marks one separate document as reviewed. Nothing else about the visit changes.
    func reviewDocument(_ documentID: UUID, for id: UUID) async {
        await perform(.reviewDocument(id)) { try await service.reviewDocument(documentID, for: id) }
    }

    /// Records a copy or share that already happened.
    func recordExport(_ kind: DerivedDocument.Export.Kind, of documentID: UUID, for id: UUID) async {
        await perform(.exportDocument(id)) { try await service.recordExport(kind, of: documentID, for: id) }
    }

    func saveSection(_ text: String, replacing original: NoteSectionRevision) async {
        await perform(.editSection(original.patientID)) {
            try await service.saveSection(text, replacing: original)
        }
    }

    /// Drops one held change after the clinician confirmed it. The core reports a conflict when
    /// it is no longer held, for example because it was already discarded.
    func discardHeldChange(_ eventID: UUID, for id: UUID) async {
        await perform(.discardHeld(id)) {
            do {
                try await service.discardSyncConflict(eventID: eventID, for: id)
            } catch FfiError.Conflict {
                try await service.load()
                throw service.snapshot.conflicts.contains { $0.id == eventID }
                    ? DeviceServiceError.unavailable : DeviceServiceError.changeNotHeld
            }
        }
    }

    func reviewReady(for id: UUID) async {
        await perform(.review(id)) { try await service.reviewReady(for: id) }
    }

    func sign(for id: UUID, version: UInt64, attested: Bool) async {
        guard attested else { return }
        await perform(.sign(id)) { try await service.sign(for: id, expectedVersion: version) }
    }

    /// The core's export, unchanged. It ends by saying the signing provider approved it, so an
    /// unsigned note is refused here: the core itself does not check. The text goes to the
    /// caller and is not kept in the model.
    func exportNote(for id: UUID) async -> String? {
        var text: String?
        await perform(.export(id)) {
            guard service.snapshot.patients.first(where: { $0.id == id })?.phase == .signed else {
                throw FfiError.InvalidState
            }
            text = try await service.exportNote(for: id)
        }
        return text
    }

    func replaceContext(_ context: [ContextItem], for id: UUID) async {
        await perform(.context(id)) { try await service.replaceContext(context, for: id) }
    }

    /// The saved version, or nil when it was refused. A duplicate tap is not a save.
    @discardableResult
    func savePreference(_ preference: SavedPreference) async -> SavedPreference? {
        var saved = false
        await perform(.preference(preference.id)) {
            try await service.savePreference(preference)
            saved = true
        }
        return saved ? current(preference.id) : nil
    }

    /// The new copy, which is saved but never the default.
    func duplicatePreference(_ preference: SavedPreference, name: String) async -> SavedPreference? {
        var copy: UUID?
        await perform(.preference(preference.id)) {
            copy = try await service.duplicateDefinition(preference.id, name: name)
        }
        return copy.flatMap(current)
    }

    /// `preference` is the version the editor has open; the core refuses if it is no longer current.
    func restorePreference(_ preference: SavedPreference, version: UInt64) async -> SavedPreference? {
        var restored = false
        await perform(.preference(preference.id)) {
            try await service.restoreDefinition(
                preference.id, version: version, expectedVersion: preference.version
            )
            restored = true
        }
        return restored ? current(preference.id) : nil
    }

    /// Oldest first. Nil when they could not be read.
    func preferenceVersions(for id: UUID) async -> [SavedPreference]? {
        var versions: [SavedPreference]?
        await perform(.preferenceVersions(id)) { versions = try await service.definitionVersions(for: id) }
        return versions
    }

    private func current(_ id: UUID) -> SavedPreference? { snapshot.preferences.first { $0.id == id } }

    func noteText(for id: UUID) -> String {
        noteDrafts[id]
            ?? snapshot.patients.first(where: { $0.id == id })?.note
            ?? ""
    }

    func editNote(_ text: String, for id: UUID) {
        noteDrafts[id] = text
        Task { await persistNote(text, for: id) }
    }

    func updateNote(_ text: String, for id: UUID) async {
        noteDrafts[id] = text
        await persistNote(text, for: id)
    }

    private func persistNote(_ text: String, for id: UUID) async {
        do {
            try await service.updateNote(text, for: id)
            snapshot = service.snapshot
            noteErrors.removeValue(forKey: id)
            if noteDrafts[id] == text { noteDrafts.removeValue(forKey: id) }
        } catch {
            noteErrors[id] = Copy.Failure.noteSave.message
        }
    }

    func retryNoteSave(for id: UUID) async {
        guard let text = noteDrafts[id] else { return }
        await updateNote(text, for: id)
    }

    func load() async {
        await perform(.load) { try await service.load() }
        loaded = errors[.load] == nil
    }
    func endShift() async { await perform(.endShift) { try await service.endShift() } }
    func clearSelection() async { await perform(.clearSelection) { try await service.clearSelection() } }

    /// Only a completed write returns the form to the picker. A duplicate tap is not a save.
    func recordClinicalEntry(_ entry: ClinicalEntry, for id: UUID) async -> Bool {
        var saved = false
        await perform(entry.action(for: id)) {
            switch entry {
            case .objective(let input): try await service.recordObjective(input, for: id)
            case .medication(let input): try await service.recordMedication(input, for: id)
            case let .diagnosis(text, code, primary):
                try await service.recordDiagnosis(text, icd10Code: code, primary: primary, for: id)
            case .reviewed(let text): try await service.recordDataReviewed(text, for: id)
            case .disposition(let input): try await service.setDisposition(input, for: id)
            case .context(let item):
                do {
                    try await service.saveContext(item, for: id)
                } catch FfiError.Conflict {
                    // A rejected mutation does not publish a fresh service snapshot.
                    try await service.load()
                    throw FfiError.Conflict
                }
            }
            saved = true
        }
        return saved
    }

    func refresh() {
        // Unsaved drafts remain separate from the refreshed service snapshot.
        snapshot = service.snapshot
    }

    #if DEBUG
    /// Stands in for the server's answer to the account in a sync round (5.9.2).
    func previewAccount(accepted: Bool) {
        (service as? FixtureDeviceService)?.answerAccount(accepted: accepted)
        snapshot = service.snapshot
    }

    func preview(
        _ scenario: FixtureDeviceService.PreviewScenario, for id: UUID
    ) {
        do {
            guard let fixture = service as? FixtureDeviceService else {
                throw DeviceServiceError.unavailable
            }
            errors[.preview(id)] = nil
            try fixture.preview(scenario, for: id)
            snapshot = service.snapshot
        } catch { errors[.preview(id)] = "Preview unavailable in local-core mode." }
    }
    #endif

    private func perform(_ action: Action, _ command: () async throws -> Void) async {
        // Pause and Switch target different visits but share one microphone.
        if case .recording = action {
            for pending in working {
                if case .recording = pending { return }
            }
        }
        guard working.insert(action).inserted else { return }
        errors[action] = nil
        failures[action] = nil
        announced[action] = nil
        defer {
            snapshot = service.snapshot
            working.remove(action)
        }
        do {
            try await command()
        } catch let refusal as RecordRefusal {
            errors[action] = refusal.message
            if refusal == .microphone { failures[action] = .microphoneOff }
        } catch {
            // Do not expose raw backend errors or patient data in diagnostics.
            // The words live in the strings table (ErNoteDesign `Copy`).
            let failure: Copy.Failure
            switch error {
            case DeviceServiceError.microphoneUnavailable: failure = .microphoneOff
            case DeviceServiceError.storageLow: failure = .storageLow
            case DeviceServiceError.changeNotHeld: failure = .changeNotHeld
            // The core refuses everything on a visit with a held change, whatever was tried.
            case FfiError.Conflict where service.snapshot.conflicts.contains { $0.patientID == action.patientID }:
                failure = .heldChange
            case FfiError.Conflict: failure = .conflict
            case FfiError.Recovery: failure = .recovery
            case FfiError.Scope: failure = .scope
            case FfiError.Busy: failure = .busy
            case FfiError.InvalidInput: failure = .invalidInput
            case FfiError.Storage: failure = .storage
            default: failure = .generic
            }
            errors[action] = failure.message
            failures[action] = failure
        }
    }
}
