import ErNoteDesign
import ErNoteKit

/// The template and prompt list (5.8.2): two groups in a fixed order, whatever order the core
/// returns. Default is shown as the core reports it, one per kind.
struct DefinitionsPresentation {
    struct Row: Identifiable {
        let definition: SavedPreference
        let title: String
        /// "Version 3 · Default". A prompt named differently from its kind leads with the kind.
        let detail: String
        var id: SavedPreference.ID { definition.id }
    }

    struct Group: Identifiable {
        enum ID: String {
            case templates, prompts

            /// What the add action opens. A prompt starts unnamed, so it can't be saved by accident.
            var blank: SavedPreference {
                switch self {
                case .templates: SavedPreference(section: "HPI", instructions: "")
                case .prompts: SavedPreference(section: "", instructions: "", kind: .custom)
                }
            }
        }

        let id: ID
        let title: String
        let empty: String
        let add: String
        let rows: [Row]
    }

    let storage: String
    let groups: [Group]

    init(_ definitions: [SavedPreference], availability: ServiceAvailability) {
        #if DEBUG
        storage = availability == .syntheticPreview
            ? "Synthetic preview. Changes are lost when the app closes." : Copy.Definitions.saved
        #else
        storage = Copy.Definitions.saved
        #endif
        let rows = definitions.sorted { Self.order($0) < Self.order($1) }.map(Self.row)
        groups = [
            Group(
                id: .templates, title: Copy.Definitions.templates, empty: Copy.Definitions.noTemplates,
                add: Copy.Definitions.addTemplate, rows: rows.filter { $0.definition.kind == .template }
            ),
            Group(
                id: .prompts, title: Copy.Definitions.prompts, empty: Copy.Definitions.noPrompts,
                add: Copy.Definitions.addPrompt, rows: rows.filter { $0.definition.kind != .template }
            )
        ]
    }

    private static let sections = ["hpi", "ros", "exam", "mdm", "disposition"]

    /// Templates in the note's order, prompts by kind, then by name. The ID settles equal names,
    /// so rows never trade places between two reads.
    private static func order(_ item: SavedPreference) -> (Int, String, String) {
        let rank = switch item.kind {
        case .template: sections.firstIndex(of: item.section.lowercased()) ?? sections.count
        case .admissionMessage: 0
        case .dischargeInstructions: 1
        case .custom: 2
        }
        return (rank, item.section.lowercased(), item.id.uuidString)
    }

    private static func row(_ item: SavedPreference) -> Row {
        // A template is stored under its section's short name, such as "ROS".
        let code = item.section.lowercased()
        let isSection = item.kind == .template && sections.contains(code)
        let kind: String? = switch item.kind {
        case .template: nil
        case .admissionMessage: Copy.Definitions.admissionMessage
        case .dischargeInstructions: Copy.Definitions.dischargeInstructions
        case .custom: Copy.Definitions.custom
        }
        return Row(
            definition: item, title: isSection ? Copy.Section.title(code) : item.section,
            detail: [
                kind?.lowercased() == code ? nil : kind, Copy.Definitions.version(item.version),
                item.isDefault ? Copy.Definitions.isDefault : nil
            ].compactMap { $0 }.joined(separator: " · ")
        )
    }
}
