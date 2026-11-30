VCR is the regression-testing seam of the Zuraffa headless webview: it records one live session — navigations, served HTML, cookie snapshots, and capture events — into a **versioned, JSON-portable cassette**, then replays that cassette with **zero network** by rendering the recorded HTML through a new `loadHtml` port operation. The feature (spec 008, ported from `zikzak_inappwebview` issue #238 `CassetteEngine`) exists so agent-driven scraping missions become deterministic CI artifacts: record real traffic once, replay it forever without live network or real webviews. This page is scoped to the cassette model, the recorder/replayer pair, the `loadHtml` port widening, defensive redaction, and the typed failure surface — the surrounding capture and navigation machinery is covered on its own pages.

Sources: [spec.md](specs/008-vcr-record-replay/spec.md#L1-L16), [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L1-L3)

## The Cassette Data Model
The cassette is a two-level structure. A **CassetteEntry** freezes a single completed main-frame navigation as `{url, html, cookies, captures}`, and a **Cassette** wraps an ordered list of entries behind a declared `formatVersion` (currently `1`, exposed as `currentFormatVersion`). Both types round-trip through JSON: cookies encode via the shared `WebviewCookie` channel codec, and captures encode through a dedicated `_captureToJson` that persists `url`, `method`, `requestHeaders`, optional `requestBody`, optional `status`, `responseHeaders`, and optional `responseBody` — notably **not** the capture's `at` timestamp, so replay timing is not preserved.

The decoder is deliberately defensive rather than permissive. `Cassette.fromJson` **checks** the version instead of copying it through: a future `v2` payload fails as the typed `cassette_version` error, and a foreign shape (for example entries that are integers) fails as `malformed_response` rather than escaping as an untyped `TypeError`. This keeps a cassette from being silently replayed under the wrong rules.

| Type | Fields | JSON behavior |
|---|---|---|
| `CassetteEntry` | `url`, `html`, `cookies[]`, `captures[]` | `toJson` / `fromJson`; cookies via channel codec, captures via `_captureToJson` |
| `Cassette` | `formatVersion=1`, `entries[]` | `toJson` / `fromJson`; version-checked decode |

Sources: [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L13-L59), [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L61-L112)

## Recording a Live Session
`VcrRecorder` watches two streams off a running webview and freezes an entry per completed main-frame navigation. You construct it with the `service` and `webviewId`, then call `record({navigationEvents, captureEvents})` to attach listeners. Capture events are buffered immediately (and **defensively re-redacted**); navigation events are the trigger to snapshot state.

The critical ordering guarantee lives in `ingestNavigation`: it ignores anything that is not `completed` **and** main-frame, then `await`s two service round-trips — `service.getHtml` and `service.getCookies` — before freezing the entry and clearing the pending-capture buffer. Because those awaits overlap and redirect chains emit several `completed` events in quick succession, ingestions are **serialized on an internal `_ingestChain`**, and `stop()` drains that chain before returning the cassette. This is what makes captures attach to the navigation they *preceded*, not the next one.

```mermaid
flowchart TD
    A[record: attach listeners] --> B{event arrives}
    B -->|captureEvents| C[ingestCapture]
    C --> D[_redactor.redact]
    D --> E[_pendingCaptures buffer]
    B -->|navigationEvents| F[enqueue on _ingestChain]
    F --> G{completed AND mainFrame?}
    G -->|no| B
    G -->|yes| H[await service.getHtml]
    H --> I[await service.getCookies]
    I --> J[freeze CassetteEntry]
    J --> K[clear _pendingCaptures]
    K --> B
    E -.-> J
```

Errors never propagate to the caller. Both stream listeners route `onError` into an internal `_errors` list, and `_ingestSafely` wraps ingestion in a try/catch — so a disposed webview or a channel hiccup mid-recording is **captured** (visible via the `errors` getter) instead of taking down the recording or the process. One recorder records one session; construct a fresh recorder per recording rather than reusing one after `stop()`.

Sources: [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L114-L203), [vcr_record_replay_test.dart](packages/zuraffa_inappwebview/test/vcr_record_replay_test.dart#L16-L61)

## Replaying Deterministically, Offline
`VcrReplayer` serves a cassette without ever touching the network. `loadUrl(url)` first resolves the best-matching entry, then renders its HTML through `service.loadHtml(id, html, baseUrl: entry.url)` and **synthesizes** the entry's captures onto a broadcast `captureEvents` stream — in order — so a downstream `NetworkCaptureManager` (or any capture/distillation consumer) runs unmodified against replayed traffic.

Matching is a two-tier discipline implemented in `_bestMatch`. An **exact** url match wins immediately. Otherwise the replayer scans for entries on the **same origin** (equal scheme and host) whose path is a prefix of the requested path, and picks the **longest** such path — a query-insensitive, origin-scoped best match. A request for an unrecorded path on a recorded origin does not fall through to the network; it simply finds no entry.

```mermaid
flowchart TD
    A[loadUrl url] --> B[_bestMatch]
    B --> C{exact url match?}
    C -->|yes| F[entry]
    C -->|no| D[same scheme+host AND path prefix]
    D --> E{longest path wins}
    E --> F
    C -->|no candidate| G{strict?}
    E -->|no candidate| G
    G -->|true| H[throw vcr_unmatched]
    G -->|false| I[return null - soft no-op]
    F --> J[service.loadHtml html + baseUrl]
    J --> K[emit captures in order on captureEvents]
```

The `strict` flag (default `true`) governs unmatched discipline. In strict mode an unknown url throws the typed **`vcr_unmatched`** failure naming the url (marked `recoverable: true`); with `strict: false` — intended for CI flake triage — the load is a soft no-op returning null without serving. The replayer owns a broadcast controller that `dispose()` closes, ending the `captureEvents` stream.

Sources: [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L205-L277), [vcr_record_replay_test.dart](packages/zuraffa_inappwebview/test/vcr_record_replay_test.dart#L209-L297)

## The loadHtml Port Widening
Replay needs a native seam to render stored HTML with no network, so spec 008 widens `WebviewPort` with one operation: `loadHtml({id, html, baseUrl})`, riding a channel method also named `loadHtml`. The widening follows the same envelope discipline as `loadUrl` at every layer, which is why the change was mechanical across the federation.

| Layer | Behavior |
|---|---|
| `WebviewPort` (abstract) | Declares `loadHtml({id, html, baseUrl})`; channel `loadHtml` with id + html + baseUrl |
| `WebviewService` | `_requireCreated(id)` guard, then `port.loadHtml(...)` passthrough |
| `UnwiredWebviewPort` | `_unwired()` throws `port_not_wired` **synchronously** (fail-fast at call site) |
| Adapters ×3 (android/ios/macos) | Identical `channel.call('loadHtml', {id, html, if baseUrl != null})` |

The unwired placeholder documents a deliberate asymmetry: the adapters surface `channel_not_wired` as a `Stream.error`, but the service placeholder throws synchronously in the `_requireCreated` style, so an unwired port fails fast at the call site instead of on `listen`. The three adapters are byte-identical apart from platform naming, and each pins the contract with a `V7` adapter test asserting the method name and all three args ride the envelope verbatim.

Sources: [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L26-L32), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L106-L114), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L259-L269), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L200-L211), [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L377-L386)

## Defensive Redaction at Record Time
Recorded captures are re-redacted on the way into the cassette using the spec 005 `CaptureSecretRedactor`, so a cassette never carries auth-shaped secrets in its capture entries even if the upstream capture path was configured not to redact. The redactor rewrites the URL query string (preserving structure and non-secret params) and redacts header values whose keys match a fixed set, substituting the `<redacted>` marker.

| Redacted header keys | Redacted query-param keys |
|---|---|
| `authorization`, `proxy-authorization`, `cookie`, `set-cookie`, `x-api-key`, `x-csrf-token`, `x-auth-token`, `x-amz-security-token` | `api_key`, `apikey`, `password`, `passwd`, `secret`, `token`, `access_token`, `refresh_token`, `client_secret`, `key`, `signature`, `sig`, `hmac`, `session_id`, `auth` |

Redaction is applied to **captures only**. Cookie snapshots are recorded verbatim and are **not** redacted — a boundary detailed under Security below and cross-referenced from the security page.

Sources: [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L171-L173), [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L84-L166), [vcr_record_replay_test.dart](packages/zuraffa_inappwebview/test/vcr_record_replay_test.dart#L121-L142)

## Failure Taxonomy
VCR contributes three stable, typed failure codes to the port's taxonomy, all surfaced as `WebviewException` with an explicit `recoverable` flag. This keeps cassette misuse catchable and distinguishable from generic decode errors.

| Code | Raised by | Recoverable | Meaning |
|---|---|---|---|
| `cassette_version` | `Cassette.fromJson` | `false` | Format version is not the one this build reads |
| `malformed_response` | `Cassette.fromJson` | `false` | Payload shape could not be decoded (not a bare `TypeError`) |
| `vcr_unmatched` | `VcrReplayer.loadUrl` (strict) | `true` | No cassette entry matches the requested url; message names the url |
| `port_not_wired` | `UnwiredWebviewPort.loadHtml` | `false` | No platform adapter registered (shared with the rest of the port) |

Sources: [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L86-L111), [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L234-L242), [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L23)

## Security and Deferred Surface
A cassette is **plaintext**: cookie values, `localStorage`, and captured bodies are stored exactly as recorded. Captures have auth-shaped secrets redacted, but cookies do not, and replay restores served HTML and capture events only — cookie snapshots are recorded and JSON-round-tripped but **never written back** during replay, so "deterministic replay" deliberately does not extend to cookie state. Treat a cassette as sensitive and persist it somewhere appropriately protected; the full boundary analysis lives on the security page.

Three capabilities are intentionally deferred behind the versioned format: a **gzip container**, **request-normalization matching** (matching is path-prefix based today), and **per-mission cassette stores**. The version check is the forward-compatibility hook that lets these land later without silently breaking older cassettes.

Sources: [spec.md](specs/008-vcr-record-replay/spec.md#L117-L128), [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L61-L66), [cycle-log.md](specs/008-vcr-record-replay/tdd/cycle-log.md#L34-L37)

## Where to Go Next
The VCR surface is exported from the package barrel as `Cassette`, `CassetteEntry`, `VcrRecorder`, and `VcrReplayer`, and it composes directly with the capture and navigation seams it records from. To understand the streams the recorder taps, read [Network Capture: Redaction, Budgets, and Stream Error Handling](18-network-capture-redaction-budgets-and-stream-error-handling) and [Navigation Tracking, Deduplication, and URL Cycle Detection](17-navigation-tracking-deduplication-and-url-cycle-detection). The `loadHtml` widening is one instance of the port-and-adapter discipline described in [Hexagonal Port Design and Dependency Inversion in Practice](7-hexagonal-port-design-and-dependency-inversion-in-practice) and [Wiring a Platform Adapter and the Unwired-Port Fallback](4-wiring-a-platform-adapter-and-the-unwired-port-fallback). For the plaintext-cassette boundary in depth, continue to [Security and Privacy Boundaries: Plaintext Sessions, Cassettes, Redaction Limits](27-security-and-privacy-boundaries-plaintext-sessions-cassettes-redaction-limits); for the offline fake-port harness that makes these tests run without a platform, see [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes).