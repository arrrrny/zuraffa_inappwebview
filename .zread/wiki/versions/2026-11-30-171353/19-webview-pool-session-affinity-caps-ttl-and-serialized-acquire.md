The `WebviewPool` is a **pure-Dart coordination layer** that sits on top of `WebviewService` and turns raw, disposable headless webviews into **mission-scoped, reusable sessions**. It solves a specific operational problem: agent tool sequences are stateful (browse → intercept → execute JS → read cookies), and if every step created its own webview, parallel missions would leak heavyweight native instances and lose the cookies and JavaScript state that make a mission coherent. The pool keys instances by a caller-supplied **session id**, keeps released instances **warm** for reuse on the same registrable domain, enforces hard **caps** with LRU-idle eviction, sweeps stale idles lazily against an **injectable clock**, and serializes acquisition so concurrent callers can neither double-create for one session nor overshoot the live cap. This page documents that coordination contract in full — the acquire pipeline, the concurrency gate, the two-tier cap model, TTL behavior, and the failure-cleanup guarantees — and nothing about the platform adapters or the agent tool surface that consume it.
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L5-L40), [spec.md](specs/006-webview-pool/spec.md#L9-L15)

## The Coordination Model at a Glance

The pool holds a single flat list of `_PooledInstance` records, each carrying four mutable fields: a pool-generated `webviewId`, a `domain` (the registrable form of the last `domainHint`), a nullable `session` (null means the instance is a **warm idle**), and an `idleSince` timestamp used for both TTL and LRU ordering. There is no separate idle queue or active map — **the presence or absence of a session id is the entire distinction between "active" and "idle"**, which keeps the state minimal and makes every query (`liveCount`, `sessions()`, `hasSession`) a simple scan over one list. All heavyweight operations are delegated to the injected `WebviewService`; the pool never widens the port surface, so no adapter or fake churn is required to add pooling.
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L29-L54), [plan.md](specs/006-webview-pool/plan.md#L12-L17)

```mermaid
flowchart TD
    A["acquire(sessionId, domainHint)"] --> B{"serialized on _gate"}
    B --> C["_sweepExpired() — lazy TTL"]
    C --> D{"active instance for session?"}
    D -- yes --> E["update domain, return same id"]
    D -- no --> F{"warm idle on same domain?"}
    F -- yes --> G["loadUrl about:blank, claim session"]
    F -- no --> H{"per-domain cap reached?"}
    H -- yes --> X["throw pool_exhausted (no side effects)"]
    H -- no --> I{"at maxLive?"}
    I -- yes --> J{"any idle to evict?"}
    J -- no --> X
    J -- yes --> K["dispose idlest idle"]
    I -- no --> L["create + run (pool-N id)"]
    K --> L
    L --> M["register _PooledInstance, return id"]
    G --> M
    E --> M
```

The diagram above traces the single decision path every `acquire` walks. The ordering is deliberate and load-bearing: the **per-domain cap is checked before the maxLive eviction** so that an acquire destined to fail leaves the pool completely untouched rather than first destroying a healthy idle instance on an unrelated domain. Understanding this ordering is the key to reasoning about the pool's side-effect guarantees.
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L68-L138)

## Session Affinity and the Acquire Pipeline

Session affinity is the core contract: **one live instance per active session, with a stable pool-generated id for the session's lifetime**. On the first `acquire(sessionId, domainHint)` for a session, the pool runs the full pipeline, generates an id of the form `pool-<n>` from a monotonic counter, calls `service.createHeadless` then `service.runHeadless`, and registers a fresh `_PooledInstance` bound to that session. Every subsequent `acquire` for the same session short-circuits at the active-instance check and returns the identical id with **no second create or run** — the `domain` is refreshed from the latest hint but the underlying webview is untouched. This is what keeps cookies and JavaScript state consistent across a mission's steps and is the primary defense against parallel-mission leaks.
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L68-L77), [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L123-L137)

`release(sessionId)` is the inverse: it clears the instance's `session` to null and stamps `idleSince`, converting the instance into a **warm idle** that stays fully alive in the registry. Releasing an unknown session is a deliberate no-op, so a double-release or a typo cannot corrupt pool state or dispose a live instance. The `sessions()` accessor reports exactly the set of non-null session ids, and `hasSession(sessionId)` lets callers reject an unknown or already-released session with a typed failure instead of silently acquiring a blank instance — a guard the agent tool layer relies on but which is defined entirely here.
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L42-L54), [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L140-L147)

## Serialized Acquire: The Internal Gate

Because Dart futures interleave at every `await`, a naive `acquire` that checked the caps and the session map, then awaited a `createHeadless`, would open a window in which two concurrent callers both observe "no instance for session S" and both create one — or both observe `liveCount == maxLive - 1` and both create, overshooting the cap. The pool closes this window with an **internal promise chain gate**. `acquire` chains `_acquireNow` onto a `_gate` future and then reassigns `_gate` to a settled version of that result (swallowing errors so the chain never poisons itself). The effect is that the cap check and the session→instance mutation execute with **no interleaving `await` between the decision and the mutation** for the purposes of a competing acquire — the next acquire does not begin its `_acquireNow` until the previous one has fully settled.

