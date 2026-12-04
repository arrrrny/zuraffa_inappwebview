# Feature Specification: v8 WebView Successor Surface (IAW-V8-000)

**Feature Branch**: `feat/issue-14`

**Created**: 2026-12-04

**Status**: Draft

**Input**: Issue #14 `[IAW-V8-000] feat(v8): provide the WebView successor for
ZikZak and scraper transports`. ZikZak still imports `zikzak_inappwebview` in
19 lib files; this package is the intended successor and must expose the v8
contract those transports need before the legacy plugin retires.

## Architectural contract

- Typed federated WebView ports stay compatible with browser-core
  capabilities: the capability set is a typed value the port declares and the
  host can intersect, never a stringly-typed flag bag.
- Session partitions are secure and isolated: a partition is an opaque handle
  carrying a profile label, and two partitions never share cookie or storage
  state.
- Offscreen scraping is a first-class mode: a headless webview created for
  scraping runs without a native slot.
- Serialized UI native slots: a webview that renders on screen occupies a
  native slot, and slot acquisition is serialized so two webviews never claim
  the same slot.
- Navigation and cookie side effects stay behind intents: callers express
  intent values, the service executes them.
- CAPTCHA, login, and 2FA escalate to the host and are never bypassed
  autonomously: the webview detects the challenge, raises a typed escalation,
  and stops — the host decides.
- Mock platform-channel contracts and real macOS/iOS adapter evidence: the
  same sanitized scenario runs against the mock port, the browser-core
  capability contract, and the real adapter channel contract.
- Secret redaction covers every carrier: URL, headers, and bodies.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - One sanitized scenario, three contract suites (Priority: P1)

A caller runs the same sanitized navigation/extraction scenario — create,
run, load, extract text — against the mock port, the capability contract, and
the real adapter channel contract, and each passes.

**Independent Test**: One scenario function, three suites; assert identical
extracted output.

**Acceptance Scenarios**:

1. **Given** the mock port, **When** the scenario runs, **Then** the
   extraction returns the sanitized document text.
2. **Given** the browser-core capability contract over a scripted channel,
   **When** the scenario runs, **Then** the same text is extracted.
3. **Given** the macOS adapter over a scripted channel, **When** the scenario
   runs, **Then** the same text is extracted.

### User Story 2 - Challenges escalate, never bypass (Priority: P1)

A page presents a CAPTCHA, a login form, or a 2FA prompt. The webview raises a
typed escalation naming the kind and the URL, and performs no navigation,
cookie, or extraction side effect on its own.

**Independent Test**: Scripted page signals; assert the escalation and the
absence of side effects.

### User Story 3 - Profile isolation, crash/dispose, suspension, redaction (Priority: P1)

Two partitions never observe each other's cookies; a disposed webview rejects
further use typed; a suspended webview refuses work until resumed; redaction
removes secrets from every carrier.

**Independent Test**: Fake-backed service; assert isolation, typed failures,
and redacted payloads.

## Execution discipline

- Red-green-refactor TDD: the behavior list and failing contract tests land
  first.
- Mock evidence never substitutes for named production/visual verification.
- `dart test -j 2` / `dart analyze` green; generated files are never edited.