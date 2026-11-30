Wiring is the one step in this repository that has no compile-time safety net: the app-facing package ships a **complete, testable core** that knows nothing about Android, iOS, or macOS, and it will happily resolve a `WebviewService` on a platform with no webview behind it. This page documents the two registration seams that connect a platform adapter to that core, the two distinct fail-fast placeholders that stand in when a seam is left empty (`port_not_wired` at the core, `channel_not_wired` inside the adapter), and how to tell which one you are looking at when a call fails. Everything here is verifiable in the current tree; the native Kotlin/Swift handlers do not exist yet, so the "wiring" you can actually perform today ends at an injected Dart closure.

Sources: [README.md](README.md#L83-L86), [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L7-L11)

## The Two Seams and Why Order Matters

There are exactly two registration functions in the whole family, and they live on opposite sides of the dependency arrow. The core exposes `registerWebview(di)` (also invoked by `WebviewModule.registerDependencies`), which registers the port **only if absent**, then the service, then three usecases. Each adapter package exposes a platform-specific `register…WebviewDependencies(getIt, …)` that registers `WebviewPort` unconditionally over an injected channel. Because the core's registration is guarded by `di.getIt.isRegistered<WebviewPort>()`, the adapter must already hold the slot when `registerWebview` runs — the core defers to whatever port it finds, and if it finds none it installs the placeholder. That is the entire wiring contract: **adapter first, core second, first registration wins.**

```mermaid
flowchart TD
    A["Consuming app: ZuraffaEngine"] --> B["registerAndroidWebviewDependencies(getIt, channel: …)<br/>ios / macos variants"]
    B --> C["GetIt slot: WebviewPort = AndroidWebviewPort(channel)"]
    A --> D["registerPackage(WebviewModule()) → registerWebview(di)"]
    C -. "isRegistered == true → core defers" --> D
    E["no adapter registered"] -. "isRegistered == false → placeholder" --> D
    D --> F["WebviewPort slot"]
    F --> G["WebviewService(port:) lazy singleton"]
    G --> H["LoadUrlUseCase / EvaluateJavascriptUseCase / SetCookieUseCase<br/>registerFactory"]
```

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L12-L35), [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L33-L35)

The service is a `registerLazySingleton` that captures `di.getIt<WebviewPort>()` at construction time, and the usecases are `registerFactory` entries that pull the service from the container on each resolution — so the port instance that was in the slot at first service resolution is the one every usecase call rides. Nothing re-resolves the port later, which is why re-wiring after bootstrap has no effect on an already-resolved service.

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L17-L30), [webview_usecases.dart](packages/zuraffa_inappwebview/lib/src/webview_usecases.dart#L23-L33)

## Step 1 — Wire the Adapter for the Running Platform

Call the adapter's register function with the container, before the core module registers. The three functions are structurally identical — same three-way branch, same lazy singleton, differing only in the types they construct — so learning one is learning all three.

| Platform package | Register function | Port constructed | Channel type | Typed exception |
| --- | --- | --- | --- | --- |
| `zuraffa_inappwebview_android` | `registerAndroidWebviewDependencies` | `AndroidWebviewPort` | `AndroidWebviewChannel` | `AndroidWebviewException` |
| `zuraffa_inappwebview_ios` | `registerIosWebviewDependencies` | `IosWebviewPort` | `IosWebviewChannel` | `IosWebviewException` |
| `zuraffa_inappwebview_macos` | `registerMacosWebviewDependencies` | `MacosWebviewPort` | `MacosWebviewChannel` | `MacosWebviewException` |

Sources: [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L12-L36), [register.dart](packages/zuraffa_inappwebview_ios/lib/src/register.dart#L12-L36), [register.dart](packages/zuraffa_inappwebview_macos/lib/src/register.dart#L12-L36)

The parameter list is small and the same everywhere: an optional `channel` and an optional `timeout`. The body resolves to one of three shapes, and the middle branch is easy to miss — when you pass a channel and no timeout, **your channel instance is used as-is**; only when you pass both does the register function build a new channel that reuses your `invoke` and `eventSource` under the new `timeout`. There is no decorator or wrapper type involved.

```dart
// Wired: the port now answers for real.
registerAndroidWebviewDependencies(
  GetIt.instance,
  channel: AndroidWebviewChannel(
    invoke: (method, args) => nativeBridge.call(method, args),
    eventSource: (method) => nativeBridge.events(method),
  ),
  timeout: const Duration(seconds: 45),
);

// Unwired adapter: the port exists, but every call raises channel_not_wired.
registerAndroidWebviewDependencies(GetIt.instance);
```

Sources: [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L17-L35), [README.md](packages/zuraffa_inappwebview_android/README.md#L14-L27)

## Step 2 — Supply the Transport Seam (or Don't)

The channel is a thin typed shell around the shared `PlatformWebviewEnvelope`, and the envelope's only real dependency is a function you provide. `ChannelInvoke` is `FutureOr<Object?> Function(String method, Map<String, Object?> args)`; `ChannelEventSource` is `Stream<Object?> Function(String method)` and is **nullable**, because request/response calls and platform-pushed event streams are separable concerns. The per-platform channel contributes exactly one thing beyond the envelope: a `recoverableCodes` set used to decide whether a native code maps to a recoverable failure. All three sets are currently identical — `user_cancelled`, `api_unavailable`, `not_supported`, `timeout` — and every other code, including unknown ones, is preserved verbatim as non-recoverable.

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L3-L29), [android_webview_channel.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_channel.dart#L8-L46), [ios_webview_channel.dart](packages/zuraffa_inappwebview_ios/lib/src/ios_webview_channel.dart#L11-L26)

| Seam parameter | Type | Default | What it controls |
| --- | --- | --- | --- |
| `invoke` | `ChannelInvoke` | required | Every request/response call; the only mandatory piece of the transport |
| `eventSource` | `ChannelEventSource?` | `null` | Navigation and capture streams; absent means `channel_not_wired` on subscribe |
| `timeout` | `Duration` | 30 s | Envelope-level deadline; expiry becomes a **recoverable** `timeout` failure |

Sources: [android_webview_channel.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_channel.dart#L18-L38), [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L58-L73)

## Step 3 — Register the Core Module

With the port in place, register `WebviewModule` (or call `registerWebview(di)` directly in a test). The module is version-gated by `zuraffaSdkConstraint` and contributes no routes; its only job is to add the service and the three usecases to the consuming app's container without overriding anything the adapter or the app already registered.

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L37-L65)

## The Unwired-Port Fallback: `port_not_wired`

If no adapter was wired, the core does not fail at resolve time and does not hand back `null`. It registers a real, exported `UnwiredWebviewPort` whose every operation funnels through a single `Never _unwired()` that throws a `const WebviewException('port_not_wired', …, recoverable: false)`. The design intent is stated in the class comment and confirmed by test W15: resolution succeeds, the failure is typed, and the message names the remedy — wire the adapter for the running platform.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L210), [webview_module_test.dart](packages/zuraffa_inappwebview/test/webview_module_test.dart#L20-L34)

All nineteen port operations route to `_unwired()`, so the fallback is total rather than partial: `isSupported`, the four lifecycle calls, `loadUrl` / `loadHtml` / `currentUrl` / `getHtml` / `evaluateJavascript`, both capture exports, the two stream openers, the capture toggle, and the four cookie operations. `UnwiredWebviewPort` is part of the public barrel alongside `WebviewService`, which is what lets tests assert the fallback directly instead of going through a container.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L212-L304), [zuraffa_inappwebview.dart](packages/zuraffa_inappwebview/lib/zuraffa_inappwebview.dart#L34-L34)

There is **one deliberate asymmetry**, documented in the source and worth internalizing before you write error handling: the adapters surface a missing event source as `Stream.error`, but the placeholder throws **synchronously** from `navigationEvents(...)` and `captureEvents(...)`. A `try`/`catch` around the call site catches it; an `await for` never starts. This mirrors the service's own `_requireCreated` guard style — fail at the call site, not on `listen`.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L259-L273), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L138-L150)

## The Second Fallback: `channel_not_wired`, One Layer Down

An unwired **adapter** is a different failure with a different code. The register function still creates a channel — one whose `invoke` throws `channel_not_wired` — so the port is fully constructed and the envelope is fully in the path; the failure simply originates at the transport call. Because the envelope wraps thrown transport failures unless they are already typed, this exception passes through unchanged and reaches the caller as the adapter's own type, which also implements `WebviewException`.

Sources: [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L17-L25), [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L74-L81), [android_webview_exception.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_exception.dart#L1-L21)

| Failure | Raised by | Trigger | Recoverable | Stream behaviour |
| --- | --- | --- | --- | --- |
| `port_not_wired` | `UnwiredWebviewPort` in the core | No `WebviewPort` in the container when `registerWebview` ran | `false` | Throws **synchronously** |
| `channel_not_wired` | The placeholder channel inside an adapter | Adapter registered without `channel:` (invoke), or without `eventSource:` (streams) | `false` | `Stream.error` on the returned stream |
| `not_created` | `WebviewService._requireCreated` | Id-scoped op on a webview that was never created | `false` | Throws synchronously, before the port is reached |

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L188-L196), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L226-L238), [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L243-L258)

The `not_created` row is the one that surprises people. The service's registry guard runs **before** the port is touched, so on an unwired system `service.loadUrl(id: 'scraper', …)` reports `not_created`, not `port_not_wired` — you only see `port_not_wired` from `supported()`, from `createHeadless(...)` (which is the call that would populate the registry), or from the cookie operations, which are global and therefore unguarded.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L26-L39), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L170-L186)

```mermaid
flowchart TD
    S["service call"] --> G{"id-scoped op?"}
    G -- "yes" --> C{"id in _created?"}
    C -- "no" --> NC["not_created (sync throw)"]
    C -- "yes" --> P
    G -- "no: cookies / supported()" --> P["port call"]
    P --> W{"port is UnwiredWebviewPort?"}
    W -- "yes" --> PW["port_not_wired (sync throw, even for streams)"]
    W -- "no: adapter port" --> T{"channel wired?"}
    T -- "no invoke" --> CW["channel_not_wired via envelope"]
    T -- "no eventSource, stream op" --> CWE["channel_not_wired as Stream.error"]
    T -- "yes" --> N["native call → envelope decode"]
```

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L54-L79), [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L82-L96)

## What the Tests Actually Pin

The wiring contract is covered from the core side and the adapter side, but not at the register-function level: no test in the tree calls `registerAndroidWebviewDependencies` and its siblings, so the three-way channel/timeout branch is verified only by inspection. W15 pins the unwired default, W16 pins non-override of a pre-registered port (using the `FakeWebviewPort` exported from `webview_service_test.dart`), and W17 pins that `WebviewModule.registerDependencies` produces the same registrations.

Sources: [webview_module_test.dart](packages/zuraffa_inappwebview/test/webview_module_test.dart#L36-L57), [webview_module_test.dart](packages/zuraffa_inappwebview/test/webview_module_test.dart#L1-L18)

On the adapter side, N7 and C7 pin `channel_not_wired` for navigation and capture streams with an event-source-less channel, V7 pins the `loadHtml` argument contract, and one taxonomy test asserts that an adapter failure is catchable as a `WebviewException` carrying the native code — the property that keeps `catch (WebviewException e)` meaningful across platforms. The core suites assert `port_not_wired` for the stream and binary ops directly against `UnwiredWebviewPort`.

Sources: [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L360-L405), [network_capture_test.dart](packages/zuraffa_inappwebview/test/network_capture_test.dart#L92-L110), [screenshot_pdf_test.dart](packages/zuraffa_inappwebview/test/screenshot_pdf_test.dart#L183-L196)

## Documentation Caveats You Will Hit

Three identifiers in the repository's prose do not exist in code. Treat the code as authoritative and the following as stale text.

| Written in docs | Actual identifier in the tree |
| --- | --- |
| `AndroidWebviewModule()`, `DarwinWebviewModule()` (module doc comment) | No such class; only `WebviewModule` exists, and adapters ship register functions, not modules |
| `registerAndroidInappwebviewDependencies` (package READMEs) | `registerAndroidWebviewDependencies` |
| `InappwebviewService`, `AndroidInappwebviewChannel` (package READMEs) | `WebviewService`, `AndroidWebviewChannel` |

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L41-L52), [README.md](packages/zuraffa_inappwebview/README.md#L18-L22), [README.md](packages/zuraffa_inappwebview_android/README.md#L14-L27)

Two smaller precision notes: the `UnwiredWebviewPort` asymmetry comment sits above `loadHtml` while describing the stream operations below it, and `WebviewModule.zuraffaSdkConstraint` still reads `'^6.3.0'` while the package declares `zuraffa: ^7.6.1` — a gating question covered in [Dependency Injection, Module Registration, and Version Gating](9-dependency-injection-module-registration-and-version-gating).

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L259-L269), [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L57-L58), [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L8-L12)

## Troubleshooting

| Symptom | Most likely cause | Fix |
| --- | --- | --- |
| `port_not_wired` on `supported()` or `createHeadless` | Core module registered with no adapter in the container | Call the platform register function **before** `registerPackage(WebviewModule())` |
| `port_not_wired` after you did wire an adapter | Adapter registered *after* `registerWebview` ran, so the core had already claimed the slot | Reorder registration; the guard is evaluated when `registerWebview` executes |
| `channel_not_wired` on a normal call | Adapter registered without `channel:` | Pass a channel with a real `invoke` |
| `channel_not_wired` only on `navigationEvents` / `captureEvents` | Channel has `invoke` but no `eventSource` | Supply `eventSource` returning the platform event stream per method |
| `port_not_wired` escapes a `try` around `await for` | Placeholder streams throw synchronously | Wrap the **call**, not just the iteration |
| `not_created` where you expected a wiring error | Service guard precedes the port | `createHeadless(id: …)` first, or use the cookie ops to probe wiring |

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L13-L16), [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L17-L25), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L271-L285)

## Where to Go Next

The wiring you just performed is the seam that makes the core testable without a platform, which is the subject of [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes). For the structural rationale behind the two seams — why the port lives in the core and the channel in the adapter — read [Hexagonal Port Design and Dependency Inversion in Practice](7-hexagonal-port-design-and-dependency-inversion-in-practice) and [Federated Package Topology and Shared Platform Core](6-federated-package-topology-and-shared-platform-core). What happens to a call once the channel is wired — deadlines, payload decoding, native error mapping — is [Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping), and the full failure taxonomy behind the three codes above is [Typed Failure Model, Stable Error Codes, and Recoverability](14-typed-failure-model-stable-error-codes-and-recoverability). To confirm the wiring end to end in a running session, continue with [Quick Start: Bootstrapping a Headless Webview Session](2-quick-start-bootstrapping-a-headless-webview-session).