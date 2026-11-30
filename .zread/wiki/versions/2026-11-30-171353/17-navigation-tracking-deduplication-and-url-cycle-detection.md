Navigation tracking is the repository's **first streaming seam**: a typed event contract pushed from the platform, decoded and filtered identically by every adapter, passed through the service with a creation guard, and optionally folded into a pure-Dart **ordered URL-cycle record** that answers the two questions a scraper actually asks — *where did I land* and *am I looping*. This page documents that pipeline end to end: the channel payload codec, the deduplication rule and its adjacency scope, the O(1) cycle detector, the record cap that keeps loop detection bounded, and the typed failure taxonomy that governs every stage. Widget-tier navigation guards (`keepNavigationInWebView`) are deliberately out of scope and defer to the attachable-widget spec.

Sources: [spec.md](specs/004-navigation-tracking/spec.md#L1-L30), [plan.md](specs/004-navigation-tracking/plan.md#L1-L15)

## The Streaming Pipeline

The feature spans four tiers, each with a single narrow responsibility. The platform package owns only the *seam type*; the adapters own *transport decoding and id attribution*; the service owns the *lifecycle guard*; the tracker owns *record semantics* and works with or without a webview.

```mermaid
flowchart LR
    N["Native shell<br/>pushes raw maps"] --> ES["ChannelEventSource<br/>(String method)"]
    ES --> A["Adapter navigationEvents(id)<br/>non-map guard → id filter → codec"]
    A --> S["WebviewService passthrough<br/>_requireCreated(id)"]
    S --> T["NavigationTracker.attach(id, stream)<br/>dedup · cap · cycle counts"]
    T --> R["entries / lastUrl / hasCycle"]
```

The seam itself is a single typedef injected into each adapter channel — `Stream<Object?> Function(String method)` — so the consuming app or native shell supplies the actual push transport, exactly mirroring how `ChannelInvoke` supplies request/response calls. The channel field is optional; when it is absent the port's `navigationEvents` returns a `Stream.error` carrying the adapter's typed `channel_not_wired`, and registration re-wrapping for a custom timeout forwards the field so an injected event source is never silently dropped.

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L27-L29), [android_webview_channel.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_channel.dart#L18-L26), [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L26-L32), [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L76-L79)

## The Typed Event and Its Codec

`WebviewNavigationEvent` carries `phase`, `url`, `isMainFrame` (default `true`), optional `errorCode`, and an `at` timestamp that is **informational only** — the tracker never reads it, because a codec-built event would otherwise stamp `DateTime.now()` and defeat an injected clock. The codec `fromChannelArgs` maps the channel key `type` onto the `WebviewNavigationPhase` enum (`started` / `completed` / `failed`) and has two deliberately asymmetric failure modes: an **unrecognized phase decodes to `null`** (the adapter stream drops it, so a native phase this build doesn't know cannot inject phantom `started` transitions that would skew dedup and cycle detection), while **wrong-typed fields throw the typed `malformed_response`** instead of letting a bare `TypeError` escape the stream.

| Channel key | Field | Default | Wrong-typed / unknown behavior |
|---|---|---|---|
| `type` | `phase` | — | unknown → `null` (event skipped) |
| `url` | `url` | `''` | non-string → `malformed_response` |
| `isMainFrame` | `isMainFrame` | `true` | non-bool → `malformed_response` |
| `code` | `errorCode` | `null` | non-string → `malformed_response` |

Sources: [navigation_tracking.dart](packages/zuraffa_inappwebview/lib/src/navigation_tracking.dart#L9-L75), [cycle-log.md](specs/004-navigation-tracking/tdd/cycle-log.md#L30-L36)

## Adapter Decoding: Attribute Before You Decode

Each adapter implements `navigationEvents` as a four-stage pipeline over the injected source, and the **ordering is the contract**: a non-map payload is the typed `malformed_response` (it carries no id and cannot be attributed); map payloads are filtered by `payload['id'] == id` **before** their keys are decoded, so a payload bound for another webview — even one with unusable keys — can never error this subscription's stream; surviving payloads decode through the typed codec, with key-unusable maps and codec failures re-wrapped in the adapter's own exception type. The service layer adds the lifecycle gate (`not_created` for an unknown id), and the placeholder `UnwiredWebviewPort` breaks the symmetry on purpose: it throws `port_not_wired` **synchronously** at the call site rather than on `listen`, matching the service's fail-fast guard style.

Sources: [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L138-L198), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L116-L120), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L259-L273)

## Deduplication: Adjacency, Not the Whole Window

The tracker's dedup rule is intentionally narrow: a transition — the pair `(phase, url)` — that **repeats immediately after the preceding visit** for the same id, within `dedupWindow` (500 ms default, injectable clock), collapses into that visit and the earliest occurrence is kept. Scope is *adjacency*, not the whole window: a `started`+`completed` pair for the same url are distinct transitions and both survive, and the same url completing twice separated by an intervening visit is two records. Sub-frame events are dropped before any of this by `mainFrameOnly` (default `true`). Timing authority is the tracker's `clock`, never the platform timestamp — the bug the TDD cycle caught and fixed, where keying off the event's own `DateTime.now()` made the injected clock dead code and the window mis-fired.

Sources: [navigation_tracking.dart](packages/zuraffa_inappwebview/lib/src/navigation_tracking.dart#L105-L138), [navigation_tracking.dart](packages/zuraffa_inappwebview/lib/src/navigation_tracking.dart#L188-L206), [cycle-log.md](specs/004-navigation-tracking/tdd/cycle-log.md#L31-L34)

## Cycle Detection and the Bounded Record

`hasCycle(id)` reports the redirect/login-loop fingerprint: the **latest recorded url reappears earlier in the record** (A → B → A; A → B → C is false). It is O(1) because the tracker maintains a per-id `Map<String, int>` of url visit counts alongside the ordered list — a caller polling on the very loop it is trying to detect pays nothing. The record is capped at `maxEntries` (500 default) visits per id, oldest dropped first, and the dropped url's count is decremented in lockstep so a revisit of an evicted url is a fresh visit rather than a phantom cycle. `detach` keeps the accumulated record (only the subscription stops); `clear(id)` is the cleanup hook for a dead webview id; `dispose()` cancels everything and stays reusable. Stream errors are captured per id and readable via `error(id)` so typed stream failures never surface as unhandled async errors.

Sources: [navigation_tracking.dart](packages/zuraffa_inappwebview/lib/src/navigation_tracking.dart#L140-L186), [navigation_tracking.dart](packages/zuraffa_inappwebview/lib/src/navigation_tracking.dart#L207-L237)

## Failure Taxonomy and Verified Behavior

Every stage fails typed, and the test suite pins each branch: codec and adapter guards, service guards, tracker semantics with an injected clock, cap eviction with count consistency, and stream-error capture.

| Failure | Raised at | Recoverable | Test anchor |
|---|---|---|---|
| `malformed_response` | codec wrong-typed fields; adapter non-map / unusable keys | no | N1, N7 |
| `channel_not_wired` | adapter with no `eventSource` (stream error); unwired port (sync throw) | no | N2, N7 |
| `not_created` | service `navigationEvents` for unknown id | no | N2 |

Sources: [navigation_tracking_test.dart](packages/zuraffa_inappwebview/test/navigation_tracking_test.dart#L31-L110), [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L161-L258), [navigation_tracking_test.dart](packages/zuraffa_inappwebview/test/navigation_tracking_test.dart#L193-L231)

## Where This Sits

The stream is the seam downstream features consume — session recipes attach to it, VCR ingest folds it into cassettes — and those integrations are documented separately in [Session Recipes: Recording and Replaying User Flows](20-session-recipes-recording-and-replaying-user-flows) and [VCR Cassettes: Deterministic Offline Record and Replay](21-vcr-cassettes-deterministic-offline-record-and-replay). The injected-channel mechanics behind the event source are covered in [Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping), the guard/registration interplay in [Dependency Injection, Module Registration, and Version Gating](9-dependency-injection-module-registration-and-version-gating), and the fake-port testing style in [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes).