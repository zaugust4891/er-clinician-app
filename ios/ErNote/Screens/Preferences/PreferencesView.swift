import Foundation
import SwiftUI
import ErNoteDesign
import ErNoteKit

/// Section templates and saved prompts, behind Settings (5.8.2). A row opens the editor.
@MainActor
struct PreferencesView: View {
    @ObservedObject var model: WorkspaceModel
    let router: Router

    var body: some View {
        let list = DefinitionsPresentation(model.snapshot.preferences, availability: model.availability)
        ScreenScaffold(title: Copy.Settings.definitions) {
            Text(list.storage)
                .typeRole(.meta)
                .foregroundStyle(Palette.Ink.secondary)
                .accessibilityIdentifier("definitionStorage")
            ForEach(list.groups) { group in section(group) }
        }
    }

    private func section(_ group: DefinitionsPresentation.Group) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            Text(group.title).typeRole(.headline).accessibilityAddTraits(.isHeader)
            if group.rows.isEmpty {
                Text(group.empty).typeRole(.body).foregroundStyle(Palette.Ink.secondary)
            } else {
                RowGroup(group.rows) { row in
                    ChoiceRow(title: row.title, detail: row.detail, isGrouped: true) { edit(row.definition) }
                        .accessibilityIdentifier("definition.\(group.id.rawValue)")
                }
            }
            ActionButton(group.add, symbol: .add, kind: .secondary) { edit(group.id.blank) }
        }
    }

    private func edit(_ definition: SavedPreference) {
        model.clearError(.preference(definition.id))
        router.sheet = .preference(definition)
    }
}

#if DEBUG
@MainActor
private func definitionsPreview(_ scenario: FixtureDeviceService.Scenario) -> some View {
    let model = WorkspaceModel(service: FixtureDeviceService(scenario: scenario, referenceDate: .now))
    return NavigationStack {
        PreferencesView(model: model, router: Router())
            .safeAreaInset(edge: .top, spacing: 0) { LiveStrip(model: model) }
    }
    .designRoot()
}

#Preview("Saved") { definitionsPreview(.savedDefinitions) }
#Preview("None yet, recording") { definitionsPreview(.fivePatients) }
#Preview("Largest text") { definitionsPreview(.savedDefinitions).dynamicTypeSize(.accessibility5) }
#endif

@MainActor
struct PreferenceEditor: View {
    @ObservedObject var model: WorkspaceModel
    @Environment(\.dismiss) private var dismiss
    private let preferenceID: UUID
    private let version: UInt64
    @State private var kind: PreferenceKind
    @State private var section: String
    @State private var instructions: String
    @State private var isDefault: Bool

    init(model: WorkspaceModel, preference: SavedPreference) {
        self.model = model
        preferenceID = preference.id
        version = preference.version
        _kind = State(initialValue: preference.kind)
        _section = State(initialValue: preference.section)
        _instructions = State(initialValue: preference.instructions)
        _isDefault = State(initialValue: preference.isDefault)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Definition type", selection: $kind) {
                    ForEach(PreferenceKind.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                }.disabled(version > 0)
                if kind == .template {
                    Picker("Section", selection: $section) {
                        ForEach(["HPI", "ROS", "Exam", "MDM", "Disposition"], id: \.self) { Text($0).tag($0) }
                    }
                } else { TextField("Prompt name", text: $section) }
                Text("Examples: HPI, MDM, Admission message, Discharge instructions.")
                    .typeRole(.meta)
                TextEditor(text: $instructions)
                    .frame(minHeight: 180)
                    .accessibilityLabel("Preference instructions")
                Toggle("Preferred", isOn: $isDefault)
                Text("Saving a prompt does not run generation or change a note.")
                    .typeRole(.meta)
                if let error = model.errors[.preference(preferenceID)] {
                    StatusBanner(.critical, title: error)
                }
            }
            .navigationTitle("Edit preference")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let preference = SavedPreference(
                            id: preferenceID, section: section,
                            instructions: instructions, isDefault: isDefault, version: version, kind: kind
                        )
                        Task {
                            await model.savePreference(preference)
                            if model.errors[.preference(preferenceID)] == nil {
                                dismiss()
                            }
                        }
                    }
                    .disabled(
                        section.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
        }
    }
}
