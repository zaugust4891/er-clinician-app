import AVFoundation

/// A synthetic signal delivered at real-time pace, for hosted tests and development
/// drills. It is never the microphone: no audio session, no permission, no patient
/// audio. The recorder stamps chunk times from arrival, so the pace must be real time.
///
/// The default is a 48 kHz stereo tone, so the recorder converts to 16 kHz mono the
/// way it does on a phone. `speech(_:)` renders synthetic speech on the device, for a
/// drill whose audio should come back from the server as words.
public final class SyntheticAudioInput: AudioInput, @unchecked Sendable {
    public enum Signal: Sendable {
        case tone(hertz: Double)
        /// Mono samples, played once, then silence.
        case samples([Float])
    }

    private let format: AVAudioFormat
    private let signal: Signal
    private let tick: TimeInterval
    private let queue = DispatchQueue(label: "app.ernote.synthetic-input", qos: .userInitiated)
    private let lock = NSLock()
    // Guarded by `lock`.
    private var timer: DispatchSourceTimer?
    private var stopped: (@Sendable (InputStop) -> Void)?
    private var available = true
    private var delay: TimeInterval = 0
    private var starts = 0
    private var releases = 0

    /// - Parameter format: deinterleaved 32-bit float, any rate and channel count.
    public init(
        format: AVAudioFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!,
        signal: Signal = .tone(hertz: 440),
        tick: TimeInterval = 0.1
    ) {
        precondition(format.commonFormat == .pcmFormatFloat32 && !format.isInterleaved)
        self.format = format
        self.signal = signal
        self.tick = tick
    }

    public var isAvailable: Bool {
        get { lock.withLock { available } }
        set { lock.withLock { available = newValue } }
    }
    /// Tests only: block `start` this long first, to exercise the recorder's bound.
    public var startDelay: TimeInterval {
        get { lock.withLock { delay } }
        set { lock.withLock { delay = newValue } }
    }
    public var startCount: Int { lock.withLock { starts } }
    /// How many times a running signal was stopped.
    public var releaseCount: Int { lock.withLock { releases } }
    public var isRunning: Bool { lock.withLock { timer != nil } }

    public func prepare() async -> Bool { isAvailable }

    public func start(
        deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
        stopped: @escaping @Sendable (InputStop) -> Void
    ) throws -> AVAudioFormat {
        let wait = startDelay
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        guard isAvailable else { throw FfiError.InvalidState }
        let began = Date()
        let rate = format.sampleRate
        var delivered: AVAudioFramePosition = 0
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + tick, repeating: tick, leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            // Deliver what real time owes, so the audio keeps pace with the clock.
            let due = AVAudioFramePosition(Date().timeIntervalSince(began) * rate) - delivered
            guard due > 0, let buffer = self.render(from: delivered, count: due) else { return }
            delivered += due
            deliver(buffer)
        }
        lock.withLock {
            self.timer = timer
            self.stopped = stopped
            starts += 1
        }
        timer.resume()
        return format
    }

    public func stop() {
        let running = lock.withLock { () -> DispatchSourceTimer? in
            defer {
                timer = nil
                stopped = nil
            }
            return timer
        }
        guard let running else { return }
        // Cancel on the timer's own queue: once this returns, no tick is delivering.
        queue.sync { running.cancel() }
        lock.withLock { releases += 1 }
    }

    /// Stop by itself, as a phone call or a route change would.
    public func simulateStop(_ reason: InputStop) {
        let callback = lock.withLock { () -> (@Sendable (InputStop) -> Void)? in
            defer { stopped = nil }
            return stopped
        }
        callback?(reason)
    }

    private func render(from start: AVAudioFramePosition, count: AVAudioFramePosition) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        for frame in 0..<Int(count) {
            let n = Int(start) + frame
            let value: Float
            switch signal {
            case .tone(let hertz):
                value = Float(0.2 * sin(2 * Double.pi * hertz * Double(n) / format.sampleRate))
            case .samples(let samples):
                value = n < samples.count ? samples[n] : 0
            }
            for channel in 0..<Int(format.channelCount) { channels[channel][frame] = value }
        }
        return buffer
    }

    /// Synthetic speech rendered on this device by `AVSpeechSynthesizer`, then played
    /// at real-time pace and followed by silence. For drills whose chunks should be
    /// transcribed into words. The text must be synthetic, never patient data.
    public static func speech(_ text: String, language: String = "en-US") async throws -> SyntheticAudioInput {
        let synthesizer = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        let collector = SpeechCollector()
        let (rate, samples) = try await withCheckedThrowingContinuation { continuation in
            collector.begin(continuation)
            synthesizer.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                collector.append(pcm)
            }
        }
        withExtendedLifetime(synthesizer) {}
        return SyntheticAudioInput(
            format: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!,
            signal: .samples(samples)
        )
    }
}

/// Collects `AVSpeechSynthesizer.write` output. It ends on the empty buffer the
/// synthesizer sends last, or two seconds after the last buffer, or after a minute.
/// The first buffer may take several seconds while a voice loads, so it waits up
/// to 20 seconds for that one.
private final class SpeechCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(Double, [Float]), Error>?
    private var samples: [Float] = []
    private var rate: Double?
    private var lastBuffer: Date?

    func begin(_ continuation: CheckedContinuation<(Double, [Float]), Error>) {
        lock.withLock { self.continuation = continuation }
        let started = Date()
        func check() {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                let (last, open) = self.lock.withLock { (self.lastBuffer, self.continuation != nil) }
                guard open else { return }
                let elapsed = Date().timeIntervalSince(started)
                let done = last.map { Date().timeIntervalSince($0) > 2 } ?? (elapsed > 20)
                if done || elapsed > 60 { self.finish() } else { check() }
            }
        }
        check()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return finish() }
        var mono = [Float](repeating: 0, count: Int(buffer.frameLength))
        if let floats = buffer.floatChannelData {
            for i in mono.indices { mono[i] = floats[0][i] }
        } else if let ints = buffer.int16ChannelData {
            for i in mono.indices { mono[i] = Float(ints[0][i]) / 32_768 }
        } else {
            return
        }
        lock.withLock {
            rate = rate ?? buffer.format.sampleRate
            samples += mono
            lastBuffer = Date()
        }
    }

    private func finish() {
        let (continuation, rate, samples) = lock.withLock { () -> (CheckedContinuation<(Double, [Float]), Error>?, Double?, [Float]) in
            defer { self.continuation = nil }
            return (self.continuation, self.rate, self.samples)
        }
        guard let continuation else { return }
        if let rate, !samples.isEmpty {
            continuation.resume(returning: (rate, samples))
        } else {
            continuation.resume(throwing: FfiError.InvalidState)
        }
    }
}
