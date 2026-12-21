import SwiftUI
import ErNoteDesign
import ErNoteKit

/// A context entry that has not been saved.
struct ContextDraft: Equatable {
    var expanded = false
    var category = ContextCategory.history
    var text = ""
}

/// The chart by category. Manual context stays available until 5.6.4.
struct ChartDataTab: View {
    @ObservedObject var model: WorkspaceModel
    let patient: PatientView
    @Binding var draft: ContextDraft

    var body: some View {
        let chart = ChartDataPresentation(patient)
        if chart.groups.isEmpty {
            EmptyState(symbol: .lab, title: Copy.Chart.emptyTitle, message: Copy.Chart.emptyMessage)
        } else {
            ForEach(chart.groups) { group in
                section(group)
            }
        }

        if patient.phase != .signed {
            ActionErrors(model: model, actions: [.context(patient.id)])
            DisclosureGroup("Add manual context", isExpanded: $draft.expanded) {
                contextEntry
            }
            .tint(Palette.Accent.text)
            .frame(minHeight: Metrics.Control.minimum)
        }
    }

    private func section(_ group: ChartDataPresentation.Group) -> some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.Space.sm) {
                Text(group.title)
                    .typeRole(.title)
                    .foregroundStyle(Palette.Ink.primary)
                Text(group.rows.count, format: .number)
                    .typeRole(.data)
                    .foregroundStyle(Palette.Ink.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            ForEach(group.rows) { row in
                DataRow(
                    category: row.category, text: row.text, value: row.value, unit: row.unit,
                    detail: row.detail, time: row.time, flag: row.flag, badges: row.badges
                )
                Rectangle().fill(Palette.Line.hairline).frame(height: Metrics.Stroke.hairline)
            }
        }
    }

    private var contextEntry: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.md) {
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
