import SwiftUI

/// Four durations and one easing. Motion shows a change of state and nothing else.
public enum Motion {
    public enum Duration: Double, CaseIterable, Sendable {
        /// Press feedback.
        case instant = 0.09
        case fast = 0.14
        case base = 0.2
        case slow = 0.32
    }

    /// One period of the recording pulse, in seconds.
    public static let pulsePeriod: Double = 1.6
    /// One pass of the generating sweep, in seconds.
    public static let sweepPeriod: Double = 2.4

    /// The single helper every animated change goes through.
    /// Returns nil, which means "no animation", when Reduce Motion is on.
    public static func animation(_ duration: Duration, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: duration.rawValue)
    }
}

private struct ReduceMotionOverrideKey: EnvironmentKey {
    static let defaultValue: Bool? = nil
}

public extension EnvironmentValues {
    /// Forces Reduce Motion on or off for a subtree. Previews and the gallery use it;
    /// nil follows the device setting.
    var reduceMotionOverride: Bool? {
        get { self[ReduceMotionOverrideKey.self] }
        set { self[ReduceMotionOverrideKey.self] = newValue }
    }
}

/// Whether motion is reduced here: the override if one is set, otherwise the device setting.
@propertyWrapper
public struct ReducedMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    @Environment(\.reduceMotionOverride) private var override

    public init() {}

    public var wrappedValue: Bool { override ?? system }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    @ReducedMotion private var reduceMotion
    let duration: Motion.Duration
    let value: Value

    func body(content: Content) -> some View {
        content.animation(Motion.animation(duration, reduceMotion: reduceMotion), value: value)
    }
}

public extension View {
    /// Animates changes of `value` with the design easing, or not at all under Reduce Motion.
    func motion<Value: Equatable>(_ duration: Motion.Duration = .base, value: Value) -> some View {
        modifier(MotionModifier(duration: duration, value: value))
    }
}

/// The recording mark: a dot that pulses inside a ring that expands. These are the only two
/// ambient loops in the app and both mean "recording". Under Reduce Motion it is a still dot
/// in a still ring. It carries no label; put the word beside it.
public struct RecordingPulse: View {
    @ReducedMotion private var reduceMotion
    @ScaledMetric(relativeTo: .footnote) private var dot: CGFloat = 10
    private let color: Color

    public init(color: Color = Tone.live.fill) {
        self.color = color
    }

    public var body: some View {
        ZStack {
            if reduceMotion {
                Circle().stroke(color.opacity(0.5), lineWidth: Metrics.Stroke.emphasis)
                Circle().fill(color).frame(width: dot, height: dot)
            } else {
                AnimatedPulse(color: color, dot: dot)
            }
        }
        .frame(width: dot * 2, height: dot * 2)
        .accessibilityHidden(true)
    }
}

private struct AnimatedPulse: View {
    let color: Color
    let dot: CGFloat
    @State private var isAnimating = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(color, lineWidth: Metrics.Stroke.emphasis)
                .scaleEffect(isAnimating ? 1 : 0.5)
                .opacity(isAnimating ? 0 : 0.6)
                .animation(.linear(duration: Motion.pulsePeriod).repeatForever(autoreverses: false), value: isAnimating)
            Circle()
                .fill(color)
                .frame(width: dot, height: dot)
                .opacity(isAnimating ? 0.4 : 1)
                .animation(.easeInOut(duration: Motion.pulsePeriod / 2).repeatForever(autoreverses: true), value: isAnimating)
        }
        .onAppear { isAnimating = true }
    }
}

/// A bar that sweeps while the server is generating. It never shows a made-up percentage.
/// Under Reduce Motion it is a still bar. Put the words ("Generating MDM from 3 encounters")
/// beside it.
public struct GeneratingSweep: View {
    @ReducedMotion private var reduceMotion
    @State private var isAnimating = false

    public init() {}

    public var body: some View {
        GeometryReader { proxy in
            let segment = proxy.size.width * 0.35
            ZStack(alignment: .leading) {
                Rectangle().fill(Palette.Accent.soft)
                Rectangle()
                    .fill(Palette.Accent.fill)
                    .frame(width: segment)
                    .offset(x: offset(width: proxy.size.width, segment: segment))
                    .animation(
                        reduceMotion ? nil : .linear(duration: Motion.sweepPeriod).repeatForever(autoreverses: false),
                        value: isAnimating
                    )
            }
        }
        .frame(height: 4)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .onAppear { isAnimating = true }
        .accessibilityHidden(true)
    }

    private func offset(width: CGFloat, segment: CGFloat) -> CGFloat {
        if reduceMotion { return (width - segment) / 2 }
        return isAnimating ? width : -segment
    }
}
