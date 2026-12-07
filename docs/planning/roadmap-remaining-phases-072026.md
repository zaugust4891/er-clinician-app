# ER Note App — Remaining Roadmap: Phases 6–9

*2026-07-20 | Supersedes: the Phase 6+ rows of the numbering table in `phase4.md` §0, and the Phase 6–8 descriptions in `roadmap-and-next-phase-040826.md` §3 | Companion docs: `phase5.md`, `phase4.md`, `doctor-feedback-responses.md`, `product-summary.md`, `pricing-strategy.md`*

---

## 0. Decision Record (why the roadmap changed again)

**Decision (Zach, 2026-07-20):** visual polish, iPad layout, and App-Store-grade presentation are promoted from "post-pilot work" to their own phase, completed **before Dr. Joey tests the app on a real shift.**

Rationale, in the product's own terms:

1. **First impressions are the sales channel.** The pilot's growth mechanism is Dr. Joey showing the app to colleagues in the department — "another doctor asks about it and he shows them." That demo happens in a hallway, lasts thirty seconds, and is unrepeatable. A functional-but-rough UI converts curiosity into a shrug; instant visual appeal converts it into "can I try it?" The product thesis already prices interaction cost obsessively (one tap, sub-second); the same discipline now applies to how the product *looks*.
2. **The physician's trust ceremony deserves a trustworthy surface.** Review-and-sign is where a clinician puts their name on an AI-drafted medico-legal document. A polished, deliberate UI signals the same care the pipeline actually has; a rough one undermines it.
3. **The schedule cost is near zero.** The real-shift pilot was *already* gated on non-engineering clocks: the recording-consent protocol with counsel (Phase 5 R6 — California is all-party consent), the hospital BAA/DUA (`phase4-implementation-guide.md` Appendix A: "months — start now"), and the Deepgram BAA. Phase 6 fills exactly that waiting window with high-leverage work. Polish isn't delaying the pilot; the legal clock was always the long pole, and now the two clocks run in parallel and converge on the same gate.

**What this changes downstream:** FHIR READ, FHIR WRITE, and Deep Epic/HL7 each shift one number. Their content is unchanged except where noted (§4–§6 update them from the old on-device-only assumptions to the Phase 4 server-brokered architecture).

---

## 1. Revised Numbering (authoritative for Phase 6 onward)

| Phase | Was (`phase4.md` §0) | Now | Status |
|---|---|---|---|
| 4 | Cloud backend + AWS | Cloud backend + AWS (unchanged) | ◐ in flight (Step 4 of 10) |
| 5 | iOS Swift frontend + UniFFI + quick switch | unchanged (`phase5.md`) | ○ planned |
| **6** | FHIR READ | **Design, Polish & App-Store-Grade Presentation** | ○ this document §2 |
| — | — | **Real-Shift Pilot Gate** (milestone, not a phase) | §3 |
| **7** | FHIR WRITE | **FHIR READ (V2)** | §4 |
| **8** | Deep Epic/HL7 | **FHIR WRITE (V3)** | §5 |
| **9** | — | **Deep Epic/HL7 (V4)** | §6 |

The V2/V3/V4 labels from `product-summary.md`'s integration roadmap are unchanged — only the phase numbers carrying them moved.

---

## 2. Phase 6 — Design, Polish & App-Store-Grade Presentation

**Outcome:** the app Dr. Joey carries into his first real shift looks and feels like a finished product — instant visual appeal in a hallway demo, effortless navigation under ED conditions (one-handed, gloved, interrupted, at 3 a.m.), an iPad layout for workstation charting, and an App-Store-submission-ready presentation package. Phase 5 built the machine; Phase 6 builds the first impression.

