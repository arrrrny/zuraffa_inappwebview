---
schema_version: 1
repo: arrrrny/zuraffa_inappwebview
layout: multi-package
primary_package: zuraffa_inappwebview@8.0.0-dev.63
generated_from_commit: 6c13e78
existing_example_status: stub
packages:
  - name: zuraffa_inappwebview
    path: packages/zuraffa_inappwebview
    kind: dart
    example_dir: packages/zuraffa_inappwebview/example
    entrypoint: packages/zuraffa_inappwebview/example/bin/zuraffa_inappwebview_example.dart
  - name: zuraffa_inappwebview_platform
    path: packages/zuraffa_inappwebview_platform
    kind: dart
    example_dir: packages/zuraffa_inappwebview_platform/example
    entrypoint: packages/zuraffa_inappwebview_platform/example/bin/zuraffa_inappwebview_platform_example.dart
  - name: zuraffa_inappwebview_android
    path: packages/zuraffa_inappwebview_android
    kind: dart
    example_dir: packages/zuraffa_inappwebview_android/example
    entrypoint: packages/zuraffa_inappwebview_android/example/bin/zuraffa_inappwebview_android_example.dart
  - name: zuraffa_inappwebview_ios
    path: packages/zuraffa_inappwebview_ios
    kind: dart
    example_dir: packages/zuraffa_inappwebview_ios/example
    entrypoint: packages/zuraffa_inappwebview_ios/example/bin/zuraffa_inappwebview_ios_example.dart
  - name: zuraffa_inappwebview_macos
    path: packages/zuraffa_inappwebview_macos
    kind: dart
    example_dir: packages/zuraffa_inappwebview_macos/example
    entrypoint: packages/zuraffa_inappwebview_macos/example/bin/zuraffa_inappwebview_macos_example.dart
total_requirements: 12
---

# Example Plan — zuraffa_inappwebview

## 1. Package Mission, Ecosystem Role & Repo Rules

- **Mission**: A 5-package federated monorepo providing a Zuraffa-native in-app WebView API (`WebviewPort`, `WebviewService`, headless pool, cookie store, JS evaluation, capture/redaction, portable sessions, recipe recording/replay, VCR cassettes, and agent tools) plus platform channel envelope and Android/iOS/macOS adapters riding injected channels with zero native code required for Dart verification.
- **Ecosystem role**: **Deprecation notice** — per Oracle Decision 4 (2026-12-12, `specs/011-deprecation-migration-pointer/spec.md`), `arrrrny/zuraffa_webview` is the sole v8 WebView successor; `zuraffa_inappwebview` is excluded from v8 migration fan-out (though the packages on disk currently declare version `8.0.0-dev.63` and depend on `zuraffa: ^8.0.0-dev.63` with `dependency_overrides: xml: 7.2.0`). All 5 packages are pure-Dart (`flutter: false`).
- **Package & barrel inventory** (5 publishable packages, 5 barrels, 67 primary symbols total, 0 CLI executables):
  - `zuraffa_inappwebview` (`packages/zuraffa_inappwebview`): `lib/zuraffa_inappwebview.dart` (49 primary symbols)
  - `zuraffa_inappwebview_platform` (`packages/zuraffa_inappwebview_platform`): `lib/zuraffa_inappwebview_platform.dart` (6 primary symbols)
  - `zuraffa_inappwebview_android` (`packages/zuraffa_inappwebview_android`): `lib/zuraffa_inappwebview_android.dart` (4 primary symbols)
  - `zuraffa_inappwebview_ios` (`packages/zuraffa_inappwebview_ios`): `lib/zuraffa_inappwebview_ios.dart` (4 primary symbols)
  - `zuraffa_inappwebview_macos` (`packages/zuraffa_inappwebview_macos`): `lib/zuraffa_inappwebview_macos.dart` (4 primary symbols)
- **Mandatory repo rules** (from `AGENTS.md` and `~/.agents/AGENTS.md`):
  - Test concurrency cap: always pass `dart test -j 2` per fleet guard (`arrrrny/forklift#176`).
  - Misfire rule: stop on the first misfire, file an issue via `/oracle-create-issue`, apply a minimal documented workaround, and continue.
  - Typed exceptions only: adapters map channel errors through `PlatformErrorMapper` into typed `*WebviewException` / `WebviewException` instances — never leak raw exceptions.
  - Note the stale `pubspec.yaml` comment claiming `7.x` while dependencies are `^8.0.0-dev.63` — treat as a drift probe, do not edit package `pubspec.yaml` during example work.
  - Spelling rule: GitHub owner is `arrrrny` (exactly four `r`s).

## 2. Current Example Audit & Pub.dev Compliance Gap

All 5 publishable packages have **zero** Dart example files. The root `example/README.md` (31 lines) references stale, non-existent `flutter_inappwebview`/`zikzak_inappwebview` symbols (`InAppWebView`, `URLRequest`, `InAppWebViewController`). Every sibling `packages/<pkg>/example/` contains only a 13-line placeholder `README.md`.

| Check | Current State | Required Target | Gap? |
| ----- | ------------- | --------------- | ---- |
| Example directory location | Placeholder `example/README.md` at root + each of 5 `packages/*/example/` | Runnable `example/` inside each of the 5 publishable packages | Yes |
| `example/pubspec.yaml` | Missing in ALL 5 packages | `publish_to: none` + local `path: ../` dep (plus sibling `path:` overrides as needed) | Yes |
| `example/README.md` | Stale root README (fake symbols) + 5 placeholder 13-line READMEs | Accurate feature × surface × assertion table + offline run commands | Yes |
| Entrypoint (`bin/<pkg>_example.dart`) | Missing in ALL 5 packages (0 Dart lines total) | Self-verifying runnable demo exiting non-zero on failure in each package | Yes |
| Headless verification test | Not applicable (all 5 packages are pure Dart) | Runnable via `dart run` in each package's `example/` | Yes |
| Primary API coverage | 0 / 67 primary symbols covered (0.0%) | 67 / 67 primary symbols covered across all 5 packages | Yes |

### Per-Package Sibling Table

| Package | Path | `example_dir` | Barrels | Primary Symbols | Current Dart Files |
| ------- | ---- | ------------- | ------- | --------------- | ------------------ |
| `zuraffa_inappwebview` | `packages/zuraffa_inappwebview` | `packages/zuraffa_inappwebview/example` | `zuraffa_inappwebview.dart` | 49 | 0 |
| `zuraffa_inappwebview_platform` | `packages/zuraffa_inappwebview_platform` | `packages/zuraffa_inappwebview_platform/example` | `zuraffa_inappwebview_platform.dart` | 6 | 0 |
| `zuraffa_inappwebview_android` | `packages/zuraffa_inappwebview_android` | `packages/zuraffa_inappwebview_android/example` | `zuraffa_inappwebview_android.dart` | 4 | 0 |
| `zuraffa_inappwebview_ios` | `packages/zuraffa_inappwebview_ios` | `packages/zuraffa_inappwebview_ios/example` | `zuraffa_inappwebview_ios.dart` | 4 | 0 |
| `zuraffa_inappwebview_macos` | `packages/zuraffa_inappwebview_macos` | `packages/zuraffa_inappwebview_macos/example` | `zuraffa_inappwebview_macos.dart` | 4 | 0 |

## 3. Execution & Verification Harness

Run once inside each of the 5 package `example/` directories (all 100% offline using fake `ChannelInvoke` functions and in-memory `WebviewPort` implementations):

```bash
for dir in \
  packages/zuraffa_inappwebview/example \
  packages/zuraffa_inappwebview_platform/example \
  packages/zuraffa_inappwebview_android/example \
  packages/zuraffa_inappwebview_ios/example \
  packages/zuraffa_inappwebview_macos/example; do
  (
    cd "$dir"
    dart pub get
    dart format --output=none --set-exit-if-changed .
    dart analyze --fatal-infos
    dart run
  )
done
```

Note: Because sibling packages declare hosted dependencies (`zuraffa_inappwebview: ^8.0.0-dev.63`, `zuraffa_inappwebview_platform: ^8.0.0-dev.63`), each sibling `example/pubspec.yaml` must include `dependency_overrides:` pointing to local sibling `path:` checkouts (`../../zuraffa_inappwebview`, `../../zuraffa_inappwebview_platform`) and `xml: 7.2.0` if required to match the package's lock policy.

- **Exit-code & output contract**: Each package example prints `[PASS] REQ-XX: <title>` for its requirements, `[WORKAROUND arrrrny/<repo>#N]` or `[BLOCKED arrrrny/<repo>#N]` if an issue was filed, and ends with `ALL CHECKS PASSED` (exit 0). Any unexpected assertion failure exits non-zero.
- **Offline determinism strategy**: Implement a pure-Dart fake `WebviewPort` for `zuraffa_inappwebview`, a fake `ChannelInvoke` + `StreamController` `ChannelEventSource` for `zuraffa_inappwebview_platform`, and fake platform channels (`AndroidWebviewChannel`, `IosWebviewChannel`, `MacosWebviewChannel`) for the 3 OS adapter packages. Zero native engines, emulators, or internet calls.

## 4. Exhaustive Requirements Matrix

| ID | Package / Barrel | Feature Area | Public Surface | Core Assertions | Status |
| -- | ---------------- | ------------ | -------------- | --------------- | ------ |
| REQ-01 | `zuraffa_inappwebview` / `zuraffa_inappwebview.dart` | Value Types & Settings | `WebviewUri`, `WebviewSettings`, `WebviewCookie`, `ScreenshotFormat`, `ScreenshotConfiguration` | Scheme validation (http/https/about:blank), settings defaults, cookie/screenshot fields | PENDING |
| REQ-02 | `zuraffa_inappwebview` / `zuraffa_inappwebview.dart` | DI Module, Unwired Port & Exceptions | `WebviewModule`, `registerWebview`, `WebviewPort`, `UnwiredWebviewPort`, `WebviewException` | Unwired calls throw typed `WebviewException('port_not_wired')`; `WebviewModule` & `registerWebview` wire cleanly | PENDING |
| REQ-03 | `zuraffa_inappwebview` / `zuraffa_inappwebview.dart` | Service Lifecycle, Pool & Use Cases | `WebviewService`, `WebviewPool`, `LoadUrlParams`, `LoadUrlUseCase`, `EvaluateJavascriptParams`, `EvaluateJavascriptUseCase`, `SetCookieParams`, `SetCookieUseCase` | Headless create/run/load/eval/cookie/dispose lifecycle, typed lifecycle errors, pool acquire/release | PENDING |
| REQ-04 | `zuraffa_inappwebview` / `zuraffa_inappwebview.dart` | Dialogue Dismiss Policy & Script | `DialogueDismissScript`, `DialogueDismissPolicy` | Policy evaluation and deterministic JS script emission for alert/confirm/prompt | PENDING |
| REQ-05 | `zuraffa_inappwebview` / `zuraffa_inappwebview.dart` | Network Capture & Secret Redaction | `WebviewCaptureEntry`, `WebviewCaptureFilter`, `CaptureBudget`, `CaptureSecretRedactor`, `NetworkCaptureManager`, `kRedactionMarker` | Filter matching, budget cap enforcement, secret redaction with `kRedactionMarker` | PENDING |
| REQ-06 | `zuraffa_inappwebview` / `zuraffa_inappwebview.dart` | Navigation Tracking | `WebviewNavigationPhase`, `WebviewNavigationEvent`, `UrlVisit`, `NavigationTracker` | Phase transitions, visit history ordering, duplicate/error event handling | PENDING |
| REQ-07 | `zuraffa_inappwebview` / `zuraffa_inappwebview.dart` | Portable Sessions & Store | `PortableSession`, `WebviewSessionStore`, `WebViewSessions` | Export/import round-trip, cookie/state persistence offline, missing session lookup | PENDING |
| REQ-08 | `zuraffa_inappwebview` / `zuraffa_inappwebview.dart` | Recipes, VCR Cassettes & Agent Tools | `RecipeStep`, `RecipeUrlStep`, `RecipeTapStep`, `SessionRecipe`, `RecipeDriver`, `RecipeRecorder`, `ReplayProgress`, `ReplayResult`, `WebviewServiceRecipeDriver`, `replay`, `CassetteEntry`, `Cassette`, `VcrRecorder`, `VcrReplayer`, `ScreenshotArtifactSink`, `WebviewAgentTools` | Record & replay recipe steps, VCR cassette record/replay round-trip, screenshot sink & agent tools invocation | PENDING |
| REQ-09 | `zuraffa_inappwebview_platform` / `zuraffa_inappwebview_platform.dart` | Shared Channel Envelope & Error Mapping | `ChannelInvoke`, `PlatformExceptionFactory`, `PlatformErrorMapper`, `TypedErrorPredicate`, `ChannelEventSource`, `PlatformWebviewEnvelope` | Success envelope calls, timeout/error mapping to typed exceptions, event stream subscription | PENDING |
| REQ-10 | `zuraffa_inappwebview_android` / `zuraffa_inappwebview_android.dart` | Android Adapter (Fake Channel) | `registerAndroidWebviewDependencies`, `AndroidWebviewChannel`, `AndroidWebviewException`, `AndroidWebviewPort` | DI registration, full headless/nav/JS/cookie dispatch over fake channel, typed `AndroidWebviewException` | PENDING |
| REQ-11 | `zuraffa_inappwebview_ios` / `zuraffa_inappwebview_ios.dart` | iOS Adapter (Fake Channel) | `registerIosWebviewDependencies`, `IosWebviewChannel`, `IosWebviewException`, `IosWebviewPort` | DI registration, full headless/nav/JS/cookie dispatch over fake channel, typed `IosWebviewException` | PENDING |
| REQ-12 | `zuraffa_inappwebview_macos` / `zuraffa_inappwebview_macos.dart` | macOS Adapter (Fake Channel) | `registerMacosWebviewDependencies`, `MacosWebviewChannel`, `MacosWebviewException`, `MacosWebviewPort` | DI registration, full headless/nav/JS/cookie dispatch over fake channel, typed `MacosWebviewException` | PENDING |

