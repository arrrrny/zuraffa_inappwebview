This page explains how `zuraffa_inappwebview` applies **hexagonal architecture**: the application core defines the contracts it needs, platform packages supply adapters, and a registration edge binds the two without forcing the core to depend on any platform. The scope is the port boundary itself — the primary `WebviewPort`, secondary ports such as `WebviewSessionStore` and `RecipeDriver`, the adapter classes that implement them, and the dependency rules that keep the arrows pointing inward.

## The Core Pattern: Contracts Owned by the Application
The central abstraction is `WebviewPort`, a pure-Dart interface declared in the app-facing package. It enumerates every operation the application needs from a webview — lifecycle, navigation, JavaScript evaluation, capture streams, cookies — using only core value types (`WebviewUri`, `WebviewSettings`, `WebviewCookie`, `WebviewCaptureEntry`, `WebviewNavigationEvent`). No method mentions a platform channel, a native SDK, or a transport; the doc comment states the intent explicitly: “the transport is injected behind the platform envelope, so tests run offline with fake channels.” That is the hexagonal rule in its simplest form: **the application defines what it needs, not how a platform provides it**.

The service layer then depends on that abstraction rather than on any implementation. `WebviewService` holds a `final WebviewPort port`, validates lifecycle state (`created`/`running`) before delegating, and translates mistakes into typed `WebviewException`s. Because the field type is the port interface, the service is compiled and tested without a single line of Android, iOS, or macOS code.

Sources: [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L1-L98), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L8-L74), [zuraffa_inappwebview.dart](packages/zuraffa_inappwebview/lib/zuraffa_inappwebview.dart#L1-L12)

```mermaid
graph TD
    subgraph Core["zuraffa_inappwebview (application core)"]
        Port["WebviewPort (abstract)"]
        Service["WebviewService"]
        UseCases["UseCases"]
        Module["registerWebview / WebviewModule"]
        Service --> Port
        UseCases --> Service
        Module --> Service
    end

    subgraph Adapters["Platform adapter packages"]
        Android["AndroidWebviewPort"]
        Ios["IosWebviewPort"]
        Macos["MacosWebviewPort"]
        Android -. implements .-> Port
        Ios -. implements .-> Port
        Macos -. implements .-> Port
    end

    Unwired["UnwiredWebviewPort (fallback)"]
    Unwired -. implements .-> Port
```

The diagram shows the inversion: adapters point at the core-owned interface, while the core never imports an adapter package. The `UnwiredWebviewPort` fallback lives inside the core and implements the same interface so resolution never fails with a null port.

Sources: [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L5-L18), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L210), [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L7-L22)

## Secondary Ports: Persistence and Replay Are Also Inverted
Hexagonal design is not limited to the platform boundary. Two secondary ports show the same discipline inside the core. `WebviewSessionStore` is an abstract persistence contract — `save`, `read`, `delete`, `list` — deliberately asynchronous so a real backend (file, keychain, secure storage, remote) can be plugged in without keeping the store resident in memory. The doc comment names the intent: the package “never introduces its own storage format.” `WebViewSessions` then depends on that interface plus `WebviewService`, so portable-session behavior is testable with an in-memory fake and replaceable with a production store.

`RecipeDriver` is the replay port: `loadUrl(Uri)` and `tap(String)`. `replay` is written entirely against the interface, and `WebviewServiceRecipeDriver` is the bundled adapter that maps driver calls onto the service. A test can pass a `RecordingDriver` that records calls or fails on demand, proving that replay logic is independent of any real webview.

| Port | Kind | Methods | Bundled implementation | Test substitute |
|---|---|---|---|---|
| `WebviewPort` | Primary (platform) | 20 async/stream operations | `AndroidWebviewPort`, `IosWebviewPort`, `MacosWebviewPort`, `UnwiredWebviewPort` | `FakeWebviewPort`, `PoolFakePort`, etc. |
| `WebviewSessionStore` | Secondary (persistence) | `save`, `read`, `delete`, `list` | Caller-supplied (zuraffa session package or any backend) | `MemorySessionStore` |
| `RecipeDriver` | Secondary (replay target) | `loadUrl`, `tap` | `WebviewServiceRecipeDriver` | `RecordingDriver` |

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L1-L9), [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L70-L91), [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L39-L43), [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L106-L164), [portable_sessions_test.dart](packages/zuraffa_inappwebview/test/portable_sessions_test.dart#L109-L126), [session_recipes_test.dart](packages/zuraffa_inappwebview/test/session_recipes_test.dart#L139-L155)

## Adapters: Implementing the Port at the Edge
Each platform package ships one concrete `WebviewPort` implementation. `AndroidWebviewPort`, `IosWebviewPort`, and `MacosWebviewPort` are structurally identical: they hold a typed channel (`AndroidWebviewChannel`, etc.), translate each interface method into a channel call, and decode the response back into core types. The class doc comment states the contract: “Every operation rides the shared envelope: typed native errors pass through, transport failures become the adapter's typed failures.”

The adapter also owns the boundary translation that the core must not know about. Byte payloads are validated in `_decodeBytes` so a non-list or non-integer element becomes a typed `malformed_response` instead of a raw `TypeError`. Stream methods check for an injected `eventSource` and return a typed `channel_not_wired` `Stream.error` when it is missing, then filter events by `id` before decoding. Typed exceptions implement the core `WebviewException` interface, so a native failure remains catchable as the adapter’s own type and as the core contract.

| Adapter | File | Channel type | Exception type |
|---|---|---|---|
| Android | `android_webview_port.dart` | `AndroidWebviewChannel` | `AndroidWebviewException` |
| iOS | `ios_webview_port.dart` | `IosWebviewChannel` | `IosWebviewException` |
| macOS | `macos_webview_port.dart` | `MacosWebviewChannel` | `MacosWebviewException` |

Sources: [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L6-L38), [ios_webview_port.dart](packages/zuraffa_inappwebview_ios/lib/src/ios_webview_port.dart#L6-L38), [macos_webview_port.dart](packages/zuraffa_inappwebview_macos/lib/src/macos_webview_port.dart#L6-L38), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L111-L136), [android_webview_exception.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_exception.dart#L3-L20), [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L18)

## Dependency Inversion at the Package Graph
The inversion is enforced by `pubspec.yaml` dependencies, not just by convention. The app-facing package depends only on `zuraffa`; it declares no dependency on any adapter or on `zuraffa_inappwebview_platform`. Each adapter depends on `zuraffa_inappwebview` (to implement the port) and on `zuraffa_inappwebview_platform` (to reuse the shared envelope). The arrow of dependency therefore points from adapters toward the core, never the reverse.

| Package | Depends on core? | Depends on platform envelope? | Role |
|---|---|---|---|
| `zuraffa_inappwebview` | — | No | Owns ports, service, use cases |
| `zuraffa_inappwebview_platform` | Yes | — | Shared channel envelope |
| `zuraffa_inappwebview_android` | Yes | Yes | Android adapter |
| `zuraffa_inappwebview_ios` | Yes | Yes | iOS adapter |
| `zuraffa_inappwebview_macos` | Yes | Yes | macOS adapter |

Sources: [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L11-L13), [pubspec.yaml](packages/zuraffa_inappwebview_android/pubspec.yaml#L11-L17), [pubspec.yaml](packages/zuraffa_inappwebview_ios/pubspec.yaml#L11-L17), [pubspec.yaml](packages/zuraffa_inappwebview_macos/pubspec.yaml#L11-L17), [pubspec.yaml](packages/zuraffa_inappwebview_platform/pubspec.yaml#L11-L16)

## The Composition Edge: Registration Without Override
Binding happens at the module boundary through `registerWebview`. The function checks `isRegistered<WebviewPort>()` before registering anything; if an adapter already registered a port, the core defers to it. If nothing is registered, it installs `UnwiredWebviewPort`, whose every method throws a typed `port_not_wired` failure instead of a null dereference. The service and use cases are then constructed over whatever port is present.

Adapter packages expose the symmetric entry point: `registerAndroidWebviewDependencies`, `registerIosWebviewDependencies`, and `registerMacosWebviewDependencies` each register `AndroidWebviewPort`/`IosWebviewPort`/`MacosWebviewPort` as the `WebviewPort` singleton over an injected channel. The ordering rule is therefore explicit: **wire the platform adapter first, then register the webview module**. Tests verify both halves — the default unwired path fails typed, and a pre-registered fake port is never overridden.

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L7-L35), [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L8-L36), [register.dart](packages/zuraffa_inappwebview_ios/lib/src/register.dart#L8-L36), [register.dart](packages/zuraffa_inappwebview_macos/lib/src/register.dart#L8-L36), [webview_module_test.dart](packages/zuraffa_inappwebview/test/webview_module_test.dart#L20-L57)

## Why This Matters: Testability and Change Isolation
The payoff is visible in the test suite. Every core behavior is exercised against a fake `WebviewPort`: lifecycle ordering and typed failures in `webview_service_test.dart`, byte-payload pass-through in `screenshot_pdf_test.dart`, pool caps and TTL in `webview_pool_test.dart`, agent-tool session rules in `webview_agent_tools_test.dart`. None of these tests import a platform package. Swapping Android for iOS for macOS is a registration change, not a core change; adding a new store backend is an implementation of `WebviewSessionStore`, not an edit to `WebViewSessions`.

| Concern | Core test seam | Adapter test seam |
|---|---|---|
| Platform behavior | `FakeWebviewPort` / `PoolFakePort` | Channel fake + envelope tests |
| Persistence | `MemorySessionStore` | Caller-provided backend |
| Replay | `RecordingDriver` | `WebviewServiceRecipeDriver` over fake port |
| Missing wiring | `UnwiredWebviewPort` typed failure | `channel_not_wired` typed failure |

Sources: [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L6-L117), [screenshot_pdf_test.dart](packages/zuraffa_inappwebview/test/screenshot_pdf_test.dart#L6-L101), [webview_pool_test.dart](packages/zuraffa_inappwebview/test/webview_pool_test.dart#L6-L120), [webview_agent_tools_test.dart](packages/zuraffa_inappwebview/test/webview_agent_tools_test.dart#L224-L260)

## Reading Next
For the transport seam that sits behind every adapter method, continue with [Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping). For the registration and version-gating mechanics that bind ports at startup, see [Dependency Injection, Module Registration, and Version Gating](9-dependency-injection-module-registration-and-version-gating). For the broader package topology that makes the dependency direction possible, return to [Federated Package Topology and Shared Platform Core](6-federated-package-topology-and-shared-platform-core).