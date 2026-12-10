import AVFoundation

/// The phone's microphone, through `AVAudioEngine`. It owns the audio session while
/// recording: `.record` category, activated on start and released on stop.
///
/// Any stop the recorder didn't ask for (an interruption such as a call, a change of
/// input device, an engine reconfiguration, a media-services reset) ends the segment.
/// The recorder never restarts the microphone by itself (R3): the clinician resumes,
/// and that starts a new segment.
public final class MicrophoneInput: AudioInput, @unchecked Sendable {
    private let lock = NSLock()
    // Guarded by `lock`.
    private var cachedAvailable = false
    private var engine: AVAudioEngine?
    private var observers: [NSObjectProtocol] = []
    private var stopped: (@Sendable (InputStop) -> Void)?
    private var inputPortUID: String?
    private var availabilityObserver: NSObjectProtocol?

    public init() {
        refreshAvailability()
        availabilityObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.refreshAvailability() }
    }

    deinit {
        if let availabilityObserver { NotificationCenter.default.removeObserver(availabilityObserver) }
        stop()
    }

    /// Permission not refused and an input route exists. Cached: Rust asks for
    /// every view, and permission changes in Settings relaunch the app.
    public var isAvailable: Bool { lock.withLock { cachedAvailable } }

    public func prepare() async -> Bool {
        if AVAudioApplication.shared.recordPermission == .undetermined {
            _ = await AVAudioApplication.requestRecordPermission()
        }
        refreshAvailability()
        return AVAudioApplication.shared.recordPermission == .granted && isAvailable
    }

    private func refreshAvailability() {
        let available = AVAudioApplication.shared.recordPermission != .denied
            && AVAudioSession.sharedInstance().isInputAvailable
        lock.withLock { cachedAvailable = available }
    }

    public func start(
        deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
        stopped: @escaping @Sendable (InputStop) -> Void
    ) throws -> AVAudioFormat {
        // Asking here would show the prompt from Rust's thread: `prepare` asks first.
        guard AVAudioApplication.shared.recordPermission == .granted else { throw FfiError.InvalidState }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            throw FfiError.InvalidState
        }
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        // A 0 Hz or 0-channel format (no input, or no permission on a Simulator) would
        // make installTap raise an Objective-C exception Swift can't catch.
        guard format.sampleRate > 0, format.channelCount > 0 else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw FfiError.InvalidState
        }
        node.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            // The engine may reuse its buffer; the recorder keeps its own copy.
            if let copy = buffer.deepCopy() { deliver(copy) }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            node.removeTap(onBus: 0)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw FfiError.InvalidState
        }
        let port = session.currentRoute.inputs.first?.uid
        lock.withLock {
            self.engine = engine
            self.stopped = stopped
            self.inputPortUID = port
        }
        observe(engine)
        return format
    }

    public func stop() {
        let (engine, observers) = lock.withLock { () -> (AVAudioEngine?, [NSObjectProtocol]) in
            defer {
                self.engine = nil
                self.observers = []
                self.stopped = nil
            }
            return (self.engine, self.observers)
        }
        observers.forEach(NotificationCenter.default.removeObserver)
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func observe(_ engine: AVAudioEngine) {
        let center = NotificationCenter.default
        let names: [(Notification.Name, AnyObject?)] = [
            (AVAudioSession.interruptionNotification, nil),
            (AVAudioSession.routeChangeNotification, nil),
            (AVAudioSession.mediaServicesWereResetNotification, nil),
            (.AVAudioEngineConfigurationChange, engine),
        ]
        let tokens = names.map { name, object in
            center.addObserver(forName: name, object: object, queue: nil) { [weak self] notification in
                self?.handle(notification)
            }
        }
        lock.withLock { observers = tokens }
    }

    private func handle(_ notification: Notification) {
        let current = AVAudioSession.sharedInstance().currentRoute.inputs.first?.uid
        let (recorded, callback) = lock.withLock { (inputPortUID, stopped) }
        guard let callback,
              let reason = Self.stopReason(for: notification, currentInput: current, recordedInput: recorded)
        else { return }
        // Report once; the recorder then calls stop().
        lock.withLock { stopped = nil }
        callback(reason)
    }

    /// Which notifications end a segment. Pure, so it is tested without hardware.
    public static func stopReason(for notification: Notification, currentInput: String?, recordedInput: String?) -> InputStop? {
        switch notification.name {
        case AVAudioSession.interruptionNotification:
            let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            // Only the start of an interruption matters: the end never resumes recording.
            return raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began ? .interrupted : nil
        case AVAudioSession.mediaServicesWereResetNotification:
            return .mediaServicesReset
        case .AVAudioEngineConfigurationChange:
            // The engine has stopped itself; its input format may have changed.
            return .routeChanged
        case AVAudioSession.routeChangeNotification:
            // Our own category change at start posts one too. An output change
            // (AirPods connecting for playback) keeps the same input.
            let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            if raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:)) == .categoryChange { return nil }
            return currentInput == recordedInput ? nil : .routeChanged
        default:
            return nil
        }
    }
}

extension AVAudioPCMBuffer {
    /// A buffer of the same format holding a copy of this one's frames.
    func deepCopy() -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameLength) else { return nil }
        copy.frameLength = frameLength
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: audioBufferList))
        let destination = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (from, to) in zip(source, destination) {
            guard let input = from.mData, let output = to.mData else { return nil }
            memcpy(output, input, Int(min(from.mDataByteSize, to.mDataByteSize)))
        }
        return copy
    }
}