**What Phase 6 is *not*:** a feature phase. The domain, server, and sync layers are **frozen** except for bugfixes — the diff discipline is that `er-domain`/`er-app`/`er-server` change only with a linked bug. Every hour goes into how the existing capability looks, feels, and demos. (Scope creep is this phase's R1 — see risks.)

### 2.1 Work outline (roadmap depth — the detailed `phase6.md` gets written as Phase 5 closes, per this repo's just-in-time convention)

| Step | Work | Why |
|---|---|---|
| 0 | **Design partner + brand** — contract a product designer (start the search during Phase 5 Step 5, once real screens exist to hand over); settle the product name and visual identity | An engineer-taste ceiling is real; the brand decision blocks the icon, listing, and marketing page. Designer sourcing is this phase's lead-time item — treat it like the BAAs were in Phase 4 |
| 1 | **Design system foundation** — type ramp, color tokens, spacing grid, SF Symbols vocabulary, haptics vocabulary, component library (patient card, section card, status chips, form fields), **dark mode as a first-class citizen** | Dark mode is clinical, not cosmetic — night shifts are half the job, and a white screen in a dim resus room is a flashlight. Tokens make every later screen cheap and consistent |
| 2 | **Screen-by-screen redesign** (Figma → SwiftUI, against the running app): shift home as the hero screen — active patient unmissable at arm's length; note view typography that reads like a clinical document, not a settings page; quick-entry forms with big targets and minimal keys | The Phase 5 screens were built for correctness; this pass rebuilds them for hierarchy and glanceability. Designing against the live app (not mockups) is the payoff of doing polish *after* function |
| 3 | **Navigation & micro-interaction polish** — tap-count audit on every clinical task, one-handed reachability, optimistic switch feedback (banner + haptic < 100 ms, before server ack), designed empty/loading/error states for every screen, skeletons over spinners, a 3-screen first-run onboarding (mic permission, watch pairing, the one-tap model) | "Ease of navigation" is the explicit bar. Loading and error states are where rough apps look rough; onboarding is the second first-impression |
| 4 | **Demo Mode** — a seeded synthetic shift (realistic patients, encounters, drafted notes, an MDM) generated **through the real event pipeline** so every screen shows true data shapes; entered from sign-in, exits cleanly, visually watermarked | This is the hallway-demo feature the decision record exists for — Dr. Joey cannot legally show a colleague his *real* shift screen (it's PHI); Demo Mode makes the 30-second show-a-colleague moment possible, impressive, and compliant by construction |
| 5 | **iPad layout** — `NavigationSplitView` (patient list ‖ note), hardware-keyboard shortcuts for quick entry, Stage Manager sizing | Physicians chart at workstations; the iPad is the review-and-sign form factor, and split view is where multi-patient synthesis (the differentiator) becomes visible |
| 6 | **Accessibility pass** — Dynamic Type end-to-end, VoiceOver labels, contrast audit (both themes), glove/one-hand ergonomics re-check | Ships with the polish or never ships; also a purchasing-checklist item for hospitals |
| 7 | **Performance & perceived speed** — 120 Hz scroll smoothness, transition timing, launch-to-shift-screen time, instrument-and-fix the three slowest visual moments | Perceived speed *is* polish; the switch was already sub-second, now everything around it has to feel like it |
| 8 | **App-Store-grade presentation** — professional icon, screenshot set (phone + iPad + watch), App Store listing copy, privacy nutrition label, support page + minimal marketing site, a submission dry-run against App Review guidelines (incl. the 5.1.x health/medical rules) | "Submission-ready" is the bar even though the pilot stays on TestFlight — it forces the packaging quality the decision record asks for, and removes App Review as a surprise later |
| 9 | **Usability validation + docs** — SUS questionnaire with ≥ 3 physicians (Dr. Joey + colleagues), task-completion timings on the core loop, the **30-second demo test** (an uninvolved physician is shown Demo Mode cold — do they ask to try it?), then CLAUDE.md/this-doc truth-up | The phase's claims get measured, not asserted — same discipline as Phase 4's load test and Phase 5's dry run |

**Effort:** ~3–4 weeks solo pace *after* designer deliverables land; the designer contract (Step 0) is the schedule driver — start it mid-Phase-5.

### 2.2 Acceptance criteria

1. The **30-second demo test** passes: an ED physician not involved in the project, shown Demo Mode cold, can identify what the product does and asks to try it.
2. **SUS ≥ 80** across ≥ 3 physician testers; core-loop task timings recorded (add patient, switch, quick-entry lab, review+sign).
3. Every screen has designed **empty, loading, and error states** — no default spinners, no raw error strings (audited screen-by-screen).
4. **Dark mode** complete and tested in low-light conditions; **Dynamic Type** and contrast audits pass.
5. **iPad layout** complete for the full clinical loop (not just scaled-up phone).
6. **Demo Mode** ships, generated through the real pipeline, PHI-free by construction.
7. **App Store package ready:** icon, screenshots, listing, privacy label, support URL — submission dry-run finds no blocking guideline issue.
8. **Feature freeze held:** `git diff` over the phase shows `er-domain`/`er-app`/`er-server` untouched except linked bugfixes.
9. Switch feedback (tap → visible + haptic confirmation) **< 100 ms** on the pilot floor device.
10. Docs truthful: this file's §1 statuses, CLAUDE.md, and `phase5.md` cross-references updated.

### 2.3 Risks

**R1 — Scope creep is the phase-killer.** Polish phases attract "while we're in here" features. Mitigation: the feature freeze is acceptance criterion #8, mechanically checkable; new feature ideas go to a parking-lot list that seeds Phase 7 planning.

**R2 — Engineer-designed polish plateaus below "instant visual appeal."** Mitigation: Step 0's external designer is the plan, not a nice-to-have; budget for it (~low thousands for a contract engagement); hand over running TestFlight builds, not screenshots.

**R3 — Demo Mode drifts from reality.** A hand-faked demo screen eventually lies about the product. Mitigation: Demo Mode data is generated by replaying a scripted synthetic shift through the real event pipeline (the same trick the test suites use), so screens render what the product actually renders.

**R4 — Polish invalidated by pilot feedback.** Some Phase 6 decisions will be wrong once real shifts happen. Accepted: the *system* (tokens, components) is the durable investment; individual screens are cheap to revise in the pilot's wake. The alternative — polishing after the first impression is already spent — contradicts the decision record.

---

## 3. The Real-Shift Pilot Gate (milestone between Phases 6 and 7)

Not an engineering phase — a convergence checkpoint. **The first real shift happens only when all of these are true:**

- [ ] Phase 6 acceptance criteria green (the app is the one worth showing).
- [ ] Recording-consent protocol settled with counsel (all-party-consent state; scripting/signage/policy — Phase 5 R6).
- [ ] Hospital BAA/DUA + pilot agreement executed (`pricing-strategy.md` §9; started back in Phase 4 Part 0).
- [ ] Deepgram HIPAA/BAA tier signed; no-retention config verified.
- [ ] `TranscriptCompacted` policy decision made with counsel (ephemeral vs. immutable-audit — Phase 5 Q5) — mechanism already shipped in Phase 5 Step 9.
- [ ] Incident runbook covers the device (lost phone → Cognito revoke + remote data expiry story), not just the server.
- [ ] One final shadow shift on the *polished* build with Dr. Joey.

Then: real shifts with Dr. Joey's group. Pilot telemetry and physician feedback become the prioritization input for Phase 7 — which is why FHIR deliberately sits *after* this gate: integration effort should chase what real usage proves painful (manual patient entry and result entry are the predicted winners, but let the pilot say so).

---

## 4. Phase 7 — FHIR READ (V2)

**Outcome:** the app pulls the physician's patient list and in-flight lab/imaging results from Epic via SMART on FHIR — manual `add_patient` typing and manual lab entry become fallbacks instead of the primary path.

**Architecture update vs. the old Phase 6 description:** the 2026-04 roadmap assumed an on-device FHIR client. Under the Phase 4 architecture this is a **server-side integration with zero device-app rework**: a `FhirClient` in the worker maps `Patient`/`Encounter`/`Observation`/`DiagnosticReport` into the existing domain shapes and publishes `ResultReceived` (and patient-registration) events into Postgres — and the Phase 5 down-sync cursor delivers them to the phone exactly like hand-entered data. Labs appear in the (already-designed, Phase 6) note view with no new UI. That inheritance was the point of one event mechanism (`phase4.md` D10.3, `phase5.md` §9).

**Work:** SMART on FHIR launch + scope flow against the Epic sandbox; `FhirClient` (server crate) with the resource→domain mapping layer (`ClinicalResult` already mirrors FHIR shape — `fhir_id`, LOINC — confirm and fill); track-board patient-list pull feeding the shift screen; polling/backoff result sync publishing `ResultReceived`; downtime graceful degradation (manual entry stays, by design); org-level Epic connection configuration (multi-tenant from day one).

**Dependencies & lead times:** Epic sandbox registration (open.epic / Epic on FHIR) is free and immediate; a *live* connection requires the pilot hospital's Epic team and their approval cycle — **start that conversation during the pilot**, because (per the old roadmap, still true) scope negotiation typically outlasts the engineering.

**Exit criteria sketch:** patient appears on the shift screen from the track board without typing; a resulted lab lands in the note < 60s after it posts; sandbox-certified against Epic's app review checklist; manual-entry fallback proven by disconnect test.

---

## 5. Phase 8 — FHIR WRITE (V3)

**Outcome:** a signed note pushes directly into Epic's documentation as a `DocumentReference`, pre-filling the note for in-EMR review — the clipboard export (the MVP promise from `doctor-feedback-responses.md`) is finally replaced, behind the *same* review/sign ceremony Phase 5 built and Phase 6 polished. Only the last hop changes; the trust flow survives.

**Work:** `DocumentReference` construction from the export formatter's output; signature semantics required by Epic for clinical writes; the reconciliation decision (post-push edits in Epic → local note marked "exported, read-only" vs. sync-back — decide with pilot physicians, default to read-only + addendum flow); write-audit (every EMR write logged with before/after, extending the existing event-sourced audit posture); the addendum model (`Signed → Amended → Signed`, the old roadmap's "before production" item) lands here at the latest, since pushed notes make amendments a first-class need.

**Exit criteria sketch:** sign-and-push lands the note in the sandbox chart; push is idempotent and audited; amendment round-trip works; clipboard path remains as the downtime fallback.

---

## 6. Phase 9 — Deep Epic / HL7 (V4)

**Outcome:** the enterprise tier — real-time results via HL7v2/event feeds instead of polling, embedded sidebar/track-board presence inside Epic, and the institutional requirements that come with selling to hospitals at that depth: SSO federation (the Cognito SAML/OIDC door from `phase4.md` D9 gets walked through), SOC 2 audit completion (clock started post-pilot per `pricing-strategy.md` §7), and the scale levers Phase 4 priced but deferred (Multi-AZ, read replicas, possible self-hosted STT at the 10k-user cost curve).

Deliberately thin here: everything about this phase is shaped by which hospital signs first and what their integration team requires. Plan it when a contract makes it real.

---

## 7. Cross-Document Reference Updates (done with this revision)

| Doc | Change |
|---|---|
| `phase4.md` §0 | Note added under the numbering table pointing here for Phase 6+ |
| `phase5.md` | Header "feeds into" → Phase 6 (polish) then 7 (FHIR READ); §7 scope bullets route polish/iPad/App-Store items to Phase 6 and move the real-patient boundary to after Phase 6; R6 aligned to the pilot gate; §9 retitled with Phase 6/7/8 inheritance split |
| `roadmap-and-next-phase-040826.md` | Already superseded for numbering by `phase4.md` §0; now doubly so — no edit (historical document) |

*End of remaining-roadmap revision. The near-term order of operations is unchanged: finish Phase 4, execute Phase 5 — but start Phase 6's two lead-time items (designer search, brand/name decision) during Phase 5, alongside the legal clocks that gate the pilot.*
