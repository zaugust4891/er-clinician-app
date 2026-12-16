import Foundation
import ErNoteKit
import ErNoteDesign

struct RosterRow: Identifiable {
    let id: UUID
    let label: String
    let complaint: String
    let active: Bool
    let phase: NotePhaseToken
    let encounterCount: UInt32
    let createdAt: Date?
    let recordingStartedAt: Date?
    let processing: Bool
    let pipeline: RowPipeline?
    let status: String
    let symbol: Symbol
    let tone: Tone

    static func rows(_ snapshot: DeviceSnapshot) -> [Self] {
        snapshot.patients.enumerated().map { index, patient in
            let pipeline = RowPipeline(patient)
            let state = status(for: patient, pipeline: pipeline)
            return Self(
                id: patient.id, label: patient.displayLabel.isEmpty ? "Patient \(index + 1)" : patient.displayLabel,
                complaint: patient.chiefComplaint, active: patient.id == snapshot.selectedPatientID,
                phase: token(patient.phase), encounterCount: patient.encounterCount,
                createdAt: patient.createdAt,
                recordingStartedAt: patient.recorder == .recording ? patient.recordingStartedAt : nil,
                processing: patient.recorder == .waiting || pipeline?.processing == true,
                pipeline: pipeline, status: state.0, symbol: state.1, tone: state.2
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

    private static func status(for patient: PatientView, pipeline: RowPipeline?) -> (String, Symbol, Tone) {
        switch patient.recorder {
        case .recording: return ("Recording", .record, .live)
        case .pendingStop: return ("Stopping", .pause, .caution)
        case .interrupted: return ("Recording interrupted", .caution, .caution)
        default: break
        }
        if let pipeline, pipeline.needsAttention || patient.mdmRunning { return pipeline.status }
        if patient.mdmIsStale { return ("New results", .caution, .caution) }
        if let pipeline { return pipeline.status }
        switch patient.phase {
        case .registered: return ("No encounters yet", .phaseRegistered, .neutral)
        case .encountering: return ("Encounter open", .info, .neutral)
        case .idle:
            if patient.recorder == .waiting { return ("Waiting", .phaseIdle, .neutral) }
            if patient.recorder == .paused { return ("Recording paused", .pause, .neutral) }
            return ("Between encounters", .phaseIdle, .neutral)
        case .finalizing: return ("Draft awaiting review", .phaseFinalizing, .info)
        case .pendingSignOff: return ("Ready to sign", .phasePendingSignOff, .caution)
        case .signed: return ("Note locked", .locked, .ok)
        }
    }
}

struct RecorderPresentation {
    let line: String
    let hint: String?
    let action: String
    let canStart: Bool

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
        case .waiting: line = Copy.Recorder.waiting
        case .paused: line = Copy.Recorder.paused(reason: patient.pauseReason)
        }
        let switching = snapshot.selectedPatientID != patient.id
        let other = Self.current(snapshot)
        action = switching && other != nil ? "Switch and record" : (patient.recorder == .paused ? "Resume" : "Record")
        let ready = patient.recorder == .ready || patient.recorder == .paused
        if !ready || !capabilities.recording {
            hint = nil
        } else if patient.phase == .signed || patient.phase == .pendingSignOff {
            hint = "Recording is locked for this note."
        } else if patient.captureMode == .ambient && patient.consent != .granted {
            hint = Copy.Recorder.consentHint
        } else if snapshot.patients.contains(where: { $0.recorder == .interrupted || $0.recorder == .pendingStop }) {
            hint = "Finish the interrupted recording first."
        } else if !switching && !patient.canRecord {
            hint = Copy.Recorder.unavailableHint
        } else {
            hint = nil
        }
        canStart = ready && capabilities.recording && hint == nil
    }
}

struct SyncSummary {
    let label: String
    let symbol: Symbol
    let tone: Tone
    let detail: String?
    let audio: String?

    init(_ snapshot: DeviceSnapshot) {
        let sync = snapshot.sync
        var details = [String]()
        switch sync.status {
        case "up_to_date": (label, symbol, tone) = ("Up to date", .syncUpToDate, .ok)
        case "not_connected": (label, symbol, tone) = ("Local only", .syncOffline, .neutral)
        case "offline": (label, symbol, tone) = ("Offline", .syncOffline, .caution)
        case "pending": (label, symbol, tone) = ("Pending", .syncQueued, .info)
        default:
            (label, symbol, tone) = ("Check sync", .syncNeedsAttention, .caution)
            details.append(Copy.syncStatus(sync.status))
        }
        if sync.queued > 0 { details.append("\(sync.queued) queued") }
        if sync.awaitingConfirmation > 0 { details.append("\(sync.awaitingConfirmation) awaiting confirmation") }
        if sync.conflicts > 0 { details.append("Conflicts: \(sync.conflicts)") }
        detail = details.isEmpty ? nil : details.joined(separator: " · ")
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
