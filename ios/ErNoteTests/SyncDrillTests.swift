import Foundation
import XCTest
import ErNoteKit

/// The Step 3 Simulator drill (T14) through the real Rust adapter, against the local
/// HTTPS stack: `scripts/dev-tls.sh`, `docker compose --profile tls up -d`, the API
/// with `S3_PRESIGN_ENDPOINT_URL`, and the development root added to the Simulator.
/// See docs/ops/ios-development.md, "Step 3 drill".
///
/// Skipped unless the run supplies a server and a development token:
///     TEST_RUNNER_ER_DEV_SERVER=https://localhost:8443 TEST_RUNNER_ER_DEV_TOKEN=<token> xcodebuild test ...
/// Both are passed to the test process by `xcodebuild` and never written anywhere.
final class SyncDrillTests: XCTestCase {
    private struct Drill {
        let origin: String
        let token: String
    }

    private func drill() throws -> Drill {
        let environment = ProcessInfo.processInfo.environment
        guard let origin = environment["ER_DEV_SERVER"], !origin.isEmpty,
              let token = environment["ER_DEV_TOKEN"], !token.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_ER_DEV_SERVER and TEST_RUNNER_ER_DEV_TOKEN to run the Step 3 drill.")
        }
        return Drill(origin: origin, token: token)
    }

    /// The account binding, read the way the Development connection screen reads it.
    private func configuration(_ drill: Drill) async throws -> SyncConfigDto {
        var request = URLRequest(url: URL(string: drill.origin + "/v1/me")!, timeoutInterval: 10)
        request.setValue("Bearer \(drill.token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let me = try JSONDecoder().decode([String: String].self, from: data)
        return SyncConfigDto(
            serverOrigin: drill.origin,
            organizationId: try XCTUnwrap(me["org_id"]),
            clinicianId: try XCTUnwrap(me["clinician_id"])
        )
    }

    @MainActor
    private func openService() async throws -> (RustDeviceService, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let service = RustDeviceService(
            databaseURL: directory.appendingPathComponent("device.sqlite"),
            accountScope: "synthetic-development"
        )
        try await service.load()
        return (service, directory)
    }

    /// Waits until every saved change is confirmed by download. The service's own
    /// two-second loop does the work; a manual round is also requested each pass,
    /// and "busy" just means the loop is mid-round.
    @MainActor
    private func settle(_ service: RustDeviceService, within seconds: TimeInterval = 90) async throws -> DeviceSnapshot {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            try? await service.synchronize()
            let sync = service.snapshot.sync
            if sync.status == "up_to_date" && sync.queued == 0 && sync.awaitingConfirmation == 0 {
                return service.snapshot
            }
            XCTAssertNotEqual(sync.status, "authentication", "the token was refused")
            XCTAssertNotEqual(sync.status, "network_blocked", "the Simulator doesn't trust the development root")
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        XCTFail("not confirmed within \(Int(seconds)) s; last status \(service.snapshot.sync.status)")
        return service.snapshot
    }

    @MainActor
    func testALabReachesConfirmedThroughTheRealAdapter() async throws {
        let drill = try drill()
        let configuration = try await configuration(drill)
        let (service, directory) = try await openService()
        defer { try? FileManager.default.removeItem(at: directory) }

        try await service.startShift()
        let patient = try await service.createPatient(displayLabel: "Room 4", chiefComplaint: "Synthetic Step 3 drill")
        try await service.recordObjective(
            .lab(name: "Synthetic potassium", value: 5.8, unit: "mmol/L", abnormal: true), for: patient
        )
        XCTAssertGreaterThan(service.snapshot.sync.queued, 0, "saved locally first")

        service.configureSync(configuration, tokens: BoundedTokenSource { _ in drill.token })
        _ = try await settle(service)

        try await service.endShift() // leave no open shift on the development server
        _ = try await settle(service)
        try await service.close()
    }

    @MainActor
    func testAnExpiredTokenIsRefreshedOnceWithoutHanging() async throws {
        let drill = try drill()
        let configuration = try await configuration(drill)
        let (service, directory) = try await openService()
        defer { try? FileManager.default.removeItem(at: directory) }

        try await service.startShift()
        _ = try await service.createPatient(displayLabel: "Room 7", chiefComplaint: "Synthetic refresh drill")

        let refreshes = Counter()
        // Every round starts with a token the server refuses (401). Rust asks for a
        // forced refresh once; the refresh is async and needs the main actor, the
        // shape Amplify will have. The round must complete rather than hang.
        let tokens = BoundedTokenSource(timeout: 5) { forceRefresh in
            guard forceRefresh else { return "expired.synthetic.token" }
            refreshes.increment()
            try await Task.sleep(nanoseconds: 300_000_000)
            return await MainActor.run { drill.token }
        }
        service.configureSync(configuration, tokens: tokens)
        let started = Date()
        _ = try await settle(service)
        XCTAssertGreaterThanOrEqual(refreshes.value, 1)
        XCTAssertLessThan(Date().timeIntervalSince(started), 90)

        try await service.endShift()
        _ = try await settle(service)
        try await service.close()
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
