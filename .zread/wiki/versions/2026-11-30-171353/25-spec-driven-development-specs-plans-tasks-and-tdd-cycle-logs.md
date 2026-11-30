Every feature in this repository is built through a **spec-driven development (SDD)** pipeline that turns a plain-language request into a specification, a technical plan, a dependency-ordered task list, and — critically — a recorded **red → green → refactor** evidence trail. The system is not a set of conventions written in a wiki; it is executable tooling. A `spec-kit` core drives `specify → plan → tasks → implement`, and a **TDD extension** intercepts that flow with mandatory hooks so that no behavioral code lands without a failing test that proved the need first. This page documents the artifact anatomy, the templates that shape each file, the memory files that anchor the rules, and the deterministic `zfa` engine that the commands delegate to. The worked example throughout is feature `002-dismiss-dialogues`, chosen because its cycle log is unusually honest about the messy parts (review-driven redos, a merge that reconciled two different fixes).

Sources: [README.md](specs/README.md#L1-L5) [extension.yml](.specify/extensions/tdd/extension.yml#L1-L54)

## The Artifact Topology: One Folder Per Feature

The foundational pattern is **one directory per feature**, numbered sequentially, holding a fixed set of documents. The `spec-kit` core owns three files (`spec.md`, `plan.md`, `tasks.md`) and the TDD extension adds a `tdd/` subdirectory with three more (`test-list.md`, `cycle-log.md`, `verification.md`). The numbering is monotonic and never reused; a script computes the next number by scanning existing `NNNN-` prefixes. The `specs/README.md` states the contract plainly — records live one folder per feature matching the house workflow — and the `create-new-feature.sh` script enforces the numbering by finding the highest existing sequential prefix and incrementing it.

```mermaid
graph TD
    A["Feature request"] --> B["NNNN-slug/"]
    B --> C["spec.md<br/>(spec-kit core)"]
    B --> D["plan.md<br/>(spec-kit core)"]
    B --> E["tasks.md<br/>(spec-kit core)"]
    B --> F["tdd/"]
    F --> G["test-list.md<br/>(the plan)"]
    F --> H["cycle-log.md<br/>(append-only evidence)"]
    F --> I["verification.md<br/>(the audit)"]
    C -.->|after_tasks hook| G
    E -.->|before_implement hook| H
    D -.->|after_implement hook| I
```

The three TDD files are deliberately separate artifacts with distinct lifecycles. The **test list is the plan** — it is rewritten as understanding evolves. The **cycle log is append-only evidence** — it is never edited after the fact, only appended to, because it is what the audit reads. The **verification file is the verdict** — a cold-context audit report. The template that defines this separation is explicit: *"A list without a log is a wish, and a log without a list is a diary."* Not every feature carries all six files: the MVP (`001-zuraffa-mvp`) has only `spec.md` and `tdd/`, because it was bootstrapped from a scaffold rather than driven through the full plan/tasks sequence.

Sources: [README.md](specs/README.md#L1-L5) [tdd-test-list-template.md](.specify/extensions/tdd/templates/tdd-test-list-template.md#L1-L25) [create-new-feature.sh](.specify/scripts/bash/create-new-feature.sh#L93-L114)

## The Specification: User Stories, Requirements, and Success Criteria

The `spec.md` is the **what and why**, never the how. It opens with a header block (feature branch, creation date, status, and the originating input) and then organizes the feature into **prioritized, independently testable user stories**. The template mandates that each story be a standalone slice — implement just one and you still have a viable MVP. Every story carries a priority (`P1`, `P2`, `P3`), a "why this priority" justification, an "independent test" description, and a set of **Given/When/Then acceptance scenarios**. Below the stories sit the numbered **Functional Requirements** (`FR-1`, `FR-2`, …), a **Key Entities** table, measurable **Success Criteria** (`SC-1`, …), and an **Assumptions** section that records scope boundaries.

The `002` spec is a clean illustration. It defines three stories — a typed setting defaulting off (P1), applying the canonical dismissal script (P1), and a retry window for late overlays (P2) — then lists seven functional requirements and four success criteria. The requirements are precise about behavior, not implementation: `FR-2` states the script hides `position: fixed`/`sticky` elements *except* the two document roots, and `FR-5` promises dismissal *"never propagates"* errors. That precision is what the TDD phase later turns into testable behaviors.

| Spec Section | Purpose | Example from `002` |
|---|---|---|
| User Stories (P1/P2/P3) | Independently shippable slices | Typed setting; apply script; retry window |
| Acceptance Scenarios | Given/When/Then per story | "unknown id → typed `not_created` failure" |
| Functional Requirements | Numbered must-haves | `FR-5`: errors swallowed, best-effort |
| Success Criteria | Measurable outcomes | `SC-4`: dismissal never crashes caller |
| Assumptions | Scope boundaries | Native auto-apply is a later milestone |

Sources: [spec-template.md](.specify/templates/spec-template.md#L1-L132) [spec.md](specs/002-dismiss-dialogues/spec.md#L16-L149)

## The Plan: Technical Context and the Constitution Gate

The `plan.md` translates the spec into an **implementation approach**. It records a summary, a **Technical Context** block (language/version, dependencies, storage, testing method, target platform, project type, constraints), a **Constitution Check** gate, a concrete **Project Structure** showing exactly which files change, an architecture/data-model section, an MVP definition, and a failures/risks list. The plan for `002` names Dart 3.13, "no new dependencies," the `dart test` fake-port pattern, and the constraint that *"dismissal must never propagate errors; script must not recurse into iframes."* Its Constitution Check confirms two principles: library-first (self-contained pure-Dart values) and test-first (behavior driven red → green before wiring).

The **Constitution Check is a hard gate** — the template marks it *"Must pass before Phase 0 research. Re-check after Phase 1 design."* The gate is checked against `.specify/memory/constitution.md`, which is the project's governing principles file. In this repository the constitution file is still the unfilled template (placeholders like `[PRINCIPLE_1_NAME]`), so the operative, verified principles live instead in the **TDD profile** memory file, which records the concrete non-negotiable: *"Test-Driven Development is non-negotiable. No implementation without a failing test that proves the need."*

Sources: [plan-template.md](.specify/templates/plan-template.md#L1-L114) [plan.md](specs/002-dismiss-dialogues/plan.md#L14-L28) [constitution.md](.specify/memory/constitution.md#L1-L51) [speckit.tdd.setup.md](.specify/extensions/tdd/commands/speckit.tdd.setup.md#L78-L87)

## The Tasks List: Dependency-Ordered and Test-First

The `tasks.md` is the **execution checklist**, organized into phases and marked with checkboxes. The stock template groups tasks by user story (Setup → Foundational → per-story phases → Polish), but this repository's actual task files are leaner: they use a flat phase structure where every **behavioral task is tagged `[TDD]`** and cross-referenced to a behavior id from the test list. The `002` tasks file has three phases — Foundational (the setting, script, and policy values), Service facade (the `dismissDialogues` op and retry loop), and Wiring (barrel export, analyze + test green) — with each `[TDD]` task pointing at its behaviors (`D1/D2`, `D3–D5`, `D6`, etc.).

The critical transformation the TDD extension performs is **reordering**: `/speckit.tdd.plan` rewrites `tasks.md` so that every behavior has its failing test task *before* its implementation task, and marks those test tasks mandatory (never skippable). This is what makes the "test-first" claim structural rather than aspirational — the task list itself cannot be executed in an order that writes implementation before test. The `010` tasks file shows the same pattern with a `[TDD]` tag on every behavioral line and behavior-id references (`A1`, `A2`, `A3`…) matching its test list exactly.

| Task File | `002` Behaviors | `010` Behaviors |
|---|---|---|
| Foundational / setup | `D1/D2`, `D3–D5`, `D6` | `A1` |
| Service / core ops | `D7–D9`, `D10` | `A2`, `A3`, `A4`, `A5–A8` |
| Post-review additions | `D11` | `A9` |
| Wiring (non-behavior) | barrel export, analyze + test | barrel export, analyze + test |

Sources: [tasks-template.md](.specify/templates/tasks-template.md#L1-L200) [tasks.md](specs/002-dismiss-dialogues/tasks.md#L1-L23) [speckit.tdd.plan.md](.specify/extensions/tdd/commands/speckit.tdd.plan.md#L55-L66) [tasks.md](specs/010-webview-agent-tools/tasks.md#L1-L12)

## The TDD Cycle: Double-Loop Red → Green → Refactor

The TDD methodology here is **double-loop TDD**, and the loop playbook diagram captures it precisely. The **outer loop** (measured in hours) works one acceptance criterion at a time: write the acceptance test, keep it red until the feature works end to end. The **inner loop** (measured in minutes) works one unit behavior at a time: write a failing unit test, make it pass with the smallest change, refactor while green, commit, repeat. The governing insight is that *"passing units with a red acceptance test means the units are wrong, not the acceptance test."* A test only counts if it can fail — the loop records the failure before the fix, and the audit re-checks that record.

```mermaid
graph LR
    subgraph Outer["Outer Loop (hours)"]
        A1["Pick acceptance behavior"] --> A2["Write acceptance test → RED"]
        A2 --> A3["Acceptance test → GREEN"]
        A3 --> A4["Refactor, commit, DONE"]
    end
    subgraph Inner["Inner Loop (minutes)"]
        B1["Pick unit behavior"] --> B2["Write unit test → RED"]
        B2 --> B3["Smallest change → GREEN"]
        B3 --> B4["Refactor while green"]
        B4 --> B1
    end
    A2 -.->|drives| B1
    B4 -.->|until acceptance passes| A3
```

The cycle log for `002` records this discipline faithfully. Its baseline notes the branch was cut from `master @ 18b5d73` with "5 packages, 41 tests green." Cycle 1 records a **designed red**: the test file `dialogue_dismiss_test.dart` was written covering `D1–D10` *before any implementation existed*, and `dart test` failed to compile with `The method 'dismissDialogues' isn't defined for the class 'WebviewService'` — failing "for the right reason (the API does not exist yet)." The green step lists the smallest changes per behavior, ending at `+27` app-package tests and `51/51` repo-wide. The playbook is explicit that a compile-error red is valid *only* when the language requires the symbol to exist, and that the minimal stub must then be added to reach a genuine assertion failure.

Sources: [tdd-loop-playbook.md](.specify/extensions/tdd/templates/tdd-loop-playbook.md#L1-L152) [cycle-log.md](specs/002-dismiss-dialogues/tdd/cycle-log.md#L1-L32)

## The Test List: The Plan of Recorded Behaviors

The test list is a **table of behaviors**, each with a stable id, a description of the observable result, the task that implements it, and a state. The template defines a richer schema (frontmatter with `loop`, `profile`, `suite_baseline`; `A`/`U` id series; states `PENDING`/`RED`/`GREEN`/`DONE`/`BASELINE`/`BLOCKED`/`DROPPED`; a `kind` column), but the repository's actual test lists use a pragmatic four-column form: `ID | Behavior | Task | Status`. The `002` list has thirteen behaviors (`D1`–`D11` with `D3a`/`D3b`/`D9b` sub-variants), all `DONE`, and it closes with an honest note that `D3a`/`D3b`/`D9b` *"were appended in the fixes round."*

The test list's most important property is **traceability**: every behavior names the observable result and the criterion it serves, so a line that traces to nothing is either a missing requirement or scope creep. The `002` list demonstrates the golden-pin technique for script-content behaviors — `D3` and `D4` compare the shipped JavaScript source against a whitespace-normalized golden copy *"so any script edit is a deliberate diff,"* rather than asserting bare marker words that would pass for any script merely mentioning `fixed`. Ids are never renumbered because the cycle log references them; gaps are normal once something is dropped.

| ID Series (template) | Meaning | Repo Actual (`002`) |
|---|---|---|
| `A1, A2…` | Outer-loop acceptance behaviors | `D1, D2…` (traced to spec scenarios) |
| `U1, U2…` | Inner-loop unit behaviors | folded into `D` series |
| State | `PENDING→RED→GREEN→DONE` | `DONE` (with appended `D3a/D3b/D9b`) |
| `kind` | example/property/contract/… | golden-pin `example` |

Sources: [tdd-test-list-template.md](.specify/extensions/tdd/templates/tdd-test-list-template.md#L42-L159) [test-list.md](specs/002-dismiss-dialogues/tdd/test-list.md#L1-L32) [test-list.md](specs/010-webview-agent-tools/tdd/test-list.md#L1-L16)

## The Verification Audit: Cold-Context, Mutation-Checked

The `verification.md` is the **gate verdict**, written by `/speckit.tdd.verify` from cold context — reading the tests as written, not as intended. The quality rubric it grades against asks five questions in order: did the tests come first, do they assert behavior, would they catch a bug (measured by mutation), is every requirement covered, and are the tests worth keeping. It cross-checks three independent evidence sources: the cycle log (self-reported), git history (actual change order), and the test/source files as they stand. When the cycle log claims a red that history contradicts, history wins.

The `002` verification returns **PASS** and shows the full audit shape: a test-first-evidence section, an **acceptance-criteria coverage table** mapping each spec scenario to the behavior that covers it (`US2-2 → D3, D4`), a smells check, a **reasoned-mutants** section (flip the default to true → `D1` fails; remove the attempts clamp → `D6` fails; drop the golden pin → `D3` fails — each "Killed ✓"), and a non-blocking gaps section. The `010` verification follows the identical structure. The mutation step is the heart of the audit: a green suite is not evidence, so the auditor breaks the implementation in the smallest way that should violate each behavior and confirms a test catches it.

| Audit Section | Question Answered | `002` Example |
|---|---|---|
| Test-first evidence | Did red precede green? | RED compile failure, then `+27` green |
| Coverage table | Every scenario covered? | `US2-3 → D8` |
| Smells check | Tests assert behavior? | No logic beyond arrange/act/assert ✓ |
| Mutants | Would a bug be caught? | 6 mutants, all Killed ✓ |
| Gaps | Non-blocking holes? | Wall-clock timing not asserted (flaky) |

Sources: [tdd-test-quality-rubric.md](.specify/extensions/tdd/templates/tdd-test-quality-rubric.md#L1-L60) [verification.md](specs/002-dismiss-dialogues/tdd/verification.md#L1-L67) [verification.md](specs/010-webview-agent-tools/tdd/verification.md#L1-L38)

## The Orchestration: Commands, Hooks, and the zfa Engine

The pipeline is wired together by the **TDD extension**, which contributes four commands and three hooks. The commands are `speckit.tdd.setup` (detect the stack, write the profile), `speckit.tdd.plan` (derive the test list), `speckit.tdd.run` (drive the loop), and `speckit.tdd.verify` (audit). Each command is **zfa-delegating**: it first runs an engine-detection check (`zfa --version && test -f .zfa.json`) and, when the project is zuraffa-wired, dispatches to a deterministic `zfa tdd …` command rather than re-deriving anything. The LLM's role narrows to handling honest stops — fixing genuine reds and remediation — and a fallback LLM-guided path exists only for non-zuraffa projects.

The hooks are what make the discipline **non-optional**. The `after_tasks` hook runs `speckit.tdd.plan` (generate the test list, reorder tasks). The `before_implement` hook runs `speckit.tdd.run` with `optional: false` — the extension's own comment explains this is deliberate: an optional pre-hook would merely print its offer while `/speckit.implement` writes the whole feature in the same run, *"which is the exact failure this hook exists to prevent."* The `after_implement` hook runs `speckit.tdd.verify`. All of this is registered in `.specify/extensions.yml` with `auto_execute_hooks: true`, alongside git auto-commit hooks that bracket every phase.

```mermaid
graph LR
    S["specify"] --> SP["review-spec gate"]
    SP --> P["plan"]
    P --> T["tasks"]
    T -->|after_tasks| TP["tdd.plan<br/>test-list + reorder"]
    TP --> I["implement"]
    I -->|before_implement<br/>MANDATORY| TR["tdd.run<br/>red→green loop"]
    TR -->|after_implement| V["tdd.verify<br/>mutation audit"]
```

| Command | zfa Dispatch | Exit Semantics |
|---|---|---|
| `tdd.setup` | records zfa as engine | proves each command once |
| `tdd.plan` | `zfa tdd plan <slug>` | 0=written, 1=honest gap, 2=grammar, 3=drift |
| `tdd.run` | `zfa tdd run <slug> --timeout 25` | complete / stopped at honest red |
| `tdd.verify` | `zfa tdd verify --feature <slug>` | passed / preflight_red / survived |

Sources: [extension.yml](.specify/extensions/tdd/extension.yml#L20-L54) [speckit.tdd.run.md](.specify/extensions/tdd/commands/speckit.tdd.run.md#L20-L72) [extensions.yml](.specify/extensions.yml#L1-L10) [workflow.yml](.specify/workflows/speckit/workflow.yml#L42-L78)

## The Memory Anchors: Profile and Constitution

Two memory files under `.specify/memory/` ground the whole process in verified fact rather than guesswork. The **TDD profile** (`tdd-profile.md`) records the detected stack — a *"pure Dart federated plugin monorepo (no Flutter runtime needed)"* — the exact proven commands per step (`dart pub get`, `dart analyze`, `dart test`, and the whole-repo loop), the five packages and their roles, and the baseline at detection (41 tests, analyze clean). Its conventions define what counts as red proof (the new test file fails to compile or fails assertions before the behavior exists) and where behavior tests live (`test/<feature>_test.dart`, with evidence recorded in `specs/<NNN>-<slug>/tdd/cycle-log.md`). The setup command's rule is absolute: *"Never write a command you have not proven."*

The **constitution** (`constitution.md`) is the higher-order principles file, still in template form here, but the setup command specifies the TDD principle it must carry: *"No implementation without a failing test that proves the need. Evidence of red before green is recorded per behavior. A green suite without recorded red history is unproven work."* Together these two files are the reference the plan's Constitution Check reads and the audit grades against — they are the reason the process is reproducible across machines and sessions rather than dependent on any one author's memory.

| Memory File | Role | Key Recorded Fact |
|---|---|---|
| `tdd-profile.md` | Stack + proven commands | `dart test`; baseline 41 tests green |
| `constitution.md` | Governing principles | TDD non-negotiable (template form) |

Sources: [tdd-profile.md](.specify/memory/tdd-profile.md#L1-L39) [speckit.tdd.setup.md](.specify/extensions/tdd/commands/speckit.tdd.setup.md#L27-L48) [constitution.md](.specify/memory/constitution.md#L1-L51)

## Feature Lineage: How the Specs Map to the Migration

The `specs/` tree is not just a process artifact — it is the **migration ledger** for porting the `zikzak_inappwebview` feature surface into the clean zuraffa architecture. `FEATURES.md` is the master inventory: it lists every zikzak feature, its source location, the zuraffa spec that ports it, and its status. Tier A (value-add features) maps nine zikzak capabilities to specs `002`–`010`, one branch and PR each. Tier B (internal rewrites) is marked superseded because the clean federated architecture already embodies their target state. Tier C (upstream flutter surface — render widgets, web messaging, `InAppBrowser`, etc.) is deliberately deferred behind future specs.

This lineage explains why the specs read the way they do — each is a *reshaping* of an upstream feature into the clean API, and the spec's **Input** field records that provenance explicitly. The `002` spec's input notes it was *"Ported from `zikzak_inappwebview` spec 002 … reshaped for the zuraffa clean API."* The MVP (`001`) is the foundation the rest build on: the `FEATURES.md` header records that spec 001 already delivered headless lifecycle, navigation, HTML retrieval, JS evaluation, cookie store, typed settings, and module wiring.

| Tier | Meaning | Specs |
|---|---|---|
| A | Value-add features ported | `002`–`010` (one PR each) |
| B | Internal rewrites, superseded | absorbed into A |
| C | Upstream surface, deferred | future specs on demand |

Sources: [FEATURES.md](specs/FEATURES.md#L1-L43) [spec.md](specs/002-dismiss-dialogues/spec.md#L9-L14)

## Reading Progression

Having read this page, the natural next steps depend on your goal. To understand how the ported behaviors are actually tested at the unit level with fake ports and offline channel fakes, continue to [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes). To see the broader migration scope and what was deliberately left out, read [Feature Lineage, Migration Scope, and Deliberately Deferred Surface](26-feature-lineage-migration-scope-and-deliberately-deferred-surface). For the privacy implications of the plaintext artifacts these specs produce (sessions, cassettes), see [Security and Privacy Boundaries: Plaintext Sessions, Cassettes, Redaction Limits](27-security-and-privacy-boundaries-plaintext-sessions-cassettes-redaction-limits). To ground the "no Flutter runtime" claim behind the whole TDD profile, revisit [Local Development Loop: Pub Get, Test, Analyze Per Package](3-local-development-loop-pub-get-test-analyze-per-package).