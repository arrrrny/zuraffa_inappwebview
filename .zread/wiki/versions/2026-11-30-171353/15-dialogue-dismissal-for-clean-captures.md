Real pages arrive cluttered: cookie banners slide in, chat widgets dock to a corner, and sticky navbars ride the viewport edge. Any screenshot or PDF export taken over that clutter is compromised. This page documents how the zuraffa headless webview removes those overlays for **clean captures** — a typed opt-in setting, a canonical pure-Dart script evaluated through the existing JavaScript port, and a best-effort service operation with an optional retry window for late-loading overlays. The scope is deliberately narrow: it delivers the Dart-side contract and behavior, leaving native auto-apply on load as a follow-up once a navigation event stream exists.

Sources: [spec.md](specs/002-dismiss-dialogues/spec.md#L1-L14), [dialogue_dismiss.dart](packages/zuraffa_inappwebview/lib/src/dialogue_dismiss.dart#L1-L10)

## The Three-Piece Design

Dialogue dismissal is not a single mechanism but three cooperating pieces, each answering a different question. The **setting** answers "did the caller opt in?" and rides the platform envelope like every other setting. The **script** answers "what exactly gets hidden, and how reversibly?" as a canonical, reviewable JS payload. The **service operation** answers "when and how many times does the script run, and what happens when the platform misbehaves?" This separation is what keeps the feature testable in pure Dart without a native runtime, and it is why the port contract gains no new method — dismissal reuses the existing `evaluateJavascript` operation.

```mermaid
flowchart TD
    A["WebviewSettings.dismissDialogues\n(bool, default false)"] -->|serialized in toChannelArgs| B["Platform envelope\n'dismissDialogues': bool"]
    C["Caller: service.dismissDialogues(id, policy)"] --> D{"_requireCreated(id)"}
    D -->|not created| E["WebviewException 'not_created'"]
    D -->|created| F["Retry loop: policy.attempts"]
    F --> G["port.evaluateJavascript\n(source = DialogueDismissScript.source)"]
    G -->|throws Exception or Error| H["Swallowed — best-effort"]
    G -->|ok| I["Overlay hidden, roots reset"]
    J["DialogueDismissScript.source"] --> G
    K["DialogueDismissPolicy\n(attempts, delay)"] --> F
```

Sources: [plan.md](specs/002-dismiss-dialogues/plan.md#L57-L77), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L122-L145)

## The Typed Setting: Opt-In by Default

The contract seam is `WebviewSettings.dismissDialogues`, a `bool` that defaults to `false`. Because it is part of `toChannelArgs()`, it is **always present** in the serialized settings map — the native side and the channel contract see the key regardless of its value, so no adapter change is required (adapters forward settings verbatim). The default of `false` is a hard guarantee: with default configuration, no DOM modification ever happens unless the caller explicitly opts in. This makes the setting the single point every downstream consumer — native auto-apply, agent loops, session recipes — reads to decide whether dismissal is permitted.

| Aspect | Value | Notes |
|---|---|---|
| Type | `bool` | Typed subset setting, not the raw firehose |
| Default | `false` | No DOM mutation without opt-in |
| Serialization | `'dismissDialogues': dismissDialogues` | Always present in channel args |
| Consumer | `WebviewService.dismissDialogues` | Native auto-apply is a documented follow-up |

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L68-L93), [spec.md](specs/002-dismiss-dialogues/spec.md#L18-L37)

## The Canonical Script: Hide, Don't Remove

The heart of the feature is `DialogueDismissScript.source`, a `const` string holding the canonical JS payload. Its central design decision is **hiding rather than removing**: matched elements get `display: none` via `setProperty`, never `.remove()`. This is deliberate reversibility — a retry can still restore a hidden element, whereas removal is destructive and could erase a content-bearing container. The reason removal is dangerous is concrete: an SPA root is frequently `position: fixed`, so a naive "remove all fixed elements" pass would blank the entire page.

The script also protects the two document roots. `documentElement` and `body` are explicitly skipped during the hiding pass because either may legitimately compute to `fixed` — the common `body { position: fixed }` scroll-lock sits behind modals. Hiding a root would blank the capture *while still reporting a positive count*, the worst kind of silent failure. Instead of hiding them, the script **resets** `overflow` and `margin` on both roots to empty strings, clearing scrollbar and margin artifacts. A subtle correctness detail: matches are collected into a `doomed` array in a first pass *before* any style mutation, so `getComputedStyle` is never interleaved with the mutations it would otherwise observe. The entire body is wrapped in `try/catch` returning `0` on failure, and it touches only the top-level document — it never references `frames`, `iframe`, or `contentWindow`.

```mermaid
flowchart LR
    A["querySelectorAll('*')"] --> B["First pass: collect matches"]
    B --> C{"el is documentElement or body?"}
    C -->|yes| B
    C -->|no| D{"computed position\nfixed or sticky?"}
    D -->|yes| E["push to doomed[]"]
    D -->|no| B
    E --> F["Second pass: setProperty display:none"]
    F --> G["Reset overflow/margin\non documentElement + body"]
    G --> H["return removed count"]
```

Sources: [dialogue_dismiss.dart](packages/zuraffa_inappwebview/lib/src/dialogue_dismiss.dart#L12-L56), [spec.md](specs/002-dismiss-dialogues/spec.md#L107-L123)

## The Service Operation: Best-Effort by Contract

`WebviewService.dismissDialogues({required id, policy})` is the facade operation callers invoke. It first calls `_requireCreated(id)`, which throws a typed, non-recoverable `not_created` failure for any id that was never created — dismissal is a no-op-safe typed operation, not a silent one. Once the id is validated, it runs a retry loop bounded by `policy.attempts`, inserting `policy.delay` between attempts (but not before the first). Each attempt evaluates `DialogueDismissScript.source` through the port.

The defining behavior is **error swallowing**. The `try/catch` around the port call catches everything — both `Exception` and `Error` subtypes. This is intentional and was hardened deliberately: a mis-wired port can throw `StateError` or a `TypeError` out of an adapter decode path, and an earlier `on Exception` guard would have let those `Error` subclasses escape. Because dismissal is best-effort, neither an `Exception` nor an `Error` may ever propagate to the caller or break the webview. The operation completes normally regardless of what the platform raises.

| Condition | Behavior | Typed outcome |
|---|---|---|
| Unknown id | `_requireCreated` throws before any evaluation | `WebviewException('not_created')` |
| Port raises `Exception` | Caught and swallowed | Completes normally |
| Port raises `Error` (e.g. `StateError`) | Caught and swallowed | Completes normally |
| Default policy | Exactly one evaluation | Completes normally |
| `attempts: 3` | Three evaluations, delay between | Completes normally |

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L125-L145), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L188-L196)

## The Retry Policy: A Window for Late Overlays

Real pages inject their cookie banner seconds after load. `DialogueDismissPolicy` gives callers a retry window for exactly this case. It exposes `attempts` (default `1`, clamped to a minimum of `1` in the initializer so `attempts: 0` still yields one honest attempt) and `delay` (default `Duration.zero`). The default policy is a single attempt — retries are opt-in, keeping the honest default while making captures reliable when a page loads overlays late. Because the service re-evaluates the same canonical script per attempt, a late overlay that lands inside the window is caught by a subsequent pass.

Sources: [dialogue_dismiss.dart](packages/zuraffa_inappwebview/lib/src/dialogue_dismiss.dart#L58-L69), [spec.md](specs/002-dismiss-dialogues/spec.md#L81-L99)

## How It Is Verified

The feature is pinned by a golden-copy test strategy that treats the shipped script as a **behavior contract**. The test file duplicates the canonical source as `_goldenDismissSource` and compares after whitespace normalization, so any semantic edit to the payload must be a conscious, reviewable diff in two places. Beyond the golden pin, targeted assertions lock the exact hiding condition (`pos === 'fixed' || pos === 'sticky'`, rejecting a no-op `&&` dismisser), the root-skip guard, the reversibility guarantee (`setProperty('display', 'none')` present, `.remove()` absent), and the no-recursion guarantee (no `frames`/`iframe`/`contentWindow`). A behavioral harness executes the payload under a real Node.js engine against a minimal fake DOM — one `fixed`, one `sticky`, one `static` node plus dirty roots — proving the payload actually hides the right elements and resets the roots, and skipping cleanly when Node is absent. The service-level tests use a `RecordingWebviewPort` that records every evaluated source and can be scripted to throw, verifying the single-evaluation default, the `not_created` failure, the swallowing of both `Exception` and `Error`, and the attempt-count/delay behavior.

Sources: [dialogue_dismiss_test.dart](packages/zuraffa_inappwebview/test/dialogue_dismiss_test.dart#L8-L58), [dialogue_dismiss_test.dart](packages/zuraffa_inappwebview/test/dialogue_dismiss_test.dart#L181-L317)

## Where to Go Next

Dialogue dismissal produces the clean page that the capture features then consume. Continue to [Screenshot and PDF Export with Binary Payload Handling](16-screenshot-and-pdf-export-with-binary-payload-handling) to see how the cleaned page becomes a PNG, JPEG, or PDF artifact. For the typed settings and value objects that carry the `dismissDialogues` flag, see [Typed Value Objects: Validated URIs, Settings, Cookies](11-typed-value-objects-validated-uris-settings-cookies). To understand the `evaluateJavascript` port operation the script rides on, read [Navigation, HTML Retrieval, and JavaScript Evaluation](12-navigation-html-retrieval-and-javascript-evaluation), and for the typed `not_created` failure model see [Typed Failure Model, Stable Error Codes, and Recoverability](14-typed-failure-model-stable-error-codes-and-recoverability).