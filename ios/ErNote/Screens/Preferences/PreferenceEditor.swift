import ErNoteDesign
import ErNoteKit
import SwiftUI

/// Writes one section template or saved prompt (5.8.3). Typing stays here until Save, which adds
/// a version. Nothing in this sheet runs generation or touches a note.
struct PreferenceEditor: View {
    private enum Work { case save, duplicate, restore }

    @ObservedObject var model: WorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The saved version these fields started from. Restore and Duplicate replace it.
    @State private var original: SavedPreference
    @State private var draft: DefinitionDraft
    /// Oldest first. Nil until they are read.
    @State private var versions: [SavedPreference]?
    @State private var shown: UInt64?
    @State private var outcome: String?
    @State private var work: Work?
    @State private var confirmDiscard = false

    init(model: WorkspaceModel, preference: SavedPreference) {
        self.model = model
        _original = State(initialValue: preference)
        _draft = State(initialValue: DefinitionDraft(preference))
    }

    private var isNew: Bool { original.version == 0 }
    private var isTemplate: Bool { original.kind == .template }
    private var isDirty: Bool { draft.isDirty(from: original) }
    private var strip: LiveStrip {
        LiveStrip(model: model, discardPrompt: isDirty ? Copy.Definitions.discard : nil)
    }

    var body: some View {
        let issue = work == nil ? draft.issue(from: original) : nil
        SheetScaffold(
            title: Copy.Definitions.editorTitle(isTemplate: isTemplate, isNew: isNew),
            dock: ActionDock(
                primary: DockAction(
                    Copy.Definitions.save(version: original.version + 1), isEnabled: issue == nil,
                    isWorking: work == .save, action: save
                ),
                caption: typeSize.isAccessibilitySize ? nil : issue, pinnedCaption: issue
            ),
            // After a copy or a restore there is nothing left to cancel, until the next change.
            close: outcome != nil && !isDirty ? .done : .cancel,
            onCancel: { if isDirty { confirmDiscard = true } else { dismiss() } },
            banner: { strip }
        ) {
            if let outcome { StatusBanner(.success, title: outcome) }
            ActionErrors(model: model, actions: [.preference(original.id)])
            Text(Copy.Definitions.effect)
                .typeRole(.meta)
                .foregroundStyle(Palette.Ink.secondary)
            scope
            LabeledField(Copy.Definitions.name, text: $draft.name, error: draft.nameError, wraps: true)
                .submitLabel(.done)
            MultilineField(Copy.Definitions.instructions, text: $draft.instructions, error: draft.instructionsError)
            ToggleRow(
                Copy.Definitions.isDefault,
                detail: draft.defaultDetail(original, among: model.snapshot.preferences), isOn: $draft.isDefault
            )
            if !isNew { saved }
        }
        // A copy or a restored version is other text: open it from the top.
        .id("\(original.id)-\(original.version)")
        .disabled(work != nil)
        .interactiveDismissDisabled(work != nil || isDirty)
        .confirmationDialog(Copy.Definitions.discard, isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(Copy.Clinical.discardAction, role: .destructive) { dismiss() }
        }
        .task(id: original) { await readVersions() }
    }

    // MARK: Section or kind

    private struct Scope: Hashable, Identifiable {
        let kind: PreferenceKind
        let section: TemplateSection?
        var title: String { DefinitionsPresentation.scope(kind, section: section) ?? "" }
        var id: Self { self }
    }

    private var scopes: [Scope] {
        isTemplate
            ? TemplateSection.allCases.map { Scope(kind: .template, section: $0) }
            : PreferenceKind.allCases.filter { $0 != .template }.map { Scope(kind: $0, section: nil) }
    }

    private var chosen: Binding<Scope> {
        Binding { Scope(kind: draft.kind, section: draft.section) } set: {
            draft.kind = $0.kind
            draft.section = $0.section
        }
    }

    @ViewBuilder private var scope: some View {
        let label = isTemplate ? Copy.Definitions.section : Copy.Definitions.kind
        if isNew, typeSize.isAccessibilitySize {
            // The system menu cuts a title that wraps at these sizes, so every choice is a row.
            VStack(alignment: .leading, spacing: Metrics.Space.sm) {
                Text(label).typeRole(.headline).accessibilityAddTraits(.isHeader)
                RowGroup(scopes) { option in
                    ChoiceRow(
                        title: option.title, accessory: .selection(isSelected: option == chosen.wrappedValue),
                        isGrouped: true
                    ) { chosen.wrappedValue = option }
                }
            }
        } else if isNew {
            HStack(spacing: Metrics.Space.sm) {
                Text(label)
                    .typeRole(.body)
                    .foregroundStyle(Palette.Ink.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                Picker(label, selection: chosen) {
                    ForEach(scopes) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(Palette.Accent.text)
                .frame(minHeight: Metrics.Control.minimum)
                .accessibilityIdentifier("definitionScope")
            }
        } else if let value = DefinitionsPresentation.scope(original.kind, section: original.section) {
            VStack(alignment: .leading, spacing: 0) {
                KeyValueList([KeyValueItem(label, value)])
                Text(Copy.Definitions.kindFixed)
                    .typeRole(.meta)
                    .foregroundStyle(Palette.Ink.secondary)
            }
        }
    }

    // MARK: Duplicate and versions

    @ViewBuilder private var saved: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            ActionButton(
                Copy.Definitions.duplicate, symbol: .copy, kind: .secondary, isWorking: work == .duplicate,
                action: duplicate
            )
            .disabled(isDirty)
            if isDirty {
                Text(Copy.Definitions.unsaved).typeRole(.meta).foregroundStyle(Palette.Ink.secondary)
            }
        }
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            Text(Copy.Definitions.versions).typeRole(.headline).accessibilityAddTraits(.isHeader)
            if let error = model.errors[.preferenceVersions(original.id)] {
                StatusBanner(
                    .critical, title: error,
                    primaryAction: .init(Copy.Common.tryAgain) { Task { await readVersions() } }
                )
            } else if let versions {
                RowGroup(DefinitionVersions(versions, isDirty: isDirty).rows) { row in
                    ChoiceRow(title: row.title, detail: row.detail, isGrouped: true) { shown = row.id }
                        .accessibilityIdentifier("definitionVersion.\(row.id)")
                }
            } else {
                ProgressView(Copy.Definitions.readingVersions).frame(maxWidth: .infinity)
            }
        }
        .navigationDestination(item: $shown) { version($0) }
    }

    /// One version as it was saved. The old text is read before it is restored.
    @ViewBuilder private func version(_ number: UInt64) -> some View {
        if let row = DefinitionVersions(versions ?? [], isDirty: isDirty).rows.first(where: { $0.id == number }) {
            ScreenScaffold(
                title: row.title,
                dock: row.isCurrent ? nil : ActionDock(
                    primary: DockAction(
                        Copy.Definitions.restore(number), isEnabled: row.restoreBlock == nil,
                        isWorking: work == .restore
                    ) { restore(number) },
                    caption: row.restoreBlock ?? Copy.Definitions.restoreEffect(original.version + 1)
                ),
                banner: { strip }
            ) {
                ActionErrors(model: model, actions: [.preference(original.id)])
                NoteSectionCard(
                    DefinitionsPresentation.title(row.item), text: row.item.instructions, source: row.detail
                )
            }
            .navigationBarBackButtonHidden(work != nil)
            .disabled(work != nil)
        }
    }

    // MARK: Commands

    private func readVersions() async {
        guard !isNew else { return }
        if let read = await model.preferenceVersions(for: original.id) { versions = read }
    }

    private func save() {
        guard draft.issue(from: original) == nil else { return }
        run(.save) {
            guard let saved = await model.savePreference(draft.saving(original)) else { return }
            dismiss()
            announce(Copy.Definitions.savedVersion(saved.version))
        }
    }

    private func duplicate() {
        let name = DefinitionDraft.copyName(of: original, among: model.snapshot.preferences)
        run(.duplicate) {
            let source = DefinitionsPresentation.title(original)
            guard let copy = await model.duplicatePreference(original, name: name) else { return }
            open(copy, saying: Copy.Definitions.duplicated(source))
        }
    }

    private func restore(_ version: UInt64) {
        run(.restore) {
            guard let restored = await model.restorePreference(original, version: version) else { return }
            open(restored, saying: Copy.Definitions.restored(version, as: restored.version))
        }
    }

    private func run(_ kind: Work, _ command: @escaping () async -> Void) {
        guard work == nil else { return }
        work = kind
        outcome = nil
        Task {
            await command()
            work = nil
        }
    }

    /// Carries on from what was just saved, so the next Save expects the right version.
    private func open(_ item: SavedPreference, saying words: String) {
        shown = nil
        versions = nil
        original = item
        draft = DefinitionDraft(item)
        outcome = words
        announce(words)
    }

    private func announce(_ words: String) { AccessibilityNotification.Announcement(words).post() }
}

#if DEBUG
@MainActor
private func editorPreview(_ name: String?, _ group: DefinitionsPresentation.Group.ID = .templates) -> some View {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: .savedDefinitions))
    let item = model.snapshot.preferences.first { $0.name == name } ?? group.blank
    return PreferenceEditor(model: model, preference: item).designRoot()
}

#Preview("New template") { editorPreview(nil) }
#Preview("New prompt") { editorPreview(nil, .prompts) }
#Preview("Saved, four versions") { editorPreview("MDM") }
#Preview("Prompt, largest text") { editorPreview("Work note").dynamicTypeSize(.accessibility5) }
#Preview("Versions can't be read") {
    let item = SavedPreference(name: "Concise HPI", section: .hpi, instructions: "Synthetic", version: 2)
    return PreferenceEditor(model: WorkspaceModel(service: UnavailableDeviceService()), preference: item).designRoot()
}
#endif
