import SwiftUI
import ErNoteDesign

struct EncounterDetailContent: View {
    let detail: EncounterDetailPresentation
    let label: String
    let complaint: String

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
            Text(label)
                .typeRole(.heroData)
                .foregroundStyle(Palette.Ink.primary)
                .accessibilityAddTraits(.isHeader)
            Text(complaint)
                .typeRole(.body)
                .foregroundStyle(Palette.Ink.primary)
            Text(metadata)
                .typeRole(.meta)
                .foregroundStyle(Palette.Ink.secondary)
            if let pauseLine = detail.pauseLine {
                Text(pauseLine)
                    .typeRole(.meta)
                    .foregroundStyle(Palette.Ink.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("encounterIdentity")

        ForEach(detail.notices, id: \.self) { notice in
            switch notice {
            case .interrupted:
                StatusBanner(.caution, title: Copy.Encounter.recoveryTitle, message: Copy.Encounter.recoveryMessage)
                recoveryFacts
            case .recovered:
                StatusBanner(.success, title: Copy.Encounter.recoveredTitle)
                recoveryFacts
            case .gap:
                StatusBanner(
                    .caution, title: EncounterStatusToken.gap.title,
                    message: Copy.Encounter.gapDetail + " " + Copy.Encounter.gapResume
                )
            case .noAudio:
                StatusBanner(.caution, title: EncounterStatusToken.noAudio.title, message: Copy.Encounter.gapResume)
            case .otherDevice:
                StatusBanner(
                    .info, title: EncounterStatusToken.otherDevice.title, message: Copy.Encounter.otherDeviceDetail
                )
            }
        }

        VStack(alignment: .leading, spacing: Metrics.Space.md) {
            Text(Copy.Encounter.pipeline)
                .typeRole(.title)
                .foregroundStyle(Palette.Ink.primary)
                .accessibilityAddTraits(.isHeader)
            PipelineMeter(detail.stages, showsSteps: true)
        }
    }

    private var recoveryFacts: some View {
        FactList([
            Fact(
                Copy.Encounter.saved, symbol: detail.hasSavedAudio ? .success : .phaseIdle,
                tone: detail.hasSavedAudio ? .ok : .neutral,
                text: detail.hasSavedAudio ? Copy.Encounter.savedAudio : Copy.Encounter.savedUnknown
            ),
            Fact(Copy.Encounter.lost, symbol: .caution, tone: .caution, text: Copy.Encounter.lostAudio)
        ])
    }

    private var metadata: String {
        let encounter = detail.encounter
        return [
            Copy.Workspace.mode(solo: encounter.solo),
            encounter.startedAt.formatted(date: .omitted, time: .shortened),
            encounter.duration
        ].compactMap { $0 }.joined(separator: " · ")
    }
}
