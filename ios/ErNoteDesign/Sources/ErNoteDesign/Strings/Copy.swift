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

        case syncPillUpToDate = "sync.pill.up_to_date"
        case syncPillPending = "sync.pill.pending"
        case syncPillLocalOnly = "sync.pill.local_only"
        case syncPillOffline = "sync.pill.offline"
        case syncPillNetworkBlocked = "sync.pill.network_blocked"
        case syncPillSignIn = "sync.pill.sign_in"
        case syncPillConflict = "sync.pill.conflict"
        case syncPillWaiting = "sync.pill.waiting"
        case syncPillCheck = "sync.pill.check"
        case syncPillAccessibility = "sync.pill.accessibility"
        case syncCountQueued = "sync.count.queued"
        case syncCountAwaitingConfirmation = "sync.count.awaiting_confirmation"
        case syncCountConflicts = "sync.count.conflicts"
        case syncLastSuccess = "sync.last_success"
        case syncLastSuccessNever = "sync.last_success.never"
        case syncBannerOfflineTitle = "sync.banner.offline.title"
        case syncBannerOfflineMessage = "sync.banner.offline.message"
        case syncBannerNetworkBlockedTitle = "sync.banner.network_blocked.title"
        case syncBannerNetworkBlockedMessage = "sync.banner.network_blocked.message"
        case syncBannerSignInTitle = "sync.banner.sign_in.title"
        case syncBannerSignInMessage = "sync.banner.sign_in.message"
        case syncBannerConflictMessage = "sync.banner.conflict.message"
        case syncBannerConflictNothingHeld = "sync.banner.conflict.nothing_held"
        case syncReview = "sync.review"
        case syncOpenHint = "sync.open_hint"
        case syncActivityTitle = "sync.activity.title"
        case syncActivityChanges = "sync.activity.changes"
        case syncActivityQueued = "sync.activity.queued"
        case syncActivityAwaiting = "sync.activity.awaiting"
        case syncActivityLast = "sync.activity.last"
        case syncActivityNever = "sync.activity.never"
        case syncActivityNext = "sync.activity.next"
        case syncActivityAudio = "sync.activity.audio"
        case syncActivityAudioUpload = "sync.activity.audio.upload"
        case syncActivityAudioTranscript = "sync.activity.audio.transcript"
        case syncActivityAudioAttention = "sync.activity.audio.attention"
        case syncActivityHeld = "sync.activity.held"
        case syncActivityCheckAudio = "sync.activity.check_audio"
        case syncActivityNow = "sync.activity.now"
        case syncActivityWaitRecording = "sync.activity.wait_recording"
        case syncActivityWaitUntil = "sync.activity.wait_until"

        case signInAction = "sign_in.action"
        case signInHelp = "sign_in.help"
        case signInUsername = "sign_in.username"
        case signInPassword = "sign_in.password"
        case signInExpiredTitle = "sign_in.expired.title"
        case signInDisabledTitle = "sign_in.disabled.title"
        case signInDisabledMessage = "sign_in.disabled.message"
        case signInFactWorks = "sign_in.fact.works"
        case signInTagWaits = "sign_in.tag.waits"
        case signInFactWaiting = "sign_in.fact.waiting"
        case signInKeepOffline = "sign_in.keep_offline"

        case settingsTitle = "settings.title"
        case settingsAccount = "settings.account"
        case settingsAccountSignedOut = "settings.account.signed_out"
        case settingsAccountSignedOutMessage = "settings.account.signed_out.message"
        case settingsAccountSignedIn = "settings.account.signed_in"
        case settingsAccountExpired = "settings.account.expired"
        case settingsDefinitions = "settings.definitions"
        case settingsDefinitionsTemplates = "settings.definitions.templates"
        case settingsDefinitionsPrompts = "settings.definitions.prompts"
        case settingsDefinitionsNone = "settings.definitions.none"
        case settingsAbout = "settings.about"
        case settingsAboutVersion = "settings.about.version"
        case settingsAboutMode = "settings.about.mode"
        case settingsAboutRelease = "settings.about.release"

        case definitionsSaved = "definitions.saved"
        case definitionsTemplates = "definitions.templates"
        case definitionsTemplatesNone = "definitions.templates.none"
        case definitionsAddTemplate = "definitions.add_template"
        case definitionsPrompts = "definitions.prompts"
        case definitionsPromptsNone = "definitions.prompts.none"
        case definitionsAddPrompt = "definitions.add_prompt"
        case definitionsKindAdmission = "definitions.kind.admission"
        case definitionsKindDischarge = "definitions.kind.discharge"
        case definitionsKindCustom = "definitions.kind.custom"
        case definitionsVersion = "definitions.version"
        case definitionsDefault = "definitions.default"
        case definitionsNewTemplate = "definitions.new.template"
        case definitionsNewPrompt = "definitions.new.prompt"
        case definitionsEditTemplate = "definitions.edit.template"
        case definitionsEditPrompt = "definitions.edit.prompt"
        case definitionsEffect = "definitions.effect"
        case definitionsSection = "definitions.section"
        case definitionsKind = "definitions.kind"
        case definitionsKindFixed = "definitions.kind.fixed"
        case definitionsName = "definitions.name"
        case definitionsInstructions = "definitions.instructions"
        case definitionsDefaultSection = "definitions.default.section"
        case definitionsDefaultKind = "definitions.default.kind"
        case definitionsDefaultReplaces = "definitions.default.replaces"
        case definitionsSave = "definitions.save"
        case definitionsSaveVersion = "definitions.save.version"
        case definitionsSavedVersion = "definitions.save.done"
        case definitionsDiscard = "definitions.discard"
        case definitionsUnsaved = "definitions.unsaved"
        case definitionsDuplicate = "definitions.duplicate"
        case definitionsDuplicateName = "definitions.duplicate.name"
        case definitionsDuplicated = "definitions.duplicate.done"
        case definitionsVersions = "definitions.versions"
        case definitionsVersionsReading = "definitions.versions.reading"
        case definitionsVersionCurrent = "definitions.version.current"
        case definitionsVersionDefaultOnly = "definitions.version.default_only"
        case definitionsRestore = "definitions.restore"
        case definitionsRestoreEffect = "definitions.restore.effect"
        case definitionsRestoreSame = "definitions.restore.same"
        case definitionsRestored = "definitions.restore.done"

        case heldTitle = "held.title"
        case heldEarlierShift = "held.earlier_shift"
        case heldNoRoom = "held.no_room"
        case heldExplanation = "held.explanation"
        case heldConsequence = "held.consequence"
        case heldChartMessage = "held.chart_message"
        case heldWhy = "held.why"
        case heldDiscard = "held.discard"
        case heldDiscardTitle = "held.discard.title"
        case heldDiscardMessage = "held.discard.message"
        case heldRecordingKept = "held.recording_kept"
        case heldDoneTitle = "held.done.title"
        case heldDoneMessage = "held.done.message"
        case heldDiscarded = "held.discarded"
        case heldBlocked = "held.blocked"
        case heldPinnedBlocked = "held.pinned_blocked"
        case heldKindRecordingStarted = "held.kind.recording_started"
        case heldKindRecordingStopped = "held.kind.recording_stopped"
        case heldKindDisposition = "held.kind.disposition"
        case heldKindReviewReady = "held.kind.review_ready"
        case heldKindSign = "held.kind.sign"
        case heldKindOther = "held.kind.other"
        case heldReasonSigned = "held.reason.note_signed"
        case heldReasonEncounterOpen = "held.reason.encounter_open"
        case heldReasonAwaitingSignOff = "held.reason.awaiting_sign_off"
        case heldReasonEncounterNotOpen = "held.reason.encounter_not_open"
        case heldReasonNotAwaitingReview = "held.reason.not_awaiting_review"
        case heldReasonNotAwaitingSignOff = "held.reason.not_awaiting_sign_off"
        case heldReasonChanged = "held.reason.changed"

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
        case failureHeldChange = "failure.held_change"
        case failureChangeNotHeld = "failure.change_not_held"
        case failureSignInRejected = "failure.sign_in_rejected"
        case failureSignInUnreachable = "failure.sign_in_unreachable"

        case recorderMicrophoneUnavailable = "recorder.microphone_unavailable"
        case recorderNotInBuild = "recorder.not_in_build"
        case recorderReady = "recorder.ready"
        case recorderRecordingAmbient = "recorder.recording.ambient"
        case recorderRecordingSolo = "recorder.recording.solo"
        case recorderStopping = "recorder.stopping"
        case recorderInterrupted = "recorder.interrupted"
        case recorderPaused = "recorder.paused"
        case recorderInputLevel = "recorder.input_level"
        case pausePatientSwitch = "recorder.paused.patient_switch"
        case pauseConsentChanged = "recorder.paused.consent_changed"
        case pauseShiftEnded = "recorder.paused.shift_ended"
        case pauseClosed = "recorder.paused.closed"
        case pauseAudioInterrupted = "recorder.paused.audio_interrupted"
        case pauseRouteChanged = "recorder.paused.audio_route_changed"
        case pauseMediaReset = "recorder.paused.media_services_reset"
        case pauseRecorderFailed = "recorder.paused.recorder_failed"
        case pauseReconciled = "recorder.paused.reconciled_interruption"
        case pauseServerBoundary = "recorder.paused.confirmed_server_boundary"
        case recordHintConsent = "recorder.hint.consent"
        case recordHintUnavailable = "recorder.hint.unavailable"
        case recordHintSigned = "recorder.hint.signed"
        case recordHintPendingSignOff = "recorder.hint.pending_sign_off"
        case recordHintOpenEncounter = "recorder.hint.open_encounter"
        case recorderSpokenFor = "recorder.spoken_for"
        case recorderNoShift = "recorder.no_shift"
        case recorderChanged = "recorder.changed"

        case microphoneTitle = "microphone.title"
        case microphoneMessage = "microphone.message"
        case microphoneOpenSettings = "microphone.open_settings"
        case microphoneStillWorks = "microphone.still_works"
        case microphoneTagWorks = "microphone.tag.works"
        case microphoneTagOff = "microphone.tag.off"
        case microphoneFactChart = "microphone.fact.chart"
        case microphoneFactNote = "microphone.fact.note"
        case microphoneFactRecording = "microphone.fact.recording"

        case consentUnknown = "consent.unknown"
        case consentGranted = "consent.granted"
        case consentDeclined = "consent.declined"
        case consentRevoked = "consent.revoked"
        // Pending counsel's text, as the whole consent section is (`Copy.Consent`).
        case consentLabel = "consent.label"
        case consentRecorded = "consent.recorded"
        case consentNotRecorded = "consent.not_recorded"
        case consentAnswerGranted = "consent.answer.granted"
        case consentAnswerGrantedDetail = "consent.answer.granted.detail"
        case consentAnswerDeclined = "consent.answer.declined"
        case consentAnswerDeclinedDetail = "consent.answer.declined.detail"
        case consentAnswerRevoked = "consent.answer.revoked"
        case consentAnswerRevokedDetail = "consent.answer.revoked.detail"
        case consentAnswerPauses = "consent.answer.pauses"
        case consentMeaningGranted = "consent.meaning.granted"
        case consentMeaningUnknown = "consent.meaning.unknown"
        case consentMeaningOff = "consent.meaning.off"
        case consentSoloOffer = "consent.solo.offer"
        case consentSoloSet = "consent.solo.set"
        case consentLockedSigned = "consent.locked.signed"
        case visitElapsed = "visit.elapsed"

        case actionRecord = "action.record"
        case actionResume = "action.resume"
        case actionPause = "action.pause"
        case actionRecover = "action.recover"
        case actionUseSolo = "action.use_solo"
        case actionAddData = "action.add_data"
        case actionGenerateMDM = "action.generate_mdm"
        case actionReviewDraft = "action.review_draft"
        case actionSign = "action.sign"
        case actionCopyNote = "action.copy_note"
        case actionShare = "action.share"
        case actionRunPrompt = "action.run_prompt"
        case actionNothingToGenerate = "action.blocked.nothing_to_generate"
        case actionMDMRunning = "action.blocked.mdm_running"
        case actionMDMNotInBuild = "action.blocked.mdm_not_in_build"
        case actionMDMWaiting = "action.blocked.mdm_waiting"
        case actionPromptsNotInBuild = "action.blocked.prompts_not_in_build"
        case actionStopsRecording = "action.stops_recording"
        case actionPinnedNotInBuild = "action.pinned.not_in_build"
        case actionPinnedConsent = "action.pinned.consent"
        case actionPinnedMDMRunning = "action.pinned.mdm_running"
        case actionPinnedMDMArriving = "action.pinned.mdm_arriving"
        case actionPinnedMDMWaiting = "action.pinned.mdm_waiting"
        case actionPinnedStops = "action.pinned.stops"

        case mismatchDuplicate = "workspace.mismatch.duplicate"
        case mismatchRecording = "workspace.mismatch.recording"
        case mismatchReading = "workspace.mismatch.reading"
        case mismatchPause = "workspace.mismatch.pause"
        case mismatchSwitch = "workspace.mismatch.switch"
        case workspaceOverview = "workspace.tab.overview"
        case workspaceChart = "workspace.tab.chart"
        case workspaceNote = "workspace.tab.note"
        case workspacePatientUnavailable = "workspace.patient_unavailable"
        case workspacePatientUnavailableMessage = "workspace.patient_unavailable.message"
        case recordingSetupTitle = "recording_setup.title"
        case modeAmbient = "mode.ambient"
        case modeSolo = "mode.solo"
        case modeLabel = "mode.label"
        case modeSoloMeaning = "mode.solo.meaning"
        case modeLockedRecording = "mode.locked.recording"

        case overviewNote = "overview.note"
        case overviewNotePending = "overview.note.pending"
        case overviewResults = "overview.results"
        case overviewAbnormal = "overview.results.abnormal"
        case overviewCritical = "overview.results.critical"
        case overviewMedications = "overview.medications"
        case overviewDiagnoses = "overview.diagnoses"
        case overviewDisposition = "overview.disposition"
        case overviewDispositionNotSet = "overview.disposition.not_set"
        case overviewDispositionWhy = "overview.disposition.why"
        case overviewEncounters = "overview.encounters"
        case overviewEncounter = "overview.encounter"
        case overviewEmptyTitle = "overview.empty.title"
        case overviewEmptyMessage = "overview.empty.message"
        case overviewBeforeDraft = "overview.before_draft"
        case overviewChangesCounted = "overview.changes.title"
        case overviewChangesUncounted = "overview.changes.title_uncounted"
        case overviewChangesDraft = "overview.changes.draft"
        case overviewChangesDraftSources = "overview.changes.draft_sources"
        case overviewAfterDraft = "overview.after_draft"

        case encounterRecording = "encounter.status.recording"
        case encounterStopping = "encounter.status.stopping"
        case encounterInterrupted = "encounter.status.interrupted"
        case encounterWaitingToUpload = "encounter.status.waiting_to_upload"
        case encounterAwaitingTranscript = "encounter.status.awaiting_transcript"
        case encounterAwaitingMerge = "encounter.status.awaiting_merge"
        case encounterMerged = "encounter.status.merged"
        case encounterGap = "encounter.status.gap"
        case encounterNoAudio = "encounter.status.no_audio"
        case encounterOtherDevice = "encounter.status.other_device"
        case encounterUnassigned = "encounter.status.unassigned"
        case encounterUsedIn = "encounter.used_in"
        case encounterDetailUnavailable = "encounter.detail.detail_unavailable"
        case encounterDetailUnavailableMessage = "encounter.detail.detail_unavailable_message"
        case encounterPipeline = "encounter.detail.pipeline"
        case encounterRecorded = "encounter.detail.recorded"
        case encounterUploaded = "encounter.detail.uploaded"
        case encounterTranscribed = "encounter.detail.transcribed"
        case encounterDetailMerged = "encounter.detail.merged"
        case encounterDone = "encounter.detail.done"
        case encounterActive = "encounter.detail.active"
        case encounterWaiting = "encounter.detail.waiting"
        case encounterFailed = "encounter.detail.failed"
        case encounterBlocked = "encounter.detail.blocked"
        case encounterUnconfirmed = "encounter.detail.unconfirmed"
        case encounterRecoveryTitle = "encounter.detail.recovery_title"
        case encounterRecoveryMessage = "encounter.detail.recovery_message"
        case encounterRecoveredTitle = "encounter.detail.recovered_title"
        case encounterSaved = "encounter.detail.saved"
        case encounterLost = "encounter.detail.lost"
        case encounterSavedAudio = "encounter.detail.saved_audio"
        case encounterSavedUnknown = "encounter.detail.saved_unknown"
        case encounterLostAudio = "encounter.detail.lost_audio"
        case encounterViewInterrupted = "encounter.detail.view_interrupted"
        case encounterGapResume = "encounter.detail.gap_resume"
        case encounterOtherDeviceDetail = "encounter.detail.other_device_detail"
        case encounterGapDetail = "encounter.gap_detail"

        case chartSource = "chart.source"
        case chartNewResults = "chart.new_results"
        case chartCorrectedResult = "chart.corrected_result"
        case chartEmptyTitle = "chart.empty.title"
        case chartEmptyMessage = "chart.empty.message"
        case chartLocked = "chart.locked"
        case chartLabs = "chart.labs"
        case chartVitals = "chart.vitals"
        case chartTreatments = "chart.treatments"

        case contextTitle = "context.title"
        case contextDetail = "context.detail"
        case contextEdit = "context.edit"
        case contextCategory = "context.category"
        case contextSource = "context.source"
        case contextSourceExample = "context.source.example"
        case contextTime = "context.time"
        case contextReviewed = "context.reviewed"
        case contextSave = "context.save"
        case contextReloaded = "context.reloaded"

        case clinicalTitle = "clinical.title"
        case clinicalLab = "clinical.lab"
        case clinicalReview = "clinical.review"
        case clinicalLabName = "clinical.lab_name"
        case clinicalValue = "clinical.value"
        case clinicalUnit = "clinical.unit"
        case clinicalModality = "clinical.modality"
        case clinicalBodyPart = "clinical.body_part"
        case clinicalImpression = "clinical.impression"
        case clinicalVitalKind = "clinical.vital_kind"
        case clinicalHeartRate = "clinical.heart_rate"
        case clinicalSystolic = "clinical.systolic"
        case clinicalDiastolic = "clinical.diastolic"
        case clinicalRespiratoryRate = "clinical.respiratory_rate"
        case clinicalTemperature = "clinical.temperature"
        case clinicalOxygen = "clinical.oxygen"
        case clinicalPain = "clinical.pain"
        case clinicalMedicationKind = "clinical.medication_kind"
        case clinicalGiven = "clinical.given"
        case clinicalHome = "clinical.home"
        case clinicalName = "clinical.name"
        case clinicalDose = "clinical.dose"
        case clinicalRoute = "clinical.route"
        case clinicalFrequency = "clinical.frequency"
        case clinicalTime = "clinical.time"
        case clinicalCode = "clinical.code"
        case clinicalPrimary = "clinical.primary"
        case clinicalEntry = "clinical.entry"
        case clinicalStarts = "clinical.starts"
        case clinicalConsulted = "clinical.consulted"
        case clinicalOrdered = "clinical.ordered"
        case clinicalPrior = "clinical.prior"
        case clinicalFamily = "clinical.family"
        case clinicalSaveLab = "clinical.save_lab"
        case clinicalSaveImaging = "clinical.save_imaging"
        case clinicalSaveVital = "clinical.save_vital"
        case clinicalSaveMedication = "clinical.save_medication"
        case clinicalSaveDiagnosis = "clinical.save_diagnosis"
        case clinicalSaveReview = "clinical.save_review"
        case clinicalNumber = "clinical.number"
        case clinicalShorten = "clinical.shorten"
        case clinicalSaveFailed = "clinical.save_failed"
        case clinicalSaved = "clinical.saved"
        case clinicalInProgress = "clinical.in_progress"
        case clinicalDiscard = "clinical.discard"
        case clinicalDiscardAction = "clinical.discard_action"

        case dataLab = "data.category.lab"
        case dataImaging = "data.category.imaging"
        case dataVital = "data.category.vital"
        case dataMedication = "data.category.medication"
        case dataDiagnosis = "data.category.diagnosis"
        case dataHistory = "data.category.history"
        case dataTreatment = "data.category.treatment"
        case dataReviewed = "data.category.data_reviewed"
        case dataFlagAbnormal = "data.flag.abnormal"
        case dataFlagCritical = "data.flag.critical"
        case dataBadgeCorrected = "data.badge.corrected"
        case dataBadgeEnteredByHand = "data.badge.entered_by_hand"
        case dataBadgeNeedsReview = "data.badge.needs_review"
        case dataBadgeStale = "data.badge.stale"
        case dataTimeUnverified = "data.time_unverified"

        case dispositionDischarge = "disposition.discharge"
        case dispositionAdmit = "disposition.admit"
        case dispositionTransfer = "disposition.transfer"
        case dispositionAMA = "disposition.ama"
        case dispositionLWBS = "disposition.lwbs"
        case dispositionOther = "disposition.other"
        case dispositionAmaDetail = "disposition.ama_detail"
        case dispositionBed = "disposition.bed"
        case dispositionChoose = "disposition.choose"
        case dispositionCurrent = "disposition.current"
        case dispositionDestination = "disposition.destination"
        case dispositionFollowUp = "disposition.follow_up"
        case dispositionInstructions = "disposition.instructions"
        case dispositionLwbsDetail = "disposition.lwbs_detail"
        case dispositionReason = "disposition.reason"
        case dispositionReplace = "disposition.replace"
        case dispositionSave = "disposition.save"
        case dispositionService = "disposition.service"

        case noteDraft = "note.draft"
        case noteEmptyTitle = "note.empty.title"
        case noteEmptyMessage = "note.empty.message"
        case noteEmptyRecording = "note.empty.recording"
        case noteEmptyProcessing = "note.empty.processing"
        case noteEmptyLocked = "note.empty.locked"
        case noteMissingMDM = "note.missing_mdm"
        case noteSetDisposition = "note.set_disposition"
        case noteMissingSection = "note.missing_section"
        case noteJobSent = "note.job.sent"
        case noteJobOnPhone = "note.job.on_phone"
        case noteJobArriving = "note.job.arriving"
        case noteJobGenerating = "note.job.generating"
        case noteJobReady = "note.job.ready"
        case noteJobWaiting = "note.job.waiting"
        case noteJobQueued = "note.job.queued"
        case noteJobRunning = "note.job.running"
        case noteJobFailed = "note.job.failed"
        case noteJobDone = "note.job.done"
        case noteJobRequested = "note.job.requested"
        case documentTitle = "document.title"
        case documentSeparate = "document.separate"
        case documentNote = "document.note"
        case documentSource = "document.source"
        case documentArriving = "document.job.arriving"
        case documentFailed = "document.job.failed"
        case documentReady = "document.job.ready"
        case documentReaderTitle = "document.reader.title"
        case documentUnchanged = "document.reader.unchanged"
        case documentUnreviewed = "document.state.unreviewed"
        case documentReviewed = "document.state.reviewed"
        case documentCopied = "document.state.copied"
        case documentShared = "document.state.shared"
        case documentReview = "document.review"
        case documentReviewFirst = "document.review.first"
        case documentReviewDone = "document.review.done"
        case documentCopy = "document.copy"
        case documentCopyDone = "document.copy.done"
        case documentClipboard = "document.copy.clipboard"
        case documentOutdated = "document.outdated"
        case documentMissing = "document.missing"
        case documentRunTitle = "document.run.title"
        case documentRun = "document.run"
        case documentRunEffect = "document.run.effect"
        case documentRunChoose = "document.run.choose"
        case documentRunRequested = "document.run.requested"
        case documentRunUnavailable = "document.run.unavailable"
        case noteCompare = "note.compare"
        case noteCompareTitle = "note.compare_title"
        case noteCurrent = "note.current"
        case noteKeep = "note.keep"
        case noteNewDraft = "note.new_draft"
        case noteOutdated = "note.outdated"
        case noteUnavailable = "note.unavailable"
        case noteUseNew = "note.use_new"
        case noteStale = "note.stale"
        case notePreserved = "note.preserved"
        case noteCheckEdits = "note.check_edits"
        case noteEdit = "note.edit"
        case noteEditChanged = "note.edit.changed"
        case noteEditDiscard = "note.edit.discard"
        case noteEditEmpty = "note.edit.empty"
        case noteEditSave = "note.edit.save"
        case noteEditTitle = "note.edit.title"
        case noteEditUnchanged = "note.edit.unchanged"
        case noteEditSaved = "note.edit.saved"
        case noteEdited = "note.edited"
        case noteScratch = "note.scratch"
        case noteScratchField = "note.scratch.field"
        case noteScratchRetry = "note.scratch.retry"
        case noteReviewMark = "note.review.mark"
        case noteReviewNeedsMDM = "note.review.needs_mdm"
        case noteReviewOpen = "note.review.open"
        case noteReviewTitle = "note.review.title"
        case noteReviewTranscript = "note.review.transcript"
        case noteReviewUnavailable = "note.review.unavailable"

        case sectionResults = "section.results"
        case sectionHPI = "section.hpi"
        case sectionROS = "section.ros"
        case sectionExam = "section.exam"
        case sectionMDM = "section.mdm"
        case sectionDisposition = "section.disposition"
        case sectionVersion = "section.version"
        case sectionSourceOne = "section.sources.one"
        case sectionSourceRange = "section.sources.range"
        case sectionSourceList = "section.sources.list"
        case sectionSourceCount = "section.sources.count"

        case exportCopied = "export.copied"
        case exportClipboard = "export.fact.clipboard"
        case exportNotSent = "export.fact.not_sent"
        case exportFailed = "export.failed"
        case exportPreparing = "export.preparing"
        case exportTagClipboard = "export.tag.clipboard"
        case exportTagNotSent = "export.tag.not_sent"
        case exportTitle = "export.title"
        case exportUnavailable = "export.unavailable"

        case signAttestation = "sign.attestation"
        case signChanged = "sign.changed"
        case signConfirm = "sign.confirm"
        case signConfirmed = "sign.confirmed"
        case signDisposition = "sign.disposition"
        case signFactChart = "sign.fact.chart"
        case signFactRead = "sign.fact.read"
        case signFactRecord = "sign.fact.record"
        case signFactSections = "sign.fact.sections"
        case signLocked = "sign.locked"
        case signNoResults = "sign.no_results"
        case signQueued = "sign.queued"
        case signQueuedDetail = "sign.queued_detail"
        case signResults = "sign.results"
        case signSigned = "sign.signed"
        case signSources = "sign.sources"
        case signTagLocked = "sign.tag.locked"
        case signTagWorks = "sign.tag.works"
        case signTitle = "sign.title"
        case signUnavailable = "sign.unavailable"
        case signVersion = "sign.version"
        case signWorksNow = "sign.works_now"

        case statusInfo = "status.info"
        case statusCaution = "status.caution"
        case statusCritical = "status.critical"
        case statusSuccess = "status.success"
        case statusLive = "status.live"

        case addPatientTitle = "add_patient.title"
        case addPatientComplaint = "add_patient.complaint"
        case addPatientRoom = "add_patient.room"
        case addPatientRoomExample = "add_patient.room_example"
        case addPatientRecord = "add_patient.record"
        case addPatientCreateOnly = "add_patient.create_only"
        case addPatientMissing = "add_patient.missing"
        case addPatientShortenComplaint = "add_patient.shorten_complaint"
        case addPatientShortenRoom = "add_patient.shorten_room"
        case addPatientInvalidCharacter = "add_patient.invalid_character"
        case addPatientRecordHint = "add_patient.record_hint"
        case addPatientOffline = "add_patient.offline"
        case addPatientSaveFailed = "add_patient.save_failed"
        case addPatientSaved = "add_patient.saved"

        case switchTitle = "switch_patient.title"
        case switchShort = "switch_patient.short"
        case switchSelectOnly = "switch_patient.select_only"
        case switchRecord = "switch_patient.record"
        case switchRecent = "switch_patient.recent"
        case switchOthers = "switch_patient.others"
        case switchActiveIdle = "switch_patient.active_idle"
        case switchNoneActive = "switch_patient.none_active"
        case switchStopsTitle = "switch_patient.stops.title"
        case switchStopsMessage = "switch_patient.stops.message"
        case switchInterruptedTitle = "switch_patient.interrupted.title"
        case switchInterruptedMessage = "switch_patient.interrupted.message"
        case switchOpen = "switch_patient.open"
        case switchChoose = "switch_patient.caption.choose"
        case switchRecords = "switch_patient.caption.records"
        case switchStopsAndRecords = "switch_patient.caption.stops_and_records"
        case switchConsent = "switch_patient.caption.consent"
        case switchSelectStops = "switch_patient.caption.select_stops"
        case switchLocked = "switch_patient.caption.locked"
        case switchRecover = "switch_patient.caption.recover"
        case switchStopping = "switch_patient.caption.stopping"
        case switchPinnedRecords = "switch_patient.pinned.records"
        case switchPinnedConsent = "switch_patient.pinned.consent"
        case switchPinnedLocked = "switch_patient.pinned.locked"
        case switchPinnedRecover = "switch_patient.pinned.recover"
        case switchPinnedStopping = "switch_patient.pinned.stopping"
        case switchEmptyTitle = "switch_patient.empty.title"
        case switchEmptyMessage = "switch_patient.empty.message"
        case switchFailed = "switch_patient.failed"
        case switchNotRecording = "switch_patient.not_recording"
        case switchStopped = "switch_patient.stopped"
        case switchSelected = "switch_patient.selected"
        case switchRecording = "switch_patient.recording"

        case closeoutAllLocalSigned = "closeout.all_local_signed"
        case closeoutAllSigned = "closeout.all_signed"
        case closeoutDone = "closeout.done"
        case closeoutEmptyShift = "closeout.empty_shift"
        case closeoutEndWithUnsigned = "closeout.end_with_unsigned"
        case closeoutEndCompact = "closeout.end_compact"
        case closeoutEndsRecording = "closeout.ends_recording"
        case closeoutEndsRecordingShort = "closeout.ends_recording_short"
        case closeoutLocalCounts = "closeout.local_counts"
        case closeoutNoPatients = "closeout.no_patients"
        case closeoutNoProcessing = "closeout.no_processing"
        case closeoutNoteIncomplete = "closeout.note_incomplete"
        case closeoutOpenRecording = "closeout.open_recording"
        case closeoutOutstanding = "closeout.outstanding"
        case closeoutProcessing = "closeout.processing"
        case closeoutReviewNote = "closeout.review_note"
        case closeoutSigned = "closeout.signed"
        case closeoutTitle = "closeout.title"
        case closeoutUnsigned = "closeout.unsigned"
        case closeoutUnverifiedCounts = "closeout.unverified_counts"

        case commonCancel = "common.cancel"
        case commonDone = "common.done"
        case commonWorking = "common.working"
        case commonTryAgain = "common.try_again"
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

    public static func consentTitle(_ consent: ConsentToken) -> String {
        switch consent {
        case .unknown: text(.consentUnknown)
        case .granted: text(.consentGranted)
        case .declined: text(.consentDeclined)
        case .revoked: text(.consentRevoked)
        }
    }

    /// Ambient consent for one visit, and what each answer means.
    ///
    /// **Pending counsel's text.** Every consent word the clinician reads is in this section, so
    /// counsel's wording replaces it here without touching a screen. Change
    /// `ConsentPolicy.version` in ErNoteKit in the same commit: each answer the core stores
    /// names the wording it was recorded under.
    public enum Consent {
        public static var label: String { Copy.text(.consentLabel) }

        /// "Recorded 2:14 PM", with the date when it was not today, or "Not recorded for this
        /// visit". An absolute time never goes stale on a screen that is left open.
        public static func recorded(_ date: Date?, now: Date = .now, calendar: Calendar = .current) -> String {
            guard let date else { return Copy.text(.consentNotRecorded) }
            let time = calendar.isDate(date, inSameDayAs: now)
                ? date.formatted(date: .omitted, time: .shortened)
                : date.formatted(date: .abbreviated, time: .shortened)
            return String.localizedStringWithFormat(Copy.text(.consentRecorded), time)
        }

        /// The answer as the clinician picks it: "Granted". The state reads "Consent granted".
        public static func answer(_ consent: ConsentToken) -> String {
            switch consent {
            case .granted: Copy.text(.consentAnswerGranted)
            case .declined: Copy.text(.consentAnswerDeclined)
            case .revoked: Copy.text(.consentAnswerRevoked)
            case .unknown: Copy.consentTitle(.unknown)
            }
        }

        /// What recording this answer means for the visit.
        public static func answerDetail(_ consent: ConsentToken) -> String? {
            switch consent {
            case .granted: Copy.text(.consentAnswerGrantedDetail)
            case .declined: Copy.text(.consentAnswerDeclinedDetail)
            case .revoked: Copy.text(.consentAnswerRevokedDetail)
            case .unknown: nil
            }
        }

        /// Beside an answer that would pause this patient's own recording.
        public static func pauses(_ patient: String) -> String {
            String(format: Copy.text(.consentAnswerPauses), locale: .current, patient)
        }

        /// What the current state allows.
        public static func meaning(_ consent: ConsentToken) -> String {
            switch consent {
            case .granted: Copy.text(.consentMeaningGranted)
            case .unknown: Copy.text(.consentMeaningUnknown)
            case .declined, .revoked: Copy.text(.consentMeaningOff)
            }
        }

        /// Beside the one-tap **Use solo dictation**.
        public static var soloOffer: String { Copy.text(.consentSoloOffer) }
        /// In place of the offer, once solo dictation is the mode.
        public static var soloSet: String { Copy.text(.consentSoloSet) }
        public static var lockedSigned: String { Copy.text(.consentLockedSigned) }
    }

    /// Ambient or solo dictation, for one visit.
    public enum Mode {
        public static var label: String { Copy.text(.modeLabel) }
        public static func title(_ mode: CaptureModeToken) -> String {
            Copy.text(mode == .soloDictation ? .modeSolo : .modeAmbient)
        }
        public static var soloMeaning: String { Copy.text(.modeSoloMeaning) }
        /// The core fixes a recording's mode until it stops.
        public static func lockedRecording(_ patient: String) -> String {
            String(format: Copy.text(.modeLockedRecording), locale: .current, patient)
        }
    }

    /// "1h 26m elapsed", from an already formatted duration.
    static func elapsed(_ duration: String) -> String {
        String(format: text(.visitElapsed), locale: .current, duration)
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

    /// The board's sync pill and banner. Counts are stated as facts. The outbox is durable,
    /// so nothing here warns about losing work.
    public enum Sync {
        public enum Pill: CaseIterable, Sendable {
            case upToDate, pending, localOnly, offline, networkBlocked, signIn, conflict, waiting, check

            public var title: String {
                switch self {
                case .upToDate: Copy.text(.syncPillUpToDate)
                case .pending: Copy.text(.syncPillPending)
                case .localOnly: Copy.text(.syncPillLocalOnly)
                case .offline: Copy.text(.syncPillOffline)
                case .networkBlocked: Copy.text(.syncPillNetworkBlocked)
                case .signIn: Copy.text(.syncPillSignIn)
                case .conflict: Copy.text(.syncPillConflict)
                case .waiting: Copy.text(.syncPillWaiting)
                case .check: Copy.text(.syncPillCheck)
                }
            }

            /// "Sync: Offline". The word alone would not say what is offline.
            public var spoken: String {
                String.localizedStringWithFormat(Copy.text(.syncPillAccessibility), title)
            }
        }

        public static func queued(_ count: UInt64) -> String { Copy.counted(.syncCountQueued, count) }
        public static func awaitingConfirmation(_ count: UInt64) -> String {
            Copy.counted(.syncCountAwaitingConfirmation, count)
        }
        public static func conflicts(_ count: UInt64) -> String { Copy.counted(.syncCountConflicts, count) }

        /// "Last sync 1:09 AM", with the date when it was not today. An absolute time never
        /// goes stale on a screen that is left open.
        public static func lastSuccess(_ date: Date?, now: Date = .now, calendar: Calendar = .current) -> String {
            guard let date else { return Copy.text(.syncLastSuccessNever) }
            let time = calendar.isDate(date, inSameDayAs: now)
                ? date.formatted(date: .omitted, time: .shortened)
                : date.formatted(date: .abbreviated, time: .shortened)
            return String.localizedStringWithFormat(Copy.text(.syncLastSuccess), time)
        }

        public enum Banner {
            public static var offlineTitle: String { Copy.text(.syncBannerOfflineTitle) }
            public static var offlineMessage: String { Copy.text(.syncBannerOfflineMessage) }
            public static var networkBlockedTitle: String { Copy.text(.syncBannerNetworkBlockedTitle) }
            public static var networkBlockedMessage: String { Copy.text(.syncBannerNetworkBlockedMessage) }
            public static var signInTitle: String { Copy.text(.syncBannerSignInTitle) }
            public static var signInMessage: String { Copy.text(.syncBannerSignInMessage) }
            public static var conflictMessage: String { Copy.text(.syncBannerConflictMessage) }
            /// The server refused a visit's own records, not a change this phone can list.
            public static var conflictNothingHeld: String { Copy.text(.syncBannerConflictNothingHeld) }
        }

        public static var review: String { Copy.text(.syncReview) }
        /// VoiceOver hint for the board's pill, whose label is only the state.
        public static var openHint: String { Copy.text(.syncOpenHint) }

        /// The Sync and activity screen (5.7.8).
        public enum Activity {
            public static var title: String { Copy.text(.syncActivityTitle) }
            public static var changes: String { Copy.text(.syncActivityChanges) }
            public static var queued: String { Copy.text(.syncActivityQueued) }
            public static var awaiting: String { Copy.text(.syncActivityAwaiting) }
            public static var last: String { Copy.text(.syncActivityLast) }
            public static var never: String { Copy.text(.syncActivityNever) }
            public static var next: String { Copy.text(.syncActivityNext) }
            public static var audio: String { Copy.text(.syncActivityAudio) }
            public static var audioUpload: String { Copy.text(.syncActivityAudioUpload) }
            public static var audioTranscript: String { Copy.text(.syncActivityAudioTranscript) }
            public static var audioAttention: String { Copy.text(.syncActivityAudioAttention) }
            public static var held: String { Copy.text(.syncActivityHeld) }
            public static var checkAudio: String { Copy.text(.syncActivityCheckAudio) }
            public static var now: String { Copy.text(.syncActivityNow) }
            public static var waitRecording: String { Copy.text(.syncActivityWaitRecording) }
            public static func waitUntil(_ time: String) -> String {
                String.localizedStringWithFormat(Copy.text(.syncActivityWaitUntil), time)
            }
        }
    }

    /// The sign-in screen and the sheet over an open workspace (5.9.1).
    public enum SignIn {
        /// The title and the action.
        public static var action: String { Copy.text(.signInAction) }
        public static var help: String { Copy.text(.signInHelp) }
        public static var username: String { Copy.text(.signInUsername) }
        public static var password: String { Copy.text(.signInPassword) }
        public static var expiredTitle: String { Copy.text(.signInExpiredTitle) }
        public static var disabledTitle: String { Copy.text(.signInDisabledTitle) }
        public static var disabledMessage: String { Copy.text(.signInDisabledMessage) }
        public static var works: String { Copy.text(.signInFactWorks) }
        /// The tag beside `waiting`.
        public static var waits: String { Copy.text(.signInTagWaits) }
        public static var waiting: String { Copy.text(.signInFactWaiting) }
        public static var keepOffline: String { Copy.text(.signInKeepOffline) }
    }

    /// The Settings screen (5.8.1).
    public enum Settings {
        public static var title: String { Copy.text(.settingsTitle) }
        public static var account: String { Copy.text(.settingsAccount) }
        public static var signedOut: String { Copy.text(.settingsAccountSignedOut) }
        public static var signedOutMessage: String { Copy.text(.settingsAccountSignedOutMessage) }
        public static var signedIn: String { Copy.text(.settingsAccountSignedIn) }
        public static var expired: String { Copy.text(.settingsAccountExpired) }
        /// The row and the title of the screen it opens.
        public static var definitions: String { Copy.text(.settingsDefinitions) }
        /// "2 section templates · 1 saved prompt", without the kind that has none.
        public static func definitions(templates: UInt64, prompts: UInt64) -> String {
            var parts: [String] = []
            if templates > 0 { parts.append(Copy.counted(.settingsDefinitionsTemplates, templates)) }
            if prompts > 0 { parts.append(Copy.counted(.settingsDefinitionsPrompts, prompts)) }
            return parts.isEmpty ? Copy.text(.settingsDefinitionsNone) : parts.joined(separator: " · ")
        }
        public static var about: String { Copy.text(.settingsAbout) }
        public static var version: String { Copy.text(.settingsAboutVersion) }
        public static var mode: String { Copy.text(.settingsAboutMode) }
        public static var release: String { Copy.text(.settingsAboutRelease) }
    }

    /// The template and prompt list (5.8.2). Its title is `Settings.definitions`.
    public enum Definitions {
        /// Where these live, and that they shape no note until Step 7B.
        public static var saved: String { Copy.text(.definitionsSaved) }
        public static var templates: String { Copy.text(.definitionsTemplates) }
        public static var noTemplates: String { Copy.text(.definitionsTemplatesNone) }
        public static var addTemplate: String { Copy.text(.definitionsAddTemplate) }
        public static var prompts: String { Copy.text(.definitionsPrompts) }
        public static var noPrompts: String { Copy.text(.definitionsPromptsNone) }
        public static var addPrompt: String { Copy.text(.definitionsAddPrompt) }
        public static var admissionMessage: String { Copy.text(.definitionsKindAdmission) }
        public static var dischargeInstructions: String { Copy.text(.definitionsKindDischarge) }
        public static var custom: String { Copy.text(.definitionsKindCustom) }
        public static func version(_ number: UInt64) -> String { Copy.counted(.definitionsVersion, number) }
        public static var isDefault: String { Copy.text(.definitionsDefault) }

        // The editor (5.8.3).
        public static func editorTitle(isTemplate: Bool, isNew: Bool) -> String {
            if isNew { return Copy.text(isTemplate ? .definitionsNewTemplate : .definitionsNewPrompt) }
            return Copy.text(isTemplate ? .definitionsEditTemplate : .definitionsEditPrompt)
        }
        /// The fixed line: what saving does not do.
        public static var effect: String { Copy.text(.definitionsEffect) }
        public static var section: String { Copy.text(.definitionsSection) }
        public static var kind: String { Copy.text(.definitionsKind) }
        public static var kindFixed: String { Copy.text(.definitionsKindFixed) }
        public static var name: String { Copy.text(.definitionsName) }
        public static var instructions: String { Copy.text(.definitionsInstructions) }
        /// What a default covers.
        public static func defaultScope(isTemplate: Bool) -> String {
            Copy.text(isTemplate ? .definitionsDefaultSection : .definitionsDefaultKind)
        }
        public static func replaces(_ name: String) -> String { formatted(.definitionsDefaultReplaces, name) }
        /// "Save" the first time, then the version the save makes.
        public static func save(version: UInt64) -> String {
            version == 1 ? Copy.text(.definitionsSave) : Copy.counted(.definitionsSaveVersion, version)
        }
        public static func savedVersion(_ version: UInt64) -> String { Copy.counted(.definitionsSavedVersion, version) }
        public static var discard: String { Copy.text(.definitionsDiscard) }
        public static var unsaved: String { Copy.text(.definitionsUnsaved) }
        public static var duplicate: String { Copy.text(.definitionsDuplicate) }
        public static func copyName(_ name: String) -> String { formatted(.definitionsDuplicateName, name) }
        public static func duplicated(_ name: String) -> String { formatted(.definitionsDuplicated, name) }
        public static var versions: String { Copy.text(.definitionsVersions) }
        public static var readingVersions: String { Copy.text(.definitionsVersionsReading) }
        public static var current: String { Copy.text(.definitionsVersionCurrent) }
        public static var defaultOnly: String { Copy.text(.definitionsVersionDefaultOnly) }
        public static func restore(_ version: UInt64) -> String { Copy.counted(.definitionsRestore, version) }
        public static func restoreEffect(_ version: UInt64) -> String { Copy.counted(.definitionsRestoreEffect, version) }
        public static var restoreSame: String { Copy.text(.definitionsRestoreSame) }
        public static func restored(_ old: UInt64, as new: UInt64) -> String {
            String.localizedStringWithFormat(Copy.text(.definitionsRestored), Int(clamping: old), Int(clamping: new))
        }

        private static func formatted(_ key: Key, _ value: String) -> String {
            String(format: Copy.text(key), locale: .current, value)
        }
    }

    /// Changes the core holds because they no longer fit the server's copy of their visit.
    public enum Held {
        public static func title(_ patient: String) -> String { formatted(.heldTitle, patient) }
        public static var earlierShift: String { Copy.text(.heldEarlierShift) }
        /// A visit from an earlier shift that never had a room label.
        public static var noRoom: String { Copy.text(.heldNoRoom) }
        public static var explanation: String { Copy.text(.heldExplanation) }
        public static var consequence: String { Copy.text(.heldConsequence) }
        public static var chartMessage: String { Copy.text(.heldChartMessage) }
        public static var why: String { Copy.text(.heldWhy) }
        public static var discard: String { Copy.text(.heldDiscard) }
        public static func discardTitle(_ patient: String) -> String { formatted(.heldDiscardTitle, patient) }
        public static func discardMessage(_ change: String) -> String { formatted(.heldDiscardMessage, change) }
        public static func discarded(_ change: String) -> String { formatted(.heldDiscarded, change) }
        public static var recordingKept: String { Copy.text(.heldRecordingKept) }
        public static var doneTitle: String { Copy.text(.heldDoneTitle) }
        public static var doneMessage: String { Copy.text(.heldDoneMessage) }
        /// Why an action on that visit is disabled, and the few words that fit a pinned caption.
        public static func blocked(_ patient: String) -> String { formatted(.heldBlocked, patient) }
        public static var pinnedBlocked: String { Copy.text(.heldPinnedBlocked) }

        /// Every kind code the device core emits, with its words. A code this build does not
        /// know is "Chart change".
        public static func kind(_ code: String) -> String {
            switch code {
            case "recording_started": Copy.text(.heldKindRecordingStarted)
            case "recording_stopped": Copy.text(.heldKindRecordingStopped)
            case "lab": Copy.dataCategoryTitle(.lab)
            case "imaging": Copy.dataCategoryTitle(.imaging)
            case "vital": Copy.dataCategoryTitle(.vital)
            case "medication": Copy.dataCategoryTitle(.medication)
            case "diagnosis": Copy.dataCategoryTitle(.diagnosis)
            case "data_reviewed": Copy.dataCategoryTitle(.dataReviewed)
            case "disposition": Copy.text(.heldKindDisposition)
            case "review_ready": Copy.text(.heldKindReviewReady)
            case "sign": Copy.text(.heldKindSign)
            default: Copy.text(.heldKindOther)
            }
        }

        /// Every reason code, in terms of what the visit is now. It never says who changed it:
        /// the phone doesn't know.
        public static func reason(_ code: String) -> String {
            switch code {
            case "note_signed": Copy.text(.heldReasonSigned)
            case "encounter_open": Copy.text(.heldReasonEncounterOpen)
            case "awaiting_sign_off": Copy.text(.heldReasonAwaitingSignOff)
            case "encounter_not_open": Copy.text(.heldReasonEncounterNotOpen)
            case "not_awaiting_review": Copy.text(.heldReasonNotAwaitingReview)
            case "not_awaiting_sign_off": Copy.text(.heldReasonNotAwaitingSignOff)
            default: Copy.text(.heldReasonChanged)
            }
        }

        private static func formatted(_ key: Key, _ value: String) -> String {
            String(format: Copy.text(key), locale: .current, value)
        }
    }

    // MARK: Failures

    /// What went wrong and what to do next. Never a raw backend error.
    public enum Failure: CaseIterable, Sendable {
        case microphoneOff, storageLow, conflict, recovery, scope, busy, invalidInput, storage
        case generic, noteSave, protectedStorage, heldChange, changeNotHeld, signInRejected, signInUnreachable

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
            case .heldChange: Copy.text(.failureHeldChange)
            case .changeNotHeld: Copy.text(.failureChangeNotHeld)
            case .signInRejected: Copy.text(.failureSignInRejected)
            case .signInUnreachable: Copy.text(.failureSignInUnreachable)
            }
        }
    }

    // MARK: Recorder

    public enum Recorder {
        public static var inputLevel: String { Copy.text(.recorderInputLevel) }
        public static func unavailable(buildSupportsRecording: Bool) -> String {
            Copy.text(buildSupportsRecording ? .recorderMicrophoneUnavailable : .recorderNotInBuild)
        }
        public static var ready: String { Copy.text(.recorderReady) }
        public static func recording(soloDictation: Bool) -> String {
            Copy.text(soloDictation ? .recorderRecordingSolo : .recorderRecordingAmbient)
        }
        public static var stopping: String { Copy.text(.recorderStopping) }
        public static var interrupted: String { Copy.text(.recorderInterrupted) }

        /// Every pause-reason code the device core emits, with its words: `er-ffi`'s
        /// `PauseReason::code`, and the literals in `er-device`'s `core.rs` and `sync_core.rs`.
        static let pauseReasons: [String: Key] = [
            // The clinician's own pause needs no reason beside "Paused".
            "clinician_pause": .recorderPaused,
            "patient_switch": .pausePatientSwitch,
            "consent_changed": .pauseConsentChanged,
            "shift_ended": .pauseShiftEnded,
            "closed": .pauseClosed,
            "audio_interrupted": .pauseAudioInterrupted,
            "audio_route_changed": .pauseRouteChanged,
            "media_services_reset": .pauseMediaReset,
            "recorder_failed": .pauseRecorderFailed,
            "reconciled_interruption": .pauseReconciled,
            "confirmed_server_boundary": .pauseServerBoundary,
            // Set only while the recorder is interrupted, which draws its own line.
            "unfinished_segment": .recorderInterrupted
        ]

        /// Why the recorder is paused, from the core's pause-reason code. A code this build
        /// has no words for reads "Paused", never the code.
        public static func paused(reason: String?) -> String {
            Copy.text(reason.flatMap { pauseReasons[$0] } ?? .recorderPaused)
        }

        /// Why Record is disabled.
        public static var consentHint: String { Copy.text(.recordHintConsent) }
        public static var unavailableHint: String { Copy.text(.recordHintUnavailable) }
        public static var signedHint: String { Copy.text(.recordHintSigned) }
        public static var pendingSignOffHint: String { Copy.text(.recordHintPendingSignOff) }
        public static var openEncounterHint: String { Copy.text(.recordHintOpenEncounter) }

        /// Why the pre-record check stopped before it changed anything.
        public static var noShift: String { Copy.text(.recorderNoShift) }
        /// A tap that would stop a recording other than the one its screen named.
        public static var changed: String { Copy.text(.recorderChanged) }

        /// "Recording for RM 7", for VoiceOver on the record screen.
        public static func spokenFor(_ patient: String) -> String {
            String(format: Copy.text(.recorderSpokenFor), locale: .current, patient)
        }
    }

    /// iOS refuses this app the microphone (mockup 4c). This is about the phone, never about
    /// the patient, so nothing here mentions consent or declining.
    public enum Microphone {
        public static var title: String { Copy.text(.microphoneTitle) }
        public static var message: String { Copy.text(.microphoneMessage) }
        public static var openSettings: String { Copy.text(.microphoneOpenSettings) }
        public static var stillWorks: String { Copy.text(.microphoneStillWorks) }
        public static var works: String { Copy.text(.microphoneTagWorks) }
        public static var off: String { Copy.text(.microphoneTagOff) }
        public static var chart: String { Copy.text(.microphoneFactChart) }
        public static var note: String { Copy.text(.microphoneFactNote) }
        public static var recording: String { Copy.text(.microphoneFactRecording) }
    }

    /// The workspace's actions, and why one is disabled.
    public enum Action {
        public static var record: String { Copy.text(.actionRecord) }
        public static var resume: String { Copy.text(.actionResume) }
        public static var pause: String { Copy.text(.actionPause) }
        public static var recover: String { Copy.text(.actionRecover) }
        public static var useSoloDictation: String { Copy.text(.actionUseSolo) }
        public static var addData: String { Copy.text(.actionAddData) }
        public static var generateMDM: String { Copy.text(.actionGenerateMDM) }
        public static var reviewDraft: String { Copy.text(.actionReviewDraft) }
        public static var sign: String { Copy.text(.actionSign) }
        public static var copyNote: String { Copy.text(.actionCopyNote) }
        public static var share: String { Copy.text(.actionShare) }
        public static var runPrompt: String { Copy.text(.actionRunPrompt) }

        public static var nothingToGenerate: String { Copy.text(.actionNothingToGenerate) }
        public static var mdmRunning: String { Copy.text(.actionMDMRunning) }
        public static var mdmNotInBuild: String { Copy.text(.actionMDMNotInBuild) }
        public static var mdmWaiting: String { Copy.text(.actionMDMWaiting) }
        public static var promptsNotInBuild: String { Copy.text(.actionPromptsNotInBuild) }

        /// The caption beside an enabled Switch and record.
        public static func stopsRecording(_ patient: String) -> String {
            String(format: Copy.text(.actionStopsRecording), locale: .current, patient)
        }

        // Short enough to stay pinned above the button at accessibility text sizes.
        public static var pinnedNotInBuild: String { Copy.text(.actionPinnedNotInBuild) }
        public static var pinnedConsent: String { Copy.text(.actionPinnedConsent) }
        public static var pinnedMDMRunning: String { Copy.text(.actionPinnedMDMRunning) }
        public static var pinnedMDMArriving: String { Copy.text(.actionPinnedMDMArriving) }
        public static var pinnedMDMWaiting: String { Copy.text(.actionPinnedMDMWaiting) }
        public static func pinnedStops(_ patient: String) -> String {
            String(format: Copy.text(.actionPinnedStops), locale: .current, patient)
        }
    }

    /// The patient workspace: its tabs, and the sheet that holds consent and mode.
    public enum Workspace {
        public static func distinguish(_ patient: String, position: Int) -> String {
            String(format: Copy.text(.mismatchDuplicate), locale: .current, patient, position.formatted())
        }
        public static func recording(_ patient: String) -> String {
            String(format: Copy.text(.mismatchRecording), locale: .current, patient)
        }
        public static func reading(_ patient: String) -> String {
            String(format: Copy.text(.mismatchReading), locale: .current, patient)
        }
        public static func pause(_ patient: String) -> String {
            String(format: Copy.text(.mismatchPause), locale: .current, patient)
        }
        public static func switchRecording(to patient: String) -> String {
            String(format: Copy.text(.mismatchSwitch), locale: .current, patient)
        }

        public static var overview: String { Copy.text(.workspaceOverview) }
        public static var chart: String { Copy.text(.workspaceChart) }
        public static var note: String { Copy.text(.workspaceNote) }
        public static var recordingSetup: String { Copy.text(.recordingSetupTitle) }
        /// A chart or sheet whose patient is no longer on the shift.
        public static var patientUnavailable: String { Copy.text(.workspacePatientUnavailable) }
        public static var patientUnavailableMessage: String { Copy.text(.workspacePatientUnavailableMessage) }
        public static func mode(solo: Bool) -> String { Copy.text(solo ? .modeSolo : .modeAmbient) }
    }

    public enum Overview {
        public static var note: String { Copy.text(.overviewNote) }
        public static var notePending: String { Copy.text(.overviewNotePending) }
        public static var results: String { Copy.text(.overviewResults) }
        public static func abnormal(_ count: Int) -> String { Copy.counted(.overviewAbnormal, UInt64(count)) }
        public static func critical(_ count: Int) -> String { Copy.counted(.overviewCritical, UInt64(count)) }
        public static var medications: String { Copy.text(.overviewMedications) }
        public static var diagnoses: String { Copy.text(.overviewDiagnoses) }
        public static var disposition: String { Copy.text(.overviewDisposition) }
        public static var dispositionNotSet: String { Copy.text(.overviewDispositionNotSet) }
        /// Why an unset disposition matters. The MDM can still be generated without one.
        public static var dispositionWhy: String { Copy.text(.overviewDispositionWhy) }
        public static var encounters: String { Copy.text(.overviewEncounters) }
        public static func encounter(_ number: UInt32) -> String { Copy.counted(.overviewEncounter, UInt64(number)) }
        public static var emptyTitle: String { Copy.text(.overviewEmptyTitle) }
        public static var emptyMessage: String { Copy.text(.overviewEmptyMessage) }
        /// The encounter list's heading once the core has said what came after the draft.
        public static var beforeDraft: String { Copy.text(.overviewBeforeDraft) }

        /// "3 changes since this draft", or without a count when the list is not known.
        public static func changesTitle(_ count: Int?) -> String {
            guard let count, count > 0 else { return Copy.text(.overviewChangesUncounted) }
            return Copy.counted(.overviewChangesCounted, UInt64(count))
        }

        /// "MDM version 7 was generated at 00:58 from encounters 1–3."
        /// - Parameters:
        ///   - time: The draft's generated time, already formatted.
        ///   - sources: "from encounters 1–3", or nil when they are not known.
        public static func changesDraft(version: UInt64, time: String, sources: String?) -> String {
            guard let sources else {
                return String.localizedStringWithFormat(Copy.text(.overviewChangesDraft), Int(clamping: version), time)
            }
            return String.localizedStringWithFormat(
                Copy.text(.overviewChangesDraftSources), Int(clamping: version), time, sources
            )
        }

        /// The change feed's heading, paired with `beforeDraft`.
        public static var afterDraft: String { Copy.text(.overviewAfterDraft) }
    }

    /// One encounter's audio and where its content went.
    public enum Encounter {
        /// "Used in HPI and Physical exam". The names are already localized.
        public static func usedIn(_ sections: [String]) -> String? {
            guard !sections.isEmpty else { return nil }
            return String.localizedStringWithFormat(
                Copy.text(.encounterUsedIn), ListFormatter.localizedString(byJoining: sections)
            )
        }

        public static var gapDetail: String { Copy.text(.encounterGapDetail) }
        public static var detailUnavailable: String { Copy.text(.encounterDetailUnavailable) }
        public static var detailUnavailableMessage: String { Copy.text(.encounterDetailUnavailableMessage) }
        public static var pipeline: String { Copy.text(.encounterPipeline) }
        public static var recorded: String { Copy.text(.encounterRecorded) }
        public static var uploaded: String { Copy.text(.encounterUploaded) }
        public static var transcribed: String { Copy.text(.encounterTranscribed) }
        public static var merged: String { Copy.text(.encounterDetailMerged) }
        public static var recoveryTitle: String { Copy.text(.encounterRecoveryTitle) }
        public static var recoveryMessage: String { Copy.text(.encounterRecoveryMessage) }
        public static var recoveredTitle: String { Copy.text(.encounterRecoveredTitle) }
        public static var saved: String { Copy.text(.encounterSaved) }
        public static var lost: String { Copy.text(.encounterLost) }
        public static var savedAudio: String { Copy.text(.encounterSavedAudio) }
        public static var savedUnknown: String { Copy.text(.encounterSavedUnknown) }
        public static var lostAudio: String { Copy.text(.encounterLostAudio) }
        public static var viewInterrupted: String { Copy.text(.encounterViewInterrupted) }
        public static var gapResume: String { Copy.text(.encounterGapResume) }
        public static var otherDeviceDetail: String { Copy.text(.encounterOtherDeviceDetail) }

        public static func milestone(_ state: PipelineStage.State) -> String {
            switch state {
            case .done: Copy.text(.encounterDone)
            case .active: Copy.text(.encounterActive)
            case .waiting: Copy.text(.encounterWaiting)
            case .failed: Copy.text(.encounterFailed)
            case .blocked: Copy.text(.encounterBlocked)
            case .unconfirmed: Copy.text(.encounterUnconfirmed)
            }
        }
    }

    public static func encounterStatusTitle(_ status: EncounterStatusToken) -> String {
        switch status {
        case .recording: text(.encounterRecording)
        case .stopping: text(.encounterStopping)
        case .interrupted: text(.encounterInterrupted)
        case .waitingToUpload: text(.encounterWaitingToUpload)
        case .awaitingTranscript: text(.encounterAwaitingTranscript)
        case .awaitingMerge: text(.encounterAwaitingMerge)
        case .merged: text(.encounterMerged)
        case .gap: text(.encounterGap)
        case .noAudio: text(.encounterNoAudio)
        case .otherDevice: text(.encounterOtherDevice)
        case .unassigned: text(.encounterUnassigned)
        }
    }

    public enum Chart {
        public static var newResults: String { Copy.text(.chartNewResults) }
        public static var correctedResult: String { Copy.text(.chartCorrectedResult) }
        public static var source: String { Copy.text(.chartSource) }
        public static var emptyTitle: String { Copy.text(.chartEmptyTitle) }
        public static var emptyMessage: String { Copy.text(.chartEmptyMessage) }
        public static var locked: String { Copy.text(.chartLocked) }

        public static func heading(_ category: DataCategoryToken) -> String {
            switch category {
            case .lab: Copy.text(.chartLabs)
            case .vital: Copy.text(.chartVitals)
            case .medication: Overview.medications
            case .diagnosis: Overview.diagnoses
            case .treatment: Copy.text(.chartTreatments)
            case .imaging, .history, .dataReviewed: category.title
            }
        }
    }

    public enum Context {
        public static var title: String { Copy.text(.contextTitle) }
        public static var detail: String { Copy.text(.contextDetail) }
        public static var edit: String { Copy.text(.contextEdit) }
        public static var category: String { Copy.text(.contextCategory) }
        public static var source: String { Copy.text(.contextSource) }
        public static var sourceExample: String { Copy.text(.contextSourceExample) }
        public static var time: String { Copy.text(.contextTime) }
        public static var reviewed: String { Copy.text(.contextReviewed) }
        public static var save: String { Copy.text(.contextSave) }
        public static var reloaded: String { Copy.text(.contextReloaded) }
    }

    public enum Clinical {
        public static var title: String { Copy.text(.clinicalTitle) }
        public static var lab: String { Copy.text(.clinicalLab) }
        public static var review: String { Copy.text(.clinicalReview) }
        public static var labName: String { Copy.text(.clinicalLabName) }
        public static var value: String { Copy.text(.clinicalValue) }
        public static var unit: String { Copy.text(.clinicalUnit) }
        public static var modality: String { Copy.text(.clinicalModality) }
        public static var bodyPart: String { Copy.text(.clinicalBodyPart) }
        public static var impression: String { Copy.text(.clinicalImpression) }
        public static var vitalKind: String { Copy.text(.clinicalVitalKind) }
        public static var heartRate: String { Copy.text(.clinicalHeartRate) }
        public static var systolic: String { Copy.text(.clinicalSystolic) }
        public static var diastolic: String { Copy.text(.clinicalDiastolic) }
        public static var respiratoryRate: String { Copy.text(.clinicalRespiratoryRate) }
        public static var temperature: String { Copy.text(.clinicalTemperature) }
        public static var oxygen: String { Copy.text(.clinicalOxygen) }
        public static var pain: String { Copy.text(.clinicalPain) }
        public static var medicationKind: String { Copy.text(.clinicalMedicationKind) }
        public static var given: String { Copy.text(.clinicalGiven) }
        public static var home: String { Copy.text(.clinicalHome) }
        public static var name: String { Copy.text(.clinicalName) }
        public static var dose: String { Copy.text(.clinicalDose) }
        public static var route: String { Copy.text(.clinicalRoute) }
        public static var frequency: String { Copy.text(.clinicalFrequency) }
        public static var time: String { Copy.text(.clinicalTime) }
        public static var code: String { Copy.text(.clinicalCode) }
        public static var primary: String { Copy.text(.clinicalPrimary) }
        public static var entry: String { Copy.text(.clinicalEntry) }
        public static var starts: String { Copy.text(.clinicalStarts) }
        public static var consulted: String { Copy.text(.clinicalConsulted) }
        public static var ordered: String { Copy.text(.clinicalOrdered) }
        public static var prior: String { Copy.text(.clinicalPrior) }
        public static var family: String { Copy.text(.clinicalFamily) }
        public static var saveLab: String { Copy.text(.clinicalSaveLab) }
        public static var saveImaging: String { Copy.text(.clinicalSaveImaging) }
        public static var saveVital: String { Copy.text(.clinicalSaveVital) }
        public static var saveMedication: String { Copy.text(.clinicalSaveMedication) }
        public static var saveDiagnosis: String { Copy.text(.clinicalSaveDiagnosis) }
        public static var saveReview: String { Copy.text(.clinicalSaveReview) }
        public static var number: String { Copy.text(.clinicalNumber) }
        public static var shorten: String { Copy.text(.clinicalShorten) }
        public static var saveFailed: String { Copy.text(.clinicalSaveFailed) }
        public static var saved: String { Copy.text(.clinicalSaved) }
        public static var inProgress: String { Copy.text(.clinicalInProgress) }
        public static var discard: String { Copy.text(.clinicalDiscard) }
        public static var discardAction: String { Copy.text(.clinicalDiscardAction) }
    }

    public static func dataCategoryTitle(_ category: DataCategoryToken) -> String {
        switch category {
        case .lab: text(.dataLab)
        case .imaging: text(.dataImaging)
        case .vital: text(.dataVital)
        case .medication: text(.dataMedication)
        case .diagnosis: text(.dataDiagnosis)
        case .history: text(.dataHistory)
        case .treatment: text(.dataTreatment)
        case .dataReviewed: text(.dataReviewed)
        }
    }

    public static func dataFlagTitle(_ flag: DataFlagToken) -> String {
        switch flag {
        case .abnormal: text(.dataFlagAbnormal)
        case .critical: text(.dataFlagCritical)
        }
    }

    /// In place of a clinical time the entry does not have, so it never reads as current.
    public static var dataTimeUnverified: String { text(.dataTimeUnverified) }

    public static func dataBadgeTitle(_ badge: DataBadgeToken) -> String {
        switch badge {
        case .corrected: text(.dataBadgeCorrected)
        case .needsReview: text(.dataBadgeNeedsReview)
        case .stale: text(.dataBadgeStale)
        case .enteredByHand: text(.dataBadgeEnteredByHand)
        }
    }

    public enum Disposition {
        public static var amaDetail: String { Copy.text(.dispositionAmaDetail) }
        public static var bed: String { Copy.text(.dispositionBed) }
        public static var choose: String { Copy.text(.dispositionChoose) }
        public static var current: String { Copy.text(.dispositionCurrent) }
        public static var destination: String { Copy.text(.dispositionDestination) }
        public static var followUp: String { Copy.text(.dispositionFollowUp) }
        public static var instructions: String { Copy.text(.dispositionInstructions) }
        public static var lwbsDetail: String { Copy.text(.dispositionLwbsDetail) }
        public static var reason: String { Copy.text(.dispositionReason) }
        public static var replace: String { Copy.text(.dispositionReplace) }
        public static var save: String { Copy.text(.dispositionSave) }
        public static var service: String { Copy.text(.dispositionService) }
    }

    /// The word for a disposition kind from the device core.
    public static func dispositionTitle(_ kind: String) -> String {
        switch kind {
        case "discharge": text(.dispositionDischarge)
        case "admit": text(.dispositionAdmit)
        case "transfer": text(.dispositionTransfer)
        case "ama": text(.dispositionAMA)
        case "lwbs": text(.dispositionLWBS)
        default: text(.dispositionOther)
        }
    }

    public enum Sign {
        public static func title(_ patient: String) -> String {
            String(format: Copy.text(.signTitle), locale: .current, patient)
        }
        public static func version(_ number: UInt64) -> String { Copy.counted(.signVersion, number) }
        public static var attestation: String { Copy.text(.signAttestation) }
        public static var changed: String { Copy.text(.signChanged) }
        public static var confirm: String { Copy.text(.signConfirm) }
        public static var confirmed: String { Copy.text(.signConfirmed) }
        public static var disposition: String { Copy.text(.signDisposition) }
        public static var locked: String { Copy.text(.signLocked) }
        public static var noResults: String { Copy.text(.signNoResults) }
        public static var queued: String { Copy.text(.signQueued) }
        public static var queuedDetail: String { Copy.text(.signQueuedDetail) }
        public static var results: String { Copy.text(.signResults) }
        public static var signed: String { Copy.text(.signSigned) }
        public static var sources: String { Copy.text(.signSources) }
        public static var unavailable: String { Copy.text(.signUnavailable) }

        /// What a signed note still allows, and what signing locked.
        public static var worksNow: String { Copy.text(.signWorksNow) }
        public static var works: String { Copy.text(.signTagWorks) }
        public static var lockedTag: String { Copy.text(.signTagLocked) }
        public static var read: String { Copy.text(.signFactRead) }
        public static var chart: String { Copy.text(.signFactChart) }
        public static var sections: String { Copy.text(.signFactSections) }
        public static var record: String { Copy.text(.signFactRecord) }
    }

    /// The signed note's text, on its way out of the app. Nothing here claims delivery.
    public enum Export {
        public static func title(_ patient: String) -> String {
            String(format: Copy.text(.exportTitle), locale: .current, patient)
        }
        public static var preparing: String { Copy.text(.exportPreparing) }
        public static var failed: String { Copy.text(.exportFailed) }
        public static var unavailable: String { Copy.text(.exportUnavailable) }
        public static var copied: String { Copy.text(.exportCopied) }
        public static var clipboardTag: String { Copy.text(.exportTagClipboard) }
        public static var notSentTag: String { Copy.text(.exportTagNotSent) }
        /// What copying did, and when iOS clears it.
        public static func clipboard(until time: String) -> String {
            String(format: Copy.text(.exportClipboard), locale: .current, time)
        }
        public static var notSent: String { Copy.text(.exportNotSent) }
    }

    /// Separate documents made by running a saved prompt on a signed note (5.8.4).
    public enum Document {
        public static var title: String { Copy.text(.documentTitle) }
        /// The fixed line above the documents. Each one shows its own review.
        public static var separate: String { Copy.text(.documentSeparate) }
        /// Heads the note's own sections when documents are listed above them.
        public static var note: String { Copy.text(.documentNote) }
        public static func source(prompt: UInt64, note: UInt64) -> String {
            String.localizedStringWithFormat(Copy.text(.documentSource), Int(clamping: prompt), Int(clamping: note))
        }
        /// Done on the server, with the document still to sync.
        public static var arriving: String { Copy.text(.documentArriving) }
        public static var failed: String { Copy.text(.documentFailed) }
        /// Spoken when the document arrives.
        public static var ready: String { Copy.text(.documentReady) }

        // Reading one document (5.8.5).
        public static func readerTitle(_ patient: String) -> String {
            String(format: Copy.text(.documentReaderTitle), locale: .current, patient)
        }
        public static var unchanged: String { Copy.text(.documentUnchanged) }
        public static var unreviewed: String { Copy.text(.documentUnreviewed) }
        public static func reviewed(_ time: String) -> String {
            String(format: Copy.text(.documentReviewed), locale: .current, time)
        }
        public static func copied(_ time: String) -> String {
            String(format: Copy.text(.documentCopied), locale: .current, time)
        }
        public static func shared(_ time: String) -> String {
            String(format: Copy.text(.documentShared), locale: .current, time)
        }
        public static var review: String { Copy.text(.documentReview) }
        /// Why Copy and Share are off.
        public static var reviewFirst: String { Copy.text(.documentReviewFirst) }
        public static var reviewDone: String { Copy.text(.documentReviewDone) }
        public static var copy: String { Copy.text(.documentCopy) }
        public static var copyDone: String { Copy.text(.documentCopyDone) }
        public static func clipboard(until time: String) -> String {
            String(format: Copy.text(.documentClipboard), locale: .current, time)
        }
        public static var outdated: String { Copy.text(.documentOutdated) }
        public static var missing: String { Copy.text(.documentMissing) }

        // The sheet that runs a prompt.
        public static func runTitle(_ patient: String) -> String {
            String(format: Copy.text(.documentRunTitle), locale: .current, patient)
        }
        public static var run: String { Copy.text(.documentRun) }
        public static var effect: String { Copy.text(.documentRunEffect) }
        public static var choose: String { Copy.text(.documentRunChoose) }
        public static var requested: String { Copy.text(.documentRunRequested) }
        public static var unavailable: String { Copy.text(.documentRunUnavailable) }
    }

    public enum Note {
        public static var draft: String { Copy.text(.noteDraft) }
        public static var emptyTitle: String { Copy.text(.noteEmptyTitle) }
        public static var emptyMessage: String { Copy.text(.noteEmptyMessage) }
        public static var emptyRecording: String { Copy.text(.noteEmptyRecording) }
        public static var emptyProcessing: String { Copy.text(.noteEmptyProcessing) }
        public static var emptyLocked: String { Copy.text(.noteEmptyLocked) }
        public static var missingMDM: String { Copy.text(.noteMissingMDM) }
        public static var setDisposition: String { Copy.text(.noteSetDisposition) }
        public static var missingSection: String { Copy.text(.noteMissingSection) }
        /// The MDM request's three steps and what each state means for the clinician (5.7.2).
        public enum Job {
            public static var sent: String { Copy.text(.noteJobSent) }
            /// The first step while the request has not left the phone.
            public static var onPhone: String { Copy.text(.noteJobOnPhone) }
            /// Done on the server, with the draft still to sync.
            public static var arriving: String { Copy.text(.noteJobArriving) }
            public static var generating: String { Copy.text(.noteJobGenerating) }
            public static var ready: String { Copy.text(.noteJobReady) }
            public static var waiting: String { Copy.text(.noteJobWaiting) }
            public static var queued: String { Copy.text(.noteJobQueued) }
            public static var running: String { Copy.text(.noteJobRunning) }
            public static var failed: String { Copy.text(.noteJobFailed) }
            /// Spoken when the draft arrives.
            public static var done: String { Copy.text(.noteJobDone) }
            public static func requested(_ time: String) -> String {
                String(format: Copy.text(.noteJobRequested), locale: .current, time)
            }
        }
        public static var compare: String { Copy.text(.noteCompare) }
        public static func compareTitle(_ patient: String) -> String {
            String(format: Copy.text(.noteCompareTitle), locale: .current, patient)
        }
        public static var current: String { Copy.text(.noteCurrent) }
        public static var keep: String { Copy.text(.noteKeep) }
        public static var newDraft: String { Copy.text(.noteNewDraft) }
        public static var outdated: String { Copy.text(.noteOutdated) }
        public static var unavailable: String { Copy.text(.noteUnavailable) }
        public static var useNew: String { Copy.text(.noteUseNew) }
        public static var stale: String { Copy.text(.noteStale) }
        public static var preserved: String { Copy.text(.notePreserved) }
        public static var checkEdits: String { Copy.text(.noteCheckEdits) }
        public static var review: String { Copy.text(.closeoutReviewNote) }
        public static func edit(_ section: String) -> String {
            String(format: Copy.text(.noteEdit), locale: .current, section)
        }
        public static func editTitle(_ patient: String) -> String {
            String(format: Copy.text(.noteEditTitle), locale: .current, patient)
        }
        public static var editChanged: String { Copy.text(.noteEditChanged) }
        public static var editDiscard: String { Copy.text(.noteEditDiscard) }
        public static var editEmpty: String { Copy.text(.noteEditEmpty) }
        public static var editSave: String { Copy.text(.noteEditSave) }
        public static var editUnchanged: String { Copy.text(.noteEditUnchanged) }
        public static var editSaved: String { Copy.text(.noteEditSaved) }
        public static var edited: String { Copy.text(.noteEdited) }
        public static var scratch: String { Copy.text(.noteScratch) }
        public static var scratchField: String { Copy.text(.noteScratchField) }
        public static var scratchRetry: String { Copy.text(.noteScratchRetry) }
        public static var markReady: String { Copy.text(.noteReviewMark) }
        public static var reviewNeedsMDM: String { Copy.text(.noteReviewNeedsMDM) }
        public static var reviewUnavailable: String { Copy.text(.noteReviewUnavailable) }
        public static func reviewTitle(_ patient: String) -> String {
            String(format: Copy.text(.noteReviewTitle), locale: .current, patient)
        }
        public static func reviewOpen(_ encounter: String) -> String {
            String(format: Copy.text(.noteReviewOpen), locale: .current, encounter)
        }
        public static func reviewTranscript(_ encounter: String) -> String {
            String(format: Copy.text(.noteReviewTranscript), locale: .current, encounter)
        }
    }

    /// A generated note section: its name, its version and the encounters it came from.
    public enum Section {
        public static func title(_ code: String) -> String {
            switch code {
            case "hpi": Copy.text(.sectionHPI)
            case "ros": Copy.text(.sectionROS)
            case "exam": Copy.text(.sectionExam)
            case "results": Copy.text(.sectionResults)
            case "mdm": Copy.text(.sectionMDM)
            case "disposition": Copy.text(.sectionDisposition)
            default: code.capitalized
            }
        }

        public static func version(_ version: UInt64) -> String { Copy.counted(.sectionVersion, version) }

        /// "from encounter 2", "from encounters 1–3" or "from encounters 1 and 3". Nil for none.
        public static func sources(_ numbers: [UInt32]) -> String? {
            let sorted = Set(numbers).sorted()
            guard let first = sorted.first, let last = sorted.last else { return nil }
            if sorted.count == 1 { return Copy.counted(.sectionSourceOne, UInt64(first)) }
            if Int(last - first) == sorted.count - 1 {
                return String.localizedStringWithFormat(Copy.text(.sectionSourceRange), Int(first), Int(last))
            }
            let list = ListFormatter.localizedString(byJoining: sorted.map { $0.formatted() })
            return String.localizedStringWithFormat(Copy.text(.sectionSourceList), list)
        }

        /// For sources whose encounter numbers are not known.
        public static func sources(count: Int) -> String { Copy.counted(.sectionSourceCount, UInt64(count)) }
    }

    public enum Closeout {
        public static var allLocalSigned: String { Copy.text(.closeoutAllLocalSigned) }
        public static var allSigned: String { Copy.text(.closeoutAllSigned) }
        public static var done: String { Copy.text(.closeoutDone) }
        public static var emptyShift: String { Copy.text(.closeoutEmptyShift) }
        public static var endsRecordingShort: String { Copy.text(.closeoutEndsRecordingShort) }
        public static var localCounts: String { Copy.text(.closeoutLocalCounts) }
        public static var noPatients: String { Copy.text(.closeoutNoPatients) }
        public static var noProcessing: String { Copy.text(.closeoutNoProcessing) }
        public static var noteIncomplete: String { Copy.text(.closeoutNoteIncomplete) }
        public static var openRecording: String { Copy.text(.closeoutOpenRecording) }
        public static var outstanding: String { Copy.text(.closeoutOutstanding) }
        public static var processing: String { Copy.text(.closeoutProcessing) }
        public static var reviewNote: String { Copy.text(.closeoutReviewNote) }
        public static var signed: String { Copy.text(.closeoutSigned) }
        public static var title: String { Copy.text(.closeoutTitle) }
        public static var unsigned: String { Copy.text(.closeoutUnsigned) }
        public static var unverifiedCounts: String { Copy.text(.closeoutUnverifiedCounts) }

        public static func endShift(unsigned: Int, compact: Bool = false) -> String {
            unsigned == 0 ? title : Copy.counted(compact ? .closeoutEndCompact : .closeoutEndWithUnsigned, UInt64(unsigned))
        }

        public static func endsRecording(_ patient: String) -> String {
            String(format: Copy.text(.closeoutEndsRecording), locale: .current, patient)
        }
    }

    public enum AddPatient {
        public static var title: String { Copy.text(.addPatientTitle) }
        public static var complaint: String { Copy.text(.addPatientComplaint) }
        public static var room: String { Copy.text(.addPatientRoom) }
        public static var roomExample: String { Copy.text(.addPatientRoomExample) }
        public static var record: String { Copy.text(.addPatientRecord) }
        public static var createOnly: String { Copy.text(.addPatientCreateOnly) }
        public static var missing: String { Copy.text(.addPatientMissing) }
        public static var shortenComplaint: String { Copy.text(.addPatientShortenComplaint) }
        public static var shortenRoom: String { Copy.text(.addPatientShortenRoom) }
        public static var invalidCharacter: String { Copy.text(.addPatientInvalidCharacter) }
        public static var recordHint: String { Copy.text(.addPatientRecordHint) }
        public static var offline: String { Copy.text(.addPatientOffline) }
        public static var saveFailed: String { Copy.text(.addPatientSaveFailed) }
        public static var saved: String { Copy.text(.addPatientSaved) }
    }

    /// The switch sheet. Every line that stops or starts a recording names the patient.
    /// Arguments are roster labels, such as "RM 7" or "Patient 3".
    public enum SwitchPatient {
        private static func named(_ key: Key, _ labels: String...) -> String {
            String(format: Copy.text(key), locale: .current, arguments: labels)
        }

        public static var title: String { Copy.text(.switchTitle) }
        /// The same action beside a chart's title, where the full name doesn't fit.
        public static var short: String { Copy.text(.switchShort) }
        public static var selectOnly: String { Copy.text(.switchSelectOnly) }
        public static var record: String { Copy.text(.switchRecord) }
        public static var recent: String { Copy.text(.switchRecent) }
        public static var others: String { Copy.text(.switchOthers) }

        /// Who is active while nothing is recording.
        public static func idle(active: String?) -> String {
            active.map { named(.switchActiveIdle, $0) } ?? Copy.text(.switchNoneActive)
        }
        public static func stopsTitle(_ live: String) -> String { named(.switchStopsTitle, live) }
        public static var stopsMessage: String { Copy.text(.switchStopsMessage) }
        public static func interruptedTitle(_ patient: String) -> String { named(.switchInterruptedTitle, patient) }
        public static var interruptedMessage: String { Copy.text(.switchInterruptedMessage) }
        public static func open(_ patient: String) -> String { named(.switchOpen, patient) }

        public static var choose: String { Copy.text(.switchChoose) }
        public static func records(_ patient: String, stopping live: String?) -> String {
            live.map { named(.switchStopsAndRecords, $0, patient) } ?? named(.switchRecords, patient)
        }
        public static func consentFirst(_ patient: String) -> String { named(.switchConsent, patient) }
        /// Added to a caption that is about Switch and record: the other button still stops this.
        public static func selectStops(_ live: String) -> String { named(.switchSelectStops, live) }
        public static func locked(_ patient: String) -> String { named(.switchLocked, patient) }
        public static func recover(_ patient: String) -> String { named(.switchRecover, patient) }
        public static func stopping(_ patient: String) -> String { named(.switchStopping, patient) }

        // Short enough to stay pinned above the button at accessibility text sizes.
        public static func pinnedRecords(_ patient: String) -> String { named(.switchPinnedRecords, patient) }
        public static func pinnedConsent(_ patient: String) -> String { named(.switchPinnedConsent, patient) }
        public static func pinnedLocked(_ patient: String) -> String { named(.switchPinnedLocked, patient) }
        public static func pinnedRecover(_ patient: String) -> String { named(.switchPinnedRecover, patient) }
        public static func pinnedStopping(_ patient: String) -> String { named(.switchPinnedStopping, patient) }

        public static var emptyTitle: String { Copy.text(.switchEmptyTitle) }
        public static func emptyMessage(_ patient: String) -> String { named(.switchEmptyMessage, patient) }

        public static var failed: String { Copy.text(.switchFailed) }
        public static func notRecording(_ patient: String) -> String { named(.switchNotRecording, patient) }
        public static func stopped(_ patient: String) -> String { named(.switchStopped, patient) }
        public static func selected(_ patient: String) -> String { named(.switchSelected, patient) }
        public static func recording(_ patient: String) -> String { named(.switchRecording, patient) }
    }

    // MARK: Shared control text

    public enum Common {
        public static var cancel: String { Copy.text(.commonCancel) }
        /// Closes a sheet whose choices are already saved.
        public static var done: String { Copy.text(.commonDone) }
        /// VoiceOver value for a button whose action is running.
        public static var working: String { Copy.text(.commonWorking) }
        public static var tryAgain: String { Copy.text(.commonTryAgain) }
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
