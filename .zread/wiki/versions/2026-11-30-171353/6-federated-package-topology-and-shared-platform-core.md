This page is about the **shape of the repository as a pub dependency graph**: which packages exist, which direction their edges point, what each one is allowed to own, and how a clean checkout resolves the family locally while a published archive resolves it from pub.dev. It is deliberately not about the mechanics of wiring an adapter at runtime (that is [Wiring a Platform Adapter and the Unwired-Port Fallback](4-wiring-a-platform-adapter-and-the-unwired-port-fallback)), nor about the internals of the envelope's timeout and decoding path ([Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping)). What follows is verifiable from the manifests and sources in the current tree; where the tree's own documentation disagrees with its code, that is called out explicitly rather than smoothed over.

## The Monorepo Is a Directory Convention, Not a Pub Workspace

There is **no root `pubspec.yaml` and no `melos.yaml`** in this repository. The five packages under `packages/` are five independent pub packages, each carrying its own `pubspec.yaml`, its own `analysis_options.yaml` (all five include `package:lints/recommended.yaml`), its own `test/` tree, and its own `example/README.md`. Nothing at the root coordinates them at resolution time; the only root-level coordination is the shell scripts in `scripts/`, which iterate a hard-coded package list. A consequence that surprises developers arriving from a Melos or pub-workspace monorepo: there is no single `dart pub get` that resolves the family, and no single `dart test` that runs it — resolution and testing are per package, which is exactly the loop the local-development page describes.

The second structural fact is that **all five packages are pure Dart packages**. None of the five manifests contains a `flutter:` section, and there are no `android/`, `ios/`, or `macos/` native directories, no Gradle files, and no `.podspec` anywhere in the tree. The word "platform" in `zuraffa_inappwebview_platform` and in the adapter names therefore denotes a **failure taxonomy and a payload contract**, not a native binding: pub's Flutter plugin machinery has nothing to register, and the Kotlin/Swift channel handlers that would eventually sit behind the injected seam do not exist in this repository yet.