| Property | Without a gate | With the `_gate` chain |
|---|---|---|
| Same-session concurrent acquire | Two instances created | One instance, one create+run |
| Concurrent acquire at the cap | Overshoots `maxLive` | Exactly `maxLive`, surplus fails typed |
| Failure isolation | A throw can break the chain | `onError` swallow keeps the gate usable |
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L17-L20), [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L62-L66)

The concurrency guarantees are pinned by tests that fire overlapping acquires via `Future.wait`: three concurrent acquires for one session yield a single id and a single create+run, and four concurrent acquires against `maxLive: 2` yield exactly two live instances with two typed `pool_exhausted` failures and only two creates. These are the observable proofs that the gate serializes both the identity mapping and the cap arithmetic.
Sources: [webview_pool_test.dart](packages/zuraffa_inappwebview/test/webview_pool_test.dart#L324-L350)

## Two-Tier Caps: `maxLive` and `maxPerDomain`

The pool enforces two independent ceilings. **`maxLive`** (default 8) bounds the total number of held instances — active plus warm idle — and is the memory-safety story for iOS, which tolerates only a handful of live webviews. **`maxPerDomain`** (default 2) bounds how many instances may share one registrable domain, preventing a single site from monopolizing the pool. The two interact through the ordered pipeline: warm same-domain reuse happens first (so a released instance is reclaimed before any cap is consulted), then the per-domain cap, then the maxLive eviction.

| Cap | Default | Checked | On overflow |
|---|---|---|---|
| `maxLive` | 8 | After per-domain check | Evict the **idlest idle**; if none idle, throw `pool_exhausted` |
| `maxPerDomain` | 2 | Before maxLive eviction | Throw `pool_exhausted` (recoverable), no eviction |
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L98-L121), [spec.md](specs/006-webview-pool/spec.md#L114-L119)

When `maxLive` is reached, the pool selects the **least-idle-first** victim — the idle instance whose `idleSince` is oldest — via `_idlest`, disposes it through the service, and reuses the freed slot for the new create. If every held instance is active (no idles to evict), the acquire fails with the typed `pool_exhausted`. The per-domain path is subtler: by the time it runs, the reuse loop has already claimed any idle same-domain instance, so **every same-domain instance still in the list is active** — eviction cannot help, and the acquire genuinely exceeds the per-domain cap. This is why the per-domain check throws rather than evicting, and why it is placed *before* the maxLive eviction so a doomed acquire never destroys an unrelated domain's warm idle.
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L93-L121), [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L193-L201)

The "side-effect-free failure" property is explicitly regression-tested: with `maxLive: 3` and `maxPerDomain: 2`, an acquire that overflows the per-domain cap on `a.dev` throws `pool_exhausted` while a warm idle on `b.dev` survives untouched — zero disposes, zero creates, and the `b.dev` idle is still reusable by a subsequent acquire. This guards against the review-era bug where the maxLive eviction ran first and destroyed a healthy idle on an unrelated domain even though the acquire was going to fail anyway.
Sources: [webview_pool_test.dart](packages/zuraffa_inappwebview/test/webview_pool_test.dart#L264-L294)

## Domain Affinity and `registrableDomain`

Warm reuse is the performance and state win: after `release(S1)`, a subsequent `acquire(S2, 'shop.x.dev')` reuses the idle instance from `x.dev` because the two share a **registrable domain**, computed by the static `registrableDomain` as an **eTLD+1 approximation** — the last two host labels (`shop.x.dev` → `x.dev`). Single- and two-label hosts map to themselves, and multi-part TLDs like `co.uk` are a documented, deliberately deferred refinement. When a warm idle is reused, the pool first navigates it to `about:blank` via `service.loadUrl`, so the previous mission's document and JavaScript state can never leak into the new session — a guarantee that a naive "reuse the id" implementation would silently violate.
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L79-L91), [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L156-L167)

