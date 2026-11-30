This page documents the composition layer of `zuraffa_inappwebview`: how the package contributes itself to a consuming app's Zuraffa container, which symbols are registered with which lifetime, why the registration order is a contract rather than a convention, and how the module's declared SDK gate relates to the versions the repository actually resolves against. The scope stops at the container boundary — the port abstraction itself is covered in [Hexagonal Port Design and Dependency Inversion in Practice](7-hexagonal-port-design-and-dependency-inversion-in-practice), and the transport seam behind the port in [Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping).

## The Container Seam: A Guarded Core Function and Three Unguarded Adapter Functions

Dependency injection in this repository is not a framework of its own; it is a thin, deliberate layer over Zuraffa's `GetIt`-backed container. The core package exposes exactly one plain function, `registerWebview(ZuraffaDIContainer di)`, and one `PackageModule` subclass, `WebviewModule`, whose `registerDependencies` simply delegates to that function. The container handle is reached through `di.getIt`, so the module never touches `GetIt` directly — the abstraction stays at the Zuraffa container level while the registration calls use the underlying service locator's API.

The three platform adapters invert the signature: `registerAndroidWebviewDependencies`, `registerIosWebviewDependencies`, and `registerMacosWebviewDependencies` each accept a raw `GetIt` plus two optional named parameters (`channel`, `timeout`) and register the platform's `WebviewPort` implementation. This asymmetry is the whole wiring story in miniature — the core knows about the Zuraffa container abstraction, the adapters know about the locator, and both meet on the same underlying instance.

| Package | Registration entry point | First parameter | Registers | Guarded? |
| --- | --- | --- | --- | --- |
| `zuraffa_inappwebview` | `registerWebview` / `WebviewModule.registerDependencies` | `ZuraffaDIContainer` | `WebviewPort` (fallback), `WebviewService`, 3 usecases | Yes — every symbol |
| `zuraffa_inappwebview_android` | `registerAndroidWebviewDependencies` | `GetIt` | `WebviewPort` → `AndroidWebviewPort` | No |
| `zuraffa_inappwebview_ios` | `registerIosWebviewDependencies` | `GetIt` | `WebviewPort` → `IosWebviewPort` | No |
| `zuraffa_inappwebview_macos` | `registerMacosWebviewDependencies` | `GetIt` | `WebviewPort` → `MacosWebviewPort` | No |

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L12-L35), [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L12-L36), [register.dart](packages/zuraffa_inappwebview_ios/lib/src/register.dart#L12-L36), [register.dart](packages/zuraffa_inappwebview_macos/lib/src/register.dart#L12-L36)

## What Gets Registered, and With Which Lifetime

The registration set is small and the lifetime choices are not arbitrary. `WebviewPort` and `WebviewService` are **lazy singletons**; the three usecases are **factories**. That split follows directly from statefulness: `WebviewService` owns the headless instance registry (the `_created` and `_running` sets) and turns lifecycle mistakes into typed failures, so two instances of it would mean two divergent views of which webviews exist. The usecases, by contrast, hold nothing but a reference to the service and a single `execute` method, so a fresh instance per resolution costs nothing and avoids sharing anything mutable.

```mermaid
graph TD
    subgraph App["Consuming app / ZuraffaEngine"]
        M["WebviewModule.registerDependencies(di)"]
        A["registerAndroidWebviewDependencies(getIt)"]
    end
    subgraph GetIt["GetIt container"]
        P["WebviewPort — lazy singleton"]
        S["WebviewService — lazy singleton"]
        U1["LoadUrlUseCase — factory"]
        U2["EvaluateJavascriptUseCase — factory"]
        U3["SetCookieUseCase — factory"]
    end
    A -->|"registers, unguarded"| P
    M -->|"guarded: only if absent"| P
    M -->|"guarded"| S
    M -->|"guarded"| U1
    M -->|"guarded"| U2
    M -->|"guarded"| U3
    S -->|"constructor arg: port"| P
    U1 -->|"constructor arg: service"| S
    U2 -->|"constructor arg: service"| S
    U3 -->|"constructor arg: service"| S
```

Resolution is therefore a two-hop chain: the usecase resolves the service, the service resolves the port. Because both hops are constructor injection through `GetIt`, a fake port registered before the module runs is automatically the port the service and every usecase end up holding — no override, no re-registration, no test-only branch in production code.

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L12-L35), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L8-L24), [webview_usecases.dart](packages/zuraffa_inappwebview/lib/src/webview_usecases.dart#L20-L73)

## Registration Order Is the Contract: Adapter First, Core Second

Every registration inside `registerWebview` is wrapped in an `isRegistered<T>()` check, and the adapter registrations are not. The consequence is a strict ordering rule with an explicit guarantee on one side and a caller obligation on the other. If the adapter has already claimed the `WebviewPort` slot, the core observes it, skips its own placeholder, and builds the service over the adapter's port. If nothing has claimed the slot, the core installs `UnwiredWebviewPort` and every subsequent call fails with a typed `port_not_wired` error rather than a null dereference at resolve time. Calling the adapter's register function is the app's responsibility and is expected exactly once per container, since nothing in the adapter path checks for an existing registration.

```mermaid
sequenceDiagram
    participant App as Consuming app
    participant Ad as Adapter register fn
    participant C as GetIt container
    participant Mod as WebviewModule
    App->>Ad: registerAndroidWebviewDependencies(getIt, channel: …)
    Ad->>C: registerLazySingleton<WebviewPort>(AndroidWebviewPort)
    App->>Mod: registerPackage(WebviewModule())
    Mod->>C: isRegistered<WebviewPort>() == true
    Note over Mod: placeholder skipped — adapter port wins
    Mod->>C: registerLazySingleton<WebviewService>(port: getIt<WebviewPort>())
    Mod->>C: registerFactory<LoadUrlUseCase / EvaluateJavascriptUseCase / SetCookieUseCase>()
```

Reversing the order does not crash; it degrades. The placeholder is installed first, the adapter's unguarded registration then targets an occupied slot, and the failure surfaces at first use as `port_not_wired` — which is precisely the diagnosable, typed outcome the design prefers over an exception thrown from deep inside a constructor.

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L7-L35), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L213), [webview_module_test.dart](packages/zuraffa_inappwebview/test/webview_module_test.dart#L20-L57)

## Two Layers of "Not Wired", and Why They Fail Differently

The unwired philosophy is applied twice, once per layer, with different codes and different failure mechanics. The core's `UnwiredWebviewPort` raises `port_not_wired` for every operation, including its two stream-returning methods, which throw **synchronously** at the call site. The adapters' placeholder channel raises `channel_not_wired` from inside `invoke`, which means stream-returning operations surface it as a `Stream.error` on `listen` instead. The asymmetry is documented in the code as intentional: the core placeholder fails fast at the call site, matching the service's `_requireCreated` style.

| Failure | Origin | Trigger | Recoverable | Stream behaviour |
| --- | --- | --- | --- | --- |
| `port_not_wired` | `UnwiredWebviewPort` in the core | No `WebviewPort` in the container when `registerWebview` ran | `false` | Throws synchronously |
| `channel_not_wired` | Adapter placeholder channel | Adapter registered without an injected `channel` | `false` | Emitted as stream error |

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L273), [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L17-L35)

## The PackageModule Contract: Identity, Routes, and Delegation

`WebviewModule` implements three members of the Zuraffa `PackageModule` contract and nothing more. `pluginId` returns the package's own name, `zuraffa_inappwebview`, giving the host a stable identity for the contribution. `routes` returns a `const {}` map: this is a headless package with no HTTP surface, so the module contributes zero routes and its only side effect is container population. `registerDependencies` is a one-line delegation to `registerWebview`, which keeps the plain-function path and the module path behaviourally identical — a property the test suite pins explicitly.

