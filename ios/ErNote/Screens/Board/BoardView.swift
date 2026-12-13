import SwiftUI
import ErNoteKit
import ErNoteDesign

struct BoardView: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var router: Router
    @State private var confirmingEnd = false
    @Environment(\.dynamicTypeSize) private var size

    private var open: Bool { model.snapshot.shiftID != nil }
    private var dock: ActionDock {
        ActionDock(primary: DockAction(
            open ? "Add patient" : "Start shift", symbol: open ? .add : nil,
            isWorking: model.working.contains(.startShift)
        ) {
            if open {
                model.clearError(.createPatient)
                router.sheet = .addPatient
            } else {
                Task { await model.startShift() }
            }
        })
    }

    var body: some View {
        let rows = RosterRow.rows(model.snapshot)
        ScreenScaffold(title: "E-mDm", titleDisplay: .large, dock: dock) {
            LiveStrip(model: model)
        } content: {
            syncSlot
            ActionErrors(model: model, actions: [.startShift, .endShift, .clearSelection, .sync])
            if rows.isEmpty {
                EmptyState(title: open ? "No patients yet" : "No open shift",
                           message: open ? "Add a patient to start their note." : "Start a shift to add patients and record encounters.")
                    .padding(.top, Metrics.Space.xxl)
            } else {
                Text("\(rows.count) \(rows.count == 1 ? "patient" : "patients")")
                    .typeRole(.title)
                    .accessibilityAddTraits(.isHeader)
                RowGroup(rows) { row in
                    NavigationLink(value: Router.Route.patient(row.id)) {
                        HStack(spacing: Metrics.Space.sm) {
                            let layout = size.isAccessibilitySize
                                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.Space.sm))
                                : AnyLayout(HStackLayout(spacing: Metrics.Space.sm))
                            layout {
                                VStack(alignment: .leading, spacing: Metrics.Space.xs) {
                                    Text(row.label).typeRole(.headline)
                                        .foregroundStyle(row.active ? Palette.Accent.text : Palette.Ink.primary)
                                    Text(row.complaint).typeRole(.body).foregroundStyle(Palette.Ink.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Badge(row.status, symbol: row.symbol, tone: row.tone)
                                    .fixedSize(horizontal: !size.isAccessibilitySize, vertical: true)
                            }
                            Symbol.disclosure.image.foregroundStyle(Palette.Ink.meta).accessibilityHidden(true)
                        }
                        .padding(Metrics.Space.md)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(row.label), \(row.complaint), \(row.status)\(row.active ? ", active" : "")")
                    .accessibilityIdentifier("patientRow")
                }
            }
        }
        .toolbar {
            Menu {
                NavigationLink("Preferences", value: Router.Route.preferences)
                if model.capabilities.sync && model.availability == .localCore {
                    Button("Synchronize") { Task { await model.synchronize() } }
                }
                #if DEBUG
                if model.availability == .localCore {
                    NavigationLink("Connection", value: Router.Route.connection)
                }
                Button("Components") { router.cover = .gallery }
                #endif
                if open {
                    if model.snapshot.selectedPatientID != nil && RecorderPresentation.current(model.snapshot) == nil {
                        Button("Clear patient selection") { Task { await model.clearSelection() } }
                    }
                    Button("End shift", role: .destructive) { confirmingEnd = true }
                }
            } label: {
                Label("Shift options", systemImage: "ellipsis.circle")
            }
        }
        .confirmationDialog("End shift?", isPresented: $confirmingEnd, titleVisibility: .visible) {
            Button("End shift", role: .destructive) { Task { await model.endShift() } }
        } message: {
            Text("Any recording will stop. Unsigned notes: \(CloseoutCounts(model.snapshot).unsigned).")
        }
    }

    private var syncSlot: some View {
        let sync = SyncSummary(model.snapshot)
        return VStack(alignment: .leading, spacing: Metrics.Space.sm) {
            let layout = size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.Space.sm))
                : AnyLayout(HStackLayout(spacing: Metrics.Space.sm))
            layout {
                #if DEBUG
                Text(model.modeLabel).typeRole(.meta).foregroundStyle(Palette.Ink.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                #endif
                Badge(sync.label, symbol: sync.symbol, tone: sync.tone)
            }
            if let detail = sync.detail { Text(detail).typeRole(.meta) }
            if let audio = sync.audio { Text(audio).typeRole(.meta) }
        }
    }
}

struct AddPatientSheet: View {
    @ObservedObject var model: WorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var room = ""
    @State private var complaint = ""

    private var issue: String? {
        if complaint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a chief complaint." }
        if complaint.utf8.count > 1024 { return "Shorten the chief complaint." }
        if room.utf8.count > 128 { return "Shorten the room label." }
        return nil
    }

    var body: some View {
        SheetScaffold(title: "Add patient", dock: ActionDock(primary: DockAction(
            "Add patient", isEnabled: issue == nil, isWorking: model.working.contains(.createPatient)
        ) {
            Task {
                await model.createPatient(displayLabel: room.trimmingCharacters(in: .whitespacesAndNewlines),
                                          chiefComplaint: complaint)
                if model.errors[.createPatient] == nil { dismiss() }
            }
        }, caption: issue), onCancel: { dismiss() }) {
            LabeledField("Chief complaint", text: $complaint, isMultiline: true)
            LabeledField("Room (optional)", text: $room, prompt: "RM 4")
            ActionErrors(model: model, actions: [.createPatient])
        }
    }
}
