import Foundation
import XCTest
import ErNoteKit
#if DEBUG
import ErNoteDesign
@testable import ErNote
#endif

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
    private func openService(recorder: ChunkRecorder? = nil) async throws -> (RustDeviceService, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let service = RustDeviceService(
            databaseURL: directory.appendingPathComponent("device.sqlite"),
            accountScope: "synthetic-development",
            recorder: recorder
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
    func testPathDStructuredEntriesAndDispositionReachASecondStore() async throws {
        let drill = try drill()
        let configuration = try await configuration(drill)
        let (service, directory) = try await openService()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await service.startShift()
        let id = try await service.createPatient(displayLabel: "RM 6", chiefComplaint: "Synthetic ankle pain")
        try await service.recordObjective(.lab(name: "Sodium", value: 139, unit: "mmol/L", abnormal: false), for: id)
        try await service.recordObjective(.imaging(modality: "XR", bodyPart: "Ankle", impression: "No fracture", critical: false), for: id)
        try await service.recordObjective(.vital(kind: .heartRate, value: 78, unit: "bpm"), for: id)
        try await service.recordMedication(MedicationInput(
            name: "Ibuprofen", dose: "", route: nil, kind: .administeredInEd, frequency: "",
            administeredAtMs: Int64(Date.now.timeIntervalSince1970 * 1000)
        ), for: id)
        try await service.recordDiagnosis("Ankle sprain", icd10Code: nil, primary: false, for: id)
        try await service.recordDataReviewed("Prior films", for: id)
        try await service.saveContext(ContextItem(category: .history, text: "Fall", source: "Patient", observedAt: nil), for: id)
        try await service.saveContext(ContextItem(category: .treatment, text: "Splint", source: "EMS", observedAt: nil), for: id)
        try await service.setDisposition(.admit(service: "Medicine", bed: nil), for: id)
        let original = try XCTUnwrap(service.snapshot.patients.first { $0.id == id })
        XCTAssertEqual(original.objectiveItems.count, 5)
        XCTAssertEqual(original.context.count, 2)
        service.configureSync(configuration, tokens: BoundedTokenSource { _ in drill.token })
        _ = try await settle(service)

        // A clean store can only read back what actually reached the server.
        let (reader, otherDirectory) = try await openService()
        defer { try? FileManager.default.removeItem(at: otherDirectory) }
        reader.configureSync(configuration, tokens: BoundedTokenSource { _ in drill.token })
        let remote = try await settle(reader)
        try await reader.close()
        try await service.endShift()
        _ = try await settle(service)
        try await service.close()

        let visit = try XCTUnwrap(remote.patients.first { $0.id == id })
        XCTAssertEqual(visit.encounterCount, 0)
        XCTAssertEqual(visit.objectiveItems, original.objectiveItems)
        XCTAssertEqual(visit.dataReviewed, ["Prior films"])
        XCTAssertEqual(visit.disposition, "Admitted to Medicine")
        // Step 3's local_only_context contract excludes both history and treatment.
        XCTAssertTrue(visit.context.isEmpty)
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

    /// The Step 4 recording drill (T19 decoding): synthetic speech through the real
    /// recorder, uploaded after the pause, transcribed by the worker, and released on the
    /// phone once the transcript arrives. The local stack also needs the worker:
    /// `cargo run -p er-server --bin er-worker`. With `DEEPGRAM_API_KEY` in its
    /// environment the transcript is Deepgram's; set `TEST_RUNNER_ER_DEV_EXPECT_SPEECH=1`
    /// to require that it contains the spoken words. Without the key the worker's
    /// canned transcript still proves upload, assembly and release.
    @MainActor
    func testRecordedSpeechIsUploadedTranscribedAndReleased() async throws {
        let drill = try drill()
        let configuration = try await configuration(drill)
        let input = try await SyntheticAudioInput.speech(
            "Synthetic drill. The patient reports chest pain for two hours, worse with exertion."
        )
        let (service, directory) = try await openService(recorder: ChunkRecorder(input: input, chunkDuration: 5))
        defer { try? FileManager.default.removeItem(at: directory) }
        let audio = directory.appendingPathComponent("device.sqlite.audio")

        try await service.startShift()
        let patient = try await service.createPatient(displayLabel: "Room 4", chiefComplaint: "Synthetic Step 4 drill")
        try await service.selectPatient(patient)
        try await service.setCaptureMode(.soloDictation, for: patient)
        try await service.startRecording(for: patient)
        try await Task.sleep(nanoseconds: 8_000_000_000)
        try await service.pauseRecording(for: patient)
        let chunks = service.snapshot.audio.awaitingUpload
        XCTAssertGreaterThanOrEqual(chunks, 2, "8 s of 5 s chunks")
        XCTAssertEqual(service.snapshot.audio.needsAttention, 0)

        service.configureSync(configuration, tokens: BoundedTokenSource { _ in drill.token })
        let deadline = Date().addingTimeInterval(240)
        while service.snapshot.audio.processed < chunks {
            guard Date() < deadline else {
                return XCTFail("audio not processed; last \(service.snapshot.audio) sync \(service.snapshot.sync.status)")
            }
            try? await service.synchronize()
            XCTAssertNotEqual(service.snapshot.sync.status, "authentication", "the token was refused")
            XCTAssertNotEqual(service.snapshot.sync.status, "network_blocked", "the Simulator doesn't trust the development root")
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        XCTAssertEqual(service.snapshot.audio.awaitingUpload, 0)
        XCTAssertEqual(service.snapshot.audio.awaitingTranscript, 0)
        XCTAssertEqual(service.snapshot.audio.needsAttention, 0)
        let left = try FileManager.default.contentsOfDirectory(atPath: audio.path).filter { $0.hasSuffix(".m4a") }
        XCTAssertEqual(left, [], "the phone keeps no audio after the transcript")

        let transcripts = try await serverTranscripts(drill, patient: patient)
        XCTAssertEqual(transcripts.count, 1, "one assembled transcript for the one segment")
        let attachment = XCTAttachment(string: transcripts.joined(separator: "\n"))
        attachment.name = "Synthetic transcript"
        attachment.lifetime = .keepAlways
        add(attachment)
        if ProcessInfo.processInfo.environment["ER_DEV_EXPECT_SPEECH"] == "1" {
            XCTAssertTrue(transcripts.joined().lowercased().contains("chest pain"), "Deepgram transcript: \(transcripts)")
        }

        try await service.endShift()
        _ = try await settle(service)
        try await service.close()
    }

    #if DEBUG
    /// The 5.7 gate on the real core. The server generates the MDM and it reaches the phone by
    /// sync. The phone then reviews, signs, locks and exports the note. The phone has no command
    /// to ask for an MDM until Step 7A, so the test makes that one request itself. Needs the
    /// worker, with its mock providers.
    @MainActor
    func testAnMDMThatArrivedBySyncIsReviewedSignedLockedAndExported() async throws {
        let drill = try drill()
        let configuration = try await configuration(drill)
        let input = try await SyntheticAudioInput.speech("Synthetic drill. The patient reports chest pain for two hours.")
        let (service, directory) = try await openService(recorder: ChunkRecorder(input: input, chunkDuration: 5))
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = WorkspaceModel(service: service)
        await model.startShift()
        let created = await model.createPatient(displayLabel: "RM 12", chiefComplaint: "Synthetic chest pain")
        let id = try XCTUnwrap(created)
        func visit() throws -> PatientView { try XCTUnwrap(service.snapshot.patients.first { $0.id == id }) }

        await model.setCaptureMode(.soloDictation, for: id)
        let started = await model.startRecording(for: id)
        XCTAssertEqual(started, .switched)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        await model.pauseRecording(for: id)
        try await service.recordObjective(.lab(name: "Synthetic potassium", value: 5.8, unit: "mmol/L", abnormal: true), for: id)
        try await service.setDisposition(.admit(service: "Cardiology", bed: nil), for: id)
        service.configureSync(configuration, tokens: BoundedTokenSource { _ in drill.token })
        try await wait(service, "the transcript and its summary") {
            try visit().encounters.allSatisfy(\.transcriptReady) && visit().sections.contains { $0.section == "hpi" }
        }
        _ = try await settle(service)
        XCTAssertEqual(try visit().phase, .idle)

        try await requestMDM(drill, patient: id)
        try await wait(service, "the MDM") { try visit().phase == .finalizing && NotePresentation.hasDraft(visit()) }
        _ = try await settle(service)
        model.refresh()
        let mdm = "[mock MDM: moderate complexity, 2 diagnoses considered]"
        XCTAssertEqual(NotePresentation(try visit()).sections.first { $0.id == "mdm" }?.text, mdm)
        XCTAssertTrue(NotePresentation(try visit()).isDraft)

        // Review, then sign. An unsigned note and an out-of-date version are both refused.
        XCTAssertNil(NotePresentation.reviewBlock(try visit(), in: model.snapshot))
        let draftVersion = try visit().noteVersion
        await model.reviewReady(for: id)
        XCTAssertNil(model.errors[.review(id)])
        XCTAssertEqual(try visit().phase, .pendingSignOff)
        let unsigned = await model.exportNote(for: id)
        XCTAssertNil(unsigned)
        let version = try visit().noteVersion
        XCTAssertGreaterThan(version, draftVersion)
        await model.sign(for: id, version: draftVersion, attested: true)
        XCTAssertEqual(model.failures[.sign(id)], .conflict)
        XCTAssertEqual(try visit().phase, .pendingSignOff)
        XCTAssertEqual(SignPresentation(patientID: id, version: version, in: model.snapshot).state, .ready)
        await model.sign(for: id, version: version, attested: true)
        XCTAssertNil(model.errors[.sign(id)])
        XCTAssertEqual(SignPresentation(patientID: id, version: version, in: model.snapshot).state, .signed(confirmed: false))
        _ = try await settle(service)
        XCTAssertTrue(try visit().signatureConfirmed, "the server's copy holds the signature")

        // The exact text, written out here, then compared with the server's own export.
        let expected = """
            ED PROVIDER NOTE

            Chief Complaint: Synthetic chest pain

            HPI:
            [mock HPI from encounter transcript]

            Review of Systems:
            See HPI

            Physical Exam:
            [mock exam findings]

            Results Reviewed:
            Synthetic potassium: 5.8 mmol/L abnormal

            Medical Decision Making:
            \(mdm)

            Disposition: Admit to Cardiology

            ---
            Note assisted by AI documentation tool. All content reviewed and approved by signing provider.

            """
        model.refresh()
        let exported = await model.exportNote(for: id)
        XCTAssertEqual(exported, expected)
        let serverText = try await get(drill, "/v1/patients/\(id.uuidString.lowercased())/note/export")
        XCTAssertEqual(String(decoding: serverText, as: UTF8.self), expected)

        try await assertLocked(service, id)
        let afterwards = await model.exportNote(for: id)
        XCTAssertEqual(afterwards, expected)
        let dock = WorkspaceDock(try visit(), in: service.snapshot, capabilities: service.capabilities)
        XCTAssertEqual([dock.primary.action, dock.secondary?.action], [.copyNote, .share])

        // A second phone reads the same signed, locked note.
        let (reader, otherDirectory) = try await openService()
        defer { try? FileManager.default.removeItem(at: otherDirectory) }
        reader.configureSync(configuration, tokens: BoundedTokenSource { _ in drill.token })
        let remote = try await settle(reader)
        XCTAssertEqual(remote.patients.first { $0.id == id }?.phase, .signed)
        let read = try await reader.exportNote(for: id)
        XCTAssertEqual(read, expected)
        try await assertLocked(reader, id)
        try await reader.close()

        try await service.endShift()
        _ = try await settle(service)
        try await service.close()
    }

    /// Every command that could change this visit is refused, and none leaves a trace.
    @MainActor
    private func assertLocked(_ service: RustDeviceService, _ id: UUID) async throws {
        let before = try XCTUnwrap(service.snapshot.patients.first { $0.id == id })
        let context = ContextItem(category: .history, text: "Late", source: "Patient", observedAt: nil)
        let medication = MedicationInput(
            name: "Late", dose: "", route: nil, kind: .administeredInEd, frequency: "",
            administeredAtMs: Int64(Date.now.timeIntervalSince1970 * 1000)
        )
        let commands: [(String, @MainActor () async throws -> Void)] = [
            ("lab", { try await service.recordObjective(.lab(name: "Late", value: 1, unit: "", abnormal: false), for: id) }),
            ("medication", { try await service.recordMedication(medication, for: id) }),
            ("diagnosis", { try await service.recordDiagnosis("Late", icd10Code: nil, primary: true, for: id) }),
            ("data reviewed", { try await service.recordDataReviewed("Late", for: id) }),
            ("disposition", { try await service.setDisposition(.ama, for: id) }),
            ("context", { try await service.saveContext(context, for: id) }),
            ("scratch note", { try await service.updateNote("Late", for: id) }),
            ("consent", { try await service.setConsent(.granted, for: id) }),
            ("mode", { try await service.setCaptureMode(.ambient, for: id) }),
            ("recording", { try await service.startRecording(for: id) }),
            ("review", { try await service.reviewReady(for: id) }),
            ("signature", { try await service.sign(for: id, expectedVersion: before.noteVersion) })
        ]
        for (name, command) in commands {
            do {
                try await command()
                XCTFail("A signed note accepted a change: \(name)")
            } catch {}
        }
        try await service.load()
        XCTAssertEqual(service.snapshot.patients.first { $0.id == id }, before)
        XCTAssertEqual(service.snapshot.sync.queued, 0)
        XCTAssertTrue(service.snapshot.conflicts.isEmpty)
    }

    @MainActor
    private func wait(
        _ service: RustDeviceService, _ what: String, within seconds: TimeInterval = 90, until done: () throws -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while try !done() {
            guard Date() < deadline else {
                XCTFail("\(what) did not arrive; sync \(service.snapshot.sync.status), audio \(service.snapshot.audio)")
                throw CancellationError()
            }
            // The service's own loop syncs every two seconds. Asking for more rounds here spends
            // the device's requests for the minute, and it then waits out the rest of it.
            try await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    private func requestMDM(_ drill: Drill, patient: UUID) async throws {
        var request = URLRequest(
            url: URL(string: drill.origin + "/v1/patients/\(patient.uuidString.lowercased())/mdm")!, timeoutInterval: 10
        )
        request.httpMethod = "POST"
        request.setValue("Bearer \(drill.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["job_id": UUID().uuidString.lowercased()])
        let (_, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 202)
    }

    private func get(_ drill: Drill, _ path: String) async throws -> Data {
        var request = URLRequest(url: URL(string: drill.origin + path)!, timeoutInterval: 10)
        request.setValue("Bearer \(drill.token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return data
    }
    #endif

    /// The `TranscriptReady` texts in the patient's server history.
    private func serverTranscripts(_ drill: Drill, patient: UUID) async throws -> [String] {
        let path = "/v1/patients/\(patient.uuidString.lowercased())/events?since=0&limit=500"
        var request = URLRequest(url: URL(string: drill.origin + path)!, timeoutInterval: 10)
        request.setValue("Bearer \(drill.token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        var found: [String] = []
        func walk(_ value: Any) {
            if let object = value as? [String: Any] {
                if let ready = object["TranscriptReady"] as? [String: Any], let text = ready["text"] as? String {
                    found.append(text)
                }
                object.values.forEach(walk)
            } else if let array = value as? [Any] {
                array.forEach(walk)
            }
        }
        walk(try JSONSerialization.jsonObject(with: data))
        return found
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