Sources: [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L1-L17), [analysis_options.yaml](packages/zuraffa_inappwebview/analysis_options.yaml#L1-L1), [README.md](README.md#L83-L98)

```mermaid
flowchart TD
    APP["zuraffa_inappwebview<br/>app-facing core · 13 src files · 130 tests"]
    PLAT["zuraffa_inappwebview_platform<br/>shared envelope core · 1 src file · 6 tests"]
    AND["zuraffa_inappwebview_android<br/>adapter · 25 tests"]
    IOS["zuraffa_inappwebview_ios<br/>adapter · 25 tests"]
    MAC["zuraffa_inappwebview_macos<br/>adapter · 25 tests"]
    Z["zuraffa ^7.6.1<br/>(external framework)"]

    APP --> Z
    PLAT --> Z
    PLAT -. "declared in pubspec, never imported" .-> APP
    AND --> Z
    IOS --> Z
    MAC --> Z
    AND --> APP
    IOS --> APP
    MAC --> APP
    AND --> PLAT
    IOS --> PLAT
    MAC --> PLAT
```

Sources: [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L11-L13), [pubspec.yaml](packages/zuraffa_inappwebview_platform/pubspec.yaml#L11-L16), [pubspec.yaml](packages/zuraffa_inappwebview_android/pubspec.yaml#L11-L17), [zuraffa_inappwebview_platform.dart](packages/zuraffa_inappwebview_platform/lib/zuraffa_inappwebview_platform.dart#L1-L4)

## Edge Direction: The Shared Core Depends on the App Package

The dependency graph is a **strict three-layer DAG with an unusual edge in it**. The app-facing package depends on nothing in the family — only on `zuraffa`. The shared platform core declares `zuraffa_inappwebview: ^7.6.1` alongside `zuraffa`, and each adapter declares both in-family packages. So the arrow between the core and the app package points **from the shared core toward the app-facing package**, not the other way round. The app package has no compile-time knowledge of the platform core whatsoever: no file under `packages/zuraffa_inappwebview/lib` imports `zuraffa_inappwebview_platform`, and the core is mentioned there only in prose, in the library doc comment.

That declared edge is, at the level of imports, **currently unused**. The platform package's single source file imports `dart:async` and nothing else, and its test imports only its own public entrypoint. The manifest comment states the reason for the constraint in historical terms — the in-family packages were aligned to the app-facing package for the 0.1.0 release after the adapters were left on `^6.3.0`, which made the family unresolvable — so the edge exists to keep the family version-aligned and publishable in order, not because the envelope needs a type from the app package. The **real** coupling in that direction is inverted and lives in the adapters: each adapter's typed exception `implements WebviewException`, the interface the app package defines and matches on, which is what keeps a native failure catchable as its own type *and* as a core failure carrying its code.

Sources: [pubspec.yaml](packages/zuraffa_inappwebview_platform/pubspec.yaml#L11-L16), [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L1-L1), [zuraffa_inappwebview.dart](packages/zuraffa_inappwebview/lib/zuraffa_inappwebview.dart#L1-L11), [android_webview_exception.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_exception.dart#L1-L20), [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L8)

| Package | In-family dependencies | External dependencies | Source files | Role in the graph |
| --- | --- | --- | --- | --- |
| `zuraffa_inappwebview` | none | `zuraffa ^7.6.1` | 13 under `lib/src` | Defines `WebviewPort`, `WebviewService`, usecases, module, and the `WebviewException` interface |
| `zuraffa_inappwebview_platform` | `zuraffa_inappwebview ^7.6.1` | `zuraffa ^7.6.1` | 1 (`platform_webview_envelope.dart`) | Owns the envelope: transport seam, timeout, decode, error mapping |
| `zuraffa_inappwebview_android` | app + platform | `zuraffa ^7.6.1` | 4 | Port implementation, channel, typed exception, register function |
| `zuraffa_inappwebview_ios` | app + platform | `zuraffa ^7.6.1` | 4 | Same four-file contract as Android |
| `zuraffa_inappwebview_macos` | app + platform | `zuraffa ^7.6.1` | 4 | Same four-file contract as Android |

Sources: [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L11-L13), [pubspec.yaml](packages/zuraffa_inappwebview_ios/pubspec.yaml#L11-L17), [pubspec.yaml](packages/zuraffa_inappwebview_macos/pubspec.yaml#L11-L17)

## What the Shared Core Owns, and What It Refuses to Own

The shared platform core is **107 lines in one file**, and its public surface is five `typedef`s plus one class. That minimum is the design: the core owns the *mechanics* that are identical for every platform and refuses everything that must differ. It exports the injected transport seam `ChannelInvoke`, the injected event seam `ChannelEventSource`, a `PlatformExceptionFactory` for building the *calling* adapter's exception, a `PlatformErrorMapper` taxonomy hook, and a `TypedErrorPredicate` so a typed failure thrown inside the transport passes through without double wrapping. `PlatformWebviewEnvelope.call` then applies the timeout, decodes a success payload into a map, converts a native `error` payload through the mapper, and falls back to the adapter's factory for unmapped codes.

What the core **does not** own is equally explicit in the code: it never invents an exception type (`onTyped` is required and supplied by the adapter), it holds no error taxonomy, it does not define the `WebviewPort` interface, and it knows none of the channel method names or argument keys. The per-adapter contribution is therefore tiny and purely declarative — a `recoverableCodes` set plus two constructor references — and all three sets are currently identical: `user_cancelled`, `api_unavailable`, `not_supported`, `timeout`, with every other code, including unknown ones, preserved verbatim as non-recoverable.

Sources: [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L3-L56), [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L98-L106), [android_webview_channel.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_channel.dart#L8-L46), [ios_webview_channel.dart](packages/zuraffa_inappwebview_ios/lib/src/ios_webview_channel.dart#L8-L46), [macos_webview_channel.dart](packages/zuraffa_inappwebview_macos/lib/src/macos_webview_channel.dart#L8-L46)

| Concern | Owner | Evidence |
| --- | --- | --- |
| Transport and event seams (`ChannelInvoke`, `ChannelEventSource`) | platform core | Injected typedefs; the app or native shell supplies the closure |
| Timeout policy (30 s default) and `timeout` failure | platform core | Envelope converts its private sentinel into the adapter's typed failure |
| Payload decoding and `malformed_response` | platform core (envelope) **and** adapter port (typed decoders) | Envelope rejects non-map payloads; the port decodes bytes, cookies, events |
| Exception *type* and recoverability taxonomy | each adapter | `AndroidWebviewException` / `Ios…` / `Macos…` plus `recoverableCodes` |
| Port interface and channel method contract | app-facing package | `WebviewPort` (18 operations) with the contract in its doc comments |
| Service-side lifecycle registry and typed lifecycle failures | app-facing package | `WebviewService` guards before the port is reached |

Sources: [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L5-L97), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L111-L136), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L8-L52)

## Parallel Implementation, Not Inheritance: The Clone Topology

The most consequential property of this topology is that **the three adapters are line-for-line clones of one another, differing only in platform naming**. Normalizing the platform token out of `android_webview_port.dart` and diffing it against the iOS and macOS ports yields nothing but import lines, class names, and exception constructor names (plus a single re-wrapped line in the iOS file); the same holds for the channels, and the adapter test suites are clones too at 487 / 485 / 485 lines. There is **no shared abstract base class** for the port implementation and no shared channel base — the only shared artifacts are the *interface* in the app package and the *envelope* in the platform package.

This is a deliberate trade, and it is worth naming precisely because it determines the cost of every future change. Duplication buys **independence of failure**: a defect or a platform-specific quirk in one adapter is fixed in that adapter without a base-class change rippling into two other platforms, and each adapter's typed exception stays a distinct type that the core can recognize via its own predicate. The cost is **fan-out on contract changes**: `WebviewPort` declares 18 operations, and there are four implementations of it (three adapters plus the exported `UnwiredWebviewPort` placeholder), so any change to the interface or to the channel payload contract is a 4 × 18 edit, mirrored across three adapter test suites.

Sources: [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L1-L23), [ios_webview_port.dart](packages/zuraffa_inappwebview_ios/lib/src/ios_webview_port.dart#L1-L17), [macos_webview_port.dart](packages/zuraffa_inappwebview_macos/lib/src/macos_webview_port.dart#L1-L17), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L199-L304), [android_webview_adapter_test.dart](packages/zuraffa_inappwebview_android/test/android_webview_adapter_test.dart#L1-L46)

| Change | Packages to touch | Why |
| --- | --- | --- |
| Add a platform (e.g. Linux) | new package + all five manifests' neighbours | New adapter package, in-family constraints, publish order, prep script list |
| Add an operation to `WebviewPort` | app package + 3 adapters + placeholder | Four implementations, no shared base to absorb it |
| Change the recoverable-code taxonomy | one adapter | Taxonomy is per-adapter data, not core state |
| Change timeout or decode behaviour | platform core only | Envelope is the single owner of that mechanics |
| Change a native payload key | all three ports + their tests | The contract is restated per adapter |

Sources: [webview_port.dart](packages/zuraffa_inappwebview/lib/src/webview_port.dart#L8-L97), [android_webview_channel.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_channel.dart#L11-L16), [platform_webview_envelope.dart](packages/zuraffa_inappwebview_platform/lib/src/platform_webview_envelope.dart#L58-L96)

## Resolution Topology: Hosted Constraints in Git, Path Overrides for Dev

Every manifest declares its in-family dependencies as **hosted caret constraints** (`zuraffa_inappwebview: ^7.6.1`, `zuraffa_inappwebview_platform: ^7.6.1`), which is what makes each package independently publishable and resolvable from pub.dev. Local development is then repaired by a second, separate file: `pubspec_overrides.yaml`, committed **only in the three adapters**, mapping both in-family packages to their `../` siblings and repeating the fleet-wide `xml: 7.1.0` override. Because pub never archives that file, the published artifacts keep the hosted constraints while a clean checkout builds against *this* tree — the state `scripts/restore_dev_setup.sh` asserts, failing loudly if any of the three overrides files is missing. `pubspec.lock` is gitignored, so resolution is always derived from the manifests plus those overrides rather than from a committed lock.

The asymmetry in that arrangement is easy to miss and worth internalizing: **the platform package has no `pubspec_overrides.yaml`**. Its `zuraffa_inappwebview: ^7.6.1` therefore resolves from pub.dev, not from `packages/zuraffa_inappwebview`, so a local edit to the app-facing package is invisible to the platform package's own resolution. In practice this is harmless today — the core's only test exercises the envelope with locally constructed fakes and imports nothing from the app package — but it means the platform package is the one member of the family that cannot be developed against a dirty sibling.

Sources: [pubspec_overrides.yaml](packages/zuraffa_inappwebview_android/pubspec_overrides.yaml#L1-L8), [restore_dev_setup.sh](scripts/restore_dev_setup.sh#L1-L21), [.gitignore](.gitignore#L1-L5), [PUBLISH.md](PUBLISH.md#L19-L22), [platform_webview_envelope_test.dart](packages/zuraffa_inappwebview_platform/test/platform_webview_envelope_test.dart#L1-L40)

```mermaid
flowchart LR
    subgraph DEV["Clean checkout — dev resolution"]
        OV["adapters' committed pubspec_overrides.yaml"]
        SIB["packages/ siblings<br/>(this tree)"]
        HOST1["pub.dev<br/>zuraffa_inappwebview ^7.6.1"]
        OV --> SIB
        PLAT["platform package<br/>no overrides file"] --> HOST1
    end
    subgraph PUB["Published archive — pub strips overrides"]
        ALL["all five packages keep<br/>hosted ^7.6.1 constraints"]
    end
```

Sources: [pubspec_overrides.yaml](packages/zuraffa_inappwebview_ios/pubspec_overrides.yaml#L1-L8), [pubspec.yaml](packages/zuraffa_inappwebview_platform/pubspec.yaml#L11-L23), [PUBLISH.md](PUBLISH.md#L32-L35)

| Package | `pubspec_overrides.yaml` | What its in-family deps resolve to in a clean checkout |
| --- | --- | --- |
| `zuraffa_inappwebview` | absent (no in-family deps) | n/a — only `zuraffa` from pub.dev |
| `zuraffa_inappwebview_platform` | **absent** | `zuraffa_inappwebview` from pub.dev |
| `zuraffa_inappwebview_android` | present | both siblings from `packages/` |
| `zuraffa_inappwebview_ios` | present | both siblings from `packages/` |
| `zuraffa_inappwebview_macos` | present | both siblings from `packages/` |

Sources: [pubspec_overrides.yaml](packages/zuraffa_inappwebview_macos/pubspec_overrides.yaml#L1-L8), [restore_dev_setup.sh](scripts/restore_dev_setup.sh#L13-L19)

## Version Topology: One Number, One Constraint, One Override

The family follows a **mono-version policy**: all five manifests read `version: 7.6.1`, every `zuraffa` constraint reads `^7.6.1`, and every manifest — plus every overrides file — pins `xml: 7.1.0` under the fleet-wide policy that keeps graphs still pulling the abandoned `minio` resolvable. The bump is mechanical rather than manual: `scripts/prepare_for_publish.sh` iterates the same five-package list, rewrites each `version:` line, and rewrites any in-family `zuraffa_inappwebview:` / `zuraffa_inappwebview_platform:` constraint to `^<version>`, then propagates the root changelog entry into all five package changelogs. Because the manifests are the only source of truth and the lock file is ignored, that single script is sufficient to move the entire topology to a new version.

Publish order is the **topological order of the graph**, encoded twice — as the `PACKAGES_IN_ORDER` array in `scripts/publish.sh` and as the numbered list in `PUBLISH.md` — with the app-facing package first, the platform core second, and the three adapters last. The ordering is not cosmetic: each package's `dart pub publish --dry-run` fails until its hosted in-family dependencies exist on pub.dev, so the order is what makes the dry-runs go green in turn. The release mechanics themselves, including the new-package rate-limit backoff, belong to [Release Pipeline: Version Bumping, Ordered Publish, Changelog Propagation](5-release-pipeline-version-bumping-ordered-publish-changelog-propagation).

Sources: [PUBLISH.md](PUBLISH.md#L8-L15), [PUBLISH.md](PUBLISH.md#L37-L39), [prepare_for_publish.sh](scripts/prepare_for_publish.sh#L26-L35), [publish.sh](scripts/publish.sh#L20-L20), [pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L27-L30)

## Invariants to Preserve When the Topology Grows

Adding a fourth platform is cheap in code and expensive in bookkeeping, because the coordination is entirely convention-based. The code half is the clone: a new package directory with the four-file adapter trio (register, channel, exception, port) plus a test, an `analysis_options.yaml`, and an `example/README.md` for the pub score. The bookkeeping half touches **four places outside the new package**: the new manifest's in-family constraints, a committed `pubspec_overrides.yaml` (without which `restore_dev_setup.sh` fails), the `PACKAGES_IN_ORDER` array in `scripts/publish.sh` together with the numbered list in `PUBLISH.md`, and the package list inside `scripts/prepare_for_publish.sh` so the version bump and changelog propagation reach it.

Two invariants are worth stating as rules, because both are load-bearing and neither is enforced by a tool. First, **the app-facing package must never import the platform core or an adapter** — the graph's direction is what allows the core to be tested with zero native code and zero platform packages present. Second, **a payload-contract change fans out to three ports and three test suites**, so it must be made in one commit across all of them; the clone topology has no mechanism that would surface a partial update other than a failing test in the package you forgot.

Sources: [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L6-L13), [publish.sh](scripts/publish.sh#L59-L90), [prepare_for_publish.sh](scripts/prepare_for_publish.sh#L48-L52), [PUBLISH.md](PUBLISH.md#L8-L14)

## Reading the Packages: Where the Metadata Drifts

Because each package carries its own README and example, the topology's documentation surface is wider than the root README — and parts of it were generated by the scaffolding tool and never updated. The package READMEs still show a wasm-flavoured `InappwebviewService` with `compile`/`call`/`unload` methods, and register functions named `registerAndroidInappwebviewDependencies` over an `AndroidInappwebviewChannel`; the real API is `WebviewService`, `registerAndroidWebviewDependencies`, and `AndroidWebviewChannel`. The root `example/README.md` goes further and shows an `InAppWebView` widget with `onUrlChange` — a rendering surface this headless API deliberately does not have. Treat the manifests and `lib/` as authoritative, and the package READMEs as scaffold residue.

One metadata inconsistency sits exactly on the boundary between topology and DI and is owned in depth elsewhere: `WebviewModule.zuraffaSdkConstraint` returns `'^6.3.0'` while every manifest in the family pins `zuraffa: ^7.6.1`. The gating semantics are covered in [Dependency Injection, Module Registration, and Version Gating](9-dependency-injection-module-registration-and-version-gating); the topology-relevant point is simply that the constraint a module advertises and the constraint a package declares are two independent numbers that this repository currently keeps out of sync.

Sources: [README.md](packages/zuraffa_inappwebview/README.md#L8-L22), [README.md](packages/zuraffa_inappwebview_android/README.md#L12-L27), [example/README.md](example/README.md#L6-L31), [webview_module.dart](packages/zuraffa_inappwebview/lib/src/webview_module.dart#L53-L58), [example/README.md](packages/zuraffa_inappwebview/example/README.md#L1-L13)

## Where to Go Next

With the graph in hand, the natural next step is the design rationale for the seam the graph is built around — [Hexagonal Port Design and Dependency Inversion in Practice](7-hexagonal-port-design-and-dependency-inversion-in-practice) — followed by the envelope contract itself in [Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping). To make the topology concrete on your machine, read [Local Development Loop: Pub Get, Test, Analyze Per Package](3-local-development-loop-pub-get-test-analyze-per-package) and then [Wiring a Platform Adapter and the Unwired-Port Fallback](4-wiring-a-platform-adapter-and-the-unwired-port-fallback). For how the five packages leave the building, see [Release Pipeline: Version Bumping, Ordered Publish, Changelog Propagation](5-release-pipeline-version-bumping-ordered-publish-changelog-propagation), and for why the clone topology stays trustworthy, see [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes).