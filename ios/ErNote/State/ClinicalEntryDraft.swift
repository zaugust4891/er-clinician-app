import ErNoteDesign
import ErNoteKit
import Foundation

/// One validated command for the visit shown in the sheet.
enum ClinicalEntry: Equatable {
    case objective(ObjectiveInput)
    case medication(MedicationInput)
    case diagnosis(String, code: String?, primary: Bool)
    case reviewed(String)
    case context(ContextItem)
    case disposition(DispositionInput)

    func action(for id: UUID) -> WorkspaceModel.Action {
        if case .context = self { return .context(id) }
        return .objective(id)
    }
}

struct ClinicalEntryDraft {
    typealias Words = Copy.Clinical

    enum Category: CaseIterable, Identifiable {
        case lab, imaging, vital, medication, diagnosis, reviewed, context, disposition
        var id: Self { self }

        var symbol: Symbol {
            switch self {
            case .lab: .lab
            case .imaging: .imaging
            case .vital: .vital
            case .medication: .medication
            case .diagnosis: .diagnosis
            case .reviewed: .dataReviewed
            case .context: .history
            case .disposition: .disposition
            }
        }

        var title: String {
            switch self {
            case .lab: Words.lab
            case .reviewed: Words.review
            case .context: Copy.Context.title
            case .imaging: DataCategoryToken.imaging.title
            case .vital: DataCategoryToken.vital.title
            case .medication: DataCategoryToken.medication.title
            case .diagnosis: DataCategoryToken.diagnosis.title
            case .disposition: Copy.Overview.disposition
            }
        }

        var saveTitle: String {
            switch self {
            case .lab: Words.saveLab
            case .imaging: Words.saveImaging
            case .vital: Words.saveVital
            case .medication: Words.saveMedication
            case .diagnosis: Words.saveDiagnosis
            case .reviewed: Words.saveReview
            case .context: Copy.Context.save
            case .disposition: Copy.Disposition.save
            }
        }
    }

    enum Disposition: String, CaseIterable, Identifiable {
        case discharge, admit, transfer, ama, lwbs
        var id: Self { self }

        var symbol: Symbol {
            switch self {
            case .discharge: .dispositionDischarge
            case .admit: .dispositionAdmit
            case .transfer: .dispositionTransfer
            case .ama: .dispositionAMA
            case .lwbs: .dispositionLWBS
            }
        }

        var detail: String? {
            switch self {
            case .ama: Copy.Disposition.amaDetail
            case .lwbs: Copy.Disposition.lwbsDetail
            default: nil
            }
        }
    }

    var fields: [Field] {
        switch category {
        case .lab: [.labName, .value, .unit]
        case .imaging: [.modality, .bodyPart, .impression]
        case .vital: [.value, .unit]
        case .medication: [.name, .dose, .route, .frequency]
        case .diagnosis: [.diagnosis, .code]
        case .reviewed: [.entry]
        case .context: [.entry, .source]
        case .disposition:
            switch disposition {
            case .discharge: [.instructions, .followUp]
            case .admit: [.service, .bed]
            case .transfer: [.destination, .reason]
            case .ama, .lwbs, nil: []
            }
        }
    }

    enum Field {
        case labName, value, unit, modality, bodyPart, impression
        case name, dose, route, frequency, diagnosis, code, entry, source
        case instructions, followUp, service, bed, destination, reason

        var title: String {
            switch self {
            case .labName: Words.labName
            case .value: Words.value
            case .unit: Words.unit
            case .modality: Words.modality
            case .bodyPart: Words.bodyPart
            case .impression: Words.impression
            case .name: Words.name
            case .dose: Words.dose
            case .route: Words.route
            case .frequency: Words.frequency
            case .diagnosis: DataCategoryToken.diagnosis.title
            case .code: Words.code
            case .entry: Words.entry
            case .source: Copy.Context.source
            case .instructions: Copy.Disposition.instructions
            case .followUp: Copy.Disposition.followUp
            case .service: Copy.Disposition.service
            case .bed: Copy.Disposition.bed
            case .destination: Copy.Disposition.destination
            case .reason: Copy.Disposition.reason
            }
        }

        // Match er-device's UTF-8 limits. The core remains authoritative.
        var byteLimit: Int? {
            switch self {
            case .unit, .modality, .code: 64
            case .route: 128
            case .labName, .bodyPart, .name, .dose, .frequency, .source, .service, .bed, .destination: 256
            case .diagnosis, .followUp, .reason: 2_048
            case .entry, .instructions: 8_192
            case .impression: 16_384
            case .value: nil
            }
        }

        var required: Bool { ![.dose, .route, .frequency, .code, .followUp, .bed, .reason].contains(self) }
    }

