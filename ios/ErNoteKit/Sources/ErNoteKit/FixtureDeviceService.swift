#if DEBUG
import Foundation

/// In-memory synthetic presentation data. Excluded from Release builds.
/// No microphone, network, transcription, generation, or clinical persistence.
@MainActor
public final class FixtureDeviceService: DeviceService {
    public let availability = ServiceAvailability.syntheticPreview
    public let capabilities: DeviceCapabilities
    private let scenario: Scenario?
    /// Every saved version of each template and prompt, oldest first.
    private var definitionHistory: [UUID: [SavedPreference]] = [:]
    public var onChange: (() -> Void)?
    /// How long `derivedDocumentReady` shows each job state.
    private let documentStep: Duration
    public private(set) var snapshot = DeviceSnapshot() {
        didSet {
            let idle = !snapshot.patients.contains { $0.recorder == .recording }
            for index in snapshot.patients.indices {
                let p = snapshot.patients[index]
                if let old = oldValue.patients.first(where: { $0.id == p.id }),
                   old.phase != p.phase || old.sections != p.sections || old.objectiveItems != p.objectiveItems ||
                   old.dataReviewed != p.dataReviewed || old.disposition != p.disposition || old.encounters != p.encounters {
                    snapshot.patients[index].noteVersion = old.noteVersion + 1
                }
                // Stand in for Step 7B's input revision. A later chart edit invalidates the
                // offer, but scratch text, selection and another visit's recording do not.
                if let candidate = p.mdmCandidate, !candidate.isStale,
                   let old = oldValue.patients.first(where: { $0.id == p.id }),
                   old.mdmCandidate?.id == candidate.id,
                   old.sections != p.sections || old.objectiveItems != p.objectiveItems ||
                   old.context != p.context || old.dataReviewed != p.dataReviewed ||
                   old.disposition != p.disposition || old.encounters != p.encounters {
                    snapshot.patients[index].mdmCandidate?.isStale = true
                }
                snapshot.patients[index].canRecord = capabilities.recording && idle
                    && snapshot.selectedPatientID == p.id && (p.captureMode == .soloDictation || p.consent == .granted)
                    && [.registered, .idle, .finalizing].contains(p.phase)
            }
        }
    }

    public enum Scenario: String, CaseIterable, Sendable {
        case emptyShift, fivePatients, processing, offlineQueue, mdmRunning, staleDraft
        case pendingSignOff, signed, derivedDocumentReady, syncConflict
        case networkBlocked, signInNeeded, interrupted, stopping, storageLow, encounterGap
        /// iOS refuses this app the microphone (mockup 4c). Every other fact is `fivePatients`.
        case microphoneOff
        case closeoutComplete, closeoutFailure
        /// RM 4's MDM request failed. Its chart is unchanged and it can be asked for again.
        case mdmFailed
        /// RM 12 has an MDM, but the encounter transcript has not arrived yet.
        case reviewPendingTranscript
        /// RM 4 has three encounters, results, medications and diagnoses, with no disposition yet.
        case chartData
        /// Held changes on two visits, one from an earlier shift with a recording that cannot be
        /// discarded, and audio at every step. `syncConflict` holds one change, on Hall 2.
        case syncAttention
        /// No patients. Templates and prompts of every kind, saved out of the order they are shown in.
        case savedDefinitions
        /// Hall 2 is signed, with the `savedDefinitions` prompts. `derivedDocumentReady` has one
        /// finished document, and is the only scenario where running a prompt finishes.
        /// `derivedDocumentFailed` has a failed request, and a new one stays queued.
        /// `closeoutComplete` has the prompts and the finished document too, with no recording strip.
        case derivedDocumentFailed
        // `staleDraft`: RM 12 has four changes since its MDM draft (`addChangesSinceDraft`).
    }

