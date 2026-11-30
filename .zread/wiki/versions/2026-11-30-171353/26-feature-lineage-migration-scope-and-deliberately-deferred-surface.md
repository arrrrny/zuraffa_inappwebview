This page answers three questions a newcomer usually asks in the wrong order: *where did this API come from*, *how much of the old thing was actually carried over*, and *why does the documentation keep saying "not yet"*. The short answer is that `zuraffa_inappwebview` is a **successor repo, not a fork** — it has a clean git history and a fresh API, and it imports only the *behaviour* that the zuraffa ecosystem genuinely uses, re-expressed as ten numbered specs. Everything else was consciously left behind, and each left-behind item is named in writing so nobody has to guess whether it is missing by accident.

Sources: [README.md](README.md#L14-L28), [spec.md](specs/001-zuraffa-mvp/spec.md#L1-L15), [FEATURES.md](specs/FEATURES.md#L1-L8)

## The Three-Tier Lineage Model

Before the individual features make sense, you need the classification the repo itself uses. The predecessor project `zikzak_inappwebview` was analysed into two tiers (`SPLIT_MAP.md` analysis plus its module ports and services), and this repo sorts every inherited item into exactly one of three buckets. The diagram below shows the direction of travel: tier A items are re-implemented here as specs, tier B items are considered already satisfied by the new architecture, and tier C items are parked until a real need pulls them in.

```mermaid
flowchart LR
    Z["zikzak_inappwebview<br/>(predecessor, flutter_inappwebview-derived)"]
    A["Tier A — value-add<br/>9 specs, one PR each"]
    B["Tier B — internal rewrites<br/>superseded, not ported"]
    C["Tier C — upstream firehose<br/>deliberately deferred"]
    Z --> A
    Z --> B
    Z --> C
    A --> R["zuraffa_inappwebview<br/>001 … 010"]
    B -.->|"target state already<br/>embodied by spec 001"| R
    C -.->|"lands behind its own<br/>spec when a need pulls it"| R
```

The key insight for a beginner is the dotted line from tier B: those specs are not "skipped work", they are work whose *goal* was structural cleanup, and the federated architecture in spec 001 is already that goal. Porting them would mean re-doing a migration that the new repo achieved by starting clean.

Sources: [FEATURES.md](specs/FEATURES.md#L9-L31)

## Tier A — The Nine Ported Features

Tier A is the committed migration surface: nine items, each with a zikzak source, a zuraffa spec number, and a delivery status. Spec 001 is the foundation the other nine build on, delivering headless lifecycle, `loadUrl`/`currentUrl`/`getHtml`, `evaluateJavascript`, the cookie store, typed settings, and the zuraffa module wiring.

| Spec | Feature | zikzak source | What was reshaped |
|---|---|---|---|
| 001 | MVP foundation | — (new clean base) | Port + Service + UseCases + Module, envelope core, 3 adapters |
| 002 | Dialogue dismissal | spec 002, `DialogueDismisser` | Typed setting + canonical pure-Dart JS script + best-effort service op |
| 003 | Screenshot & PDF export | spec 001, `takeScreenshot`/`PdfConfiguration` | Two port ops returning typed byte payloads |
| 004 | Navigation tracking | `NavigationTracker`, `UrlCycleEntry` | Typed event **stream** (first streaming seam) + pure-Dart tracker |
| 005 | Network capture | spec 010, `NetworkCaptureManager` → `CaptureSource` | Typed entries on the event seam, budgets, source-level redaction |
| 006 | Webview pool | spec 007, `WebViewPool` (issue #237) | Pure-Dart pool, injectable clock, lazy TTL sweep |
| 007 | Session recipes | `RecipeRecorder`/`RecipeReplayer` → `RecipePort` | Recorder over spec-004 events; pluggable `RecipeDriver` |
| 008 | VCR record/replay | spec 008 (issue #238), `CassetteEngine` | Versioned JSON cassettes + one new port op `loadHtml` |
| 009 | Portable sessions | spec 014, `WebViewSessions` | Storage is a `WebviewSessionStore` **port**, never a private format |
| 010 | Agent tool suite | spec 009 (issue #239) | Six `McpTool`s over the pool and the service |

Two patterns recur across the whole table and are worth internalising early. First, **every ported feature is pure Dart**: the platform contract is pinned by the Dart side, and the Kotlin/Swift handlers are a separate later milestone. Second, **each feature adds the minimum new port surface** — only specs 003, 004, 005, and 008 widen `WebviewPort` at all, and everything else rides existing operations such as `evaluateJavascript`.

Sources: [FEATURES.md](specs/FEATURES.md#L9-L21), [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L8-L97), [plan.md](specs/002-dismiss-dialogues/plan.md#L72-L78)

## Tier B — Internal Rewrites That Were Not Ported

Zikzak specs 003–006 and 011–013 were about restructuring the fork itself: the umbrella split, module extraction, dependency wiring, generated-tool plumbing, controller domain splitting, lifecycle integration tests, and dispose patterns. The repo's position is that spec 001's clean federated topology already *is* the target state those specs were driving toward, so there is no port work of their own — their behavioural asks are absorbed into the tier A specs where relevant.

For a beginner this is the most confusing tier, because "not ported" reads like "lost". It is the opposite: this is the one place where the migration is *complete by construction* rather than complete by checklist.

Sources: [FEATURES.md](specs/FEATURES.md#L23-L30)

## Tier C — Deliberately Deferred Upstream Surface

The deferred list is the raw `flutter_inappwebview`-derived firehose. The README states it plainly: the raw surface is "deliberately out of the MVP", and needs drive additions.

| Deferred area | Why it is parked |
|---|---|
| Render widgets (`InAppWebView` widget) | Headless-first; the attachable widget is a later spec |
| Find-interaction | No zuraffa consumer pull yet |
| Web messaging (channels/listeners) | No consumer pull yet |
| Pull-to-refresh | Widget-tier concern |
| `InAppBrowser` / `ChromeSafariBrowser` | Widget-tier concern |
| Print jobs, proxy/tracing/service-worker controllers | No consumer pull yet |
| HTTP auth credential database, web authentication sessions | No consumer pull yet |
| Localhost server + asset loader | No consumer pull yet |
| Web storage managers | No consumer pull yet |
| `WebViewEnvironment` (Windows) | No Windows adapter exists |

Notice what is *not* in that table: navigation guards such as `keepNavigationInWebView`. That item is deferred too, but for a different reason — it is explicitly assigned to the future attachable-widget spec rather than left unowned.

Sources: [FEATURES.md](specs/FEATURES.md#L32-L42), [README.md](README.md#L76-L86), [spec.md](specs/004-navigation-tracking/spec.md#L9-L17)

## Migration Scope in Git and Version Terms

"Clean history" is a literal statement about this repository, not a metaphor. The root changelog records the initial federated scaffold as **EPIC #214** and describes `0.1.0` as the release where the app-facing package, the shared platform envelope core, and the Android/iOS/macOS adapters first landed together, alongside the spec 002 dialogue dismissal. One early defect is recorded in the same entry: the adapters had been left on `zuraffa: ^6.3.0`, which made every package unresolvable, fixed as issue #11.

| Version | Scope of the migration step |
|---|---|
| `0.1.0` | Federated scaffold (EPIC #214) + real webview MVP semantics (spec 001) + dialogue dismissal (spec 002) |
| `0.1.0` fix (#11) | Whole family re-resolves on `zuraffa: ^7.0.0` |
| `7.2.0` → `7.6.1` | Mono-version fleet alignment; the family ships at the same version as the core |

The mono-version policy is why the package version reads `7.6.1` while the feature history reads `0.1.0`: every package in the zuraffa fleet shares one number, bumped fleet-wide, and the publish order is fixed with the app-facing package first.

Sources: [CHANGELOG.md](CHANGELOG.md#L42-L52), [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L1-L13), [PUBLISH.md](PUBLISH.md#L8-L15), [PUBLISH.md](PUBLISH.md#L37-L40)

## Deferred *Inside* Shipped Features

This is the deferral category beginners miss, because the feature already exists and works. Almost every spec ends with an explicit assumptions section listing what it intentionally did **not** build, and the recurring phrase is that the remainder lands "behind the same seam" — meaning the shipped types were designed forward-compatible so the later addition needs no breaking change.

| Spec | Deferred within the shipped feature |
|---|---|
| 002 | Native-side auto-apply from the setting; auto-apply on load events (waits for spec 004) |
| 003 | Rect (partial viewport) capture; PDF configuration such as paper size |
| 004 | Widget-tier navigation guards; native event push |
| 005 | Distillation (Sightings), streaming early-return, salvage flush, per-domain budget keying, the JS injector |
| 006 | Multi-part TLD handling (`co.uk`) in the eTLD+1 approximation; Flutter memory-pressure listeners |
| 007 | Signal matching, cookie/session snapshots, selector-candidate scoring, native tap interception |
| 008 | Gzip container, request-normalization matching, cookie write-back on replay |
| 009 | Per-instance isolated data stores (zikzak issue #253) |
| 010 | MCP registry/stdio wiring; search-engine degradation heuristics; mission-cancellation salvage |

The VCR entry is the clearest illustration of the discipline: cookie snapshots *are* recorded and JSON round-tripped, but never written back during replay, so the spec states outright that "deterministic replay" does not extend to cookie state. That is a scope boundary written down rather than discovered in a bug report.

Sources: [spec.md](specs/002-dismiss-dialogues/spec.md#L143-L149), [spec.md](specs/003-screenshot-pdf-export/spec.md#L119-L124), [spec.md](specs/005-network-capture/spec.md#L152-L157), [spec.md](specs/008-vcr-record-replay/spec.md#L117-L129), [spec.md](specs/010-webview-agent-tools/spec.md#L106-L112)

## The Native Milestone — The Largest Single Deferral

One deferral outranks all others in practical consequence: **no Kotlin or Swift exists in this repository yet**. The three adapter packages contain only Dart — a channel wrapper, a typed exception, a port implementation, and a registration function — and the README states that the Dart core and adapters are complete and tested while the native channel handlers are the next milestone.

The contract those handlers must satisfy is not left implicit. Every operation's method name and payload shape is documented in the port's doc comments and mirrored in each adapter's implementation, so the native work is transcription against a pinned contract rather than design. Until then, an app that wires an adapter without a channel gets the typed `channel_not_wired` failure, and an app that wires no adapter at all gets `port_not_wired` — both are deliberate, catchable states rather than crashes.

Sources: [README.md](README.md#L83-L86), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L6-L17), [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L8-L36), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L210)

## How to Read a Deferral

Three conventions make the deferred surface navigable, and knowing them turns "not yet" from a warning into a roadmap.

First, **"follow-up behind the same seam"** means the shipped value objects already carry the field or the step variant, so the addition is additive. The recipe spec says its step list is forward-compatible for exactly this reason. Second, **"native milestone"** always refers to the same single upcoming body of work, never to a per-feature native task. Third, **an explicit typed failure code** marks a boundary the runtime enforces today: `port_not_wired`, `channel_not_wired`, `pool_exhausted`, `vcr_unmatched`, and `session_not_found` are all deferred-capability markers that fail honestly instead of degrading silently.

Sources: [spec.md](specs/007-session-recipes/spec.md#L109-L116), [spec.md](specs/006-webview-pool/spec.md#L112-L119), [spec.md](specs/008-vcr-record-replay/spec.md#L74-L86), [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L8)

## Where to Go Next

If this page gave you the map, the natural progression is to see the machinery the migration produced, then the constraints it operates under. Read [Federated Package Topology and Shared Platform Core](6-federated-package-topology-and-shared-platform-core) for how the five packages fit together, then [Hexagonal Port Design and Dependency Inversion in Practice](7-hexagonal-port-design-and-dependency-inversion-in-practice) for why the port is pure Dart. To understand how the deferred native contract is actually enforced at runtime, continue with [Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping) and [Wiring a Platform Adapter and the Unwired-Port Fallback](4-wiring-a-platform-adapter-and-the-unwired-port-fallback). For the process that produced the ten specs, see [Spec-Driven Development: Specs, Plans, Tasks, and TDD Cycle Logs](25-spec-driven-development-specs-plans-tasks-and-tdd-cycle-logs), and for the risks created by the deferred surface — plaintext cassettes and sessions — finish with [Security and Privacy Boundaries: Plaintext Sessions, Cassettes, Redaction Limits](27-security-and-privacy-boundaries-plaintext-sessions-cassettes-redaction-limits).