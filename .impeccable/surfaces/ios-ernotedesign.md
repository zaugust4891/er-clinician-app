# Surface brief: ErNoteDesign (design foundation and component gallery)

Target: `ios/ErNoteDesign`. Visitor mode: **Operate**. Code-led build.

## Scope

Phase 5 Substep 5.1: the tokens, primitives, frames and form kit that every later Step 5 screen
is assembled from, plus a Debug-only gallery that shows each one in each state. No clinical
screens are built here.

- **Audience:** ED clinicians mid-shift (see PRODUCT.md), and the engineer building 5.2–5.10.
- **Job:** make state readable at a glance and keep one primary action within thumb reach.
- **Constraints:** native SwiftUI, iOS 17 and watchOS 10, no dependencies. Light and dark are
  both first-class, with an in-app override (UI-1). System fonts through type roles (UI-2).
  Nothing under 13 pt. Targets 44 / 52 / 60 pt. No meaning by color alone. Text contrast 4.5:1.
- **Untouched:** the Rust core, `ErNoteKit`, and the behavior of the current `Form` shell.

## Direction contract

THESIS: A shift instrument. The recorded patient and the state of every note read in one
glance, in a dim corridor or a bright resuscitation bay. It refuses the soft, pastel,
rounded-card look of consumer health apps.

OWN-WORLD: Cool navy-tinted grounds that step by level, not by shadow: near-black in dark,
blue-grey paper in light. One cyan accent for the next action and the current selection. Four
signals (red live, amber caution, green ok, blue info), always with a symbol and a word. Low
machined radii, hairline borders, uppercase short labels, SF Pro with monospaced digits for
anything measured.

STORY: The clinician sees who is being recorded, what each note needs, and the one action to
take next. Nothing looks live unless it is.

FIRST VIEWPORT: The gallery index: a plain grouped list of Tokens, Primitives, Frames and
Forms, with appearance, type-size and Reduce Motion switches above it. Each row opens one
component in every state. No hero.

FORM: `seed: none (pinned)`. "The dark 'instrument' direction with one accent and four signal
colors." The first surface is pinned too: "Use this document as the guide for the UI", which
specifies the 5.1 gallery. Signature move: the state tag (squared, symbol plus uppercase word in the signal
color) beside tabular figures.

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance

## Unresolved

- The accessibility audit named in the 5.1 gate needs the UI test target from task 5.2.10.
- Custom fonts, textures and glow are deferred to Phase 6.
