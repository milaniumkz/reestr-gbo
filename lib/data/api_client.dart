import '../platform/draft_exit.dart';
import 'client_telemetry.dart';
import '../platform/session_refresh_lock.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ApiClient {
  ApiClient({required this.baseUrl, http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  final String baseUrl;
  final http.Client _http;
  String? _accessToken;
  String? inspectionWorkspace;
  final draftEditorTokens = <String, String>{};
  bool _sessionInvalidated = false;
  Future<bool>? _refreshing;
  void Function()? onSessionInvalidated;

  void setAccessToken(String? token) {
    _accessToken = token;
    if (token == null) {
      inspectionWorkspace = null;
      forgetDraftExit();
      draftEditorTokens.clear();
    }
    if (token != null) _sessionInvalidated = false;
  }

  Future<Map<String, dynamic>> getJson(String path) async {
    final response = await _http.get(
      _uri(path),
      headers: {..._headersFor(path), ...await ClientTelemetry.headers()},
    );
    if (response.statusCode == 401 &&
        (!path.startsWith('/auth/') ||
            path.startsWith('/auth/recovery/requests') ||
            path.startsWith('/auth/identity/') ||
            path == '/auth/password/update') &&
        await _refreshAccessToken()) {
      return getJson(path);
    }
    return _decode(response);
  }

  Future<Map<String, dynamic>> postJson(
    String path,
    Map<String, dynamic> body, {
    Map<String, String> extraHeaders = const {},
  }) async {
    late final http.Response response;
    try {
      final pending = _http.post(
        _uri(path),
        headers: {
          ..._headersFor(path),
          ...await ClientTelemetry.headers(),
          'Content-Type': 'application/json',
          ...extraHeaders,
        },
        body: jsonEncode(body),
      );
      response = await ((path == '/auth/login' || path == '/auth/refresh')
          ? pending.timeout(const Duration(seconds: 25))
          : pending);
    } on http.ClientException {
      throw const ApiException(
        0,
        'Не удалось связаться с сервером. Повторите действие.',
      );
    } on TimeoutException {
      throw const ApiException(
        0,
        'Сервер не ответил вовремя. Повторите действие.',
      );
    }
    if (response.statusCode == 401 &&
        (!path.startsWith('/auth/') ||
            path.startsWith('/auth/recovery/requests') ||
            path.startsWith('/auth/identity/') ||
            path == '/auth/password/update') &&
        await _refreshAccessToken()) {
      return postJson(path, body, extraHeaders: extraHeaders);
    }
    return _decode(response);
  }

  Future<Map<String, dynamic>> patchJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    final response = await _http.patch(
      _uri(path),
      headers: {
        ..._headersFor(path),
        ...await ClientTelemetry.headers(),
        'Content-Type': 'application/json',
      },
      body: jsonEncode(body),
    );
    if (response.statusCode == 401 &&
        (!path.startsWith('/auth/') ||
            path.startsWith('/auth/recovery/requests') ||
            path.startsWith('/auth/identity/') ||
            path == '/auth/password/update') &&
        await _refreshAccessToken()) {
      return patchJson(path, body);
    }
    return _decode(response);
  }

  Future<Map<String, dynamic>> putJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    final response = await _http.put(
      _uri(path),
      headers: {
        ..._headersFor(path),
        ...await ClientTelemetry.headers(),
        'Content-Type': 'application/json',
      },
      body: jsonEncode(body),
    );
    if (response.statusCode == 401 &&
        (!path.startsWith('/auth/') ||
            path.startsWith('/auth/recovery/requests') ||
            path.startsWith('/auth/identity/') ||
            path == '/auth/password/update') &&
        await _refreshAccessToken()) {
      return putJson(path, body);
    }
    return _decode(response);
  }

  Future<Map<String, dynamic>> deleteJson(String path) async {
    final response = await _http.delete(
      _uri(path),
      headers: {..._headersFor(path), ...await ClientTelemetry.headers()},
    );
    if (response.statusCode == 401 && await _refreshAccessToken()) {
      return deleteJson(path);
    }
    return _decode(response);
  }

  Future<Map<String, dynamic>> postMultipart(
    String path, {
    required String fieldName,
    required String filename,
    required List<int> bytes,
    String? contentType,
    Map<String, String> fields = const {},
  }) async {
    final request = http.MultipartRequest('POST', _uri(path));
    request.headers.addAll({
      ..._headersFor(path),
      ...await ClientTelemetry.headers(),
    });
    request.fields.addAll(fields);
    request.files.add(
      http.MultipartFile.fromBytes(
        fieldName,
        bytes,
        filename: filename,
        contentType: contentType == null ? null : _mediaType(contentType),
      ),
    );
    final streamed = await _http.send(request);
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode == 401 &&
        (!path.startsWith('/auth/') ||
            path.startsWith('/auth/recovery/requests') ||
            path.startsWith('/auth/identity/') ||
            path == '/auth/password/update') &&
        await _refreshAccessToken()) {
      return postMultipart(
        path,
        fieldName: fieldName,
        filename: filename,
        bytes: bytes,
        contentType: contentType,
        fields: fields,
      );
    }
    return _decode(response);
  }

  Future<Uint8List> getBytes(String path) async {
    final response = await _http.get(
      _uri(path),
      headers: {..._headersFor(path), ...await ClientTelemetry.headers()},
    );
    if (response.statusCode == 401 && await _refreshAccessToken()) {
      return getBytes(path);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _decode(response);
    }
    return response.bodyBytes;
  }

  Map<String, dynamic> rememberDraftLease(Map<String, dynamic> record) {
    final id = record['id'], expiry = record['leaseExpiresAt'];
    if (id is String && expiry is String && _accessToken != null) {
      final path = '/inspection-drafts/$id/release';
      rememberDraftExit(_uri(path).toString(), _headersFor(path), expiry);
    }
    return record;
  }

  void forgetDraftLease(String id) =>
      forgetDraftExit(_uri('/inspection-drafts/$id/release').toString());

  Uri _uri(String path) {
    final uri = Uri.parse('$baseUrl$path');
    if (path.split('?').first == '/auth/identity/status') {
      return uri.replace(
        queryParameters: {
          ...uri.queryParameters,
          '_fresh': '${DateTime.now().microsecondsSinceEpoch}',
        },
      );
    }
    return uri;
  }

  Map<String, String> _headersFor(String path) {
    final id = RegExp(
      r'^/inspection-drafts/([^/?]+)',
    ).firstMatch(path)?.group(1);
    return {
      ..._headers,
      if (draftEditorTokens[id] != null)
        'X-Draft-Editor': draftEditorTokens[id]!,
    };
  }

  Map<String, String> get _headers => {
    if (inspectionWorkspace == 'inspector')
      'X-Inspection-Workspace': 'inspector',
    if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
  };

  Map<String, dynamic> _decode(http.Response response) {
    final failed = response.statusCode < 200 || response.statusCode >= 300;
    final Object? decoded;
    try {
      decoded = response.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(response.body);
    } on FormatException {
      if (!failed) rethrow;
      // A gateway may send an HTML error page while the connection is weak.
      // Keep the status for draft recovery; do not surface proxy markup.
      throw ApiException(
        response.statusCode,
        response.statusCode >= 500
            ? 'Сервер недоступен, попробуйте ещё раз'
            : 'Не удалось выполнить действие',
      );
    }
    if (failed) {
      throw ApiException(
        response.statusCode,
        _errorMessage(decoded),
        code: decoded is Map ? decoded['code']?.toString() : null,
      );
    }
    if (decoded is Map<String, dynamic>) return decoded;
    return {'items': decoded};
  }

  String _errorMessage(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final message = decoded['message'];
      if (message is List) return message.join(', ');
      if (message != null) return message.toString();
      final error = decoded['error'];
      if (error != null) return error.toString();
    }
    return decoded.toString();
  }

  Future<bool> _refreshAccessToken() {
    final pending = _refreshing;
    if (pending != null) return pending;
    final next = _performRefresh();
    _refreshing = next;
    return next.whenComplete(() {
      if (identical(_refreshing, next)) _refreshing = null;
    });
  }

  Future<bool> _performRefresh() =>
      withSessionRefreshLock(_performLockedRefresh);

  Future<bool> _performLockedRefresh() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final latestAccess = prefs.getString('accessToken');
    if (_differentSession(_accessToken, latestAccess)) return false;
    if (_canUseRotatedAccessToken(_accessToken, latestAccess)) {
      _accessToken = latestAccess;
      return true;
    }
    final refreshToken = prefs.getString('refreshToken');
    if (refreshToken == null || refreshToken.isEmpty) {
      if (_accessToken != null) await invalidateSession();
      return false;
    }
    try {
      final response = await _http.post(
        _uri('/auth/refresh'),
        headers: {
          ...await ClientTelemetry.headers(),
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'refreshToken': refreshToken}),
      );
      // Observe other tabs before accepting/refusing a rotated token. Cached
      // SharedPreferences must never revoke a newer browser session.
      await prefs.reload();
      if (prefs.getString('refreshToken') != refreshToken) {
        final latest = prefs.getString('accessToken');
        if (_canUseRotatedAccessToken(_accessToken, latest)) {
          _accessToken = latest;
          return true;
        }
        return false;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          await invalidateSession();
        }
        return false;
      }
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final accessToken = decoded['accessToken']?.toString();
      final nextRefreshToken = decoded['refreshToken']?.toString();
      final sessionExpiresAt = decoded['sessionExpiresAt']?.toString();
      if (accessToken == null || accessToken.isEmpty) return false;
      _accessToken = accessToken;
      await prefs.setString('accessToken', accessToken);
      if (nextRefreshToken != null && nextRefreshToken.isNotEmpty) {
        await prefs.setString('refreshToken', nextRefreshToken);
      }
      if (sessionExpiresAt != null && sessionExpiresAt.isNotEmpty) {
        await prefs.setString('sessionExpiresAt', sessionExpiresAt);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  bool _differentSession(String? current, String? latest) {
    if (current == null || latest == null || current == latest) return false;
    try {
      Map<String, dynamic> payload(String token) =>
          jsonDecode(
                utf8.decode(
                  base64Url.decode(base64Url.normalize(token.split('.')[1])),
                ),
              )
              as Map<String, dynamic>;
      final a = payload(current), b = payload(latest);
      return a['sub'] is String &&
          a['sid'] is String &&
          b['sub'] is String &&
          b['sid'] is String &&
          (a['sub'] != b['sub'] || a['sid'] != b['sid'] || a['pv'] != b['pv']);
    } catch (_) {
      return false;
    }
  }

  bool _canUseRotatedAccessToken(String? current, String? latest) {
    if (current == null || latest == null || current == latest) return false;
    try {
      Map<String, dynamic> payload(String token) =>
          jsonDecode(
                utf8.decode(
                  base64Url.decode(base64Url.normalize(token.split('.')[1])),
                ),
              )
              as Map<String, dynamic>;
      final a = payload(current), b = payload(latest);
      return a['sub'] is String &&
          a['sid'] is String &&
          a['sub'] == b['sub'] &&
          a['sid'] == b['sid'] &&
          a['pv'] == b['pv'] &&
          b['exp'] is num &&
          (b['exp'] as num) > DateTime.now().millisecondsSinceEpoch / 1000 + 5;
    } catch (_) {
      return false;
    }
  }

  Future<void> invalidateSession() async {
    await _clearLocalAuth();
    if (!_sessionInvalidated) {
      _sessionInvalidated = true;
      onSessionInvalidated?.call();
    }
  }

  Future<void> _clearLocalAuth() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('accessToken');
    await prefs.remove('refreshToken');
    await prefs.remove('sessionUser');
    await prefs.remove('lastRoleCode');
    await prefs.remove('lastOrganizationBin');
    await prefs.remove('sessionExpiresAt');
    _accessToken = null;
    forgetDraftExit();
  }
}

MediaType _mediaType(String value) {
  final parts = value.split('/');
  return MediaType(parts.first, parts.length > 1 ? parts[1] : 'octet-stream');
}

class ApiException implements Exception {
  const ApiException(this.statusCode, this.message, {this.code});
  final String? code;

  final int statusCode;
  final String message;

  @override
  String toString() => 'ApiException($statusCode): $message';
}
