import SwiftUI

/// Who this chart belongs to: the header of the workspace and the record screen.
///
/// Display only. The caller supplies the elapsed time, so the banner never runs a clock of
/// its own. Recording is a separate signal and belongs to the live strip.
public struct PatientBanner: View {
    private let room: String
    private let complaint: String
    private let phase: NotePhaseToken
    private let consent: ConsentToken
    private let elapsed: TimeInterval?

    /// - Parameters:
    ///   - room: The room label, or the roster fallback such as "Patient 3".
    ///   - complaint: The chief complaint exactly as captured. It is never shortened.
    ///   - elapsed: Time since the visit was added, or nil when that is not known.
    public init(
        room: String, complaint: String, phase: NotePhaseToken,
        consent: ConsentToken, elapsed: TimeInterval?
    ) {
        self.room = room
        self.complaint = complaint
        self.phase = phase
        self.consent = consent
        self.elapsed = elapsed
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            RowPair {
                Text(verbatim: room)
                    .typeRole(.largeData)
                    .foregroundStyle(Palette.Ink.primary)
                PhaseBadge(phase)
            }
            Text(verbatim: complaint)
                .typeRole(.title)
                .foregroundStyle(Palette.Ink.primary)
            RowPair {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.xs) {
                    consent.symbol.image
                    Text(verbatim: consent.title)
                }
                .typeRole(.data)
                .foregroundStyle(consent.tone.text)
                // RowPair places two views, so an unknown time leaves an empty one.
                Text(verbatim: elapsed.map { Copy.elapsed(PatientRow.duration($0)) } ?? "")
                    .typeRole(.meta)
                    .foregroundStyle(Palette.Ink.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(Metrics.gutter)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.Surface.raised)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Palette.Line.hairline).frame(height: Metrics.Stroke.hairline)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spokenLabel))
        .accessibilityAddTraits(.isHeader)
    }

    var spokenLabel: String {
        [room, complaint, phase.title, consent.title,
         elapsed.map { Copy.elapsed(PatientRow.duration($0, spoken: true)) }]
            .compactMap { $0 }.joined(separator: ", ")
    }
}
