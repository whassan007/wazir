# Fleet UX/UI Review — Making It a World-Class App for a One-Person Company

**Date:** 2026-11-28 · **Scope:** `Sources/Fleet/` (SwiftUI app shell, Home, Flow, Quality, Prompt Studio, Git, Settings, menu bar) · **Method:** code review of all view files. A live screenshot pass wasn't possible because screen recording isn't permitted in this session.

## Verdict

Fleet's engine is ahead of its interface. The core is serious: evidence-backed quality gates, grounded audits, dry-run plans, failover, and a persistent learning store. The UI shows the control plane's internal structure, but a solo operator needs a product built around their work.

A freelancer opening Fleet asks three questions: *what needs me now, what is the fleet doing for me, and is it safe to ship to my client?* Today the app answers with about 25 navigation destinations, 6 header buttons, 8 Home buttons, about 60 pickers, and vocabulary such as M0–M5, L1–L3, A0–A5, "28-Section Prompt", "34 Deliverables" and "Fleet vs. Wazir". The way to a world-class app is **less surface and more outcome**. Very little new capability is needed.

---

## 1. What to keep

- **Plan-before-mutate with dry-run by default.** This is a trust primitive and should stay central.
- **The command bar (⌘K) with history.** The keyboard-first instinct is right, but it's currently too narrow (fleet commands only).
- **Evidence-first quality semantics.** "Aggregate score never overrides a failed mandatory gate" and "colors reflect verified status" are exactly the right stance.
- **Menu bar extra.** This is the right ambient surface for a solo operator. It's under-used.
- **Flow canvas.** It's distinctive and memorable. It works well as a *window into* a run, but it shouldn't be the place where you start one.

## 2. The core problems (with evidence)

### P1 — The navigation shows the architecture, not your work
- The sidebar has **Primary Workspaces (6) + Operations & Diagnostics (5) + Advanced Control Plane (9) + Machines (N)** (`Sources/Fleet/Views/ContentView.swift:343-390`). README promises "7 primary workspaces"; the user sees about 20.
- Duplicate concepts with different names: "Visual Studio" (`ContentView.swift:375`) vs "Orchestration Studio" (Advanced) vs Flow; `SidebarItem.gitOperations` vs `GenericWorkspace.gitOperations`; Activity vs Execution Monitor vs Live Stats.
- Machines get a top-level sidebar section. For a solo operator, hardware is infrastructure, not a destination.

### P2 — Too many competing "primary" actions, and some are fake
- The header bar crams Switch Project, Load Project Folder, New Instance, Launch, AI Prompt Studio and Quality Audit together with three chips and a full path (`ContentView.swift:~95-185`). At the 960 pt minimum width it overflows.
- Home's eight "unified" verbs (`Sources/Fleet/Views/OverviewView.swift:175-182`) don't do what their labels say. **Merge** and **Release** both just navigate to Git (`:180`, `:182`). **Commit** only *inspects* safety (`:179`). **Run** navigates to Flow without running. Buttons that lie about what they'll do cost trust fast.
- There are five overlapping audit concepts: Quality Audit (header), Audit → Architecture Audit, Review → Product Maturity Programme, "Run Quality Assessment", and "Grounded Integrity Audit". A user can't tell which one answers "is this safe to ship?"

### P3 — Jargon and internal numerology in the user-facing UI
- Examples: `M0–M5`, `L1–L3`, `A0–A5`, "15 Configurable Quality Dimensions", "14-Domain Weighted Scorecard", "Copy 28-Section Prompt" (`ContentView.swift:566`), "34 Deliverables written to:" (`:541`), "7 Patterns & Wazir" (`FleetWorkspaces.swift:959`), "Shadow Compare (Qwen vs Claude)", "Run 5-Config Benchmark (A–E)".
- Counts that describe the implementation don't tell the user anything. Replace them with outcomes, for example "Ready to ship: 2 blockers".

### P4 — Two different safety modes, shown in two different places
- Plans use `dryRunByDefault` / `autoRunByDefault`, shown by `ModeIndicator` in the toolbar.
- Flow uses `flowLiveMode`, toggled from a *menu item* called "Simulated Flow Demo Mode" (`Sources/Fleet/FleetApp.swift:42`).
- A user can see "Dry-run default" in the toolbar while Flow is live, or the reverse. In a tool that spends money and edits repos, this is the most dangerous UX bug in the app.

### P5 — No onboarding, no notifications, no undo, almost no accessibility
- No first-run or setup flow exists (0 matches for onboarding/welcome/first-launch).
- `UNUserNotificationCenter` is never used. Long runs finish silently, and a solo operator who switches to client email never finds out.
- `undoManager` is never used.
- There's **1** `accessibilityLabel` in the whole app. About 180 `Chip`s and status dots convey state by color alone (StatusDot is `accessibilityHidden`).
- Typography leans heavily on `.caption2` (174 uses) and `.caption` (148), plus 226 monospaced usages. Dense screens become gray walls of small text.
- There are 329 hard-coded semantic colors and no design tokens, so status colors drift between screens.

### P6 — Money and time are invisible
Budget appears only as a number on cloud cards (`OverviewView.swift`: `$\(Int(cfg.totalBudgetCeilingUSD))`). A one-person company cares most about **spend per project or client, time saved, and hours billable**. Fleet already collects tokens, attempts, models and durations but never turns them into money or time.

---

## 3. North star: "Your AI engineering team, managed by you"

Reframe the app around **Clients → Projects → Missions → Deliverables**, with the fleet working underneath.

### Proposed information architecture (5 destinations + ⌘K)

| Destination | Replaces | What it answers |
|---|---|---|
| **Today** (Inbox) | Home, Activity, Recovery Center, Execution Monitor | "What needs me?" Approvals waiting, failed runs that need a decision, finished results to accept, ship-readiness changes. |
| **Missions** | Flow, Visual Studio, Orchestration/Planning Studio, Prompt Studio, Improvement Loops | "What is the team working on?" One list of missions (goal → plan → run → result). The Flow canvas becomes a *view tab* inside a mission. |
| **Ship** | Quality, Git & Releases, all five audits, Governance | "Can I deliver this to my client?" A single readiness checklist built from gates, with Commit / PR / Release as real actions. |
| **Team** | Fleet Resources, Machines, HF & Unsloth, Learning Center, Experiment Lab, Live Stats | "Who's on my team and how good are they?" Models and machines shown as team members with skills, cost, speed and track record. |
| **Business** *(new)* | Budgets, cloud services | "What did it cost and what did it earn?" Spend per client and project, time saved, invoices and exportable reports. |

Settings moves back to ⌘, (it's already a `Settings` scene). Advanced Control Plane moves behind **View → Show Developer Tools** and is off by default.

## 4. Serious suggestions, prioritized

### Tier 1: Trust and clarity (do these first)

1. **One global Safety Mode with a single control.** Merge `dryRunByDefault`, `autoRunByDefault` and `flowLiveMode` into one tri-state: *Rehearse* (simulate), *Ask Me* (live, confirm each mutation) and *Autopilot* (live within budget and permission limits). Show it as one persistent toolbar control, color it consistently everywhere, and stamp it on every run record. Remove the "Simulated Flow Demo Mode" menu toggle.
2. **Make every verb do what it says, or remove it.** Home "Merge" should open a merge sheet with the plan. "Commit" should produce a commit sheet with the suggested message and a Commit button. "Release" should open a release checklist. Until then, delete the button.
3. **Collapse the five audits into one "Ship Readiness" pipeline.** Run it with one button that has a single, clearly named result: *Ready / Ready with risks / Blocked (n)*. The individual audits become expandable evidence sections underneath. The architecture audit, maturity programme and integrity audit are *stages*, not products.
4. **Plain-language pass on every string.** Ban internal codes in primary UI and keep them in tooltips or the inspector. "M3 · Beta" becomes "Beta-ready". "A2 permission" becomes "Can edit files, can't push". "Copy 28-Section Prompt" becomes "Copy prompt". Delete "Wazir" from user-facing UI entirely.

### Tier 2: The solo-operator workflow

5. **Today inbox as the home screen.** Show a ranked queue of cards: *Needs approval* (plan sheet inline), *Needs a decision* (failure with root cause and the two recommended recovery options), *Result ready* (diff summary with Accept / Loop / Discard), *Ship status changed*. Each card has one primary action. This replaces the 8-button grid and the host card wall.
6. **Mission as the unit of work.** One object carries: goal (from Prompt Studio), acceptance criteria (already extracted), plan, run history (every loop iteration), cost, time, diff, and verdict. Today these are scattered across `activePromptText`, `promptBranchSessions`, Flow state and quality snapshots. Missions should be **persisted, resumable and searchable**.
7. **Universal ⌘K.** Upgrade the command bar from a fleet-command parser to a command palette: navigate ("ship lorecraft"), act ("new mission: fix login bug"), search missions and findings, and switch projects. Keep the current grammar as one provider inside it. Move the always-visible command bar out of the main layout; it costs about 50 pt of vertical space on every screen.
8. **Client and project workspace switching.** Replace "Switch Project / Load Project Folder / New Instance" (three controls) with a single project switcher in the sidebar header, showing client name, repo, branch and readiness. Let a project belong to a client. Multi-instance launching becomes a ⌥-click power feature.
9. **Native notifications plus the menu bar as a "foreman".** Send notifications for "Mission finished · ready to review", "Needs approval", "Budget 80% used" and "Run failed · decision needed", with actions (Approve, Open) right in the notification. The menu bar extra should show today's inbox count, running missions with progress, and spend today.

### Tier 3: Business and polish

10. **Business view.** Show per-client and per-project spend (cloud tokens × price, plus estimated local compute cost), runs, accepted versus discarded results, and estimated hours saved. Add an **Export client report**: a polished PDF or HTML with what was delivered, the evidence that it works (tests and gates), and the commits. This sells the freelancer's work and is a feature competitors don't have.
11. **Budgets as guardrails, not numbers.** Set per-project monthly caps, per-mission caps on the plan sheet ("This plan will cost about $1.20 – $3.00"), and auto-downgrade to local models when near a cap.
12. **Team view with model report cards.** Turn the learning data (L1–L3 and the capability heatmap) into a plain answer: "For Swift refactors, Claude Opus has a 92% acceptance rate at $0.40 per task; Qwen on DGX has 71% for free." Let the user pin preferred team members for each task type.
13. **Onboarding in 3 steps.** (1) Pick a project folder. (2) Auto-discover machines and CLIs, then confirm. (3) Run a guided first mission in Rehearse mode. Show an empty state with a single CTA wherever data is missing.
14. **Design system pass.** Define semantic tokens (`status.ok/warn/fail/running/simulated`, `surface.card`, `text.meta`), a type scale with minimum `.callout` for content and `.caption` only for metadata, and one `StatusBadge` that always pairs icon, text and color. Remove most monospaced text outside code, paths and IDs.
15. **Accessibility and keyboard.** Give every status a text equivalent, VoiceOver labels on cards, and ⌘1–⌘5 for the five destinations. Space or Return on a focused inbox card should trigger its primary action. Use ⌘Z to undo accept or discard of a result (git-backed).
16. **Progressive disclosure for telemetry.** Run IDs, config fingerprints, prompt hashes, executable paths and attempt counts (Flow header, `FlowView.swift`) belong in a collapsible **Inspector** (⌥⌘I), not in the main reading path.

## 5. Quick wins (≤ 1 day each)

- Delete or rewire the Merge, Release, Commit and Run buttons that currently only navigate.
- Rename strings: drop the numeric prefixes ("28-Section", "34 Deliverables", "15 Configurable", "14-Domain") and "Wazir".
- Move the Flow simulated/live toggle out of the View menu into the same toolbar control as `ModeIndicator`.
- Hide "Advanced Control Plane" and "Operations & Diagnostics" behind a Developer Tools setting.
- Move Machines out of the sidebar and into Fleet Resources.
- Add `UNUserNotificationCenter` for run completion and failure.
- Remove the full project path from the header and show it in a tooltip on the project name instead.
- Add `.accessibilityLabel` to `StatusDot`'s parent rows and to `Chip`.

## 6. How to know it worked

| Metric | Today (est.) | Target |
|---|---|---|
| Sidebar destinations | ~25 | 5 |
| Clicks from launch to "is this shippable?" | 3–6 plus interpretation | 1 (Ship tab shows the verdict) |
| Time from idea to running mission | Prompt Studio → Accept → Flow → Run (4+ steps) | ⌘K → type goal → Return |
| Runs that finish unnoticed | all (no notifications) | 0 |
| Places that show safety mode | 2, inconsistent | 1, global |
| Strings with internal codes in primary UI | dozens | 0 |

---

**Suggested sequencing:** Tier 1 (1–2 weeks) → Today inbox + Missions (2–3 weeks; mostly re-plumbing existing state into a persisted `Mission` model in FleetCore) → Ship pipeline → Business view and client reports.
