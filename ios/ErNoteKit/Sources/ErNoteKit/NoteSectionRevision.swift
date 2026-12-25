import Foundation

/// The visit and section as opened. Reviewed entries and disposition can supply
/// the first draft without a section version, so compare their text too.
public struct NoteSectionRevision: Equatable, Identifiable, Sendable {
    public static let order = ["hpi", "ros", "exam", "results", "mdm", "disposition"]
    public let patientID: UUID
    public let id: String
    public let section: NoteSectionDto?
    public let text: String

    public init(_ id: String, in patient: PatientView) {
        patientID = patient.id
        self.id = id
        section = patient.sections.first { $0.section == id }
        func nonblank(_ value: String?) -> String? {
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return value
        }
        if let content = nonblank(section?.content) {
            text = content
        } else {
            switch id {
            case "results": text = patient.dataReviewed.compactMap(nonblank).joined(separator: "\n")
            case "disposition": text = nonblank(patient.dispositionText) ?? nonblank(patient.disposition) ?? ""
            default: text = ""
            }
        }
    }

    public func accepts(_ replacement: String) -> Bool {
        replacement != text && !replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