    public init(
        scenario: Scenario? = nil, capabilities: DeviceCapabilities? = nil,
        referenceDate: Date = Date(timeIntervalSince1970: 1_790_000_252), documentStep: Duration = .seconds(1)
    ) {
        self.documentStep = documentStep
        var defaults = DeviceCapabilities()
        if scenario != nil {
            defaults.recording = true
            defaults.sync = true
            defaults.mdmRequest = true
            defaults.mdmRefresh = true
            defaults.derivedDocuments = true
            defaults.sectionEditing = true
            defaults.reassignment = true
        }
        self.capabilities = capabilities ?? defaults
        self.scenario = scenario
        guard let scenario else { return }
        snapshot.shiftID = Self.seedID(100)
        snapshot.sync = SyncPresentation(status: "up_to_date")
        if [.savedDefinitions, .derivedDocumentReady, .derivedDocumentFailed, .closeoutComplete].contains(scenario) {
            addDefinitions()
        }
        guard ![.emptyShift, .savedDefinitions].contains(scenario) else { return }

        let roster: [(String, String, ClinicalPhaseDto)] = [
            ("RM 7", "Chest pressure", .encountering),
            ("RM 4", "Left ankle injury", .idle),
            ("RM 12", "Shortness of breath", .finalizing),
            ("RM 3", "Abdominal pain", .pendingSignOff),
            ("Hall 2", "Headache", .signed)
        ]
        for (offset, entry) in roster.enumerated() {
            let (room, complaint, phase) = entry
            let live = phase == .encountering
            let start = Int64(referenceDate.timeIntervalSince1970 * 1000) - 252_000 - Int64(offset * 600_000)
            let encounter = Self.seedID(20 + offset).uuidString
            var patient = PatientView(
                id: Self.seedID(offset), displayLabel: room, chiefComplaint: complaint,
                consent: .granted, recorder: live ? .recording : .paused
            )
            patient.phase = phase
            patient.createdAt = Date(timeIntervalSince1970: Double(start) / 1000 - 90)
            patient.consentRecordedAt = Date(timeIntervalSince1970: Double(start) / 1000 - 30)
            patient.recordingStartedAt = live ? Date(timeIntervalSince1970: Double(start) / 1000) : nil
            patient.lastActivityAt = Date(timeIntervalSince1970: Double(start) / 1000 + (live ? 0 : 180))
            patient.encounterCount = 1
            patient.encounters = [EncounterDto(
                id: encounter, number: 1, solo: false, startedAtMs: start,
                stoppedAtMs: live ? nil : start + 120_000, audioStatus: live ? "recording" : "transcribed",
                transcriptReady: !live, summarized: !live
            )]
            if !live {
                patient.sections = [NoteSectionDto(
                    section: "hpi", content: "Synthetic visit for \(complaint.lowercased()).",
                    version: 1, generatedAtMs: start + 180_000, sourceEncounterIds: [encounter]
                )]
            }
            snapshot.patients.append(patient)
        }
        snapshot.selectedPatientID = snapshot.patients[0].id
        switch scenario {
        case .emptyShift, .savedDefinitions, .fivePatients, .storageLow, .closeoutFailure, .microphoneOff: break
        case .closeoutComplete:
            pauseCurrent()
            snapshot.selectedPatientID = nil
            for index in snapshot.patients.indices {
                let encounter = snapshot.patients[index].encounters[0]
                snapshot.patients[index].phase = .signed
                snapshot.patients[index].encounters = [EncounterDto(
                    id: encounter.id, number: 1, solo: false, startedAtMs: encounter.startedAtMs,
                    stoppedAtMs: encounter.startedAtMs + 120_000, audioStatus: "transcribed",
                    transcriptReady: true, summarized: true
                )]
            }
        case .processing:
            snapshot.selectedPatientID = nil
            for (index, status) in ["uploaded", "recorded", "transcribed"].enumerated() {
                var patient = snapshot.patients[index]
                let encounter = patient.encounters[0]
                patient.phase = .idle
                patient.recorder = .paused
                patient.recordingStartedAt = nil
                patient.sections = []
                patient.encounters = [EncounterDto(
                    id: encounter.id, number: 1, solo: false, startedAtMs: encounter.startedAtMs,
                    stoppedAtMs: encounter.startedAtMs + 120_000, audioStatus: status,
                    transcriptReady: status == "transcribed", summarized: false
                )]
                snapshot.patients[index] = patient
            }
            snapshot.sync = SyncPresentation(status: "pending")
            snapshot.audio = AudioPresentation(awaitingUpload: 1, awaitingTranscript: 1)
        case .offlineQueue: snapshot.sync = SyncPresentation(lastSuccessAt: referenceDate.addingTimeInterval(-1252), status: "offline", queued: 11)
        case .syncConflict:
            // The signed note arrived by sync before this entry was sent.
            hold([SyncConflict(
                id: Self.seedID(90), patientID: snapshot.patients[4].id, room: "Hall 2", complaint: "Headache",
                kind: "data_reviewed", summary: "Synthetic outside CT report reviewed",
                occurredAt: referenceDate.addingTimeInterval(-900), reason: "note_signed"
            )], lastSuccessAt: referenceDate.addingTimeInterval(-300))
        case .syncAttention: addHeldChanges(referenceDate: referenceDate)
        case .networkBlocked: snapshot.sync = SyncPresentation(lastSuccessAt: referenceDate.addingTimeInterval(-640), status: "network_blocked", queued: 4)
        case .signInNeeded: snapshot.sync = SyncPresentation(lastSuccessAt: referenceDate.addingTimeInterval(-3_480), status: "authentication", queued: 1, awaitingConfirmation: 2)
        case .interrupted:
            // The app closed while RM 7 was recording. The note stays in its open encounter.
            snapshot.patients[0].recorder = .interrupted
            snapshot.patients[0].recordingStartedAt = nil
        case .encounterGap:
            let encounter = snapshot.patients[0].encounters[0]
            let stoppedAt = encounter.startedAtMs + 120_000
            pauseCurrent(at: stoppedAt)
            snapshot.patients[0].encounters[0] = EncounterDto(
                id: encounter.id, number: encounter.number, solo: encounter.solo, startedAtMs: encounter.startedAtMs,
                stoppedAtMs: stoppedAt, audioStatus: "failed",
                transcriptReady: true, summarized: false
            )
        case .stopping:
            // Pause was asked for, but the last segment is not saved yet.
            snapshot.patients[0].recorder = .pendingStop
            snapshot.patients[0].recordingStartedAt = nil
        case .mdmRunning:
            snapshot.patients[1].mdmRunning = true
            snapshot.patients[1].mdmJob = MdmJob(.running, requestedAt: referenceDate.addingTimeInterval(-24))
        case .mdmFailed:
            snapshot.patients[1].mdmJob = MdmJob(.failed, requestedAt: referenceDate.addingTimeInterval(-95))
        // RM 12 gets its changes once its MDM exists, below.
        case .staleDraft: break
        case .reviewPendingTranscript:
            let visit = snapshot.patients[2].encounters[0]
            snapshot.patients[2].encounters[0] = EncounterDto(
                id: visit.id, number: visit.number, solo: visit.solo, startedAtMs: visit.startedAtMs,
                stoppedAtMs: visit.stoppedAtMs, audioStatus: "uploaded", transcriptReady: false, summarized: false
            )
        case .pendingSignOff: snapshot.patients[2].phase = .pendingSignOff
        case .signed:
            snapshot.patients[2].phase = .signed
            snapshot.patients[2].context = [
                ContextItem(id: Self.seedID(70), category: .history, text: "Synthetic prior visit",
                            source: "Outside record", observedAt: nil, enteredAt: referenceDate)
            ]
        case .chartData: addChart(to: 1, referenceDate: referenceDate)
        // Hall 2 gets its document once its note version is set, below.
        case .derivedDocumentReady, .derivedDocumentFailed: break
        }
        for index in snapshot.patients.indices where snapshot.patients[index].phase != .idle && index >= 2 {
            let encounter = snapshot.patients[index].encounters[0]
            snapshot.patients[index].sections.append(NoteSectionDto(
                section: "mdm", content: "Synthetic decision making draft.", version: 2,
                generatedAtMs: encounter.startedAtMs + 180_000, sourceEncounterIds: [encounter.id]
            ))
        }
        if scenario == .staleDraft { addChangesSinceDraft(to: 2, referenceDate: referenceDate) }
        for index in snapshot.patients.indices {
            let phase = snapshot.patients[index].phase
            snapshot.patients[index].signatureConfirmed = phase == .signed
            snapshot.patients[index].noteVersion = phase == .signed ? 4 : phase == .pendingSignOff ? 3 : 2
        }
        if [.derivedDocumentReady, .derivedDocumentFailed, .closeoutComplete].contains(scenario),
           let prompt = snapshot.preferences.first(where: { $0.kind == .dischargeInstructions }) {
            let ready = scenario != .derivedDocumentFailed
            snapshot.patients[4].derivedDocuments = [DerivedDocument(
                id: Self.seedID(300), prompt: prompt, noteVersion: snapshot.patients[4].noteVersion,
                requestedAt: referenceDate.addingTimeInterval(-95), status: ready ? .done : .failed,
                text: ready ? Self.documentText(prompt) : nil
            )]
        }
    }

