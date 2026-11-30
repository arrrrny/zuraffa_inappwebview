Every platform call in the `zuraffa_inappwebview` federated monorepo funnels through a single, deliberately tiny transport seam called the **channel envelope**. It is the one place where an opaque native `invoke` function is turned into a decoded `Map` result or a typed, recoverable-aware exception. This page dissects that envelope: the injected seams it depends on, the exact lifecycle of `call`, the timeout sentinel that never escapes, the payload-decoding ladder, and the error-mapping taxonomy that lets each adapter own its own exception type while the core invents none. The treatment is aimed at advanced developers who need to reason about failure modes, wire a native shell, or extend the taxonomy without destabilizing the contract.

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L38-L56), [README.md](packages/zuraffa_inappwebview_platform/README.md#L1-L8)

## The Envelope as a Dependency-Inversion Seam

The envelope's defining property is that it **owns the control flow but owns no concrete transport and no concrete exception type**. The consuming app or native shell supplies the actual channel call, the event stream, and the typed exception factory; the envelope only orchestrates timeout, decode, and error translation around whatever is injected. This is dependency inversion applied at the transport boundary — the shared core depends on abstractions (`ChannelInvoke`, `PlatformExceptionFactory`), and the adapters depend on the core, never the reverse. The design intent is stated plainly in the platform README: adapters bring their own typed exception and taxonomy, and the core never invents one.

Five injected seams define the entire contract surface, each a `typedef` rather than an interface, so any closure or tear-off can satisfy it:

| Seam | Signature role | Injected by | Purpose |
|------|----------------|-------------|---------|
| `ChannelInvoke` | `(method, args) → FutureOr<Object?>` | Native shell / app | The actual platform call |
| `ChannelEventSource` | `(method) → Stream<Object?>` | Native shell / app | Per-method pushed event payloads |
| `PlatformExceptionFactory` | `(code, message, {recoverable}) → Exception` | Adapter | Builds the adapter's own typed failure |
| `PlatformErrorMapper` | `(code, message) → Exception?` | Adapter | Maps a native code to a typed failure, or `null` |
| `TypedErrorPredicate` | `(error) → bool` | Adapter | Recognizes the adapter's typed errors to avoid double-wrapping |

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L3-L29)

The relationship between these seams and the envelope is a straightforward dependency fan-in: the envelope holds four of the five as fields (the event source is consumed by the port, not the envelope), and each adapter wires them together in its `call` method.

```mermaid
classDiagram
    class PlatformWebviewEnvelope {
        +ChannelInvoke invoke
        +Duration timeout
        +PlatformExceptionFactory onTyped
        +PlatformErrorMapper mapNativeError
        +TypedErrorPredicate isTypedError
        +call(method, args) Future~Map~
        -_typedError(error) Exception
    }
    class ChannelInvoke {
        <<typedef>>
    }
    class PlatformExceptionFactory {
        <<typedef>>
    }
    class PlatformErrorMapper {
        <<typedef>>
    }
    class TypedErrorPredicate {
        <<typedef>>
    }
    class AndroidWebviewChannel
    class IosWebviewChannel
    class MacosWebviewChannel

    PlatformWebviewEnvelope --> ChannelInvoke : uses
    PlatformWebviewEnvelope --> PlatformExceptionFactory : uses
    PlatformWebviewEnvelope --> PlatformErrorMapper : uses
    PlatformWebviewEnvelope --> TypedErrorPredicate : uses
    AndroidWebviewChannel ..> PlatformWebviewEnvelope : constructs per call
    IosWebviewChannel ..> PlatformWebviewEnvelope : constructs per call
    MacosWebviewChannel ..> PlatformWebviewEnvelope : constructs per call
```

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L43-L56), [android_webview_channel.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_channel.dart#L28-L38)

## The `call` Lifecycle: One Pipeline, Four Exits

`call` is the entire envelope. It runs a fixed pipeline — invoke under timeout, decode the raw payload, extract any embedded error — and every branch terminates in exactly one of four typed outcomes: a decoded map, `null`, or a typed exception. The control flow is best read as a decision ladder where each rung is a distinct failure code.

```mermaid
flowchart TD
    A[call method, args] --> B[Future.sync invoke wrapped in timeout]
    B -->|throws _EnvelopeTimeout| T[onTyped 'timeout' recoverable=true]
    B -->|throws other| C{isTypedError?}
    C -->|yes| R[rethrow typed error untouched]
    C -->|no| CE[onTyped 'channel_error' recoverable=false]
    B -->|returns raw| D{raw == null?}
    D -->|yes| N[return null]
    D -->|no| E{raw is Map?}
    E -->|no| MR[onTyped 'malformed_response' recoverable=false]
    E -->|yes| F{result contains 'error' Map?}
    F -->|yes| TE[_typedError: map or onTyped]
    F -->|no| OK[return decoded Map]
```

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L58-L96)

The critical structural detail is `Future.sync(() => invoke(method, args))`. Wrapping the invoke in `Future.sync` guarantees that even a **synchronous throw** from `invoke` is converted into a future that the surrounding `try`/`catch` and `.timeout` can observe — a synchronous native binding cannot escape the envelope's error handling by throwing before a future exists. This is what makes the timeout and error mapping total rather than partial.

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L62-L81)

## Timeout Policy and the Sentinel That Never Escapes

Timeout handling uses a private sentinel exception, `_EnvelopeTimeout`, that exists solely to be caught inside `call`. The `.timeout` callback throws the sentinel; the `on _EnvelopeTimeout` clause catches it and converts it into the adapter's typed `timeout` failure with `recoverable: true`. Because the sentinel is private and only ever thrown from the `onTimeout` callback, it is **never observable outside `call`** — callers only ever see the adapter's own typed exception. This is a deliberate encapsulation: the timeout mechanism is an implementation detail, and the recoverable-`timeout` code is the public contract.

The default window is 30 seconds, applied uniformly unless an adapter or the registration layer overrides it. The recoverable flag matters downstream: a `timeout` is the one transport failure the failure model treats as retry-safe, distinguishing a slow native call from a dead one.

| Property | Value | Rationale |
|----------|-------|-----------|
| Sentinel type | `_EnvelopeTimeout` (private) | Cannot leak; only the envelope knows it |
| Public code | `timeout` | Stable code in the core taxonomy |
| Recoverable | `true` | A slow call is retry-safe |
| Default window | 30 seconds | Uniform unless overridden at registration |

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L31-L36), [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L64-L73), [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L8)

## Payload Decoding: The Success Ladder

When `invoke` returns normally, the envelope applies a strict decode ladder. A `null` payload is a legitimate success that returns `null` (the port layer interprets this per-operation — for example a `null` screenshot). A non-`Map` payload is a contract violation and surfaces as `malformed_response`, non-recoverable, because the native shell promised a map and delivered something else. A `Map` payload is copied into a `Map<String, Object?>` and inspected for an embedded `error` key; if that key holds a `Map`, the envelope treats the call as a native-reported failure and routes it through error mapping rather than returning it as success.

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L82-L95)

This means the wire protocol has **two error channels**: thrown transport failures (caught by the `catch`) and structured `{'error': {...}}` payloads (detected post-decode). Both converge on the same typed-exception factory, so callers cannot distinguish — nor need to — whether a failure was thrown or returned.

## Error Mapping and the Adapter Taxonomy

Structured native errors are resolved by `_typedError`, which reads `code` and `message` from the error map (defaulting to `'unknown'` and `''` when absent) and first offers them to the injected `mapNativeError` hook. If the adapter's taxonomy recognizes the code, its mapped exception is thrown; otherwise the envelope falls through to `onTyped`, the adapter's own factory, with `recoverable: false`. The fallthrough is what guarantees **no native code is ever lost**: an unrecognized code is preserved verbatim as a non-recoverable typed failure rather than being flattened or dropped.

Each adapter supplies the taxonomy as a **pure data set** — a `Set<String>` of recoverable codes — and a stateless `_mapNativeError` that consults it. The three adapters are structurally identical, differing only in their exception type:

| Adapter | Recoverable codes | Exception type | Factory |
|---------|-------------------|----------------|---------|
| Android | `user_cancelled`, `api_unavailable`, `not_supported`, `timeout` | `AndroidWebviewException` | `AndroidWebviewException.new` |
| iOS | `user_cancelled`, `api_unavailable`, `not_supported`, `timeout` | `IosWebviewException` | `IosWebviewException.new` |
| macOS | `user_cancelled`, `api_unavailable`, `not_supported`, `timeout` | `MacosWebviewException` | `MacosWebviewException.new` |

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L98-L106), [android_webview_channel.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_channel.dart#L9-L45), [ios_webview_channel.dart](packages/zuraffa_inappwebview_ios/lib/src/ios_webview_channel.dart#L9-L45), [macos_webview_channel.dart](packages/zuraffa_inappwebview_macos/lib/src/macos_webview_channel.dart#L9-L45)

The `isTypedError` predicate closes the loop on double-wrapping. If a typed failure is thrown from *inside* `invoke` (for example a native binding that raises `AndroidWebviewException` directly), the predicate recognizes it and the envelope `rethrow`s it untouched instead of re-burying it inside a `channel_error`. The adapter's typed exception implements the core `WebviewException` interface, so the core layer — which matches on that type — surfaces the native code rather than flattening everything to a generic tool failure.

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L74-L80), [android_webview_exception.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_exception.dart#L1-L25), [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L23)

## Registration: Injecting the Seam and the Unwired Fallback

The envelope's injected nature is realized at registration time. `registerAndroidWebviewDependencies` (and its iOS/macOS twins) accepts an optional channel and optional timeout, then constructs one of three wirings: an **unwired** channel whose `invoke` throws a typed `channel_not_wired` failure, the channel as-is when no timeout override is supplied, or a rebuilt channel that reuses the injected `invoke` and `eventSource` but applies the new `timeout`. This preserves the injected seams while letting the composition root tune timeout policy without reconstructing the transport.

| Registration input | Resulting channel | Behavior |
|--------------------|-------------------|----------|
| No channel | Unwired channel | Every call throws typed `channel_not_wired`, non-recoverable |
| Channel, no timeout | Channel as-is | Injected timeout (default 30s) applies |
| Channel + timeout | Rebuilt channel | Same `invoke`/`eventSource`, overridden `timeout` |

Sources: [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L12-L36), [register.dart](packages/zuraffa_inappwebview_ios/lib/src/register.dart#L12-L36)

## Binary and Event Payloads Beyond the Envelope

The envelope decodes only the outer map; **binary and streaming payloads are decoded one layer up, in the port**, and they honor the same typed taxonomy. Screenshots and PDFs arrive as `data` lists that `_decodeBytes` validates element-by-element: a non-list, or any non-integer element (a JSON `1.5`, a base64 chunk, a `null` from a half-implemented shell), becomes a `malformed_response` rather than a raw `TypeError`. The port's own doc notes the binary-first expectation — MB-scale captures should arrive as `Uint8List`/byte buffers, not boxed int lists — but the decoder keeps every rejection inside the taxonomy regardless of transport encoding.

The event seam (`ChannelEventSource`) is consumed by the port, not the envelope. When no source is injected, subscription returns a `Stream.error` carrying typed `channel_not_wired`. For real streams, the port filters map payloads by `id` **before** decoding their keys, so a payload bound for another webview can never error this subscription; non-map payloads, which carry no `id` and cannot be attributed, surface as `malformed_response`.

Sources: [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L83-L136), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L139-L198), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L268-L301)

## Outcome Reference

The envelope's total behavior collapses to a compact table of outcomes, each verified by the platform contract tests:

| Trigger | Code | Recoverable | Origin |
|---------|------|-------------|--------|
| Success map | — (returns map) | — | Decoded payload |
| Success `null` | — (returns `null`) | — | Decoded payload |
| Native `{error:{code,message}}`, mapped | adapter code | taxonomy-driven | `_typedError` → `mapNativeError` |
| Native `{error:...}`, unmapped | native code verbatim | `false` | `_typedError` → `onTyped` |
| Past-timeout | `timeout` | `true` | `_EnvelopeTimeout` catch |
| Non-map success payload | `malformed_response` | `false` | Decode ladder |
| Thrown non-typed failure | `channel_error` | `false` | `catch` → `onTyped` |
| Thrown typed failure | adapter code | preserved | `isTypedError` → `rethrow` |

Sources: [platform_webview_envelope_test.dart](packages/zuraffa_inappwebview_platform/test/platform_webview_envelope_test.dart#L29-L122), [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L58-L106)

## Where to Go Next

The envelope is the transport floor beneath the entire adapter layer. To see how the typed failures it produces are modeled and matched at the core, continue to [Typed Failure Model, Stable Error Codes, and Recoverability](14-typed-failure-model-stable-error-codes-and-recoverability). For the composition-root mechanics that inject the envelope's seams and gate them by version, read [Dependency Injection, Module Registration, and Version Gating](9-dependency-injection-module-registration-and-version-gating). To understand the port contract that consumes the decoded map and drives binary/event decoding, see [Hexagonal Port Design and Dependency Inversion in Practice](7-hexagonal-port-design-and-dependency-inversion-in-practice) and [Headless Lifecycle and the Service-Side Instance Registry](10-headless-lifecycle-and-the-service-side-instance-registry). For how these failure paths are exercised offline with fakes, turn to [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes).