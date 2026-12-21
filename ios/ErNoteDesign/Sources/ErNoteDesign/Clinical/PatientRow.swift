import SwiftUI

/// Display only. The enclosing link or button decides what opening the row does.
public struct PatientRow: View {
    public enum Variant: Sendable {
        case board, switcher, closeout
    }

    private let room: String
    private let complaint: String
    private let phase: NotePhaseToken
    private let active: Bool
    private let encounters: UInt32
    private let elapsed: TimeInterval?
    private let status: String
    private let symbol: Symbol
    private let tone: Tone
    private let variant: Variant
    private let pipeline: [PipelineStage]
    private let pipelineDetail: String?
    private let chosen: Bool?
    private let actionLabel: String?
    private let resultUpdate: ResultUpdateToken?
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .title) private var roomColumn: CGFloat = 84

    /// - Parameter chosen: nil when the row is not one of several choices. The enclosing button
    ///   adds the selected trait. `active` is the core's patient; `chosen` is only this tap.
    public init(
        room: String, complaint: String, phase: NotePhaseToken, active: Bool,
        encounters: UInt32, elapsed: TimeInterval?, status: String, symbol: Symbol,
        tone: Tone = .neutral, variant: Variant = .board,
        pipeline: [PipelineStage] = [], pipelineDetail: String? = nil, chosen: Bool? = nil,
        actionLabel: String? = nil, resultUpdate: ResultUpdateToken? = nil
    ) {
        self.room = room
        self.complaint = complaint
        self.phase = phase
        self.active = active
        self.encounters = encounters
        self.elapsed = elapsed
        self.status = status
        self.symbol = symbol
        self.tone = tone
        self.variant = variant
        self.pipeline = pipeline
        self.pipelineDetail = pipelineDetail
        self.chosen = chosen
        self.actionLabel = actionLabel
        self.resultUpdate = resultUpdate
    }

    public var body: some View {
        Card(chosen == true ? .selected : active ? .active : .standard, padding: Metrics.Space.md) {
            VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                if variant == .switcher && !size.isAccessibilitySize {
                    HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.md) {
                        // One column for "RM 4" and "RM 12", so the complaints line up.
                        roomBlock.frame(minWidth: roomColumn, alignment: .leading)
                        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                            complaintLine
                            metadata
                            statusLine
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: Metrics.Space.sm) {
                            PhaseBadge(phase, variant: .compact)
                            choiceMark
                        }
                    }
                } else {
                    pair {
                        HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.sm) {
                            roomBlock
                            choiceMark
                        }
                    } trailing: {
                        PhaseBadge(phase)
                    }
                    if variant == .closeout {
                        statusLine
                        complaintLine
                        metadata
                    } else {
                        if let extraUpdate {
                            pair { complaintLine } trailing: { updateBadge(extraUpdate) }
                        } else {
                            complaintLine
                        }
                        pair { metadata } trailing: { statusLine }
                    }
                }
                if !pipeline.isEmpty {
                    PipelineMeter(pipeline)
                    if let pipelineDetail {
                        Text(pipelineDetail).typeRole(.meta).foregroundStyle(Palette.Ink.secondary)
                    }
                }
                if let actionLabel {
                    Label { Text(actionLabel) } icon: { Symbol.disclosure.image }
                        .typeRole(.data)
                        .foregroundStyle(Palette.Accent.text)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spokenLabel))
    }

    /// Keep the same accessibility elements as Dynamic Type changes the layout.
    private func pair<Leading: View, Trailing: View>(
        @ViewBuilder _ leading: () -> Leading, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        RowPair {
            leading()
            trailing()
        }
    }

    /// Keeps its place when the row is not chosen, so choosing never moves the text.
    @ViewBuilder
    private var choiceMark: some View {
        if let chosen {
            Symbol.selected.image
                .font(TypeRole.headline.font)
                .foregroundStyle(Palette.Accent.text)
                .opacity(chosen ? 1 : 0)
        }
    }

    private var roomBlock: some View {
        let layout = variant == .switcher || size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.Space.xs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Metrics.Space.sm))
        return layout {
            Text(verbatim: room)
                .typeRole(.largeData)
                .foregroundStyle(active ? Palette.Accent.text : Palette.Ink.primary)
            if active {
                Text(verbatim: "Active").typeRole(.label).foregroundStyle(Palette.Accent.text)
            }
        }
    }

    private var complaintLine: some View {
        Text(verbatim: complaint)
            .typeRole(variant == .closeout ? .body : .headline)
            .foregroundStyle(Palette.Ink.primary)
    }

    private var metadata: some View {
        Text(verbatim: "\(encounters) enc" + (elapsed.map { " · " + Self.duration($0) } ?? ""))
            .typeRole(.meta)
            .foregroundStyle(Palette.Ink.secondary)
    }

    /// A recording or pipeline warning keeps the status slot. Announce each update only once.
    private var extraUpdate: ResultUpdateToken? {
        resultUpdate?.symbol == symbol ? nil : resultUpdate
    }

    private func updateBadge(_ update: ResultUpdateToken) -> some View {
        RowBadge(update.title, symbol: update.symbol, tone: .caution)
    }

    @ViewBuilder
    private var statusLine: some View {
        if let resultUpdate, resultUpdate.symbol == symbol {
            updateBadge(resultUpdate)
        } else {
            HStack(spacing: Metrics.Space.xs) {
                symbol.image
                Text(verbatim: status)
            }
            .typeRole(variant == .closeout ? .headline : .data)
            .foregroundStyle(tone.text)
        }
    }

    static func duration(_ seconds: TimeInterval, spoken: Bool = false) -> String {
        let minutes = Int(max(0, seconds)) / 60
        guard minutes > 0 else { return spoken ? "Less than a minute" : "<1m" }
        if spoken {
            return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
        }
        if minutes < 60 { return "\(minutes)m" }
        return minutes.isMultiple(of: 60) ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    private var spokenLabel: String {
        let count = encounters == 1 ? "1 encounter" : "\(encounters) encounters"
        return [room, active ? "Active" : nil, complaint, phase.title, status, extraUpdate?.title, count,
                elapsed.map { Self.duration($0, spoken: true) + " elapsed" }, pipelineDetail,
                pipeline.isEmpty ? nil : pipeline.map(\.spokenLabel).joined(separator: ", "), actionLabel]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// Measures the two labels at their natural widths. HStack's equal initial
/// proposals can wrap a status even when the shorter label leaves enough room.
struct RowPair: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frames(proposal.width, subviews).reduce(CGRect.zero) { $0.union($1) }.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ width: CGFloat?, _ views: Subviews) -> [CGRect] {
        let first = views[0].sizeThatFits(.unspecified)
        let second = views[1].sizeThatFits(.unspecified)
        let required = first.width + Metrics.Space.sm + second.width
        let available = width.flatMap { $0.isFinite ? $0 : nil } ?? required
        if required <= available {
            let height = max(first.height, second.height)
            return [
                CGRect(x: 0, y: (height - first.height) / 2, width: first.width, height: first.height),
                CGRect(x: available - second.width, y: (height - second.height) / 2,
                       width: second.width, height: second.height)
            ]
        }
        let proposal = ProposedViewSize(width: available, height: nil)
        let top = views[0].sizeThatFits(proposal)
        let bottom = views[1].sizeThatFits(proposal)
        return [
            CGRect(x: 0, y: 0, width: available, height: top.height),
            CGRect(x: 0, y: top.height + Metrics.Space.xs, width: available, height: bottom.height)
        ]
    }
}
