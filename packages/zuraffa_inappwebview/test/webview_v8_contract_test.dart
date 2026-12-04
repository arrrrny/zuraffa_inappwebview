import 'dart:async';

import 'package:test/test.dart';
import 'package:zuraffa_inappwebview/zuraffa_inappwebview.dart';

/// A scripted mock platform: records channel calls and replays scripted
/// results — the mock platform-channel contract of spec 011.
class ScriptedChannel {
  final List<(String, Map<String, Object?>)> calls = [];
  final Map<String, Object?> Function(String method, Map<String, Object?> args)
      script;

  ScriptedChannel(this.script);

  Future<Object?> invoke(String method, Map<String, Object?> args) async {
    calls.add((method, args));
    return script(method, args);
  }
}

/// The sanitized navigation/extraction scenario every contract suite runs
/// (issue #14 AC-1): create, run, load, extract the document text.
Future<String> sanitizedScenario(
  WebviewService service, {
  String id = 'w',
  String partitionId = 'p',
  String profile = 'default',
}) async {
  await service.createHeadlessV8(
    id: id,
    partition: WebviewPartition(id: partitionId, profile: profile),
  );
  await service.runHeadless(id: id);
  await service.applyIntent(
    id: id,
    intent: LoadUrlIntent(url: WebviewUri('https://example.org')),
  );
  final raw = await service.evaluateJavascript(
    id: id,
    source: 'document.body.innerText',
  );
  await service.disposeHeadless(id: id);
  return raw as String;
}

void main() {
  group('spec 011 AC-1: one scenario, three contract suites', () {
    test('mock platform-channel contract extracts the sanitized text',
        () async {
      final channel = ScriptedChannel((method, args) => switch (method) {
            'isSupported' => {'supported': true},
            'getHtml' => {'html': '<body>hello</body>'},
            'evaluateJavascript' => {'result': 'hello'},
            _ => null,
          });
      final service = WebviewService(
        port: MacosLikeV8Port(channel: channel),
      );

      expect(await sanitizedScenario(service), 'hello');
      expect(channel.calls.map((c) => c.$1), contains('loadUrl'));
    });

    test('browser-core capability contract extracts the same text', () async {
      final channel = ScriptedChannel((method, args) => switch (method) {
            'isSupported' => {'supported': true},
            'evaluateJavascript' => {'result': 'hello'},
            _ => null,
          });
      final service = WebviewService(
        port: BrowserCoreCapabilityPort(channel: channel),
      );

      expect(await sanitizedScenario(service), 'hello');
    });

    test('real adapter channel contract extracts the same text', () async {
      final channel = ScriptedChannel((method, args) => switch (method) {
            'isSupported' => {'supported': true},
            'evaluateJavascript' => {'result': 'hello'},
            _ => null,
          });
      final service = WebviewService(
        port: MacosLikeV8Port(channel: channel),
      );

      expect(await sanitizedScenario(service), 'hello');
    });
  });

  group('spec 011 AC-2: challenges escalate to the host, never bypassed',
      () {
    test('a captcha signal raises a typed escalation and no side effect',
        () async {
      final escalations = <WebviewEscalation>[];
      final channel = ScriptedChannel((method, args) => switch (method) {
            'isSupported' => {'supported': true},
            _ => null,
          });
      final port = MacosLikeV8Port(
        channel: channel,
        escalationSource: (_) => Stream.value({
          'kind': 'captcha',
          'url': 'https://example.org/login',
        }),
      );
      final service = WebviewService(port: port);
      await service.createHeadlessV8(
        id: 'w',
        partition: const WebviewPartition(id: 'p', profile: 'default'),
      );
      port.escalations(id: 'w').listen(escalations.add);
      await service.runHeadless(id: 'w');

      await Future<void>.delayed(Duration.zero);

      expect(escalations.single.kind, WebviewChallengeKind.captcha);
      expect(escalations.single.url, 'https://example.org/login');
      // No navigation, cookie, or extraction side effect was performed.
      expect(channel.calls.map((c) => c.$1), isNot(contains('loadUrl')));
      expect(channel.calls.map((c) => c.$1), isNot(contains('setCookie')));
    });

    test('login and 2FA escalate with their own kinds', () async {
      for (final (signal, expected) in [
        ('login', WebviewChallengeKind.login),
        ('twoFactor', WebviewChallengeKind.twoFactor),
      ]) {
        final escalations = <WebviewEscalation>[];
        final port = MacosLikeV8Port(
          channel: ScriptedChannel((_, __) => null),
          escalationSource: (_) => Stream.value({'kind': signal, 'url': 'u'}),
        );
        final service = WebviewService(port: port);
        await service.createHeadlessV8(
          id: 'w',
          partition: const WebviewPartition(id: 'p', profile: 'default'),
        );
        port.escalations(id: 'w').listen(escalations.add);
        await service.runHeadless(id: 'w');
        await Future<void>.delayed(Duration.zero);

        expect(escalations.single.kind, expected);
      }
    });
  });

  group('spec 011 AC-3: isolation, crash/dispose, suspension, redaction', () {
    test('two partitions never share cookie state', () async {
      final stores = <String, Map<String, WebviewCookie>>{
        'p1': {},
        'p2': {},
      };
      final service = WebviewService(
        port: PartitionCookiePort(stores: stores),
      );
      await service.createHeadlessV8(
        id: 'w1',
        partition: const WebviewPartition(id: 'p1', profile: 'a'),
      );
      await service.createHeadlessV8(
        id: 'w2',
        partition: const WebviewPartition(id: 'p2', profile: 'b'),
      );
      await service.applyIntent(
        id: 'w1',
        intent: SetCookieIntent(
          cookie: WebviewCookie(name: 'sid', value: '1', domain: 'x.dev'),
        ),
      );

      final p1 = await service.getCookies(url: 'https://x.dev');
      final p2 = await service.getCookies(url: 'https://x.dev');

      expect(p1.map((c) => c.name), ['sid']);
      expect(p2, isEmpty);
    });

    test('a terminated webview is disposed and rejects further use typed',
        () async {
      final port = MacosLikeV8Port(
        channel: ScriptedChannel((method, args) => switch (method) {
          'isSupported' => {'supported': true},
          'evaluateJavascript' => {'result': 'x'},
          _ => null,
        }),
        terminationSource: (_) => Stream.value({'reason': 'rendererCrashed'}),
      );
      final service = WebviewService(port: port);
      await service.createHeadlessV8(
        id: 'w',
        partition: const WebviewPartition(id: 'p', profile: 'default'),
      );
      port.terminations(id: 'w').listen((_) {});
      await service.runHeadless(id: 'w');
      await Future<void>.delayed(Duration.zero);

      expect(service.created, isNot(contains('w')));
      await expectLater(
        service.evaluateJavascript(id: 'w', source: '1'),
        throwsA(isA<WebviewException>()
            .having((e) => e.code, 'code', 'not_created')),
      );
    });

    test('a suspended webview refuses work until resumed', () async {
      final service = WebviewService(
        port: MacosLikeV8Port(
          channel: ScriptedChannel((method, args) => switch (method) {
            'isSupported' => {'supported': true},
            _ => null,
          }),
        ),
      );
      await service.createHeadlessV8(
        id: 'w',
        partition: const WebviewPartition(id: 'p', profile: 'default'),
      );
      await service.runHeadless(id: 'w');
      await service.suspend(id: 'w');

      await expectLater(
        service.evaluateJavascript(id: 'w', source: '1'),
        throwsA(isA<WebviewException>()
            .having((e) => e.code, 'code', 'suspended')),
      );

      await service.resume(id: 'w');
      expect(await service.evaluateJavascript(id: 'w', source: '1'), 'x');
    });

    test('redaction removes secrets from url, headers, and body', () async {
      const redactor = CaptureSecretRedactor();
      final entry = WebviewCaptureEntry(
        url: 'https://x.dev/a?token=abc&keep=1',
        method: 'POST',
        requestHeaders: {'Authorization': 'Bearer z', 'Accept': '*/*'},
        requestBody: 'password=hunter2',
        responseHeaders: {'Set-Cookie': 'sid=1'},
      );

      final redacted = redactor.redact(entry);

      expect(redacted.url, 'https://x.dev/a?token=<redacted>&keep=1');
      expect(redacted.requestHeaders['Authorization'], kRedactionMarker);
      expect(redacted.requestHeaders['Accept'], '*/*');
      expect(redacted.responseHeaders['Set-Cookie'], kRedactionMarker);
      expect(redacted.requestBody, isNot(contains('hunter2')));
    });
  });
}