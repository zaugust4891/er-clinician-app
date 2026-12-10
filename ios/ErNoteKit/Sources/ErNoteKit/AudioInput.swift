import AVFoundation

/// Why an input stopped without the recorder asking it to.
public enum InputStop: Sendable, Equatable {
    /// The system took the microphone: a phone call, Siri, another app's session.
    case interrupted
    /// The input device changed, or the audio engine was reconfigured and stopped.
    case routeChanged
    /// The system's media services restarted; every audio object is invalid.
    case mediaServicesReset
    /// The input or the recorder could not continue (for example, a file write failed).
    case failed
}

/// Where `ChunkRecorder`'s audio comes from: the microphone on a phone
/// (`MicrophoneInput`), or a synthetic signal in tests and development drills
/// (`SyntheticAudioInput`).
///
/// `start` and `stop` are called on the recorder's serial queue, never on the main
/// thread. `isAvailable` may be called on any thread, including Rust's command thread.
public protocol AudioInput: AnyObject, Sendable {
    /// Cheap and non-blocking: Rust asks it through the recorder for every view.
    var isAvailable: Bool { get }

    /// Ask for whatever the input needs before recording, such as microphone
    /// permission. Called from the app, never from Rust. Returns whether the input
    /// can record now.
    func prepare() async -> Bool

    /// Begin delivering PCM buffers and return the format they will have.
    ///
    /// - `deliver` may be called on any thread. Each buffer then belongs to the
    ///   recorder: the input must not reuse or modify it.
    /// - `stopped` reports a stop the recorder didn't ask for, once. The recorder
    ///   then calls `stop()` itself.
    func start(
        deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
        stopped: @escaping @Sendable (InputStop) -> Void
    ) throws -> AVAudioFormat

    /// Stop delivering and release the hardware. Safe to call when already stopped.
    func stop()
}