### REQ-01: Value Types, URI Validation, Settings & Screenshot Config

- **Package & Barrel(s)**: `zuraffa_inappwebview` — `package:zuraffa_inappwebview/zuraffa_inappwebview.dart`
- **Target Example File(s)**: `packages/zuraffa_inappwebview/example/bin/zuraffa_inappwebview_example.dart`
- **Public Surface Covered**: `WebviewUri`, `WebviewSettings`, `WebviewCookie`, `ScreenshotFormat`, `ScreenshotConfiguration`
- **Scenario to Implement**: Construct valid `WebviewUri` instances for `http`, `https`, and `about:blank`, attempt disallowed schemes (`javascript:`, `file://`, empty string), configure `WebviewSettings` (UA, JS, incognito, media gestures, zoom, load timeout), build `WebviewCookie`, and iterate every `ScreenshotFormat` inside `ScreenshotConfiguration`.
- **Assertions Required**:
  - `WebviewUri` accepts `http`, `https`, and `about:blank` and rejects disallowed schemes with a typed error.
  - `WebviewSettings`, `WebviewCookie`, and `ScreenshotConfiguration` preserve all configured fields and defaults.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check whether `WebviewUri` rejects uppercase schemes (`HTTPS://`) or malformed URIs inconsistently.
  - Verify `WebviewCookie` equality and serialization of optional expiry/path/secure attributes.

### REQ-02: DI Module, Unwired Port & Typed Exceptions

- **Package & Barrel(s)**: `zuraffa_inappwebview` — `package:zuraffa_inappwebview/zuraffa_inappwebview.dart`
- **Target Example File(s)**: `packages/zuraffa_inappwebview/example/bin/zuraffa_inappwebview_example.dart`
- **Public Surface Covered**: `WebviewModule`, `registerWebview`, `WebviewPort`, `UnwiredWebviewPort`, `WebviewException`
- **Scenario to Implement**: Boot a `ZuraffaEngine` with `WebviewModule()` (and test direct `registerWebview` helper) without wiring a platform adapter, verify every call surfaces `WebviewException('port_not_wired')`, then override with a fake `WebviewPort` and confirm resolution succeeds.
- **Assertions Required**:
  - `UnwiredWebviewPort` throws typed `WebviewException` with code `'port_not_wired'` on headless, navigation, JS, and cookie calls.
  - `WebviewModule` registers `WebviewService` and the 3 use cases cleanly; `registerWebview` works identically.
  - Engine shuts down cleanly with zero leaked handles.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check whether `WebviewModule` compiles and runs against `zuraffa: ^8.0.0-dev.63` (the `pubspec.yaml` comment still mentions `7.x`).
  - Check whether `ZuraffaEngine` version gating rejects mismatched module versions gracefully.

### REQ-03: Service Lifecycle, Pool & Use Cases

- **Package & Barrel(s)**: `zuraffa_inappwebview` — `package:zuraffa_inappwebview/zuraffa_inappwebview.dart`
- **Target Example File(s)**: `packages/zuraffa_inappwebview/example/bin/zuraffa_inappwebview_example.dart`
- **Public Surface Covered**: `WebviewService`, `WebviewPool`, `LoadUrlParams`, `LoadUrlUseCase`, `EvaluateJavascriptParams`, `EvaluateJavascriptUseCase`, `SetCookieParams`, `SetCookieUseCase`
- **Scenario to Implement**: Drive a full headless lifecycle on `WebviewService` over an in-memory fake `WebviewPort`: `createHeadless` → `runHeadless` → `LoadUrlUseCase` → `currentUrl` / `getHtml` → `EvaluateJavascriptUseCase` → `SetCookieUseCase` / `getCookies` / `deleteCookie` / `deleteAllCookies` → `disposeHeadless`. Trigger duplicate create (`already_created`), missing ID (`not_created`), and double run (`already_running`). Exercise `WebviewPool` acquire/release and capacity limits.
- **Assertions Required**:
  - Happy path completes with expected URL, HTML, JS evaluation result, and cookie mutations.
  - Lifecycle errors surface typed `WebviewException` codes (`already_created`, `not_created`, `already_running`).
  - `WebviewPool` reuses idle views and disposes cleanly.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check whether `disposeHeadless` is idempotent or throws `not_created` on second call.
  - Check whether `LoadUrlUseCase`, `EvaluateJavascriptUseCase`, and `SetCookieUseCase` pass headers/params cleanly without dropping optional fields.

### REQ-04: Dialogue Dismiss Script & Policy

- **Package & Barrel(s)**: `zuraffa_inappwebview` — `package:zuraffa_inappwebview/zuraffa_inappwebview.dart`
- **Target Example File(s)**: `packages/zuraffa_inappwebview/example/bin/zuraffa_inappwebview_example.dart`
- **Public Surface Covered**: `DialogueDismissScript`, `DialogueDismissPolicy`
- **Scenario to Implement**: Instantiate `DialogueDismissPolicy` variants/configurations and generate JavaScript snippets via `DialogueDismissScript`. Assert generated scripts are syntactically coherent strings covering configured dialog types (alert/confirm/prompt/beforeunload as exposed).
- **Assertions Required**:
  - `DialogueDismissPolicy` presets/flags reflect configured handling behavior.
  - `DialogueDismissScript` emits deterministic non-empty JS matching the policy.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check whether disabled policies still emit intrusive global overrides.

### REQ-05: Network Capture, Filtering, Budgets & Secret Redaction

- **Package & Barrel(s)**: `zuraffa_inappwebview` — `package:zuraffa_inappwebview/zuraffa_inappwebview.dart`
- **Target Example File(s)**: `packages/zuraffa_inappwebview/example/bin/zuraffa_inappwebview_example.dart`
- **Public Surface Covered**: `WebviewCaptureEntry`, `WebviewCaptureFilter`, `CaptureBudget`, `CaptureSecretRedactor`, `NetworkCaptureManager`, `kRedactionMarker`
- **Scenario to Implement**: Feed synthetic `WebviewCaptureEntry` records (containing Authorization headers, cookies, API keys, and matching/non-matching URLs) through `WebviewCaptureFilter`, `CaptureSecretRedactor`, `CaptureBudget`, and `NetworkCaptureManager`.
- **Assertions Required**:
  - `WebviewCaptureFilter` keeps matching entries and drops non-matching ones.
  - `CaptureSecretRedactor` replaces secret values with `kRedactionMarker`.
  - `CaptureBudget` enforces max entry/byte limits and `NetworkCaptureManager` records/clears captured entries deterministically.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Probe case-insensitive HTTP header redaction (`authorization` vs `Authorization`, `set-cookie` vs `Set-Cookie`).
  - Probe oversized single entry exceeding `CaptureBudget`.

### REQ-06: Navigation Tracking

- **Package & Barrel(s)**: `zuraffa_inappwebview` — `package:zuraffa_inappwebview/zuraffa_inappwebview.dart`
- **Target Example File(s)**: `packages/zuraffa_inappwebview/example/bin/zuraffa_inappwebview_example.dart`
- **Public Surface Covered**: `WebviewNavigationPhase`, `WebviewNavigationEvent`, `UrlVisit`, `NavigationTracker`
- **Scenario to Implement**: Emit a sequence of `WebviewNavigationEvent` values spanning every `WebviewNavigationPhase` (start, redirect/progress, finish, failure) into `NavigationTracker`, and inspect recorded `UrlVisit` entries and current phase.
- **Assertions Required**:
  - Every `WebviewNavigationPhase` transition updates tracker state accurately.
  - `UrlVisit` history preserves ordering, timestamps, and final URLs.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check whether out-of-order events or error transitions leave `NavigationTracker` stuck in a loading phase.

### REQ-07: Portable Sessions & Session Store

- **Package & Barrel(s)**: `zuraffa_inappwebview` — `package:zuraffa_inappwebview/zuraffa_inappwebview.dart`
- **Target Example File(s)**: `packages/zuraffa_inappwebview/example/bin/zuraffa_inappwebview_example.dart`
- **Public Surface Covered**: `PortableSession`, `WebviewSessionStore`, `WebViewSessions`
- **Scenario to Implement**: Create a `PortableSession` carrying synthetic cookies/metadata, save/load/list/delete it through `WebviewSessionStore`, and exercise `WebViewSessions` export/restore helpers against an offline fake `WebviewService`.
- **Assertions Required**:
  - Save → load round-trip preserves cookies and session metadata identically.
  - `WebViewSessions` restores state into a target headless webview ID deterministically.
  - Loading/deleting an unknown session ID behaves predictably without throwing an untyped error.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify expired or empty cookie sets round-trip cleanly without null-dereference.

### REQ-08: Recipes, VCR Cassettes, Screenshot Sink & Agent Tools

