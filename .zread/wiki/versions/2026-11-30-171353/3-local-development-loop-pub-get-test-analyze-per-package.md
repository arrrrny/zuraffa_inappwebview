This page is the operational core of day-to-day work on `zuraffa_inappwebview`: how to resolve dependencies, run the tests, and prove the tree is analytically clean — **one package at a time, from inside that package's directory**. There is no root-level `pubspec.yaml`, no `melos.yaml`, and no workspace file in this repository, so the loop is deliberately manual and explicit: five independent Dart packages, each with its own `pub get` / `test` / `analyze`. Everything here runs on the Dart VM; nothing in this repo requires a Flutter runtime, an emulator, or native code to be present.

Sources: [README.md](README.md#L88-L98), [tdd-profile.md](.specify/memory/tdd-profile.md#L1-L17)

## Why the Loop Is Per Package

The repository is a **federated plugin monorepo**: `zuraffa_inappwebview` is the app-facing package, `zuraffa_inappwebview_platform` is the shared channel-envelope core, and `_android` / `_ios` / `_macos` are thin adapters. Each one is a separately publishable unit with its own `pubspec.yaml`, its own `analysis_options.yaml`, and its own `test/` directory, and each declares its in-family siblings as **hosted caret constraints** (`zuraffa_inappwebview: ^7.6.1`). Because pub resolves from the nearest `pubspec.yaml` upward and there is no parent manifest to unify them, running a command at the repository root resolves nothing at all — you must `cd` into a package first.

```mermaid
flowchart TD
    A[cd packages/&lt;name&gt;] --> B[dart pub get]
    B --> C{dart analyze}
    C -- "No issues found!" --> D[dart test]
    C -- issues --> C1[fix lint / type error] --> C
    D -- green --> E[package done]
    D -- red --> D1{expected red?}
    D1 -- "yes: new behavior test" --> F[write the implementation] --> D
    D1 -- "no: misfire" --> G[STOP + report + workaround] --> D
    E --> H{next package?}
    H -- yes --> A
    H -- no --> I[whole-repo sweep green]
```

Sources: [tdd-profile.md](.specify/memory/tdd-profile.md#L10-L17), [AGENTS.md](AGENTS.md#L19-L37)

## Step 1 — `dart pub get` and What Actually Resolves

Run `dart pub get` once per package, and again whenever you edit a `pubspec.yaml`. All five packages require **Dart SDK `^3.11.0`**, so an older SDK fails at resolution rather than at compile time. Two details of the manifest topology matter more than they first appear, and both are visible in the table below: the three adapters redirect their in-family dependencies to their `packages/` siblings through a **committed `pubspec_overrides.yaml`**, while the app-facing package and the platform core do not — they resolve `zuraffa` and `zuraffa_inappwebview` from pub.dev, which means `pub get` in those two packages needs network access and pins you to the *published* sibling, not your working tree.

| Package | In-family deps declared in `pubspec.yaml` | Local sibling override file | Practical consequence |
| --- | --- | --- | --- |
| `zuraffa_inappwebview` | `zuraffa: ^7.6.1` | none | resolves `zuraffa` from pub.dev |
| `zuraffa_inappwebview_platform` | `zuraffa`, `zuraffa_inappwebview` | none | compiles against the **published** app package |
| `zuraffa_inappwebview_android` | `zuraffa`, app, platform | `pubspec_overrides.yaml` | compiles against your local siblings |
| `zuraffa_inappwebview_ios` | `zuraffa`, app, platform | `pubspec_overrides.yaml` | compiles against your local siblings |
| `zuraffa_inappwebview_macos` | `zuraffa`, app, platform | `pubspec_overrides.yaml` | compiles against your local siblings |

Sources: [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L8-L17), [pubspec.yaml](packages/zuraffa_inappwebview_platform/pubspec.yaml#L8-L23), [pubspec_overrides.yaml](packages/zuraffa_inappwebview_android/pubspec_overrides.yaml#L1-L9)

The override file is short and identical across the three adapters: it maps `zuraffa_inappwebview` to `../zuraffa_inappwebview` and `zuraffa_inappwebview_platform` to `../zuraffa_inappwebview_platform`, and re-states the fleet-wide `xml: 7.1.0` pin. That pin also appears in every `pubspec.yaml` under `dependency_overrides`, and it exists for a transitive reason: graphs that still pull the abandoned `minio` package drag in `xml` 6.x, so the override forces a single modern `xml` across the family. Because **pub never archives `pubspec_overrides.yaml`**, publishing still ships the hosted caret constraints — the local wiring is dev-only by construction, and `scripts/restore_dev_setup.sh` exists only to assert the three files are present (it exits non-zero with `MISSING packages/<pkg>/pubspec_overrides.yaml` if one is absent).

Sources: [pubspec_overrides.yaml](packages/zuraffa_inappwebview_ios/pubspec_overrides.yaml#L1-L9), [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L27-L30), [restore_dev_setup.sh](scripts/restore_dev_setup.sh#L10-L22)

One more resolution fact worth internalizing early: **`pubspec.lock` is gitignored** and no lockfile is tracked anywhere in the repository, so every `pub get` re-resolves from the declared constraints. Two developers on the same commit can therefore resolve different transitive versions, which is exactly why the fleet rule requires aligning declared constraints to what actually resolved before a release.

Sources: [.gitignore](.gitignore#L1-L6), [AGENTS.md](AGENTS.md#L175-L188)

## Step 2 — `dart test`, With the Concurrency Cap

Tests are plain `package:test` suites — no `flutter_test`, no widget tests, no `dart_test.yaml`, and no `flutter_test_config.dart` anywhere in the tree. Run them with the concurrency flag **every time**: `dart test -j 2` (or `dart test --concurrency=2`). The cap of 2 is a fleet guard, not a preference — an un-capped test fan once starved the shared host — and since this repo has no `dart_test.yaml` to default the setting, the flag is the only lever available.

Sources: [AGENTS.md](AGENTS.md#L153-L173), [tdd-profile.md](.specify/memory/tdd-profile.md#L32-L38)

The suites are hermetic by design, which is what makes the loop fast and offline-friendly. The app-facing tests drive a hand-written `FakeWebviewPort` that lives in `webview_service_test.dart` and is imported by sibling test files (`import 'webview_service_test.dart' show FakeWebviewPort;`), while the adapter tests inject a **scripted channel** — an `AndroidWebviewChannel(invoke: (method, args) async { … })` closure that records the method name and arguments and returns a canned payload or a canned native error. No Kotlin or Swift handler is involved, so a red adapter test always means your Dart-side envelope or taxonomy is wrong, never the platform.

Sources: [webview_module_test.dart](packages/zuraffa_inappwebview/test/webview_module_test.dart#L1-L18), [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L1-L33)

| Package | Test files | `test(...)` cases in the current tree | What the suite pins |
| --- | --- | --- | --- |
| `zuraffa_inappwebview` | 12 | 130 | lifecycle, navigation, cookies, pool, recipes, VCR, sessions, agent tools |
| `zuraffa_inappwebview_platform` | 1 | 6 | channel envelope: timeouts, payload decode, error mapping |
| `zuraffa_inappwebview_android` | 1 | 25 | per-operation method name + args + typed native errors |
| `zuraffa_inappwebview_ios` | 1 | 25 | same contract, iOS adapter |
| `zuraffa_inappwebview_macos` | 1 | 25 | same contract, macOS adapter |

Sources: [test/](packages/zuraffa_inappwebview/test), [platform_webview_envelope_test.dart](packages/zuraffa_inappwebview_platform/test/platform_webview_envelope_test.dart#L1-L1)

A note on the numbers, because you will meet older ones in the wild: the README still quotes the MVP-era baseline of **41 tests** and spec 010's cycle log records **147/147** at that feature's close. The table above is counted from the current working tree, so treat it as the live figure and the others as historical evidence.

Sources: [README.md](README.md#L94-L94), [cycle-log.md](specs/010-webview-agent-tools/tdd/cycle-log.md#L32-L32)

## Step 3 — `dart analyze` Must Be Silent

Every package's `analysis_options.yaml` is a single line — `include: package:lints/recommended.yaml` — so the analyzer surface is identical across all five and there are no per-package rule exceptions to memorize. The pass condition is literal: `dart analyze` must print `No issues found!`. Because `lints: ^4.0.0` is a dev dependency of each package, the ruleset is resolved by the same `pub get` you already ran, and an analyzer failure is almost always a genuine type error rather than a style nit.

Sources: [analysis_options.yaml](packages/zuraffa_inappwebview/analysis_options.yaml#L1-L2), [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L15-L17)

## The Whole-Repo Sweep

When you want one signal for all five packages, the recorded form is a shell loop rather than a tool: `for p in packages/*/; do (cd "$p" && dart test); done`. Add the concurrency flag to keep the fleet guard satisfied even in the sweep. This is the command to run before you open a pull request, and it is the same shape the TDD profile records as the authoritative per-repo command set.

Sources: [tdd-profile.md](.specify/memory/tdd-profile.md#L10-L17)

## Reading a Red Result Correctly

In this repository a failing test is **evidence**, not noise, and the loop has a defined protocol for it. A *designed red* is a new behavior test that fails to compile or fails its assertions before the implementation exists — that is the RED half of the cycle, and the correct response is to write the implementation and re-run. Anything else is a **misfire**: stop on the first one, report it upstream with the failing command and expected-versus-actual output, continue with a documented workaround, and leave a code comment explaining it.

| Symptom | Classification | Action |
| --- | --- | --- |
| new test file fails to compile (`Method not found: '…'`) | designed red | implement the behavior, re-run `dart test -j 2` |
| assertion fails after implementation landed | misfire | stop, report, work around, comment |
| `pub get` cannot resolve siblings in `_platform` | expected topology | it resolves hosted; use an adapter package for local-sibling work |
| `MISSING packages/<pkg>/pubspec_overrides.yaml` | broken checkout | restore the committed override file |
| analyzer reports issues | real defect | fix; do not silence the recommended ruleset |

Sources: [cycle-log.md](specs/010-webview-agent-tools/tdd/cycle-log.md#L8-L14), [AGENTS.md](AGENTS.md#L19-L37), [restore_dev_setup.sh](scripts/restore_dev_setup.sh#L13-L19)

Each completed loop leaves a written trace: behavior tests live in `test/<feature>_test.dart`, and the per-behavior red/green evidence is recorded in `specs/<NNN>-<slug>/tdd/cycle-log.md` alongside a `test-list.md` of the numbered behaviors (W1–W17, WA1–WA6, A1–A8, …). If you add behavior, you add a numbered test and a cycle-log entry — that pairing is what makes the suite auditable later.

Sources: [tdd-profile.md](.specify/memory/tdd-profile.md#L34-L37), [test-list.md](specs/001-zuraffa-mvp/tdd/test-list.md#L1-L1)

## Where to Go Next

The loop above is the setup half of local tooling; the wiring half — how an adapter's port gets registered and what happens when it is not — is covered in [Wiring a Platform Adapter and the Unwired-Port Fallback](4-wiring-a-platform-adapter-and-the-unwired-port-fallback). To understand *why* the packages resolve the way they do, read [Federated Package Topology and Shared Platform Core](6-federated-package-topology-and-shared-platform-core). For how these same suites are built from fakes rather than devices, see [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes), and for what happens after green, [Release Pipeline: Version Bumping, Ordered Publish, Changelog Propagation](5-release-pipeline-version-bumping-ordered-publish-changelog-propagation).