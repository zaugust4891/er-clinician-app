---
version: 1
slug: "ios-ernote"
primary_target: "ios/ErNote"
related_targets: []
---

# E-mDm app shell
Target: ios/ErNote. Operate, code-led. Phase 5.3 extends the shift board and 5.4 builds the patient workspace. Keep the existing patient tools accessible while the later screens are built.

## Direction contract
THESIS: In a busy ED, opening a chart is safe while another patient is recording. Avoid tab bars and implicit patient changes.
OWN-WORLD: ErNoteDesign grounds, SF text and tabular counts, cyan actions, labelled signals. Follow system light and dark from bright rooms to dim corridors.
STORY: Check the service mode and sync state, start a shift or open a chart. The recording identity stays visible through a native navigation push. Only explicit recording actions can move it. Create only returns to All. Create and record opens the new visit’s Consent and mode sheet over its chart: answers save on tap, the mode locks only while that visit's own recording is open, and the sheet's dock records. Switch patient names what stops before anything does: Select only opens the chart, and Switch and record starts only when that patient may be recorded. Shift options opens End shift. A review row opens the note without moving the recording. A chart opens on Overview, then on the tab it was left on: what the note says so far, what the MDM has to work from, and the recordings behind it. Each recording states where its audio is in the board's words. When another patient is recording, a caution above each tab’s content names both visits. Pause keeps the chart open. Switching moves the microphone only when that visit can record. A stale draft leads with what arrived after it, as the core listed it, then the recordings before it. Its dock holds the one right action with its reason. Back returns to closeout. Every start opens that visit's record screen above its chart: the patient in the largest type, a red block with the clock only while the microphone is on, Pause in the dock. Stopped, it shows why, with no clock. iOS refusing the microphone is checked before anyone is selected and names Settings and what still works, never consent. The final action names how many notes stay unsigned and warns when it will stop a recording.
FIRST VIEWPORT: Large E-mDm title with settings menu. Compact mode and sync information above a patient count and plain divided roster, or an empty state. One primary shift action in the bottom dock. The Add patient sheet puts the complaint above the optional room, field errors beside the entry, and both actions in the dock. The Switch patient sheet keeps the recording strip on top, then one caution naming the patient whose recording stops, then the three most recent patients, then everyone else in roster order. The dock caption names the chosen patient beside the action. Closeout leads with signed, unsigned, and processing counts. The offline view says when those counts come from this iPhone. Outstanding rows name what needs attention, and signed work appears under Done.
FORM: seed: none (pinned). “The app launches to an empty board built from the scaffolds.” Use native push and sheet transitions. Preserve the draft on local failure, and allow creation offline.
FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
