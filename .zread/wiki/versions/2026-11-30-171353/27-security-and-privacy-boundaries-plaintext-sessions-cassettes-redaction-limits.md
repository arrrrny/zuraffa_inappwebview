This page documents the security posture of the Zuraffa headless webview's persistence and capture surfaces. Its scope is deliberately narrow: it explains exactly what is protected, what is stored in the clear, and where the redaction boundary stops — so that advanced developers can make informed decisions about where to persist sensitive artifacts and which backends to trust. It is an explanation of guarantees and limits, not a configuration guide; for the mechanics of each subsystem, follow the cross-references at the end.

The central thesis is that Zuraffa treats capture and session artifacts as **plaintext by default**. The library provides one narrow, source-level redaction pass for auth-shaped secrets in captured traffic, and nothing more. Cookies, `localStorage`, request/response bodies, and portable-session payloads are all persisted verbatim. Security is therefore the caller's responsibility at the storage boundary, and the library's job is to make that boundary explicit rather than implicit.

## The Trust Model: What the Library Guarantees

Zuraffa's privacy guarantees are intentionally minimal and precisely drawn. There is exactly one automated protection — the `CaptureSecretRedactor` — and it operates only on captured network entries, only on a fixed allowlist of header keys and query-parameter keys, and only when redaction is enabled (the default). Everything else flows through unchanged.

The following diagram shows the data-flow boundary: which artifacts pass through redaction and which bypass it entirely on their way to persistence.

```mermaid
flowchart TD
    A[Live Webview Session] --> B[Network Capture Stream]
    A --> C[Cookie Store]
    A --> D[localStorage]
    B --> E{CaptureSecretRedactor}
    E -->|header allowlist + query allowlist| F[Redacted Capture Entry]
    C -->|verbatim| G[Cassette / Portable Session]
    D -->|verbatim| G
    F --> G
    G --> H[Caller-Provided Store / File]
    style E fill:#fde,stroke:#c39
    style C fill:#eee,stroke:#999
    style D fill:#eee,stroke:#999
```

The redactor is the only component that transforms data before storage; cookies and `localStorage` deliberately route around it. This is not an oversight but a documented design decision — the library states plainly that stored payloads are plaintext and that an encryption or opt-out layer is a follow-up concern left to the store implementer.

Sources: [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L113-L128), [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L1-L9)

## Redaction Limits: The Allowlist Boundary

The `CaptureSecretRedactor` redacts two categories of data by matching against fixed, case-insensitive key sets. Header values whose key is in the header allowlist (`authorization`, `cookie`, `set-cookie`, `x-api-key`, `x-csrf-token`, `x-auth-token`, `x-amz-security-token`, and `proxy-authorization`) become the marker `<redacted>`. URL query parameters whose key is in the parameter allowlist (`api_key`, `password`, `token`, `access_token`, `refresh_token`, `client_secret`, `secret`, `signature`, `session_id`, and similar) are rewritten so the value becomes `<redacted>` while the raw key is preserved.

The critical limitation is what this allowlist approach does **not** cover. Redaction is keyed on recognized names, so any secret carried under an unrecognized header or parameter name passes through verbatim. Request and response **bodies are never redacted** — the redactor copies `requestBody` and `responseBody` unchanged. Cookies are not redacted at all. The table below makes the boundary explicit.

| Artifact | Redacted by default? | Mechanism / Reason |
|---|---|---|
| Auth-shaped header values (allowlisted keys) | Yes | Header key allowlist → `<redacted>` |
| Auth-shaped query params (allowlisted keys) | Yes | Query key allowlist, raw key preserved |
| Request / response bodies | No | Copied verbatim; never inspected |
| Cookie values (in captures or stores) | No | Only the `cookie` *header* is redacted, not the store |
| `localStorage` entries | No | Persisted exactly as the page set them |
| Non-allowlisted header/param names | No | Allowlist match only |

Redaction can be disabled entirely by constructing the manager with `redactAuth: false`, which ingests entries without any transformation. The redactor also has a defensive second life: the VCR recorder re-applies it to every captured entry regardless of the originating manager's setting, so a cassette's captures are redacted even if the live capture was not.

Sources: [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L81-L111), [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L146-L177), [network_capture.dart](packages/zuraffa_inappwebview/lib/src/network_capture.dart#L228-L249), [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L171-L173)

## Plaintext Sessions: Cookies and localStorage in the Clear

Portable sessions and VCR cassettes both persist authentication material without encryption. A `PortableSession` snapshots an origin's cookies and the webview's `localStorage` and hands them to a caller-supplied `WebviewSessionStore`; the payload is serialized as plain JSON with cookie values and storage entries exactly as the page set them. The library is explicit that no encryption or redaction is applied and that the store backend must be "appropriately protected."

A `Cassette` is likewise plaintext. Each `CassetteEntry` records the served HTML, a full cookie snapshot (values included), and the captures observed since the previous navigation. The class documentation states directly that cookie values, `localStorage`, and captured bodies are stored exactly as recorded, that only auth-shaped secrets *in captures* are redacted while cookies are not, and that a cassette should be treated as sensitive.

The cookie type itself carries a `secure` flag, but this reflects the cookie's transport attribute (whether it should only be sent over HTTPS), not any at-rest protection of the serialized value. When a cassette or session is written, every cookie's `value` is emitted verbatim through `toChannelArgs`.

```mermaid
classDiagram
    class PortableSession {
        +String name
        +String origin
        +List~WebviewCookie~ cookies
        +Map~String,String~ localStorage
        +toJson() Map
    }
    class Cassette {
        +int formatVersion
        +List~CassetteEntry~ entries
        +toJson() Map
    }
    class CassetteEntry {
        +String url
        +String html
        +List~WebviewCookie~ cookies
        +List~WebviewCaptureEntry~ captures
    }
    class WebviewCookie {
        +String name
        +String value
        +bool secure
    }
    PortableSession --> WebviewCookie
    Cassette --> CassetteEntry
    CassetteEntry --> WebviewCookie
    CassetteEntry --> WebviewCaptureEntry
```

Both formats guard their decode path against malformed input by failing with a typed `malformed_response` error rather than an untyped `TypeError`, and the cassette additionally rejects unsupported `formatVersion` values with a `cassette_version` error. These are integrity protections, not confidentiality protections — they prevent crash-and-corrupt states, not disclosure.

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L17-L68), [vcr_record_replay.dart](packages/zuraffa_inappwebview/lib/src/vcr_record_replay.dart#L61-L112), [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L126-L173)

## The Explicit-Read Escape Hatch: Agent Cookie Tool

One surface deliberately bypasses redaction: the MCP `read_cookies` agent tool. Its own description states that cookie values are returned verbatim and that, although the capture streams redact cookie headers, an explicit read does not. This is the sharpest illustration of the library's boundary — the same cookie value that is masked when it appears in a captured `cookie` header is disclosed in full when an agent explicitly reads the cookie store.

The practical consequence for advanced developers is that any agent or automation layer wired to the tool suite inherits an unredacted view of session secrets. If the tool surface is exposed to an untrusted model or log sink, cookie confidentiality depends entirely on the caller's mediation, not on the library.

Sources: [webview_agent_tools.dart](packages/zuraffa_inappwebview/lib/src/webview_agent_tools.dart#L190-L235)

## Injection Safety at the Replay Boundary

While confidentiality is the caller's burden, the library does defend one adjacent boundary: script injection during replay and restore. When a portable session is loaded, each `localStorage` key and value is written via `window.localStorage.setItem(...)` using `jsonEncode`, which produces valid JS string literals so page-supplied data cannot break out of the literal. The recipe driver's tap likewise encodes the selector with `jsonEncode` and reports a missing element as `false` rather than invoking `null()`.

These measures protect the integrity of the replay/restore path against a maliciously crafted stored payload or selector. They do not encrypt or redact the payload — a restored session still writes real cookie and storage values into the webview — but they ensure that loading a hostile artifact cannot execute arbitrary script through the string-interpolation seams.

Sources: [portable_sessions.dart](packages/zuraffa_inappwebview/lib/src/portable_sessions.dart#L137-L148), [session_recipes.dart](packages/zuraffa_inappwebview/lib/src/session_recipes.dart#L154-L163)

## Operational Guidance and Reading Path

The actionable rule that follows from all of the above: treat every cassette, portable-session payload, and store backend as containing live credentials, and persist them only to encrypted or access-controlled storage. Enable capture redaction (the default) and remember it covers only allowlisted header/query keys — never bodies, cookies, or `localStorage`. When exposing the agent tool suite, mediate `read_cookies` explicitly.

To go deeper on the subsystems that establish these boundaries, continue with [Network Capture: Redaction, Budgets, and Stream Error Handling](18-network-capture-redaction-budgets-and-stream-error-handling) for the full redactor and budget mechanics, [VCR Cassettes: Deterministic Offline Record and Replay](21-vcr-cassettes-deterministic-offline-record-and-replay) for the cassette format and version gating, [Portable Sessions: Save and Restore via a Store Port](22-portable-sessions-save-and-restore-via-a-store-port) for the store-port contract, and [Global Cookie Store Semantics and Channel Codecs](13-global-cookie-store-semantics-and-channel-codecs) for how cookie values are serialized and shared across the session.