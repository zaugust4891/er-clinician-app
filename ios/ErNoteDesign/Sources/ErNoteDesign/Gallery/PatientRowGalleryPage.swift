#if DEBUG && os(iOS)
import SwiftUI

struct PatientRowGalleryPage: View {
    var body: some View {
        ScreenScaffold(title: "Synthetic patient rows") {
            GallerySection("Board") {
                PatientRow(room: "RM 7", complaint: "Chest pressure", phase: .encountering,
                           active: true, encounters: 2, elapsed: 5160,
                           status: "Recording 04:12", symbol: .record, tone: .live)
                PatientRow(room: "Hall 2", complaint: "Left ankle injury", phase: .idle,
                           active: false, encounters: 1, elapsed: 1080,
                           status: "2 chunks waiting to upload", symbol: .syncQueued, tone: .info)
            }
            GallerySection("Switcher") {
                PatientRow(room: "RM 4", complaint: "Abdominal pain", phase: .idle,
                           active: true, encounters: 3, elapsed: 4500,
                           status: "MDM running", symbol: .phaseIdle, tone: .info, variant: .switcher)
                PatientRow(room: "RM 8", complaint: "Left hand numbness after a fall", phase: .registered,
                           active: false, encounters: 0, elapsed: 30,
                           status: "No encounters yet", symbol: .phaseRegistered, variant: .switcher)
            }
            GallerySection("Switcher, choosing") {
                PatientRow(room: "RM 12", complaint: "Shortness of breath", phase: .finalizing,
                           active: false, encounters: 4, elapsed: 7320,
                           status: "Draft awaiting review", symbol: .phaseFinalizing, tone: .info,
                           variant: .switcher, chosen: true)
                PatientRow(room: "RM 3", complaint: "Headache", phase: .pendingSignOff,
                           active: false, encounters: 2, elapsed: 2880,
                           status: "Ready to sign", symbol: .phasePendingSignOff, tone: .caution,
                           variant: .switcher, chosen: false)
            }
            GallerySection("Closeout") {
                PatientRow(room: "RM 12", complaint: "Shortness of breath", phase: .finalizing,
                           active: false, encounters: 4, elapsed: 7320,
                           status: "Draft awaiting review", symbol: .phaseFinalizing, tone: .info, variant: .closeout)
                PatientRow(room: "RM 3", complaint: "Headache", phase: .pendingSignOff,
                           active: false, encounters: 2, elapsed: 2880,
                           status: "Ready to sign", symbol: .phasePendingSignOff, tone: .caution, variant: .closeout)
                PatientRow(room: "Hall 5", complaint: "Cough", phase: .signed,
                           active: false, encounters: 2, elapsed: 5400,
                           status: "Note locked", symbol: .locked, tone: .ok, variant: .closeout)
            }
        }
    }
}

#Preview("Patient rows") {
    NavigationStack { PatientRowGalleryPage() }.designRoot()
}
#endif
