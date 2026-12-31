import ErNoteDesign
import ErNoteKit

/// The template and prompt list (5.8.2): two groups in a fixed order, whatever order the core
/// returns. Default is shown as the core reports it: one per section, and one per kind of prompt.
struct DefinitionsPresentation {
    struct Row: Identifiable {
        let definition: SavedPreference
        let title: String
        /// "HPI · Version 3 · Default". A name that already gives the section or kind isn't repeated.
        let detail: String
        var id: SavedPreference.ID { definition.id }
    }

    struct Group: Identifiable {
        enum ID: String {
            case templates, prompts

            /// What the add action opens. It starts unnamed, so it can't be saved by accident.
            var blank: SavedPreference {
                switch self {
                case .templates: SavedPreference(name: "", section: .hpi, instructions: "")
                case .prompts: SavedPreference(name: "", instructions: "", kind: .custom)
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

    /// Templates in the note's order, prompts by kind, then by name. The ID settles equal names,
    /// so rows never trade places between two reads.
    private static func order(_ item: SavedPreference) -> (Int, String, String) {
        let rank = switch item.kind {
        case .template: item.section.flatMap { TemplateSection.allCases.firstIndex(of: $0) } ?? TemplateSection.allCases.count
        case .admissionMessage: 0
        case .dischargeInstructions: 1
        case .custom: 2
        }
        return (rank, title(item).lowercased(), item.id.uuidString)
    }

    /// The name. A template saved before 5.8.3 is named by its section's code, such as "ROS",
    /// and reads as that section's title.
    static func title(_ item: SavedPreference) -> String {
        guard let section = item.section, item.name.lowercased() == section.rawValue else { return item.name }
        return Copy.Section.title(section.rawValue)
    }

    /// What it shapes: a template's section, or a prompt's kind.
    static func scope(_ kind: PreferenceKind, section: TemplateSection?) -> String? {
        switch kind {
        case .template: section.map { Copy.Section.title($0.rawValue) }
        case .admissionMessage: Copy.Definitions.admissionMessage
        case .dischargeInstructions: Copy.Definitions.dischargeInstructions
        case .custom: Copy.Definitions.custom
        }
    }

    private static func row(_ item: SavedPreference) -> Row {
        let title = title(item)
        let scope = scope(item.kind, section: item.section)
        return Row(
            definition: item, title: title,
            detail: [
                scope?.lowercased() == title.lowercased() ? nil : scope, Copy.Definitions.version(item.version),
                item.isDefault ? Copy.Definitions.isDefault : nil
            ].compactMap { $0 }.joined(separator: " · ")
        )
    }
}
