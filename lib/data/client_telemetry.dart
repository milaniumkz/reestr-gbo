import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Opt-in diagnostics. Client coordinates are never proof of physical presence.
class ClientTelemetry {
  static String? _draftMismatch;
  static void recordDraftMismatch(String? reason) {
    final safe = reason?.replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '');
    _draftMismatch = safe?.substring(0, safe.length.clamp(0, 45));
  }

  static Map<String, String> _location = {'X-Location-State': 'not_requested'};
  static DateTime? _checkedAt;
  static Future<void>? _refreshing;
  static Future<void> allowLocation() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('diagnosticLocationConsent', true);
    try {
      await Geolocator.requestPermission();
    } catch (_) {}
    _checkedAt = null;
    await headers();
  }

  static Future<Map<String, String>> headers() async {
    if (_checkedAt == null ||
        DateTime.now().difference(_checkedAt!).inMinutes >= 5) {
      if (_refreshing == null) {
        final pending = _refresh();
        _refreshing = pending;
        // Optional diagnostics must never hold login or photo uploads behind GPS.
        unawaited(pending.whenComplete(() => _refreshing = null));
      }
    }
    const version = String.fromEnvironment(
      'APP_VERSION',
      defaultValue: '1.0.0-technical-diagnostics-3',
    );
    return {
      'X-App-Version': _draftMismatch == null
          ? version
          : '$version;draft=$_draftMismatch',
      'X-Client-Platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
      ..._location,
    };
  }

  static Future<void> _refresh() async {
    _checkedAt = DateTime.now();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('diagnosticLocationConsent') != true) {
        _location = {'X-Location-State': 'not_requested'};
        return;
      }
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _location = {'X-Location-State': 'denied'};
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 4),
        ),
      );
      _location = {
        'X-Location-State': 'available',
        'X-Location-Lat': '${position.latitude}',
        'X-Location-Lng': '${position.longitude}',
        'X-Location-Accuracy': '${position.accuracy}',
        'X-Location-At': position.timestamp.toUtc().toIso8601String(),
      };
    } catch (_) {
      _location = {'X-Location-State': 'unavailable'};
    }
  }
}
