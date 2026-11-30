This page is your entry point to **zuraffa_inappwebview** — a Zuraffa-native in-app webview for Flutter, built as a federated plugin monorepo. It explains what the project is, why it exists, how its five packages fit together, and what you can build with it. Everything here is verified from the repository source; deeper topics are linked at the bottom so you can follow a logical reading path from beginner to deep-dive.

Sources: [README.md](README.md#L14-L27)

## What This Project Is

**zuraffa_inappwebview** is a clean, typed webview API for the Zuraffa ecosystem: headless webview lifecycle, navigation, JavaScript evaluation, and a shared cookie store. It is the **successor to `zikzak_inappwebview`** — built with a clean git history and a clean API that deliberately inherits nothing from the `flutter_inappwebview`-derived surface. Instead, the API is shaped by what the Zuraffa ecosystem actually does with a webview: headless scraping, cookie and session work, and JS evaluation. It grows per need, with every feature recorded as a spec under `specs/`.

Sources: [README.md](README.md#L14-L27)

The word **headless** is central: this package never draws a webview on screen. There are no render widgets — a webview is created by id, run, loaded with a URL, and queried for HTML or JS results, all without any UI. That makes it a **scraping and automation surface**, not a browsing widget. The raw `flutter_inappwebview` firehose (render widgets, find-interaction, web messaging, pull-to-refresh, browsers/custom tabs) is deliberately out of scope; needs drive additions.

Sources: [README.md](README.md#L39-L62), [README.md](README.md#L76-L81)

The project is built **test-first** with the `zfa` TDD engine, and the Dart core plus adapters are complete and tested — 41 tests green and analyze clean across all five packages. The native (Kotlin/Swift) channel handlers are the next milestone; the injected-channel contract they must implement is documented in each adapter port's doc comment.

Sources: [README.md](README.md#L83-L94)

## Architecture at a Glance

The architecture is a textbook **hexagonal (port-and-adapter) design** spread across a **federated plugin**: the app-facing package defines a platform-neutral `WebviewPort` interface, each platform package (Android, iOS, macOS) implements that port over an **injected channel**, and a shared platform package supplies the envelope machinery (timeouts, payload decoding, error mapping) that every adapter rides. Because the transport is injected rather than hard-wired, the entire core runs and is tested with **zero native code present**.

Sources: [README.md](README.md#L29-L37), [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L5-L8), [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L38-L56)

The diagram below shows the request path from a consuming app down to the native shell, plus the safety net that keeps the app running when no adapter is wired:

```mermaid
flowchart TD
    App["Consuming App<br/>(ZuraffaEngine + WebviewModule)"] --> Service["WebviewService<br/>headless registry + typed lifecycle guards"]
    Service --> Port["WebviewPort<br/>(platform-neutral interface)"]
    Port -->|no adapter wired| Unwired["UnwiredWebviewPort<br/>throws port_not_wired"]
    Port -->|adapter wired| Adapter["Platform Adapter<br/>android / ios / macos"]
    Adapter --> Envelope["PlatformWebviewEnvelope<br/>timeout · decode · error mapping"]
    Envelope --> Channel["Injected Channel<br/>(ChannelInvoke)"]
    Channel --> Native["Native Shell<br/>(Kotlin / Swift — next milestone)"]
```

Two design decisions make this diagram important for beginners. First, the **service owns a registry** of created and running webview ids, so lifecycle mistakes (double create, use-before-create, use-after-dispose) become typed failures *before* they ever reach the platform. Second, if no adapter registers a port, the module falls back to `UnwiredWebviewPort`, whose every operation surfaces a typed `WebviewException('port_not_wired')` instead of crashing at resolve time.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L8-L52), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L210), [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L7-L22)

## The Five Packages

The monorepo is a **federated plugin**: five packages that depend on each other via hosted dependencies, each publishable from its own directory. The app-facing package is the only one most developers import directly; the platform packages are wired by the consuming app (or auto-registered) for the running platform.

| Package | Role | What lives there |
| --- | --- | --- |
| `packages/zuraffa_inappwebview` | App-facing core | `WebviewPort`, `WebviewService`, usecases, `WebviewModule` + auto-DI, and all intelligence features (pool, capture, recipes, VCR, agent tools) |
| `packages/zuraffa_inappwebview_platform` | Shared core | Channel-envelope machinery: typed errors, timeouts, payload decoding over an injected channel |
| `packages/zuraffa_inappwebview_android` | Android adapter | Typed taxonomy over the injected channel; registers `AndroidWebviewPort` |
| `packages/zuraffa_inappwebview_ios` | iOS adapter | Same contract as Android, tuned for the iOS native shell |
| `packages/zuraffa_inappwebview_macos` | macOS adapter | Same contract as Android, tuned for the macOS native shell |

Sources: [README.md](README.md#L29-L37), [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L1-L13)

The app-facing package pins **Zuraffa 7.x** (`zuraffa: ^7.6.1`) on **Dart SDK ^3.11.0**, and its `WebviewModule` is version-gated with a `zuraffaSdkConstraint` so the host engine can reject incompatible combinations at bootstrap rather than at runtime.

Sources: [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L5-L13), [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L53-L65)

## What You Can Do With It

The surface is best understood in two tiers: the **MVP core** (spec 001) that handles lifecycle, navigation, JS, and cookies, and the **intelligence tier** — nine value-add features ported from the predecessor, each behind its own spec and PR. The table below summarizes the whole surface; every row is a deep-dive page in the catalog.

| Capability | API entry point | Spec |
| --- | --- | --- |
| Headless lifecycle | `createHeadless` / `runHeadless` / `disposeHeadless` | 001 |
| Navigation + content | `loadUrl` (with headers), `currentUrl`, `getHtml` | 001 |
| JavaScript | `evaluateJavascript` | 001 |
| Cookies (global shared store) | `setCookie`, `getCookies`, `deleteCookie`, `deleteAllCookies` | 001 |
| Dialogue dismissal | `dismissDialogues` (best-effort overlay hiding) | 002 |
| Screenshot & PDF export | `takeScreenshot`, `exportPdf` (binary payloads) | 003 |
| Navigation tracking | `navigationEvents` stream + `NavigationTracker` | 004 |
| Network capture | `setCaptureEnabled`, `captureEvents` (redaction, budgets) | 005 |
| Webview pool | `WebviewPool` (session affinity, caps, TTL) | 006 |
| Session recipes | `RecipeRecorder` / `replay` | 007 |
| VCR cassettes | `VcrRecorder` / `VcrReplayer` | 008 |
| Portable sessions | `WebViewSessions` (save/restore via a store port) | 009 |
| Agent tool suite | `WebviewAgentTools` (six `webview.*` MCP tools) | 010 |

Sources: [README.md](README.md#L67-L74), [specs/FEATURES.md](specs/FEATURES.md#L9-L21), [zuraffa_inappwebview.dart](packages/zuraffa_inappwebview/lib/zuraffa_inappwebview.dart#L14-L68)

Two subtleties worth knowing early. **Cookies are global** — the store is shared across all webviews, so cookie operations take a URL, never a webview id. And **capture is gated on `created`, not `running`**: you may screenshot or export a webview that was created but never run, though what that yields is platform-defined (possibly a blank page), so run the webview first if you want the rendered document.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L81-L104), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L170-L186)

## Project Structure

The repository is a monorepo with a clean top-level split: five plugin packages, spec-driven development records, publish tooling, and the Zuraffa spec-kit workflow scaffolding.

```
zuraffa_inappwebview/
├── packages/
│   ├── zuraffa_inappwebview/          # App-facing core (lib/src/*.dart, test/)
│   ├── zuraffa_inappwebview_platform/ # Shared channel-envelope core
│   ├── zuraffa_inappwebview_android/  # Android adapter
│   ├── zuraffa_inappwebview_ios/      # iOS adapter
│   └── zuraffa_inappwebview_macos/    # macOS adapter
├── specs/                             # 001–010: spec.md, plan.md, tasks.md, tdd/
├── scripts/                           # prepare_for_publish, publish, restore_dev_setup
├── .specify/                          # Spec-kit templates, memory, workflows
├── PUBLISH.md                         # Ordered publish pipeline docs
└── README.md                          # Monorepo overview (this page's source)
```

Sources: [README.md](README.md#L29-L37), [specs/README.md](specs/README.md#L1-L5), [README.md](README.md#L96-L100)

Inside the app-facing package, `lib/src/` holds one file per concern — `webview_port.dart` (the interface), `webview_service.dart` (facade + registry + unwired fallback), `webview_types.dart` (validated value objects), `webview_module.dart` (DI registration), `webview_usecases.dart` (Zuraffa use cases), plus one file per intelligence feature. The `test/` directory mirrors this with twelve test files, one per concern — the test-first discipline made visible in the layout.

Sources: [zuraffa_inappwebview.dart](packages/zuraffa_inappwebview/lib/zuraffa_inappwebview.dart#L14-L68), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L1-L16)

## Design Principles to Internalize

Three principles explain almost every design choice you will encounter. **First, typed failures with stable codes**: every failure is a `WebviewException` carrying a stable `code` (`invalid_uri`, `unsupported_scheme`, `not_created`, `already_created`, `port_not_wired`, `timeout`, `channel_error`, `malformed_response`, …) and a `recoverable` flag, so callers can branch on the code rather than parse messages. The platform adapters' own exceptions implement the same interface, so a native failure stays catchable both ways.

Sources: [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L23)

**Second, validation at the boundary**: `WebviewUri` accepts only `http`, `https`, and `about:blank` — the webview is a scraping/browsing surface, not a file or custom-scheme loader — and rejects anything else at construction with a typed failure. `WebviewSettings` is a deliberately small typed subset (user agent, JS, incognito, media gestures, zoom, load timeout) rather than an inherited firehose.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L3-L51), [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L53-L94)

**Third, dependency inversion everywhere**: the core never invents an exception type, never opens a channel, and never imports a platform — the envelope receives an injected `ChannelInvoke`, builds the *adapter's* typed exception via an injected factory, and the module defers to any adapter that registered a `WebviewPort` first. This is what lets the whole core run offline in tests with fake channels.

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L1-L29), [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L7-L22)

## What Is Deliberately Not Here

The deferred surface is explicit, not accidental: render widgets (`InAppWebView` widget), find-interaction, web messaging, pull-to-refresh, `InAppBrowser`/custom tabs, print jobs, proxy/tracing/service-worker controllers, HTTP auth credential databases, web authentication sessions, a localhost server + asset loader, web storage managers, and `WebViewEnvironment` (Windows). Each lands behind its own spec only when a Zuraffa need pulls it. Note that the stale `example/README.md` still shows the old widget-style API — treat the package README and `specs/` as the source of truth.

Sources: [README.md](README.md#L76-L81), [specs/FEATURES.md](specs/FEATURES.md#L32-L42), [README.md](example/README.md#L1-L31)

## Suggested Reading Path

If you are new to this project, follow the catalog in this order. Start by **bootstrapping a real session** with [Quick Start: Bootstrapping a Headless Webview Session](2-quick-start-bootstrapping-a-headless-webview-session), which walks the `ZuraffaEngine` + `WebviewModule` + adapter wiring end to end. Then learn the **daily loop** with [Local Development Loop: Pub Get, Test, Analyze Per Package](3-local-development-loop-pub-get-test-analyze-per-package), and see how a platform adapter is wired (and how the unwired-port fallback behaves) in [Wiring a Platform Adapter and the Unwired-Port Fallback](4-wiring-a-platform-adapter-and-the-unwired-port-fallback).

Sources: [README.md](README.md#L39-L65), [README.md](README.md#L88-L98)

From there, move into the **Deep Dive** architecture pages — [Federated Package Topology and Shared Platform Core](6-federated-package-topology-and-shared-platform-core) and [Hexagonal Port Design and Dependency Inversion in Practice](7-hexagonal-port-design-and-dependency-inversion-in-practice) formalize what this overview introduced — before the Core API pages on [Headless Lifecycle and the Service-Side Instance Registry](10-headless-lifecycle-and-the-service-side-instance-registry) and [Typed Value Objects: Validated URIs, Settings, Cookies](11-typed-value-objects-validated-uris-settings-cookies). Finally, [Feature Lineage, Migration Scope, and Deliberately Deferred Surface](26-feature-lineage-migration-scope-and-deliberately-deferred-surface) traces where every feature came from and what was consciously left out.