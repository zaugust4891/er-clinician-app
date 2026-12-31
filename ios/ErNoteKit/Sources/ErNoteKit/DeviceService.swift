import Foundation

public enum ConsentStatus: String, Sendable {
    case unknown, granted, declined, revoked
}

public enum CaptureMode: String, Sendable {
    case ambient
    case soloDictation
}

/// Recorder presentation is separate from the Rust note phase.
/// `ready`: a recorder exists and nothing is recording for this patient.
/// `interrupted`: the app closed while recording; recovery closes the segment.
/// The cases mirror the core's `RecorderStatus`; there is no Swift-only state.
public enum RecorderStatus: String, Sendable {
    case unavailable, ready, recording, paused, interrupted, pendingStop
}

/// The phone's audio chunks, counts only.
public struct AudioPresentation: Equatable, Sendable {
    public var awaitingUpload: UInt64
    public var awaitingTranscript: UInt64
    public var processed: UInt64
    /// Refused chunks, gaps, leftover temporary files and segments with no audio.
    public var needsAttention: UInt64

    public init(awaitingUpload: UInt64 = 0, awaitingTranscript: UInt64 = 0, processed: UInt64 = 0, needsAttention: UInt64 = 0) {
        self.awaitingUpload = awaitingUpload
        self.awaitingTranscript = awaitingTranscript
        self.processed = processed
        self.needsAttention = needsAttention
    }
    // The words for these counts live in the strings table: ErNoteDesign `Copy.audioSummary`.
}

public enum ServiceAvailability: Sendable {
    case syntheticPreview
    case coreUnavailable
    case localCore
}

public enum ContextCategory: String, CaseIterable, Sendable {
    case history, medication, vital, lab, imaging, treatment, diagnosis
}

public struct ContextItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let category: ContextCategory
    public let text: String
    public let source: String
    public let observedAt: Date?
    public let enteredAt: Date
    public let version: UInt64
    public let needsReview: Bool
    public let isStale: Bool
    /// Explicit source correction. Only the fixture supplies this until Step 7B.
    public let isCorrected: Bool

    public init(
        id: UUID = UUID(), category: ContextCategory, text: String,
        source: String, observedAt: Date?, enteredAt: Date = Date(), version: UInt64 = 0,
        needsReview: Bool = false, isStale: Bool = false, isCorrected: Bool = false
    ) {
        self.id = id
        self.category = category
        self.text = text
        self.source = source
        self.observedAt = observedAt
        self.enteredAt = enteredAt
        self.version = version
        self.needsReview = needsReview
        self.isStale = isStale
        self.isCorrected = isCorrected
    }
}

/// Contract availability, independent of a particular patient's eligibility.
public struct DeviceCapabilities: Equatable, Sendable {
    public var recording = false
    public var sync = false
    public var mdmRequest = false
    public var mdmRefresh = false
    public var derivedDocuments = false
    public var sectionEditing = false
    public var reassignment = false

    public init() {}
}

/// Something that reached the chart after the current MDM draft.
///
/// Which items belong here is the core's decision (Step 7B). Swift never works it out by
/// comparing times: a lab drawn before the draft can still arrive after it. Until Step 7B
/// only the Debug fixture fills the list, and the Rust adapter leaves it empty.
public struct DraftChange: Identifiable, Equatable, Sendable {
    public enum Item: Equatable, Sendable {
        case objective(ObjectiveDto)
        case dataReviewed(String)
        /// An encounter recorded after the draft, such as a re-evaluation, by its ID. Its state
        /// is read from `PatientView.encounters`, so the feed can never show an older copy.
        case encounter(id: String)
    }

    public let id: String
    public let item: Item
    /// When it reached the chart. For display only.
    public let arrivedAt: Date

    public init(id: String, item: Item, arrivedAt: Date) {
        self.id = id
        self.item = item
        self.arrivedAt = arrivedAt
    }
}

/// One request for this visit's MDM and where it is (5.7.2).
///
/// The statuses are the server's job states, plus one the phone adds while the request has not
/// been sent. The Step 7A device command reports it; until then only the Debug fixture does, and
/// the Rust adapter leaves it nil. The server's error text is never carried here: a failure is
/// shown in fixed words.
public struct MdmJob: Equatable, Sendable {
    public enum Status: String, Sendable {
        /// Saved on this phone. It is sent when the connection returns.
        case waitingForConnection = "waiting_for_connection"
        case queued, running, done, failed

        /// Done and failed are final. Anything else blocks a second request.
        public var isTerminal: Bool { self == .done || self == .failed }
    }

    public var status: Status
    public var requestedAt: Date

    public init(_ status: Status, requestedAt: Date) {
        self.status = status
        self.requestedAt = requestedAt
    }
}

/// A document made by running a saved prompt on a signed note (5.8.4). It is never part of the
/// note: it has its own text, and nothing here can change a section or the export.
///
/// The prompt's name and version and the note's version are the ones the request was made with,
/// so a later edit to the prompt never changes what this document says it came from. Only the
/// Debug fixture supplies documents until Step 7B, and the Rust adapter leaves the list empty.
public struct DerivedDocument: Identifiable, Equatable, Sendable {
    /// The same server job states as an MDM request.
    public typealias Status = MdmJob.Status

    /// The last time the text left the app. It says what was done here, never that it was received.
    public struct Export: Equatable, Sendable {
        public enum Kind: Sendable { case copied, shared }
        public let kind: Kind
        public let at: Date

        public init(_ kind: Kind, at: Date) {
            self.kind = kind
            self.at = at
        }
    }

    public let id: UUID
    public let promptID: UUID
    public let promptName: String
    public let promptVersion: UInt64
    public let noteVersion: UInt64
    public let requestedAt: Date
    public var status: Status
    /// Nil until the finished document reaches this phone, which can be after `done`.
    public var text: String?
    /// The document's own review (5.8.5). Signing the note never reviews a document.
    public var reviewedAt: Date?
    public var lastExport: Export?

    public init(
        id: UUID = UUID(), prompt: SavedPreference, noteVersion: UInt64, requestedAt: Date,
        status: Status, text: String? = nil
    ) {
        self.id = id
        promptID = prompt.id
        promptName = prompt.name
        promptVersion = prompt.version
        self.noteVersion = noteVersion
        self.requestedAt = requestedAt
        self.status = status
        self.text = text
    }

    /// The text to read, once the job is done and it has arrived.
    public var finishedText: String? {
        guard status == .done, let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    /// False once the note it was made from was reopened or has another version.
    public func matches(_ patient: PatientView) -> Bool {
        patient.phase == .signed && patient.noteVersion == noteVersion
    }
}

/// A proposed revision, separate from the note until the clinician accepts it.
/// Only the Debug fixture supplies candidates until Step 7B.
public struct MdmCandidate: Identifiable, Equatable, Sendable {
    public enum Decision: Sendable { case useNew, keepCurrent }

    public let id: UUID
    public let replacesVersion: UInt64
    public let draft: NoteSectionDto
    public internal(set) var isStale = false
}

public struct PatientView: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let displayLabel: String
    public let chiefComplaint: String
    /// This visit's own ambient consent. It is never copied from another patient.
    public var consent: ConsentStatus
    /// When this visit's latest consent answer was recorded. Nil until one is.
    public var consentRecordedAt: Date?
    public var captureMode: CaptureMode
    public var recorder: RecorderStatus
    public var context: [ContextItem]
    public var note: String
    public var mdmIsStale: Bool
    /// What arrived after the current MDM draft, newest first, as the core decided it. Empty
    /// when `mdmIsStale` is false, and when the core has not said (see `DraftChange`).
    public var changesSinceDraft: [DraftChange] = []
    /// When a clinician corrects the MDM, the change list still refers to the generated draft.
    public internal(set) var mdmBeforeEdits: NoteSectionDto?
    public var mdmCandidate: MdmCandidate?
    /// Documents made from this note by saved prompts, newest first.
    public var derivedDocuments: [DerivedDocument] = []
    public var phase: ClinicalPhaseDto = .registered
    /// The clinical projection, independent of device, section and scratch revisions.
    public var noteVersion: UInt64 = 0
    public var signatureConfirmed = false
    public var createdAt: Date?
    /// Start of the current recording segment, independent of visit duration.
    public var recordingStartedAt: Date?
    public var lastActivityAt: Date?
    public var encounters: [EncounterDto] = []
    public var encounterCount: UInt32 = 0
    public var sections: [NoteSectionDto] = []
    public var manuallyEditedSections: Set<String> = []
    public var objectiveItems: [ObjectiveDto] = []
    public var dataReviewed: [String] = []
    public var dispositionKind: String?
    public var disposition: String?
    public var dispositionText: String?
    public var mdmRunning = false
    /// The latest MDM request for this visit. Nil when none was made on this phone. `mdmRunning`
    /// is true while it is not terminal.
    public var mdmJob: MdmJob?
    /// The core would accept a start now, in the patient's current mode: selected,
    /// nothing else recording, and for ambient, consent granted.
    public var canRecord: Bool
    /// Why the last recording stopped, as a fixed code (for example `audio_interrupted`).
    public var pauseReason: String?

    public init(
        id: UUID, displayLabel: String, chiefComplaint: String,
        consent: ConsentStatus = .unknown,
        captureMode: CaptureMode = .ambient,
        recorder: RecorderStatus = .unavailable,
        context: [ContextItem] = [], note: String = "",
        mdmIsStale: Bool = false,
        canRecord: Bool = false, pauseReason: String? = nil
    ) {
        self.id = id
        self.displayLabel = displayLabel
        self.chiefComplaint = chiefComplaint
        self.consent = consent
        self.captureMode = captureMode
        self.recorder = recorder
        self.context = context
        self.note = note
        self.mdmIsStale = mdmIsStale
        self.canRecord = canRecord
        self.pauseReason = pauseReason
    }
}

public enum PreferenceKind: String, CaseIterable, Sendable { case template, admissionMessage, dischargeInstructions, custom }

/// The note sections a template can cover, in the note's order. Raw values are the core's codes.
public enum TemplateSection: String, CaseIterable, Sendable { case hpi, ros, exam, mdm, disposition }

/// One version of a section template or a saved prompt.
public struct SavedPreference: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    /// The section a template covers. Nil for a prompt.
    public let section: TemplateSection?
    public let instructions: String
    /// One per section for templates, and one per kind for prompts. The core moves it.
    public let isDefault: Bool
    /// Zero until the first save.
    public let version: UInt64
    public let kind: PreferenceKind
    public let archived: Bool

    public init(
        id: UUID = UUID(), name: String, section: TemplateSection? = nil, instructions: String,
        isDefault: Bool = false, version: UInt64 = 0, kind: PreferenceKind = .template, archived: Bool = false
    ) {
        self.id = id
        self.name = name
        self.section = section
        self.instructions = instructions
        self.isDefault = isDefault
        self.version = version
        self.kind = kind
        self.archived = archived
    }

    /// Whether the two compete for one default. The core decides; the fixture and the editor's
    /// wording follow it.
    public func sharesDefault(with other: SavedPreference) -> Bool {
        kind == other.kind && section == other.section
    }
}

public struct SyncPresentation: Equatable, Sendable {
    public var lastSuccessAt: Date?
    public var retryAt: Date?
    public var status: String
    public var queued: UInt64
    public var awaitingConfirmation: UInt64
    public var conflicts: UInt64
    public init(lastSuccessAt: Date? = nil, retryAt: Date? = nil, status: String = "not_connected",
                queued: UInt64 = 0, awaitingConfirmation: UInt64 = 0, conflicts: UInt64 = 0) {
        self.lastSuccessAt = lastSuccessAt
        self.retryAt = retryAt
        self.status = status; self.queued = queued; self.awaitingConfirmation = awaitingConfirmation; self.conflicts = conflicts
    }
    // The words for each status code live in the strings table: ErNoteDesign `Copy.syncStatus`.
}

/// A change saved on this phone that no longer fits the server's copy of its visit. The core
/// holds it out of the note and out of the queue until the clinician discards it.
///
/// The visit can belong to a shift that has ended, so it carries its own room and complaint.
public struct SyncConflict: Identifiable, Equatable, Sendable {
    /// The held event.
    public let id: UUID
    public let patientID: UUID
    /// Empty when the visit has no room label.
    public let room: String
    public let complaint: String
    /// What the change was, as a fixed code. The words live in ErNoteDesign `Copy.Held`.
    public let kind: String
    /// A chart entry's line as the note would have shown it. Nil for anything else.
    public let summary: String?
    public let occurredAt: Date
    /// Why it no longer fits, as a fixed code.
    public let reason: String
    /// False for a recording: discarding part of one would stop the visit's audio uploading.
    public let canDiscard: Bool

    public init(
        id: UUID, patientID: UUID, room: String, complaint: String, kind: String, summary: String? = nil,
        occurredAt: Date, reason: String, canDiscard: Bool = true
    ) {
        self.id = id
        self.patientID = patientID
        self.room = room
        self.complaint = complaint
        self.kind = kind
        self.summary = summary
        self.occurredAt = occurredAt
        self.reason = reason
        self.canDiscard = canDiscard
    }
}

public struct DeviceSnapshot: Equatable, Sendable {
    public var sync: SyncPresentation
    /// Every held change on this phone: the ones `sync.conflicts` counts.
    public var conflicts: [SyncConflict]
    public var shiftID: UUID?
    public var selectedPatientID: UUID?
    public var patients: [PatientView]
    public var preferences: [SavedPreference]
    public var revision: UInt64
    public var audio: AudioPresentation

    public init(
        sync: SyncPresentation = SyncPresentation(), shiftID: UUID? = nil, selectedPatientID: UUID? = nil,
        patients: [PatientView] = [], preferences: [SavedPreference] = [], revision: UInt64 = 0,
        audio: AudioPresentation = AudioPresentation(), conflicts: [SyncConflict] = []
    ) {
        self.sync = sync
        self.conflicts = conflicts
        self.shiftID = shiftID
        self.selectedPatientID = selectedPatientID
        self.patients = patients
        self.preferences = preferences
        self.revision = revision
        self.audio = audio
    }
}

public enum DeviceServiceError: Error, Equatable {
    case unavailable
    case unknownPatient
    /// Microphone permission was refused, or the phone has no audio input now.
    case microphoneUnavailable
    /// The phone is nearly full, so recording didn't start (`StorageCheck`).
    case storageLow
    /// The held change was already resolved, so there was nothing to discard.
    case changeNotHeld
}

/// SwiftUI consumes views and commands through this boundary.
/// Step 2 supplies a Rust-backed adapter that owns command validation.
@MainActor
public protocol DeviceService: AnyObject {
    var availability: ServiceAvailability { get }
    var capabilities: DeviceCapabilities { get }
    func synchronize() async throws
    /// Sign-in supplies the server-verified membership and a token source.
    func configureSync(_ configuration: SyncConfigDto, tokens: any AccessTokenSource)
    var snapshot: DeviceSnapshot { get }

    var onChange: (() -> Void)? { get set }
    func load() async throws
    func close() async throws
    func recordMedication(_ input: MedicationInput, for id: UUID) async throws
    func recordDiagnosis(_ text: String, icd10Code: String?, primary: Bool, for id: UUID) async throws
    func recordDataReviewed(_ text: String, for id: UUID) async throws
    func setDisposition(_ input: DispositionInput, for id: UUID) async throws
    /// Ask for this visit's MDM. It never selects the visit or touches a recording. The guard is
    /// `WorkspaceActions.generateBlock`; the Step 7A command enforces it again in the core.
    func requestMDM(for id: UUID) async throws
    func resolveMDM(_ decision: MdmCandidate.Decision, candidateID: UUID, for id: UUID) async throws
    func saveSection(_ text: String, replacing original: NoteSectionRevision) async throws
    /// Asks for a separate document from a signed note. The versions are the ones the clinician
    /// saw; a prompt or note that has changed since is refused. It never selects the visit.
    func runPrompt(_ promptID: UUID, version: UInt64, noteVersion: UInt64, for id: UUID) async throws
    /// Marks one finished document as reviewed. The note and its signature are not touched.
    func reviewDocument(_ documentID: UUID, for id: UUID) async throws
    /// Records that a reviewed document's text was copied or shared.
    func recordExport(_ kind: DerivedDocument.Export.Kind, of documentID: UUID, for id: UUID) async throws
    func reviewReady(for id: UUID) async throws
    func sign(for id: UUID, expectedVersion: UInt64) async throws
    func exportNote(for id: UUID) async throws -> String
    /// Drops one held change (`DeviceSnapshot.conflicts`) for good. It is never sent or added
    /// to the note.
    func discardSyncConflict(eventID: UUID, for id: UUID) async throws
    /// Every saved version, oldest first. The last one is current.
    func definitionVersions(for id: UUID) async throws -> [SavedPreference]
    /// Copies the current version under a new name. The copy is never the default.
    func duplicateDefinition(_ id: UUID, name: String) async throws -> UUID
    /// Saves an old version's name and instructions as a new version. The default stays as it is.
    func restoreDefinition(_ id: UUID, version: UInt64, expectedVersion: UInt64) async throws
    func recordObjective(_ input: ObjectiveInput, for id: UUID) async throws
    func endShift() async throws
    func clearSelection() async throws
    func startShift() async throws
    func createPatient(displayLabel: String, chiefComplaint: String) async throws -> UUID
    func selectPatient(_ id: UUID) async throws
    func setConsent(_ consent: ConsentStatus, for id: UUID) async throws
    func setCaptureMode(_ mode: CaptureMode, for id: UUID) async throws
    /// Write only this entry, checking the version the editor opened.
    func saveContext(_ item: ContextItem, for id: UUID) async throws
    func replaceContext(_ context: [ContextItem], for id: UUID) async throws
    /// Device-only scratch text, separate from the note sections and export.
    func updateNote(_ text: String, for id: UUID) async throws
    func savePreference(_ preference: SavedPreference) async throws
    /// Asks for microphone access, prompting once if iOS has not asked yet. The pre-record
    /// check calls this before selecting anyone, so a refusal stops no other recording.
    /// Returns whether the input can record now.
    func prepareMicrophone() async -> Bool
    /// A transient meter for one segment, independent of clinical snapshot updates.
    func levelReader(for segmentID: String) -> (@Sendable () -> Double?)?
    /// Start, or resume, recording the selected patient. Resuming is a new segment.
    func startRecording(for id: UUID) async throws
    func pauseRecording(for id: UUID) async throws
    /// Close a segment the app closed in, at the last chunk the recorder finished.
    func recoverRecording(for id: UUID) async throws
}

@MainActor
public extension DeviceService {
    func saveContext(_ item: ContextItem, for id: UUID) async throws { throw DeviceServiceError.unavailable }
    /// Services without a recorder refuse the start itself, with their own reason.
    func prepareMicrophone() async -> Bool { true }
    func levelReader(for segmentID: String) -> (@Sendable () -> Double?)? { nil }
    func startRecording(for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func pauseRecording(for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func recoverRecording(for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func recordMedication(_ input: MedicationInput, for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func recordDiagnosis(_ text: String, icd10Code: String?, primary: Bool, for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func recordDataReviewed(_ text: String, for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func setDisposition(_ input: DispositionInput, for id: UUID) async throws { throw DeviceServiceError.unavailable }
    /// No fixture text is ever returned as success: without the Step 7A command this refuses.
    func requestMDM(for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func resolveMDM(_ decision: MdmCandidate.Decision, candidateID: UUID, for id: UUID) async throws {
        throw DeviceServiceError.unavailable
    }
    /// Step 7B supplies the durable event, replay and export contract.
    func saveSection(_ text: String, replacing original: NoteSectionRevision) async throws {
        throw DeviceServiceError.unavailable
    }
    /// Step 7B supplies the document job and its storage.
    func runPrompt(_ promptID: UUID, version: UInt64, noteVersion: UInt64, for id: UUID) async throws {
        throw DeviceServiceError.unavailable
    }
    /// Step 7B stores both states with the document.
    func reviewDocument(_ documentID: UUID, for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func recordExport(_ kind: DerivedDocument.Export.Kind, of documentID: UUID, for id: UUID) async throws {
        throw DeviceServiceError.unavailable
    }
    func reviewReady(for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func sign(for id: UUID, expectedVersion: UInt64) async throws { throw DeviceServiceError.unavailable }
    func exportNote(for id: UUID) async throws -> String { throw DeviceServiceError.unavailable }
    func discardSyncConflict(eventID: UUID, for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func definitionVersions(for id: UUID) async throws -> [SavedPreference] { throw DeviceServiceError.unavailable }
    func duplicateDefinition(_ id: UUID, name: String) async throws -> UUID { throw DeviceServiceError.unavailable }
    func restoreDefinition(_ id: UUID, version: UInt64, expectedVersion: UInt64) async throws { throw DeviceServiceError.unavailable }
    var capabilities: DeviceCapabilities { DeviceCapabilities() }
    func synchronize() async throws { throw DeviceServiceError.unavailable }
    /// Services without a local core have nothing to synchronize; sync stays off.
    func configureSync(_ configuration: SyncConfigDto, tokens: any AccessTokenSource) {}
    var onChange: (() -> Void)? { get { nil } set {} }
    func load() async throws {}
    func close() async throws {}
    func recordObjective(_ input: ObjectiveInput, for id: UUID) async throws { throw DeviceServiceError.unavailable }
    func endShift() async throws { throw DeviceServiceError.unavailable }
    func clearSelection() async throws { throw DeviceServiceError.unavailable }
}
