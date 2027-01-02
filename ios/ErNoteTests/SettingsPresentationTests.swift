#if DEBUG
import ErNoteDesign
import ErNoteKit
import XCTest
@testable import ErNote

/// 5.8.1: the Settings screen and its Debug diagnostics.
@MainActor
final class SettingsPresentationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_252)

    private func settings(
        _ snapshot: DeviceSnapshot = DeviceSnapshot(), _ availability: ServiceAvailability = .localCore,
        sync: Bool = false, session: AccountSession.State = .unavailable, mode: String? = nil
    ) -> SettingsPresentation {
        var capabilities = DeviceCapabilities()
        capabilities.sync = sync
        return SettingsPresentation(
            snapshot, availability: availability, capabilities: capabilities, session: session,
            version: "0.1.0 (1)", mode: mode, now: now
        )
    }

    func testOnlyAConnectedCoreIsADevelopmentAccount() {
        XCTAssertEqual(settings().account.title, Copy.Settings.signedOut)
        XCTAssertEqual(settings(sync: true).account.title, "Development account")
        // A preview turns every capability on. It must still not look connected.
        XCTAssertEqual(settings(DeviceSnapshot(), .syntheticPreview, sync: true).account.title, "Synthetic preview")
        XCTAssertEqual(settings(DeviceSnapshot(), .coreUnavailable, sync: true).account.title, Copy.Settings.signedOut)
        XCTAssertTrue(settings().canConfigureConnection)
        XCTAssertFalse(settings(DeviceSnapshot(), .syntheticPreview).canConfigureConnection)
    }

    func testAKnownAccountIsNamedAndOffersSignInOnlyWhenItWouldHelp() {
        let signedIn = settings(session: .signedIn(username: "synthetic-a")).account
        XCTAssertEqual(signedIn, .init(title: "synthetic-a", message: Copy.Settings.signedIn))
        for state in [AccountSession.State.expired(username: "synthetic-a"), .disabled(username: "synthetic-a")] {
            XCTAssertEqual(settings(session: state).account.title, "synthetic-a")
            XCTAssertTrue(settings(session: state).account.needsSignIn)
        }
        XCTAssertFalse(settings().account.needsSignIn, "a build without sign-in can't offer it")
    }

    func testSyncSaysWhatTheBoardAndSyncScreenSay() {
        for scenario in FixtureDeviceService.Scenario.allCases {
            let snapshot = FixtureDeviceService(scenario: scenario).snapshot
            let screen = settings(snapshot, .syntheticPreview, sync: true)
            let activity = SyncActivityPresentation(
                snapshot, availability: .syntheticPreview, capabilities: DeviceCapabilities(), now: now
            )
            XCTAssertEqual(screen.syncDetail, activity.notice.title, scenario.rawValue)
            XCTAssertEqual(screen.syncSymbol, SyncSummary(snapshot, now: now).symbol, scenario.rawValue)
        }
    }

    func testDefinitionsAreCountedByKind() {
        func detail(_ kinds: [PreferenceKind]) -> String {
            settings(DeviceSnapshot(preferences: kinds.map {
                SavedPreference(name: "Synthetic", instructions: "", kind: $0)
            })).definitionsDetail
        }
        XCTAssertEqual(detail([]), "None saved yet")
        XCTAssertEqual(detail([.template]), "1 section template")
        XCTAssertEqual(detail([.custom, .admissionMessage]), "2 saved prompts")
        XCTAssertEqual(detail([.template, .template, .dischargeInstructions]), "2 section templates · 1 saved prompt")
    }

    func testAboutNamesTheVersionAndTheBuildMode() {
        XCTAssertEqual(settings().about.map(\.value), ["0.1.0 (1)", "Release"])
        XCTAssertEqual(settings(mode: "Debug · Local core").about.last?.value, "Debug · Local core")
        XCTAssertEqual(
            SettingsPresentation.version(["CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "7"]), "0.1.0 (7)"
        )
        XCTAssertEqual(SettingsPresentation.version(nil), "–")
        // The app's own Info.plist carries both keys.
        let bundled = SettingsPresentation.version(Bundle.main.infoDictionary)
        XCTAssertNotNil(bundled.wholeMatch(of: /\d+(\.\d+)+ \(\d+\)/), bundled)
    }

    func testDiagnosticsCarryNoClinicalText() {
        var snapshot = FixtureDeviceService(scenario: .syncAttention).snapshot
        snapshot.preferences = [SavedPreference(name: "Synthetic name", section: .hpi, instructions: "Synthetic instructions")]
        let shown = DiagnosticsPresentation(
            snapshot, capabilities: DeviceCapabilities(), mode: "Synthetic preview", interface: 7
        ).sections.flatMap(\.items)
        let text = shown.map { $0.key + " " + $0.value }.joined(separator: "\n")
        for patient in snapshot.patients {
            XCTAssertFalse(text.contains(patient.displayLabel), patient.displayLabel)
            XCTAssertFalse(text.contains(patient.chiefComplaint), patient.chiefComplaint)
            XCTAssertFalse(text.contains(patient.id.uuidString))
        }
        XCTAssertFalse(text.contains("Synthetic section") || text.contains("Synthetic instructions"))
        XCTAssertTrue(text.contains("Device interface 7"))
        XCTAssertTrue(text.contains("Held 4"))
    }
}
#endif
