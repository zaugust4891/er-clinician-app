import ErNoteDesign
import ErNoteKit
import SwiftUI

/// A single visit for the lifetime of the sheet, even while another patient records.
struct ClinicalEntrySheet: View {
    private typealias Category = ClinicalEntryDraft.Category
    @ObservedObject var model: WorkspaceModel
    let patientID: UUID
    @State var editing: ContextItem?
    var dispositionOnly = false
    let close: () -> Void
    @State private var selection: Category?
    @State private var drafts: [Category: ClinicalEntryDraft] = [:]
    @State private var lastSaved: Category?
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        Group {
            // A refreshed visit can become signed while the picker or a form is open.
            if let reason = patient?.chartLockReason {
                SheetScaffold(title: Copy.Clinical.title, close: .done, onCancel: cancel, banner: { LiveStrip(model: model) }) {
                    if let row = RosterRow.rows(model.snapshot).first(where: { $0.id == patientID }) {
                        identity(row)
                    }
                    LockedNote(reason)
                }
            } else if dispositionOnly {
                form(.disposition)
            } else if editing != nil {
                form(.context)
            } else {
                picker
            }
        }
        .interactiveDismissDisabled(saving || !drafts.isEmpty)
        .confirmationDialog(Copy.Clinical.discard, isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(Copy.Clinical.discardAction, role: .destructive, action: close)
        }
    }

    private func cancel() {
        if drafts.isEmpty { close() } else { confirmDiscard = true }
    }

    private var picker: some View {
        SheetScaffold(
            title: Copy.Clinical.title, close: .done, onCancel: cancel, banner: { LiveStrip(model: model) }
        ) {
            if let row = RosterRow.rows(model.snapshot).first(where: { $0.id == patientID }) {
                identity(row)
                RowGroup(Category.allCases) { category in
                    ChoiceRow(
                        title: category.title, detail: status(category),
                        symbol: category.symbol, isGrouped: true
                    ) {
                        selection = category
                    }
                }
                .navigationDestination(item: $selection) { category in
                    form(category)
                }
            } else {
                EmptyState(title: Copy.Workspace.patientUnavailable, message: Copy.Workspace.patientUnavailableMessage)
            }
        }
    }

    private var patient: PatientView? {
        model.snapshot.patients.first { $0.id == patientID }
    }

    private func status(_ category: Category) -> String? {
        if drafts[category] != nil { return Copy.Clinical.inProgress }
        if category == .disposition, let kind = patient?.dispositionKind { return Copy.dispositionTitle(kind) }
        if lastSaved == category { return Copy.Clinical.saved }
        return category == .context ? Copy.Context.detail : nil
    }

    private func identity(_ row: RosterRow) -> some View {
        Text(verbatim: row.label + " · " + row.complaint)
            .typeRole(.headline)
            .foregroundStyle(Palette.Ink.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func form(_ category: Category) -> some View {
        // An edit stays on the version opened, even when the live chart changes underneath.
        let draft = Binding(
            get: { drafts[category] ?? editing.map(ClinicalEntryDraft.editing) ?? ClinicalEntryDraft(category: category) },
            set: { drafts[category] = $0 }
        )
        let row = RosterRow.rows(model.snapshot).first { $0.id == patientID }
        let issue = draft.wrappedValue.issue
        let enabled = issue == nil && row != nil && (editing == nil || drafts[category] != nil)
        let replacing = category == .disposition && patient?.dispositionKind != nil
        let action = DockAction(replacing ? Copy.Disposition.replace : category.saveTitle, isEnabled: enabled, isWorking: saving) {
            guard !saving, let entry = draft.wrappedValue.command else { return }
            saving = true
            Task {
                if await model.recordClinicalEntry(entry, for: patientID) {
                    lastSaved = category
                    selection = nil
                    drafts[category] = nil
                    if editing != nil || dispositionOnly { close() }
                    AccessibilityNotification.Announcement(Copy.Clinical.saved).post()
                } else if let editing, model.failures[.context(patientID)] == .conflict,
                          let current = model.snapshot.patients.first(where: { $0.id == patientID })?
                            .context.first(where: { $0.id == editing.id }) {
                    self.editing = current
                    drafts[category] = nil
                    failure = Copy.Context.reloaded
                } else {
                    failure = model.errors[entry.action(for: patientID)] ?? Copy.Failure.generic.message
                }
                saving = false
            }
        }
        let dock = ActionDock(primary: action, caption: issue)
        return Group {
            if editing != nil || dispositionOnly {
                SheetScaffold(
                    title: dispositionOnly ? category.title : Copy.Context.edit,
                    dock: dock, onCancel: cancel, banner: { LiveStrip(model: model) }
                ) {
                    fields(draft, row: row)
                }
            } else {
                ScreenScaffold(title: category.title, dock: dock, banner: { LiveStrip(model: model) }) {
                    fields(draft, row: row)
                }
            }
        }
        .autocorrectionDisabled()
        .disabled(saving)
        .navigationBarBackButtonHidden(saving)
        .alert(Copy.Clinical.saveFailed, isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {} message: {
            Text(failure ?? "")
        }
    }

    @ViewBuilder
    private func fields(_ draft: Binding<ClinicalEntryDraft>, row: RosterRow?) -> some View {
        if let row {
            identity(row)
            if draft.wrappedValue.category == .disposition, let current = patient?.disposition {
                NoteSectionCard(Copy.Disposition.current, text: current)
            }
            ClinicalFields(draft: draft)
                .id(editing?.version)
        } else {
            EmptyState(title: Copy.Workspace.patientUnavailable, message: Copy.Workspace.patientUnavailableMessage)
        }
    }
}

private struct ClinicalFields: View {
    @Binding var draft: ClinicalEntryDraft
    @State private var insertedStarts = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if draft.category == .context {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.Space.xs))
                : AnyLayout(HStackLayout(spacing: Metrics.Space.sm))
            layout {
                Text(Copy.Context.category)
                    .typeRole(.body)
                    .foregroundStyle(Palette.Ink.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                Picker(Copy.Context.category, selection: $draft.contextCategory) {
                    ForEach(ContextCategory.allCases, id: \.self) { category in
                        Text(ChartDataPresentation.category(category).title).tag(category)
                    }
                }
                .pickerStyle(.menu)
                .tint(Palette.Accent.text)
                .frame(minHeight: Metrics.Control.minimum)
                .accessibilityIdentifier("contextCategory")
            }
        } else if draft.category == .vital {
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

        if draft.category == .disposition {
            RowGroup(ClinicalEntryDraft.Disposition.allCases) { option in
                let selected = draft.disposition == option
                ChoiceRow(
                    title: Copy.dispositionTitle(option.rawValue), detail: option.detail, symbol: option.symbol,
                    accessory: .selection(isSelected: selected), isGrouped: true
                ) {
                    draft.disposition = option
                }
                if selected && !draft.fields.isEmpty {
                    VStack(spacing: Metrics.Space.md) { entryFields }
                        .padding(Metrics.Space.md)
                }
            }
        } else {
            entryFields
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
        case .context:
            let latest = draft.original?.enteredAt ?? Date.now
            ToggleRow(Copy.Context.time, isOn: Binding(
                get: { draft.observedAt != nil }, set: { draft.observedAt = $0 ? latest : nil }
            ))
            if let date = Binding($draft.observedAt) {
                DatePicker(Copy.Context.time, selection: date, in: Date(timeIntervalSince1970: 0)...latest)
                    .labelsHidden()
                    .frame(minHeight: Metrics.Control.minimum)
            }
            ToggleRow(Copy.Context.reviewed, isOn: $draft.reviewed)
        case .vital, .disposition: EmptyView()
        }
    }

    private var entryFields: some View {
        ForEach(draft.fields, id: \.self) { field in
            LabeledField(
                field.title, text: $draft[field], prompt: field == .source ? Copy.Context.sourceExample : "",
                error: draft.error(field),
                isMultiline: [.impression, .diagnosis, .entry, .instructions, .followUp, .reason].contains(field),
                isMeasured: [.value, .unit, .dose].contains(field),
                keyboard: field == .value ? .numbersAndPunctuation : .default,
                focusOnAppear: field == .entry && insertedStarts > 0
            )
            // On iOS 17 a programmatic append can leave the old insertion point at the
            // beginning. Focus a fresh field containing the full starter, ready to continue.
            .id(insertedStarts)
            .textInputAutocapitalization([.unit, .value, .dose].contains(field) ? .never : .sentences)
        }
    }
}
