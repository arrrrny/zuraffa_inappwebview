This page documents the capture surface introduced by spec 003: two port operations — `takeScreenshot` and `exportPdf` — that ride the shared channel envelope and surface raw byte payloads (`List<int>?`) through `WebviewService`. The focus is the **binary-first contract**: how a nullable byte list travels from a native shell, through three identical adapters, past a service-side lifecycle guard, and optionally into an agent tool that must keep large payloads off the JSON-RPC boundary. Capture is deliberately a *null-on-failure* contract rather than a throw, which shapes every layer below.

## The Capture Contract at a Glance

The feature is small in surface but precise in shape. Two operations share one decode path, one config value object, and one nullability rule. The architectural relationship is a straight pipeline: a typed value object and two port methods feed a service facade that gates on lifecycle, which delegates to a platform adapter that decodes the envelope's `data` key into bytes.

```mermaid
flowchart LR
    Caller["Caller / Agent Tool"] -->|takeScreenshot / exportPdf| Service["WebviewService\n(_requireCreated gate)"]
    Service -->|id (+ config args)| Port["WebviewPort\n(abstract)"]
    Port --> Adapter["Platform Adapter\n(android / ios / macos)"]
    Adapter -->|channel.call| Envelope["Channel Envelope\nresponse key: data"]
    Envelope -->|_decodeBytes| Adapter
    Adapter -->|List<int>? / null| Service
    Service -->|bytes / null / not_created| Caller
```

The two operations differ only in their argument shape: `takeScreenshot` accepts an optional `ScreenshotConfiguration`, while `exportPdf` takes the id alone (PDF configuration is a documented follow-up). Both return `Future<List<int>?>` and both name `data` as the response key.

| Operation | Port signature | Channel method | Args | Response |
|---|---|---|---|---|
| Screenshot | `takeScreenshot({required id, config})` | `takeScreenshot` | `id` + config args (omitted when null) | `data: List<int>?` |
| PDF export | `exportPdf({required id})` | `exportPdf` | `id` | `data: List<int>?` |

Sources: [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L53-L62), [plan.md](specs/003-screenshot-pdf-export/plan.md#L34-L42)

## The Configuration Value Object

`ScreenshotConfiguration` is a validated value object with pinned defaults — `png` format and quality `100` — where quality is **clamped to the 1–100 range at construction time**, not at serialization. This means an out-of-range value can never exist inside a live instance; the clamp is a `const`-constructor initializer, so `ScreenshotConfiguration(quality: 500)` is born as quality `100` and `quality: 0` as `1`. The `toChannelArgs()` method flattens the object into the two channel keys the native side expects, using `format.name` so the enum's Dart identifier (`png`/`jpeg`) is exactly the wire string.

| Input | Serialized args |
|---|---|
| `ScreenshotConfiguration()` | `{'format': 'png', 'quality': 100}` |
| `ScreenshotConfiguration(format: jpeg, quality: 80)` | `{'format': 'jpeg', 'quality': 80}` |
| `ScreenshotConfiguration(quality: 500)` | `{'format': 'png', 'quality': 100}` |
| `ScreenshotConfiguration(quality: -3)` | `{'format': 'png', 'quality': 1}` |

The value object also carries value equality (`==`/`hashCode` over `format` and `quality`), which lets tests assert config passthrough by identity of value rather than reference. Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L96-L123), [screenshot_pdf_test.dart](packages/zuraffa_inappwebview/test/screenshot_pdf_test.dart#L104-L133)

## Service Facade: Lifecycle Gate and Passthrough

`WebviewService` exposes both operations with a single responsibility: enforce the lifecycle gate, then pass through unchanged. The gate is `_requireCreated`, which throws a typed `not_created` failure for any id that was never `createHeadless`-ed — this fires **before** any platform call. Crucially the gate is `created`, not `running`: capture is legal on a webview that was created but never `runHeadless`-ed, and what that yields (a blank page on some platforms) is platform-defined. A caller wanting the rendered document must run the webview first.

The service performs **no transformation** on the payload. Whatever the port returns — bytes or `null` — is returned verbatim, preserving the null-as-capture-failure contract. There is no untyped crash path here; the only throw is the typed `not_created` guard.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L81-L104), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L188-L196)

## Binary Payload Decoding in the Adapters

The three platform adapters (android, ios, macos) implement an **identical** decode path, differing only in their exception type. Each forwards the method name and args to the shared envelope, then runs the `data` key through `_decodeBytes`. This helper is the heart of binary payload handling: it keeps every rejection inside the typed taxonomy rather than leaking a raw `TypeError`.

```mermaid
flowchart TD
    Raw["result?['data'] (Object?)"] --> NullCheck{"null?"}
    NullCheck -->|yes| ReturnNull["return null\n(capture failure contract)"]
    NullCheck -->|no| ListCheck{"is List?"}
    ListCheck -->|no| Malformed1["throw malformed_response\n(non-list payload)"]
    ListCheck -->|yes| Loop["iterate elements"]
    Loop --> IntCheck{"each value is int?"}
    IntCheck -->|no| Malformed2["throw malformed_response\n(non-integer byte)"]
    IntCheck -->|yes| Bytes["accumulate into List<int>"]
    Bytes --> ReturnBytes["return bytes"]
```

Three rejection cases are folded into `malformed_response`: a non-list `data` (a base64 string, a half-implemented native shell returning a scalar), and a non-integer element (JSON `1.5`, a `null` in the list). Only a genuine `null` short-circuits to a `null` return — the deliberate capture-failure signal. The adapters also carry a **binary-first design note**: captures are MB-scale, so the native transport should encode `data` as a `Uint8List`/byte buffer, because a ~3 MB PNG carried JSON-style balloons into a ~10–20 MB list of boxed ints.

| Adapter | Exception type | Decode helper |
|---|---|---|
| Android | `AndroidWebviewException` | `_decodeBytes` |
| iOS | `IosWebviewException` | `_decodeBytes` |
| macOS | `MacosWebviewException` | `_decodeBytes` |

Sources: [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L85-L136), [ios_webview_port.dart](packages/zuraffa_inappwebview_ios/lib/src/ios_webview_port.dart#L110-L136), [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L104-L159)

## The Unwired Port: Fail-Fast Placeholder

When no platform adapter is registered, `UnwiredWebviewPort` stands in. Both capture ops route to `_unwired()`, which throws a typed `port_not_wired` failure **synchronously** at the call site. This is a deliberate asymmetry with the adapters (which surface `channel_not_wired` as a `Stream.error`); the placeholder fails fast in the `_requireCreated` style so a misconfigured app crashes at the call rather than silently returning null. For capture, this matters: an unwired port must never masquerade as a "capture failed" null.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L210), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L249-L257)

## Consuming Captures: The Agent Tool and Artifact Sink

The screenshot operation is surfaced to agents through the `webview.screenshot` MCP tool, which illustrates the last-mile binary problem: large byte payloads must stay off the JSON-RPC boundary. The tool resolves a session to a webview id, calls `service.takeScreenshot` with a default config, and branches on the result. A `null` return becomes a typed `capture_failed` tool error (never a crash). When a `ScreenshotArtifactSink` is configured, the host stores the bytes and the tool returns a resolvable **ref** plus a byte count — the body never crosses the wire. Without a sink, the tool falls back to returning the bytes base64-encoded in the `text` field, since `data` is not serialized on the wire.

```mermaid
flowchart TD
    Call["webview.screenshot(session)"] --> Resolve["_requireSession → webviewId"]
    Resolve --> Shot["service.takeScreenshot(id, default config)"]
    Shot --> Null{"bytes == null?"}
    Null -->|yes| Err["McpToolResult.error\ncapture_failed"]
    Null -->|no| Sink{"artifactSink set?"}
    Sink -->|yes| Ref["McpToolResult.artifact\n(sink stores bytes → ref)"]
    Sink -->|no| B64["McpToolResult.ok\n(base64 in text)"]
```

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L20-L27), [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L260-L296)

## Summary of Guarantees

The capture surface rests on four invariants, each verified by the offline test suite. First, a caller captures PNG bytes with one call (SC-1). Second, JPEG/quality configuration rides the same call via the clamped value object (SC-2). Third, all three adapters plus the unwired port honor one identical contract (SC-3). Fourth, capture failure is always a `null` return, never an untyped crash — the only throws are the typed `not_created`, `port_not_wired`, and `malformed_response` failures (SC-4). Rect capture and PDF configuration are deliberately deferred behind the same operations.

Sources: [spec.md](specs/003-screenshot-pdf-export/spec.md#L112-L123), [screenshot_pdf_test.dart](packages/zuraffa_inappwebview/test/screenshot_pdf_test.dart#L135-L200)

## Where to Go Next

Continue the capture-and-sessions arc with [Dialogue Dismissal for Clean Captures](15-dialogue-dismissal-for-clean-captures) for the preceding capture-cleanup step, then [Navigation Tracking, Deduplication, and URL Cycle Detection](17-navigation-tracking-deduplication-and-url-cycle-detection) for what happens to page state after a capture. For the transport that carries these byte payloads, see [Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping), and for the typed failure taxonomy referenced throughout, see [Typed Failure Model, Stable Error Codes, and Recoverability](14-typed-failure-model-stable-error-codes-and-recoverability). The agent-facing consumer is covered fully in [Agent Tool Suite: MCP Tools over Pool and Service](23-agent-tool-suite-mcp-tools-over-pool-and-service).