#if DEBUG && os(iOS)
import SwiftUI

struct PatientBannerGalleryPage: View {
    var body: some View {
        ScreenScaffold(title: "Synthetic patient banners") {
            GallerySection("Consent") {
                PatientBanner(room: "RM 4", complaint: "Left ankle injury", phase: .registered,
                              consent: .unknown, elapsed: 30)
                PatientBanner(room: "RM 7", complaint: "Chest pressure", phase: .encountering,
                              consent: .granted, elapsed: 5160)
                PatientBanner(room: "RM 12", complaint: "Shortness of breath", phase: .idle,
                              consent: .declined, elapsed: 7320)
                PatientBanner(room: "RM 3", complaint: "Abdominal pain", phase: .finalizing,
                              consent: .revoked, elapsed: 2880)
            }
            GallerySection("Signing") {
                PatientBanner(room: "RM 8", complaint: "Headache", phase: .pendingSignOff,
                              consent: .granted, elapsed: 10_800)
                PatientBanner(room: "Hall 2", complaint: "Cough", phase: .signed,
                              consent: .granted, elapsed: 93_600)
            }
            GallerySection("Long complaint") {
                PatientBanner(
                    room: "Patient 3",
                    complaint: "left hand numbness after a fall from a ladder this morning, worse when gripping, no head strike",
                    phase: .pendingSignOff, consent: .unknown, elapsed: nil
                )
            }
        }
    }
}

#Preview("Patient banners") {
    NavigationStack { PatientBannerGalleryPage() }.designRoot()
}
#endif