    private static func documentText(_ prompt: SavedPreference) -> String {
        "Synthetic document from the prompt \u{201C}\(prompt.name)\u{201D}. It was not generated.\n\n"
            + "Rest today. Return for a severe or sudden headache, a fever or new weakness."
    }

    /// Records the request beside the note, never in it: queued, or waiting while sync is
    /// offline. Only `derivedDocumentReady` goes on to finish it, with text that says it is synthetic.
    public func runPrompt(_ promptID: UUID, version: UInt64, noteVersion: UInt64, for id: UUID) async throws {
        guard capabilities.derivedDocuments else { throw DeviceServiceError.unavailable }
        let i = try index(of: id)
        try refuseHeld(id)
        let patient = snapshot.patients[i]
        guard patient.phase == .signed else { throw FfiError.InvalidState }
        guard let prompt = snapshot.preferences.first(where: { $0.id == promptID }), prompt.kind != .template else {
            throw FfiError.NotFound
        }
        guard prompt.version == version, patient.noteVersion == noteVersion else { throw FfiError.Conflict }
        let earlier = patient.derivedDocuments.filter { $0.promptID == promptID }
        guard earlier.allSatisfy(\.status.isTerminal) else { throw FfiError.InvalidState }

        let offline = ["offline", "network_blocked", "authentication"].contains(snapshot.sync.status)
        let document = DerivedDocument(
            prompt: prompt, noteVersion: noteVersion, requestedAt: .now, status: offline ? .waitingForConnection : .queued
        )
        // A new request takes the place of the same prompt's failed one. Finished documents stay.
        snapshot.patients[i].derivedDocuments.removeAll { $0.promptID == promptID && $0.status == .failed }
        snapshot.patients[i].derivedDocuments.insert(document, at: 0)
        guard scenario == .derivedDocumentReady else { return }
        Task { [weak self, documentStep] in
            for status in [DerivedDocument.Status.running, .done] {
                try? await Task.sleep(for: documentStep)
                self?.advance(document.id, of: id, to: status, text: status == .done ? Self.documentText(prompt) : nil)
            }
        }
    }

    /// A held change never blocks these two, as it never blocks copying the note.
    public func reviewDocument(_ documentID: UUID, for id: UUID) async throws {
        let (i, position) = try finishedDocument(documentID, of: id)
        guard snapshot.patients[i].derivedDocuments[position].reviewedAt == nil else { return }
        snapshot.patients[i].derivedDocuments[position].reviewedAt = .now
    }

    public func recordExport(_ kind: DerivedDocument.Export.Kind, of documentID: UUID, for id: UUID) async throws {
        let (i, position) = try finishedDocument(documentID, of: id)
        guard snapshot.patients[i].derivedDocuments[position].reviewedAt != nil else { throw FfiError.InvalidState }
        snapshot.patients[i].derivedDocuments[position].lastExport = .init(kind, at: .now)
    }

    /// Where a document is, if its text is here and the note is still the one it was made from.
    private func finishedDocument(_ documentID: UUID, of id: UUID) throws -> (patient: Int, document: Int) {
        guard capabilities.derivedDocuments else { throw DeviceServiceError.unavailable }
        let i = try index(of: id)
        guard let position = snapshot.patients[i].derivedDocuments.firstIndex(where: { $0.id == documentID }) else {
            throw FfiError.NotFound
        }
        let document = snapshot.patients[i].derivedDocuments[position]
        guard document.finishedText != nil, document.matches(snapshot.patients[i]) else { throw FfiError.InvalidState }
        return (i, position)
    }

    private func advance(_ document: UUID, of patient: UUID, to status: DerivedDocument.Status, text: String?) {
        guard let i = snapshot.patients.firstIndex(where: { $0.id == patient }),
              let position = snapshot.patients[i].derivedDocuments.firstIndex(where: { $0.id == document }) else { return }
        var next = snapshot.patients[i].derivedDocuments[position]
        next.status = status
        next.text = text
        snapshot.patients[i].derivedDocuments[position] = next
        onChange?()
    }