IP literals are a special case that the last-two-labels rule would otherwise mishandle: `127.0.0.1` and `10.0.0.1` would both collapse onto the bucket `0.1`, handing an unrelated host a warm instance with another host's cookies. `_looksLikeIp` detects both IPv4 (four numeric labels 0–255) and IPv6 (any colon, with or without brackets) and returns such hosts **verbatim**, so distinct IP hosts never share a warm instance. The detector is kept dependency-free — it uses only string and `int.tryParse` operations because the core package deliberately avoids a `dart:io` import.
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L169-L184), [webview_pool_test.dart](packages/zuraffa_inappwebview/test/webview_pool_test.dart#L297-L321)

## TTL Sweep and the Injectable Clock

Idle instances do not live forever. The pool sweeps any idle whose `idleSince` is older than `idleTtl` (default 2 minutes) **lazily on every acquire**, before any reuse or cap logic runs — there is no background timer and no Flutter lifecycle listener, which keeps the pool pure-Dart and testable. Time is read through an **injectable `clock`** (`DateTime Function()`, defaulting to `DateTime.now`), so tests advance a local `now` variable and assert that a stale idle is disposed and a fresh instance created on the next same-domain acquire. This lazy-sweep design is a deliberate architectural choice: memory-pressure lifecycle handling is deferred to the app shell, and the pool exposes only the deterministic, clock-driven sweep.
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L68-L69), [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L203-L213)

| Knob | Default | Role |
|---|---|---|
| `settings` | `const WebviewSettings()` | Applied to every created instance |
| `maxLive` | 8 | Total held-instance ceiling |
| `maxPerDomain` | 2 | Per-registrable-domain ceiling |
| `idleTtl` | 2 minutes | Lazy idle-expiry threshold |
| `clock` | `DateTime.now` | Injectable time source for TTL/LRU |
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L33-L40)

## Failure Cleanup and Teardown

Acquisition is not atomic across the two service calls, so the pool guards the gap: if `service.runHeadless` throws after `createHeadless` succeeded, the `catch` block calls `_disposeUnstarted` to dispose the created-but-never-registered webview and then **rethrows the original failure**. `_disposeUnstarted` swallows any secondary disposal error so the failure that actually stopped the acquire is the one that propagates. Because the instance is disposed before it is ever added to `_held`, a failed acquire leaves `liveCount` unchanged, `hasSession` false, and the service's `created` registry empty — no orphaned native webview survives a failed run.
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L123-L130), [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L215-L228)

`disposeAll()` is the single leak-free teardown for mission shutdown or app exit: it iterates a copy of `_held`, disposes each instance through the service, and thereby empties both the pool and the service's `created` registry. Afterward `liveCount` is 0 and `sessions()` is empty, and this is asserted directly against the backing service so the introspection methods always reflect real registry state rather than a cached count.
Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L149-L154), [webview_pool_test.dart](packages/zuraffa_inappwebview/test/webview_pool_test.dart#L207-L219)

## Verification and Test Evidence

The pool was built test-first: the cycle log records a designed RED run (`Method not found: 'WebviewPool'`) before implementation, then a GREEN run with the counting fake port. The test suite exercises every acceptance scenario with a `PoolFakePort` that counts creates, runs, disposes, and loaded URLs, plus flags to force `runHeadless`/`createHeadless` failures. The verification record maps each spec scenario to its pinning test (P1–P15) and lists reasoned mutants — remove affinity matching, evict newest instead of idlest, throw when idles exist, skip the TTL sweep, dispose instead of warming on release, or reuse without the `about:blank` reset — each of which is killed by at least one test.
Sources: [cycle-log.md](specs/006-webview-pool/tdd/cycle-log.md#L8-L28), [verification.md](specs/006-webview-pool/tdd/verification.md#L10-L33)

| Concern | Pinning tests |
|---|---|
| Session identity, single create+run | P1 |
| Warm idle on release | P2 |
| Same-eTLD+1 reuse with `about:blank` reset | P3, P8a |
| Cross-domain isolation | P4, P8d |
| maxLive LRU-idle eviction | P5a |
| `pool_exhausted` when saturated | P5b, P8b |
| TTL sweep via injected clock | P6 |
| Per-domain cap frees on release | P8c |
| Side-effect-free failed acquire | P8e |
| IP-literal domain separation | P14, P15 |
| Serialized concurrent acquire | P9, P10 |
| Run-failure cleanup / no-op release | P11, P12, P13 |
Sources: [verification.md](specs/006-webview-pool/tdd/verification.md#L12-L23), [webview_pool_test.dart](packages/zuraffa_inappwebview/test/webview_pool_test.dart#L324-L382)

## Where to Go Next

The pool is the substrate that higher layers build on. To see how the agent tool suite drives `acquire`/`release`/`hasSession` to keep a mission's tools on one consistent instance, continue to [Agent Tool Suite: MCP Tools over Pool and Service](23-agent-tool-suite-mcp-tools-over-pool-and-service). For the typed failure taxonomy that `pool_exhausted` belongs to and its recoverability semantics, see [Typed Failure Model, Stable Error Codes, and Recoverability](14-typed-failure-model-stable-error-codes-and-recoverability). To understand the service-side registry and lifecycle calls (`createHeadless`, `runHeadless`, `disposeHeadless`) that the pool rides, read [Headless Lifecycle and the Service-Side Instance Registry](10-headless-lifecycle-and-the-service-side-instance-registry). Finally, for the fake-port testing approach that makes the pool's counting assertions possible, see [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes).