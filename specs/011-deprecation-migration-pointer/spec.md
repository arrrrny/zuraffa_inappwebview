# Feature Specification: Deprecation & Migration Pointer (IAW-V8-000)

**Feature Branch**: `feat/issue-14`

**Created**: 2026-12-13

**Status**: Implemented (documentation)

**Input**: Issue #14 `[IAW-V8-000] feat(v8): provide the WebView successor for
ZikZak and scraper transports`.

## Decision record

**Oracle Decision 4 (2026-12-12):** `arrrrny/zuraffa_webview`
(`arrrrny/zuraffa_webview#2`) is designated as the **sole** v8 WebView
successor. `zuraffa_inappwebview` is **excluded** from the `8.0.0-dev.33` active
v8 migration fan-out; issue #14 is kept solely as a **deprecation/migration
pointer** to `arrrrny/zuraffa_webview`.

This spec supersedes the earlier draft v8 successor surface (`011-v8-webview-successor`),
whose capability/escalation/isolation contract targeted a direction the Oracle
has since excluded. That red contract suite was never implemented and is removed
with this change.

## What this change ships

- A deprecation/migration pointer to `arrrrny/zuraffa_webview` in the monorepo
  README and the app-facing package README.
- This spec, recording the decision and the migration route.
- No runtime API change: the published 7.x surface stays intact for existing
  consumers, so existing tests are the regression gate.

## Migration guidance for consumers

| Need | Where to go |
| --- | --- |
| v8 WebView successor work | [`arrrrny/zuraffa_webview`](https://github.com/arrrrny/zuraffa_webview) |
| Existing `zuraffa_inappwebview` 7.x consumers | Keep the published 7.x packages; no v8 surface lands here |
| Legacy `zikzak_inappwebview` retirement | Track `arrrrny/zuraffa_webview`, the designated successor |

## Acceptance & verification

- `dart analyze --fatal-infos` is clean in every federated sub-package.
- `dart test -j 2` is green in every federated sub-package.
- `dart pub publish --dry-run` exits 0 in every federated sub-package.

Hardware/simulator verification and the actual `pub.dev` publish run on the
macOS build host as part of the post-merge release train (Oracle ruling,
2026-12-13), not on a headless Linux worker.