    /// RM 12's MDM draft was generated from encounter 1. A re-evaluation, a lab, a medication
    /// and a consult arrived after it. The lab was drawn before the draft and resulted after,
    /// so its clinical time is earlier than the draft's: the list, not the times, says it is new.
    private func addChangesSinceDraft(to index: Int, referenceDate: Date) {
        let reference = Int64(referenceDate.timeIntervalSince1970 * 1000)
        func date(_ msBefore: Int64) -> Date { Date(timeIntervalSince1970: Double(reference - msBefore) / 1000) }
        var patient = snapshot.patients[index]
        let first = patient.encounters[0]
        let reevaluation = EncounterDto(
            id: Self.seedID(80).uuidString, number: 2, solo: true, startedAtMs: reference - 900_000,
            stoppedAtMs: reference - 805_000, audioStatus: "transcribed", transcriptReady: true, summarized: true
        )
        let troponin = ObjectiveDto(
            flag: "abnormal", value: 0.08, unit: "ng/mL", id: Self.seedID(81).uuidString, category: .lab,
            summary: "Synthetic troponin I: 0.08 ng/mL", source: "manual",
            clinicalAtMs: first.startedAtMs + 60_000
        )
        let aspirin = ObjectiveDto(
            flag: nil, value: nil, unit: nil, id: Self.seedID(82).uuidString, category: .medication,
            summary: "Synthetic aspirin 324 mg PO", source: "manual", clinicalAtMs: reference - 1_000_000
        )
        let consult = "Synthetic cardiology consult, agrees with observation admission for serial troponins."

        patient.mdmIsStale = true
        patient.encounters.append(reevaluation)
        patient.encounterCount = 2
        if let hpi = patient.sections.firstIndex(where: { $0.section == "hpi" }) {
            patient.sections[hpi] = NoteSectionDto(
                section: "hpi",
                content: "Synthetic visit for shortness of breath. On re-evaluation, breathing is easier after treatment.",
                version: 2, generatedAtMs: reference - 780_000, sourceEncounterIds: [first.id, reevaluation.id]
            )
        }
        patient.objectiveItems += [troponin, aspirin]
        patient.dataReviewed.append(consult)
        patient.changesSinceDraft = [
            DraftChange(id: "reviewed-0", item: .dataReviewed(consult), arrivedAt: date(360_000)),
            DraftChange(id: troponin.id, item: .objective(troponin), arrivedAt: date(600_000)),
            DraftChange(id: reevaluation.id, item: .encounter(id: reevaluation.id), arrivedAt: date(805_000)),
            DraftChange(id: aspirin.id, item: .objective(aspirin), arrivedAt: date(1_000_000))
        ]
        if capabilities.mdmRefresh {
            patient.mdmCandidate = MdmCandidate(
                id: Self.seedID(83), replacesVersion: 2,
                draft: NoteSectionDto(
                    section: "mdm",
                    content: "Synthetic re-evaluation: breathing improved. Troponin I was 0.08 ng/mL. Aspirin given. Cardiology agreed with observation for serial troponins.",
                    version: 3, generatedAtMs: reference - 300_000,
                    sourceEncounterIds: [first.id, reevaluation.id]
                )
            )
        }
        snapshot.patients[index] = patient
    }

    private func hold(_ changes: [SyncConflict], lastSuccessAt: Date) {
        snapshot.conflicts = changes
        snapshot.sync = SyncPresentation(
            lastSuccessAt: lastSuccessAt, status: "conflict", conflicts: UInt64(changes.count)
        )
    }

    /// RM 3 was marked ready to sign twice, and the server's copy came first. RM 9 is a visit
    /// from an earlier shift whose note was signed before its last recording and lab were sent.
    private func addHeldChanges(referenceDate: Date) {
        func change(
            _ number: Int, _ kind: String, _ reason: String, summary: String? = nil, ago: TimeInterval, canDiscard: Bool = true
        ) -> SyncConflict {
            let earlier = number > 91
            return SyncConflict(
                id: Self.seedID(number), patientID: Self.seedID(earlier ? 95 : 3), room: earlier ? "RM 9" : "RM 3",
                complaint: earlier ? "Synthetic dizziness" : "Abdominal pain", kind: kind, summary: summary,
                occurredAt: referenceDate.addingTimeInterval(-ago), reason: reason, canDiscard: canDiscard
            )
        }
        hold([
            change(92, "recording_started", "note_signed", ago: 90_000, canDiscard: false),
            change(93, "recording_stopped", "note_signed", ago: 89_880, canDiscard: false),
            change(94, "lab", "note_signed", summary: "Synthetic sodium: 139 mmol/L", ago: 89_700),
            change(91, "review_ready", "not_awaiting_review", ago: 600)
        ], lastSuccessAt: referenceDate.addingTimeInterval(-300))
        snapshot.sync.queued = 2
        snapshot.sync.awaitingConfirmation = 1
        snapshot.audio = AudioPresentation(awaitingUpload: 2, awaitingTranscript: 1, processed: 4, needsAttention: 1)
        for (index, status) in [(1, "failed"), (2, "uploaded")] {
            let visit = snapshot.patients[index].encounters[0]
            snapshot.patients[index].encounters[0] = EncounterDto(
                id: visit.id, number: visit.number, solo: visit.solo, startedAtMs: visit.startedAtMs,
                stoppedAtMs: visit.stoppedAtMs, audioStatus: status, transcriptReady: false, summarized: false
            )
        }
    }

    /// Like the core, a visit with a held change takes no edit, answer or recording.
    private func refuseHeld(_ id: UUID) throws {
        if snapshot.conflicts.contains(where: { $0.patientID == id }) { throw FfiError.Conflict }
    }

    public func discardSyncConflict(eventID: UUID, for id: UUID) async throws {
        guard let position = snapshot.conflicts.firstIndex(where: { $0.id == eventID && $0.patientID == id }) else {
            throw FfiError.Conflict
        }
        guard snapshot.conflicts[position].canDiscard else { throw FfiError.InvalidState }
        var next = snapshot
        next.conflicts.remove(at: position)
        next.sync.conflicts = UInt64(next.conflicts.count)
        if next.conflicts.isEmpty { next.sync.status = "pending" }
        snapshot = next
    }

    private static func seedID(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", number + 1))!
    }

    public func endShift() throws {
        if scenario == .closeoutFailure { throw FfiError.Storage }
        snapshot = DeviceSnapshot()
    }
    public func clearSelection() {
        pauseCurrent()
        snapshot.selectedPatientID = nil
    }

    /// What the core reports when the server refuses the account, and once it accepts a new token:
    /// then the queue waits for the next round.
    public func answerAccount(accepted: Bool) {
        if !accepted {
            snapshot.sync.status = "authentication"
        } else if snapshot.sync.status == "authentication" {
            snapshot.sync.status = "pending"
        }
    }

    private func pauseCurrent(reason: String? = nil, at: Int64? = nil) {
        // Like the core, pausing again finishes a stop that did not complete.
        guard let i = snapshot.patients.firstIndex(where: { $0.recorder == .recording || $0.recorder == .pendingStop })
        else { return }
        snapshot.patients[i].recorder = .paused
        snapshot.patients[i].pauseReason = reason
        snapshot.patients[i].recordingStartedAt = nil
        snapshot.patients[i].phase = .idle
        guard let open = snapshot.patients[i].encounters.last, open.stoppedAtMs == nil else { return }
        snapshot.patients[i].encounters.removeLast()
        snapshot.patients[i].encounters.append(EncounterDto(
            id: open.id, number: open.number, solo: open.solo, startedAtMs: open.startedAtMs,
            stoppedAtMs: max(open.startedAtMs, at ?? Self.now), audioStatus: "recorded",
            transcriptReady: false, summarized: false
        ))
    }

    private static var now: Int64 { Int64(Date.now.timeIntervalSince1970 * 1000) }

    private func addChart(to index: Int, referenceDate: Date) {
        let reference = Int64(referenceDate.timeIntervalSince1970 * 1000)
        func item(
            _ number: Int, _ category: ChartCategory, _ summary: String, flag: String? = nil,
            value: Double? = nil, unit: String? = nil
        ) -> ObjectiveDto {
            ObjectiveDto(
                flag: flag, value: value, unit: unit, id: Self.seedID(60 + number).uuidString, category: category,
                summary: summary, source: "manual", clinicalAtMs: category == .diagnosis ? nil : reference - 1_200_000
            )
        }
        var patient = snapshot.patients[index]
        patient.createdAt = Date(timeIntervalSince1970: Double(reference) / 1000 - 5_160)
        patient.encounters = [(5_000, 450, false), (2_400, 311, false), (900, 48, true)].enumerated().map { offset, visit in
            let start = reference - Int64(visit.0) * 1000
            return EncounterDto(
                id: Self.seedID(50 + offset).uuidString, number: UInt32(offset + 1), solo: visit.2, startedAtMs: start,
                stoppedAtMs: start + Int64(visit.1) * 1000, audioStatus: "transcribed",
                transcriptReady: true, summarized: true
            )
        }
        patient.encounterCount = 3
        patient.sections = [NoteSectionDto(
            section: "hpi",
            content: "Synthetic adult with left ankle pain after a misstep on stairs about two hours before arrival. "
                + "Pain is over the lateral malleolus, 6/10, worse with weight. No numbness and no other injury.",
            version: 4, generatedAtMs: reference - 600_000, sourceEncounterIds: patient.encounters.map(\.id)
        )]
        patient.objectiveItems = [
            item(0, .imaging, "Synthetic ankle X-ray: lateral malleolus fracture", flag: "critical"),
            item(1, .lab, "Synthetic potassium: 3.1 mmol/L abnormal", flag: "abnormal", value: 3.1, unit: "mmol/L"),
            item(2, .lab, "Synthetic sodium: 139 mmol/L", flag: "normal", value: 139, unit: "mmol/L"),
            item(3, .vital, "Synthetic heart rate: 88 bpm", value: 88, unit: "bpm"),
            item(4, .medication, "Synthetic ibuprofen 400 mg PO"),
            item(5, .medication, "Synthetic lisinopril 10 mg"),
            item(6, .diagnosis, "Synthetic left ankle fracture")
        ]
        patient.dataReviewed = ["Synthetic outside record reviewed"]
        snapshot.patients[index] = patient
    }

