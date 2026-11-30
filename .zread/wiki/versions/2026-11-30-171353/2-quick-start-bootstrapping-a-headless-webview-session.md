This page takes you from an empty Flutter app to a **running headless webview** that can load a URL, read its HTML, and evaluate JavaScript — the smallest complete loop the `zuraffa_inappwebview` core supports. The scope is deliberately narrow: one webview, one lifecycle, one navigation. Everything about *why* the architecture is shaped this way lives in the [Deep Dive](6-federated-package-topology-and-shared-platform-core) pages; here the goal is a working session in under a minute. The guiding principle is **dependency inversion at the edge**: your app depends only on the pure-Dart `WebviewService`, while a platform adapter supplies the real `WebviewPort` behind an injected channel. Get that wiring right and every subsequent call is just typed Dart.

## The Mental Model: Three Layers Between You and the Native Webview

Before writing code, hold one picture in mind. A headless session is not a single object — it is a **three-layer stack** you assemble in order. Your application code sits on top and only ever touches the `WebviewService`. The service is a thin, stateful facade that owns a registry of webview IDs and converts lifecycle mistakes into typed failures *before* they reach native code. Beneath it sits a `WebviewPort` — a pure-Dart interface with no Flutter or platform dependency — and beneath *that* a platform adapter (Android, iOS, or macOS) that rides an injected channel to the native shell.

```mermaid
flowchart TD
    App["Your App Code<br/>(create → run → load → read)"]
    Service["WebviewService<br/>owns ID registry, enforces lifecycle"]
    Port["WebviewPort<br/>(pure-Dart interface)"]
    Adapter["Platform Adapter<br/>Android / iOS / macOS"]
    Channel["Injected Channel<br/>(+ shared envelope)"]
    Native["Native Webview Shell<br/>(Kotlin / Swift)"]

    App --> Service
    Service --> Port
    Adapter -. implements .-> Port
    Service -. depends on .-> Port
    Adapter --> Channel
    Channel --> Native
```

The critical insight for a beginner: **the `WebviewService` never talks to native code directly**. It talks to whatever `WebviewPort` is registered. If you register a real adapter, calls flow to native; if you register nothing, the service falls back to a placeholder `UnwiredWebviewPort` that raises a typed `port_not_wired` failure on every call. This is why the same application code runs in tests (with a fake port) and on device (with a real adapter) without modification.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L8-L24), [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L5-L21), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L210)

## Step 1 — Wire the Platform Adapter (or Accept the Fallback)

The single most important decision at startup is **which `WebviewPort` is registered**. The core package ships a registration function, `registerWebview`, that registers the service and usecases but **defers to any port already registered** — it only installs the `UnwiredWebviewPort` placeholder if it finds none. This means the adapter must be wired *first*, and the core module fills in the rest around it.

For a real app, wire the adapter for the running platform. On Android, that is `registerAndroidWebviewDependencies(getIt, channel: ...)`. The adapter constructs an `AndroidWebviewPort` over an `AndroidWebviewChannel`; if you pass no channel, the adapter installs a channel whose every call raises the typed `channel_not_wired` failure — the same fail-fast philosophy, one layer down.

```dart
// Wire the Android adapter's WebviewPort before resolving the service.
registerAndroidWebviewDependencies(
  getIt,
  channel: myInjectedChannel, // your ChannelInvoke + optional event source
);
```

