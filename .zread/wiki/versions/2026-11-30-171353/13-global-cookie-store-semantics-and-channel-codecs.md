Cookies in this headless-webview stack occupy a deliberately unusual position: they are the one piece of webview state that is **global rather than instance-scoped**. Every other operation in the port is keyed by a webview `id`, but the four cookie operations bypass that scoping entirely and address a single shared store. This page explains that design decision, the `WebviewCookie` value object that crosses the boundary, and the two-layer codec that serializes cookies onto the platform channel and decodes them back with strict, typed failure semantics.

## The Global Store: Cookies Ignore the Instance Registry

The `WebviewService` maintains a registry of created and running webview ids, and nearly every method calls `_requireCreated(id)` before touching the port. The cookie methods are the explicit exception. A single comment marks the boundary — *"Cookies are global (shared store), no id scoping"* — and the four methods delegate straight to the port without consulting the registry or the id sets. This means a cookie set through one webview id is visible to `getCookies` regardless of which id (or whether any id) is in play, mirroring how the underlying native platforms expose a process-wide cookie manager rather than per-instance storage.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L170-L186)

The port contract documents this same fact from the interface side. `setCookie` stores into "the webview's shared cookie store," `deleteAllCookies` clears "every cookie in the webview's shared cookie store," and only `getCookies` and `deleteCookie` take a `url` — because a URL is what scopes a real cookie, not a webview instance. The absence of an `id` parameter on all four signatures is the load-bearing design choice.

Sources: [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L81-L96)

The following diagram shows how a cookie operation flows through the layers without ever touching the instance registry, in contrast to id-scoped operations that must pass the registry gate first.

```mermaid
flowchart TD
    U["Caller: service.setCookie / getCookies"] --> S["WebviewService"]
    S -. "id-scoped ops call _requireCreated(id)" .-> R["Instance Registry (_created / _running)"]
    S -->|"cookie ops: NO id gate"| P["WebviewPort"]
    P --> C["Platform Channel Codec"]
    C --> N["Native shared cookie store"]
```

## The WebviewCookie Value Object

`WebviewCookie` is an immutable value object carrying exactly the fields a platform cookie needs: `name`, `value`, an optional `domain`, a `path` defaulting to `/`, an optional `expiresAt`, and a `secure` flag defaulting to `false`. The constructor is `const`, and the only mutation path is `copyWith`, which — notably — permits overriding just `value` and `expiresAt` while preserving `name`, `domain`, `path`, and `secure`. That narrow copy surface reflects the common real-world flow of refreshing a session cookie's value and expiry without reconstructing its identity.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L125-L151)

The equality contract is the subtle part. Two cookies are equal when they share `name`, `domain`, and `path` — the triple that uniquely identifies a cookie in the browser cookie model. `value`, `expiresAt`, and `secure` are deliberately excluded from `==` and `hashCode`. This means a set or list membership check treats a cookie as "the same cookie" even after its value has been rotated, which is precisely what a shared store keyed by identity requires.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L175-L184)

| Field | Type | Default | Part of identity (`==`)? | Purpose |
|-------|------|---------|--------------------------|---------|
| `name` | `String` | required | Yes | Cookie key |
| `value` | `String` | required | No | Rotatable payload |
| `domain` | `String?` | `null` | Yes | Scope |
| `path` | `String` | `/` | Yes | Scope |
| `expiresAt` | `DateTime?` | `null` | No | Session vs persistent |
| `secure` | `bool` | `false` | No | Transport constraint |

## The Two-Layer Channel Codec

Cookie serialization is a two-layer affair. The **value-object layer** lives on `WebviewCookie` itself as `toChannelArgs` / `fromChannelArgs`, and the **transport layer** is the platform adapter that wraps those primitives into channel method calls and decodes list responses. Keeping the field-level mapping on the value object means all three platform adapters (Android, iOS, macOS) share byte-identical cookie encoding — the adapters differ only in their error taxonomy, not in how a cookie is shaped on the wire.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L153-L173)

### Encoding: toChannelArgs

`toChannelArgs` emits a `Map<String, Object?>` with a fixed shape. `name`, `value`, `path`, and `secure` are always present; `domain` is included only when non-null; and `expiresAt` is flattened to `expiresAtMs` as `millisecondsSinceEpoch` — an `int` rather than an ISO string, avoiding any timezone or format ambiguity across the channel boundary. The conditional inclusion of `domain` and `expiresAtMs` keeps the payload minimal for the common session-cookie case.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L153-L161)

### Decoding: fromChannelArgs

`fromChannelArgs` is the inverse and is written defensively. It requires `name` (a hard `as String` cast that throws if absent), defaults `value` to `''` and `path` to `'/'` when missing, and reconstructs `expiresAt` only when `expiresAtMs` is actually an `int` — otherwise leaving it `null`. `secure` defaults to `false`. This tolerance for missing optional keys is what lets the transport layer treat a malformed entry (for example, one missing `name`) as a catchable decode failure rather than a silent default.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L163-L173)

The round-trip is verified directly by the type test W11, which builds a cookie with an expiry, passes it through `toChannelArgs` and back through `fromChannelArgs`, and asserts every field — including the reconstructed `DateTime` — survives intact.

Sources: [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L245-L264)

## Transport-Layer Decoding and Typed Failure

The platform adapters turn the value-object codec into channel operations. `setCookie` sends `cookie.toChannelArgs()` under the `setCookie` method; `deleteCookie` sends `url`, `name`, optional `domain`, and `path`, then reads back a `deleted` boolean; `deleteAllCookies` sends an empty payload. The most defensive path is `getCookies`, which reads `result?['cookies']`, returns an empty list when the key is absent, and otherwise validates the payload structure step by step.

Sources: [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L262-L322)

`getCookies` enforces three checks, each producing a **non-recoverable** `malformed_response` failure: the `cookies` value must be a `List`, each entry must be a `Map`, and each entry must decode via `fromChannelArgs` without throwing. A missing `cookies` key is the only tolerated case (empty list); everything else is a hard, typed contract violation. The iOS and macOS ports contain the identical logic, confirming the codec is shared across all Darwin and Android targets.

Sources: [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L268-L301)

```mermaid
flowchart TD
    R["result['cookies']"] -->|absent| E["return empty list"]
    R -->|present| L{"is List?"}
    L -->|no| X1["malformed_response (non-recoverable)"]
    L -->|yes| I{"each entry is Map?"}
    I -->|no| X2["malformed_response (non-recoverable)"]
    I -->|yes| D{"fromChannelArgs decodes?"}
    D -->|throws| X3["malformed_response (non-recoverable)"]
    D -->|ok| OK["List<WebviewCookie>"]
```

Beneath the adapter sits the shared `PlatformWebviewEnvelope`, which owns transport-level concerns. It applies the timeout (default 30s) and maps a timeout to a **recoverable** `timeout` failure, wraps thrown transport errors as non-recoverable `channel_error`, rejects a non-map top-level payload as `malformed_response`, and surfaces any native `error` map as a typed exception via the adapter's taxonomy hook. Cookie decoding therefore has two distinct failure surfaces: structural violations caught inside the adapter, and transport/timeout/native errors caught by the envelope before the adapter ever sees a payload.

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L58-L106)

The adapter tests confirm both surfaces. WA5 feeds a well-formed `cookies` list and asserts the decoded fields, while the malformed-entry test feeds `['oops']` (a non-map entry) and `[{'value': 'x'}]` (a map missing `name`) and asserts both raise `malformed_response`. The service-level W8 test confirms the global-store semantics end to end: set, get, delete-by-name, and clear all succeed with no id scoping.

Sources: [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L66-L86)

Sources: [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L427-L464)

Sources: [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L201-L211)

## Wiring: UseCase and Module Registration

At the application layer, only `SetCookieUseCase` is exposed as a discrete use case, wrapping `service.setCookie` behind a `SetCookieParams` value object. The read and delete operations are reached directly through the service facade rather than dedicated use cases, reflecting that the ecosystem's primary cookie need is *seeding* a session before navigation. `registerWebview` registers `SetCookieUseCase` as a factory, guarded by the same "never override an existing registration" check applied to every other webview dependency.

Sources: [webview_usecases.dart](packages/zuraffa_inappwebview/lib/src/webview_usecases.dart#L57-L73)

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L31-L33)

## Where to Go Next

To understand the transport machinery that the cookie codec rides on — timeouts, payload decoding, and error mapping in full — read [Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping). For the full shape of the `WebviewCookie` value object alongside validated URIs and settings, see [Typed Value Objects: Validated URIs, Settings, Cookies](11-typed-value-objects-validated-uris-settings-cookies). To see how the `malformed_response` and `channel_error` codes fit the broader recoverability taxonomy, continue to [Typed Failure Model, Stable Error Codes, and Recoverability](14-typed-failure-model-stable-error-codes-and-recoverability).