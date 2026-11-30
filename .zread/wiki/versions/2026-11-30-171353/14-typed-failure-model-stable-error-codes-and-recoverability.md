Every failure in the zuraffa headless webview stack is a **typed, code-carrying, recoverability-flagged** object rather than an ad-hoc string or a raw platform `TypeError`. This page documents the single failure contract shared by the core, the service, and all three platform adapters; the stable code vocabulary; how the shared channel envelope maps native and transport failures into that vocabulary; and how the `recoverable` flag lets callers distinguish a retryable condition from a terminal one. Understanding this model is the prerequisite for writing correct `catch` clauses, building agent tools that degrade gracefully, and reasoning about which errors a caller can safely retry.

Sources: [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L23)

## The Single Failure Contract

The entire stack revolves around one interface, `WebviewException`, defined in the core package. It carries exactly three fields — a stable `code`, a human-readable `message`, and a boolean `recoverable` — and is `const`-constructible so failures can be instantiated as compile-time constants. The doc comment enumerates the reserved code vocabulary and states the design intent explicitly: codes are **stable**, meaning callers may branch on them without fear of silent renaming.

The critical architectural decision is that the platform adapters do **not** invent their own exception hierarchy parallel to the core. Instead, each adapter defines a thin type (`AndroidWebviewException`, `IosWebviewException`, `MacosWebviewException`) that `implements WebviewException`. This means a native failure thrown deep inside an adapter stays catchable in two ways at once: as the adapter's concrete type (for adapter-aware code) and as a `WebviewException` carrying its `code` (for platform-agnostic core code). The core layer matches on the interface, so it surfaces the native code verbatim instead of flattening every platform failure into a single generic bucket.

Sources: [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L23), [android_webview_exception.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_exception.dart#L1-L25), [ios_webview_exception.dart](packages/zuraffa_inappwebview_ios/lib/src/ios_webview_exception.dart#L1-L25), [macos_webview_exception.dart](packages/zuraffa_inappwebview_macos/lib/src/macos_webview_exception.dart#L1-L25)

The following diagram shows how a single failure type fans out across the federated packages while remaining one contract. Read it as "one interface, three implementers, one shared envelope that produces them all":

```mermaid
graph TD
    I["WebviewException (interface)\ncode · message · recoverable"]
    A["AndroidWebviewException\nimplements WebviewException"]
    IOS["IosWebviewException\nimplements WebviewException"]
    M["MacosWebviewException\nimplements WebviewException"]
    E["PlatformWebviewEnvelope\n(shared channel envelope)"]
    CORE["Core throws\nWebviewException directly\n(uri, lifecycle, pool, vcr)"]

    I --> A
    I --> IOS
    I --> M
    E -->|onTyped factory| A
    E -->|onTyped factory| IOS
    E -->|onTyped factory| M
    CORE --> I
```

Sources: [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L5-L18), [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L10-L16)

## The Stable Code Vocabulary

Codes fall into three families by origin: **core lifecycle and validation** codes thrown directly by the service and value objects, **transport and decode** codes produced by the channel envelope, and **native taxonomy** codes mapped from the platform. The table below is the working vocabulary an intermediate developer needs; the `Recoverable` column is the contract that governs retry logic.

| Code | Origin | Recoverable | Meaning |
|------|--------|-------------|---------|
| `invalid_uri` | Core (`WebviewUri`) | No | Input string could not be parsed as a URI |
| `unsupported_scheme` | Core (`WebviewUri`) | No | Scheme is not http/https/about:blank |
| `not_created` | Core (`WebviewService`) | No | Operation on an id that was never created |
| `already_created` | Core (`WebviewService`) | No | `createHeadless` on an existing id |
| `already_running` | Core (`WebviewService`) | No | `runHeadless` on an already-running id |
| `port_not_wired` | Core (`UnwiredWebviewPort`) | No | No adapter registered for the platform |
| `channel_not_wired` | Adapter (register/channel) | No | No `ChannelInvoke`/`eventSource` injected |
| `pool_exhausted` | Core (`WebviewPool`) | Yes | Per-domain or global cap reached, none idle |
| `session_not_started` | Core (agent tools) | Yes | No webview bound to the session |
| `session_not_found` | Core (portable sessions) | Yes | Named portable session absent in store |
| `vcr_unmatched` | Core (VCR replay) | Yes | Strict replay, no cassette entry matches |
| `cassette_version` | Core (VCR) | No | Cassette format version unsupported |
| `timeout` | Envelope | Yes | Platform call exceeded the timeout window |
| `channel_error` | Envelope | No | Transport threw a non-typed failure |
| `malformed_response` | Envelope + adapters | No | Payload shape/typing was unusable |
| `user_cancelled` | Native taxonomy | Yes | Native-reported cancellation |
| `api_unavailable` | Native taxonomy | Yes | Required native API absent |
| `not_supported` | Native taxonomy | Yes | Operation unsupported on platform |

The `already_disposed` code appears in the interface's reserved vocabulary but is not currently thrown by any code path — treat it as reserved for forward compatibility rather than an active failure.

Sources: [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L4), [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L12-L40), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L26-L52), [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L98-L121), [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L80-L90), [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L129-L136), [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L86-L110)

## The Shared Channel Envelope and Error Mapping

All native calls funnel through one class, `PlatformWebviewEnvelope`, which lives in the shared platform package. The envelope is parameterized by four injected seams so the core never hard-codes an adapter type: a `ChannelInvoke` (the actual transport), a `PlatformExceptionFactory` called `onTyped` (builds the calling adapter's own exception), an optional `PlatformErrorMapper` (the adapter's native-code taxonomy hook), and an optional `TypedErrorPredicate` (recognizes the adapter's own typed exceptions so they pass through without double-wrapping). The envelope's `call` method converts every outcome into a typed failure through `onTyped`, so the produced exception is always the adapter's own type.

The mapping precedence inside `call` is precise and worth internalizing. A call that exceeds `timeout` throws a private sentinel that is caught and converted to a **recoverable** `timeout`. A transport that throws is re-thrown untouched if `isTypedError` recognizes it (no double wrap); otherwise it becomes a **non-recoverable** `channel_error`. A non-map success payload becomes **non-recoverable** `malformed_response`. A success map carrying an `error` sub-map is routed through `_typedError`, which first offers the code to `mapNativeError` and, if that returns null, falls back to `onTyped(code, message, recoverable: false)` — so unknown native codes are preserved verbatim and default to non-recoverable.

```mermaid
flowchart TD
    START["call(method, args)"] --> INVOKE["invoke via Future.sync + timeout"]
    INVOKE -->|elapsed| TO["recoverable timeout"]
    INVOKE -->|throws, isTypedError| PASS["rethrow untouched"]
    INVOKE -->|throws, other| CE["channel_error (non-recoverable)"]
    INVOKE -->|null| RET["return null"]
    INVOKE -->|non-map| MR["malformed_response"]
    INVOKE -->|map with error| MAP["mapNativeError?"]
    MAP -->|mapped| NATIVE["adapter typed error"]
    MAP -->|null| DEF["onTyped fallback (non-recoverable)"]
    INVOKE -->|map ok| OK["return decoded map"]
```

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L1-L107)

Each adapter supplies the taxonomy as pure data. The Android, iOS, and macOS channels are structurally identical: a `recoverableCodes` set containing `user_cancelled`, `api_unavailable`, `not_supported`, and `timeout`; an `onTyped` pointing at the adapter's exception constructor; a `mapNativeError` that marks a code recoverable only if it is in that set; and an `isTypedError` predicate matching the adapter's own type. This keeps the recoverability policy for native codes consistent across platforms while the envelope machinery stays written once.

Sources: [android_webview_channel.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_channel.dart#L8-L46), [ios_webview_channel.dart](packages/zuraffa_inappwebview_ios/lib/src/ios_webview_channel.dart#L8-L46)

## Recoverability as a First-Class Signal

The `recoverable` flag is not decorative — it encodes whether a caller can meaningfully retry or must treat the condition as terminal. **Recoverable** codes (`timeout`, `pool_exhausted`, `session_not_started`, `session_not_found`, `vcr_unmatched`, and the native `user_cancelled`/`api_unavailable`/`not_supported`) describe transient or state-dependent conditions: a slot may free up, a session may be started, a different call may succeed. **Non-recoverable** codes describe programmer errors or malformed contracts — an invalid URI, a lifecycle misuse, an unwired port, a decode failure — where retrying the identical call will fail identically.

The two throw sites in `WebviewPool` illustrate the recoverable case cleanly: both the per-domain cap and the global cap raise `pool_exhausted` with `recoverable: true`, because releasing a session genuinely resolves the condition. Contrast this with `WebviewService._requireCreated`, which raises `not_created` with `recoverable: false` because no amount of retrying creates the missing webview.

Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L98-L121), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L188-L196)

## Failure Handling at the Boundaries

Two boundaries deserve special attention because they deliberately reshape failures rather than propagate them. The **agent tool suite** never throws across the MCP boundary: its `_guard` wrapper catches everything and routes it through `_degrade`, which converts a `WebviewException` into an `McpToolResult.error` prefixed `webview.<code>` with the code attached as structured `data`, and any non-typed error into a generic `webview.tool_failed`. This is where the stable code vocabulary pays off for machine consumers — an agent reads `data.code` to decide its next move.

The **network capture manager** faces the opposite problem: adapter streams are specified to carry typed errors (`channel_not_wired`, `malformed_response`), and an unhandled stream error becomes an unhandled async error. Its `attach` therefore installs an `onError` handler that stores the last error per id, readable via `error(id)`, so a typed stream failure is captured rather than crashing the zone. Meanwhile, the **dialogue dismissal** path is best-effort by contract and swallows *everything* — including non-`Exception` `Error`s from adapter decode paths — so a dismissal failure never breaks the caller's capture flow.

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L59-L75), [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L196-L213), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L122-L145)

## Where to Go Next

Having absorbed the failure model, continue with the pages that build directly on these typed contracts. For the transport seam that produces `timeout`, `channel_error`, and `malformed_response`, read [Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping). For how the recoverable `port_not_wired` placeholder is registered, see [Wiring a Platform Adapter and the Unwired-Port Fallback](4-wiring-a-platform-adapter-and-the-unwired-port-fallback). To see the `pool_exhausted` and `session_not_started` codes in their full operational context, read [Webview Pool: Session Affinity, Caps, TTL, and Serialized Acquire](19-webview-pool-session-affinity-caps-ttl-and-serialized-acquire) and [Agent Tool Suite: MCP Tools over Pool and Service](23-agent-tool-suite-mcp-tools-over-pool-and-service). Finally, for how these typed failures are exercised offline with fakes, see [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes).