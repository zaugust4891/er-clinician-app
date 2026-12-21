import SwiftUI
import ErNoteDesign
import ErNoteKit

/// Structured results are read-only here. Only context has a versioned editor.
struct ChartDataTab: View {
    let patient: PatientView
    let editContext: (ContextItem) -> Void

    var body: some View {
        let chart = ChartDataPresentation(patient)
        if chart.groups.isEmpty && patient.disposition == nil {
            EmptyState(
                symbol: patient.chartLockReason == nil ? .lab : .locked,
                title: Copy.Chart.emptyTitle, message: patient.chartLockReason ?? Copy.Chart.emptyMessage
            )
        } else {
            if let reason = patient.chartLockReason { LockedNote(reason) }
            ForEach(chart.groups) { group in
                section(group)
            }
            if let disposition = patient.disposition {
                NoteSectionCard(Copy.Overview.disposition, text: disposition)
            }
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
                let entry = DataRow(
                    category: row.category, text: row.text, value: row.value, unit: row.unit,
                    detail: row.detail, time: row.time, flag: row.flag, badges: row.badges
                )
                if let item = row.context, patient.chartLockReason == nil {
                    Button { editContext(item) } label: {
                        HStack(alignment: .top, spacing: Metrics.Space.sm) {
                            entry.frame(maxWidth: .infinity, alignment: .leading)
                            Symbol.edit.image.foregroundStyle(Palette.Accent.text).accessibilityHidden(true)
                        }
                        .frame(minHeight: Metrics.Control.minimum)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Copy.Context.edit)
                    .accessibilityIdentifier("editContext")
                } else {
                    entry
                }
                Rectangle().fill(Palette.Line.hairline).frame(height: Metrics.Stroke.hairline)
            }
        }
    }
}
