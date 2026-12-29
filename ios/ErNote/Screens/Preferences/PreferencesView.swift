import Foundation
import SwiftUI
import ErNoteDesign
import ErNoteKit

@MainActor
struct PreferencesView: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var router: Router

    var body: some View {
        List {
            Text(model.availability == .localCore ? "Definitions are versioned and saved on this device. Generation is unavailable." : "Synthetic preview definitions; changes are lost on restart.")
                .typeRole(.meta)
            ForEach(model.snapshot.preferences) { preference in
                Button {
                    model.clearError(.preference(preference.id))
                    router.sheet = .preference(preference)
                } label: {
                    VStack(alignment: .leading) {
                        Text(preference.section)
                        Text(preference.instructions).typeRole(.meta)
                        if preference.isDefault { Text("Preferred").typeRole(.meta) }
                    }
                }
            }
            Button("Add section preference or saved prompt") {
                router.sheet = .preference(SavedPreference(section: "MDM", instructions: ""))
            }
        }
        .navigationTitle(Copy.Settings.definitions)
    }
}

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
