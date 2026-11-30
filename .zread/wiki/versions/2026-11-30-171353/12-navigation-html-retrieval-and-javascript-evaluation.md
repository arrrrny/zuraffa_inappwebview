This page is your practical guide to the four operations that turn a headless webview from an empty shell into a controllable browsing surface: **loading a page**, **loading raw HTML**, **reading the current URL and document**, and **executing JavaScript**. These are the verbs you reach for in every scraping or automation flow, so we will trace each one from the beginner-facing `WebviewService` call, through the platform-neutral `WebviewPort`, down to the exact channel method name and response key the native side must implement. By the end you will understand not just *how* to call these methods, but *why* they are shaped the way they are — the lifecycle gate that protects you, the URI validation that constrains you, and the typed failures that keep errors predictable.

## The Four Operations at a Glance
Every capability on this page is a thin, well-defined request/response pair. The service exposes them as async methods that all require a **created** webview id, and each maps to exactly one channel method with a documented payload shape. Before diving into the details, hold this mental model: the service is your safe front door, the port is the contract, and the channel is the wire to native code.

| Operation | Service method | Returns | Channel method | Response key |
|---|---|---|---|---|
| Navigate to a URL | `loadUrl` | `void` | `loadUrl` | — |
| Render raw HTML | `loadHtml` | `void` | `loadHtml` | — |
| Read current URL | `currentUrl` | `String?` | `currentUrl` | `url` |
| Read document HTML | `getHtml` | `String?` | `getHtml` | `html` |
| Evaluate JavaScript | `evaluateJavascript` | `Object?` | `evaluateJavascript` | `result` |

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L54-L114), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L46-L81)

## Navigation: Loading a URL and Rendering HTML
Navigation comes in two flavors, and understanding the distinction is the first thing a beginner must internalize. **`loadUrl`** sends the webview to a network address — it accepts a validated `WebviewUri` plus an optional `headers` map, and it forwards both to the native side under the `loadUrl` channel method with keys `id`, `url`, and `headers`. **`loadHtml`** is the offline sibling: it renders a string of HTML directly with no network involved, optionally resolving relative resources against a `baseUrl` (this is the mechanism the VCR replay feature uses to serve recorded pages deterministically). Both are fire-and-forget `Future<void>` operations — they resolve when the native side accepts the request, not when the page finishes loading; completion is observed separately through navigation events.

The URL you pass to `loadUrl` is not a raw string — it is a `WebviewUri`, a validated value object that only accepts `http`, `https`, and `about:blank`. This is a deliberate design choice: the webview is a scraping and browsing surface, not a file or custom-scheme loader, so an unsupported scheme like `file://` or `myapp://` is rejected with a typed `unsupported_scheme` failure *before* it ever reaches native code. This means invalid input fails fast and predictably on the Dart side.

Sources: [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L26-L39), [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L3-L51), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L46-L57)

## Reading State: Current URL and Document HTML
Once a page is loaded, two read operations let you inspect it. **`currentUrl`** returns the webview's current address as a nullable `String` — `null` before the first load completes — decoded from the `url` key of the `currentUrl` channel response. **`getHtml`** returns the serialized HTML of the main frame's current document, decoded from the `html` key, and is the natural companion to navigation when you want to parse or persist what was rendered. Both are gated on the webview being *created* (not necessarily *running*), which means you can read state from a webview that was created but never explicitly started — though for a meaningful document you will want to load and run it first.

These readers are the building blocks the higher-level features compose: the VCR recorder, for instance, calls `getHtml` to snapshot a page into a cassette, demonstrating how a simple read operation becomes the foundation of deterministic replay.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L63-L79), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L59-L81), [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L181-L181)

## JavaScript Evaluation: Running Code in the Page
**`evaluateJavascript`** is the most powerful operation on this page: it executes an arbitrary source string in the webview's main frame and returns the result as a nullable `Object?`, decoded from the `result` key of the channel response. The service forwards the `id` and `source` as distinct, unswapped arguments — a property the test suite explicitly verifies to guard against a subtle argument-order regression. Because the return type is `Object?`, the Dart side does not assume a shape; whatever the native bridge can serialize (a number, a string, a boolean, a JSON-like map) comes back as-is, and `null` covers both "no result" and "undefined".

This single method is the engine behind several higher-level features: dialogue dismissal injects a JavaScript snippet to hide fixed overlays, and the agent tool suite exposes JavaScript evaluation as a first-class tool. When you need to extract data that is not in the static HTML — a value computed by the page's own scripts, for example — `evaluateJavascript` is how you reach it.

Sources: [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L44-L48), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L68-L74), [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L188-L199)

## The Request Lifecycle
Every operation on this page follows the same path, and seeing it drawn once makes the whole surface click. The service enforces a lifecycle gate, delegates to the port, and the port rides the shared channel envelope down to native code. The diagram below traces a `loadUrl` call, but `getHtml`, `currentUrl`, `evaluateJavascript`, and `loadHtml` all traverse the identical pipeline — only the channel method name and response key differ.

```mermaid
sequenceDiagram
    participant App as Your Code
    participant Svc as WebviewService
    participant Port as WebviewPort (adapter)
    participant Env as PlatformWebviewEnvelope
    participant Native as Native Webview

    App->>Svc: loadUrl(id, url, headers)
    Svc->>Svc: _requireCreated(id)
    alt id not created
        Svc-->>App: WebviewException(not_created)
    end
    Svc->>Port: loadUrl(id, url, headers)
    Port->>Env: call('loadUrl', {id, url, headers})
    Env->>Native: invoke(method, args)
    Native-->>Env: { } or { error: {...} }
    Env-->>Port: decoded map (or typed failure)
    Port-->>Svc: void
    Svc-->>App: completes
```

The key insight for a beginner is the **`_requireCreated` gate**: before any operation runs, the service checks that the id was registered via `createHeadless`. If it was not, you get an immediate, typed `not_created` failure with a message telling you exactly what to do — no null dereference, no silent no-op. This is the difference between a library that guides you and one that crashes mysteriously.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L54-L79), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L188-L196), [android_webview_channel.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_channel.dart#L28-L45)

## The Channel Contract and Error Envelope
The adapters do not talk to native code directly — they route every call through the shared `PlatformWebviewEnvelope`, which centralizes three concerns a beginner would otherwise have to handle by hand: **timeouts** (a call exceeding the window becomes a recoverable `timeout` failure), **payload decoding** (a non-map response becomes a non-recoverable `malformed_response`), and **error mapping** (a native `{ error: { code, message } }` payload is converted into the adapter's own typed exception). This means the navigation and evaluation operations inherit uniform, predictable failure behavior without any per-method boilerplate.

The table below is the exact contract a native shell must satisfy for these operations to work — it is the boundary between the pure-Dart world and the platform world.

| Channel method | Args sent | Response key read | On missing/null |
|---|---|---|---|
| `loadUrl` | `id`, `url`, `headers` | — | completes void |
| `loadHtml` | `id`, `html`, `baseUrl?` | — | completes void |
| `currentUrl` | `id` | `url` | returns `null` |
| `getHtml` | `id` | `html` | returns `null` |
| `evaluateJavascript` | `id`, `source` | `result` | returns `null` |

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L58-L106), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L59-L81), [ios_webview_port.dart](packages/zuraffa_inappwebview_ios/lib/src/ios_webview_port.dart#L59-L81)

## Using the Usecases
For dependency-injected architectures, two of these operations are also wrapped as first-class usecases that plug into the Zuraffa DI container: **`LoadUrlUseCase`** (taking `LoadUrlParams` with `webviewId`, `url`, and `headers`) and **`EvaluateJavascriptUseCase`** (taking `EvaluateJavascriptParams` with `webviewId` and `source`). Each extends the framework's `UseCase` type, so calling one returns a result you can `fold` into success or failure rather than throwing — a functional style that composes cleanly in larger pipelines. The module registers both automatically, so once you wire a platform adapter and register the webview module, you can resolve them from the container and call them without touching the service directly.

The read operations (`currentUrl`, `getHtml`) and `loadHtml` are intentionally *not* wrapped as usecases — they are used directly through the service, keeping the usecase layer focused on the two operations that most benefit from functional error handling in a DI pipeline.

Sources: [webview_usecases.dart](packages/zuraffa_inappwebview/lib/src/webview_usecases.dart#L7-L55), [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L12-L35), [webview_usecases_test.dart](packages/zuraffa_inappwebview/test/webview_usecases_test.dart#L16-L38)

## A Beginner's First Flow
Putting it together, a minimal navigation-and-extraction session looks like this. Note the ordering: create, then load, then read or evaluate — each step gated by the previous one, with typed failures lighting the way if you skip a step.

```dart
// 1. Create a headless webview (required before any operation).
await service.createHeadless(id: 'scraper');

// 2. Navigate to a validated URL.
await service.loadUrl(
  id: 'scraper',
  url: WebviewUri('https://example.org'),
  headers: {'User-Agent': 'my-scraper/1.0'},
);

// 3. Read the current URL and the rendered HTML.
final url = await service.currentUrl(id: 'scraper');   // String?
final html = await service.getHtml(id: 'scraper');      // String?

// 4. Evaluate JavaScript to extract a computed value.
final title = await service.evaluateJavascript(
  id: 'scraper',
  source: 'document.title',
); // Object?

// 5. Clean up when done.
await service.disposeHeadless(id: 'scraper');
```

If you ever see a `not_created` failure, you skipped step 1; if you see `unsupported_scheme`, your URL used a scheme other than `http`/`https`/`about:blank`; if you see `port_not_wired`, no platform adapter was registered for the running platform.

Sources: [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L177-L199), [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L12-L39), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L210)

## Where to Go Next
Now that you can drive a webview through its core verbs, the natural next steps deepen each dimension. To understand the value objects that constrain your inputs — the validated `WebviewUri` and the typed `WebviewSettings` — read [Typed Value Objects: Validated URIs, Settings, Cookies](11-typed-value-objects-validated-uris-settings-cookies). To see how the lifecycle gate and instance registry behind `_requireCreated` actually work, continue with [Headless Lifecycle and the Service-Side Instance Registry](10-headless-lifecycle-and-the-service-side-instance-registry). For the full taxonomy of the typed failures referenced throughout this page (`not_created`, `malformed_response`, `timeout`, and friends), see [Typed Failure Model, Stable Error Codes, and Recoverability](14-typed-failure-model-stable-error-codes-and-recoverability). And to watch these operations become something greater, follow [VCR Cassettes: Deterministic Offline Record and Replay](21-vcr-cassettes-deterministic-offline-record-and-replay), where `loadUrl`, `loadHtml`, and `getHtml` combine into deterministic replay.