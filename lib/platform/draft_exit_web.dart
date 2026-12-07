// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:convert';
import 'dart:html' as html;
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

final _requests = <String, Map<String, Object>>{};
bool _listening = false;

void rememberDraftExit(String url, Map<String, String> headers, String expiry) {
  _requests[url] = {
    'method': 'POST',
    'headers': {...headers, 'Content-Type': 'application/json'},
    'body': jsonEncode({'leaseExpiresAt': expiry}),
    'keepalive': true,
  };
  if (_listening) return;
  _listening = true;
  html.window.onPageHide.listen((event) {
    // A cached page is still an editor and can return without a new claim.
    if ((event as JSObject).getProperty<JSBoolean?>('persisted'.toJS)?.toDart ==
        true) {
      return;
    }
    for (final entry in _requests.entries) {
      try {
        (html.window as JSObject).callMethod<JSAny?>(
          'fetch'.toJS,
          entry.key.toJS,
          entry.value.jsify(),
        );
      } catch (_) {
        // Server-side expiry remains the fallback if the browser kills the tab.
      }
    }
  });
}

void forgetDraftExit([String? url]) {
  if (url == null) {
    _requests.clear();
  } else {
    _requests.remove(url);
  }
}
