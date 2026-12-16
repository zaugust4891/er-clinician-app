import SwiftUI

/// Discrete milestones. A queued upload has no measurable fraction complete.
public struct PipelineStage: Equatable, Sendable {
    public enum State: String, Sendable {
        case done, active, waiting, failed, blocked

        fileprivate var appearance: (Symbol, Tone) {
            switch self {
            case .done: (.success, .ok)
            case .active: (.syncInProgress, .info)
            case .waiting: (.phaseIdle, .neutral)
            case .failed: (.caution, .caution)
            case .blocked: (.locked, .caution)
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
    @Environment(\.dynamicTypeSize) private var size

    public init(_ stages: [PipelineStage]) {
        self.stages = stages
    }

    public var body: some View {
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
