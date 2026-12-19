import Accelerate
import AVFoundation
import AudioToolbox
import Foundation

/// The iPhone recorder that the Rust core drives through `CaptureAdapter` (Phase 5
/// Step 4, G10–G11).
///
/// It converts the input's own format to 16 kHz mono, encodes AAC-LC into `.m4a`
/// chunk files of `chunkDuration` seconds of audio, and hands each finished chunk to
/// the core by renaming it. It follows the five rules in `er_device::audio`:
/// 1. one segment ID per start (Rust supplies it), never reused;
/// 2. positions 0, 1, 2… renamed in that order;
/// 3. a chunk's times are the wall-clock times of its audio;
/// 4. `stop()` returns only after the last chunk is renamed into place;
/// 5. a renamed file is never touched again (the rename refuses to overwrite).
///
/// While a chunk is written its name ends in `.partial`, which the core never
/// uploads. An `.m4a`'s index is written when the file is closed, so a kill mid-chunk
/// leaves only an unplayable `.partial` and loses at most that chunk.
///
/// Threading (G11, G3). Rust calls `available`, `start` and `stop` on its command
/// thread while the command that needs them runs, and the Swift caller of that
/// command is waiting on the device service's queue. So the recorder:
/// - does all its work on its own serial queue at user-initiated QoS, the class of
///   the Rust thread that waits for it, and waits for that queue with a bound;
/// - refuses to be called on the main thread;
/// - never calls into the device service while Rust waits: `chunkReady` and
///   `systemStop` run on the recorder's queue and must only schedule work.
public final class ChunkRecorder: CaptureAdapter, @unchecked Sendable {
    /// The input stopped by itself and the segment's last chunk is renamed. The
    /// core still shows the patient recording until the service pauses it.
    public struct SystemStop: Sendable, Equatable {
        public let patientID: String
        public let segmentID: String
        /// The end of the last audio written to a chunk, or the stop time if none was.
        public let atMs: Int64
        public let reason: InputStop
    }

    /// T16 (2026-12-09): 30-second chunks lose at most 30 s on a kill.
    public static let defaultChunkDuration: TimeInterval = 30
    /// G10/T16: AAC-LC, 16 kHz, mono.
    public static let sampleRate: Double = 16_000

    /// Checked by the device service before every start (G5).
    public let storage: StorageCheck
    private let queue = DispatchQueue(label: "app.ernote.recorder", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Void>()
    private let chunkFrames: AVAudioFramePosition
    private let startTimeout: TimeInterval
    private let stopTimeout: TimeInterval
    private let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: ChunkRecorder.sampleRate, channels: 1, interleaved: false
    )!

    // Guarded by `lock`.
    private let lock = NSLock()
    private var input: AudioInput
    private var generation: UInt64 = 0
    private var pending: [(buffer: AVAudioPCMBuffer, arrivalMs: Int64)] = []
    private var recordingSegment: String?
    private var level: (value: Double, atMs: Int64)?
    private var chunkReady: (@Sendable () -> Void)?
    private var systemStop: (@Sendable (SystemStop) -> Void)?

    // Recorder queue only.
    private var segment: Segment?

    /// - Parameters:
    ///   - startTimeout: how long Rust's thread waits for the input to start. A start
    ///     that finishes later is undone, so the microphone is never left on.
    ///   - stopTimeout: how long Rust's thread waits for the last chunk to be renamed.
    ///   - storage: the free-space floor below which recording doesn't start.
    public init(
        input: AudioInput,
        chunkDuration: TimeInterval = ChunkRecorder.defaultChunkDuration,
        startTimeout: TimeInterval = 10,
        stopTimeout: TimeInterval = 15,
        storage: StorageCheck = StorageCheck()
    ) {
        self.input = input
        chunkFrames = AVAudioFramePosition(max(chunkDuration, 0.1) * Self.sampleRate)
        self.startTimeout = startTimeout
        self.stopTimeout = stopTimeout
        self.storage = storage
        queue.setSpecific(key: queueKey, value: ())
    }

    /// Both run on the recorder's queue and must only schedule work.
    /// - chunkReady: a chunk was renamed; ask the core to collect it.
    /// - systemStop: the input stopped by itself; pause the patient in the core.
    public func setCallbacks(
        chunkReady: (@Sendable () -> Void)?,
        systemStop: (@Sendable (SystemStop) -> Void)?
    ) {
        lock.withLock {
            self.chunkReady = chunkReady
            self.systemStop = systemStop
        }
    }

    public var isRecording: Bool { lock.withLock { recordingSegment != nil } }

    /// A short-lived reading for this segment only. Silence is zero. No recent input is nil.
    /// The UI can sample this without entering the recorder queue or refreshing the core.
    public func inputLevel(for segmentID: String) -> Double? {
        lock.withLock {
            guard recordingSegment == segmentID, let level,
                  (0..<500).contains(Self.nowMs() - level.atMs) else { return nil }
            return level.value
        }
    }

    /// Swap the audio source while nothing is recording (development drills).
    public func replaceInput(_ newInput: AudioInput) throws {
        try lock.withLock {
            guard recordingSegment == nil else { throw FfiError.InvalidState }
            input = newInput
        }
    }

    /// Ask the input for what it needs first, such as microphone permission.
    public func prepare() async -> Bool {
        await lock.withLock { input }.prepare()
    }

    // MARK: CaptureAdapter (Rust's command thread)

    public func available() -> Bool {
        lock.withLock { input }.isAvailable
    }

    public func start(patientId: String, segmentId: String, solo: Bool, directory: String) throws {
        try waitOnQueue(timeout: startTimeout, onTimeout: { [weak self] in
            // Rust has already been told the start failed: undo it once it finishes.
            self?.queue.async { self?.abandonSegment() }
        }) { [self] in
            try beginSegment(patientID: patientId, segmentID: segmentId, directory: directory)
        }
    }

    public func stop() throws {
        try waitOnQueue(timeout: stopTimeout, onTimeout: nil) { [self] in
            _ = try finishSegment()
        }
    }

    // MARK: Recorder queue

    private final class Segment {
        let patientID: String
        let segmentID: String
        let directory: URL
        let converter: AVAudioConverter
        var position: UInt32 = 0
        var file: ExtAudioFileRef?
        var partial: URL?
        var chunkStartMs: Int64 = 0
        var chunkEndMs: Int64 = 0
        var frames: AVAudioFramePosition = 0
        var levelEnergy: Float = 0
        var levelFrames = 0
        var lastLevelMs: Int64?
        /// End of the last renamed chunk: the next one may not start before it.
        var lastEndMs: Int64?
        var failed = false

        init(patientID: String, segmentID: String, directory: URL, converter: AVAudioConverter) {
            self.patientID = patientID
            self.segmentID = segmentID
            self.directory = directory
            self.converter = converter
        }
    }

    private func beginSegment(patientID: String, segmentID: String, directory: String) throws {
        guard segment == nil else { throw FfiError.InvalidState }
        // The core names chunks with the segment ID exactly as it sent it (lowercase).
        guard let id = UUID(uuidString: segmentID), id.uuidString.lowercased() == segmentID else {
            throw FfiError.InvalidInput
        }
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values?.isDirectory == true, values?.isSymbolicLink != true else { throw FfiError.Storage }

        let (source, token) = lock.withLock { () -> (AudioInput, UInt64) in
            generation &+= 1
            pending.removeAll()
            return (input, generation)
        }
        let format: AVAudioFormat
        do {
            format = try source.start(
                deliver: { [weak self] buffer in self?.receive(buffer, token: token) },
                stopped: { [weak self] reason in
                    self?.queue.async { self?.inputStopped(reason, token: token) }
                }
            )
        } catch {
            source.stop()
            throw (error as? FfiError) ?? FfiError.InvalidState
        }
        guard format.sampleRate > 0, format.channelCount > 0,
              let converter = AVAudioConverter(from: format, to: outputFormat) else {
            source.stop()
            throw FfiError.InvalidState
        }
        converter.downmix = true
        segment = Segment(patientID: patientID, segmentID: segmentID, directory: folder, converter: converter)
        lock.withLock { recordingSegment = segmentID }
    }

    /// Any thread: queue the buffer, stamped with its arrival time.
    private func receive(_ buffer: AVAudioPCMBuffer, token: UInt64) {
        let arrival = Self.nowMs()
        let accepted = lock.withLock { () -> Bool in
            guard token == generation else { return false }
            pending.append((buffer, arrival))
            return true
        }
        if accepted { queue.async { [weak self] in self?.drain() } }
    }

    private func drain() {
        let items = lock.withLock { () -> [(buffer: AVAudioPCMBuffer, arrivalMs: Int64)] in
            defer { pending.removeAll() }
            return pending
        }
        guard let segment, !segment.failed else { return }
        for item in items {
            do {
                try write(item.buffer, arrivalMs: item.arrivalMs, to: segment)
            } catch {
                fail(segment)
                return
            }
        }
    }

    private func write(_ buffer: AVAudioPCMBuffer, arrivalMs: Int64, to segment: Segment) throws {
        guard buffer.frameLength > 0, buffer.format.sampleRate > 0 else { return }
        let inputRate = buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * Self.sampleRate / inputRate).rounded(.up)) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            throw FfiError.Internal
        }
        var supplied = false
        var conversionError: NSError?
        let status = segment.converter.convert(to: converted, error: &conversionError) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error else { throw FfiError.Internal }
        guard converted.frameLength > 0 else { return } // the resampler is still priming

        // Rule 3: wall-clock time. The buffer's audio ended when it arrived and
        // began one buffer earlier; a chunk never starts before the previous one ended.
        let durationMs = Int64((Double(buffer.frameLength) / inputRate * 1000).rounded())
        if segment.file == nil {
            try openChunk(segment, startMs: max(arrivalMs - durationMs, segment.lastEndMs ?? 0))
        }
        guard let file = segment.file,
              ExtAudioFileWrite(file, converted.frameLength, converted.audioBufferList) == noErr else {
            throw FfiError.Storage
        }
        segment.frames += AVAudioFramePosition(converted.frameLength)
        measure(converted, arrivalMs: arrivalMs, segment: segment)
        segment.chunkEndMs = max(arrivalMs, segment.chunkStartMs)
        if segment.frames >= chunkFrames { try finishChunk(segment) }
    }

    /// The same mono samples sent to the encoder. Accumulate across short buffers and
    /// publish at most ten times per second, on a -60 to 0 dBFS scale.
    private func measure(_ buffer: AVAudioPCMBuffer, arrivalMs: Int64, segment: Segment) {
        guard let samples = buffer.floatChannelData?[0] else { return }
        var energy: Float = 0
        vDSP_svesq(samples, 1, &energy, vDSP_Length(buffer.frameLength))
        segment.levelEnergy += energy
        segment.levelFrames += Int(buffer.frameLength)
        if let last = segment.lastLevelMs, arrivalMs >= last, arrivalMs - last < 100 { return }
        let power = Double(segment.levelEnergy) / Double(segment.levelFrames)
        let value = power > 0 ? min(1, max(0, 1 + log10(power) / 6)) : 0
        lock.withLock { level = (value, arrivalMs) }
        segment.lastLevelMs = arrivalMs
        segment.levelFrames = 0
        segment.levelEnergy = 0
    }

    private func openChunk(_ segment: Segment, startMs: Int64) throws {
        let url = segment.directory.appendingPathComponent("\(segment.segmentID)_\(segment.position).partial")
        var aac = AudioStreamBasicDescription(
            mSampleRate: Self.sampleRate, mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: AudioFormatFlags(MPEG4ObjectID.AAC_LC.rawValue), mBytesPerPacket: 0,
            mFramesPerPacket: 1024, mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0
        )
        var created: ExtAudioFileRef?
        // The file type is explicit, so the `.partial` name doesn't matter (AVAudioFile
        // would infer the type from the extension).
        guard ExtAudioFileCreateWithURL(
            url as CFURL, kAudioFileM4AType, &aac, nil, AudioFileFlags.eraseFile.rawValue, &created
        ) == noErr, let file = created else {
            throw FfiError.Storage
        }
        // The software encoder keeps working in the background and while another app
        // holds the hardware codec. It must be chosen before the client format is set.
        var codec = kAppleSoftwareAudioCodecManufacturer
        var client = outputFormat.streamDescription.pointee
        guard ExtAudioFileSetProperty(
            file, kExtAudioFileProperty_CodecManufacturer, UInt32(MemoryLayout<UInt32>.size), &codec
        ) == noErr, ExtAudioFileSetProperty(
            file, kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client
        ) == noErr else {
            ExtAudioFileDispose(file)
            try? FileManager.default.removeItem(at: url)
            throw FfiError.Storage
        }
        segment.file = file
        segment.partial = url
        segment.chunkStartMs = startMs
        segment.chunkEndMs = startMs
        segment.frames = 0
    }

    /// Close the chunk (which writes its index), make it durable, then hand it over.
    private func finishChunk(_ segment: Segment) throws {
        guard let file = segment.file, let partial = segment.partial else { return }
        segment.file = nil
        segment.partial = nil
        guard ExtAudioFileDispose(file) == noErr else {
            try? FileManager.default.removeItem(at: partial)
            throw FfiError.Storage
        }
        guard segment.frames > 0 else {
            try? FileManager.default.removeItem(at: partial)
            return
        }
        // Flush before the rename, so a renamed file is never missing its data.
        if let handle = try? FileHandle(forWritingTo: partial) {
            try? handle.synchronize()
            try? handle.close()
        }
        let end = max(segment.chunkEndMs, segment.chunkStartMs)
        let name = "\(segment.segmentID)_\(segment.position)_\(segment.chunkStartMs)_\(end).m4a"
        let destination = segment.directory.appendingPathComponent(name)
        // The hand-off. RENAME_EXCL: never replace a file the core already owns.
        guard renamex_np(partial.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            try? FileManager.default.removeItem(at: partial)
            throw FfiError.Storage
        }
        segment.position += 1
        segment.lastEndMs = end
        let callback = lock.withLock { chunkReady }
        callback?()
    }

    /// Write whatever the resampler still holds into the open chunk.
    private func flushConverter(_ segment: Segment) {
        guard !segment.failed, let file = segment.file,
              let tail = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 4096) else { return }
        var conversionError: NSError?
        _ = segment.converter.convert(to: tail, error: &conversionError) { _, inputStatus in
            inputStatus.pointee = .endOfStream
            return nil
        }
        if tail.frameLength > 0, ExtAudioFileWrite(file, tail.frameLength, tail.audioBufferList) == noErr {
            segment.frames += AVAudioFramePosition(tail.frameLength)
        }
    }

    /// Rule 4: stop the input, write what it delivered, rename the last chunk.
    /// Succeeds when nothing is recording.
    private func finishSegment() throws -> Segment? {
        guard let segment else { return nil }
        lock.withLock { input }.stop()
        drain() // buffers delivered before the input stopped
        lock.withLock {
            generation &+= 1
            pending.removeAll()
            recordingSegment = nil
            level = nil
        }
        self.segment = nil
        if segment.failed { return segment }
        flushConverter(segment)
        try finishChunk(segment)
        return segment
    }

    /// The input stopped by itself: finish the segment, then tell the service.
    private func inputStopped(_ reason: InputStop, token: UInt64) {
        guard lock.withLock({ token == generation }), let current = segment else { return }
        do { _ = try finishSegment() } catch { /* the chunks before this one are kept */ }
        report(SystemStop(
            patientID: current.patientID, segmentID: current.segmentID,
            atMs: current.lastEndMs ?? Self.nowMs(), reason: reason
        ))
    }

    /// A chunk couldn't be written. Keep what was handed over, release the input, and
    /// let the service pause the patient. Nothing more is written to this segment.
    private func fail(_ segment: Segment) {
        segment.failed = true
        if let file = segment.file { ExtAudioFileDispose(file) }
        if let partial = segment.partial { try? FileManager.default.removeItem(at: partial) }
        segment.file = nil
        segment.partial = nil
        lock.withLock { input }.stop()
        lock.withLock {
            generation &+= 1
            pending.removeAll()
            level = nil
        }
        report(SystemStop(
            patientID: segment.patientID, segmentID: segment.segmentID,
            atMs: segment.lastEndMs ?? Self.nowMs(), reason: .failed
        ))
    }

    /// Undo a start that finished after Rust stopped waiting for it.
    private func abandonSegment() {
        guard let segment else { return }
        lock.withLock { input }.stop()
        lock.withLock {
            generation &+= 1
            pending.removeAll()
            recordingSegment = nil
            level = nil
        }
        self.segment = nil
        if let file = segment.file { ExtAudioFileDispose(file) }
        if let partial = segment.partial { try? FileManager.default.removeItem(at: partial) }
    }

    private func report(_ stop: SystemStop) {
        let callback = lock.withLock { systemStop }
        callback?(stop)
    }

    // MARK: Waiting

    /// Run `body` on the recorder's queue and wait for it with a bound. Only typed
    /// `FfiError`s cross back into Rust.
    private func waitOnQueue(
        timeout: TimeInterval, onTimeout: (() -> Void)?, _ body: @escaping () throws -> Void
    ) throws {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            do { try body() } catch { throw (error as? FfiError) ?? FfiError.InvalidState }
            return
        }
        // Rust never calls on the main thread; waiting here could deadlock the UI.
        guard !Thread.isMainThread else { throw FfiError.InvalidState }
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        queue.async {
            do { try body() } catch { outcome.fail(error) }
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else {
            onTimeout?()
            throw FfiError.Busy
        }
        if let error = outcome.error { throw (error as? FfiError) ?? FfiError.InvalidState }
    }

    static func nowMs() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }
}

private final class Outcome: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Error?
    func fail(_ error: Error) { lock.withLock { stored = error } }
    var error: Error? { lock.withLock { stored } }
}
