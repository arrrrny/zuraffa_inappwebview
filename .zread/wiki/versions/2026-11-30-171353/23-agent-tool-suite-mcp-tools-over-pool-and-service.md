The `webview.*` tool suite is the outermost ring of the zuraffa_inappwebview architecture: the point where a headless webview stops being a Dart API and becomes something an AI agent can drive. `WebviewAgentTools` compiles the service and the pool into six **zuraffa-core `McpTool`s** — `browse`, `execute_js`, `read_cookies`, `screenshot`, `dismiss_dialogues`, `release_session` — each carrying a stable name, an AI-facing description, a JSON-schema input shape, and a `call` handler that degrades every failure into a typed `McpToolResult` rather than an exception. This page dissects that translation layer: the contract it implements, the session-continuity invariant it enforces, the failure discipline it applies, and the artifact-reference pattern that keeps multi-megabyte screenshots off the JSON-RPC boundary.

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L1-L57), [spec.md](specs/010-webview-agent-tools/spec.md#L1-L14)

## Architectural Position: The Outermost Ring

The suite sits downstream of everything else in the package. It owns no webview state of its own — every operation is delegated to `WebviewService`, and every instance decision is delegated to `WebviewPool`. This is dependency direction as a design statement: the tool layer is a **thin adapter over ports**, not a peer of them. The pool contributes *session continuity* (one mission, one webview); the service contributes *typed operations* (load, evaluate, capture, dismiss, cookies); the platform port contributes the actual bytes. The diagram below shows the call direction — each ring only ever reaches inward.

```mermaid
flowchart TD
    A[MCP Client / Agent] -->|tools/call JSON-RPC| B[WebviewAgentTools.buildTools]
    B --> C1[browse]
    B --> C2[execute_js]
    B --> C3[read_cookies]
    B --> C4[screenshot]
    B --> C5[dismiss_dialogues]
    B --> C6[release_session]
    C1 & C2 & C4 & C5 --> P[WebviewPool]
    C1 & C2 & C3 & C4 & C5 --> S[WebviewService]
    P --> S
    S --> PT[WebviewPort]
    PT --> N[Native Platform Adapter]
    C6 --> P
```

Note the asymmetry in the diagram: `read_cookies` bypasses the pool entirely because cookies live in the **shared global store** with no id scoping, while `release_session` touches only the pool. The other four tools are the ones that carry the continuity contract. Registration with a live MCP registry or stdio transport is deliberately app-side wiring — the package ships the tools, the host decides how they are exposed.

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L29-L57), [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L8-L16), [spec.md](specs/010-webview-agent-tools/spec.md#L106-L111)

## The Runtime Contract: McpTool and McpToolResult

The suite implements zuraffa core's **runtime tier** of the MCP surface — pure Dart, no Flutter, no codegen — which is distinct from the codegen-side capability model. An `McpTool` declares four members: a stable snake_case `name`, an AI-facing `description`, a draft-07-subset JSON-Schema `inputSchema` (forwarded verbatim to clients in `tools/list`), and an async `call` that receives untrusted arguments and must return an `McpToolResult` — never throw across the JSON-RPC boundary. That last clause is the entire reason the suite is shaped the way it is.

Sources: [mcp_tool.dart](file:///Users/arrrrny/.pub-cache/hosted/pub.dev/zuraffa-7.6.1/lib/src/core/module/mcp_tool.dart), [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L1-L13)

The result type has a subtlety that drives several design choices in the suite: `McpToolResult` carries `isError`, `text`, an optional `data` map, and an optional `artifactRef`, but its `toJson()` — the shape the stdio dispatcher actually sends — serialises **only** `isError`, a single text content block, and `artifactRef`. The `data` map is explicitly *not* on the wire; it exists for in-process tests and debugging. Every payload the agent must see therefore rides `text`, a rule the suite's own tests pin.

Sources: [mcp_tool.dart](file:///Users/arrrrny/.pub-cache/hosted/pub.dev/zuraffa-7.6.1/lib/src/core/module/mcp_tool.dart), [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L179-L185)

| Field | On the wire (`toJson`) | Purpose in the suite |
|---|---|---|
| `isError` | Yes | Set by `_degrade` for every typed and untyped failure |
| `text` | Yes (single content block) | The only payload channel — results, base64 bytes, error messages |
| `data` | **No** | Structured extras (`webviewId`, `byteLength`, cookie maps) for tests/hosts |
| `artifactRef` | Yes (ref only, never the body) | Screenshot pointer when a host `artifactSink` is wired |

## The Six Tools

`buildTools()` is idempotent — it constructs a fresh list of six tool objects over the injected `service` and `pool` on every call, with no hidden state — and returns them in a fixed order that the test suite pins by name. Each tool's `inputSchema` is generated by one shared `_objectSchema` helper so properties and required lists cannot drift apart.

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L49-L56), [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L92-L100)

| Tool | Arguments | Semantics | Pool role |
|---|---|---|---|
| `browse` | `session`, `url` | Validate url → `pool.acquire(session, domainHint: host)` → `service.loadUrl` → returns `webviewId` | Acquires (creates on first use) |
| `execute_js` | `session`, `source` | Resolve session's instance → `service.evaluateJavascript` → result + `webviewId` in `text` | Acquires (must already exist) |
| `read_cookies` | `url` | `service.getCookies` on the shared store → cookie maps in `data` and `text` | None — global store |
| `screenshot` | `session` | Resolve instance → `service.takeScreenshot` (PNG config) → `artifactRef` + `byteLength`, or base64 in `text` | Acquires (must already exist) |
| `dismiss_dialogues` | `session` | Resolve instance → `service.dismissDialogues` (canonical spec-002 script) | Acquires (must already exist) |
| `release_session` | `session` | `pool.release(session)` — instance goes warm-idle for same-domain reuse | Releases |

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L102-L371), [plan.md](specs/010-webview-agent-tools/plan.md#L22-L30)

The descriptions are not decoration — they are the agent's only documentation, and each one states the continuity contract explicitly: `browse`'s description tells the model that "further webview.* calls with the same session operate on the same instance (navigation state and cookies stay intact)", and `screenshot`'s states both branches of the artifact behavior so the model knows what it will receive.

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L111-L121), [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L248-L258)

## Session Continuity: One Mission, One Webview

The core contract of the tool layer is that a mission's whole action sequence rides a single webview. `browse` is the only tool that can *establish* a session: it derives a registrable-domain hint from the url's host and calls `pool.acquire(session, domainHint)`, which creates and runs a headless instance on first acquire. Every subsequent session-addressed tool calls `_requireSession`, which first checks `pool.hasSession(session)` and then `pool.acquire(session)` — the same session key resolves to the same instance, so `execute_js` after `browse` evaluates against the page `browse` loaded, with navigation state and cookies intact.

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L77-L90), [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L134-L137), [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L56-L66)

The guard exists because the failure mode it prevents is silent and expensive: without it, a typo'd or already-released session would cause `acquire` to **create a fresh blank instance**, and the agent would "succeed" against a page that was never loaded. `_requireSession` refuses such a session with the typed, recoverable `session_not_started` code before any instance is created. `release_session` closes the loop by returning the instance to the pool as a warm idle — after which the session is no longer addressable and the same guard fires again.

```mermaid
sequenceDiagram
    participant Agent
    participant Tools as webview.* suite
    participant Pool as WebviewPool
    participant Svc as WebviewService
    Agent->>Tools: browse {session: "s1", url}
    Tools->>Pool: acquire("s1", domainHint)
    Pool-->>Tools: webviewId (created + run)
    Tools->>Svc: loadUrl(id, url)
    Tools-->>Agent: ok + webviewId
    Agent->>Tools: execute_js {session: "s1", source}
    Tools->>Pool: hasSession? acquire("s1")
    Pool-->>Tools: same webviewId
    Tools->>Svc: evaluateJavascript(id, source)
    Tools-->>Agent: ok + result (in text)
    Agent->>Tools: release_session {session: "s1"}
    Tools->>Pool: release("s1") → warm idle
```

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L124-L143), [webview_pool.dart](packages/zuraffa_inappwebview/lib/src/webview_pool.dart#L140-L147)

## Failure Discipline: Degrade, Never Throw

Every `call` body is wrapped in the `_guard` helper: a try/catch that funnels any escapee into `_degrade`. The degradation table is small and total — there is no path by which an exception reaches the MCP boundary.

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L59-L75)

| Failure | Degraded result | Example |
|---|---|---|
| Missing/empty argument | `isError`, plain message naming the argument | `browse` without `url` → "Missing required argument: url" |
| Typed `WebviewException` | `isError`, text `webview.<code>: <message>`, `data.code` set | `ftp://…` → `unsupported_scheme`; unknown session → `session_not_started` |
| Untyped error (bug, adapter `StateError`) | `isError`, text `webview.tool_failed: …` | Port throwing `StateError('boom')` |
| Platform returns no screenshot bytes | `isError` with `capture_failed` code | `takeScreenshot` → `null` |

Two subtleties are worth the reader's attention. First, argument validation is **defensive by contract** — the MCP client is untrusted, so each tool re-checks its inputs even though the schema declares them required; the schema is a hint to the model, the `call` body is the enforcement. Second, `read_cookies` validates its url through `WebviewUri` exactly like `browse` does, so a `file:///etc/passwd` read is refused with the same typed `unsupported_scheme` degradation rather than reaching the cookie store.

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L124-L133), [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L210-L216), [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L8)

## The Screenshot Artifact Discipline

Screenshots are the one payload large enough to break the JSON-RPC boundary, and the suite handles them with the **ref-only pattern** from zuraffa#384: the body must never be marshalled through the transport when a pointer will do. The mechanism is the optional `ScreenshotArtifactSink` — a host-supplied `Future<String> Function(webviewId, bytes)` that persists the bytes wherever the agent can dereference them (file path, content-addressed URI, object-store key) and returns that key. The host owns storage; the tool only names it.

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L15-L27), [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L278-L295)

The no-sink branch is a deliberate refusal of a worse alternative: rather than emit an `artifactRef` that nothing can resolve — which teaches the agent nothing — the tool returns the base64 bytes in `text`, where every other tool's payload goes. In both branches `data` carries only `webviewId` and `byteLength`; a byte array in `data` is explicitly tested against, because `data` is not serialised and would silently vanish at the wire. The screenshot call also passes an explicit `ScreenshotConfiguration` so the PNG format reaches the platform instead of relying on a default.

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L268-L294), [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L287-L294)

## Wiring the Suite in an App

Construction is a single const-able value object over the two collaborators plus the optional sink, and `buildTools()` hands the result to whatever registry the host uses:

```dart
final service = WebviewService(port: myPlatformPort);
final pool = WebviewPool(service: service);
final tools = WebviewAgentTools(
  service: service,
  pool: pool,
  artifactSink: (webviewId, bytes) async {
    final path = await myObjectStore.put('shots/$webviewId.png', bytes);
    return path; // the dereferenceable ref
  },
).buildTools();
// register `tools` with your McpToolRegistry / McpServerPlugin
```

Note what is *not* here: `WebviewModule` does not register these tools — module registration covers the service-side surface, while the agent suite is exported from the barrel for app-side composition. This matches the spec's assumption that registry and stdio wiring are the host's concern; the package ships the tools and the seam.

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L35-L57), [zuraffa_inappwebview.dart](packages/zuraffa_inappwebview/lib/zuraffa_inappwebview.dart), [spec.md](specs/010-webview-agent-tools/spec.md#L106-L111)

## Verification Posture

The suite is tested against a **fake `WebviewPort`** and a **real `WebviewPool`** — the pool's session mapping is exactly what the continuity tests must exercise, so it is not faked. The tests pin the tool list and per-tool schemas (a copy-paste drift between a handler and its schema fails in CI, not at agent runtime), assert `port.creates == 1` across a browse→execute_js sequence, verify that a host sink keeps base64 out of `text`, and sweep all four session-addressed tools against an unknown session expecting `session_not_started` with zero instances created. The TDD record marks the feature PASS with 147/147 repo-wide tests green.

Sources: [webview_agent_tools_test.dart](packages/zuraffa_inappwebview/test/webview_agent_tools_test.dart#L13-L54), [webview_agent_tools_test.dart](packages/zuraffa_inappwebview/test/webview_agent_tools_test.dart#L194-L221), [verification.md](specs/010-webview-agent-tools/tdd/verification.md#L1-L23)

## Boundaries and Deferred Surface

Three things are deliberately *not* in this layer. Registry/stdio transport wiring is app-side, as noted. Search-engine degradation heuristics and mission-cancellation salvage are deferred to ride the same seams later. And the tools are a fixed suite of six — there is no dynamic tool discovery; extending the surface means extending `buildTools()`, which the idempotent-list design keeps safe.

Sources: [spec.md](specs/010-webview-agent-tools/spec.md#L106-L111), [verification.md](specs/010-webview-agent-tools/tdd/verification.md#L34-L37)

## Where to Go Next

The tool layer is the composition point for everything the suite delegates to, so the natural next reads are the layers directly beneath it: [Webview Pool: Session Affinity, Caps, TTL, and Serialized Acquire](19-webview-pool-session-affinity-caps-ttl-and-serialized-acquire) for the acquire/release mechanics the continuity contract rides; [Typed Failure Model, Stable Error Codes, and Recoverability](14-typed-failure-model-stable-error-codes-and-recoverability) for the code vocabulary that `_degrade` forwards; [Screenshot and PDF Export with Binary Payload Handling](16-screenshot-and-pdf-export-with-binary-payload-handling) for the capture path behind the artifact discipline; and [Dialogue Dismissal for Clean Captures](15-dialogue-dismissal-for-clean-captures) for the canonical script `dismiss_dialogues` applies. For the fake-port testing methodology used throughout, see [Testing Strategy with Fake Ports and Offline Channel Fakes](24-testing-strategy-with-fake-ports-and-offline-channel-fakes).