---
version: 1
slug: "ios-ernote"
primary_target: "ios/ErNote"
related_targets: []
---

# E-mDm app shell
Target: ios/ErNote. Operate, code-led. Phase 5.2 extends the SwiftUI shell. Keep the existing patient tools accessible while the later screens are built.

## Direction contract
THESIS: In a busy ED, opening a chart is safe while another patient is recording. Avoid tab bars and implicit patient changes.
OWN-WORLD: ErNoteDesign grounds, SF text and tabular counts, cyan actions, labelled signals. Follow system light and dark from bright rooms to dim corridors.
STORY: Check the service mode and sync state, start a shift or open a chart. The recording identity stays visible through a native navigation push. Only explicit recording actions can move it.
FIRST VIEWPORT: Large E-mDm title with settings menu. Compact mode and sync information above a patient count and plain divided roster, or an empty state. One primary shift action in the bottom dock.
FORM: seed: none (pinned). “The app launches to an empty board built from the scaffolds.” Use native push and sheet transitions.
FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
