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

    func action(for id: UUID) -> WorkspaceModel.Action {
        if case .context = self { return .context(id) }
        return .objective(id)
    }
}

struct ClinicalEntryDraft {
    typealias Words = Copy.Clinical

    enum Category: CaseIterable, Identifiable {
        case lab, imaging, vital, medication, diagnosis, reviewed, context
        var id: Self { self }

        var token: DataCategoryToken {
            switch self {
            case .lab: .lab
            case .imaging: .imaging
            case .vital: .vital
            case .medication: .medication
            case .diagnosis: .diagnosis
            case .reviewed: .dataReviewed
            case .context: .history
            }
        }

        var title: String {
            switch self {
            case .lab: Words.lab
            case .reviewed: Words.review
            case .context: Copy.Context.title
            default: token.title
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
            }
        }

        var fields: [Field] {
            switch self {
            case .lab: [.labName, .value, .unit]
            case .imaging: [.modality, .bodyPart, .impression]
            case .vital: [.value, .unit]
            case .medication: [.name, .dose, .route, .frequency]
            case .diagnosis: [.diagnosis, .code]
            case .reviewed: [.entry]
            case .context: [.entry, .source]
            }
        }
    }

    enum Field {
        case labName, value, unit, modality, bodyPart, impression
        case name, dose, route, frequency, diagnosis, code, entry, source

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
            }
        }

        // Match er-device's UTF-8 limits. The core remains authoritative.
        var byteLimit: Int? {
            switch self {
            case .unit, .modality, .code: 64
            case .route: 128
            case .labName, .bodyPart, .name, .dose, .frequency, .source: 256
            case .diagnosis: 2_048
            case .entry: 8_192
            case .impression: 16_384
            case .value: nil
            }
        }

        var required: Bool { ![.dose, .route, .frequency, .code].contains(self) }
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
        if let observedAt, !(Date(timeIntervalSince1970: 0)...(original?.enteredAt ?? .now)).contains(observedAt) {
            return Copy.Failure.invalidInput.message
        }
        var check = FormCheck()
        for field in category.fields {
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
        case .context:
            return .context(ContextItem(
                id: original?.id ?? UUID(), category: contextCategory, text: self[.entry],
                source: trimmed(.source), observedAt: observedAt, enteredAt: original?.enteredAt ?? .now,
                version: original?.version ?? 0, needsReview: !reviewed, isStale: original?.isStale ?? false
            ))
        }
    }
}
