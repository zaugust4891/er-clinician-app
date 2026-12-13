import Foundation

/// The one strings table. Every word the clinician reads comes from
/// `Resources/Localizable.xcstrings` through this type, so the phone, the watch and the widget
/// say the same thing and the voice rules are tested in one place (`VoiceTests`).
///
/// Functions here take counts, codes and labels. Nothing in this file logs.
public enum Copy {
    /// Every key in the catalog. A test checks that the two lists match exactly.
    enum Key: String, CaseIterable {
        case appearanceSystem = "appearance.system"
        case appearanceLight = "appearance.light"
        case appearanceDark = "appearance.dark"

        case phaseRegistered = "phase.registered"
        case phaseEncountering = "phase.encountering"
        case phaseIdle = "phase.idle"
        case phaseFinalizing = "phase.finalizing"
        case phasePendingSignOff = "phase.pending_sign_off"
        case phaseSigned = "phase.signed"

        case syncUpToDate = "sync.status.up_to_date"
        case syncNotConnected = "sync.status.not_connected"
        case syncAuthentication = "sync.status.authentication"
        case syncConflict = "sync.status.conflict"
        case syncOffline = "sync.status.offline"
        case syncNetworkBlocked = "sync.status.network_blocked"
        case syncWaiting = "sync.status.waiting"
        case syncMissingOnServer = "sync.status.missing_on_server"
        case syncRejected = "sync.status.rejected"
        case syncPending = "sync.status.pending"

        case audioAwaitingUpload = "audio.awaiting_upload"
        case audioAwaitingTranscript = "audio.awaiting_transcript"
        case audioNeedsAttention = "audio.needs_attention"

        case failureMicrophoneOff = "failure.microphone_off"
        case failureStorageLow = "failure.storage_low"
        case failureConflict = "failure.conflict"
        case failureRecovery = "failure.recovery"
        case failureScope = "failure.scope"
        case failureBusy = "failure.busy"
        case failureInvalidInput = "failure.invalid_input"
        case failureStorage = "failure.storage"
        case failureGeneric = "failure.generic"
        case failureNoteSave = "failure.note_save"
        case failureProtectedStorage = "failure.protected_storage"

        case recorderMicrophoneUnavailable = "recorder.microphone_unavailable"
        case recorderNotInBuild = "recorder.not_in_build"
        case recorderReady = "recorder.ready"
        case recorderRecordingAmbient = "recorder.recording.ambient"
        case recorderRecordingSolo = "recorder.recording.solo"
        case recorderStopping = "recorder.stopping"
        case recorderInterrupted = "recorder.interrupted"
        case recorderWaiting = "recorder.waiting"
        case recorderPaused = "recorder.paused"
        case pausePatientSwitch = "recorder.paused.patient_switch"
        case pauseConsentChanged = "recorder.paused.consent_changed"
        case pauseShiftEnded = "recorder.paused.shift_ended"
        case pauseClosed = "recorder.paused.closed"
        case pauseAudioInterrupted = "recorder.paused.audio_interrupted"
        case pauseRouteChanged = "recorder.paused.audio_route_changed"
        case pauseMediaReset = "recorder.paused.media_services_reset"
        case pauseRecorderFailed = "recorder.paused.recorder_failed"
        case pauseReconciled = "recorder.paused.reconciled_interruption"
        case recordHintConsent = "recorder.hint.consent"
        case recordHintUnavailable = "recorder.hint.unavailable"

        case statusInfo = "status.info"
        case statusCaution = "status.caution"
        case statusCritical = "status.critical"
        case statusSuccess = "status.success"
        case statusLive = "status.live"

        case commonCancel = "common.cancel"
        case commonWorking = "common.working"
        case formMissing = "form.missing"
    }

    static func text(_ key: Key) -> String {
        Bundle.module.localizedString(forKey: key.rawValue, value: nil, table: nil)
    }

    /// Formats a counted string. The catalog holds the singular and plural forms.
    static func counted(_ key: Key, _ count: UInt64) -> String {
        String.localizedStringWithFormat(text(key), Int(clamping: count))
    }

    // MARK: Appearance and phases

    public static func appearanceTitle(_ appearance: AppearancePreference) -> String {
        switch appearance {
        case .system: text(.appearanceSystem)
        case .light: text(.appearanceLight)
        case .dark: text(.appearanceDark)
        }
    }

    public static func phaseTitle(_ phase: NotePhaseToken) -> String {
        switch phase {
        case .registered: text(.phaseRegistered)
        case .encountering: text(.phaseEncountering)
        case .idle: text(.phaseIdle)
        case .finalizing: text(.phaseFinalizing)
        case .pendingSignOff: text(.phasePendingSignOff)
        case .signed: text(.phaseSigned)
        }
    }

    // MARK: Sync and audio

    /// The line for a sync status code from the device core.
    public static func syncStatus(_ code: String) -> String {
        switch code {
        case "up_to_date": text(.syncUpToDate)
        case "not_connected": text(.syncNotConnected)
        case "authentication": text(.syncAuthentication)
        case "conflict": text(.syncConflict)
        case "offline": text(.syncOffline)
        case "network_blocked": text(.syncNetworkBlocked)
        case "budget_wait", "rate_limited": text(.syncWaiting)
        case "missing_on_server": text(.syncMissingOnServer)
        case "rejected": text(.syncRejected)
        default: text(.syncPending)
        }
    }

    /// Counts of audio still moving through the pipeline, or nil when there is nothing to say.
    public static func audioSummary(awaitingUpload: UInt64, awaitingTranscript: UInt64, needsAttention: UInt64) -> String? {
        var parts: [String] = []
        if awaitingUpload > 0 { parts.append(counted(.audioAwaitingUpload, awaitingUpload)) }
        if awaitingTranscript > 0 { parts.append(counted(.audioAwaitingTranscript, awaitingTranscript)) }
        if needsAttention > 0 { parts.append(counted(.audioNeedsAttention, needsAttention)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Failures

    /// What went wrong and what to do next. Never a raw backend error.
    public enum Failure: CaseIterable, Sendable {
        case microphoneOff, storageLow, conflict, recovery, scope, busy, invalidInput, storage
        case generic, noteSave, protectedStorage

        public var message: String {
            switch self {
            case .microphoneOff: Copy.text(.failureMicrophoneOff)
            case .storageLow: Copy.text(.failureStorageLow)
            case .conflict: Copy.text(.failureConflict)
            case .recovery: Copy.text(.failureRecovery)
            case .scope: Copy.text(.failureScope)
            case .busy: Copy.text(.failureBusy)
            case .invalidInput: Copy.text(.failureInvalidInput)
            case .storage: Copy.text(.failureStorage)
            case .generic: Copy.text(.failureGeneric)
            case .noteSave: Copy.text(.failureNoteSave)
            case .protectedStorage: Copy.text(.failureProtectedStorage)
            }
        }
    }

    // MARK: Recorder

    public enum Recorder {
        public static func unavailable(buildSupportsRecording: Bool) -> String {
            Copy.text(buildSupportsRecording ? .recorderMicrophoneUnavailable : .recorderNotInBuild)
        }
        public static var ready: String { Copy.text(.recorderReady) }
        public static func recording(soloDictation: Bool) -> String {
            Copy.text(soloDictation ? .recorderRecordingSolo : .recorderRecordingAmbient)
        }
        public static var stopping: String { Copy.text(.recorderStopping) }
        public static var interrupted: String { Copy.text(.recorderInterrupted) }
        public static var waiting: String { Copy.text(.recorderWaiting) }

        /// Why the recorder is paused, from the core's pause-reason code.
        public static func paused(reason: String?) -> String {
            switch reason {
            case "patient_switch": Copy.text(.pausePatientSwitch)
            case "consent_changed": Copy.text(.pauseConsentChanged)
            case "shift_ended": Copy.text(.pauseShiftEnded)
            case "closed": Copy.text(.pauseClosed)
            case "audio_interrupted": Copy.text(.pauseAudioInterrupted)
            case "audio_route_changed": Copy.text(.pauseRouteChanged)
            case "media_services_reset": Copy.text(.pauseMediaReset)
            case "recorder_failed": Copy.text(.pauseRecorderFailed)
            case "reconciled_interruption": Copy.text(.pauseReconciled)
            default: Copy.text(.recorderPaused)
            }
        }

        /// Why Record is disabled.
        public static var consentHint: String { Copy.text(.recordHintConsent) }
        public static var unavailableHint: String { Copy.text(.recordHintUnavailable) }
    }

    // MARK: Shared control text

    public enum Common {
        public static var cancel: String { Copy.text(.commonCancel) }
        /// VoiceOver value for a button whose action is running.
        public static var working: String { Copy.text(.commonWorking) }
    }

    /// The submit caption that names what is missing, for example "Missing: test name and value."
    /// Returns nil when nothing is missing.
    public static func missingFields(_ labels: [String]) -> String? {
        guard !labels.isEmpty else { return nil }
        let list = ListFormatter.localizedString(byJoining: labels)
        return String.localizedStringWithFormat(text(.formMissing), list)
    }

    static func statusLabel(_ kind: StatusBanner.Kind) -> String {
        switch kind {
        case .info: text(.statusInfo)
        case .caution: text(.statusCaution)
        case .critical: text(.statusCritical)
        case .success: text(.statusSuccess)
        case .live: text(.statusLive)
        }
    }
}
