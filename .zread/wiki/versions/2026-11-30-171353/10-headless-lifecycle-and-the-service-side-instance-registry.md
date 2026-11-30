A headless webview is a browser with no visible user interface — it renders pages, runs JavaScript, and loads cookies entirely in the background, which makes it ideal for scraping and automated testing. Before you can load a single URL, every webview in this package must travel through a strict three-phase lifecycle — **create → run → dispose** — and every step is watched over by a small in-memory bookkeeping structure inside `WebviewService` called the **instance registry**. This page explains what that registry is, how it tracks each webview by its string `id`, and how it converts common lifecycle mistakes (creating the same id twice, using a webview before creating it, disposing something that never existed) into clear, typed errors *before* they ever reach the native platform. By the end you will understand the full journey of a webview id from first `createHeadless` call to final `disposeHeadless` cleanup.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L8-L22), [README.md](README.md#L67-L69)

## The Three-Phase Lifecycle

The lifecycle is deliberately minimal: there is no "pause," no "stop," and no "restart." A webview is either **created** (allocated on the platform but its event loop is not yet running), **running** (its event loop has started and it can load and render pages), or **gone** (disposed and its id freed for reuse). The `WebviewPort` interface — the platform-neutral contract every adapter implements — declares exactly three lifecycle methods, each taking the webview's `id` as its only required argument, which is the shape the service-side registry is built around.

Sources: [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L8-L24)

The diagram below shows the legal transitions. Note that `runHeadless` is a one-way door — there is no "un-run" — and that `disposeHeadless` is legal from *either* the created or the running state, always returning the webview to non-existence and freeing its id.

```mermaid
stateDiagram-v2
    [*] --> Created : createHeadless(id)
    Created --> Running : runHeadless(id)
    Created --> [*] : disposeHeadless(id)
    Running --> [*] : disposeHeadless(id)
```

Each phase exists for a reason. **Create** allocates the native webview and applies its configuration — the `WebviewSettings` object (user agent, JavaScript on/off, incognito mode, and so on) is forwarded to the platform at this moment and only this moment, serialized into channel arguments by `toChannelArgs()`. **Run** starts the webview's event loop so navigation and rendering become possible. **Dispose** stops and releases the native resource; afterwards the service forgets the id entirely, and the same id can be created again from scratch — a guarantee pinned by the test suite as scenario W5.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L26-L52), [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L59-L93), [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L167-L174)

## The Service-Side Instance Registry

The registry itself is almost aggressively simple: two `Set<String>` fields inside `WebviewService`, named `_created` and `_running`, holding the ids of webviews in each state. There is no database, no file, no platform query — the service is the single source of truth, and it is a plain singleton registered through dependency injection, so every consumer in the app sees the same registry. Two read-only getters, `created` and `running`, expose the sets as unmodifiable copies, so outside code can inspect the registry (for example, to verify a webview exists) but can never mutate it behind the service's back.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L11-L22), [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L17-L22)

The registry's power is not in what it stores but in what it *guards*. Every mutating lifecycle method checks the registry first and only then calls the port. `createHeadless` refuses an id that is already in `_created`; `runHeadless` refuses an id that is not created, or one already in `_running`; `disposeHeadless` refuses an id that was never created. Crucially, the id is added to the registry **only after** the port call succeeds — if the platform rejects the create, the registry stays clean and the id remains available.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L26-L52), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L147-L152)

The table below summarizes what each method does to the registry and which typed failure you get when its precondition is violated.

| Method | Registry effect | Precondition checked first | Failure code if violated |
|---|---|---|---|
| `createHeadless(id, settings)` | adds `id` to `_created` | `id` not already in `_created` | `already_created` |
| `runHeadless(id)` | adds `id` to `_running` | `id` in `_created` and not in `_running` | `not_created` or `already_running` |
| `disposeHeadless(id)` | removes `id` from both sets | `id` in `_created` | `not_created` |
| any other operation (load, evaluate, capture…) | none | `id` in `_created` | `not_created` |

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L26-L52), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L188-L196)

That last row deserves emphasis: the private helper `_requireCreated(id)` is called at the top of essentially every other service method — loading URLs, evaluating JavaScript, reading HTML, capturing screenshots, subscribing to navigation or capture streams. It throws a single uniform failure, `not_created`, whenever the id is unknown to the registry. This means a use-after-dispose mistake produces the same clean error as a use-never-created mistake, and in both cases the native platform is never contacted at all.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L54-L79), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L188-L196)

One subtle exception to the "must be running" intuition: screenshots and PDF export are gated on `created`, not `running`. A webview that was created but never run can still be captured — what that yields is platform-defined (a blank page on some platforms) — so the service documents the gate explicitly rather than hiding it. If you need the *rendered* document, run the webview first.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L81-L104)

## Guard Rails: Typed Lifecycle Failures

All lifecycle failures are instances of `WebviewException`, a small typed error carrying a stable string `code`, a human-readable `message`, and a `recoverable` flag. Every lifecycle code is marked `recoverable: false`, which is the service's way of saying "fix your code, not your retry logic" — you cannot recover from a double-create by trying again; you must dispose first or use a different id. Because the codes are stable strings, you can branch on them precisely.

Sources: [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L23)

| Code | Raised when | Recoverable | Typical fix |
|---|---|---|---|
| `already_created` | `createHeadless` called for an id already in the registry | no | dispose the existing webview, or pick a new id |
| `not_created` | any operation on an id that was never created or was already disposed | no | call `createHeadless` first |
| `already_running` | `runHeadless` called for a webview already running | no | running is one-way; dispose and recreate to restart |
| `port_not_wired` | no platform adapter was registered (see below) | no | register the adapter for the running platform |

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L30-L36), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L43-L48), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L188-L196), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L210)

These guards are not theoretical — the test suite pins each one as a named scenario (W1 through W5): W1 verifies that a full create → run → dispose cycle drives the port in exactly that order and leaves both registry sets empty; W2 expects `already_created` on a double create; W3 expects `not_created` for operations before create; W4 expects `already_running` on a double run; W5 verifies that after dispose the id is reusable. If you ever modify the service, these five tests are the contract you must keep green.

Sources: [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L119-L175)

## How the Registry Reaches the Platform

The registry never talks to native code directly — it only ever calls the injected `WebviewPort`. On a real device that port is a platform adapter such as `AndroidWebviewPort`, which forwards each lifecycle call over a typed channel envelope using the *same method names* as the port (`createHeadless`, `runHeadless`, `disposeHeadless`). The sequence below traces one full create-and-run cycle across all four layers.

```mermaid
sequenceDiagram
    participant App
    participant Service as WebviewService
    participant Port as WebviewPort
    participant Native

    App->>Service: createHeadless(id: 'scraper')
    Service->>Service: _created contains 'scraper'? no → proceed
    Service->>Port: createHeadless(id, settings)
    Port->>Native: channel.call('createHeadless', id + settings)
    Native-->>Port: ok
    Port-->>Service: ok
    Service->>Service: _created.add('scraper')
    App->>Service: runHeadless(id: 'scraper')
    Service->>Service: _requireCreated + _running check
    Service->>Port: runHeadless(id)
    Port->>Native: channel.call('runHeadless', id)
    Native-->>Port: ok
    Port-->>Service: ok
    Service->>Service: _running.add('scraper')
```

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L26-L52), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L25-L44)

Notice the ordering guarantee visible in the diagram: the registry is updated **after** the awaited port call returns successfully. This is what makes the "registry stays clean on failure" property real — a native rejection propagates out of `createHeadless` as a typed adapter failure, and the id was never added, so a corrected retry with the same id will pass the guard.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L36-L39), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L26-L34)

## A Complete Session Walkthrough

Putting it together, a minimal headless session is four awaited calls — create, run, work, dispose — exactly as the project README demonstrates. The registry does its job invisibly: every call carries the same `id` string, and the service silently verifies that string against `_created` (and `_running` where relevant) on your behalf.

```dart
final service = engine.di.get<WebviewService>();

await service.createHeadless(id: 'scraper');   // registry: created={scraper}
await service.runHeadless(id: 'scraper');      // registry: running={scraper}
await service.loadUrl(id: 'scraper', url: WebviewUri('https://example.org'));
final html = await service.getHtml(id: 'scraper');

await service.disposeHeadless(id: 'scraper');  // registry: both sets empty
```

Sources: [README.md](README.md#L51-L61)

Two habits will keep you out of trouble. First, **treat the id as a resource handle**: it is the only reference you have to the webview, every method needs it, and after `disposeHeadless` it is dead until you create it again. Second, **dispose in a `finally` block** when a session might fail midway — the registry has no automatic cleanup, so a leaked id stays in `_created` forever and will reject any future `createHeadless` with `already_created`.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L26-L39), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L147-L152)

## What Happens Without an Adapter

The service is usable — and testable — even when no platform adapter has been wired. The module registration in `registerWebview` checks whether a `WebviewPort` is already registered; if none is, it registers a placeholder called `UnwiredWebviewPort` whose every method throws the typed `port_not_wired` failure. The practical effect for beginners: you can resolve `WebviewService` and call `createHeadless` on a fresh project without crashing at startup — you get a precise, actionable error telling you to wire the adapter for your running platform instead of an obscure null-dereference deep inside the call stack.

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L12-L22), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L226)

The same "never override what is already registered" rule is what lets tests inject a fake port: because `registerWebview` defers to any pre-registered `WebviewPort`, the test suite swaps in a recording `FakeWebviewPort` that logs every lifecycle call as a string like `create:w`, making the registry's ordering guarantees directly assertable.

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L13-L16), [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L6-L30)

## The Registry Under the Webview Pool

You rarely drive the registry by hand in production code, because the `WebviewPool` does it for you. When you acquire a session, the pool generates its own ids (`pool-1`, `pool-2`, …) and runs them through the very same `service.createHeadless` and `service.runHeadless` calls, then releases them with `service.disposeHeadless`. The pool even compensates for the registry's strictness: if `runHeadless` fails right after a successful create, it disposes the half-started webview in a helper that deliberately swallows any secondary disposal error so the *original* failure is the one you see. The pool's own concerns — session affinity, caps, TTL eviction — are covered in [Webview Pool: Session Affinity, Caps, TTL, and Serialized Acquire](19-webview-pool-session-affinity-caps-ttl-and-serialized-acquire).

Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L123-L130), [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L215-L228)

## Where to Go Next

You now understand the skeleton every other feature hangs from: a string id, three lifecycle phases, and a registry that says "no" early and precisely. The natural next step is [Typed Value Objects: Validated URIs, Settings, Cookies](11-typed-value-objects-validated-uris-settings-cookies), which explains the `WebviewUri` and `WebviewSettings` values you pass into `createHeadless` and `loadUrl`. From there, [Navigation, HTML Retrieval, and JavaScript Evaluation](12-navigation-html-retrieval-and-javascript-evaluation) covers what you can do once a webview is running, and [Typed Failure Model, Stable Error Codes, and Recoverability](14-typed-failure-model-stable-error-codes-and-recoverability) generalizes the `WebviewException` taxonomy you met here. If you want to see how the service gets registered in the first place, [Dependency Injection, Module Registration, and Version Gating](9-dependency-injection-module-registration-and-version-gating) is the upstream story.