    /// Records the request and stops there: queued, or waiting while sync is offline. Nothing is
    /// generated, so no fixture text can pass for a result. Scenarios draw the later states.
    public func requestMDM(for id: UUID) async throws {
        let i = try index(of: id)
        let p = snapshot.patients[i]
        func hasText(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        try refuseHeld(id)
        let evidence = p.sections.contains { $0.section == "hpi" && hasText($0.content) }
            || !p.objectiveItems.isEmpty || !p.dataReviewed.isEmpty || p.dispositionKind != nil
        guard capabilities.mdmRequest, p.phase == .idle, !p.mdmRunning else { throw FfiError.InvalidState }
        guard evidence else { throw FfiError.InvalidInput }
        let offline = ["offline", "network_blocked", "authentication"].contains(snapshot.sync.status)
        snapshot.patients[i].mdmJob = MdmJob(offline ? .waitingForConnection : .queued, requestedAt: .now)
        snapshot.patients[i].mdmRunning = true
    }

    public func resolveMDM(_ decision: MdmCandidate.Decision, candidateID: UUID, for id: UUID) async throws {
        let index = try editableChart(id)
        var patient = snapshot.patients[index]
        guard capabilities.mdmRefresh, patient.mdmIsStale, !patient.mdmRunning,
              [.finalizing, .pendingSignOff].contains(patient.phase),
              let candidate = patient.mdmCandidate, candidate.id == candidateID,
              let mdm = patient.sections.firstIndex(where: { $0.section == "mdm" }),
              patient.sections[mdm].version == candidate.replacesVersion else { throw FfiError.Conflict }

        if decision == .useNew {
            guard !candidate.isStale else { throw FfiError.Conflict }
            patient.sections[mdm] = candidate.draft
            patient.manuallyEditedSections.remove("mdm")
            patient.mdmBeforeEdits = nil
            patient.phase = .finalizing
            patient.mdmIsStale = false
            patient.changesSinceDraft = []
        }
        patient.mdmCandidate = nil
        snapshot.patients[index] = patient
    }

    /// Preview one manual revision per save, without changing the underlying chart data.
    public func saveSection(_ text: String, replacing original: NoteSectionRevision) async throws {
        guard capabilities.sectionEditing else { throw DeviceServiceError.unavailable }
        let index = try editableChart(original.patientID)
        var patient = snapshot.patients[index]
        guard [.finalizing, .pendingSignOff].contains(patient.phase) else { throw FfiError.InvalidState }
        guard NoteSectionRevision.order.contains(original.id), original.accepts(text) else {
            throw FfiError.InvalidInput
        }
        guard NoteSectionRevision(original.id, in: patient) == original else { throw FfiError.Conflict }

        let edited = NoteSectionDto(
            section: original.id, content: text, version: (original.section?.version ?? 0) + 1,
            generatedAtMs: Self.now, sourceEncounterIds: original.section?.sourceEncounterIds ?? []
        )
        if let position = patient.sections.firstIndex(where: { $0.section == original.id }) {
            patient.sections[position] = edited
        } else {
            patient.sections.append(edited)
        }
        let firstEdit = patient.manuallyEditedSections.insert(original.id).inserted
        if original.id == "mdm", firstEdit {
            patient.mdmBeforeEdits = original.section
        }
        patient.phase = .finalizing
        snapshot.patients[index] = patient
    }

    public func reviewReady(for id: UUID) async throws {
        let index = try editableChart(id)
        let patient = snapshot.patients[index]
        guard patient.phase == .finalizing,
              patient.sections.contains(where: {
                  $0.section == "mdm" && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              }),
              patient.encounters.allSatisfy({ $0.stoppedAtMs != nil && $0.transcriptReady })
        else { throw FfiError.InvalidState }
        snapshot.patients[index].phase = .pendingSignOff
    }

    public func sign(for id: UUID, expectedVersion: UInt64) async throws {
        let index = try editableChart(id)
        var patient = snapshot.patients[index]
        guard patient.phase == .pendingSignOff else { throw FfiError.InvalidState }
        guard patient.noteVersion == expectedVersion else { throw FfiError.Conflict }
        patient.phase = .signed
        // Only the dedicated preview simulates immediate read-back. Other saves queue locally.
        patient.signatureConfirmed = scenario == .pendingSignOff
        if !patient.signatureConfirmed {
            snapshot.sync.queued += 1
            if snapshot.sync.status == "up_to_date" { snapshot.sync.status = "pending" }
        }
        snapshot.patients[index] = patient
    }

    /// The core's layout and closing line, filled from this visit's synthetic chart. Like the
    /// core, it leaves out the scratch note and pasted context.
    public func exportNote(for id: UUID) async throws -> String {
        let patient = snapshot.patients[try index(of: id)]
        func section(_ key: String) -> String? {
            let text = NoteSectionRevision(key, in: patient).text
            return text.isEmpty ? nil : text
        }
        func entries(_ categories: ChartCategory...) -> String? {
            let lines = patient.objectiveItems.filter { categories.contains($0.category) }.map(\.summary)
            return lines.isEmpty ? nil : lines.joined(separator: "\n")
        }
        let blocks: [(String, String?)] = [
            ("HPI", section("hpi")),
            ("Review of Systems", section("ros") ?? "See HPI"),
            ("Physical Exam", section("exam")),
            ("Results Reviewed", entries(.lab, .imaging, .vital)),
            ("Medications", entries(.medication)),
            ("Data Reviewed", section("results")),
            ("Medical Decision Making", section("mdm")),
            ("Diagnoses", entries(.diagnosis))
        ]
        return "ED PROVIDER NOTE\n\nChief Complaint: \(patient.chiefComplaint)\n\n"
            + blocks.compactMap { title, text in text.map { "\(title):\n\($0)\n\n" } }.joined()
            + (section("disposition").map { "Disposition: \($0)\n" } ?? "")
            + "\n---\nNote assisted by AI documentation tool. All content reviewed and approved by signing provider.\n"
    }

    public func pauseRecording(for id: UUID) async throws {
        guard snapshot.selectedPatientID == id else { throw FfiError.InvalidState }
        pauseCurrent(reason: "clinician_pause")
    }

    public func prepareMicrophone() async -> Bool { scenario != .microphoneOff }

    public func startRecording(for id: UUID) async throws {
        let i = try index(of: id)
        let patient = snapshot.patients[i]
        guard capabilities.recording, snapshot.selectedPatientID == id,
              patient.captureMode == .soloDictation || patient.consent == .granted,
              patient.phase != .signed, patient.phase != .pendingSignOff else { throw FfiError.InvalidState }
        try refuseHeld(id)
        // The selection has already stopped the previous recording by now.
        if scenario == .storageLow { throw DeviceServiceError.storageLow }
        snapshot.patients[i].recorder = .recording
        snapshot.patients[i].recordingStartedAt = .now
        snapshot.patients[i].encounterCount += 1
        snapshot.patients[i].encounters.append(EncounterDto(
            id: UUID().uuidString, number: snapshot.patients[i].encounterCount, solo: patient.captureMode == .soloDictation,
            startedAtMs: Self.now, stoppedAtMs: nil, audioStatus: "recording",
            transcriptReady: false, summarized: false
        ))
        snapshot.patients[i].phase = .encountering
    }

    public func startShift() {
        if snapshot.shiftID == nil { snapshot.shiftID = UUID() }
    }

    public func createPatient(displayLabel: String, chiefComplaint: String) -> UUID {
        let id = UUID()
        var patient = PatientView(
            id: id, displayLabel: displayLabel, chiefComplaint: chiefComplaint,
            recorder: capabilities.recording ? .ready : .unavailable
        )
        patient.createdAt = .now
        snapshot.patients.append(patient)
        return id
    }

    public func selectPatient(_ id: UUID) throws {
        _ = try index(of: id)
        guard snapshot.selectedPatientID != id else { return }
        // The core can't pause an interrupted segment, so it refuses the selection as well.
        guard !snapshot.patients.contains(where: { $0.recorder == .interrupted }) else { throw FfiError.Recovery }
        pauseCurrent(reason: "patient_switch")
        snapshot.selectedPatientID = id
    }

    /// The same rules as the core's `set_consent`, so a preview never shows an answer the core
    /// would refuse, or a recording it would have paused.
    public func setConsent(_ consent: ConsentStatus, for id: UUID) throws {
        let index = try index(of: id)
        let patient = snapshot.patients[index]
        guard patient.phase != .signed else { throw FfiError.InvalidState }
        // Safety precedes storage: any answer but Granted pauses this patient's own
        // recording, in either mode. The core can't pause an interrupted segment.
        if consent != .granted {
            switch patient.recorder {
            case .interrupted: throw FfiError.Recovery
            case .recording, .pendingStop: pauseCurrent(reason: "consent_changed")
            default: break
            }
        }
        // The core saves nothing else while a stop is unsaved.
        guard !snapshot.patients.contains(where: { $0.recorder == .pendingStop }) else { throw FfiError.Recovery }
        try refuseHeld(id)
        snapshot.patients[index].consent = consent
        snapshot.patients[index].consentRecordedAt = .now
    }

    public func setCaptureMode(_ mode: CaptureMode, for id: UUID) throws {
        let index = try index(of: id)
        guard snapshot.patients[index].phase != .signed else { throw FfiError.InvalidState }
        // Like the core: an open segment keeps its mode. Other patients can still change,
        // unless a stop is unsaved, when the core refuses every edit.
        guard ![.recording, .pendingStop, .interrupted].contains(snapshot.patients[index].recorder) else {
            throw FfiError.InvalidState
        }
        guard !snapshot.patients.contains(where: { $0.recorder == .pendingStop }) else { throw FfiError.Recovery }
        try refuseHeld(id)
        snapshot.patients[index].captureMode = mode
    }

    // Synthetic entries only. Mirror the chart projection without selecting the visit.
    private func editableChart(_ id: UUID) throws -> Int {
        let index = try index(of: id)
        guard snapshot.patients[index].phase != .signed else { throw FfiError.InvalidState }
        guard !snapshot.patients.contains(where: { $0.recorder == .pendingStop }) else { throw FfiError.Recovery }
        try refuseHeld(id)
        return index
    }

    public func recordObjective(_ input: ObjectiveInput, for id: UUID) throws {
        let index = try editableChart(id)
        let itemID = UUID().uuidString
        let item: ObjectiveDto
        switch input {
        case let .lab(name, value, unit, abnormal):
            item = ObjectiveDto(
                flag: abnormal ? "abnormal" : "normal", value: value, unit: unit, id: itemID, category: .lab,
                summary: "\(name): \(value) \(unit)", source: "manual", clinicalAtMs: Self.now
            )
        case let .imaging(modality, bodyPart, impression, critical):
            item = ObjectiveDto(
                flag: critical ? "critical" : nil, value: nil, unit: nil, id: itemID, category: .imaging,
                summary: "\(modality) \(bodyPart): \(impression)", source: "manual", clinicalAtMs: Self.now
            )
        case let .vital(kind, value, unit):
            item = ObjectiveDto(
                flag: nil, value: value, unit: unit, id: itemID, category: .vital,
                summary: "\(kind): \(value) \(unit)", source: "manual", clinicalAtMs: Self.now
            )
        }
        snapshot.patients[index].objectiveItems.append(item)
    }

    public func recordMedication(_ input: MedicationInput, for id: UUID) throws {
        let index = try editableChart(id)
        let kind = input.kind == .home ? "(home medication)" : "(administered in ED)"
        let parts = [input.name, input.dose, input.route ?? "", kind]
        snapshot.patients[index].objectiveItems.append(ObjectiveDto(
            flag: nil, value: nil, unit: nil, id: UUID().uuidString, category: .medication,
            summary: parts.filter { !$0.isEmpty }.joined(separator: " "),
            source: "unspecified", clinicalAtMs: input.administeredAtMs
        ))
    }

    public func recordDiagnosis(_ text: String, icd10Code: String?, primary: Bool, for id: UUID) throws {
        let index = try editableChart(id)
        let summary = text + (primary ? " (primary)" : "") + (icd10Code.map { " [\($0)]" } ?? "")
        snapshot.patients[index].objectiveItems.append(ObjectiveDto(
            flag: nil, value: nil, unit: nil, id: UUID().uuidString, category: .diagnosis,
            summary: summary, source: "unspecified", clinicalAtMs: nil
        ))
    }

    public func recordDataReviewed(_ text: String, for id: UUID) throws {
        let index = try editableChart(id)
        snapshot.patients[index].dataReviewed.append(text)
    }

    public func setDisposition(_ input: DispositionInput, for id: UUID) throws {
        let index = try editableChart(id)
        let kind: String
        let summary: String
        switch input {
        case let .discharge(instructions, followUp):
            kind = "discharge"
            summary = "Discharged with instructions: \(instructions)" + (followUp.map { "; follow-up: \($0)" } ?? "")
        case let .admit(service, bed):
            kind = "admit"
            summary = "Admitted to \(service)" + (bed.map { " (bed \($0))" } ?? "")
        case let .transfer(destination, reason):
            kind = "transfer"
            summary = "Transferred to \(destination)" + (reason.map { " for \($0)" } ?? "")
        case .ama:
            kind = "ama"
            summary = "Left against medical advice (AMA)"
        case .lwbs:
            kind = "lwbs"
            summary = "Left without being seen (LWBS)"
        }
        var patient = snapshot.patients[index]
        patient.dispositionKind = kind
        patient.disposition = summary
        snapshot.patients[index] = patient
    }

    public func saveContext(_ item: ContextItem, for id: UUID) async throws {
        let index = try editableChart(id)
        guard !snapshot.patients.contains(where: { patient in
            patient.id != id && patient.context.contains { $0.id == item.id }
        }) else { throw FfiError.NotFound }
        var entries = snapshot.patients[index].context
        let position = entries.firstIndex { $0.id == item.id }
        guard (position.map { entries[$0].version } ?? 0) == item.version else { throw FfiError.Conflict }
        let saved = ContextItem(
            id: item.id, category: item.category, text: item.text, source: item.source,
            observedAt: item.observedAt, enteredAt: item.enteredAt, version: item.version + 1,
            needsReview: item.needsReview, isStale: item.isStale, isCorrected: item.isCorrected
        )
        if let position { entries[position] = saved } else { entries.append(saved) }
        snapshot.patients[index].context = entries
    }

    public func replaceContext(_ context: [ContextItem], for id: UUID) throws {
        let index = try index(of: id)
        snapshot.patients[index].context = context
    }

    public func updateNote(_ text: String, for id: UUID) throws {
        let index = try index(of: id)
        snapshot.patients[index].note = text
    }

    /// Like the core: each save is a new version, and a new default takes over from the one it
    /// competes with, which gets a new version too.
    public func savePreference(_ preference: SavedPreference) {
        if preference.isDefault {
            for other in snapshot.preferences
            where other.id != preference.id && other.isDefault && other.sharesDefault(with: preference) {
                appendVersion(other, isDefault: false)
            }
        }
        appendVersion(preference, isDefault: preference.isDefault)
    }

    public func definitionVersions(for id: UUID) throws -> [SavedPreference] {
        definitionHistory[id] ?? []
    }

    public func duplicateDefinition(_ id: UUID, name: String) throws -> UUID {
        guard let source = definitionHistory[id]?.last else { throw FfiError.NotFound }
        let copy = SavedPreference(
            name: name, section: source.section, instructions: source.instructions, kind: source.kind
        )
        savePreference(copy)
        return copy.id
    }

    public func restoreDefinition(_ id: UUID, version: UInt64, expectedVersion: UInt64) throws {
        guard let current = definitionHistory[id]?.last,
              let old = definitionHistory[id]?.first(where: { $0.version == version }) else { throw FfiError.NotFound }
        guard current.version == expectedVersion else { throw FfiError.Conflict }
        savePreference(SavedPreference(
            id: id, name: old.name, section: old.section, instructions: old.instructions,
            isDefault: current.isDefault, version: current.version, kind: old.kind
        ))
    }

    private func appendVersion(_ item: SavedPreference, isDefault: Bool) {
        let saved = SavedPreference(
            id: item.id, name: item.name, section: item.section, instructions: item.instructions,
            isDefault: isDefault, version: item.version + 1, kind: item.kind, archived: item.archived
        )
        definitionHistory[item.id, default: []].append(saved)
        snapshot.preferences.removeAll { $0.id == item.id }
        snapshot.preferences.append(saved)
    }

    private func addDefinitions() {
        typealias Seed = (name: String, kind: PreferenceKind, section: TemplateSection?, versions: Int, isDefault: Bool)
        // HPI and MDM each have a default. "MDM", "ROS" and "Exam" are named as 5.8.2 saved them.
        let saved: [Seed] = [
            ("Work note", .custom, nil, 1, false), ("Disposition", .template, .disposition, 1, false),
            ("MDM", .template, .mdm, 4, true), ("Discharge instructions", .dischargeInstructions, nil, 2, true),
            ("Trauma HPI", .template, .hpi, 1, false), ("ROS", .template, .ros, 1, false),
            ("Hospitalist handoff", .admissionMessage, nil, 3, true), ("Concise HPI", .template, .hpi, 2, true),
            ("Exam", .template, .exam, 1, false)
        ]
        for (offset, item) in saved.enumerated() {
            for version in 1...item.versions {
                // The last save of a default only chose it, so its text matches the one before.
                let wording = item.isDefault ? max(1, min(version, item.versions - 1)) : version
                appendVersion(SavedPreference(
                    id: Self.seedID(200 + offset), name: item.name, section: item.section,
                    instructions: "Synthetic instructions, wording \(wording). Use short sentences.",
                    version: UInt64(version - 1), kind: item.kind
                ), isDefault: item.isDefault && version == item.versions)
            }
        }
    }

    public enum PreviewScenario: CaseIterable {
        case consentDeclinedSolo, paused, interrupted
        case correctedResult, staleMdm, dischargeDraft
    }

    /// Development fixture controls only. Previews never overwrite manual notes.
    public func preview(_ scenario: PreviewScenario, for id: UUID) throws {
        let index = try index(of: id)
        switch scenario {
        case .consentDeclinedSolo:
            snapshot.patients[index].consent = .declined
            snapshot.patients[index].consentRecordedAt = .now
            snapshot.patients[index].captureMode = .soloDictation
        case .paused:
            snapshot.patients[index].recorder = .paused
        case .interrupted:
            snapshot.patients[index].recorder = .interrupted
        case .correctedResult:
            _ = try editableChart(id)
            snapshot.patients[index].context = [ContextItem(
                category: .lab,
                text: "Synthetic potassium: 4.2 mmol/L",
                source: "Synthetic fixture — EMR disconnected",
                observedAt: Date(timeIntervalSince1970: 0),
                needsReview: true, isStale: true, isCorrected: true
            )]
        case .staleMdm:
            snapshot.patients[index].mdmIsStale = true
        case .dischargeDraft:
            let prompt = SavedPreference(
                name: "Discharge instructions", instructions: "Synthetic", version: 1, kind: .dischargeInstructions
            )
            snapshot.patients[index].derivedDocuments = [DerivedDocument(
                prompt: prompt, noteVersion: snapshot.patients[index].noteVersion, requestedAt: .now,
                status: .done, text: Self.documentText(prompt)
            )]
        }
    }

    private func index(of id: UUID) throws -> Int {
        guard let index = snapshot.patients.firstIndex(where: { $0.id == id }) else {
            throw DeviceServiceError.unknownPatient
        }
        return index
    }
}
#endif
