import SwiftUI

/// Discrete milestones. A queued upload has no measurable fraction complete.
public struct PipelineStage: Equatable, Sendable {
    public enum State: String, Sendable {
        case done, active, waiting, failed, blocked, unconfirmed

        fileprivate var appearance: (Symbol, Tone) {
            switch self {
            case .done: (.success, .ok)
            case .active: (.syncInProgress, .info)
            case .waiting: (.phaseIdle, .neutral)
            case .failed: (.caution, .caution)
            case .blocked: (.locked, .caution)
            case .unconfirmed: (.phaseIdle, .neutral)
            }
        }
    }

    public let label: String
    public let state: State

    public init(_ label: String, _ state: State) {
        self.label = label
        self.state = state
    }

    public var spokenLabel: String { "\(label) \(state.rawValue)" }
}

public struct PipelineMeter: View {
    private let stages: [PipelineStage]
    private let showsSteps: Bool
    @Environment(\.dynamicTypeSize) private var size

    public init(_ stages: [PipelineStage], showsSteps: Bool = false) {
        self.stages = stages
        self.showsSteps = showsSteps
    }

    public var body: some View {
        if showsSteps {
            VStack(alignment: .leading, spacing: Metrics.Space.md) {
                ForEach(stages.indices, id: \.self) { index in
                    let stage = stages[index]
                    let (symbol, tone) = stage.state.appearance
                    HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.sm) {
                        symbol.image.foregroundStyle(tone.text).accessibilityHidden(true)
                        RowPair {
                            Text(stage.label).typeRole(.headline).foregroundStyle(Palette.Ink.primary)
                            Text(Copy.Encounter.milestone(stage.state)).typeRole(.meta).foregroundStyle(tone.text)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(stage.label), \(Copy.Encounter.milestone(stage.state))"))
                }
            }
        } else {
            bar
        }
    }

    @ViewBuilder private var bar: some View {
        // Keep the same labels across the Dynamic Type sweep. The symbols
        // and text carry each milestone when the bar gives way to a list.
        let stacked = size >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.Space.xs))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Metrics.Space.sm))
        layout {
            ForEach(stages.indices, id: \.self) { index in
                let stage = stages[index]
                let (symbol, tone) = stage.state.appearance
                VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                    if !stacked {
                        Rectangle()
                            .fill(stage.state == .waiting ? Palette.Line.strong : tone.text)
                            .frame(height: Metrics.Space.xs)
                    }
                    HStack(spacing: Metrics.Space.xs) {
                        symbol.image
                        Text(stage.label)
                    }
                    .typeRole(.meta)
                    .foregroundStyle(tone.text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(stages.map(\.spokenLabel).joined(separator: ", ")))
    }
}
