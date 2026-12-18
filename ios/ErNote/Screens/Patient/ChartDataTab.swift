import SwiftUI
import ErNoteDesign
import ErNoteKit

/// A context entry that has not been saved.
struct ContextDraft: Equatable {
    var category = ContextCategory.history
    var text = ""
}

/// What is on the chart, then the two entry forms. 5.6 replaces the rows and the forms.
struct ChartDataTab: View {
    @ObservedObject var model: WorkspaceModel
    let patient: PatientView
    @Binding var draft: ContextDraft

    var body: some View {
        Text("EMR disconnected • manual and synthetic context only")
            .typeRole(.meta)
            .foregroundStyle(Palette.Ink.secondary)

        if !patient.objectiveItems.isEmpty || !patient.dataReviewed.isEmpty || !patient.context.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.Space.md) {
                ForEach(patient.objectiveItems, id: \.id) { item in
                    entry { Text(item.summary).typeRole(.body) }
                }
                ForEach(Array(patient.dataReviewed.enumerated()), id: \.offset) { _, text in
                    entry { Text(text).typeRole(.body) }
                }
                ForEach(patient.context) { item in entry { contextRow(item) } }
            }
        }

        VStack(alignment: .leading, spacing: Metrics.Space.lg) {
            ActionErrors(model: model, actions: [.context(patient.id), .objective(patient.id)])
            contextEntry
            ObjectiveEntry(model: model, patientID: patient.id)
        }
        .id(PatientWorkspace.Anchor.entry)
    }

    private func entry<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            content()
                .foregroundStyle(Palette.Ink.primary)
                .accessibilityElement(children: .combine)
            Rectangle().fill(Palette.Line.hairline).frame(height: Metrics.Stroke.hairline)
        }
    }

    private func contextRow(_ item: ContextItem) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
            Text(item.category.rawValue.capitalized).typeRole(.headline)
            Text(item.text).typeRole(.body)
            Text(item.source).typeRole(.meta)
            if let observed = item.observedAt {
                Text(observed, style: .date).typeRole(.meta)
            } else {
                Text("Clinical time unverified").typeRole(.meta)
            }
            if item.isStale { Text("Stale context").typeRole(.meta) }
            if item.needsReview { Text("Needs review").typeRole(.meta) }
        }
    }

    private var contextEntry: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            Text("Add manual context").typeRole(.title).accessibilityAddTraits(.isHeader)
            LabeledContent {
                Picker("Category", selection: $draft.category) {
                    ForEach(ContextCategory.allCases, id: \.self) { value in
                        Text(value.rawValue.capitalized).tag(value)
                    }
                }
                .tint(Palette.Accent.text)
            } label: {
                Text("Category").typeRole(.body).accessibilityHidden(true)
            }
            .frame(minHeight: Metrics.Control.minimum)
            MultilineField("Manual context", text: $draft.text)
            ActionButton("Add context", kind: .secondary) {
                let item = ContextItem(
                    category: draft.category,
                    text: draft.text,
                    source: "Clinician supplied — entered now; clinical time unverified",
                    observedAt: nil,
                    needsReview: true
                )
                Task {
                    await model.replaceContext(patient.context + [item], for: patient.id)
                    if model.snapshot.patients.first(where: { $0.id == patient.id })?
                        .context.contains(where: { $0.id == item.id }) == true {
                        draft.text = ""
                    }
                }
            }
            .disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

@MainActor
private struct ObjectiveEntry: View {
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    @State private var name = ""
    @State private var value = ""
    @State private var unit = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            Text("Add manual lab").typeRole(.title).accessibilityAddTraits(.isHeader)
            LabeledField("Lab name", text: $name)
            LabeledField("Value", text: $value, isMeasured: true, keyboard: .numbersAndPunctuation)
            LabeledField("Unit", text: $unit, isMeasured: true)
            ActionButton("Save lab", kind: .secondary) {
                guard let number = Double(value) else { return }
                Task {
                    await model.recordObjective(
                        .lab(name: name, value: number, unit: unit, abnormal: false), for: patientID
                    )
                }
            }
            .disabled(name.isEmpty || value.isEmpty || unit.isEmpty)
        }
    }
}