- **Package & Barrel(s)**: `zuraffa_inappwebview` — `package:zuraffa_inappwebview/zuraffa_inappwebview.dart`
- **Target Example File(s)**: `packages/zuraffa_inappwebview/example/bin/zuraffa_inappwebview_example.dart`
- **Public Surface Covered**: `RecipeStep`, `RecipeUrlStep`, `RecipeTapStep`, `SessionRecipe`, `RecipeDriver`, `RecipeRecorder`, `ReplayProgress`, `ReplayResult`, `WebviewServiceRecipeDriver`, `replay`, `CassetteEntry`, `Cassette`, `VcrRecorder`, `VcrReplayer`, `ScreenshotArtifactSink`, `WebviewAgentTools`
- **Scenario to Implement**: Record a `SessionRecipe` containing `RecipeUrlStep` and `RecipeTapStep` via `RecipeRecorder`, replay it with `replay` over `WebviewServiceRecipeDriver` (plus a custom `RecipeDriver`), observing `ReplayProgress` and `ReplayResult`. Record synthetic interactions into a `Cassette` with `VcrRecorder` and replay them with `VcrReplayer` (`CassetteEntry`). Capture a synthetic screenshot through an in-memory `ScreenshotArtifactSink` and invoke `WebviewAgentTools`.
- **Assertions Required**:
  - `RecipeRecorder` → `SessionRecipe` → `replay` executes steps in order and reports accurate `ReplayProgress`/`ReplayResult`.
  - `VcrRecorder` → `Cassette` → `VcrReplayer` reproduces recorded responses offline and rejects unmatched requests cleanly.
  - `ScreenshotArtifactSink` receives synthetic bytes/metadata and `WebviewAgentTools` exposes typed tool descriptors/executors.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check whether `replay` reports partial progress accurately when a step fails mid-recipe.
  - Check whether `VcrReplayer` handles duplicate request keys (FIFO vs overwrite) deterministically.

### REQ-09: Shared Platform Channel Envelope & Error Mapping

- **Package & Barrel(s)**: `zuraffa_inappwebview_platform` — `package:zuraffa_inappwebview_platform/zuraffa_inappwebview_platform.dart`
- **Target Example File(s)**: `packages/zuraffa_inappwebview_platform/example/bin/zuraffa_inappwebview_platform_example.dart`
- **Public Surface Covered**: `ChannelInvoke`, `PlatformExceptionFactory`, `PlatformErrorMapper`, `TypedErrorPredicate`, `ChannelEventSource`, `PlatformWebviewEnvelope`
- **Scenario to Implement**: Instantiate `PlatformWebviewEnvelope` over a fake `ChannelInvoke`, custom `PlatformExceptionFactory`, `PlatformErrorMapper`, `TypedErrorPredicate`, and `StreamController`-backed `ChannelEventSource`. Test successful calls, timeouts, already-typed error passthrough, and untyped error conversion.
- **Assertions Required**:
  - Envelope routes method name + arguments to `ChannelInvoke` and returns decoded values.
  - `PlatformErrorMapper` preserves errors matching `TypedErrorPredicate` and converts raw errors via `PlatformExceptionFactory`.
  - `ChannelEventSource` delivers streamed events and cleans up on close.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check whether `PlatformWebviewEnvelope` wraps `TimeoutException` into the typed exception rather than leaking it raw.
  - Check whether null/malformed channel responses fail with typed exceptions rather than `TypeError`.

### REQ-10: Android Adapter Offline Verification (Fake Channel)

- **Package & Barrel(s)**: `zuraffa_inappwebview_android` — `package:zuraffa_inappwebview_android/zuraffa_inappwebview_android.dart`
- **Target Example File(s)**: `packages/zuraffa_inappwebview_android/example/bin/zuraffa_inappwebview_android_example.dart`
- **Public Surface Covered**: `registerAndroidWebviewDependencies`, `AndroidWebviewChannel`, `AndroidWebviewException`, `AndroidWebviewPort`
- **Scenario to Implement**: Supply a fake `AndroidWebviewChannel` (recording invoked methods and returning canned payloads), wire `AndroidWebviewPort` via `registerAndroidWebviewDependencies` into a `ZuraffaEngine`, drive create/run/load/currentUrl/getHtml/evalJS/cookies/dispose, and simulate a channel failure expecting `AndroidWebviewException`.
- **Assertions Required**:
  - `registerAndroidWebviewDependencies` registers `AndroidWebviewPort` as the active `WebviewPort`.
  - All headless/navigation/JS/cookie operations invoke expected channel method names and payloads.
  - Channel errors convert into typed `AndroidWebviewException`.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify `zuraffa_inappwebview_android` channel contract matches `PlatformWebviewEnvelope` and does not swallow error codes.

