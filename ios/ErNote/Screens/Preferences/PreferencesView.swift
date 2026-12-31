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
