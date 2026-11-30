Releasing this repository means moving **five federated Dart packages** from one shared version number to pub.dev in a dependency-respecting order, with a single root changelog entry fanned out into every package changelog. The pipeline is four shell scripts and one policy document: `prepare_for_publish.sh` mutates the tree, `publish.sh` walks the packages in order, `push_to_master.sh` closes the git side, and `restore_dev_setup.sh` asserts that nothing needs converting back. This page documents the mechanics of each stage, the reasoning behind the publish order, the rate-limit backoff that keeps a first-ever family publish from dying half-done, and the changelog propagation rules — including the drift those rules produce in the committed files.

Sources: [PUBLISH.md](PUBLISH.md#L1-L22), [scripts/prepare_for_publish.sh](scripts/prepare_for_publish.sh#L1-L24)

## The Four-Stage Pipeline

Before reading the stages, one framing fact: **every package in the zuraffa fleet shares one version number**. There is no per-package semantic versioning here. A bump is a fleet event, and the repo's own policy adds a second obligation — the install guide in `README.md` must be moved to the release version in the same change. The current tree sits at `7.6.1` in all five pubspecs, and the root changelog's top entry is the fleet-wide `7.6.1` note about pana score improvements.

```mermaid
flowchart TD
    A["Author ## &lt;version&gt; entry at TOP<br/>of root CHANGELOG.md"] --> B["prepare_for_publish.sh &lt;version&gt;<br/>branch + bump 5 pubspecs + fan out changelog + commit"]
    B --> C["git push origin publish-&lt;version&gt;"]
    C --> D["publish.sh<br/>per package: dry-run, publish, wait propagation"]
    D --> E["push_to_master.sh -f<br/>merge --no-ff, tag, push, delete branch"]
    E --> F["pub.dev: family live at one version"]
```

The diagram is a strict left-to-right contract: each stage consumes the committed output of the previous one, and stage 2 refuses to start on a dirty tree. The publish branch `publish-<version>` is the unit of work that ties stages 2 through 4 together — the version is encoded in the branch name, and stage 4 recovers it by stripping the prefix rather than reading any file.

Sources: [PUBLISH.md](PUBLISH.md#L24-L39), [scripts/push_to_master.sh](scripts/push_to_master.sh#L7-L9)

## Stage 1 — Pre-Publish: One Version Across Five Pubspecs

`prepare_for_publish.sh` is the only stage that edits files. It resolves the version from its first argument, or — when invoked with no arguments — reads `version:` straight out of the app-facing package's pubspec, so the script can be run as a no-arg "re-prepare" against the current tree. Whatever the source, the value must match `^[0-9]+\.[0-9]+\.[0-9]+$`; prerelease and build-suffix semver are rejected outright. Two guards run before any mutation: the working tree must be clean, and the branch `publish-<version>` must not already exist.

Sources: [scripts/prepare_for_publish.sh](scripts/prepare_for_publish.sh#L8-L24)

The bump itself is a `sed` loop over a hardcoded five-package list. For each package it rewrites the `version:` line and then aligns the in-family caret constraints to `^<version>` — but only on lines that already declare `zuraffa_inappwebview:` or `zuraffa_inappwebview_platform:` with a caret, so an unrelated dependency is never touched. The in-place flag is `-i.bak` with the backup file removed immediately after, a deliberate portability choice: bare `-i ''` is macOS-only and GNU `sed` fails on it.

| Order | Package | Role in the family | In-family hosted constraints after bump |
|---|---|---|---|
| 1 | `zuraffa_inappwebview` | App-facing API: ports, service, usecases, `WebviewModule` | none (only `zuraffa: ^<version>`) |
| 2 | `zuraffa_inappwebview_platform` | Shared channel-envelope core | `zuraffa_inappwebview: ^<version>` |
| 3 | `zuraffa_inappwebview_android` | Android adapter | app + platform, both `^<version>` |
| 4 | `zuraffa_inappwebview_ios` | iOS adapter | app + platform, both `^<version>` |
| 5 | `zuraffa_inappwebview_macos` | macOS adapter | app + platform, both `^<version>` |

That table is the whole reason the list is ordered and the reason the same literal array appears in three scripts: publish order, test fixture order, and bump order must agree, and each of them hardcodes the sequence rather than deriving it.

Sources: [scripts/prepare_for_publish.sh](scripts/prepare_for_publish.sh#L26-L35), [packages/zuraffa_inappwebview_android/pubspec.yaml](packages/zuraffa_inappwebview_android/pubspec.yaml#L11-L17), [packages/zuraffa_inappwebview_platform/pubspec.yaml](packages/zuraffa_inappwebview_platform/pubspec.yaml#L14-L17), [packages/zuraffa_inappwebview_macos/pubspec.yaml](packages/zuraffa_inappwebview_macos/pubspec.yaml#L14-L17)

The stage ends with `git add -A` and a single commit titled `Prepare for publishing version <version>`. Nothing is pushed and nothing is published — the operator pushes the branch manually as step 3 of the documented workflow.

Sources: [scripts/prepare_for_publish.sh](scripts/prepare_for_publish.sh#L54-L57), [PUBLISH.md](PUBLISH.md#L26-L30)

## Changelog Propagation: The Root Entry Is the Single Source

Propagation is an **awk extraction plus a guarded prepend**, and its contract is asymmetric: the root `CHANGELOG.md` is authoritative, the five package changelogs are derived copies. The extractor scans for the first `## ` heading matching the version, prints from there until the next `## ` heading, and stops. If nothing matches, the script does not fail — it synthesizes a minimal entry from the last commit subject, which is why the documentation insists the root entry be written *before* running the script.

Sources: [scripts/prepare_for_publish.sh](scripts/prepare_for_publish.sh#L37-L47), [PUBLISH.md](PUBLISH.md#L26-L27)

Each package file is then rewritten as `entry + blank line + original content`, but only if it does not already contain a `## <version>` heading. That guard makes the script re-runnable, and it also means **a corrected root entry will not refresh an already-propagated package copy** — if you edit the release notes after preparing, the packages keep the first version of the text. Two precision notes on the extraction: the version is interpolated into an awk regular expression, so its dots behave as wildcards rather than literals, and the prepend always lands at the very top of the file, above any pre-existing `# Changelog` H1.

The committed files show both behaviours. The Android adapter changelog opens with the propagated `## 7.6.1` entry, then the legacy `# Changelog` header, then `## 7.3.2`, then `## 0.1.0` — an H1 stranded mid-file by repeated prepending. The app-facing package changelog carries two separate `## 0.1.0` sections for the same reason: one written by hand under the legacy header, one prepended later.

Sources: [scripts/prepare_for_publish.sh](scripts/prepare_for_publish.sh#L48-L52), [packages/zuraffa_inappwebview_android/CHANGELOG.md](packages/zuraffa_inappwebview_android/CHANGELOG.md#L1-L14), [packages/zuraffa_inappwebview/CHANGELOG.md](packages/zuraffa_inappwebview/CHANGELOG.md#L1-L31), [CHANGELOG.md](CHANGELOG.md#L1-L3)

## Stage 2 — Ordered Publish and Why the Order Is Not Cosmetic

The publish order is a **hosted-dependency constraint, not a preference**. The adapters declare `zuraffa_inappwebview` and `zuraffa_inappwebview_platform` as ordinary hosted dependencies with caret constraints, so `dart pub publish --dry-run` on an adapter cannot succeed until those versions exist on pub.dev. Publishing in order turns that from a blocker into a sequence: each dry-run goes green in turn as its prerequisites appear.

```mermaid
flowchart LR
    APP["zuraffa_inappwebview"] --> PLAT["zuraffa_inappwebview_platform"]
    APP --> AND["android"]
    APP --> IOS["ios"]
    APP --> MAC["macos"]
    PLAT --> AND
    PLAT --> IOS
    PLAT --> MAC
```

Read the arrows as "must already be on pub.dev". The graph is a shallow two-level DAG, and the linear array `PACKAGES_IN_ORDER` is one valid topological sort of it — app, platform core, then the three adapters. The script does not compute the sort; it trusts the array, which is why the same array is duplicated in the test fixture.

Sources: [PUBLISH.md](PUBLISH.md#L8-L15), [PUBLISH.md](PUBLISH.md#L34-L35), [scripts/publish.sh](scripts/publish.sh#L20-L20), [packages/zuraffa_inappwebview_ios/pubspec.yaml](packages/zuraffa_inappwebview_ios/pubspec.yaml#L15-L17)

Per package, the loop reads the version from that package's own pubspec, checks whether **that exact version** is already on pub.dev and skips if so, detects whether the package name is registered at all, then runs `dart pub publish --dry-run` as a hard gate before the real `dart pub publish --force`. The already-published check makes a re-run after a partial release cheap and non-destructive: a half-published family resumes at the first missing package rather than double-publishing.

Sources: [scripts/publish.sh](scripts/publish.sh#L61-L76)

## Stage 3 — Rate-Limit Backoff and Propagation Waiting

pub.dev rate-limits **new package creation** to roughly four in a few minutes. A first-ever federated publish therefore trips the limit on the last package or two — historically the script treated that transient refusal as fatal and left the release half published. The current script recognizes the two server signatures (`rate limit has been reached` and `"package-created" operation is blocked`) and retries only those, with exponential backoff; every other server error stays fatal and un-retried.

| Knob | Default | Effect |
|---|---|---|
| `PUBLISH_MAX_ATTEMPTS` | `5` | Publish attempts per package before giving up |
| `PUBLISH_RETRY_WAIT_SECS` | `30` | Base backoff; wait is `base * 2^(attempt-1)`, capped at 120s |
| `PUBLISH_NEW_PACKAGE_SPACING_SECS` | `60` | Pause after a first-ever package creation, skipped after the last package |

Sources: [scripts/publish.sh](scripts/publish.sh#L5-L18), [scripts/publish.sh](scripts/publish.sh#L28-L57)

Two waits sit between consecutive publishes, and they solve different problems. The **propagation wait** polls the pub.dev API up to 30 times at 10-second intervals — at most five minutes — because a dependent's dry-run resolves against the registry, not against the local tree. The **new-package spacing** sleep is preventive rather than reactive: it applies only when the package just published was previously unregistered, keeping creations inside the limit instead of relying on the retry path. Both knobs exist so the regression suite can shrink them to one second.

Sources: [scripts/publish.sh](scripts/publish.sh#L78-L89), [scripts/publish_test.sh](scripts/publish_test.sh#L164-L177)

## Stage 4 — Merge, Tag, Push, Delete

The closing stage discovers its own input: it lists local `publish-*` branches, takes the first, and derives the version by stripping the prefix. It refuses when the branch has no commits beyond `master`, then performs `git checkout master`, a `--no-ff` merge with a `Merge publish-<version> into master` message, an annotated-by-name tag equal to the bare version, and `git push origin master --tags`. Under `-f` it also deletes the branch locally and on the remote, tolerating an already-absent remote branch. Without `-f` it prompts for confirmation and leaves the branch in place. Note that with more than one `publish-*` branch present, "first" is whatever `git branch --list` returns first — the version is not cross-checked against any pubspec.

Sources: [scripts/push_to_master.sh](scripts/push_to_master.sh#L1-L25)

The repository's tag list currently contains only `0.1.0`, while every pubspec reads `7.6.1`. That is consistent with the mono-version policy: the fleet-level bump is driven from outside this repo, so the in-repo tag reflects the last release cut by this pipeline rather than the last version shipped.

Sources: [PUBLISH.md](PUBLISH.md#L37-L39), [packages/zuraffa_inappwebview/pubspec.yaml](packages/zuraffa_inappwebview/pubspec.yaml#L5-L5)

## The Dev/Publish Boundary: Committed Overrides, Nothing to Restore

Most federated setups need a path-to-versioned conversion dance around a release. This one deliberately does not, and `restore_dev_setup.sh` exists mainly to assert that fact. Each adapter commits a `pubspec_overrides.yaml` pointing the in-family packages at their `packages/` siblings, so a clean checkout builds against **this tree** rather than the last published release. Because `pub` never includes that file in the archive, publishing still ships the hosted caret constraints declared in `pubspec.yaml` — there is nothing to strip before and nothing to convert back after. The script's only real work is verifying the three adapter override files exist, failing loudly if a clean checkout would not compile.

Sources: [scripts/restore_dev_setup.sh](scripts/restore_dev_setup.sh#L1-L22), [packages/zuraffa_inappwebview_android/pubspec_overrides.yaml](packages/zuraffa_inappwebview_android/pubspec_overrides.yaml#L1-L9), [PUBLISH.md](PUBLISH.md#L22-L22)

## Regression Tests for the Publisher

`publish_test.sh` is a hermetic test harness for `publish.sh`: it copies the script into a temporary fixture tree with five synthetic pubspecs, drops stub `dart` and `curl` on `PATH`, and drives four scenarios with no network and no Dart SDK. The stub `dart` reads the package name from the pubspec in the working directory — exactly where the real command reads it — and models a fake registry whose new-package window can be made sticky or non-sticky. The stub `curl` serves only the `/api/packages/<name>` lookups the script performs.

| # | Scenario | Assertion of record |
|---|---|---|
| 1 | Fresh family, window of 4 | Exit 0, all five registered, macOS attempted exactly twice, order preserved, `All packages published.` printed |
| 2 | Sticky rate limit | Non-zero exit, exactly `PUBLISH_MAX_ATTEMPTS` attempts, `still blocking` reported |
| 3 | Non-rate-limit server error on iOS | Non-zero exit, iOS attempted once, macOS never attempted |
| 4 | Everything already on pub.dev | Exit 0, zero publish calls, five `already on pub.dev` skips |

Scenario 3 is the important one architecturally: it pins the boundary of the retry predicate, proving that only the two rate-limit signatures are recoverable and that a genuine upload failure still aborts the run before any dependent publishes.

Sources: [scripts/publish_test.sh](scripts/publish_test.sh#L1-L18), [scripts/publish_test.sh](scripts/publish_test.sh#L51-L70), [scripts/publish_test.sh](scripts/publish_test.sh#L179-L218)

## Pre-Release Checklist and Failure Playbook

Two obligations live outside the scripts and are easy to miss. First, the **lockfile dance**: resolve from a clean lockfile, align declared caret constraints to what actually resolved, then run `dart pub outdated`; upgrades the constraints refuse are recorded in a filed chore issue while the publish continues normally. Second, the **README install version** must move with the release in the same change.

| Symptom | Cause | Response |
|---|---|---|
| `Working tree is dirty` | Uncommitted edits at stage 1 | Commit or stash, then re-run |
| `Branch publish-<version> already exists` | Re-prepare after a partial run | Delete the branch, or bump to the next version |
| Adapter dry-run fails on unresolved in-family dep | Prerequisite version not yet on pub.dev | Re-run `publish.sh`; the skip check resumes at the missing package |
| `rate limit ... still blocking <pkg>` after 5 attempts | Sticky new-package limit | Wait out the window, raise `PUBLISH_MAX_ATTEMPTS`, then re-run |
| `Publish failed for <pkg>` with a server message | Genuine upload error | Fix the cause; the run aborted before dependents |
| Package changelog missing the new entry text | Root entry edited after propagation | Edit the package changelogs by hand; the guard will not refresh them |

Sources: [AGENTS.md](AGENTS.md#L176-L214), [PUBLISH.md](PUBLISH.md#L37-L39), [scripts/prepare_for_publish.sh](scripts/prepare_for_publish.sh#L22-L23), [scripts/publish.sh](scripts/publish.sh#L65-L76)

## Where to Go Next

The publish order only makes sense once the package roles are clear, so the natural next read is [Federated Package Topology and Shared Platform Core](6-federated-package-topology-and-shared-platform-core), followed by [Wiring a Platform Adapter and the Unwired-Port Fallback](4-wiring-a-platform-adapter-and-the-unwired-port-fallback) for what an adapter actually contributes. To understand why the pre-publish gate is a dry-run and not a test suite, see [Local Development Loop: Pub Get, Test, Analyze Per Package](3-local-development-loop-pub-get-test-analyze-per-package) and [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes). For the provenance of the version numbers themselves — which spec landed in which release — continue to [Feature Lineage, Migration Scope, and Deliberately Deferred Surface](26-feature-lineage-migration-scope-and-deliberately-deferred-surface) and [Spec-Driven Development: Specs, Plans, Tasks, and TDD Cycle Logs](25-spec-driven-development-specs-plans-tasks-and-tdd-cycle-logs).