If you are only wiring the port directly (for example in a test or a custom host), call `registerInappwebviewDependencies(getIt, port: myPort)` from the core package instead. Either path ends with a `WebviewPort` registered in the container, which is all the service requires.

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L7-L22), [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L8-L36), [android_webview_channel.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_channel.dart#L5-L26)

## Step 2 — Bootstrap the Engine and Resolve the Service

With a port registered, bootstrapping is a fluent two-liner: construct a `ZuraffaEngine`, register the `WebviewModule` package, and `await` its `bootstrap()`. The module is **version-gated** (it declares a `zuraffaSdkConstraint` of `^6.3.0`) and contributes the service plus three usecases to the container. After bootstrap, resolve the service with `engine.di.get<WebviewService>()`.

The diagram below is the exact sequence the rest of this page expands — follow it top to bottom for a complete session.

```mermaid
flowchart TD
    A["registerPackage(WebviewModule())"] --> B["await engine.bootstrap()"]
    B --> C["service = engine.di.get&lt;WebviewService&gt;()"]
    C --> D["createHeadless(id)"]
    D --> E["runHeadless(id)"]
    E --> F["loadUrl(id, WebviewUri)"]
    F --> G["getHtml(id) / evaluateJavascript(...)"]
    G --> H["disposeHeadless(id)"]
    H --> I["await engine.shutdown()"]
```

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L37-L65), [README.md](README.md#L39-L62)

## Step 3 — Drive the Headless Lifecycle: Create → Run → Load → Read → Dispose

The lifecycle is a strict, service-enforced state machine. `createHeadless` registers the ID; `runHeadless` starts its event loop; `loadUrl` navigates it; `getHtml` and `evaluateJavascript` read from it; `disposeHeadless` releases it. The service guards each transition so mistakes surface as **typed failures with stable codes** rather than native crashes. The table below is your reference for what each step requires and what happens if you skip it.

| Call | Requires | Enforced failure if violated | Result |
| --- | --- | --- | --- |
| `createHeadless(id:, settings:)` | ID not already created | `already_created` (non-recoverable) | ID enters the created registry |
| `runHeadless(id:)` | ID created, not already running | `not_created`, `already_running` | ID enters the running registry |
| `loadUrl(id:, url: WebviewUri)` | ID created | `not_created` | Navigates; `WebviewUri` validates scheme |
| `getHtml(id:)` / `evaluateJavascript(id:, source:)` | ID created | `not_created` | Returns HTML string / JS result |
| `disposeHeadless(id:)` | ID created | `not_created` | Removes ID from both registries |

Note the deliberate asymmetry: most read operations are gated on **created**, not **running**. You can `getHtml` or `evaluateJavascript` on a webview that was created but never run — what that yields is platform-defined, so run the webview first if you need the rendered document.

```dart
final service = engine.di.get<WebviewService>();

await service.createHeadless(id: 'scraper');
await service.runHeadless(id: 'scraper');
await service.loadUrl(id: 'scraper', url: WebviewUri('https://example.org'));

final html = await service.getHtml(id: 'scraper');
final title = await service.evaluateJavascript(
  id: 'scraper',
  source: 'document.title',
);

await service.disposeHeadless(id: 'scraper');
await engine.shutdown();
```

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L26-L79), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L147-L196), [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L23)

## Understanding the Typed Inputs You Will Touch

Two value objects appear in almost every session and both fail fast at construction. `WebviewUri` accepts only `http`, `https`, and `about:blank`, raising `invalid_uri` or `unsupported_scheme` for anything else — the webview is a browsing surface, not a file loader. `WebviewSettings` is a **typed subset** (not the flutter_inappwebview firehose) covering the knobs a headless scraper actually needs. You pass settings once, at `createHeadless` time.

| Type | Key fields | Defaults | Validation |
| --- | --- | --- | --- |
| `WebviewUri` | `uri` | — | `http`/`https`/`about:blank` only; else `invalid_uri` / `unsupported_scheme` |
| `WebviewSettings` | `userAgent`, `javaScriptEnabled`, `incognito`, `transparentBackground`, `mediaPlaybackRequiresUserGesture`, `supportZoom`, `loadTimeout`, `dismissDialogues` | JS on, incognito off, 30s timeout, dialogues off | none (typed defaults) |

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L3-L51), [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L53-L94)

## Quick Troubleshooting: Reading Typed Failures

Because every failure carries a stable `code` and a `recoverable` flag, debugging a stuck session is a lookup, not a guess. Catch `WebviewException` and branch on `code`. The most common beginner stumbles — using an ID before creating it, creating the same ID twice, or resolving the service with no adapter wired — all map to a row below.

| Symptom | Code | Cause | Fix |
| --- | --- | --- | --- |
| Call fails before any native work | `not_created` | Used an ID without `createHeadless` first | `createHeadless(id:)` before any other call |
| Second create throws | `already_created` | ID already in the registry | `disposeHeadless(id:)` first, or use a new ID |
| Every call fails at resolve | `port_not_wired` | No adapter registered | Wire the platform adapter (Step 1) |
| Native call fails immediately | `channel_not_wired` | Adapter wired without a channel | Pass a `channel:` to the register call |
| URL rejected at construction | `invalid_uri` / `unsupported_scheme` | Non-http(s)/about URI | Use `https://…` or `about:blank` |

Sources: [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L23), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L188-L210), [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L17-L25)

## Where to Go Next

You now have a running headless session. The natural next steps, in reading order:

- **[Local Development Loop: Pub Get, Test, Analyze Per Package](3-local-development-loop-pub-get-test-analyze-per-package)** — run the core offline against fake ports before touching a device.
- **[Wiring a Platform Adapter and the Unwired-Port Fallback](4-wiring-a-platform-adapter-and-the-unwired-port-fallback)** — the full mechanics of the Step 1 decision, including the `channel_not_wired` path.
- **[Headless Lifecycle and the Service-Side Instance Registry](10-headless-lifecycle-and-the-service-side-instance-registry)** — the state machine you just used, examined in depth.
- **[Typed Value Objects: Validated URIs, Settings, Cookies](11-typed-value-objects-validated-uris-settings-cookies)** — every field of `WebviewUri`, `WebviewSettings`, and `WebviewCookie`.
- **[Navigation, HTML Retrieval, and JavaScript Evaluation](12-navigation-html-retrieval-and-javascript-evaluation)** — go deeper on `loadUrl`, `getHtml`, and `evaluateJavascript`.