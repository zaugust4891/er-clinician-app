import Foundation
import ErNoteKit
import ErNoteDesign

struct RosterRow: Identifiable {
    let id: UUID
    let label: String
    let complaint: String
    let active: Bool
    let phase: NotePhaseToken
    let consent: ConsentToken
    let encounterCount: UInt32
    let createdAt: Date?
    let recordingStartedAt: Date?
    let processing: Bool
    let pipeline: RowPipeline?
    let resultUpdate: ResultUpdateToken?
    let status: String
    let symbol: Symbol
    let tone: Tone

    static func rows(_ snapshot: DeviceSnapshot, variant: PatientRow.Variant = .board) -> [Self] {
        snapshot.patients.enumerated().map { index, patient in
            let pipeline = RowPipeline(patient)
            let state = status(for: patient, pipeline: pipeline, variant: variant)
            return Self(
                id: patient.id, label: patient.displayLabel.isEmpty ? "Patient \(index + 1)" : patient.displayLabel,
                complaint: patient.chiefComplaint, active: patient.id == snapshot.selectedPatientID,
                phase: token(patient.phase), consent: token(patient.consent), encounterCount: patient.encounterCount,
                createdAt: patient.createdAt,
                recordingStartedAt: patient.recorder == .recording ? patient.recordingStartedAt : nil,
                processing: pipeline?.processing == true,
                pipeline: pipeline, resultUpdate: patient.resultUpdate, status: state.0, symbol: state.1, tone: state.2
            )
        }
    }

    var refreshInterval: TimeInterval { recordingStartedAt == nil ? 60 : 1 }

    func elapsed(at date: Date) -> TimeInterval? {
        guard let createdAt, createdAt <= date else { return nil }
        return date.timeIntervalSince(createdAt)
    }

    func status(at date: Date) -> String {
        guard let start = recordingStartedAt, start <= date else { return status }
        let seconds = Int(date.timeIntervalSince(start))
        let duration = Duration.seconds(seconds)
        let clock = seconds < 3600
            ? duration.formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2)))
            : duration.formatted(.time(pattern: .hourMinuteSecond))
        return "\(status) \(clock)"
    }

    private static func token(_ phase: ClinicalPhaseDto) -> NotePhaseToken {
        switch phase {
        case .registered: .registered
        case .encountering: .encountering
        case .idle: .idle
        case .finalizing: .finalizing
        case .pendingSignOff: .pendingSignOff
        case .signed: .signed
        }
    }

    static func token(_ consent: ConsentStatus) -> ConsentToken {
        switch consent {
        case .unknown: .unknown
        case .granted: .granted
        case .declined: .declined
        case .revoked: .revoked
        }
    }

    private static func status(for patient: PatientView, pipeline: RowPipeline?,
                               variant: PatientRow.Variant) -> (String, Symbol, Tone) {
        switch patient.recorder {
        case .recording: return RowPipeline.token(.recording)
        case .pendingStop: return RowPipeline.token(.stopping)
        case .interrupted: return RowPipeline.token(.interrupted)
        default: break
        }
        if let pipeline, pipeline.needsAttention || patient.mdmRunning { return pipeline.status }
        if patient.mdmIsStale {
            if variant == .board, let update = patient.resultUpdate {
                return (update.title, update.symbol, .caution)
            }
            return (Copy.Chart.newResults, .caution, .caution)
        }
        if let pipeline { return pipeline.status }
        switch patient.phase {
        case .registered: return ("No encounters yet", .phaseRegistered, .neutral)
        case .encountering: return ("Encounter open", .info, .neutral)
        case .idle:
            if variant == .closeout { return (Copy.Closeout.noteIncomplete, .info, .neutral) }
            if patient.recorder == .paused { return ("Recording paused", .pause, .neutral) }
            return ("Between encounters", .phaseIdle, .neutral)
        case .finalizing: return ("Draft awaiting review", .phaseFinalizing, .info)
        case .pendingSignOff: return ("Ready to sign", .phasePendingSignOff, .caution)
        case .signed: return ("Note locked", .locked, .ok)
        }
    }
}

struct RecorderPresentation {
    /// Why this patient can't be recorded now. The same order as the checks before Record.
    enum Block {
        /// The note is pending sign-off or signed.
        case locked
        /// No recorder in the build, no microphone, or this patient is already being recorded.
        case notReady
        case consent
        /// Another recording was interrupted or has not finished stopping.
        case unfinished
        /// The core would refuse a start, for example while an encounter is still open.
        case notNow
    }

    let line: String
    let hint: String?
    let action: String
    let block: Block?
    var canStart: Bool { block == nil }

    static func current(_ snapshot: DeviceSnapshot) -> RosterRow? {
        guard let live = snapshot.patients.first(where: { $0.recorder == .recording }) else { return nil }
        return RosterRow.rows(snapshot).first { $0.id == live.id }
    }

    init(_ patient: PatientView, in snapshot: DeviceSnapshot, capabilities: DeviceCapabilities) {
        switch patient.recorder {
        case .unavailable: line = Copy.Recorder.unavailable(buildSupportsRecording: capabilities.recording)
        case .ready: line = Copy.Recorder.ready
        case .recording: line = Copy.Recorder.recording(soloDictation: patient.captureMode == .soloDictation)
        case .pendingStop: line = Copy.Recorder.stopping
        case .interrupted: line = Copy.Recorder.interrupted
        case .paused: line = Copy.Recorder.paused(reason: patient.pauseReason)
        }
        let switching = snapshot.selectedPatientID != patient.id
        let other = Self.current(snapshot)
        let locked = patient.phase == .signed || patient.phase == .pendingSignOff
        // An idle or finalizing note has been recorded before, even if another device did it.
        let resuming = patient.recorder == .paused || patient.phase == .idle || patient.phase == .finalizing
        if locked {
            action = Copy.Action.record
        } else if switching && other != nil {
            action = Copy.SwitchPatient.record
        } else {
            action = resuming ? Copy.Action.resume : Copy.Action.record
        }
        let ready = patient.recorder == .ready || patient.recorder == .paused
        let unfinished = zip(RosterRow.rows(snapshot), snapshot.patients)
            .first { $0.1.recorder == .interrupted || $0.1.recorder == .pendingStop }
        if locked {
            block = .locked
            hint = patient.phase == .signed ? Copy.Recorder.signedHint : Copy.Recorder.pendingSignOffHint
        } else if !ready || !capabilities.recording {
            (block, hint) = (.notReady, nil)
        } else if let held = HeldChangesPresentation.block(patient, in: snapshot) {
            // Found out after the switch, this too would stop another patient's recording.
            (block, hint) = (.notNow, held)
        } else if patient.phase == .encountering {
            // Recorded elsewhere and not closed yet. The core refuses a second open encounter,
            // and finding that out after the switch would stop another patient's recording.
            (block, hint) = (.notNow, Copy.Recorder.openEncounterHint)
        } else if patient.captureMode == .ambient && patient.consent != .granted {
            (block, hint) = (.consent, Copy.Recorder.consentHint)
        } else if let unfinished {
            let (row, stopped) = unfinished
            block = .unfinished
            hint = stopped.recorder == .interrupted
                ? Copy.SwitchPatient.recover(row.label) : Copy.SwitchPatient.stopping(row.label)
        } else if !switching && !patient.canRecord {
            (block, hint) = (.notNow, Copy.Recorder.unavailableHint)
        } else {
            (block, hint) = (nil, nil)
        }
    }
}

/// The board's sync pill and, for the four states the clinician has to know about (offline,
/// network blocked, sign-in needed, conflict), a pinned banner. Mapped from the core's status
/// code alone: the core already reports `conflict` first whenever a conflict exists.
///
/// Counts are facts. The outbox is durable, so nothing here warns about losing work.
struct SyncSummary {
    struct Banner: Equatable {
        let title: String
        let message: String
        /// Queued counts and the last successful sync.
        let detail: String
        /// Only when this build can start a sync and another attempt could help.
        let canRetry: Bool
    }

    let code: String
    let pill: Copy.Sync.Pill
    let symbol: Symbol
    let tone: Tone
    /// The line under the pill. Nil while the banner carries the same counts.
    let detail: String?
    let audio: String?
    /// Queued counts and the last successful sync, as the banner gives them.
    let facts: String
    let banner: Banner?
    /// The state in one sentence, for the Sync and activity screen. Only the pill's words for a
    /// code this build doesn't know.
    let statement: String

    var label: String { pill.title }

    init(_ snapshot: DeviceSnapshot, canSynchronize: Bool = false, now: Date = .now) {
        let sync = snapshot.sync
        code = sync.status
        var counts = [String]()
        if sync.queued > 0 { counts.append(Copy.Sync.queued(sync.queued)) }
        if sync.awaitingConfirmation > 0 { counts.append(Copy.Sync.awaitingConfirmation(sync.awaitingConfirmation)) }
        let lastSync = Copy.Sync.lastSuccess(sync.lastSuccessAt, now: now)
        facts = (counts + [lastSync]).joined(separator: " · ")
        var note: String?
        var known = true
        switch sync.status {
        case "up_to_date":
            (pill, symbol, tone, banner) = (.upToDate, .syncUpToDate, .ok, nil)
            if sync.lastSuccessAt != nil { counts.append(lastSync) }
        case "pending":
            (pill, symbol, tone, banner) = (.pending, .syncQueued, .info, nil)
        case "not_connected":
            (pill, symbol, tone, banner) = (.localOnly, .syncOffline, .neutral, nil)
        case "offline":
            (pill, symbol, tone) = (.offline, .syncOffline, .caution)
            banner = Banner(title: Copy.Sync.Banner.offlineTitle, message: Copy.Sync.Banner.offlineMessage,
                            detail: facts, canRetry: canSynchronize)
        case "network_blocked":
            (pill, symbol, tone) = (.networkBlocked, .syncOffline, .caution)
            banner = Banner(title: Copy.Sync.Banner.networkBlockedTitle, message: Copy.Sync.Banner.networkBlockedMessage,
                            detail: facts, canRetry: canSynchronize)
        case "authentication":
            // Another attempt can't help. The board offers Sign in where this build has it.
            (pill, symbol, tone) = (.signIn, .syncNeedsAttention, .caution)
            banner = Banner(title: Copy.Sync.Banner.signInTitle, message: Copy.Sync.Banner.signInMessage,
                            detail: facts, canRetry: false)
        case "conflict":
            // Another attempt cannot resolve a conflict. The board offers Review instead.
            (pill, symbol, tone) = (.conflict, .syncNeedsAttention, .caution)
            let title = sync.conflicts > 0 ? Copy.Sync.conflicts(sync.conflicts) : Copy.syncStatus(sync.status)
            let message = sync.conflicts > 0 ? Copy.Sync.Banner.conflictMessage : Copy.Sync.Banner.conflictNothingHeld
            banner = Banner(title: title, message: message, detail: facts, canRetry: false)
        case "budget_wait", "rate_limited":
            (pill, symbol, tone, banner) = (.waiting, .syncQueued, .info, nil)
            note = Copy.syncStatus(sync.status)
        case "rejected", "missing_on_server":
            (pill, symbol, tone, banner) = (.check, .syncNeedsAttention, .caution, nil)
            note = Copy.syncStatus(sync.status)
        default:
            // An unfamiliar code doesn't establish that any change is awaiting confirmation.
            known = false
            (pill, symbol, tone, banner) = (.check, .syncNeedsAttention, .caution, nil)
        }
        statement = known ? Copy.syncStatus(sync.status) : pill.title
        let lines = banner == nil ? [note].compactMap { $0 } + counts : []
        detail = lines.isEmpty ? nil : lines.joined(separator: " · ")
        audio = Copy.audioSummary(awaitingUpload: snapshot.audio.awaitingUpload,
                                  awaitingTranscript: snapshot.audio.awaitingTranscript,
                                  needsAttention: snapshot.audio.needsAttention)
    }
}

struct CloseoutCounts {
    let signed: Int
    let unsigned: Int
    let processing: Int

    init(_ snapshot: DeviceSnapshot) {
        self.init(rows: RosterRow.rows(snapshot))
    }

    init(rows: [RosterRow]) {
        signed = rows.filter { $0.phase == .signed }.count
        unsigned = rows.count - signed
        processing = rows.filter(\.processing).count
    }
}