    static let vitals: [(kind: VitalKind, title: String)] = [
        (.heartRate, Words.heartRate), (.systolic, Words.systolic), (.diastolic, Words.diastolic),
        (.respiratoryRate, Words.respiratoryRate), (.temperature, Words.temperature),
        (.spO2, Words.oxygen), (.pain, Words.pain)
    ]
    static let starts = [Words.consulted, Words.ordered, Words.prior, Words.family]

    let category: Category
    var text: [Field: String] = [:]
    var flagged = false
    var vital = VitalKind.heartRate
    var medicationKind = MedicationKindDto.administeredInEd
    var administeredAt = Date.now
    var contextCategory = ContextCategory.history
    var reviewed = false
    var observedAt: Date?
    var original: ContextItem?
    var disposition: Disposition?

    static func editing(_ item: ContextItem) -> Self {
        Self(category: .context, text: [.entry: item.text, .source: item.source],
             contextCategory: item.category, reviewed: !item.needsReview,
             observedAt: item.observedAt, original: item)
    }

    subscript(_ field: Field) -> String {
        get { text[field, default: ""] }
        set { text[field] = newValue }
    }

    mutating func appendStart(_ start: String) {
        let existing = text[.entry, default: ""]
        let separator = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
        text[.entry] = existing + separator + start + " "
    }

    private func trimmed(_ field: Field) -> String {
        text[field, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var number: Double? {
        let separator = Locale.current.decimalSeparator ?? "."
        let input = trimmed(.value).replacingOccurrences(of: separator, with: ".")
        guard input.allSatisfy({ "0123456789.+-eE".contains($0) }),
              let value = Double(input), value.isFinite else { return nil }
        return value
    }

    func error(_ field: Field) -> String? {
        let value = text[field, default: ""]
        if value.utf8.contains(0) { return Copy.AddPatient.invalidCharacter }
        let limit = category == .context && field == .entry ? 16_384 : field.byteLimit
        if let limit, value.utf8.count > limit { return Words.shorten }
        if field == .value, !trimmed(field).isEmpty, number == nil { return Words.number }
        return nil
    }

    var issue: String? {
        if category == .disposition && disposition == nil { return Copy.Disposition.choose }
        if let observedAt, !(Date(timeIntervalSince1970: 0)...(original?.enteredAt ?? .now)).contains(observedAt) {
            return Copy.Failure.invalidInput.message
        }
        var check = FormCheck()
        for field in fields {
            if let error = error(field) { return error }
            if field.required { check.require(field.title.lowercased(), text[field, default: ""]) }
        }
        return check.caption
    }

    var command: ClinicalEntry? {
        guard issue == nil else { return nil }
        switch category {
        case .lab:
            guard let number else { return nil }
            return .objective(.lab(name: trimmed(.labName), value: number, unit: trimmed(.unit), abnormal: flagged))
        case .imaging:
            return .objective(.imaging(modality: trimmed(.modality), bodyPart: trimmed(.bodyPart),
                                       impression: trimmed(.impression), critical: flagged))
        case .vital:
            guard let number else { return nil }
            return .objective(.vital(kind: vital, value: number, unit: trimmed(.unit)))
        case .medication:
            let route = trimmed(.route)
            return .medication(MedicationInput(
                name: trimmed(.name), dose: trimmed(.dose), route: route.isEmpty ? nil : route,
                kind: medicationKind, frequency: trimmed(.frequency),
                administeredAtMs: Int64(administeredAt.timeIntervalSince1970 * 1_000)
            ))
        case .diagnosis:
            let code = trimmed(.code)
            return .diagnosis(trimmed(.diagnosis), code: code.isEmpty ? nil : code, primary: flagged)
        case .reviewed:
            return .reviewed(trimmed(.entry))
        case .disposition:
            func optional(_ field: Field) -> String? {
                let value = trimmed(field)
                return value.isEmpty ? nil : value
            }
            switch disposition {
            case .discharge:
                return .disposition(.discharge(instructions: trimmed(.instructions), followUp: optional(.followUp)))
            case .admit:
                return .disposition(.admit(service: trimmed(.service), bed: optional(.bed)))
            case .transfer:
                return .disposition(.transfer(destination: trimmed(.destination), reason: optional(.reason)))
            case .ama: return .disposition(.ama)
            case .lwbs: return .disposition(.lwbs)
            case nil: return nil
            }
        case .context:
            return .context(ContextItem(
                id: original?.id ?? UUID(), category: contextCategory, text: self[.entry],
                source: trimmed(.source), observedAt: observedAt, enteredAt: original?.enteredAt ?? .now,
                version: original?.version ?? 0, needsReview: !reviewed, isStale: original?.isStale ?? false,
                isCorrected: original?.isCorrected ?? false
            ))
        }
    }
}
