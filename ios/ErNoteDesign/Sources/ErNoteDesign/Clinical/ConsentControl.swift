#if os(iOS)
import SwiftUI

/// Ambient consent for one visit: the state and when it was recorded, what that allows, and
/// the answers the clinician can record next.
///
/// Consent belongs to one visit and is never carried over from another patient, so the
/// control takes that visit's values and nothing else. It saves nothing itself: the caller
/// records an answer. Tapping the current answer does nothing, so a stray tap never adds a
/// second record.
///
/// Any answer but Granted pauses that patient's own recording, in either mode. The answer
/// says so before the tap.
public struct ConsentControl: View {
    private let consent: ConsentToken
    private let recorded: String
    private let mode: CaptureModeToken
    private let pausesRecording: String?
    private let lockedReason: String?
    private let onAnswer: (ConsentToken) -> Void
    private let onUseSolo: (() -> Void)?

    /// - Parameters:
    ///   - recorded: "Recorded 2:14 PM" or "Not recorded for this visit" (`Copy.Consent.recorded`).
    ///   - mode: The visit's mode. Solo dictation needs no consent, so it changes what is offered.
    ///   - pausesRecording: This patient's room label while their own recording runs.
    ///   - lockedReason: Why no answer can be recorded now. Shown under the answers.
    ///   - onUseSolo: Switches this visit to solo dictation. Nil hides the offer, for example
    ///     while the mode is locked.
    public init(
        consent: ConsentToken,
        recorded: String,
        mode: CaptureModeToken,
        pausesRecording: String? = nil,
        lockedReason: String? = nil,
        onAnswer: @escaping (ConsentToken) -> Void,
        onUseSolo: (() -> Void)? = nil
    ) {
        self.consent = consent
        self.recorded = recorded
        self.mode = mode
        self.pausesRecording = pausesRecording
        self.lockedReason = lockedReason
        self.onAnswer = onAnswer
        self.onUseSolo = onUseSolo
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: Metrics.Space.xs + Metrics.Space.hair) {
            Text(Copy.Consent.label)
                .typeRole(.label)
                .foregroundStyle(Palette.Ink.secondary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                state
                ForEach(consent.answers, id: \.self) { answer in
                    Rectangle()
                        .fill(Palette.Line.hairline)
                        .frame(height: Metrics.Stroke.hairline)
                        .padding(.leading, Metrics.Space.md)
                        .accessibilityHidden(true)
                    answerRow(answer)
                }
            }
            .background(Palette.Surface.card, in: shape)
            .clipShape(shape)
            .overlay { shape.strokeBorder(Palette.Line.border, lineWidth: Metrics.Stroke.hairline) }
            if let lockedReason {
                LockedNote(lockedReason)
            }
        }
    }

    /// The state tag and its time, then what it allows.
    private var state: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            RowPair {
                Badge(consent.title, symbol: consent.symbol, tone: consent.tone)
                Text(recorded)
                    .typeRole(.meta)
                    .foregroundStyle(Palette.Ink.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("consentState")
            Text(Copy.Consent.meaning(consent))
                .typeRole(.body)
                .foregroundStyle(Palette.Ink.primary)
            if consent != .granted {
                if mode == .soloDictation {
                    Text(Copy.Consent.soloSet)
                        .typeRole(.body)
                        .foregroundStyle(Palette.Ink.secondary)
                } else {
                    Text(Copy.Consent.soloOffer)
                        .typeRole(.body)
                        .foregroundStyle(Palette.Ink.secondary)
                    if let onUseSolo {
                        ActionButton(
                            Copy.Action.useSoloDictation, symbol: .soloDictation, kind: .secondary,
                            size: .compact, action: onUseSolo
                        )
                        .accessibilityIdentifier("consentUseSolo")
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(Metrics.Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func answerRow(_ answer: ConsentToken) -> some View {
        let isCurrent = answer == consent
        return ChoiceRow(
            title: Copy.Consent.answer(answer),
            detail: Self.detail(answer, current: consent, pausing: pausesRecording),
            symbol: answer.symbol,
            accessory: .selection(isSelected: isCurrent),
            isGrouped: true
        ) {
            if !isCurrent { onAnswer(answer) }
        }
        .disabled(lockedReason != nil)
        .accessibilityIdentifier("consentAnswer.\(answer.rawValue)")
    }

    /// What the answer means, and, when it would pause this patient's recording, that too.
    static func detail(_ answer: ConsentToken, current: ConsentToken, pausing patient: String?) -> String? {
        let pauses = answer != .granted && answer != current ? patient.map(Copy.Consent.pauses) : nil
        let parts = [Copy.Consent.answerDetail(answer), pauses].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// Why a control is locked, under it: a lock and the reason in words.
public struct LockedNote: View {
    private let reason: String

    public init(_ reason: String) {
        self.reason = reason
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
            Symbol.locked.image.accessibilityHidden(true)
            Text(reason)
        }
        .typeRole(.meta)
        .foregroundStyle(Palette.Ink.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
