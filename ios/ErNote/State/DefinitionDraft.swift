import ErNoteDesign
import ErNoteKit
import Foundation

/// What the template and prompt editor holds until Save (5.8.3), and why it can't save yet.
struct DefinitionDraft: Equatable {
    typealias Words = Copy.Definitions

    var name: String
    var section: TemplateSection?
    var kind: PreferenceKind
    var instructions: String
    var isDefault: Bool

    init(_ item: SavedPreference) {
        name = DefinitionsPresentation.title(item)
        section = item.section
        kind = item.kind
        instructions = item.instructions
        isDefault = item.isDefault
    }

    /// Whether closing the editor would lose something. An empty new form has nothing to lose.
    func isDirty(from original: SavedPreference) -> Bool {
        original.version == 0 ? !(name + instructions).isEmpty : self != DefinitionDraft(original)
    }

    // er-device counts UTF-8 bytes and refuses NUL. Pasted text is never cut to fit.
    var nameError: String? { Self.error(name, limit: 128) }
    var instructionsError: String? { Self.error(instructions, limit: 8_192) }

    private static func error(_ value: String, limit: Int) -> String? {
        if value.utf8.contains(0) { return Copy.AddPatient.invalidCharacter }
        return value.utf8.count > limit ? Copy.Clinical.shorten : nil
    }

    /// Why Save is off.
    func issue(from original: SavedPreference) -> String? {
        var check = FormCheck()
        check.require(Words.name.lowercased(), name)
        check.require(Words.instructions.lowercased(), instructions)
        return check.caption ?? nameError ?? instructionsError
            ?? (original.version > 0 && !isDirty(from: original) ? Copy.Note.editUnchanged : nil)
    }

    /// The command: the version the editor opened, with these fields.
    func saving(_ original: SavedPreference) -> SavedPreference {
        SavedPreference(
            id: original.id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), section: section,
            instructions: instructions, isDefault: isDefault, version: original.version, kind: kind,
            archived: original.archived
        )
    }

    /// Under the switch: what one default covers, or which one this save takes over from.
    func defaultDetail(_ original: SavedPreference, among saved: [SavedPreference]) -> String {
        let item = saving(original)
        if isDefault, let other = saved.first(where: { $0.id != item.id && $0.isDefault && $0.sharesDefault(with: item) }) {
            return Words.replaces(DefinitionsPresentation.title(other))
        }
        return Words.defaultScope(isTemplate: kind == .template)
    }

    /// "Concise HPI copy", then "Concise HPI copy 2" while that name is taken. A long name is
    /// cut so that the core accepts the copy.
    static func copyName(of item: SavedPreference, among saved: [SavedPreference]) -> String {
        let taken = Set(saved.map { DefinitionsPresentation.title($0).lowercased() })
        var base = DefinitionsPresentation.title(item)
        while Words.copyName(base).utf8.count > 120 { base.removeLast() }
        let name = Words.copyName(base)
        guard taken.contains(name.lowercased()) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0.lowercased()) } ?? name
    }
}

/// The version list under the editor, newest first.
struct DefinitionVersions {
    struct Row: Identifiable, Equatable {
        let item: SavedPreference
        let title: String
        /// "Current", "Only the default changed" or the name it had then. Nil for none of these.
        let detail: String?
        /// Why it can't be restored. Nil for the current version, which offers no Restore.
        let restoreBlock: String?
        let isCurrent: Bool
        var id: UInt64 { item.version }
    }

    let rows: [Row]

    /// - Parameter versions: Oldest first, as the core returns them.
    init(_ versions: [SavedPreference], isDirty: Bool) {
        // By title: "MDM", as saved before 5.8.3, is the name the editor now writes in full.
        let title = DefinitionsPresentation.title
        func same(_ one: SavedPreference, _ other: SavedPreference) -> Bool {
            title(one) == title(other) && one.instructions == other.instructions
        }
        rows = versions.enumerated().reversed().map { index, item in
            let isCurrent = index == versions.count - 1
            let current = versions[versions.count - 1]
            let detail = [
                isCurrent ? Copy.Definitions.current : nil,
                index > 0 && same(item, versions[index - 1]) ? Copy.Definitions.defaultOnly : nil,
                title(item) == title(current) ? nil : title(item)
            ].compactMap { $0 }
            return Row(
                item: item, title: Copy.Definitions.version(item.version),
                detail: detail.isEmpty ? nil : detail.joined(separator: " · "),
                restoreBlock: isCurrent ? nil : isDirty ? Copy.Definitions.unsaved
                    : same(item, current) ? Copy.Definitions.restoreSame : nil,
                isCurrent: isCurrent
            )
        }
    }
}
