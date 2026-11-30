The `zuraffa_inappwebview` federated packages are tested **without a single real webview, device, or platform channel**. Every test runs as a pure Dart test on the host, and that is only possible because the architecture exposes two deliberate injection seams: the **`WebviewPort`** interface in the core package, and the **`ChannelInvoke` / `ChannelEventSource`** function typedefs in the platform package. This page explains how those seams are exploited by two complementary families of test doubles — **recording fake ports** for the application core and **scripted offline channels** for the adapters — and how determinism is preserved when streams and timeouts enter the picture.

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L1-L29), [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L6-L13)

## The Two Seams and the Shape of the Suite

Testing strategy here follows the dependency rule of the architecture: the core package depends on an abstract `WebviewPort`, and the adapter packages depend on the shared `PlatformWebviewEnvelope` whose transport is an injected function. Each seam gets its own test layer, and the layers stack into a small, fast pyramid.

```mermaid
flowchart TD
    A["Adapter tests<br/>android / ios / macos"] -->|scripted ChannelInvoke + eventSource| B["PlatformWebviewEnvelope<br/>contract tests"]
    C["Core tests<br/>service, pool, usecases, VCR, sessions, agent tools"] -->|recording FakeWebviewPort| D["WebviewService + domain logic"]
    B -.->|same envelope contract| A
    D -.->|port interface both sides implement| A
```

The top layer proves that **each adapter's channel wiring** produces the right method names, arguments, and decoded results. The middle layer proves the **envelope contract** once, so no adapter has to re-test timeouts or error mapping. The bottom layer proves **all application behaviour** — lifecycle, pooling, recipes, cassettes, redaction — against a fake port that records operations and replays scripted results.

Sources: [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L27-L46), [platform_webview_envelope_test.dart](packages/zuraffa_inappwebview_platform/test/platform_webview_envelope_test.dart#L29-L40), [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L110-L128)

## Fake Ports: Record, Script, Assert

Every core test file defines its own minimal `WebviewPort` implementation. They differ only in **what they record** and **what they can be scripted to do**, which keeps each fake honest about the behaviour under test. `FakeWebviewPort` in the service test is the canonical example: it appends to an `ops` list, records evaluated `(id, source)` pairs, and exposes mutable result fields (`currentUrlResult`, `evaluateResult`, `htmlResult`) that the test sets before invoking the service.

| Fake port | File | Records / scripts | Verifies |
|---|---|---|---|
| `FakeWebviewPort` | `webview_service_test.dart` | `ops` order, evaluated pairs, cookie store | lifecycle order, guards, delegation (W1–W12) |
| `PoolFakePort` | `webview_pool_test.dart` | `creates`/`runs`/`disposes` counters, `failCreate`/`failRun` | session affinity, caps, TTL |
| `CaptureFakePort` | `screenshot_pdf_test.dart`, `network_capture_test.dart` | byte payloads, capture filter args | binary payloads, redaction |
| `_StreamFakePort` | `navigation_tracking_test.dart` | an injected `Stream` of events | dedup, cycle detection |
| `_VcrFakePort` | `vcr_record_replay_test.dart` | injectable `htmlFor` / `cookiesFor` hooks | record ordering, offline replay |
| `_SessionsFakePort` | `portable_sessions_test.dart` | evaluated sources, stored cookies | save/load round-trip |
| `_ToolsFakePort` | `webview_agent_tools_test.dart` | screenshot configs, `failEvaluate` | MCP tool error mapping |
| `RecordingWebviewPort` | `dialogue_dismiss_test.dart` | every evaluated JS source | golden script pin |

Sources: [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L7-L108), [webview_pool_test.dart](packages/zuraffa_inappwebview/test/webview_pool_test.dart#L7-L40), [vcr_record_replay_test.dart](packages/zuraffa_inappwebview/test/vcr_record_replay_test.dart#L301-L357)

Two conventions make these fakes composable. First, **the fake is a real port**, so the same `WebviewService` code path is exercised that production uses — no mocks of the service itself. Second, fakes are **shared across files via `show` imports**: the use-case and module tests import `FakeWebviewPort` directly from the service test rather than duplicating it, which keeps one behavioural definition of the port contract.

Sources: [webview_usecases_test.dart](packages/zuraffa_inappwebview/test/webview_usecases_test.dart#L4-L14), [webview_module_test.dart](packages/zuraffa_inappwebview/test/webview_module_test.dart#L5-L17)

## Offline Channel Fakes: Scripted `invoke` and `eventSource`

Adapter tests never touch a `MethodChannel`. Instead they construct the adapter's channel object with an inline `invoke` closure that captures the method name and arguments, and returns either a scripted success `payload` or a scripted `{'error': ...}` map. This is the offline channel fake: the entire native boundary is a function literal.

```dart
AndroidWebviewChannel scripted({Object? payload, Object? nativeError}) =>
    AndroidWebviewChannel(
      invoke: (method, args) async {
        lastMethod = method;
        lastArgs = args;
        if (nativeError != null) return {'error': nativeError};
        return payload;
      },
    );
```

Because the closure records `lastMethod` and `lastArgs`, a single test asserts both the **wire method name** (`createHeadless`, `loadUrl`, `takeScreenshot`) and the **exact argument shape** (`id`, `url` string, `headers` map, `format`, `quality`) that the native side will receive. The same `scripted` helper is duplicated verbatim across the Android, iOS, and macOS adapter tests, so all three platforms are held to one wire contract.

Sources: [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L12-L25), [ios_webview_adapter_test.dart](packages/zuraffa_inappwebview_ios/test/ios_webview_adapter_test.dart#L12-L25), [macos_webview_adapter_test.dart](packages/zuraffa_inappwebview_macos/test/macos_webview_adapter_test.dart#L12-L25)

For push-style APIs, the channel fake adds an `eventSource` callback that returns a broadcast stream keyed by method name. Tests drive events through a `StreamController<Object?>` and assert that the adapter **decodes and filters by webview id**, so an event for `other` is dropped while the event for `w` surfaces as a typed `WebviewNavigationEvent`.

Sources: [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L161-L185)

## The Envelope Contract, Tested Once

The platform package tests `PlatformWebviewEnvelope` in isolation with a swappable `invoke` and a local `typedFactory`, pinning six behaviours that every adapter inherits for free. This is the highest-leverage test file in the repo: it converts the timeout, decoding, and error-mapping rules into executable specification.

| Scenario | Scripted `invoke` | Expected outcome |
|---|---|---|
| Success payload | `{'supported': true}` | returned as map |
| Native error, mapped | `{'error': {'code': 'not_supported'}}` + `mapNativeError` | adapter-typed exception |
| Native error, unmapped | `{'error': {'code': 'weird'}}` | factory default, `recoverable: false` |
| Past timeout | never-completing `Completer` | typed `timeout`, `recoverable: true` |
| Non-map payload | `[1, 2, 3]` | typed `malformed_response` |
| Typed throw from transport | `throw _Typed(...)` + `isTypedError` | passes through unwrapped |

Sources: [platform_webview_envelope_test.dart](packages/zuraffa_inappwebview_platform/test/platform_webview_envelope_test.dart#L30-L121), [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L58-L106)

The timeout case is the clearest demonstration of the offline philosophy: instead of waiting 30 seconds, the test injects a `Duration(milliseconds: 20)` timeout and a `Completer` that never completes, so the recoverable `timeout` path is exercised in milliseconds.

Sources: [platform_webview_envelope_test.dart](packages/zuraffa_inappwebview_platform/test/platform_webview_envelope_test.dart#L76-L92)

## Determinism with Streams and Async Ordering

Async code is the hardest thing to test offline, and this suite handles it with two techniques. **Streams are driven by explicit `StreamController`s**, never by timers: the test adds events (or `addError`) and then yields with `Future<void>.delayed(Duration.zero)` to let the subscription drain before asserting. Error propagation is asserted with `emitsError` and typed matchers, so a malformed stream payload is proven to surface as `malformed_response` rather than an untyped `TypeError`.

Sources: [navigation_tracking_test.dart](packages/zuraffa_inappwebview/test/navigation_tracking_test.dart#L262-L283), [network_capture_test.dart](packages/zuraffa_inappwebview/test/network_capture_test.dart#L232-L247), [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L187-L200)

**Ordering races are made real, not assumed.** The VCR recorder test deliberately makes the first HTML snapshot slow (a 20 ms delay) so the second navigation genuinely overlaps it; the assertion that captures attach to the correct navigation can then actually fail if the implementation regresses. A companion test proves `stop()` drains an in-flight ingestion, so no recorded entry is lost.

Sources: [vcr_record_replay_test.dart](packages/zuraffa_inappwebview/test/vcr_record_replay_test.dart#L16-L61), [vcr_record_replay_test.dart](packages/zuraffa_inappwebview/test/vcr_record_replay_test.dart#L63-L79)

## Fault Injection and Golden Pins

Beyond happy paths, the fakes are built for **fault injection**. `PoolFakePort` flips `failCreate`/`failRun` to raise typed `WebviewException`s; `_ToolsFakePort` throws a scripted `failEvaluate`; stream tests call `controller.addError(...)`. This lets the suite assert that failures map to **stable typed codes** (`session_not_started`, `channel_error`) and that the system degrades without crashing.

Sources: [webview_pool_test.dart](packages/zuraffa_inappwebview/test/webview_pool_test.dart#L11-L37), [webview_agent_tools_test.dart](packages/zuraffa_inappwebview/test/webview_agent_tools_test.dart#L269-L277), [webview_agent_tools_test.dart](packages/zuraffa_inappwebview/test/webview_agent_tools_test.dart#L213-L220)

A distinct pattern is the **golden pin** used for the dialogue-dismissal JavaScript. The canonical dismissal script is duplicated verbatim in the test, whitespace-normalized before comparison, so any semantic edit to the shipped payload must be a conscious, reviewable diff in two places. The same file's `RecordingWebviewPort` captures every evaluated source and can be scripted to raise during evaluation, proving the dismiss logic reacts correctly to a failing injected script.

Sources: [dialogue_dismiss_test.dart](packages/zuraffa_inappwebview/test/dialogue_dismiss_test.dart#L8-L58), [dialogue_dismiss_test.dart](packages/zuraffa_inappwebview/test/dialogue_dismiss_test.dart#L60-L102)

## Running the Suite Safely

All packages use the `test` dev dependency and run as plain Dart tests. The repository carries a fleet guard that **caps concurrency at 2** (`dart test -j 2`, `flutter test --concurrency=2`) because an un-capped fan once starved a shared host; `flutter test` ignores `dart_test.yaml`, so the flag must be passed explicitly every time and never raised on a shared machine.

Sources: [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L20-L24), [AGENTS.md](AGENTS.md#L153-L173)

## Recipe: Adding a New Feature's Tests

To extend the suite, follow the established shape: define (or reuse) a focused fake port that records only what the new behaviour touches, construct the real `WebviewService` or use-case over it, and assert both **ordering** (via recorded ops) and **failure mapping** (via injected throws). If the feature crosses the platform boundary, add a `scripted` channel test asserting the wire method and args, and rely on the envelope contract tests for timeout and error semantics rather than re-testing them.

Sources: [webview_usecases_test.dart](packages/zuraffa_inappwebview/test/webview_usecases_test.dart#L16-L47), [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L36-L58)

## Where to Go Next

Continue with [Spec-Driven Development: Specs, Plans, Tasks, and TDD Cycle Logs](25-spec-driven-development-specs-plans-tasks-and-tdd-cycle-logs) to see how these tests are produced by the TDD cycle, or read [Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping) for the production side of the envelope contract these tests pin down.