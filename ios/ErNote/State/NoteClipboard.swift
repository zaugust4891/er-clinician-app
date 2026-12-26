import UIKit
import UniformTypeIdentifiers

/// Puts note text on this phone's clipboard only, for a short time. Universal Clipboard never
/// carries it to the clinician's other devices, and iOS clears it at the expiry.
enum NoteClipboard {
    /// Long enough to be interrupted on the way to the EMR app.
    static let lifetime: TimeInterval = 10 * 60

    static func options(expiring expiry: Date) -> [UIPasteboard.OptionsKey: Any] {
        [.localOnly: true, .expirationDate: expiry]
    }

    /// Copies the text unchanged. Returns when iOS clears it.
    static func copy(_ text: String, to board: UIPasteboard = .general, now: Date = .now) -> Date {
        let expiry = now.addingTimeInterval(lifetime)
        board.setItems([[UTType.utf8PlainText.identifier: text]], options: options(expiring: expiry))
        return expiry
    }
}
