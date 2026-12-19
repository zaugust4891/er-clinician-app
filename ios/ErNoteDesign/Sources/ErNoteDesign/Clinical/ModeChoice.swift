#if os(iOS)
import SwiftUI

/// Ambient or solo dictation for one visit, with what solo means.
///
/// The core fixes a recording's mode until it stops, so the caller passes a reason while the
/// choice is locked. The choice then keeps showing the current mode and says why it can't
/// change.
public struct ModeChoice: View {
    @Binding private var selection: CaptureModeToken
    private let lockedReason: String?

    public init(selection: Binding<CaptureModeToken>, lockedReason: String? = nil) {
        _selection = selection
        self.lockedReason = lockedReason
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            SegmentedChoice(
                Copy.Mode.label,
                options: CaptureModeToken.allCases.map { .init($0, title: $0.title) },
                selection: $selection
            )
            .disabled(lockedReason != nil)
            Text(Copy.Mode.soloMeaning)
                .typeRole(.meta)
                .foregroundStyle(Palette.Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let lockedReason {
                LockedNote(lockedReason)
            }
        }
    }
}
#endif
