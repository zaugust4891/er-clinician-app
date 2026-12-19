import AVFoundation
import Foundation
import XCTest
import ErNoteKit

/// Phase 5 Step 4 (T17, G11): the real `ChunkRecorder`, driven by the Rust core through
/// the bridge, recording a synthetic 48 kHz stereo signal. No microphone and no network:
/// these run on every Simulator. The microphone test runs only where the Simulator has
/// been granted the Mac's microphone (docs/ops/ios-development.md).
final class RecorderTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() {
        directories.forEach { try? FileManager.default.removeItem(at: $0) }
        directories = []
        super.tearDown()
    }

    // MARK: Fixtures

    private struct ChunkFile {
        let url: URL
        let segment: String
        let position: Int
        let startMs: Int64
        let endMs: Int64
    }

    private struct UnexpectedChunkName: Error {
        let name: String
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.append(directory)
        return directory
    }

    private func audioFolder(_ database: URL) -> URL {
        URL(fileURLWithPath: database.path + ".audio", isDirectory: true)
    }

    @MainActor
    private func open(
        _ input: AudioInput, database: URL, chunk: TimeInterval = 0.5, startTimeout: TimeInterval = 10,
        storage: StorageCheck = StorageCheck()
    ) async throws -> (RustDeviceService, ChunkRecorder) {
        let recorder = ChunkRecorder(input: input, chunkDuration: chunk, startTimeout: startTimeout, storage: storage)
        let service = RustDeviceService(databaseURL: database, accountScope: "synthetic-recorder", recorder: recorder)
        try await service.load()
        return (service, recorder)
    }

    /// A shift with one selected patient in the given mode.
    @MainActor
    private func patient(_ service: RustDeviceService, mode: CaptureMode = .soloDictation, label: String = "Room 4") async throws -> UUID {
        if service.snapshot.shiftID == nil { try await service.startShift() }
        let id = try await service.createPatient(displayLabel: label, chiefComplaint: "Synthetic chest pain")
        try await service.selectPatient(id)
        try await service.setCaptureMode(mode, for: id)
        if mode == .ambient { try await service.setConsent(.granted, for: id) }
        return id
    }

    @MainActor
    private func view(_ service: RustDeviceService, _ id: UUID) throws -> PatientView {
        try XCTUnwrap(service.snapshot.patients.first { $0.id == id })
    }

    private func sleep(_ seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Waits for a change the service makes by itself (a system stop).
    @MainActor
    private func waitFor(
        _ service: RustDeviceService, within seconds: TimeInterval = 5, _ condition: (DeviceSnapshot) -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(service.snapshot) {
            guard Date() < deadline else { return XCTFail("Timed out waiting for the service") }
            try await sleep(0.1)
        }
    }

    private func files(in folder: URL, extension suffix: String) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(suffix) }
    }

    /// Finished chunks, `<segment>_<position>_<startMs>_<endMs>.m4a`, in segment then position order.
    private func chunks(in folder: URL) throws -> [ChunkFile] {
        try files(in: folder, extension: ".m4a").map { url in
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_").map(String.init)
            XCTAssertEqual(parts.count, 4, url.lastPathComponent)
            guard parts.count == 4, UUID(uuidString: parts[0]) != nil, parts[0] == parts[0].lowercased(),
                  let position = Int(parts[1]), let start = Int64(parts[2]), let end = Int64(parts[3]) else {
                throw UnexpectedChunkName(name: url.lastPathComponent)
            }
            return ChunkFile(url: url, segment: parts[0], position: position, startMs: start, endMs: end)
        }
        .sorted { ($0.segment, $0.position) < ($1.segment, $1.position) }
    }

    /// One segment's chunks: positions 0, 1, 2…, each starting where the last ended.
    private func assertContiguous(_ segment: [ChunkFile], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(segment.map(\.position), Array(0..<segment.count), file: file, line: line)
        for (previous, next) in zip(segment, segment.dropFirst()) {
            XCTAssertGreaterThanOrEqual(next.startMs, previous.endMs, file: file, line: line)
            XCTAssertLessThanOrEqual(next.startMs - previous.endMs, 250, file: file, line: line)
        }
    }

    /// The file is a playable AAC-LC, 16 kHz, mono `.m4a`. Returns its audio duration.
    @discardableResult
    private func assertChunkFormat(_ chunk: ChunkFile, file: StaticString = #filePath, line: UInt = #line) throws -> TimeInterval {
        let audio = try AVAudioFile(forReading: chunk.url)
        XCTAssertEqual(audio.fileFormat.sampleRate, 16_000, file: file, line: line)
        XCTAssertEqual(audio.fileFormat.channelCount, 1, file: file, line: line)
        XCTAssertEqual((audio.fileFormat.settings[AVFormatIDKey] as? NSNumber)?.uint32Value, kAudioFormatMPEG4AAC,
                       file: file, line: line)
        XCTAssertGreaterThan(audio.length, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(chunk.startMs, chunk.endMs, file: file, line: line)
        let duration = Double(audio.length) / audio.fileFormat.sampleRate
        // Rule 3: the name's wall-clock span matches the audio inside.
        XCTAssertEqual(Double(chunk.endMs - chunk.startMs) / 1000, duration, accuracy: 0.4, file: file, line: line)
        return duration
    }

    // MARK: Recording through the core

    @MainActor
    func testLevelMeasuresOnlyTheCurrentSegmentAndDistinguishesSilence() async throws {
        let database = try makeDirectory().appendingPathComponent("device.sqlite")
        let (service, recorder) = try await open(SyntheticAudioInput(tick: 0.01), database: database)
        let id = try await patient(service)
        try await service.startRecording(for: id)
        let segment = try XCTUnwrap(view(service, id).encounters.last?.id)
        let read = try XCTUnwrap(service.levelReader(for: segment))
        try await waitFor(service) { _ in read() != nil }
        // A 0.2 peak sine has RMS power of -17 dBFS on the meter's -60...0 scale.
        XCTAssertEqual(try XCTUnwrap(read()), 43.0 / 60, accuracy: 0.03)
        XCTAssertNil(recorder.inputLevel(for: UUID().uuidString))
        try await service.pauseRecording(for: id)
        XCTAssertNil(read())

        try recorder.replaceInput(SyntheticAudioInput(signal: .samples([])))
        try await service.startRecording(for: id)
        let next = try XCTUnwrap(view(service, id).encounters.last?.id)
        let silence = try XCTUnwrap(service.levelReader(for: next))
        try await waitFor(service) { _ in silence() != nil }
        XCTAssertEqual(silence(), 0)
        XCTAssertNil(read(), "a previous screen cannot meter the new segment")
        try await service.pauseRecording(for: id)
        XCTAssertNil(silence())
        try await service.close()
    }

    @MainActor
    func testSoloSegmentBecomesContiguousSixteenKilohertzMonoChunks() async throws {
        let database = try makeDirectory().appendingPathComponent("device.sqlite")
        let input = SyntheticAudioInput()
        let (service, recorder) = try await open(input, database: database)
        XCTAssertTrue(service.capabilities.recording)
        let id = try await patient(service)
        XCTAssertEqual(try view(service, id).recorder, .ready)
        XCTAssertTrue(try view(service, id).canRecord)

        try await service.startRecording(for: id)
        XCTAssertEqual(try view(service, id).recorder, .recording)
        XCTAssertTrue(recorder.isRecording)
        try await sleep(2.3)
        try await service.pauseRecording(for: id)

        let patient = try view(service, id)
        XCTAssertEqual(patient.recorder, .paused)
        XCTAssertEqual(patient.pauseReason, "clinician_pause")
        XCTAssertFalse(recorder.isRecording)
        XCTAssertFalse(input.isRunning)
        XCTAssertEqual(input.startCount, 1)
        XCTAssertEqual(input.releaseCount, 1)

        // Rule 4: once the pause returns, the last chunk is renamed and nothing is half-written.
        let folder = audioFolder(database)
        XCTAssertEqual(try files(in: folder, extension: ".partial"), [])
        let all = try chunks(in: folder)
        XCTAssertGreaterThanOrEqual(all.count, 4)
        XCTAssertEqual(Set(all.map(\.segment)).count, 1)
        assertContiguous(all)
        let seconds = try all.reduce(0) { $0 + (try assertChunkFormat($1)) }
        XCTAssertEqual(seconds, 2.3, accuracy: 0.6)
        // The 0.2-amplitude tone (RMS about 0.14 per channel) survives the downmix and encoding.
        let level = try loudness(all[1].url)
        XCTAssertTrue((0.05...0.35).contains(level), "tone level \(level)")

        // The core collected every chunk and found nothing wrong.
        XCTAssertEqual(service.snapshot.audio.awaitingUpload, UInt64(all.count))
        XCTAssertEqual(service.snapshot.audio.needsAttention, 0)
        try await service.close()
    }

    @MainActor
    func testEveryResumeIsANewSegmentAndSwitchingOrRevokingConsentClosesIt() async throws {
        let database = try makeDirectory().appendingPathComponent("device.sqlite")
        let input = SyntheticAudioInput()
        let (service, recorder) = try await open(input, database: database)
        let other = try await patient(service, label: "Hall 3")
        let id = try await patient(service, mode: .ambient)

        try await service.startRecording(for: id)
        let firstStart = try XCTUnwrap(view(service, id).recordingStartedAt)
        try await sleep(0.8)
        try await service.pauseRecording(for: id)
        XCTAssertNil(try view(service, id).recordingStartedAt)
        try await service.startRecording(for: id) // resume: a new segment
        let resumed = try view(service, id)
        XCTAssertGreaterThan(try XCTUnwrap(resumed.recordingStartedAt), firstStart)
        XCTAssertEqual(resumed.encounterCount, 2)
        try await sleep(0.8)
        try await service.selectPatient(other)
        XCTAssertEqual(try view(service, id).recorder, .paused)
        XCTAssertEqual(try view(service, id).pauseReason, "patient_switch")
        XCTAssertNil(try view(service, id).recordingStartedAt)
        XCTAssertFalse(recorder.isRecording)

        try await service.selectPatient(id)
        try await service.startRecording(for: id)
        try await sleep(0.8)
        try await service.setConsent(.revoked, for: id)
        let patient = try view(service, id)
        XCTAssertEqual(patient.recorder, .paused)
        XCTAssertEqual(patient.pauseReason, "consent_changed")
        XCTAssertFalse(patient.canRecord)
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(input.startCount, 3)
        XCTAssertEqual(input.releaseCount, 3)

        let segments = Dictionary(grouping: try chunks(in: audioFolder(database)), by: \.segment)
        XCTAssertEqual(segments.count, 3)
        for segment in segments.values {
            assertContiguous(segment)
            for chunk in segment { try assertChunkFormat(chunk) }
        }
        XCTAssertEqual(service.snapshot.audio.awaitingUpload, UInt64(segments.values.joined().count))
        XCTAssertEqual(service.snapshot.audio.needsAttention, 0)
        try await service.close()
    }

    /// R3: a call (or any stop the recorder didn't ask for) pauses the patient with its
    /// reason and keeps the chunks; the input is never restarted by itself.
    @MainActor
    func testInterruptionPausesThePatientAndNeverRestartsTheInput() async throws {
        let database = try makeDirectory().appendingPathComponent("device.sqlite")
        let input = SyntheticAudioInput()
        let (service, recorder) = try await open(input, database: database)
        let id = try await patient(service)
        try await service.startRecording(for: id)
        try await sleep(1.2)

        let read = try XCTUnwrap(service.levelReader(for: XCTUnwrap(view(service, id).encounters.last?.id)))
        XCTAssertNotNil(read())
        input.simulateStop(.interrupted)
        try await waitFor(service) { $0.patients.first { $0.id == id }?.recorder == .paused }
        XCTAssertEqual(try view(service, id).pauseReason, "audio_interrupted")
        XCTAssertNil(read())
        XCTAssertFalse(recorder.isRecording)
        XCTAssertFalse(input.isRunning)
        try await sleep(1)
        XCTAssertEqual(input.startCount, 1)
        XCTAssertEqual(try view(service, id).recorder, .paused)

        let all = try chunks(in: audioFolder(database))
        XCTAssertGreaterThanOrEqual(all.count, 2)
        assertContiguous(all)
        XCTAssertEqual(try files(in: audioFolder(database), extension: ".partial"), [])
        XCTAssertEqual(service.snapshot.audio.awaitingUpload, UInt64(all.count))
        XCTAssertEqual(service.snapshot.audio.needsAttention, 0)

        // The clinician resumes: a new segment.
        try await service.startRecording(for: id)
        XCTAssertEqual(input.startCount, 2)
        try await sleep(0.7)
        try await service.pauseRecording(for: id)
        XCTAssertEqual(Set(try chunks(in: audioFolder(database)).map(\.segment)).count, 2)
        try await service.close()
    }

    /// Rust's thread waits for the input with a bound; a start that finishes late is
    /// undone, so the input is never left running, and the next start works.
    @MainActor
    func testSlowInputStartIsRefusedAndReleased() async throws {
        let database = try makeDirectory().appendingPathComponent("device.sqlite")
        let input = SyntheticAudioInput()
        input.startDelay = 1.5
        let (service, recorder) = try await open(input, database: database, startTimeout: 0.5)
        let id = try await patient(service)

        do {
            try await service.startRecording(for: id)
            XCTFail("Expected Busy")
        } catch FfiError.Busy {
        } catch {
            XCTFail("Expected Busy, got \(error)")
        }
        XCTAssertEqual(try view(service, id).recorder, .ready)
        try await sleep(2)
        XCTAssertEqual(input.startCount, 1)
        XCTAssertEqual(input.releaseCount, 1)
        XCTAssertFalse(input.isRunning)
        XCTAssertFalse(recorder.isRecording)

        input.startDelay = 0
        try await service.startRecording(for: id)
        try await sleep(0.7)
        try await service.pauseRecording(for: id)
        let all = try chunks(in: audioFolder(database))
        XCTAssertEqual(Set(all.map(\.segment)).count, 1)
        XCTAssertEqual(try files(in: audioFolder(database), extension: ".partial"), [])
        XCTAssertEqual(service.snapshot.audio.needsAttention, 0)
        try await service.close()
    }

    /// D10: ambient needs granted consent and never reaches the input without it;
    /// a declined patient can still be dictated about in solo mode.
    @MainActor
    func testAmbientNeedsConsentAndSoloDoesNot() async throws {
        let database = try makeDirectory().appendingPathComponent("device.sqlite")
        let input = SyntheticAudioInput()
        let (service, _) = try await open(input, database: database)
        try await service.startShift()
        let id = try await service.createPatient(displayLabel: "Room 4", chiefComplaint: "Synthetic chest pain")
        try await service.selectPatient(id)
        try await service.setCaptureMode(.ambient, for: id)
        XCTAssertFalse(try view(service, id).canRecord)
        try await service.setConsent(.declined, for: id)
        XCTAssertFalse(try view(service, id).canRecord)
        do {
            try await service.startRecording(for: id)
            XCTFail("Expected InvalidState")
        } catch FfiError.InvalidState {
        } catch {
            XCTFail("Expected InvalidState, got \(error)")
        }
        XCTAssertEqual(input.startCount, 0)
        XCTAssertEqual(try view(service, id).recorder, .ready)

        try await service.setCaptureMode(.soloDictation, for: id)
        XCTAssertTrue(try view(service, id).canRecord)
        try await service.startRecording(for: id)
        try await sleep(0.7)
        try await service.pauseRecording(for: id)
        XCTAssertEqual(input.startCount, 1)
        XCTAssertFalse(try chunks(in: audioFolder(database)).isEmpty)
        XCTAssertEqual(service.snapshot.audio.needsAttention, 0)
        try await service.close()
    }

    /// The development drill's source: speech rendered on the device, through the real
    /// recorder, comes out as audible audio in the chunks (not silence).
    @MainActor
    func testSyntheticSpeechIsEncodedAsAudibleAudio() async throws {
        let input: SyntheticAudioInput
        do {
            input = try await SyntheticAudioInput.speech("Synthetic dictation. Chest pain for two hours.")
        } catch {
            // No voice on this Simulator is an environment gap, not a recorder failure;
            // the tone tests cover the recorder. The drill keeps this a hard failure.
            throw XCTSkip("This Simulator produced no synthetic speech (\(error)).")
        }
        let database = try makeDirectory().appendingPathComponent("device.sqlite")
        let (service, _) = try await open(input, database: database, chunk: 1)
        let id = try await patient(service)
        try await service.startRecording(for: id)
        try await sleep(2.5)
        try await service.pauseRecording(for: id)
        let all = try chunks(in: audioFolder(database))
        XCTAssertFalse(all.isEmpty)
        assertContiguous(all)
        for chunk in all { try assertChunkFormat(chunk) }
        XCTAssertGreaterThan(try loudness(all[0].url), 0.01)
        XCTAssertEqual(service.snapshot.audio.needsAttention, 0)
        try await service.close()
    }

    /// Root-mean-square level of a decoded chunk (0 is silence).
    private func loudness(_ url: URL) throws -> Float {
        let audio = try AVAudioFile(forReading: url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<count { sum += samples[i] * samples[i] }
        return (sum / Float(count)).squareRoot()
    }

    @MainActor
    func testUnavailableInputKeepsRecordingUnavailable() async throws {
        let database = try makeDirectory().appendingPathComponent("device.sqlite")
        let input = SyntheticAudioInput()
        input.isAvailable = false
        let (service, _) = try await open(input, database: database)
        let id = try await patient(service)
        XCTAssertEqual(try view(service, id).recorder, .unavailable)
        XCTAssertFalse(try view(service, id).canRecord)
        do {
            try await service.startRecording(for: id)
            XCTFail("Expected microphoneUnavailable")
        } catch DeviceServiceError.microphoneUnavailable {
        } catch {
            XCTFail("Expected microphoneUnavailable, got \(error)")
        }
        XCTAssertEqual(input.startCount, 0)
        try await service.close()
    }

    /// G5 (the disk-space reason E174.1): on a nearly full phone recording doesn't
    /// start, the clinician is told why, and the input is never opened.
    @MainActor
    func testRecordingDoesNotStartOnANearlyFullPhone() async throws {
        let database = try makeDirectory().appendingPathComponent("device.sqlite")
        let input = SyntheticAudioInput()
        let full = StorageCheck(minimumFreeBytes: 500_000_000) { _ in 10_000_000 }
        let (service, recorder) = try await open(input, database: database, storage: full)
        let id = try await patient(service)
        do {
            try await service.startRecording(for: id)
            XCTFail("Expected storageLow")
        } catch DeviceServiceError.storageLow {
        } catch {
            XCTFail("Expected storageLow, got \(error)")
        }
        XCTAssertEqual(input.startCount, 0)
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(try view(service, id).recorder, .ready)
        try await service.close()

        // Unknown free space doesn't block recording, and the real figure is readable.
        XCTAssertTrue(StorageCheck(available: { _ in nil }).hasRoom(at: database))
        XCTAssertNotNil(StorageCheck.importantUsageCapacity(database.deletingLastPathComponent()))
    }

    // MARK: The recorder's own contract

    /// Waiting on the main thread could hang the UI, so the recorder refuses it.
    @MainActor
    func testRecorderRefusesTheMainThread() throws {
        XCTAssertTrue(Thread.isMainThread)
        let input = SyntheticAudioInput()
        let recorder = ChunkRecorder(input: input)
        let folder = try makeDirectory()
        XCTAssertThrowsError(try recorder.start(
            patientId: UUID().uuidString.lowercased(), segmentId: UUID().uuidString.lowercased(),
            solo: true, directory: folder.path
        )) { error in
            guard case FfiError.InvalidState = error else { return XCTFail("Expected InvalidState, got \(error)") }
        }
        XCTAssertThrowsError(try recorder.stop())
        XCTAssertEqual(input.startCount, 0)
    }

    func testRecorderRefusesAnUnexpectedSegmentIDOrDirectory() async throws {
        let input = SyntheticAudioInput()
        let recorder = ChunkRecorder(input: input)
        let folder = try makeDirectory()
        let patient = UUID().uuidString.lowercased()
        let upper = await offMain {
            try recorder.start(patientId: patient, segmentId: UUID().uuidString, solo: true, directory: folder.path)
        }
        XCTAssertEqual(upper as? FfiError, .InvalidInput)
        let missing = await offMain {
            try recorder.start(patientId: patient, segmentId: UUID().uuidString.lowercased(), solo: true,
                               directory: folder.appendingPathComponent("missing").path)
        }
        XCTAssertEqual(missing as? FfiError, .Storage)
        XCTAssertEqual(input.startCount, 0)
        // Stopping with nothing recording succeeds.
        let stop = await offMain { try recorder.stop() }
        XCTAssertNil(stop)
    }

    private func offMain(_ body: @escaping @Sendable () throws -> Void) async -> Error? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try body()
                    continuation.resume(returning: nil)
                } catch {
                    continuation.resume(returning: error)
                }
            }
        }
    }

    func testMicrophoneStopReasons() {
        func notification(_ name: Notification.Name, _ info: [AnyHashable: Any]? = nil) -> Notification {
            Notification(name: name, object: nil, userInfo: info)
        }
        let began = notification(AVAudioSession.interruptionNotification,
                                 [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        let ended = notification(AVAudioSession.interruptionNotification,
                                 [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue])
        func route(_ reason: AVAudioSession.RouteChangeReason) -> Notification {
            notification(AVAudioSession.routeChangeNotification, [AVAudioSessionRouteChangeReasonKey: reason.rawValue])
        }
        let reason = MicrophoneInput.stopReason
        XCTAssertEqual(reason(began, "built-in", "built-in"), .interrupted)
        XCTAssertNil(reason(ended, "built-in", "built-in"))
        XCTAssertEqual(reason(notification(AVAudioSession.mediaServicesWereResetNotification), nil, nil), .mediaServicesReset)
        XCTAssertEqual(reason(notification(.AVAudioEngineConfigurationChange), "built-in", "built-in"), .routeChanged)
        // Our own category change at start, and an output-only change, keep recording.
        XCTAssertNil(reason(route(.categoryChange), "headset", "built-in"))
        XCTAssertNil(reason(route(.newDeviceAvailable), "built-in", "built-in"))
        XCTAssertEqual(reason(route(.newDeviceAvailable), "headset", "built-in"), .routeChanged)
        XCTAssertEqual(reason(route(.oldDeviceUnavailable), nil, "headset"), .routeChanged)
        XCTAssertNil(reason(notification(Notification.Name("synthetic.unrelated")), nil, "built-in"))
    }

    // MARK: Device-dependent and debug-only

    /// The real microphone: the phone's, or the Mac's through the Simulator. Skipped
    /// unless permission is already granted, because asking would show a prompt no test
    /// can answer. In the Simulator it also needs `TEST_RUNNER_ER_MIC_TEST=1`. Without
    /// macOS microphone access for Simulator, CoreAudio aborts the whole test host after
    /// 10 s ("Initialize: RPC timeout. Apparently deadlocked"). An iOS grant alone must
    /// not be able to crash the hosted suite.
    @MainActor
    func testMicrophoneRecordsWhenPermissionIsGranted() async throws {
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.environment["ER_MIC_TEST"] == "1" else {
            throw XCTSkip("Set TEST_RUNNER_ER_MIC_TEST=1 after granting macOS and Simulator microphone access (docs/ops/ios-development.md).")
        }
        #endif
        guard AVAudioApplication.shared.recordPermission == .granted,
              AVAudioSession.sharedInstance().isInputAvailable else {
            throw XCTSkip("Grant microphone permission to run this (docs/ops/ios-development.md).")
        }
        let database = try makeDirectory().appendingPathComponent("device.sqlite")
        let (service, recorder) = try await open(MicrophoneInput(), database: database)
        let id = try await patient(service)
        try await service.startRecording(for: id)
        try await sleep(2)
        try await service.pauseRecording(for: id)
        XCTAssertFalse(recorder.isRecording)
        let all = try chunks(in: audioFolder(database))
        XCTAssertFalse(all.isEmpty)
        assertContiguous(all)
        for chunk in all { try assertChunkFormat(chunk) }
        XCTAssertEqual(service.snapshot.audio.awaitingUpload, UInt64(all.count))
        XCTAssertEqual(service.snapshot.audio.needsAttention, 0)
        try await service.close()
    }

    #if DEBUG
    /// A kill mid-chunk, as the store and the audio folder would be left: the copy is
    /// taken while the recorder is writing. Relaunch shows the patient interrupted;
    /// recovery collects every finished chunk and closes the segment at the last one.
    /// The chunk being written is lost and stays visible as an unfinished file.
    @MainActor
    func testKillMidChunkIsRecoveredFromTheFiles() async throws {
        let original = try makeDirectory().appendingPathComponent("device.sqlite")
        let copy = try makeDirectory().appendingPathComponent("device.sqlite")
        let (service, _) = try await open(SyntheticAudioInput(), database: original)
        let id = try await patient(service)
        try await service.startRecording(for: id)
        try await sleep(1.7)

        let source = audioFolder(original)
        let destination = audioFolder(copy)
        try await service.withCoreIdle {
            let manager = FileManager.default
            try manager.copyItem(at: original, to: copy)
            let wal = URL(fileURLWithPath: original.path + "-wal")
            if manager.fileExists(atPath: wal.path) {
                try manager.copyItem(at: wal, to: URL(fileURLWithPath: copy.path + "-wal"))
            }
            // The store first, then the files: every chunk the store knows is in the copy.
            try manager.createDirectory(at: destination, withIntermediateDirectories: false)
            for name in try manager.contentsOfDirectory(atPath: source.path) {
                // A `.partial` renamed during the copy is simply not there, as after a kill.
                try? manager.copyItem(at: source.appendingPathComponent(name), to: destination.appendingPathComponent(name))
            }
        }
        try await service.pauseRecording(for: id)
        try await service.close()

        let partials = try files(in: destination, extension: ".partial").count
        let finished = try chunks(in: destination)
        XCTAssertGreaterThanOrEqual(finished.count, 2)
        assertContiguous(finished)

        let (relaunched, _) = try await open(SyntheticAudioInput(), database: copy)
        XCTAssertEqual(try view(relaunched, id).recorder, .interrupted)
        try await relaunched.recoverRecording(for: id)
        let patient = try view(relaunched, id)
        XCTAssertEqual(patient.recorder, .paused)
        XCTAssertEqual(patient.pauseReason, "reconciled_interruption")
        XCTAssertEqual(relaunched.snapshot.audio.awaitingUpload, UInt64(finished.count))
        // Only the lost chunk's leftover needs attention.
        XCTAssertEqual(relaunched.snapshot.audio.needsAttention, UInt64(partials))
        try await relaunched.close()
    }

    /// T19: a real kill. `scripts/sim-kill-drill.py` runs this in the app process and ends
    /// that process with `xcrun simctl terminate` at a chosen point in a chunk, so
    /// xcodebuild reports the recording runs as crashed. Skipped unless `ER_KILL_DRILL`
    /// is set (`TEST_RUNNER_ER_KILL_DRILL` on the xcodebuild line):
    /// - `start`: a fresh store in Application Support/KillDrill; record until killed.
    /// - `resume`: check and recover the last kill, then record again until killed.
    /// - `recover`: check and recover the last kill, then stop.
    /// `ER_KILL_DRILL_CHUNK` sets the chunk length in seconds (default 30, as shipped).
    @MainActor
    func testKillDrill() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let mode = environment["ER_KILL_DRILL"] else {
            throw XCTSkip("Kill drill only: run scripts/sim-kill-drill.py")
        }
        // A failed check must end the run before recording, or the kill would hide it.
        continueAfterFailure = false
        XCTAssertTrue(["start", "resume", "recover"].contains(mode), "Unknown ER_KILL_DRILL mode \(mode)")
        let chunkLength = TimeInterval(environment["ER_KILL_DRILL_CHUNK"] ?? "") ?? 30
        let manager = FileManager.default
        let directory = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("KillDrill", isDirectory: true)
        if mode == "start", manager.fileExists(atPath: directory.path) {
            try manager.removeItem(at: directory)
        }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let database = directory.appendingPathComponent("device.sqlite")
        let folder = audioFolder(database)
        let (service, _) = try await open(SyntheticAudioInput(), database: database, chunk: chunkLength)

        let id: UUID
        if mode == "start" {
            id = try await patient(service)
        } else {
            let killed = try XCTUnwrap(service.snapshot.patients.first, "No drill patient: run the start mode first")
            id = killed.id
            XCTAssertEqual(killed.recorder, .interrupted)
            // A kill never leaves a renamed file without its index: every finished chunk
            // opens, is AAC-LC 16 kHz mono, and holds as much audio as its name says.
            let finished = try chunks(in: folder)
            XCTAssertFalse(finished.isEmpty)
            for segment in Dictionary(grouping: finished, by: \.segment).values {
                assertContiguous(segment)
            }
            for chunk in finished { try assertChunkFormat(chunk) }
            try await service.recoverRecording(for: id)
            let recovered = try view(service, id)
            XCTAssertEqual(recovered.recorder, .paused)
            XCTAssertEqual(recovered.pauseReason, "reconciled_interruption")
            // Every finished chunk is accepted, none refused as outside its segment, and
            // each kill's unfinished file is counted, never uploaded.
            XCTAssertEqual(service.snapshot.audio.awaitingUpload, UInt64(finished.count))
            XCTAssertEqual(service.snapshot.audio.needsAttention, UInt64(try files(in: folder, extension: ".partial").count))
        }
        guard mode != "recover" else { return try await service.close() }

        try await service.startRecording(for: id)
        XCTAssertEqual(try view(service, id).recorder, .recording)
        // The script watches the audio folder and ends the app at its chosen point.
        try await sleep(600)
        XCTFail("The kill drill expected the app to be terminated while recording")
    }
    #endif
}