### REQ-11: iOS Adapter Offline Verification (Fake Channel)

- **Package & Barrel(s)**: `zuraffa_inappwebview_ios` — `package:zuraffa_inappwebview_ios/zuraffa_inappwebview_ios.dart`
- **Target Example File(s)**: `packages/zuraffa_inappwebview_ios/example/bin/zuraffa_inappwebview_ios_example.dart`
- **Public Surface Covered**: `registerIosWebviewDependencies`, `IosWebviewChannel`, `IosWebviewException`, `IosWebviewPort`
- **Scenario to Implement**: Mirror REQ-10 using a fake `IosWebviewChannel`, `registerIosWebviewDependencies`, `IosWebviewPort`, and simulated channel error expecting `IosWebviewException`.
- **Assertions Required**:
  - `registerIosWebviewDependencies` wires `IosWebviewPort` cleanly into `ZuraffaEngine`.
  - All operations emit expected channel method calls and typed return values.
  - Channel failures surface typed `IosWebviewException`.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check for method-name/argument-key drift between `IosWebviewPort` and `AndroidWebviewPort`.

### REQ-12: macOS Adapter Offline Verification (Fake Channel)

- **Package & Barrel(s)**: `zuraffa_inappwebview_macos` — `package:zuraffa_inappwebview_macos/zuraffa_inappwebview_macos.dart`
- **Target Example File(s)**: `packages/zuraffa_inappwebview_macos/example/bin/zuraffa_inappwebview_macos_example.dart`
- **Public Surface Covered**: `registerMacosWebviewDependencies`, `MacosWebviewChannel`, `MacosWebviewException`, `MacosWebviewPort`
- **Scenario to Implement**: Mirror REQ-10 using a fake `MacosWebviewChannel`, `registerMacosWebviewDependencies`, `MacosWebviewPort`, and simulated channel error expecting `MacosWebviewException`.
- **Assertions Required**:
  - `registerMacosWebviewDependencies` wires `MacosWebviewPort` cleanly into `ZuraffaEngine`.
  - All operations emit expected channel method calls and typed return values.
  - Channel failures surface typed `MacosWebviewException`.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check for method-name/argument-key drift between `MacosWebviewPort`, `IosWebviewPort`, and `AndroidWebviewPort`.

## 5. Public API Coverage Accounting

| Package | Barrel | Total Symbols | Primary Symbols | Zorphy Companions (Parents) | Covered by REQs | Unaccounted |
| ------- | ------ | ------------- | --------------- | --------------------------- | --------------- | ----------- |
| `zuraffa_inappwebview` | `zuraffa_inappwebview.dart` | 49 | 49 | 0 (0) | `REQ-01..REQ-08` | `0` |
| `zuraffa_inappwebview_platform` | `zuraffa_inappwebview_platform.dart` | 6 | 6 | 0 (0) | `REQ-09` | `0` |
| `zuraffa_inappwebview_android` | `zuraffa_inappwebview_android.dart` | 4 | 4 | 0 (0) | `REQ-10` | `0` |
| `zuraffa_inappwebview_ios` | `zuraffa_inappwebview_ios.dart` | 4 | 4 | 0 (0) | `REQ-11` | `0` |
| `zuraffa_inappwebview_macos` | `zuraffa_inappwebview_macos.dart` | 4 | 4 | 0 (0) | `REQ-12` | `0` |

**Total across all 5 packages**: 67 total symbols, 67 primary symbols, 0 Zorphy companions, `0` unaccounted.

## 6. Gap & Workaround Log

Appended in real time by `package-example-build` whenever a real package or ecosystem misfire is discovered and filed via `/oracle-create-issue`.

| Req ID | Owning Repo | Misfire Summary | Issue (`/oracle-create-issue`) | Workaround / Status |
| ------ | ----------- | --------------- | ------------------------------ | ------------------- |
