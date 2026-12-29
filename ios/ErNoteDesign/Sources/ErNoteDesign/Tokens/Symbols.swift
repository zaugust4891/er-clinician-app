import SwiftUI

/// One SF Symbol per meaning, in one place. Raw values must be unique, so the compiler
/// refuses a symbol that would stand for two things.
///
/// Every name here exists in SF Symbols 5 (iOS 17, watchOS 10), the deployment floor.
/// A symbol never carries meaning alone: show a word with it, or give it an accessibility label.
public enum Symbol: String, CaseIterable, Sendable {
    // Capture
    case record = "record.circle"
    case pause = "pause.fill"
    case ambient = "person.2.wave.2"
    case soloDictation = "mic"

    // Chart data
    case lab = "flask"
    case imaging = "viewfinder"
    case vital = "waveform.path.ecg"
    case medication = "pills"
    case diagnosis = "cross.case"
    case history = "clock.arrow.circlepath"
    case treatment = "syringe"
    case dataReviewed = "checklist"
    case enteredByHand = "hand.point.up.left"
    case needsReview = "eye"
    case stale = "clock.badge.exclamationmark"
    case newResults = "tray.and.arrow.down"
    case corrected = "pencil.circle"

    // Ambient consent
    case consentGranted = "checkmark.shield"
    case consentDeclined = "xmark.shield"
    case consentRevoked = "shield.slash"
    case consentUnknown = "questionmark.circle"

    // Encounter audio
    case audioGap = "waveform.badge.exclamationmark"
    case noAudio = "mic.slash"
    case otherDevice = "iphone"
    case unassignedAudio = "questionmark.square.dashed"

    // Note phases
    case phaseRegistered = "circle.dashed"
    case phaseEncountering = "waveform"
    case phaseIdle = "hourglass"
    case phaseFinalizing = "doc.text.magnifyingglass"
    case phasePendingSignOff = "signature"
    case phaseSigned = "checkmark.seal"

    // Dispositions
    case disposition = "signpost.right"
    case dispositionDischarge = "house"
    case dispositionAdmit = "bed.double"
    case dispositionTransfer = "arrow.left.arrow.right"
    case dispositionAMA = "hand.raised"
    case dispositionLWBS = "figure.walk.departure"

    // Sync
    case syncUpToDate = "checkmark.icloud"
    case syncInProgress = "arrow.triangle.2.circlepath"
    case syncQueued = "icloud.and.arrow.up"
    case syncOffline = "icloud.slash"
    case syncNeedsAttention = "exclamationmark.icloud"

    // Settings
    case settings = "gearshape"
    case definitions = "text.badge.star"

    // Actions
    case copy = "doc.on.doc"
    case share = "square.and.arrow.up"
    case add = "plus"
    case close = "xmark"
    case edit = "square.and.pencil"

    // Status
    case info = "info.circle"
    case caution = "exclamationmark.triangle"
    case critical = "exclamationmark.octagon"
    case success = "checkmark.circle"
    case locked = "lock"

    // Control parts
    case selected = "checkmark"
    case disclosure = "chevron.right"
    case checkboxOff = "square"
    case checkboxOn = "checkmark.square.fill"
    case fieldError = "exclamationmark.circle"
    case empty = "tray"

    public var image: Image { Image(systemName: rawValue) }
}
