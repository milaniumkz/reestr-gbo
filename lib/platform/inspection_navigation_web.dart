// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:convert';
import 'dart:html' as html;

const _key = 'ersi.active-inspection.v1';
String? activeInspectionDraft(String owner) {
  try {
    final value = jsonDecode(
      html.window.sessionStorage[_key] ??
          html.window.localStorage['$_key:$owner'] ??
          'null',
    );
    if (value is Map &&
        value['owner'] == owner &&
        value['draftId'] is String &&
        (value['draftId'] as String).isNotEmpty) {
      // Adopt the durable pointer into this page so an explicit exit clears
      // both copies, even after the browser discarded sessionStorage.
      html.window.sessionStorage[_key] = jsonEncode(value);
      return value['draftId'] as String;
    }
  } catch (_) {
    /* Opening a draft manually is always available. */
  }
  return null;
}

void setActiveInspectionDraft(String owner, String id) {
  try {
    final value = jsonEncode({'owner': owner, 'draftId': id});
    html.window.sessionStorage[_key] = value;
    html.window.localStorage['$_key:$owner'] = value;
  } catch (_) {}
}

void clearActiveInspectionDraft() {
  try {
    final value = jsonDecode(html.window.sessionStorage[_key] ?? 'null');
    if (value is Map && value['owner'] is String) {
      final durableKey = '$_key:${value['owner']}';
      if (html.window.localStorage[durableKey] ==
          html.window.sessionStorage[_key]) {
        html.window.localStorage.remove(durableKey);
      }
    }
    html.window.sessionStorage.remove(_key);
  } catch (_) {}
}

String? draftEditorToken(String owner, String id) {
  try {
    return html.window.sessionStorage['ersi.draft-editor.v1:$owner:$id'];
  } catch (_) {
    return null;
  }
}

void rememberDraftEditorToken(String owner, String id, String token) {
  try {
    html.window.sessionStorage['ersi.draft-editor.v1:$owner:$id'] = token;
  } catch (_) {}
}
