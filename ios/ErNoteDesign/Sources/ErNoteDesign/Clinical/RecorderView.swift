import SwiftUI

/// Whose audio this is and what the microphone is doing. The hero size leads the record
/// screen; the strip and row sizes arrive with the live strip (5.5.6).
///
/// Display only, from plain values. The clock is the time since the segment's start in the
/// caller's snapshot. It is not a counter, so it exists only while the status is `recording`:
/// a recorder that stopped can never show a moving clock.
public struct RecorderView: View {
    public enum Size: Sendable {
        /// The record screen. The patient label is the largest text in the app.
        case hero
    }

    public enum Status: Equatable, Sendable {
        /// The microphone is on. `since` is the segment's start in the snapshot; without one
        /// there is no clock rather than a guessed one.
        case recording(since: Date?)
        /// Pause was asked for and the last part of the audio is still being saved.
        case stopping
        /// The app closed while recording. Recovery closes the segment.
        case interrupted
        /// Nothing is recording. `title` is a word or two ("Paused"); `reason` says why, in the
        /// clinician's words, when the core gave one.
        case stopped(title: String, reason: String?)
    }

    private let label: String
    private let complaint: String
    private let mode: CaptureModeToken
    private let encounter: UInt32?
    private let status: Status
    private let size: Size
    private let now: Date?

    /// - Parameters:
    ///   - label: The room label, or the roster fallback such as "Patient 3".
    ///   - complaint: The chief complaint exactly as captured. It is never shortened.
    ///   - encounter: The number of the encounter being recorded, or the last one.
    ///   - now: Freezes the clock, for previews and the gallery. Nil follows the time.
    public init(
        label: String, complaint: String, mode: CaptureModeToken, encounter: UInt32?,
        status: Status, size: Size = .hero, now: Date? = nil
    ) {
        self.label = label
        self.complaint = complaint
        self.mode = mode
        self.encounter = encounter
        self.status = status
        self.size = size
        self.now = now
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.xl) {
            VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                Text(verbatim: label)
                    .typeRole(.heroData)
                    .foregroundStyle(Palette.Ink.primary)
                Text(verbatim: complaint)
                    .typeRole(.title)
                    .foregroundStyle(Palette.Ink.primary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: Copy.Recorder.spokenFor(label) + ", " + complaint))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("recorderHero")

            VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                HStack(alignment: .center, spacing: Metrics.Space.sm) {
                    mark
                    Text(title)
                        .typeRole(.label)
                        .foregroundStyle(tone.text)
                }
                if let since {
                    clock(since)
                        .typeRole(.largeData)
                        .foregroundStyle(Palette.Ink.primary)
                } else if let reason {
                    Text(reason)
                        .typeRole(.body)
                        .foregroundStyle(Palette.Ink.primary)
                }
                HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
                    mode.symbol.image.accessibilityHidden(true)
                    Text(verbatim: details)
                }
                .typeRole(.data)
                .foregroundStyle(Palette.Ink.secondary)
            }
            .padding(Metrics.gutter)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tone.soft, in: RoundedRectangle(cornerRadius: Metrics.Radius.card))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.Radius.card)
                    .strokeBorder(tone.border, lineWidth: isRecording ? Metrics.Stroke.emphasis : Metrics.Stroke.hairline)
            }
            // One element: "Recording, 4:12, Ambient · Encounter 3". The timer text is read live.
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("recorderStatus")
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The system's timer text, counting from the segment's start. The view itself does not
    /// redraw each second. A frozen `now` (previews, the gallery) draws a fixed time instead.
    @ViewBuilder private func clock(_ since: Date) -> some View {
        if let now {
            Text(verbatim: Self.clock(now.timeIntervalSince(since)))
        } else {
            Text(since, style: .timer)
        }
    }

    // MARK: Status

    private var since: Date? {
        if case let .recording(since) = status { return since }
        return nil
    }

    private var isRecording: Bool {
        if case .recording = status { return true }
        return false
    }

    /// Red only while the microphone is on.
    var tone: Tone {
        switch status {
        case .recording: .live
        case .stopping, .interrupted: .caution
        case .stopped: .neutral
        }
    }

    var title: String {
        switch status {
        case .recording: Copy.encounterStatusTitle(.recording)
        case .stopping: Copy.encounterStatusTitle(.stopping)
        case .interrupted: Copy.encounterStatusTitle(.interrupted)
        case let .stopped(title, _): title
        }
    }

    private var reason: String? {
        switch status {
        case .recording: nil
        case .stopping: Copy.Recorder.stopping
        case .interrupted: Copy.Recorder.interrupted
        case let .stopped(_, reason): reason
        }
    }

    @ViewBuilder private var mark: some View {
        switch status {
        case .recording: RecordingPulse()
        case .stopping, .interrupted: Symbol.caution.image.foregroundStyle(tone.text).typeRole(.label)
        case .stopped: Symbol.pause.image.foregroundStyle(tone.text).typeRole(.label)
        }
    }

    /// "Ambient · Encounter 3".
    private var details: String {
        [mode.title, encounter.map { Copy.Overview.encounter($0) }].compactMap { $0 }.joined(separator: " · ")
    }

    /// "04:12", or "1:04:12" from the first hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let duration = Duration.seconds(Int(max(0, seconds)))
        return seconds < 3_600
            ? duration.formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2)))
            : duration.formatted(.time(pattern: .hourMinuteSecond))
    }
}
