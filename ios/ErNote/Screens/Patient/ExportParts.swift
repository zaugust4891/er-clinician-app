import ErNoteDesign
import SwiftUI

/// What a copy did: where the text is and until when, and that nothing was delivered.
struct CopyReceipt: View {
    let title: String
    let clipboard: String

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            StatusBanner(.success, title: title)
            FactList([
                Fact(Copy.Export.clipboardTag, symbol: .success, tone: .ok, text: clipboard),
                Fact(Copy.Export.notSentTag, symbol: .caution, tone: .caution, text: Copy.Export.notSent)
            ])
        }
    }
}

/// The system share sheet, without its own Copy: that one would put the text on the shared
/// clipboard with no expiry. `ShareLink` can't leave an activity out.
struct ShareSheet: UIViewControllerRepresentable {
    let text: String
    /// Called when an activity finished. Closing the sheet without one is not a share.
    var onShared: (() -> Void)?

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        sheet.excludedActivityTypes = [.copyToPasteboard]
        if let onShared {
            sheet.completionWithItemsHandler = { _, completed, _, _ in
                if completed { onShared() }
            }
        }
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
