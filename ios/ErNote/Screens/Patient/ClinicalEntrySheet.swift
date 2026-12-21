import ErNoteDesign
import ErNoteKit
import SwiftUI

/// A single visit for the lifetime of the sheet, even while another patient records.
struct ClinicalEntrySheet: View {
    private typealias Category = ClinicalEntryDraft.Category
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    let close: () -> Void
    @State private var selection: Category?
    @State private var drafts: [Category: ClinicalEntryDraft] = [:]
    @State private var lastSaved: Category?
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        SheetScaffold(
            title: Copy.Clinical.title, close: .done, onCancel: {
                if drafts.isEmpty { close() } else { confirmDiscard = true }
            }, banner: { LiveStrip(model: model) }
        ) {
            if let row = RosterRow.rows(model.snapshot).first(where: { $0.id == patientID }) {
                identity(row)
                RowGroup(Category.allCases) { category in
                    ChoiceRow(
                        title: category.title, detail: status(category),
                        symbol: category.token.symbol, isGrouped: true
                    ) {
                        selection = category
                    }
                }
                .navigationDestination(item: $selection) { category in
                    form(category, row: row)
                }
            } else {
                EmptyState(title: Copy.Workspace.patientUnavailable, message: Copy.Workspace.patientUnavailableMessage)
            }
        }
        .interactiveDismissDisabled(saving || !drafts.isEmpty)
        .confirmationDialog(Copy.Clinical.discard, isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(Copy.Clinical.discardAction, role: .destructive, action: close)
        }
    }

    private func status(_ category: Category) -> String? {
        if drafts[category] != nil { return Copy.Clinical.inProgress }
        return lastSaved == category ? Copy.Clinical.saved : nil
    }

    private func identity(_ row: RosterRow) -> some View {
        Text(verbatim: row.label + " · " + row.complaint)
            .typeRole(.headline)
            .foregroundStyle(Palette.Ink.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func form(_ category: Category, row: RosterRow) -> some View {
        // Back keeps the edits for this category. Only a successful save clears them.
        let draft = Binding(
            get: { drafts[category] ?? ClinicalEntryDraft(category: category) },
            set: { drafts[category] = $0 }
        )
        let issue = draft.wrappedValue.issue
        let action = DockAction(category.saveTitle, isEnabled: issue == nil, isWorking: saving) {
            guard !saving, let entry = draft.wrappedValue.command else { return }
            saving = true
            Task {
                if await model.recordClinicalEntry(entry, for: patientID) {
                    lastSaved = category
                    selection = nil
                    drafts[category] = nil
                    AccessibilityNotification.Announcement(Copy.Clinical.saved).post()
                } else {
                    failed = true
                }
                saving = false
            }
        }
        return ScreenScaffold(
            title: category.title, dock: ActionDock(primary: action, caption: issue),
            banner: { LiveStrip(model: model) }
        ) {
            identity(row)
            ClinicalFields(draft: draft)
        }
        .autocorrectionDisabled()
        .disabled(saving)
        .navigationBarBackButtonHidden(saving)
        .alert(Copy.Clinical.saveFailed, isPresented: $failed) {
        } message: {
            Text(model.errors[.objective(patientID)] ?? Copy.Failure.generic.message)
        }
    }
}

private struct ClinicalFields: View {
    @Binding var draft: ClinicalEntryDraft
    @State private var insertedStarts = 0

    var body: some View {
        if draft.category == .vital {
            Picker(Copy.Clinical.vitalKind, selection: $draft.vital) {
                ForEach(ClinicalEntryDraft.vitals, id: \.kind) { option in
                    Text(option.title).tag(option.kind)
                }
            }
            .pickerStyle(.menu)
            .tint(Palette.Accent.text)
            .frame(minHeight: Metrics.Control.minimum)
        } else if draft.category == .medication {
            SegmentedChoice(Copy.Clinical.medicationKind, options: [
                .init(.administeredInEd, title: Copy.Clinical.given),
                .init(.home, title: Copy.Clinical.home)
            ], selection: $draft.medicationKind)
        }

        ForEach(draft.category.fields, id: \.self) { field in
            LabeledField(
                field.title, text: $draft[field], error: draft.error(field),
                isMultiline: [.impression, .diagnosis, .entry].contains(field),
                isMeasured: [.value, .unit, .dose].contains(field),
                keyboard: field == .value ? .numbersAndPunctuation : .default,
                focusOnAppear: field == .entry && insertedStarts > 0
            )
            // On iOS 17 a programmatic append can leave the old insertion point at the
            // beginning. Focus a fresh field containing the full starter, ready to continue.
            .id(insertedStarts)
            .textInputAutocapitalization([.unit, .value, .dose].contains(field) ? .never : .sentences)
        }

        switch draft.category {
        case .lab: ToggleRow(DataFlagToken.abnormal.title, isOn: $draft.flagged)
        case .imaging: ToggleRow(DataFlagToken.critical.title, isOn: $draft.flagged)
        case .diagnosis: ToggleRow(Copy.Clinical.primary, isOn: $draft.flagged)
        case .medication:
            VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                Text(Copy.Clinical.time).typeRole(.label).foregroundStyle(Palette.Ink.secondary)
                    .accessibilityHidden(true)
                DatePicker(Copy.Clinical.time, selection: $draft.administeredAt,
                           in: Date(timeIntervalSince1970: 0)...Date.now)
                    .labelsHidden()
                    .frame(minHeight: Metrics.Control.minimum)
            }
        case .reviewed:
            ChipRow(Copy.Clinical.starts, chips: ClinicalEntryDraft.starts) {
                draft.appendStart($0)
                insertedStarts += 1
            }
        case .vital: EmptyView()
        }
    }
}
