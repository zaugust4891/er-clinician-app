import Foundation

/// Local FFI calls, including open/drop/close, use one serial queue.
/// Network calls use a separate queue so local saves remain responsive.
/// Rust additionally owns its runtime on its own command thread.
private final class RustSession: @unchecked Sendable {
    let queue = DispatchQueue(label: "app.ernote.rust-service", qos: .userInitiated)
    let networkQueue = DispatchQueue(label: "app.ernote.sync-network", qos: .utility)
    let config: DeviceConfig
    let recorder: ChunkRecorder?
    private var device: ErDevice?
    private var closed = false

    init(config: DeviceConfig, recorder: ChunkRecorder?) {
        self.config = config
        self.recorder = recorder
    }

    func perform<T: Sendable>(_ action: @escaping @Sendable (ErDevice) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    guard !closed else { throw FfiError.Closed }
                    if device == nil {
                        if let recorder { device = try ErDevice.withRecorder(config: config, recorder: recorder) }
                        else { device = try ErDevice(config: config) }
                    }
                    continuation.resume(returning: try action(device!))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    /// The recorder's "a chunk is ready" nudge. Asynchronous, so the recorder never
    /// waits on this queue; a missed nudge is caught by the next stop or launch.
    func collectAudio() {
        queue.async { [self] in
            guard !closed, let device else { return }
            _ = try? device.collectAudio()
        }
    }

    func synchronize(config: SyncConfigDto, tokens: any AccessTokenSource, scheduled: Bool = false) async throws -> SyncStatusDto {
        let device = try await perform { $0 }
        return try await withCheckedThrowingContinuation { continuation in
            networkQueue.async {
                do {
                    let result: SyncStatusDto
                    if scheduled { result = try device.pollSync(config: config, tokens: tokens) }
                    else { result = try device.syncNow(config: config, tokens: tokens) }
                    continuation.resume(returning: result)
                }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    func close() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                closed = true
                do {
                    defer { device = nil }
                    try device?.setListener(listener: nil)
                    try device?.close()
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    deinit {
        // ErDevice's final release can block while its owner thread drains.
        if let device { queue.async { try? device.setListener(listener: nil); try? device.close() } }
    }
}

private final class ChangeListener: DeviceChangeListener, @unchecked Sendable {
    let receive: @Sendable () -> Void
    init(receive: @escaping @Sendable () -> Void) { self.receive = receive }
    func invalidated(revision: UInt64) { receive() }
}

@MainActor
public final class RustDeviceService: DeviceService {
    public let availability = ServiceAvailability.localCore
    /// Recording needs a recorder; without one the core reports it unavailable.
    public var capabilities: DeviceCapabilities {
        var value = DeviceCapabilities()
        value.recording = session.recorder != nil
        value.sync = syncConfiguration != nil && tokenSource != nil
        return value
    }
    public private(set) var snapshot = DeviceSnapshot()
    public var onChange: (() -> Void)?
    private let session: RustSession
    private var listening = false
    private var syncConfiguration: SyncConfigDto?
    private var tokenSource: (any AccessTokenSource)?
    private var syncTask: Task<Void, Never>?

    /// Auth setup supplies the server-verified intended membership. Opening the
    /// offline store still needs neither a token nor a network connection.
    public func configureSync(_ configuration: SyncConfigDto, tokens: any AccessTokenSource) {
        syncConfiguration = configuration
        tokenSource = tokens
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            while !Task.isCancelled && self != nil {
                await self?.pollSynchronization()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
    private func pollSynchronization() async {
        guard let configuration = syncConfiguration, let tokens = tokenSource else { return }
        do {
            _ = try await session.synchronize(config: configuration, tokens: tokens, scheduled: true)
            snapshot = try await session.perform { try readSnapshot($0) }
            onChange?()
        } catch { /* The next foreground attempt retains the same durable work. */ }
    }
    public func synchronize() async throws {
        guard let configuration = syncConfiguration, let tokens = tokenSource else { throw DeviceServiceError.unavailable }
        _ = try await session.synchronize(config: configuration, tokens: tokens)
        snapshot = try await session.perform { try readSnapshot($0) }
    }

    /// - Parameter recorder: the platform recorder; `nil` keeps recording unavailable.
    public init(databaseURL: URL, accountScope: String, recorder: ChunkRecorder? = nil) {
        session = RustSession(
            config: DeviceConfig(databasePath: databaseURL.path, accountScope: accountScope),
            recorder: recorder
        )
        // Both callbacks run on the recorder's queue: schedule, never wait.
        recorder?.setCallbacks(
            chunkReady: { [weak session = self.session] in session?.collectAudio() },
            systemStop: { [weak self] stop in
                Task { @MainActor [weak self] in await self?.handleSystemStop(stop) }
            }
        )
    }

    public func levelReader(for segmentID: String) -> (@Sendable () -> Double?)? {
        guard let recorder = session.recorder else { return nil }
        return { [weak recorder] in recorder?.inputLevel(for: segmentID) }
    }

    public func prepareMicrophone() async -> Bool {
        // No recorder: the start is refused as unavailable, not as a microphone problem.
        guard let recorder = session.recorder else { return true }
        return await recorder.prepare()
    }

    public func startRecording(for id: UUID) async throws {
        guard let recorder = session.recorder else { throw DeviceServiceError.unavailable }
        // G5 (disk-space reason E174.1): on a nearly full phone, say so before starting
        // rather than fail mid-chunk. The audio folder sits beside the store. Off the
        // main actor: the free-space figure can take a moment.
        let storage = recorder.storage
        let folder = URL(fileURLWithPath: session.config.databasePath).deletingLastPathComponent()
        let hasRoom = await Task.detached(priority: .userInitiated) { storage.hasRoom(at: folder) }.value
        guard hasRoom else { throw DeviceServiceError.storageLow }
        // Permission is asked here, on the app's side, never from Rust's thread.
        guard await recorder.prepare() else { throw DeviceServiceError.microphoneUnavailable }
        try await mutate { _ = try $0.startCapture(patientId: id.uuidString, atMs: epochNow()) }
    }

    public func pauseRecording(for id: UUID) async throws {
        try await mutate { device in
            do {
                try device.pause(patientId: id.uuidString, atMs: epochNow(), reason: .clinician)
            } catch {
                // A failed recorder stop leaves the stop pending in the core; the
                // second call commits it. Any other refusal fails the same way again.
                try device.pause(patientId: id.uuidString, atMs: epochNow(), reason: .clinician)
            }
        }
    }

    public func recoverRecording(for id: UUID) async throws {
        try await mutate { _ = try $0.recoverInterrupted(patientId: id.uuidString) }
    }

    /// The input stopped by itself (a call, an input change, a reset, a write
    /// failure). Pause that segment at the end of its last audio. A newer segment
    /// (the clinician already resumed) and a segment already paused are left alone.
    private func handleSystemStop(_ stop: ChunkRecorder.SystemStop) async {
        let reason: PauseReason
        switch stop.reason {
        case .interrupted: reason = .audioInterrupted
        case .routeChanged: reason = .audioRouteChanged
        case .mediaServicesReset: reason = .mediaServicesReset
        case .failed: reason = .recorderFailed
        }
        do {
            snapshot = try await session.perform { device in
                let patient = try device.snapshot().patients.first { $0.id == stop.patientID }
                if let patient, patient.recording.segmentId == stop.segmentID {
                    switch patient.recording.status {
                    case .recording, .pendingStop:
                        let at = max(stop.atMs, patient.recording.boundaryAtMs ?? 0)
                        do { try device.pause(patientId: stop.patientID, atMs: at, reason: reason) }
                        catch FfiError.InvalidInput {
                            // Another control moved the clock past the audio's end.
                            try device.pause(patientId: stop.patientID, atMs: epochNow(), reason: reason)
                        }
                    default: break
                    }
                }
                return try readSnapshot(device)
            }
            onChange?()
        } catch {
            // The core still shows recording. The clinician's pause, or recovery at the
            // next launch, closes the segment at the last finished chunk.
        }
    }

    #if DEBUG
    /// Tests only: run `body` on the service queue, where no core command is running
    /// (used to copy the store as a crash would leave it).
    public func withCoreIdle(_ body: @escaping @Sendable () throws -> Void) async throws {
        try await session.perform { _ in try body() }
    }
    #endif

    public func load() async throws {
        snapshot = try await session.perform { try readSnapshot($0) }
        if !listening {
            let listener = ChangeListener { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    do {
                        self.snapshot = try await self.session.perform { try readSnapshot($0) }
                        self.onChange?()
                    } catch { /* Keep acknowledged state; commands surface typed failures. */ }
                }
            }
            try await session.perform { try $0.setListener(listener: listener) }
            listening = true
        }
    }

    private func mutate(_ action: @escaping @Sendable (ErDevice) throws -> Void) async throws {
        snapshot = try await session.perform { device in
            try action(device)
            return try readSnapshot(device)
        }
    }
    public func close() async throws { syncTask?.cancel(); syncTask = nil; syncConfiguration = nil; tokenSource = nil; try await session.close() }
    public func startShift() async throws {
        try await mutate { _ = try $0.startShift(atMs: epochNow()) }
    }
    public func endShift() async throws { try await mutate { try $0.endShift(atMs: epochNow()) } }
    public func clearSelection() async throws { try await mutate { try $0.selectPatient(patientId: nil, atMs: epochNow()) } }
    public func createPatient(displayLabel: String, chiefComplaint: String) async throws -> UUID {
        let result = try await session.perform { device -> (String, DeviceSnapshot) in
            let id = try device.addPatient(complaint: chiefComplaint, room: displayLabel.isEmpty ? nil : displayLabel, atMs: epochNow())
            return (id, try readSnapshot(device))
        }
        snapshot = result.1
        guard let id = UUID(uuidString: result.0) else { throw FfiError.Internal }
        return id
    }
    public func selectPatient(_ id: UUID) async throws {
        try await mutate { try $0.selectPatient(patientId: id.uuidString, atMs: epochNow()) }
    }
    public func setConsent(_ consent: ConsentStatus, for id: UUID) async throws {
        // Read expected revision inside the same serial service operation.
        try await mutate { device in
            guard let patient = try device.snapshot().patients.first(where: { UUID(uuidString: $0.id) == id }) else { throw FfiError.NotFound }
            let choice: ConsentChoice
            switch consent { case .unknown: choice = .unknown; case .granted: choice = .granted; case .declined: choice = .declined; case .revoked: choice = .revoked }
            try device.setConsent(patientId: id.uuidString, status: choice, policyVersion: ConsentPolicy.version, expectedRevision: patient.consent.revision, atMs: epochNow())
        }
    }
    public func setCaptureMode(_ mode: CaptureMode, for id: UUID) async throws {
        try await mutate { try $0.setMode(patientId: id.uuidString, solo: mode == .soloDictation) }
    }
    public func saveContext(_ item: ContextItem, for id: UUID) async throws {
        try await mutate { device in
            _ = try device.saveContext(input: item.input(for: id), expectedVersion: item.version)
        }
    }
    public func replaceContext(_ context: [ContextItem], for id: UUID) async throws {
        // The shell currently adds/edits items only. Reject removal until it has
        // an explicit archive/delete interaction; never silently discard data.
        try await mutate { device in
            let existing = try device.chartContext(patientId: id.uuidString)
            guard existing.allSatisfy({ old in context.contains { UUID(uuidString: old.id) == $0.id } }) else { throw FfiError.InvalidInput }
            for item in context {
                let old = existing.first { UUID(uuidString: $0.id) == item.id }
                let input = item.input(for: id)
                if let old, old.version == item.version, old.text == item.text, old.reviewed == input.reviewed,
                   old.category == input.category, old.source == input.source, old.clinicalAtMs == input.clinicalAtMs { continue }
                _ = try device.saveContext(input: input, expectedVersion: item.version)
            }
        }
    }
    public func updateNote(_ text: String, for id: UUID) async throws {
        try await mutate { device in
            let revision = try device.snapshot().revision
            try device.saveManualDraft(patientId: id.uuidString, text: text, expectedRevision: revision)
        }
    }
    public func savePreference(_ preference: SavedPreference) async throws {
        try await mutate { device in
            let kind: DefinitionKindDto
            switch preference.kind { case .template: kind = .template; case .admissionMessage: kind = .admissionMessage; case .dischargeInstructions: kind = .dischargeInstructions; case .custom: kind = .custom }
            _ = try device.saveDefinition(input: DefinitionDto(
                id: preference.id.uuidString, version: preference.version, name: preference.name,
                kind: kind, instructions: kind == .template ? "" : preference.instructions,
                sections: preference.section.map { [SectionPreferenceDto(section: $0.rawValue, instructions: preference.instructions)] } ?? [],
                archived: preference.archived, isDefault: preference.isDefault
            ), expectedVersion: preference.version)
        }
    }
    public func recordMedication(_ input: MedicationInput, for id: UUID) async throws {
        try await mutate { try $0.recordMedication(patientId: id.uuidString, input: input, atMs: epochNow()) }
    }
    public func recordDiagnosis(_ text: String, icd10Code: String?, primary: Bool, for id: UUID) async throws {
        try await mutate { try $0.recordDiagnosis(patientId: id.uuidString, text: text, icd10Code: icd10Code, primary: primary, atMs: epochNow()) }
    }
    public func recordDataReviewed(_ text: String, for id: UUID) async throws {
        try await mutate { try $0.recordDataReviewed(patientId: id.uuidString, text: text, atMs: epochNow()) }
    }
    public func setDisposition(_ input: DispositionInput, for id: UUID) async throws {
        try await mutate { try $0.setDisposition(patientId: id.uuidString, input: input, atMs: epochNow()) }
    }
    public func reviewReady(for id: UUID) async throws {
        try await mutate { try $0.reviewReady(patientId: id.uuidString, atMs: epochNow()) }
    }
    public func sign(for id: UUID, expectedVersion: UInt64) async throws {
        try await mutate { try $0.sign(patientId: id.uuidString, expectedVersion: expectedVersion, atMs: epochNow()) }
    }
    public func exportNote(for id: UUID) async throws -> String {
        try await session.perform { try $0.exportNote(patientId: id.uuidString) }
    }
    public func discardSyncConflict(eventID: UUID, for id: UUID) async throws {
        try await mutate { try $0.discardSyncConflict(patientId: id.uuidString, eventId: eventID.uuidString) }
    }
    public func definitionVersions(for id: UUID) async throws -> [SavedPreference] {
        try await session.perform { try $0.definitionVersions(definitionId: id.uuidString).map(savedPreference) }
    }
    public func duplicateDefinition(_ id: UUID, name: String) async throws -> UUID {
        let (newID, state) = try await session.perform { device in
            let copy = try device.duplicateDefinition(definitionId: id.uuidString, name: name)
            return (copy, try readSnapshot(device))
        }
        snapshot = state
        guard let uuid = UUID(uuidString: newID) else { throw FfiError.Internal }
        return uuid
    }
    public func restoreDefinition(_ id: UUID, version: UInt64, expectedVersion: UInt64) async throws {
        try await mutate { try $0.restoreDefinition(definitionId: id.uuidString, version: version, expectedVersion: expectedVersion) }
    }
    public func recordObjective(_ input: ObjectiveInput, for id: UUID) async throws {
        try await mutate { try $0.recordObjective(patientId: id.uuidString, input: input, atMs: epochNow()) }
    }
}

private func epoch(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded(.down)) }
private func epochNow() -> Int64 { epoch(Date()) }
private extension ContextItem {
    func input(for patientID: UUID) -> ChartContextDto {
        ChartContextDto(
            id: id.uuidString, patientId: patientID.uuidString, version: version,
            category: bridgeCategory(category), text: text, source: source,
            clinicalAtMs: observedAt.map(epoch), enteredAtMs: epoch(enteredAt), reviewed: !needsReview
        )
    }
}
private func bridgeCategory(_ category: ContextCategory) -> ChartCategory {
    switch category { case .history: return .history; case .medication: return .medication; case .vital: return .vital; case .lab: return .lab; case .imaging: return .imaging; case .treatment: return .treatment; case .diagnosis: return .diagnosis }
}
private func appCategory(_ category: ChartCategory) -> ContextCategory {
    switch category { case .history: return .history; case .medication: return .medication; case .vital: return .vital; case .lab: return .lab; case .imaging: return .imaging; case .treatment: return .treatment; case .diagnosis: return .diagnosis }
}
private func savedPreference(_ definition: DefinitionDto) throws -> SavedPreference {
    guard let id = UUID(uuidString: definition.id) else { throw FfiError.Internal }
    let kind: PreferenceKind
    switch definition.kind { case .template: kind = .template; case .admissionMessage: kind = .admissionMessage; case .dischargeInstructions: kind = .dischargeInstructions; case .custom: kind = .custom }
    let section = definition.sections.first
    return SavedPreference(
        id: id, name: definition.name, section: section.flatMap { TemplateSection(rawValue: $0.section) },
        instructions: section?.instructions ?? definition.instructions, isDefault: definition.isDefault,
        version: definition.version, kind: kind, archived: definition.archived
    )
}
private func readSnapshot(_ device: ErDevice) throws -> DeviceSnapshot {
    let state = try device.snapshot()
    let patients = try state.patients.map { patient -> PatientView in
        guard let id = UUID(uuidString: patient.id) else { throw FfiError.Internal }
        let note = try device.note(patientId: patient.id)
        let context = try device.chartContext(patientId: patient.id).map { item -> ContextItem in
            guard let id = UUID(uuidString: item.id) else { throw FfiError.Internal }
            return ContextItem(id: id, category: appCategory(item.category), text: item.text, source: item.source,
                observedAt: item.clinicalAtMs.map { Date(timeIntervalSince1970: Double($0) / 1000) },
                enteredAt: Date(timeIntervalSince1970: Double(item.enteredAtMs) / 1000), version: item.version, needsReview: !item.reviewed)
        }
        let consent: ConsentStatus
        switch patient.consent.status { case .unknown: consent = .unknown; case .granted: consent = .granted; case .declined: consent = .declined; case .revoked: consent = .revoked }
        let recorder: RecorderStatus
        switch patient.recording.status {
        case .recording: recorder = .recording
        case .paused: recorder = .paused
        case .interrupted: recorder = .interrupted
        case .pendingStop: recorder = .pendingStop
        case .ready, .unavailable: recorder = patient.recording.hardwareAvailable ? .ready : .unavailable
        }
        var view = PatientView(id: id, displayLabel: patient.room ?? "", chiefComplaint: patient.complaint,
            consent: consent, captureMode: patient.recording.solo ? .soloDictation : .ambient, recorder: recorder,
            context: context, note: note.manualDraft ?? "",
            canRecord: patient.recording.solo ? patient.soloEligible : patient.ambientEligible,
            pauseReason: patient.recording.reason)
        view.phase = note.phase
        view.noteVersion = note.projectionVersion
        view.signatureConfirmed = note.signatureConfirmed
        view.consentRecordedAt = patient.consent.recordedAtMs.map(dateFromMilliseconds)
        view.createdAt = dateFromMilliseconds(patient.createdAtMs)
        view.lastActivityAt = dateFromMilliseconds(note.lastActivityAtMs)
        view.encounterCount = note.encounterCount
        view.encounters = note.encounters
        if recorder == .recording, let segment = patient.recording.segmentId,
           let current = note.encounters.first(where: { $0.id == segment && $0.stoppedAtMs == nil }) {
            view.recordingStartedAt = dateFromMilliseconds(current.startedAtMs)
        }
        view.sections = note.sections
        view.objectiveItems = note.objectiveItems
        view.dataReviewed = note.dataReviewed
        view.dispositionKind = note.dispositionKind
        view.disposition = note.disposition
        view.dispositionText = note.dispositionText
        return view
    }
    let chunks = try device.audioStatus()
    // While recording, the chunk being written is a `.partial` file: expected, not a problem.
    let recording = patients.contains { $0.recorder == .recording }
    let leftovers = recording ? chunks.unfinishedFiles - min(chunks.unfinishedFiles, 1) : chunks.unfinishedFiles
    let audio = AudioPresentation(
        awaitingUpload: chunks.awaitingUpload, awaitingTranscript: chunks.awaitingTranscript, processed: chunks.processed,
        needsAttention: chunks.rejected + chunks.unclaimedFiles + leftovers + chunks.missingChunks + chunks.segmentsWithoutAudio
    )
    let preferences = try state.definitions.filter { !$0.archived }.map(savedPreference)
    let delivery = try device.syncStatus()
    let sync = SyncPresentation(
        lastSuccessAt: delivery.lastSuccessAtMs.map(dateFromMilliseconds),
        retryAt: delivery.retryAtMs.map(dateFromMilliseconds),
        status: delivery.status, queued: delivery.queuedEvents,
        awaitingConfirmation: delivery.awaitingDownload, conflicts: delivery.conflicts
    )
    let conflicts = delivery.conflicts == 0 ? [] : try device.syncConflicts().map { held -> SyncConflict in
        guard let id = UUID(uuidString: held.eventId), let patient = UUID(uuidString: held.patientId) else {
            throw FfiError.Internal
        }
        return SyncConflict(id: id, patientID: patient, room: held.room ?? "", complaint: held.complaint,
                            kind: held.kind, summary: held.summary, occurredAt: dateFromMilliseconds(held.occurredAtMs),
                            reason: held.reason, canDiscard: held.canDiscard)
    }
    return DeviceSnapshot(sync: sync, shiftID: state.shift.flatMap { UUID(uuidString: $0.id) },
                          selectedPatientID: state.shift?.selectedPatientId.flatMap(UUID.init(uuidString:)),
                          patients: patients, preferences: preferences, revision: state.revision, audio: audio, conflicts: conflicts)
}

private func dateFromMilliseconds(_ ms: Int64) -> Date {
    Date(timeIntervalSince1970: Double(ms) / 1000)
}
