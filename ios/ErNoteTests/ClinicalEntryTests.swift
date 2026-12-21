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

    func testDispositionValidatesOnlyTheChosenFieldsAndKeepsDrafts() {
        var draft = ClinicalEntryDraft(category: .disposition)
        XCTAssertEqual(draft.issue, Copy.Disposition.choose)
        draft.disposition = .discharge
        draft[.instructions] = "  Synthetic instructions\n"
        draft[.followUp] = "  "
        XCTAssertEqual(draft.command, .disposition(.discharge(instructions: "Synthetic instructions", followUp: nil)))
        draft[.followUp] = " PCP "
        draft.disposition = .admit
        XCTAssertNil(draft.command)
        draft[.service] = " Medicine "
        XCTAssertEqual(draft.command, .disposition(.admit(service: "Medicine", bed: nil)))
        draft[.bed] = " 4 "
        XCTAssertEqual(draft.command, .disposition(.admit(service: "Medicine", bed: "4")))
        draft.disposition = .transfer
        draft[.destination] = " Center "
        XCTAssertEqual(draft.command, .disposition(.transfer(destination: "Center", reason: nil)))
        draft[.reason] = " Imaging "
        XCTAssertEqual(draft.command, .disposition(.transfer(destination: "Center", reason: "Imaging")))
        draft[.reason] = "bad\0"
        XCTAssertNil(draft.command)
        draft.disposition = .ama
        XCTAssertEqual(draft.command, .disposition(.ama))
        draft.disposition = .lwbs
        XCTAssertEqual(draft.command, .disposition(.lwbs))
        draft.disposition = .discharge
        XCTAssertEqual(draft.command, .disposition(.discharge(instructions: "Synthetic instructions", followUp: "PCP")))
    }

    func testDispositionFieldRequirementsAndUTF8Limits() {
        typealias Draft = ClinicalEntryDraft
        let cases: [(Draft.Disposition, Draft.Field, Int, Draft.Field, Int)] = [
            (.discharge, .instructions, 8192, .followUp, 2048),
            (.admit, .service, 256, .bed, 256),
            (.transfer, .destination, 256, .reason, 2048)
        ]
        for (kind, required, limit, optional, optionalLimit) in cases {
            var draft = Draft(category: .disposition, disposition: kind)
            XCTAssertEqual(draft.fields, [required, optional])
            draft[required] = " \n"
            draft[optional] = String(repeating: "é", count: optionalLimit / 2)
            XCTAssertNil(draft.command)
            draft[required] = String(repeating: "é", count: limit / 2)
            XCTAssertNotNil(draft.command)
            for field in draft.fields {
                let valid = draft[field]
                draft[field] += "a"
                XCTAssertNil(draft.command)
                draft[field] = "bad\0"
                XCTAssertNil(draft.command)
                draft[field] = valid
            }
        }
    }

    func testDispositionReplacesOnlyTheViewedVisitAndPersistsOnDeviceCore() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("device.sqlite")
        let service = RustDeviceService(databaseURL: database, accountScope: "synthetic-disposition")
        try await service.load()
        try await service.startShift()
        let first = try await service.createPatient(displayLabel: "RM 1", chiefComplaint: "Synthetic")
        let viewed = try await service.createPatient(displayLabel: "RM 2", chiefComplaint: "Synthetic")
        try await service.selectPatient(first)
        let model = WorkspaceModel(service: service)
        let preview = WorkspaceModel(service: FixtureDeviceService(scenario: .fivePatients))
        let recording = preview.snapshot.patients[0].id
        let other = preview.snapshot.patients[1].id
        let inputs: [DispositionInput] = [
            .discharge(instructions: "Synthetic", followUp: "PCP"), .admit(service: "Medicine", bed: "4"),
            .ama, .lwbs, .transfer(destination: "Center", reason: "Imaging")
        ]
        for input in inputs {
            let saved = await model.recordClinicalEntry(.disposition(input), for: viewed)
            let simulated = await preview.recordClinicalEntry(.disposition(input), for: other)
            XCTAssertTrue(saved && simulated)
            let patient = try XCTUnwrap(model.snapshot.patients.first { $0.id == viewed })
            XCTAssertEqual(patient.dispositionKind, preview.snapshot.patients[1].dispositionKind)
            XCTAssertEqual(patient.disposition, preview.snapshot.patients[1].disposition)
            XCTAssertTrue(ChartDataPresentation(patient).groups.isEmpty)
        }
        XCTAssertEqual(RecorderPresentation.current(preview.snapshot)?.id, recording)
        XCTAssertNil(preview.snapshot.patients[0].disposition)
        try await service.close()
        let reopened = RustDeviceService(databaseURL: database, accountScope: "synthetic-disposition")
        try await reopened.load()
        XCTAssertEqual(reopened.snapshot.selectedPatientID, first)
        XCTAssertNil(reopened.snapshot.patients.first { $0.id == first }?.disposition)
        XCTAssertEqual(reopened.snapshot.patients.first { $0.id == viewed }?.disposition, "Transferred to Center for Imaging")
        try await reopened.close()
    }

    func testCommonStartsKeepExistingText() {
        var review = ClinicalEntryDraft(category: .reviewed, text: [.entry: "Synthetic review"])
        review.appendStart("Consulted")
        XCTAssertEqual(review[.entry], "Synthetic review\nConsulted ")
        review[.entry] += "specialist"
        XCTAssertEqual(review.command, .reviewed("Synthetic review\nConsulted specialist"))
    }

    func testPastedContextRequiresSourceAndKeepsTheBlockUnreviewedAndUntimed() {
        let block = "Synthetic history\n  Line two\n"
        var draft = ClinicalEntryDraft(category: .context, text: [.entry: block, .source: "  "])
        XCTAssertNil(draft.command)
        draft[.source] = " EMS "
        for category in ContextCategory.allCases {
            draft.contextCategory = category
            guard case .context(let item) = draft.command else { return XCTFail("Expected context") }
            XCTAssertEqual(item.category, category)
            XCTAssertEqual(item.text, block)
            XCTAssertEqual(item.source, "EMS")
            XCTAssertEqual(item.version, 0)
            XCTAssertTrue(item.needsReview)
            XCTAssertNil(item.observedAt)
        }
        draft[.entry] = String(repeating: "é", count: 8_192)
        draft[.source] = String(repeating: "é", count: 128)
        XCTAssertNotNil(draft.command)
        for field in [ClinicalEntryDraft.Field.entry, .source] {
            let valid = draft[field]
            for invalid in [valid + "a", "\n ", "bad\0"] {
                draft[field] = invalid
                XCTAssertNil(draft.command)
            }
            draft[field] = valid
        }
    }

    func testEditPreservesEntryIdentityAndBoundsClinicalTimeByOriginalEntry() {
        let entered = Date(timeIntervalSince1970: 1_700_000_000)
        let item = ContextItem(category: .history, text: "Synthetic", source: "EMS", observedAt: entered,
                               enteredAt: entered, version: 4, needsReview: false, isStale: true)
        var draft = ClinicalEntryDraft.editing(item)
        XCTAssertEqual(draft.command, .context(item))
        for invalid in [Date(timeIntervalSince1970: -1), entered.addingTimeInterval(1)] {
            draft.observedAt = invalid
            XCTAssertNil(draft.command)
        }
        draft.observedAt = nil
        draft.reviewed = false
        guard case .context(let edited) = draft.command else { return XCTFail("Expected context") }
        XCTAssertNil(edited.observedAt)
        XCTAssertTrue(edited.needsReview)
        XCTAssertTrue(edited.isStale)
        XCTAssertEqual(edited.version, 4)
        XCTAssertEqual(edited.id, item.id)
    }

    func testContextMetadataEditAndStaleVersionOnDeviceCore() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("device.sqlite")
        let service = RustDeviceService(databaseURL: database, accountScope: "synthetic-context")
        try await service.load()
        try await service.startShift()
        let first = try await service.createPatient(displayLabel: "RM 1", chiefComplaint: "Synthetic")
        let viewed = try await service.createPatient(displayLabel: "RM 2", chiefComplaint: "Synthetic")
        try await service.selectPatient(first)
        let model = WorkspaceModel(service: service)
        let draft = ClinicalEntryDraft(category: .context, text: [.entry: "Synthetic\nblock", .source: "EMS"])
        let created = await model.recordClinicalEntry(try XCTUnwrap(draft.command), for: viewed)
        XCTAssertTrue(created)
        let original = try XCTUnwrap(model.snapshot.patients.first { $0.id == viewed }?.context.first)
        XCTAssertEqual(original.version, 1)
        var edit = ClinicalEntryDraft.editing(original)
        edit.contextCategory = .treatment
        edit[.source] = "Outside record"
        edit.observedAt = Date(timeIntervalSince1970: 1_700_000_000)
        try await service.saveContext(ContextItem(category: .history, text: "Another entry",
                                                  source: "Patient", observedAt: nil), for: viewed)
        let saved = await model.recordClinicalEntry(try XCTUnwrap(edit.command), for: viewed)
        XCTAssertTrue(saved)
        var stale = ClinicalEntryDraft.editing(original)
        stale.reviewed = true
        let overwritten = await model.recordClinicalEntry(try XCTUnwrap(stale.command), for: viewed)
        XCTAssertFalse(overwritten)
        XCTAssertEqual(model.failures[.context(viewed)], .conflict)
        let entries = try XCTUnwrap(model.snapshot.patients.first { $0.id == viewed }?.context)
        XCTAssertEqual(entries.count, 2)
        let current = try XCTUnwrap(entries.first { $0.id == original.id })
        XCTAssertEqual(current.version, 2)
        XCTAssertEqual(current.source, "Outside record")
        XCTAssertEqual(current.observedAt, edit.observedAt)
        XCTAssertEqual(current.enteredAt, original.enteredAt)
        XCTAssertEqual(current.category, .treatment)
        XCTAssertTrue(current.needsReview)
        var retry = ClinicalEntryDraft.editing(current)
        retry.reviewed = true
        let reviewed = await model.recordClinicalEntry(try XCTUnwrap(retry.command), for: viewed)
        XCTAssertTrue(reviewed)
        XCTAssertNil(model.errors[.context(viewed)])
        try await service.close()
        let reopened = RustDeviceService(databaseURL: database, accountScope: "synthetic-context")
        try await reopened.load()
        XCTAssertEqual(reopened.snapshot.selectedPatientID, first)
        XCTAssertEqual(reopened.snapshot.patients.first { $0.id == first }?.context, [])
        let persisted = try XCTUnwrap(reopened.snapshot.patients.first { $0.id == viewed }?.context.first)
        XCTAssertEqual(persisted.version, 3)
        XCTAssertEqual(persisted.text, "Synthetic\nblock")
        XCTAssertFalse(persisted.needsReview)
        try await reopened.close()
    }

    func testFixtureRejectsStaleAndWrongVisitEditsWithoutMovingTheRecorder() async throws {
        let service = FixtureDeviceService(scenario: .fivePatients)
        let model = WorkspaceModel(service: service)
        let recording = model.snapshot.patients[0].id
        let viewed = model.snapshot.patients[1].id
        let item = ContextItem(category: .history, text: "Synthetic", source: "Patient", observedAt: nil,
                               needsReview: true, isStale: true)
        try await service.saveContext(item, for: viewed)
        let stale = await model.recordClinicalEntry(.context(item), for: viewed)
        XCTAssertFalse(stale)
        XCTAssertEqual(model.failures[.context(viewed)], .conflict)
        let current = try XCTUnwrap(model.snapshot.patients[1].context.first)
        XCTAssertTrue(current.isStale)
        XCTAssertEqual(current.version, 1)
        let wrongVisit = await model.recordClinicalEntry(.context(current), for: recording)
        XCTAssertFalse(wrongVisit)
        XCTAssertTrue(model.snapshot.patients[0].context.isEmpty)
        XCTAssertEqual(RecorderPresentation.current(model.snapshot)?.id, recording)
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

    func testEachStructuredFieldIsValidatedBeforeSaving() {
        typealias Field = ClinicalEntryDraft.Field
        let optional: Set<Field> = [.dose, .route, .frequency, .code]
        for draft in drafts {
            XCTAssertNotNil(draft.command, draft.category.title)
            for field in draft.fields {
                var edited = draft
                edited[field] = " \n"
                XCTAssertEqual(edited.command != nil, optional.contains(field), field.title)
                edited[field] = "bad\0"
                XCTAssertNil(edited.command, field.title)
                if let limit = field.byteLimit {
                    edited[field] = String(repeating: "é", count: limit / 2)
                    XCTAssertNotNil(edited.command, field.title)
                    edited[field] += "a"
                    XCTAssertNil(edited.command, field.title)
                }
            }
        }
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
        XCTAssertEqual(ChartDataPresentation(patient).groups.map(\.id), [.lab, .imaging, .vital, .medication, .diagnosis, .dataReviewed])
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
        for category in ContextCategory.allCases {
            let draft = ClinicalEntryDraft(category: .context, text: [.entry: "Prior", .source: "EMS"],
                                           contextCategory: category)
            let saved = await model.recordClinicalEntry(try XCTUnwrap(draft.command), for: viewed)
            XCTAssertTrue(saved)
        }
        let saved = await model.recordClinicalEntry(.disposition(.admit(service: "Medicine", bed: nil)), for: viewed)
        XCTAssertTrue(saved)
        try await service.close()

        let reopened = RustDeviceService(databaseURL: directory.appendingPathComponent("device.sqlite"), accountScope: "synthetic-entry")
        try await reopened.load()
        let visit = try XCTUnwrap(reopened.snapshot.patients.first { $0.id == viewed })
        XCTAssertEqual(visit.encounterCount, 0)
        XCTAssertEqual(visit.disposition, "Admitted to Medicine")
        let groups = ChartDataPresentation(visit).groups
        XCTAssertEqual(groups.map(\.id), [.lab, .imaging, .vital, .medication, .diagnosis, .history, .treatment, .dataReviewed])
        XCTAssertEqual(groups.map { $0.rows.count }, [2, 2, 2, 2, 2, 1, 1, 1])
        let rows = groups.flatMap(\.rows)
        XCTAssertEqual(Set(rows.map(\.id)).count, 13)
        XCTAssertEqual(WorkspaceTab.items(visit).first { $0.id == .chart }?.count, rows.count)
        for group in groups where group.id != .dataReviewed {
            let context = try XCTUnwrap(group.rows.last)
            XCTAssertEqual(context.context?.category.rawValue, group.id.rawValue)
            XCTAssertEqual(context.detail, "EMS")
            XCTAssertEqual(context.badges, [.needsReview])
            if group.rows.count == 2 { XCTAssertNil(group.rows.first?.context) }
        }
        XCTAssertEqual(groups.prefix(3).map { $0.rows.first?.badges }, [[.enteredByHand], [.enteredByHand], [.enteredByHand]])
        XCTAssertEqual(reopened.snapshot.patients.first { $0.id == first }, other)
        try await reopened.close()
    }
}
#endif
