/// v8 WebView successor surface (spec 011, issue #14): the typed contract
/// ZikZak and the scraper transports consume after `zikzak_inappwebview`
/// retires — browser-core capabilities, secure session partitions, serialized
/// native slots, host escalation for CAPTCHA/login/2FA, and suspension.
library;

import 'webview_exception.dart';
import 'webview_types.dart';

/// What a webview can do, as declared by the port and intersected by the
/// host (browser-core capability contract). Never a stringly-typed flag bag.
enum WebviewCapability {
  /// Loads http/https URLs and evaluates JavaScript.
  navigation,

  /// Reads and writes the shared cookie store.
  cookies,

  /// Renders on screen and therefore needs a native slot.
  nativeSlot,

  /// Runs headless (offscreen scraping) with no native slot.
  offscreen,

  /// Intercepts XHR/fetch traffic (spec 005).
  capture,

  /// Persists and restores session state (spec 009).
  portableSession,
}

/// The capability set a port declares. [of] is the intersection the host
/// computes before handing out a webview: a caller only ever sees the
/// capabilities both sides support.
class WebviewCapabilitySet {
  final Set<WebviewCapability> capabilities;

  const WebviewCapabilitySet(this.capabilities);

  static const WebviewCapabilitySet none =
      WebviewCapabilitySet(<WebviewCapability>{});

  bool has(WebviewCapability capability) =>
      capabilities.contains(capability);

  WebviewCapabilitySet intersect(WebviewCapabilitySet other) =>
      WebviewCapabilitySet(
        capabilities.intersection(other.capabilities),
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WebviewCapabilitySet &&
          other.capabilities.length == capabilities.length &&
          other.capabilities.containsAll(capabilities);

  @override
  int get hashCode => Object.hashAll(
        capabilities.toList()..sort((a, b) => a.index.compareTo(b.index)),
      );

  @override
  String toString() =>
      'WebviewCapabilitySet(${capabilities.map((c) => c.name).toList()..sort()})';
}

/// A secure session partition: an opaque handle binding a webview to a
/// profile label. Two partitions never share cookie or storage state —
/// the label is the isolation key the native side partitions on.
class WebviewPartition {
  final String id;
  final String profile;

  const WebviewPartition({required this.id, required this.profile});

  Map<String, Object?> toChannelArgs() => {'id': id, 'profile': profile};

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WebviewPartition && other.id == id && other.profile == profile;

  @override
  int get hashCode => Object.hash(id, profile);

  @override
  String toString() => 'WebviewPartition($id, profile: $profile)';
}

/// A serialized UI native slot: only one on-screen webview may hold a slot
/// at a time, and acquisition is FIFO-serialized by [NativeSlotRegistry].
class WebviewNativeSlot {
  final String slotId;
  final String webviewId;

  const WebviewNativeSlot({required this.slotId, required this.webviewId});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WebviewNativeSlot &&
          other.slotId == slotId &&
          other.webviewId == webviewId;

  @override
  int get hashCode => Object.hash(slotId, webviewId);
}

/// Why a webview stopped before the load completed. Typed so a crash, a
/// provider reset, and an out-of-memory kill are distinguishable to the
/// host without parsing a native message.
enum WebviewTerminationReason {
  /// The renderer process died (macOS/iOS `webViewWebContentProcessDidTerminate`).
  rendererCrashed,

  /// The platform reclaimed the webview under memory pressure.
  memoryPressure,

  /// The native side reported an opaque failure.
  unknown,
}

/// A page handed control back to the host. The webview never solves these
/// itself (issue #14 AC-2).
enum WebviewChallengeKind {
  /// A CAPTCHA widget the host must present to a human.
  captcha,

  /// A login form the host must drive with real credentials.
  login,

  /// A second-factor prompt the host must complete.
  twoFactor,
}

/// A typed escalation raised when the page demands the host. Carries the
/// kind and the URL that raised it; the webview takes no further action.
class WebviewEscalation {
  final WebviewChallengeKind kind;
  final String url;
  final DateTime at;

  const WebviewEscalation({
    required this.kind,
    required this.url,
    DateTime? at,
  }) : at = at ?? DateTime.now();

  /// Codec from a channel `escalationEvents` payload.
  static WebviewEscalation? fromChannelArgs(Map<String, Object?> args) {
    final rawKind = args['kind'];
    final kind = switch (rawKind) {
      'captcha' => WebviewChallengeKind.captcha,
      'login' => WebviewChallengeKind.login,
      'twoFactor' => WebviewChallengeKind.twoFactor,
      _ => null,
    };
    if (kind == null) return null;
    final url = args['url'];
    if (url is! String?) {
      throw const WebviewException(
        'malformed_response',
        'An escalation event carried a wrong-typed url.',
        recoverable: false,
      );
    }
    return WebviewEscalation(kind: kind, url: url ?? '');
  }

  Map<String, Object?> toChannelArgs() => {
        'kind': kind.name,
        'url': url,
        'atMs': at.millisecondsSinceEpoch,
      };

  @override
  String toString() => 'WebviewEscalation(${kind.name}, $url)';
}

/// Lifecycle state a webview can be in beyond created/running (spec 011).
enum WebviewSuspension { running, suspended }

/// A navigation or cookie side effect expressed as an intent value — the
/// only way a caller changes page or store state (issue #14 architectural
/// contract). The service executes intents; nothing else mutates.
sealed class WebviewIntent {
  const WebviewIntent();
}

/// Navigate the webview to [url].
class LoadUrlIntent extends WebviewIntent {
  final WebviewUri url;
  final Map<String, String> headers;

  const LoadUrlIntent({required this.url, this.headers = const {}});
}

/// Store [cookie] in the partition's cookie store.
class SetCookieIntent extends WebviewIntent {
  final WebviewCookie cookie;

  const SetCookieIntent({required this.cookie});
}

/// Delete the cookie [name] for [url].
class DeleteCookieIntent extends WebviewIntent {
  final String url;
  final String name;
  final String? domain;
  final String path;

  const DeleteCookieIntent({
    required this.url,
    required this.name,
    this.domain,
    this.path = '/',
  });
}

/// A request to show the webview on screen, which must acquire a native slot.
class AttachNativeSlotIntent extends WebviewIntent {
  final String slotId;

  const AttachNativeSlotIntent({required this.slotId});
}

/// Detach the webview from its native slot.
class DetachNativeSlotIntent extends WebviewIntent {
  const DetachNativeSlotIntent();
}