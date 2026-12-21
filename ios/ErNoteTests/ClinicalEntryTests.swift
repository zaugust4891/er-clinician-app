#if DEBUG
import XCTest
import ErNoteDesign
import ErNoteKit
@testable import ErNote

@MainActor
final class ClinicalEntryTests: XCTestCase {
    func testMissingFieldsAndInvalidMeasurementsDoNotProduceCommands() {
        for category in ClinicalEntryDraft.Category.allCases {
            let draft = ClinicalEntryDraft(category: category)
            XCTAssertNotNil(draft.issue)
            XCTAssertNil(draft.command)
        }
        var lab = ClinicalEntryDraft(category: .lab, text: [.labName: "Synthetic", .unit: "mg"])
        for value in [" ", "NaN", "inf", "1e999", "1.2 mg", "1.2.3", "0x10"] {
            lab[.value] = value
            XCTAssertNotNil(lab.issue, value)
            XCTAssertNil(lab.command)
        }
        lab[.value] = " -0.5 "
        lab.flagged = true
        XCTAssertEqual(lab.command, .objective(.lab(name: "Synthetic", value: -0.5, unit: "mg", abnormal: true)))
        lab[.unit] = "  "
        XCTAssertNil(lab.command)
    }

    func testUTF8LimitsAndOptionalFields() {
        var imaging = ClinicalEntryDraft(category: .imaging, text: [
            .modality: "XR", .bodyPart: "Ankle", .impression: String(repeating: "é", count: 8192)
        ])
        XCTAssertNotNil(imaging.command)
        imaging[.impression] += "a"
        XCTAssertEqual(imaging.error(.impression), Copy.Clinical.shorten)
        XCTAssertNil(imaging.command)
        var dx = ClinicalEntryDraft(category: .diagnosis, text: [.diagnosis: "Synthetic", .code: " "])
        XCTAssertEqual(dx.command, .diagnosis("Synthetic", code: nil, primary: false))
        dx[.code] = "X\0"
        XCTAssertNil(dx.command)
        dx[.code] = " X01 "
        dx.flagged = true
        XCTAssertEqual(dx.command, .diagnosis("Synthetic", code: "X01", primary: true))
    }

    func testSevenVitalKindsKeepTheEnteredUnit() {
        let kinds: [VitalKind] = [.heartRate, .systolic, .diastolic, .respiratoryRate, .temperature, .spO2, .pain]
        XCTAssertEqual(ClinicalEntryDraft.vitals.map(\.kind), kinds)
        for kind in kinds {
            let draft = ClinicalEntryDraft(category: .vital, text: [.value: "8", .unit: "unit"], vital: kind)
            XCTAssertEqual(draft.command, .objective(.vital(kind: kind, value: 8, unit: "unit")))
        }
    }

    func testBothMedicationKindsCarryTheChosenTime() {
        var med = ClinicalEntryDraft(category: .medication, text: [.name: "Synthetic"],
                                     administeredAt: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(med.command, .medication(MedicationInput(
            name: "Synthetic", dose: "", route: nil, kind: .administeredInEd, frequency: "",
            administeredAtMs: 1_700_000_000_000
        )))
        med.medicationKind = .home
        med[.dose] = "10 mg"
        med[.route] = "PO"
        med[.frequency] = "once"
        XCTAssertEqual(med.command, .medication(MedicationInput(
            name: "Synthetic", dose: "10 mg", route: "PO", kind: .home, frequency: "once",
            administeredAtMs: 1_700_000_000_000
        )))
    }

    func testCommonStartsKeepExistingText() {
        var review = ClinicalEntryDraft(category: .reviewed, text: [.entry: "Synthetic review"])
        review.appendStart("Consulted")
        XCTAssertEqual(review[.entry], "Synthetic review\nConsulted ")
        review[.entry] += "specialist"
        XCTAssertEqual(review.command, .reviewed("Synthetic review\nConsulted specialist"))
    }

    private var drafts: [ClinicalEntryDraft] {
        [
            .init(category: .lab, text: [.labName: "Test", .value: "2.5", .unit: "mg"], flagged: true),
            .init(category: .imaging, text: [.modality: "XR", .bodyPart: "Ankle", .impression: "Synthetic"], flagged: true),
            .init(category: .vital, text: [.value: "95", .unit: "%"], vital: .spO2),
            .init(category: .medication, text: [.name: "Synthetic", .dose: "2 mg"]),
            .init(category: .diagnosis, text: [.diagnosis: "Synthetic", .code: "X01"], flagged: true),
            .init(category: .reviewed, text: [.entry: "Synthetic review"])
        ]
    }

    func testSyntheticPreviewSupportsRepeatEntryWithoutMovingTheRecorder() async throws {
        let model = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
        let recording = model.snapshot.patients[0].id
        let viewed = model.snapshot.patients[1].id
        for draft in drafts {
            let saved = await model.recordClinicalEntry(try XCTUnwrap(draft.command), for: viewed)
            XCTAssertTrue(saved)
        }
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, recording)
        let patient = try XCTUnwrap(model.snapshot.patients.first { $0.id == viewed })
        XCTAssertEqual(ChartDataPresentation(patient).groups.map(\.id), drafts.map(\.category.token))
        XCTAssertEqual(patient.dataReviewed, ["Synthetic review"])
    }

    func testAllCommandsWriteOnlyToTheViewedVisitOnTheCore() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = RustDeviceService(databaseURL: directory.appendingPathComponent("device.sqlite"), accountScope: "synthetic-entry")
        try await service.load()
        try await service.startShift()
        let first = try await service.createPatient(displayLabel: "RM 1", chiefComplaint: "Synthetic")
        let viewed = try await service.createPatient(displayLabel: "RM 2", chiefComplaint: "Synthetic")
        try await service.selectPatient(first)
        let model = WorkspaceModel(service: service)
        let failed = await model.recordClinicalEntry(.reviewed("  "), for: viewed)
        XCTAssertFalse(failed)
        XCTAssertNotNil(model.errors[.objective(viewed)])
        XCTAssertNil(model.errors[.objective(first)])
        for draft in drafts {
            let saved = await model.recordClinicalEntry(try XCTUnwrap(draft.command), for: viewed)
            XCTAssertTrue(saved, draft.category.title)
            XCTAssertNil(model.errors[.objective(viewed)])
        }
        XCTAssertEqual(model.snapshot.selectedPatientID, first)
        let other = try XCTUnwrap(model.snapshot.patients.first { $0.id == first })
        XCTAssertTrue(other.objectiveItems.isEmpty && other.dataReviewed.isEmpty)
        let patient = try XCTUnwrap(model.snapshot.patients.first { $0.id == viewed })
        XCTAssertEqual(ChartDataPresentation(patient).groups.map(\.id), [.lab, .imaging, .vital, .medication, .diagnosis, .dataReviewed])
        XCTAssertEqual(patient.objectiveItems.compactMap(\.flag), ["abnormal", "critical"])
        XCTAssertEqual(patient.dataReviewed, ["Synthetic review"])
        try await service.close()
    }
}
#endif
