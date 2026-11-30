Before a headless webview can load a page, take a screenshot, or store a session, its inputs must be trustworthy. This page explains the small family of **typed value objects** that the `zuraffa_inappwebview` package uses to carry those inputs across the API boundary: `WebviewUri`, `WebviewSettings`, `ScreenshotConfiguration`, and `WebviewCookie`. Each one is a plain, immutable Dart object that validates or normalizes its data at construction time and knows how to serialize itself into the flat key/value maps that travel over the platform channel. Reading this page will show you *why* these types exist, *what* each one guarantees, and *how* they cross from Dart into native code.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L1-L186), [zuraffa_inappwebview.dart](packages/zuraffa_inappwebview/lib/zuraffa_inappwebview.dart#L54-L60)

## Why Typed Value Objects Instead of Raw Strings and Maps
A naive webview API would accept a raw `String` for the URL and a loose `Map` for settings. That pushes every mistake — a `file://` URL, a JPEG quality of `500`, a malformed cookie — deep into native code where it fails late and opaquely. The zuraffa approach front-loads those concerns into Dart: each value object **is the validation**. You cannot construct an invalid `WebviewUri`, an out-of-range screenshot quality, or an ambiguous cookie, because the constructor either produces a clean value or throws a typed `WebviewException` carrying a stable `code`. This keeps the boundary between Dart and native code narrow and predictable, and it means the same guarantees hold no matter which platform adapter (Android, iOS, macOS) is wired in.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L3-L51), [webview_exception.dart](packages/zuraffa_inappwebview/lib/src/webview_exception.dart#L1-L23)

The diagram below shows the journey of a value object: you build it in Dart (where it is validated), the service passes it to the port, and the platform adapter serializes it via `toChannelArgs()` into the map that crosses the channel.

```mermaid
flowchart LR
    A["Your code\nWebviewUri('https://x.dev')"] --> B["Validated value object\n(immutable, self-checking)"]
    B --> C["WebviewService\n(passes object unchanged)"]
    C --> D["Platform adapter\n(e.g. AndroidWebviewPort)"]
    D --> E["toChannelArgs()\nflat Map<String, Object?>"]
    E --> F["Native side\n(Kotlin / Swift)"]
    F --> G["fromChannelArgs()\n(rebuild on return trip)"]
```

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L54-L61), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L26-L34)

## WebviewUri: A URL That Cannot Be Anything Unsafe
`WebviewUri` wraps a Dart `Uri` and refuses to exist unless the input is a valid URI whose scheme is one of `http`, `https`, or `about` (and, for `about`, only `about:blank`). This is a deliberate security boundary: the webview is a scraping and browsing surface, not a file loader or a custom-scheme launcher, so `file:///etc/passwd` and `about:config` are both rejected. Validation happens inside a static `_validate` helper called from the constructor, so the check runs exactly once, at the moment you build the object. If parsing fails, you get an `invalid_uri` error; if the scheme is not allowed, you get an `unsupported_scheme` error — both non-recoverable.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L3-L40)

The flowchart below traces the accept/reject decision for any string you hand to `WebviewUri`.

```mermaid
flowchart TD
    S["WebviewUri(raw)"] --> P{"Uri.parse(raw)\nsucceeds?"}
    P -- No --> E1["throw invalid_uri\n(recoverable: false)"]
    P -- Yes --> C{"scheme in\n{http, https, about}?"}
    C -- No --> E2["throw unsupported_scheme"]
    C -- Yes --> A{"scheme == about?"}
    A -- No --> OK["store Uri"]
    A -- Yes --> B{"exactly about:blank?"}
    B -- No --> E3["throw unsupported_scheme\n(only about:blank)"]
    B -- Yes --> OK
```

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L12-L40)

`WebviewUri` also implements value equality: two instances are equal when their underlying `Uri`s match, and `toString()` returns the normalized URI string. That is why the test suite can assert `WebviewUri('https://x.dev').toString()` equals `'https://x.dev'` and confirm that `file://` and `about:config` throw with code `unsupported_scheme`.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L42-L51), [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L215-L228)

## WebviewSettings: A Curated, Explicit Configuration
`WebviewSettings` is intentionally a **small, curated subset** of the sprawling `InAppWebViewSettings`-style option firehose inherited from the upstream project. It exposes only what the zuraffa ecosystem actually needs for headless scraping: JavaScript on/off, user agent, incognito mode, transparent background, media-gesture policy, zoom support, a load timeout, and a dialogue-dismissal flag. Every field has a sensible default through a `const` constructor, so `const WebviewSettings()` gives you a working baseline with JavaScript enabled and a 30-second timeout. The object is immutable; there are no setters, only the values you pass at construction.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L53-L82)

| Field | Type | Default | Purpose |
| --- | --- | --- | --- |
| `userAgent` | `String?` | `null` | Override the browser user-agent string |
| `javaScriptEnabled` | `bool` | `true` | Allow page JavaScript to run |
| `incognito` | `bool` | `false` | Isolate cookies/storage from the shared store |
| `transparentBackground` | `bool` | `false` | Render with a transparent backdrop |
| `mediaPlaybackRequiresUserGesture` | `bool` | `true` | Block autoplay without user interaction |
| `supportZoom` | `bool` | `true` | Permit pinch-zoom |
| `loadTimeout` | `Duration` | `30s` | Cap on page load time |
| `dismissDialogues` | `bool` | `false` | Hide fixed/sticky overlays after load (spec 002) |

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L59-L82)

When settings cross the channel, `toChannelArgs()` flattens them into a map, converting the `Duration` into `loadTimeoutMs` (milliseconds) and omitting `userAgent` entirely when it is null. This keeps the native payload free of null noise and uses the primitive types the platform side expects.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L84-L93), [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L230-L243)

## ScreenshotConfiguration: Self-Clamping Capture Options
`ScreenshotConfiguration` (spec 003) captures *how* a screenshot should be produced: a `ScreenshotFormat` enum (`png` or `jpeg`) and a `quality` integer. Its defining trait is that **quality is clamped on construction** — any value below 1 becomes 1 and any value above 100 becomes 100 — so the object can never carry an out-of-range quality downstream. Defaults are `png` at quality `100`. Like the others, it serializes to a channel map via `toChannelArgs()`, emitting the format's enum name and the (already-clamped) quality. It also implements value equality over both fields.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L96-L123)

| Input quality | Stored / emitted quality | Why |
| --- | --- | --- |
| `500` | `100` | Clamped to upper bound |
| `0` | `1` | Clamped to lower bound |
| `-3` | `1` | Clamped to lower bound |
| `80` | `80` | Already in range, unchanged |

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L106-L112), [screenshot_pdf_test.dart](packages/zuraffa_inappwebview/test/screenshot_pdf_test.dart#L119-L132)

## WebviewCookie: A Reconstructable, Value-Equal Cookie
`WebviewCookie` models a single cookie for the webview's store, with `name`, `value`, optional `domain`, `path` (default `/`), optional `expiresAt`, and a `secure` flag. It is built for the round trip across the channel: `toChannelArgs()` serializes it (encoding `expiresAt` as `expiresAtMs` milliseconds and omitting absent optional fields), and the static `fromChannelArgs()` rebuilds a cookie from the map that native code returns. A `copyWith()` helper lets you produce a modified copy — for example, attaching an expiry — without mutating the original. Notably, its equality is keyed on `name`, `domain`, and `path` (the identity of a cookie in a store), not on the value, so two cookies with the same identity compare equal even if their values differ.

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L125-L185)

```mermaid
flowchart LR
    A["WebviewCookie(...)\nconst, immutable"] --> B["copyWith(value, expiresAt)\nreturns a new cookie"]
    B --> C["toChannelArgs()\nMap with expiresAtMs"]
    C --> D["native store"]
    D --> E["fromChannelArgs(map)\nrebuild cookie"]
    E --> F["equal by\n(name, domain, path)"]
```

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L143-L184)

The round-trip guarantee is verified directly: a cookie is copied with an expiry, serialized, rebuilt via `fromChannelArgs`, and every field — name, value, domain, path, `expiresAt`, and `secure` — is asserted to survive intact.

Sources: [webview_service_test.dart](packages/zuraffa_inappwebview/test/webview_service_test.dart#L245-L264)

## The Channel Codec Contract
All four types share one convention: `toChannelArgs()` on the way out and, where a return trip exists, `fromChannelArgs()` on the way back. The platform adapters rely on this contract directly — the Android and iOS ports spread `settings.toChannelArgs()` into the `createHeadless` call, forward `config.toChannelArgs()` for screenshots, and pass cookies through `cookie.toChannelArgs()` / `WebviewCookie.fromChannelArgs()`. Because the codec lives on the value objects themselves, every adapter speaks the same wire format without duplicating serialization logic.

Sources: [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L26-L34), [android_webview_port.dart](packages/zuraffa_inappwebview_android/lib/src/android_webview_port.dart#L262-L292)

| Type | Outbound | Inbound | Notable transform |
| --- | --- | --- | --- |
| `WebviewUri` | `toString()` | (wraps a `Uri`) | Scheme allow-list validation |
| `WebviewSettings` | `toChannelArgs()` | — | `Duration` → `loadTimeoutMs`, null `userAgent` omitted |
| `ScreenshotConfiguration` | `toChannelArgs()` | — | `quality` clamped to 1–100; format as enum name |
| `WebviewCookie` | `toChannelArgs()` | `fromChannelArgs()` | `expiresAt` ↔ `expiresAtMs`; identity = name/domain/path |

Sources: [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L84-L93), [webview_types.dart](packages/zuraffa_inappwebview/lib/src/webview_types.dart#L111-L173)

## Where These Types Plug In
These value objects are the parameter types of the service and usecase layers. `createHeadless` takes `WebviewSettings`, `loadUrl` takes a `WebviewUri`, `takeScreenshot` takes a `ScreenshotConfiguration`, and `setCookie` / `getCookies` exchange `WebviewCookie`s — so constructing a valid object up front is all it takes to call the API safely. The service passes each object straight through to the port without re-validating, which is the whole point: validation already happened at construction.

Sources: [webview_service.dart](packages/zuraffa_inappwebview/lib/src/webview_service.dart#L26-L94), [webview_usecases.dart](packages/zuraffa_inappwebview/lib/src/webview_usecases.dart#L7-L72)

## Where to Go Next
Now that you understand how inputs are validated and serialized, follow the data outward and the failures inward:

- See how validated inputs flow through the headless lifecycle in [Headless Lifecycle and the Service-Side Instance Registry](10-headless-lifecycle-and-the-service-side-instance-registry).
- Follow the cookie codec into the shared store in [Global Cookie Store Semantics and Channel Codecs](13-global-cookie-store-semantics-and-channel-codecs).
- Understand the error codes these constructors throw in [Typed Failure Model, Stable Error Codes, and Recoverability](14-typed-failure-model-stable-error-codes-and-recoverability).
- See how the channel envelope carries these maps in [Injected Channel Envelope: Timeouts, Payload Decoding, Error Mapping](8-injected-channel-envelope-timeouts-payload-decoding-error-mapping).