| Member | Value | Consequence |
| --- | --- | --- |
| `pluginId` | `'zuraffa_inappwebview'` | Stable host-side identity for the contribution |
| `zuraffaSdkConstraint` | `'^6.3.0'` | Declared SDK gate (see below) |
| `routes` | `const {}` | No HTTP surface contributed |
| `registerDependencies(di)` | `registerWebview(di)` | Identical registrations to the function path |

One documentation caveat is worth stating plainly, because it will otherwise cost a reader an afternoon: the module's own doc comment shows `DarwinWebviewModule()` and `AndroidWebviewModule()` in the bootstrap example, but no such classes exist anywhere in the repository. The adapters ship **functions only** — `register…WebviewDependencies` — and are wired by calling them on the container, not by registering a platform module. Treat the `WebviewModule()` line as the accurate half of that example.

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L37-L65), [zuraffa_inappwebview.dart](packages/zuraffa_inappwebview/lib/zuraffa_inappwebview.dart#L31-L34), [webview_module_test.dart](packages/zuraffa_inappwebview/test/webview_module_test.dart#L46-L57)

## Version Gating: The Declared Constraint and the Resolved One Disagree

Version gating operates on two independent levels, and in this repository they currently tell different stories. The **declared gate** is `WebviewModule.zuraffaSdkConstraint => '^6.3.0'`, a caret constraint meaning `>=6.3.0 <7.0.0`. The **resolved constraint** in every manifest is `zuraffa: ^7.6.1`, meaning `>=7.6.1 <8.0.0`. Under caret semantics these two ranges do not intersect, so a host running the zuraffa version this repository actually resolves against (7.6.1) falls outside the range the module declares. Nothing inside this repository evaluates `zuraffaSdkConstraint` — it is a declaration read by the host engine, which lives outside this tree — so the mismatch produces no local test failure and is invisible to `dart test` or `dart analyze`.

| Package | `version` | `zuraffa` constraint | SDK | Notable overrides |
| --- | --- | --- | --- | --- |
| `zuraffa_inappwebview` | 7.6.1 | `^7.6.1` | `^3.11.0` | `xml: 7.1.0` |
| `zuraffa_inappwebview_platform` | 7.6.1 | `^7.6.1` (+ core `^7.6.1`) | `^3.11.0` | `xml: 7.1.0` |
| `zuraffa_inappwebview_android` | 7.6.1 | `^7.6.1` (+ core/platform `^7.6.1`) | `^3.11.0` | `xml: 7.1.0`, path overrides |
| `zuraffa_inappwebview_ios` | 7.6.1 | `^7.6.1` (+ core/platform `^7.6.1`) | `^3.11.0` | `xml: 7.1.0`, path overrides |
| `zuraffa_inappwebview_macos` | 7.6.1 | `^7.6.1` (+ core/platform `^7.6.1`) | `^3.11.0` | `xml: 7.1.0`, path overrides |

The history explains the shape. The manifests carry a comment recording that the adapters had been left on `^6.3.0`, which made the whole family unresolvable until they were aligned (issue #11), and the changelogs record a mono-version fleet policy under which every package ships at the core's version. The `^6.3.0` in `webview_module.dart` is the surviving trace of that pre-alignment era on the *declaration* side, while the manifests moved to 7.x. If you are auditing version gating, that single line is the one to reconcile.

Sources: [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L53-L59), [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L8-L30), [pubspec.yaml](packages/zuraffa_inappwebview_android/pubspec.yaml#L11-L22), [CHANGELOG.md](CHANGELOG.md#L1-L7), [CHANGELOG.md](CHANGELOG.md#L45-L51)

Development-time resolution is decoupled from the published constraints through committed `pubspec_overrides.yaml` files in the adapter packages, which point the sibling dependencies at local paths. This is what lets a clean checkout resolve the monorepo without a publish round-trip, and it is deliberately excluded from publication.

Sources: [pubspec_overrides.yaml](packages/zuraffa_inappwebview_android/pubspec_overrides.yaml#L1-L7)

## What the Container Does Not Own: Manual Composition

Only the port, the service, and the three MVP usecases are registered. Everything added by later specs is composed by the application through ordinary constructor injection, and the container knows nothing about it. This is a deliberate boundary: those components are stateful, policy-carrying, or host-dependent (artifact sinks, session stores, clocks), and registering them as singletons would force one global policy on what are naturally per-mission or per-feature objects.

| Component | Required constructor dependencies | Container-registered? |
| --- | --- | --- |
| `WebviewPool` | `service`, plus `settings`/`maxLive`/`maxPerDomain`/`idleTtl`/`clock` | No |
| `NavigationTracker` | none required (`dedupWindow`/`mainFrameOnly`/`maxEntries`/`clock` optional) | No |
| `NetworkCaptureManager` | none required (`budget`/`redactAuth` optional) | No |
| `WebViewSessions` | `service`, `store` (`WebviewSessionStore`) | No |
| `VcrRecorder` / `VcrReplayer` | `service`, `webviewId` (+ `cassette` for replay) | No |
| `WebviewAgentTools` | `service`, `pool`, optional `artifactSink` | No |
| `WebviewServiceRecipeDriver` | `service`, `webviewId` | No |

The practical consequence is that the app resolves the service from the container and then constructs the rest itself, keeping policy local to the call site:

```dart
final service = engine.di.get<WebviewService>();
final pool = WebviewPool(service: service, maxLive: 4);
final tools = WebviewAgentTools(
  service: service,
  pool: pool,
  artifactSink: (id, bytes) => myStore.put(id, bytes),
);
final sessions = WebViewSessions(service: service, store: mySessionStore);
```

Two of these components accept an injected `DateTime Function()` clock (`WebviewPool`, `NavigationTracker`), which is the same injection discipline applied to time rather than transport — and the reason their tests are deterministic without a container at all.

Sources: [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L21-L40), [navigation_tracking.dart](packages/zuraffa_inappwebview/lib/src/navigation_tracking.dart#L117-L138), [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L179-L194), [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L70-L91), [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L24-L56), [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L127-L138), [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L139-L145)

## Verification Coverage of the Composition Layer

The composition contract is tested from the core side only. Three cases — labelled W15 through W17 in the suite — pin the default unwired registration, the non-override guarantee for a pre-registered port, and the equivalence of the module path with the function path. Each test resets `GetIt.I` around itself and builds a fresh `ZuraffaDIContainer`, which confirms that the container wrapper and the global locator refer to the same underlying instance.

| Case | Assertion | Mechanism |
| --- | --- | --- |
| W15 | Unwired port registered by default; calls fail typed | `supported()` throws `WebviewException` with code `port_not_wired` |
| W16 | A pre-registered port is never overridden | Fake port registered first; service resolves `same(fake)` |
| W17 | Module registration contributes the same registrations | `WebviewModule().registerDependencies(di)`; usecase resolves the fake's service |

No test in the tree calls `registerAndroidWebviewDependencies` or its iOS/macOS siblings, so the adapters' three-way channel/timeout branch (unwired channel, channel as-is, channel rebuilt with an injected timeout) is verified by inspection rather than by assertion. The adapter suites exercise `AndroidWebviewPort` and friends directly over scripted channels, bypassing registration entirely.

Sources: [webview_module_test.dart](packages/zuraffa_inappwebview/test/webview_module_test.dart#L7-L58), [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L27-L38), [register.dart](packages/zuraffa_inappwebview_android/lib/src/register.dart#L17-L35)

## Reading Order

Continue into the runtime behaviour of the registered service in [Headless Lifecycle and the Service-Side Instance Registry](10-headless-lifecycle-and-the-service-side-instance-registry), then the usecase layer in [Navigation, HTML Retrieval, and JavaScript Evaluation](12-navigation-html-retrieval-and-javascript-evaluation). For the transport that the registered port ultimately drives, read [Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping); for how the pieces are tested without a container, read [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes). The release mechanics that keep the version constraints coherent across the family are in [Release Pipeline: Version Bumping, Ordered Publish, Changelog Propagation](5-release-pipeline-version-bumping-ordered-publish-changelog-propagation).