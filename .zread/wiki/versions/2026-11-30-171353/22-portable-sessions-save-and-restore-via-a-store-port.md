A webview that authenticates once should not have to authenticate again after every app restart. This page documents how `zuraffa_inappwebview` implements that guarantee: a `PortableSession` value object freezes an origin's cookies and a webview's localStorage into a JSON-round-trippable record, and a `WebviewSessionStore` port — not a private storage format owned by this package — persists it. The `WebViewSessions` controller orchestrates the snapshot and the re-apply on top of the existing `WebviewService`, and every failure surfaces as a typed `WebviewException` rather than a partial restore.

Sources: [spec.md](specs/009-portable-sessions/spec.md#L1-L15), [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L1-L9)

## The Core Idea: A Snapshot, Not a Format

The architectural decision that shapes everything else is a refusal: the package defines **what** a session is and **how** to capture and re-apply it, but never **where** it lives. Persistence is delegated to an injected `WebviewSessionStore`, which the zuraffa session package — or any backend you write — implements. This is the same dependency-inversion discipline applied elsewhere in the package, and it is stated as a hard requirement (FR-5: "No private storage format — everything goes through the store port").

Sources: [spec.md](specs/009-portable-sessions/spec.md#L81-L88), [plan.md](specs/009-portable-sessions/plan.md#L5-L11)

The collaboration is deliberately narrow. `WebViewSessions` depends on two things only: the `WebviewService` for all webview interaction, and the store port for all persistence. It never touches a `WebviewPort` directly, never touches the filesystem, and never holds state between calls — every operation is a fresh read-through-write-through cycle.

```mermaid
flowchart LR
    subgraph Caller["Your code"]
        APP["App / agent tool"]
    end
    subgraph Controller["WebViewSessions (this package)"]
        CTRL["save / load / delete / list"]
    end
    subgraph Service["WebviewService (shared)"]
        SVC["getCookies / setCookie<br/>evaluateJavascript"]
    end
    subgraph Port["WebviewPort (platform adapter)"]
        P["Android / iOS / macOS"]
    end
    subgraph Store["WebviewSessionStore (your backend)"]
        S["file · keychain · secure storage · remote"]
    end

    APP --> CTRL
    CTRL --> SVC
    SVC --> P
    CTRL --> S
```

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L82-L91), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L172-L175)

## Anatomy of the PortableSession Payload

`PortableSession` is a plain immutable value object with five fields. `savedAt` defaults to `DateTime.now()` at construction, so a caller who omits it still gets a timestamped record. The JSON projection is the contract any store persists: cookies are serialized through the same `toChannelArgs()` codec the platform channel uses, and the timestamp is stored as epoch milliseconds (`savedAtMs`) rather than an ISO string, keeping the payload trivially comparable and sortable.

| Field | Type | JSON key | Notes |
|---|---|---|---|
| `name` | `String` | `name` | The store's lookup key; required |
| `origin` | `String` | `origin` | The site the session belongs to; defaults to `''` on decode |
| `cookies` | `List<WebviewCookie>` | `cookies` | Channel-codec maps, not a bespoke shape |
| `localStorage` | `Map<String, String>` | `localStorage` | All keys and values coerced to strings |
| `savedAt` | `DateTime` | `savedAtMs` | Epoch milliseconds; defaults to now |

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L19-L40), [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L153-L161)

Decoding is defensive by contract. `fromJson` wraps the entire reconstruction in a single `try`/`catch (Object)` and rethrows anything — a missing `name`, a `cookies` entry without a name, a wrong type — as `WebviewException('malformed_response', …, recoverable: false)`. The intent is explicit in the source: a foreign or corrupted payload must fail typed instead of escaping as an untyped `TypeError` that a caller cannot branch on.

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L42-L67), [portable_sessions_test.dart](packages/zuraffa_inappwebview/test/portable_sessions_test.dart#L89-L105)

## The Store Port: Async by Design

The port is four methods, all asynchronous. That uniformity is not cosmetic — it is the difference between a store you can back with a keychain and a store that forces every backend to block the isolate or keep the entire store resident in memory. The TDD cycle log records this as a review fix: `read` was originally synchronous and became `Future<PortableSession?>` precisely so a real backend stays out of memory.

| Method | Signature | Contract |
|---|---|---|
| `save` | `Future<void> save(PortableSession session)` | Upsert by `session.name` |
| `read` | `Future<PortableSession?> read(String name)` | `null` means absent — the not-found signal |
| `delete` | `Future<void> delete(String name)` | Idempotent removal |
| `list` | `Future<List<String>> list()` | Stored names only, not payloads |

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L70-L80), [cycle-log.md](specs/009-portable-sessions/tdd/cycle-log.md#L28-L33)

Because `read` returns `null` rather than throwing, the controller owns the not-found policy. That keeps the port minimal — a backend never needs to know about `session_not_found` — while the caller still gets one stable, catchable code.

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L75-L80), [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L129-L136)

## Save: Two Snapshots, One Record

Saving is a three-step sequence: read the origin's cookies through the shared cookie store, read localStorage through a canonical JavaScript evaluation, then hand the frozen record to the store. The canonical read is exactly `JSON.stringify(window.localStorage)` — a single evaluation whose result is decoded in Dart, so no per-key round-trip is needed.

```mermaid
sequenceDiagram
    participant C as Caller
    participant S as WebViewSessions
    participant V as WebviewService
    participant P as WebviewPort
    participant St as WebviewSessionStore

    C->>S: save(webviewId, name, origin)
    S->>V: getCookies(url: origin)
    V->>P: getCookies
    P-->>S: List<WebviewCookie>
    S->>V: evaluateJavascript(JSON.stringify(window.localStorage))
    V->>P: evaluateJavascript
    P-->>S: raw JSON string
    S->>S: jsonDecode → Map<String,String>
    S->>St: save(PortableSession)
    St-->>C: done
```

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L93-L120), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L68-L73)

Two behaviors in the decode block are worth internalizing. First, the localStorage read is **best-effort**: if the evaluation returns a non-`String`, an empty string, or JSON that is not a `Map`, the saved session simply carries an empty `localStorage` map rather than raising. A page that has not loaded yet therefore produces a cookies-only session, not a failure. Second, every key and value is coerced with string interpolation (`'$key'`, `'$value'`), so a numeric-looking value round-trips as its string form — consistent with the `Map<String, String>` type the payload declares.

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L100-L119)

One responsibility stays with the caller: `save` does not verify that the webview is currently at `origin`. Cookies are snapshotted for the origin you pass, but localStorage is read from whatever document is loaded in that webview. The spec records this as an assumption — localStorage capture is main-frame and same-origin, meaning you save while the webview sits at the target site.

Sources: [spec.md](specs/009-portable-sessions/spec.md#L95-L100)

## Load: Re-Apply, Never Partially

Restore is the mirror image, with one non-negotiable ordering rule: the store is read and the not-found check happens **before** anything is applied. If the name is absent, the controller throws `session_not_found` (recoverable) and no cookie has been set and no script has been evaluated. The test for this asserts both sides of the guarantee — the typed code *and* that the fake port recorded zero writes.

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L122-L139), [portable_sessions_test.dart](packages/zuraffa_inappwebview/test/portable_sessions_test.dart#L56-L65)

Once the record is in hand, restoration is two sequential loops. Cookies go back through `service.setCookie` one at a time, so they land in the global cookie store with their original domain and path attributes. localStorage entries follow as individual `window.localStorage.setItem(...)` evaluations.

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L137-L148), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L172-L175)

The script construction is the security-relevant detail. Keys and values are spliced into the source with `jsonEncode`, not a hand-rolled quote escaper, because a JSON string literal is also a valid JavaScript literal — a value containing a newline, a quote, or pretty-printed JSON cannot break out of the literal. The cycle log records the prior `'`-only escaper as a real defect: a newline-bearing value produced a `SyntaxError` mid-restore, *after* cookies and earlier keys had already been applied.

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L140-L148), [cycle-log.md](specs/009-portable-sessions/tdd/cycle-log.md#L34-L37)

| Aspect | Before (review fix) | After (current) |
|---|---|---|
| Store `read` | Synchronous return | `Future<PortableSession?>` — real backends stay out of memory |
| localStorage escaping | `'`-only escaper | `jsonEncode` on key and value — newline/quote safe |
| Foreign payload decode | Raw `TypeError` escapes | Typed `malformed_response`, `recoverable: false` |

Sources: [cycle-log.md](specs/009-portable-sessions/tdd/cycle-log.md#L28-L39)

Note also what `load` does *not* take: no `origin`. The record carries the origin as metadata, but re-application targets the `webviewId` you supply and the cookies' own attributes. That is what makes "authenticate once, restore anywhere at the same site" work — you point a fresh webview at the origin, then load by name.

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L125-L128), [spec.md](specs/009-portable-sessions/spec.md#L89-L93)

## Hygiene: Delete, List, and the Typed Failure Surface

Session hygiene is a thin pass-through, which is the point — the store remains the single source of truth for what exists. `delete(name)` and `list()` delegate directly, so a store's own semantics (upsert on save, insertion-ordered names, removal) are what callers observe.

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L151-L155), [portable_sessions_test.dart](packages/zuraffa_inappwebview/test/portable_sessions_test.dart#L82-L87)

Two codes are reachable from this feature, and they carry different recoverability:

| Code | Raised by | Recoverable | Meaning |
|---|---|---|---|
| `session_not_found` | `load`, before any apply | `true` | Save first; nothing was applied |
| `malformed_response` | `PortableSession.fromJson` | `false` | The stored payload is foreign or corrupt |

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L60-L66), [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L130-L136)

One documentation gap is worth flagging: the `WebviewException` doc comment enumerates the stable code set and does not yet list `session_not_found`, even though the controller emits it. Treat the code list in that comment as incomplete rather than authoritative for this feature.

Sources: [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L8), [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L131-L135)

## Wiring Your Own Store

There is no built-in production store in this package — deliberately. The test file's `MemorySessionStore` doubles as the reference implementation: four async methods over a `Map<String, PortableSession>`, about fifteen lines. Any backend that satisfies the interface works, which is exactly the "any store backend works through the port" success criterion.

Sources: [portable_sessions_test.dart](packages/zuraffa_inappwebview/test/portable_sessions_test.dart#L109-L126), [spec.md](specs/009-portable-sessions/spec.md#L89-L93)

Construction is two injected dependencies and no registration step — `WebViewSessions` is not part of the module registration surface, so you own its lifetime alongside your store.

```dart
final sessions = WebViewSessions(
  service: webviewService,   // the shared WebviewService
  store: myStore,            // your WebviewSessionStore implementation
);

await sessions.save(webviewId: 'w', name: 'shop', origin: 'https://x.dev');
// ... later, possibly after an app restart, on a fresh webview at that origin
await sessions.load(webviewId: 'w2', name: 'shop');
```

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L87-L91), [zuraffa_inappwebview.dart](packages/zuraffa_inappwebview/lib/zuraffa_inappwebview.dart#L36-L37)

The cost model is easy to reason about because every operation is sequential and bounded: `save` is one cookie read, one evaluation, one store write; `load` is one store read, *n* cookie writes, and *m* evaluations, where *n* and *m* are the record's cookie and localStorage counts.

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L95-L120), [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L125-L149)

## Boundaries and Deliberate Follow-Ups

The payload is **plaintext**. Cookie values and localStorage entries are persisted exactly as the page set them, with no encryption and no redaction; the source comment directs you to back the store with an appropriately protected backend, and an opt-out/encryption layer is a documented follow-up rather than a shipped feature.

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L5-L8)

Two further boundaries are recorded as assumptions and non-blocking gaps: localStorage capture is main-frame and same-origin, and per-instance isolated data stores remain nice-to-have. The verification log also notes that a quote-bearing escaping test would harden the `setItem` script further, and that the zuraffa session package's own `WebviewSessionStore` implementation lands with that package's integration.

Sources: [spec.md](specs/009-portable-sessions/spec.md#L95-L100), [verification.md](specs/009-portable-sessions/tdd/verification.md#L32-L37)

## Where to Go Next

Having portable sessions in hand, the natural continuations are the layers that consume or protect them. [Agent Tool Suite: MCP Tools over Pool and Service](23-agent-tool-suite-mcp-tools-over-pool-and-service) shows how sessions ride the pool at the MCP boundary. [Security and Privacy Boundaries: Plaintext Sessions, Cassettes, Redaction Limits](27-security-and-privacy-boundaries-plaintext-sessions-cassettes-redaction-limits) treats the plaintext guarantee in depth. [Global Cookie Store Semantics and Channel Codecs](13-global-cookie-store-semantics-and-channel-codecs) explains the cookie codec that `PortableSession` reuses, and [Typed Failure Model, Stable Error Codes, and Recoverability](14-typed-failure-model-stable-error-codes-and-recoverability) covers the `WebviewException` contract that `session_not_found` and `malformed_response` plug into.