import 'dart:async';
import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../consent_runner.dart';
import '../derive/network_quiet.dart';
import 'vsv_consent_js.dart';

/// The live in-app browser as a [ConsentPage]. Everything runs in the page
/// world (the consent tools' globals live there). The controller is read on
/// every call, so a disposed view makes the call throw (the runner turns
/// that into a `notHandled` run) instead of hanging.
class WebViewConsentPage implements ConsentPage {
  final InAppWebViewController? Function() _controller;
  final Future<List<Map>> Function(String url) _cookies;
  Uri? _url;

  /// [url] is the page the run starts on; it follows the browser after each
  /// call ([currentUrl] must be synchronous for the runner).
  WebViewConsentPage(
      {required InAppWebViewController? Function() controller,
      required Future<List<Map>> Function(String url) cookies,
      required Uri url})
      : _controller = controller,
        _cookies = cookies,
        _url = url;

  static const _callTimeout = Duration(seconds: 10);

  /// Resource URLs from the live performance timeline: a same-URL reload
  /// starts a new one, which the runner detects.
  static const _resourcesJs = '(function() { try { '
      "return performance.getEntriesByType('resource')"
      '.map(function(e) { return e.name; }); '
      '} catch (e) { return []; } })()';

  @override
  Uri? get currentUrl => _url;

  Future<dynamic> _eval(String source) async {
    final c = _controller();
    if (c == null) throw StateError('the browser view is gone');
    final result = await c
        .evaluateJavascript(source: source, contentWorld: ContentWorld.PAGE)
        .timeout(_callTimeout);
    await _refreshUrl(c);
    return result;
  }

  Future<void> _refreshUrl(InAppWebViewController c) async {
    try {
      final u = await c.getUrl().timeout(_callTimeout);
      final parsed = u == null ? null : Uri.tryParse(u.toString());
      if (parsed != null && parsed.hasScheme) _url = parsed;
    } catch (_) {}
  }

  @override
  Future<Map<String, dynamic>?> consent(String op) async {
    // A reload wipes the helper: check every time.
    if (await _eval("typeof window.__vsv_consent === 'function'") != true) {
      await _eval(buildConsentScript());
    }
    return asStringMap(await _eval(consentCall(op)));
  }

  @override
  Future<List<String>> resourceUrls() async {
    final r = await _eval(_resourcesJs);
    return r is List
        ? [
            for (final e in r)
              if (e is String) e
          ]
        : const [];
  }

  @override
  Future<List<String>> cookieNames() async {
    final url = _url;
    if (url == null) return const [];
    final cookies = await _cookies(url.toString()).timeout(_callTimeout);
    return [
      for (final c in cookies)
        if (c['name'] is String) c['name'] as String
    ];
  }

  @override
  Future<void> waitQuiet(Duration cap) =>
      waitResourcesQuiet(() async => (await resourceUrls()).length, cap);
}

/// Polls [count] (the page's resource count) until it stops growing — the
/// live network-quiet rule with short steps — and returns within [cap]: a
/// poll that is still running when the cap is reached is not waited for.
Future<void> waitResourcesQuiet(Future<int> Function() count, Duration cap,
    {Duration interval = const Duration(milliseconds: 500),
    Duration quiet = const Duration(milliseconds: 1500)}) async {
  final policy = NetworkQuietPolicy(interval: interval, quiet: quiet, max: cap);
  if (!policy.enabled) return;
  final clock = Stopwatch()..start();
  var lastChange = Duration.zero;
  var last = -1;
  Duration left() => cap - clock.elapsed;
  while (!policy.done(
      elapsed: clock.elapsed, sinceLastChange: clock.elapsed - lastChange)) {
    await Future<void>.delayed(interval < left() ? interval : left());
    if (left() <= Duration.zero) return;
    final int n;
    try {
      n = await count().timeout(left());
    } on TimeoutException {
      return;
    }
    if (n != last) {
      last = n;
      lastChange = clock.elapsed;
    }
  }
}

/// The JS result as a string-keyed map; null when it is not an object.
Map<String, dynamic>? asStringMap(Object? raw) {
  var v = raw;
  if (v is String) {
    try {
      v = jsonDecode(v);
    } catch (_) {
      return null;
    }
  }
  if (v is! Map) return null;
  return {for (final e in v.entries) '${e.key}': e.value};
}
