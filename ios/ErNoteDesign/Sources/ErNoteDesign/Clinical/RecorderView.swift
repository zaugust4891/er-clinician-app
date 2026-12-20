import SwiftUI

/// Whose audio this is and what the microphone is doing, from the pinned strip to the hero.
///
/// Display only, from plain values. The clock is the time since the segment's start in the
/// caller's snapshot. It is not a counter, so it exists only while the status is `recording`:
/// a recorder that stopped can never show a moving clock.
public struct RecorderView: View {
    public enum Size: Sendable {
        /// The record screen. The patient label is the largest text in the app.
        case hero
        /// The full-width label of the pinned return button.
        case strip
        /// Inline recorder status, within the parent's gutters.
        case row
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
    private let inputLevel: (@Sendable () -> Double?)?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// - Parameters:
    ///   - label: The room label, or the roster fallback such as "Patient 3".
    ///   - complaint: The chief complaint exactly as captured. It is never shortened.
    ///   - encounter: The number of the encounter being recorded, or the last one.
    ///   - now: Freezes the clock, for previews and the gallery. Nil follows the time.
    ///   - inputLevel: Latest normalized input for this segment, nil without fresh samples.
    public init(
        label: String, complaint: String, mode: CaptureModeToken, encounter: UInt32?,
        status: Status, size: Size = .hero, now: Date? = nil, inputLevel: (@Sendable () -> Double?)? = nil
    ) {
        self.label = label
        self.complaint = complaint
        self.mode = mode
        self.encounter = encounter
        self.status = status
        self.size = size
        self.now = now
        self.inputLevel = inputLevel
    }

    public var body: some View {
        switch size {
        case .hero: hero
        case .row: compact
        case .strip:
            HStack(spacing: Metrics.Space.sm) {
                compact
                Symbol.disclosure.image
                    .typeRole(.meta)
                    .foregroundStyle(tone.text)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, Metrics.Space.sm)
            .frame(minHeight: Metrics.Control.minimum)
            .background(tone.soft, ignoresSafeAreaEdges: [])
            .overlay(alignment: .bottom) {
                Rectangle().fill(tone.border).frame(height: Metrics.Stroke.hairline)
            }
            .contentShape(Rectangle())
        }
    }

    private var compact: some View {
        HStack(spacing: Metrics.Space.sm) {
            mark.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.Space.hair) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Metrics.Space.md) {
                        identity
                        Spacer(minLength: 0)
                        measurement
                    }
                    VStack(alignment: .leading, spacing: Metrics.Space.hair) {
                        identity
                        measurement
                    }
                }
                if let reason {
                    Text(reason).typeRole(.meta).foregroundStyle(Palette.Ink.secondary)
                        .lineLimit(size == .strip ? 2 : nil)
                        .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.5 : 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var identity: some View {
        Text(verbatim: isRecording ? Copy.Workspace.recording(label) : "\(title) · \(label)")
            .typeRole(.headline)
            .foregroundStyle(Palette.Ink.primary)
            .lineLimit(size == .strip ? 1 : nil)
            .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.5 : 1)
            .truncationMode(.middle)
    }

    private var measurement: some View {
        // Fit mode and time as one phrase so a large clock can't split “Ambient” in half.
        Group {
            if let since {
                Text("\(Text(verbatim: mode.title).foregroundColor(tone.text))  \(clock(since))")
            } else {
                Text(mode.title).foregroundStyle(tone.text)
            }
        }
        .typeRole(.data)
        .foregroundStyle(Palette.Ink.primary)
        .lineLimit(1)
        .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.5 : 1)
    }

    private var hero: some View {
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

            VStack(alignment: .leading, spacing: Metrics.Space.md) {
                heroStatus
                if isRecording, let inputLevel {
                    LevelMeter(read: inputLevel)
                }
            }
            .padding(Metrics.gutter)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tone.soft, in: RoundedRectangle(cornerRadius: Metrics.Radius.card))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.Radius.card)
                    .strokeBorder(tone.border, lineWidth: isRecording ? Metrics.Stroke.emphasis : Metrics.Stroke.hairline)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heroStatus: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            HStack(spacing: Metrics.Space.sm) {
                mark
                Text(title).typeRole(.label).foregroundStyle(tone.text)
            }
            if let since {
                clock(since).typeRole(.largeData).foregroundStyle(Palette.Ink.primary)
            } else if let reason {
                Text(reason).typeRole(.body).foregroundStyle(Palette.Ink.primary)
            }
            HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
                mode.symbol.image.accessibilityHidden(true)
                Text(verbatim: details)
            }
            .typeRole(.data)
            .foregroundStyle(Palette.Ink.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("recorderStatus")
    }

    /// The system's timer text, counting from the segment's start. The view itself does not
    /// redraw each second. A frozen `now` (previews, the gallery) draws a fixed time instead.
    private func clock(_ since: Date) -> Text {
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

/// Only the meter refreshes. No interpolation or idle animation, even during silence.
private struct LevelMeter: View {
    let read: () -> Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            if let level = read() {
                HStack(spacing: Metrics.Space.md) {
                    Text(Copy.Recorder.inputLevel).typeRole(.meta).foregroundStyle(Tone.live.text)
                    GeometryReader { track in
                        Rectangle().fill(Tone.live.border)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(Tone.live.text).frame(width: track.size.width * level)
                            }
                    }
                    .frame(height: Metrics.Space.sm)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Copy.Recorder.inputLevel)
                .accessibilityValue(level.formatted(.percent.precision(.fractionLength(0))))
                .accessibilityAddTraits([.isStaticText, .updatesFrequently])
                .accessibilityIdentifier("recorderLevel")
            }
        }
    }
}
