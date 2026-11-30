A **session recipe** is a named, ordered recording of a user flow — main-frame url visits interleaved with taps on CSS selectors — that can be replayed later against any scriptable surface. This page covers the pure-Dart record/replay core shipped in `session_recipes.dart`: the sealed step model, the `RecipeRecorder` that observes navigation events, the `replay` driver loop with progress and captured failures, and the `WebviewServiceRecipeDriver` that adapts the recipe vocabulary onto the existing `WebviewService` without widening the port contract. The design is deliberately small: recording is the artifact, replay is the value, and neither requires a new platform operation.

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L1-L3), [plan.md](specs/007-session-recipes/plan.md#L5-L11)

## The Shape of a Recipe

The feature is four cooperating pieces plus one value object, and the dependency direction is strictly one-way: the recorder produces a recipe, the recipe is consumed by the replay loop, and the loop talks only to a `RecipeDriver` interface. That indirection is what makes a recorded flow portable across surfaces — a real webview today, a scripted test double in CI, or a cassette-backed surface later.

```mermaid
flowchart LR
    Events["WebviewNavigationEvent stream"] --> Recorder["RecipeRecorder"]
    Taps["recordTap(selector)"] --> Recorder
    Recorder -->|"finish()"| Recipe["SessionRecipe name + steps"]
    Recipe --> Replay["replay recipe, driver"]
    Progress["onProgress"] --- Replay
    Replay --> Driver["RecipeDriver loadUrl / tap"]
    Driver --> Service["WebviewServiceRecipeDriver"]
    Service --> Svc["WebviewService"]
    Replay -->|"never throws"| Result["ReplayResult"]
```

| Symbol | Kind | Responsibility |
|---|---|---|
| `RecipeStep` | sealed class | Base for the two step variants; exhaustive `switch` in replay |
| `RecipeUrlStep` | step | A completed main-frame navigation, payload `url` (String) |
| `RecipeTapStep` | step | A tap, payload `selector` (String) |
| `SessionRecipe` | value object | `{name, steps}`, const-constructible, frozen by `finish()` |
| `RecipeRecorder` | recorder | `attach` / `detach` / `handleEvent` / `recordTap` / `finish` |
| `RecipeDriver` | interface | `loadUrl(Uri)` + `tap(selector)` — the only replay dependency |
| `replay` | free function | Sequential drive with progress and captured failures |
| `ReplayProgress` / `ReplayResult` | value objects | Zero-based step index of total; completion or failure detail |
| `WebviewServiceRecipeDriver` | driver | Service-backed adapter over `WebviewService` |

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L12-L43), [plan.md](specs/007-session-recipes/plan.md#L20-L27)

The sealed step list is the extension point. Because `RecipeStep` is sealed, replay's `switch` is exhaustive at compile time, and the spec's deferred ideas — signal matching, cookie/session snapshots, selector-candidate scoring — can be added as new variants without touching the recorder's contract.

Sources: [spec.md](specs/007-session-recipes/spec.md#L95-L116)

## Recording: Turning Events into Steps

`RecipeRecorder` is constructed with a name and accumulates steps in a private list. `attach(id, events)` subscribes to a webview's navigation stream under that id, replacing any prior subscription for the same id; `detach(id)` cancels the subscription but keeps the steps accumulated so far; `finish()` returns a `SessionRecipe` holding a **copy** of the step list, so the frozen recipe is immune to later recording.

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L45-L64), [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L79-L80)

The filtering rule is a single predicate and it is the whole noise policy: only events whose phase is `completed` **and** whose `isMainFrame` is true become url steps. `started` transitions, `failed` transitions, and sub-frame events are dropped, which is what keeps a recipe a clean sequence of landings rather than a trace of every network transition.

```mermaid
flowchart TD
    A["Navigation event arrives"] --> B{"phase == completed?"}
    B -- "no" --> X["dropped"]
    B -- "yes" --> C{"isMainFrame?"}
    C -- "no" --> X
    C -- "yes" --> D["append RecipeUrlStep(url)"]
    E["recordTap(selector)"] --> F["append RecipeTapStep(selector)"]
```

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L66-L77), [spec.md](specs/007-session-recipes/spec.md#L33-L44)

```dart
final recorder = RecipeRecorder(name: 'buy-flow');
recorder.attach('w', service.navigationEvents(id: 'w'));
// ... the agent drives the page; completed main-frame visits land as url steps ...
recorder.recordTap('#buy');
final recipe = recorder.finish();
recorder.detach('w');
```

Taps are recorded **explicitly** by the caller — there is no native tap interception in this build — so the recorder and the actor must agree on the order in which things happened. Because taps and url steps share one list, interleaving is preserved exactly: `url A`, `tap '#buy'`, `url B` replays in that order.

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L55-L59), [spec.md](specs/007-session-recipes/spec.md#L19-L41)

One asymmetry is worth knowing before you attach a recorder to a live port: `RecipeRecorder.attach` installs no `onError` handler, unlike `NavigationTracker.attach`, which stores stream errors for later inspection. A port stream that can emit `Stream.error` (for example the unwired-channel `channel_not_wired` case) will therefore surface as an unhandled async error rather than a recorded one. If your surface can error, either attach your own error handling upstream or use the tracker for diagnostics and the recorder purely for steps.

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L55-L59), [navigation_tracking.dart](packages/zuraffa_inappwebview/lib/src/navigation_tracking.dart#L153-L163), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L139-L163)

## Replaying: Driving a Flow Step by Step

`replay` is a top-level function, not a class: it takes the recipe, a driver, and an optional `onProgress` callback, then walks the steps in order. Each url step becomes `driver.loadUrl(Uri.parse(url))` and each tap step becomes `driver.tap(selector)`. Progress is reported **before** each step executes, with a zero-based `stepIndex` and the `total` step count, so a consumer can render "step 2 of 3" without knowing the recipe's length in advance.

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L106-L124)

```mermaid
flowchart TD
    S["start: total = steps.length"] --> L{"i < total?"}
    L -- "no" --> OK["ReplayResult completed, stepsDriven = total"]
    L -- "yes" --> P["onProgress(stepIndex = i, total)"]
    P --> T{"step variant"}
    T -- "url" --> U["await driver.loadUrl(Uri.parse(url))"]
    T -- "tap" --> K["await driver.tap(selector)"]
    U --> C{"threw?"}
    K --> C
    C -- "no" --> N["i = i + 1"] --> L
    C -- "yes" --> F["ReplayResult failed, stepsDriven = i, failedStep = i, error"]
```

The failure contract is the important part: **replay never throws**. A driver exception at step *k* is caught and converted into a failed `ReplayResult` carrying `failedStep: k`, `stepsDriven: k` (the steps that fully completed before the failure), and the original error object. Steps before *k* were genuinely driven — the result is honest partial progress, not a rollback. Two subtleties follow from the code: `Uri.parse` happens inside the `try`, so a malformed recorded url is reported as a failed step rather than crashing the replay; and `onProgress` is invoked **outside** the `try`, so a throwing progress callback is the one thing that can propagate out of `replay`.

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L114-L135), [spec.md](specs/007-session-recipes/spec.md#L47-L72)

| Field | Type | Meaning |
|---|---|---|
| `completed` | `bool` | True only when every step was driven without error |
| `stepsDriven` | `int` | Steps fully executed; equals `failedStep` on failure, `total` on success |
| `failedStep` | `int?` | Zero-based index of the step that threw; null on success |
| `error` | `Object?` | The original thrown object, unwrapped and untyped by design |

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L91-L104)

A custom driver is the whole replay surface — two methods, no inheritance, no port:

```dart
class ScriptedDriver implements RecipeDriver {
  final List<String> calls = [];
  @override
  Future<void> loadUrl(Uri url) async => calls.add('load:$url');
  @override
  Future<void> tap(String selector) async => calls.add('tap:$selector');
}

final result = await replay(recipe, ScriptedDriver(), onProgress: (p) {
  print('step ${p.stepIndex + 1}/${p.total}');
});
```

Sources: [session_recipes_test.dart](packages/zuraffa_inappwebview/test/session_recipes_test.dart#L139-L155)

## The Service-Backed Driver

`WebviewServiceRecipeDriver` binds a recipe to one live webview by holding a `WebviewService` and a `webviewId`. It adds no new capability — it rides the two operations that already exist. `loadUrl` wraps the recorded string in `WebviewUri`, so scheme validation (`http`, `https`, `about:blank` only) and parse errors become typed `WebviewException`s before the port is touched; `tap` evaluates a canonical click script through `evaluateJavascript`.

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L137-L152), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L54-L74), [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L7-L40)

| Recipe step | Driver call | Service call | Port call |
|---|---|---|---|
| `RecipeUrlStep(url)` | `loadUrl(Uri)` | `service.loadUrl(id, WebviewUri)` | `port.loadUrl(id, url, headers)` |
| `RecipeTapStep(selector)` | `tap(selector)` | `service.evaluateJavascript(id, source)` | `port.evaluateJavascript(id, source)` |

