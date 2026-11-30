Network capture turns an unknown site's own XHR/fetch traffic into a typed, bounded, secret-free intelligence artifact. This page documents the Dart-side product of spec 005 as it exists on this tree: the two port operations that ride the spec-004 event seam, the `NetworkCaptureManager` that applies **source-level redaction** and **capture budgets** at ingestion, and the error-containment contract that keeps a hostile page or a misbehaving channel from taking down the process. The native JS injector and platform event push are explicitly *not* part of this tree — everything described here is verifiable in Dart, with the platform side pinned by contract tests only.

Sources: [spec.md](specs/005-network-capture/spec.md#L1-L20), [plan.md](specs/005-network-capture/plan.md#L1-L30)

## The Seam: Two Call Operations and One Event Stream

Capture is not a new subsystem; it is a widening of the existing port by exactly two members, so the hexagonal boundary and the injected-channel envelope are reused verbatim. `setCaptureEnabled` is a *call* op (request/response, filter args folded into the same map), and `captureEvents` is an *event* op returning a `Stream<WebviewCaptureEntry>` that the adapter derives from the injected event source. Because both live on `WebviewPort`, the service layer, the unwired fallback, and all four test fakes had to be widened mechanically — the churn is the cost of keeping the boundary honest.

```mermaid
flowchart LR
    A["Caller<br/>service.setCaptureEnabled<br/>service.captureEvents"] --> B["WebviewService<br/>_requireCreated guard"]
    B --> C["WebviewPort<br/>(hexagonal boundary)"]
    C --> D["AndroidWebviewPort<br/>IosWebviewPort<br/>MacosWebviewPort"]
    D -->|"call: setCaptureEnabled<br/>{id, enabled, ...filter}"| E["Injected channel"]
    E --> F["Platform<br/>(native milestone)"]
    F -->|"event: captureEvents<br/>{id, url, method, ...}"| E
    E --> D
    D -->|"Stream&lt;WebviewCaptureEntry&gt;<br/>id-filtered, typed errors"| B
    B --> A
```

The channel contract is identical across all three adapters, which is the point of pinning it three times: the call ships `id`, `enabled`, and the filter's serialized args spread into the same map; the event payload is the entry shape plus an `id` used for attribution. A non-map payload carries no `id` and therefore cannot be attributed, so it is the typed `malformed_response`; a missing event source is the typed `channel_not_wired` returned as `Stream.error` rather than thrown.

| Piece | Kind | Channel shape / role |
|---|---|---|
| `WebviewCaptureEntry` | value object | `{url, method, requestHeaders, requestBody?, status?, responseHeaders, responseBody?, at}` |
| `WebviewCaptureFilter` | value object | `{urlPattern?, maxBodyBytes?}` → spread into the enable call |
| `CaptureBudget` | Dart-side policy | `{maxEntries = 500, maxBodyBytes = 50 KiB}` — never crosses the channel |
| `CaptureSecretRedactor` | pure functions | header-key + query-param key → `<redacted>` |
| `NetworkCaptureManager` | Dart-side buffer | attach/detach/ingest/entries/clear + `error(id)` |

Sources: [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L64-L74), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L213-L259), [ios_webview_port.dart](packages/zuraffa_inappwebview_ios/lib/src/ios_webview_port.dart#L213-L240), [zuraffa_inappwebview.dart](packages/zuraffa_inappwebview/lib/zuraffa_inappwebview.dart#L16-L23)

## Codec Precision: What `fromChannelArgs` Actually Decodes

The codec is deliberately forgiving: `url` falls back to the empty string, `method` to `GET`, header maps to empty maps, and `status`/bodies stay nullable. One consequence deserves emphasis for advanced callers — **`at` is not decoded from the payload**. `fromChannelArgs` never reads an `at` key, so the constructor's `at ?? DateTime.now()` fires at *decode* time on the Dart side, not at platform interception time. Any latency or ordering analysis built on `at` is therefore measuring the Dart event loop's receipt time, and the field is best treated as an ingestion-local timestamp.

The filter is a separate, smaller value object with two independent jobs: `toChannelArgs()` serializes only the non-null fields (so the platform can pre-filter), while `matches(entry)` is a case-insensitive URL substring test that lives entirely in Dart. Note the asymmetry that trips people up: **`NetworkCaptureManager` never consults a filter**. It has no filter field, and `ingest` applies redaction and budgets only. `urlPattern` reduces volume at the platform if the platform honors it; `matches` is an opt-in helper the caller must apply itself.

Sources: [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L8-L63), [network_capture_test.dart](packages/zuraffa_inappwebview/test/network_capture_test.dart#L24-L55)

## The Ingestion Pipeline: Redact, Truncate, Append, Evict

Every entry — whether pushed by an attached stream or handed to `ingest` directly — passes through one funnel. This is the architectural payoff of the design: redaction and budgeting are *ingestion-time* invariants, so no consumer (agent tool, cassette recorder, future distillation) can observe an unredacted or unbounded entry, and the manager works with no webview at all.

```mermaid
flowchart TD
    S["attach(id, events)"] --> L["events.listen(ingest, onError: store)"]
    I["ingest(id, entry)"] --> R{"redactAuth?"}
    R -- "yes (default)" --> RD["CaptureSecretRedactor.redact<br/>headers + url query"]
    R -- "no" --> K
    RD --> K{"requestBody length<br/>> maxBodyBytes?"}
    K -- yes --> T1["_truncate (surrogate-safe)"]
    K -- no --> B1
    T1 --> B2{"responseBody length<br/>> maxBodyBytes?"}
    B1 --> B2
    B2 -- yes --> T2["_truncate"]
    B2 -- no --> APP
    T2 --> APP["buffer.add(entry)"]
    APP --> EV{"length > maxEntries?"}
    EV -- yes --> RM["removeRange(0, len - maxEntries)<br/>latest win"]
    EV -- no --> DONE["entries(id)"]
    RM --> DONE
```

Ordering is load-bearing: redaction runs *before* truncation, so a secret can never be partially revealed by a body cut, and truncation runs before the append so the retained buffer is already bounded. Eviction is `removeRange(0, length - maxEntries)` — a prefix drop that keeps the **latest** entries, which is the correct policy for a scraper that cares about the most recent API surface rather than the first page-load chatter.

Sources: [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L179-L266), [network_capture_test.dart](packages/zuraffa_inappwebview/test/network_capture_test.dart#L117-L136)

## Source-Level Redaction: Key Sets, Raw Rebuild, and the Body Gap

Redaction is a pure function over the entry, applied at ingestion and on by default (`redactAuth: true`), with `redactAuth: false` as the escape hatch for trusted contexts. Header matching is case-insensitive against a fixed key set and preserves the original key casing; the value is replaced wholesale by the marker `kRedactionMarker` = `<redacted>`. Non-secret headers survive verbatim, which the tests assert explicitly so that a future "redact everything" mutation cannot pass silently.

| Carrier | Keys (case-insensitive) | Result |
|---|---|---|
| Request/response headers | `authorization`, `proxy-authorization`, `cookie`, `set-cookie`, `x-api-key`, `x-csrf-token`, `x-auth-token`, `x-amz-security-token` | value → `<redacted>`, key preserved |
| URL query params | `api_key`, `apikey`, `password`, `passwd`, `secret`, `token`, `access_token`, `refresh_token`, `client_secret`, `key`, `signature`, `sig`, `hmac`, `session_id`, `auth` | `rawKey=<redacted>`, other params untouched |
| Bodies | — | **not redacted**; only truncated by budget |

The URL redactor is the most subtle code in the module, and the comments record why. `Uri.replace(queryParameters:)` percent-encodes the marker, so the query is rebuilt as a **raw string**: split on `&`, split each part at the first `=`, decode the key *only for comparison*, and re-emit the original raw key with the marker appended. Keys that are not valid percent-encoding (`?100%=x`, `%FF`, a literal non-ASCII key) are matched verbatim because `Uri.decodeQueryComponent` throws on them — and a throw inside a stream listener would surface as an unhandled async error rather than anything a caller can catch. The two `catch` clauses (`FormatException`, `ArgumentError`) are the containment for exactly that.

The honest limitation: bodies pass through verbatim. Form-body parameter redaction is recorded as a deferred gap in the TDD verification, with the seam (`CaptureSecretRedactor` is public and const-constructible) left open for extension.

Sources: [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L81-L177), [network_capture_test.dart](packages/zuraffa_inappwebview/test/network_capture_test.dart#L138-L205), [verification.md](specs/005-network-capture/tdd/verification.md#L40-L46)

## Budgets: Clamping, Keep-Latest Eviction, and Surrogate-Safe Truncation

`CaptureBudget` is a const value object whose constructor clamps both fields to zero, so a negative configuration degrades to "retain nothing / truncate to empty" instead of reaching the ingest listener as a `RangeError`. Defaults are 500 entries and 50 KiB per body. The byte cap is named `maxBodyBytes` but is measured in **UTF-16 code units**, and `_truncate` walks back one unit when the cut lands on a high surrogate (`0xD800`–`0xDBFF`) so a lone surrogate is never left behind.

| Configuration | Behavior (verified) |
|---|---|
| `maxEntries: 2`, 3 ingested | entries 2 and 3 retained; entry 1 dropped |
| `maxBodyBytes: 10`, 100-char body | stored body is exactly 10 units |
| `maxEntries: -1` / `maxBodyBytes: -5` | clamped to `0`; no `RangeError` |
| `maxBodyBytes: 0` | every body stored as `''` |
| body `😀😀`, cap 1 / 2 / 3 | `''` / `😀` / `😀` — never half a pair |
| `entries(id)` | unmodifiable list in ingestion order |
| `clear(id)` | drops the buffer, keeps the subscription |

Because the budget is applied per webview id and the buffer is a plain `Map<String, List<…>>`, memory is bounded by `maxEntries × maxBodyBytes` per id — the property that makes the feature mission-safe against retailer pages emitting hundreds of megabytes. Per-domain keying is a recorded follow-up, not a current capability.

Sources: [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L65-L79), [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L228-L266), [network_capture_test.dart](packages/zuraffa_inappwebview/test/network_capture_test.dart#L175-L229)

## Stream Error Handling: Containment at Both Ends

Two independent error surfaces exist, and conflating them is the usual source of confusion. **Adapter-side** errors are *typed and recoverable-by-code*: `channel_not_wired` when no event source was injected (returned as `Stream.error`, non-recoverable), and `malformed_response` when a payload is not a map. The id filter is applied **before** decoding, so a payload bound for another webview can never error this subscription — even one whose `url` is an `int` that would fail `Map<String, Object?>.from` decoding. **Manager-side**, `attach` installs an `onError` handler that stores the last error per id; without it, a typed stream error would become an unhandled async error in the caller's zone.

| Failure | Where it surfaces | Code | Recoverable |
|---|---|---|---|
| Unknown webview id, `setCaptureEnabled` | synchronous throw from service | `not_created` | false |
| Unknown webview id, `captureEvents` | synchronous throw from service | `not_created` | false |
| No adapter registered | synchronous throw from `UnwiredWebviewPort` | `port_not_wired` | false |
| No injected event source | stream error on subscribe | `channel_not_wired` | false |
| Non-map event payload | stream error mid-stream | `malformed_response` | false |
| Any stream error under `attach` | captured, readable via `error(id)` | as raised | — |

Lifecycle semantics are precise: `attach` cancels any previous subscription for the id and clears that id's stored error (so a re-attach starts clean); `detach` cancels but **keeps** the buffered entries; `dispose` cancels every subscription; `error(id)` returns the last observed error or `null`. Note one deviation from the spec's US1-3 phrasing ("`captureEvents` reports on the stream, never as a synchronous throw"): the implementation's `_requireCreated` is a plain synchronous `void` method, so `captureEvents` throws synchronously for an unknown id — and the test codifies that with `throwsA` around a non-async call. The unwired path likewise throws synchronously because `UnwiredWebviewPort._unwired()` returns `Never`.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L154-L196), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L210), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L275-L285), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L226-L259), [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L196-L226)

## Verification Posture

The feature was built test-first (RED compile failures recorded in the cycle log, then 108/108 repo-wide green) and the verification document maps every acceptance scenario to a named case. The mutants reasoned about are the interesting part: disabling the redaction default, evicting the earliest instead of the latest, dropping truncation, removing the adapter id filter, and redacting all headers are each killed by a specific assertion — including the "redact all headers" mutant, killed by the surviving `Accept: json`.

| Spec scenario | Covering cases |
|---|---|
| US1 codec + filter args + guards | C1a, C1b, C2a, C2b, C7a/b/c |
| US2 ordered buffer, budgets, clamping | C3a, C3b, C5a, C5b, C5c |
| US3 header/url redaction, opt-out, malformed keys | C4a, C4b, C4c + widened-carrier case |
| US4 adapter contract ×3 | C7a/b/c per adapter (decode+id filter, foreign-id isolation, malformed, not wired) |

Sources: [verification.md](specs/005-network-capture/tdd/verification.md#L1-L38), [cycle-log.md](specs/005-network-capture/tdd/cycle-log.md#L1-L40), [tasks.md](specs/005-network-capture/tasks.md#L1-L18)

## Boundaries and Deliberately Deferred Surface

A repository-wide search for `setCaptureEnabled`/`captureEvents` in Kotlin, Java, and Swift returns nothing: **no native implementation exists on this tree**. The adapters pin the contract and the tests script the channel, but interception itself — the JS injector plus the native event push — is the native milestone named in the spec's assumptions. Until then, `NetworkCaptureManager.ingest` is the fully functional entry point, which is why the manager was designed to work with no webview whatsoever. Also deferred behind the same seams: distillation (Sightings), streaming early-return, salvage flush, per-domain budget keying, and form-body param redaction. Capture output already has one live consumer — the VCR recorder re-redacts defensively and freezes pending captures onto a cassette entry at each completed main-frame navigation — which is the intended downstream contract.

Sources: [spec.md](specs/005-network-capture/spec.md#L84-L92), [plan.md](specs/005-network-capture/plan.md#L1-L30), [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L146-L191)

## Where to Go Next

Having read this page, the natural continuations are the consumer that reuses the same redactor for offline artifacts in [VCR Cassettes: Deterministic Offline Record and Replay](21-vcr-cassettes-deterministic-offline-record-and-replay), the upstream event seam this feature rides in [Navigation Tracking, Deduplication, and URL Cycle Detection](17-navigation-tracking-deduplication-and-url-cycle-detection), the failure taxonomy behind `not_created`/`port_not_wired` in [Typed Failure Model, Stable Error Codes, and Recoverability](14-typed-failure-model-stable-error-codes-and-recoverability), the residual privacy limits of plaintext capture output in [Security and Privacy Boundaries: Plaintext Sessions, Cassettes, Redaction Limits](27-security-and-privacy-boundaries-plaintext-sessions-cassettes-redaction-limits), and the fake-port harness that makes these cases runnable offline in [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes).