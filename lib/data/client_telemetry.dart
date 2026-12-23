import 'package:flutter/foundation.dart';

class ClientTelemetry {
  static String? _draftMismatch;
  static void recordDraftMismatch(String? reason) {
    final safe = reason?.replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '');
    _draftMismatch = safe?.substring(0, safe.length.clamp(0, 45));
  }

  static Future<Map<String, String>> headers() async {
    const version = String.fromEnvironment(
      'APP_VERSION',
      defaultValue: '1.0.0-technical-diagnostics-3',
    );
    return {
      'X-App-Version': _draftMismatch == null
          ? version
          : '$version;draft=$_draftMismatch',
      'X-Client-Platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
      'X-Location-State': 'not_requested',
    };
  }
}