The tap script is worth reading closely, because it is the only place where selector text crosses into JavaScript:

```dart
'(() => { const el = document.querySelector('
'${jsonEncode(selector)});'
' if (!el) return false; el.click(); return true; })()'
```

`jsonEncode` is the encoder of record: it escapes quotes, backslashes, and newlines alike, so a Tailwind-style escape (`.sm\:flex`), a trailing backslash, and an embedded quote all survive the trip intact. A missing element returns `false` instead of calling `null()`, which keeps the failure mode a quiet no-op rather than a TypeError — the driver surface stays typed, and a replay that "succeeds" against a page where the selector never matched is a signal the caller must interpret from the page, not from an exception.

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L154-L163), [session_recipes_test.dart](packages/zuraffa_inappwebview/test/session_recipes_test.dart#L120-L134)

## Failure, Noise, and Edge Cases

| Symptom | Cause | Handling |
|---|---|---|
| Recipe has fewer url steps than expected | Events were `started`/`failed`, or sub-frame (`isMainFrame: false`) | Only completed main-frame visits are steps; inspect the raw stream |
| Recorder attached after the flow began | `attach` only sees events after subscription | Attach before driving the page |
| Unhandled async error after `attach` | The recorder installs no `onError`; the port stream can error | Handle errors upstream, or pair with `NavigationTracker` for diagnostics |
| Replay fails at step 0 with `invalid_uri` / `unsupported_scheme` | Recorded url is not http/https/`about:blank` | `WebviewUri` rejects it inside the `try`; read `result.error` |
| Tap appears to do nothing | Selector not present; script returns `false` | No throw by design; verify the page state |
| `stepsDriven` < `total` | Driver threw at index `stepsDriven` | `failedStep` names the step; earlier steps were driven |
| No progress callback after the last step | Progress fires before each step only | Completion is conveyed by `ReplayResult.completed` |

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L66-L77), [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L114-L135), [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L12-L38)

## What Recipes Deliberately Do Not Do

Recipes record **navigation and taps only**. There is no cookie or session snapshot in a recipe, no network traffic, and no automatic tap capture — those belong to other primitives, and the sealed step list is explicitly forward-compatible with zikzak's richer model (signal matching, selector-candidate scoring, snapshot models) should a variant ever be needed. For deterministic offline replay of *responses* rather than *actions*, the cassette layer is the right tool; for carrying authenticated state between runs, the portable-session store is.

Sources: [spec.md](specs/007-session-recipes/spec.md#L109-L116), [cycle-log.md](specs/007-session-recipes/tdd/cycle-log.md#L29-L35)

## Try It: Record, Then Replay

```mermaid
flowchart LR
    A["1. createHeadless + runHeadless"] --> B["2. attach recorder to navigationEvents"]
    B --> C["3. drive page, recordTap as you go"]
    C --> D["4. finish + detach"]
    D --> E["5. replay against a fresh webview"]
```

1. Create and run the source webview through `WebviewService`, then attach a `RecipeRecorder` to its navigation stream.
2. Drive the page and call `recordTap(selector)` at each tap, in the order the taps occur.
3. Call `finish()` to freeze the `SessionRecipe`, then `detach` the recorder.
4. Create a fresh webview and construct a `WebviewServiceRecipeDriver` bound to its id.
5. `await replay(recipe, driver, onProgress: ...)`, then branch on `result.completed` and report `failedStep` / `error` when it is false.

Sources: [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L45-L81), [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L137-L164)

## Where to Go Next

- [Navigation Tracking, Deduplication, and URL Cycle Detection](17-navigation-tracking-deduplication-and-url-cycle-detection) — the event stream the recorder observes, and the tracker that does install stream-error handling.
- [Headless Lifecycle and the Service-Side Instance Registry](10-headless-lifecycle-and-the-service-side-instance-registry) — the `createHeadless` / `runHeadless` preconditions the service driver depends on.
- [Navigation, HTML Retrieval, and JavaScript Evaluation](12-navigation-html-retrieval-and-javascript-evaluation) — the two service operations the driver rides.
- [Typed Value Objects: Validated URIs, Settings, Cookies](11-typed-value-objects-validated-uris-settings-cookies) — `WebviewUri` scheme validation in detail.
- [VCR Cassettes: Deterministic Offline Record and Replay](21-vcr-cassettes-deterministic-offline-record-and-replay) — replaying responses instead of actions.
- [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes) — the recording fake driver and fake port pattern used to verify all of this offline.