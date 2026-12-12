import Combine
import Foundation
import ErNoteKit

@MainActor
final class WorkspaceModel: ObservableObject {
    @Published private(set) var snapshot: DeviceSnapshot
    @Published private(set) var commandError: String?
    @Published private(set) var noteErrors: [UUID: String] = [:]
    @Published private var noteDrafts: [UUID: String] = [:]

    @Published private(set) var isWorking = false
    private let service: any DeviceService
    /// The service's recorder, kept only so Debug builds can change its input.
    private let recorder: ChunkRecorder?

    init(service: any DeviceService, recorder: ChunkRecorder? = nil) {
        self.service = service
        self.recorder = recorder
        snapshot = service.snapshot
        service.onChange = { [weak self] in self?.refresh() }
    }

    #if DEBUG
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
            commandError = "This build has no recorder."
            return
        }
        do {
            let input: AudioInput = source == .microphone
                ? MicrophoneInput()
                : try await SyntheticAudioInput.speech(Self.syntheticScript)
            try recorder.replaceInput(input)
            recordingSource = source
            commandError = nil
            snapshot = service.snapshot
        } catch FfiError.InvalidState where recorder.isRecording {
            commandError = "Pause the recording before changing its source."
        } catch {
            commandError = "The synthetic speech couldn't be prepared on this device."
        }
    }
    #endif

    var availability: ServiceAvailability { service.availability }
    var supportsSync: Bool { service.supportsSync }
    func synchronize() async { await perform { try await service.synchronize() } }
    func configureSync(_ configuration: SyncConfigDto, tokens: any AccessTokenSource) {
        service.configureSync(configuration, tokens: tokens)
        objectWillChange.send() // supportsSync is computed, not published
    }
    var supportsRecording: Bool { service.supportsRecording }
    var supportsGeneration: Bool { service.supportsGeneration }

    func startShift() async {
        await perform { try await service.startShift() }
    }

    func createPatient(displayLabel: String, chiefComplaint: String) async {
        await perform {
            _ = try await service.createPatient(
                displayLabel: displayLabel,
                chiefComplaint: chiefComplaint
            )
        }
    }

    func selectPatient(_ id: UUID) async {
        await perform { try await service.selectPatient(id) }
    }

    func setConsent(_ consent: ConsentStatus, for id: UUID) async {
        await perform { try await service.setConsent(consent, for: id) }
    }

    func setCaptureMode(_ mode: CaptureMode, for id: UUID) async {
        await perform { try await service.setCaptureMode(mode, for: id) }
    }

    func startRecording(for id: UUID) async {
        await perform { try await service.startRecording(for: id) }
    }

    func pauseRecording(for id: UUID) async {
        await perform { try await service.pauseRecording(for: id) }
    }

    func recoverRecording(for id: UUID) async {
        await perform { try await service.recoverRecording(for: id) }
    }

    func replaceContext(_ context: [ContextItem], for id: UUID) async {
        await perform { try await service.replaceContext(context, for: id) }
    }

    func savePreference(_ preference: SavedPreference) async {
        await perform { try await service.savePreference(preference) }
    }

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
            noteErrors[id] =
                "This edit could not be saved. Your text is retained here."
        }
    }

    func retryNoteSave(for id: UUID) async {
        guard let text = noteDrafts[id] else { return }
        await updateNote(text, for: id)
    }

    func load() async { await perform { try await service.load() } }
    func endShift() async { await perform { try await service.endShift() } }
    func clearSelection() async { await perform { try await service.clearSelection() } }
    func recordObjective(_ input: ObjectiveInput, for id: UUID) async { await perform { try await service.recordObjective(input, for: id) } }

    func refresh() {
        // Unsaved drafts remain separate from the refreshed service snapshot.
        snapshot = service.snapshot
    }

    #if DEBUG
    func preview(
        _ scenario: FixtureDeviceService.PreviewScenario, for id: UUID
    ) {
        do {
            guard let fixture = service as? FixtureDeviceService else {
                throw DeviceServiceError.unavailable
            }
            try fixture.preview(scenario, for: id)
            snapshot = service.snapshot
        } catch { commandError = "Preview unavailable in local-core mode." }
    }
    #endif

    private func perform(_ command: () async throws -> Void) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await command()
            snapshot = service.snapshot
            commandError = nil
        } catch {
            // Do not expose raw backend errors or patient data in diagnostics.
            switch error {
            case DeviceServiceError.microphoneUnavailable:
                commandError = "Microphone access is off. Turn it on in Settings → Privacy & Security → Microphone, then try again."
            case DeviceServiceError.storageLow:
                commandError = "iPhone storage is almost full, so recording didn't start. Free up space in Settings → General → iPhone Storage, then try again."
            case FfiError.Conflict: commandError = "This item changed. Reopen the editor and review the current version."
            case FfiError.Recovery: commandError = "The local store or an unfinished segment needs recovery before this action."
            case FfiError.Scope: commandError = "This local store belongs to a different account scope."
            case FfiError.Busy: commandError = "The local core or the recorder is busy. Please try again."
            case FfiError.InvalidInput: commandError = "Check the entered fields and try again."
            case FfiError.Storage: commandError = "The local store could not be read or saved."
            default: commandError = "The change could not be completed. Please try again."
            }
        }
    }
}
