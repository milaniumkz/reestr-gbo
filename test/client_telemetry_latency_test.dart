import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reestr_ts_demo/data/client_telemetry.dart';

class HeldLocation extends GeolocatorPlatform {
  final result = Completer<Position>();
  int calls = 0;
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;
  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) {
    calls++;
    return result.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'API headers never request GPS even with previous diagnostic consent',
    () async {
      SharedPreferences.setMockInitialValues({
        'diagnosticLocationConsent': true,
      });
      final original = GeolocatorPlatform.instance, fake = HeldLocation();
      GeolocatorPlatform.instance = fake;
      try {
        final first = await ClientTelemetry.headers().timeout(
          const Duration(milliseconds: 500),
        );
        expect(first['X-Location-State'], 'not_requested');
        await pumpEventQueue();
        await ClientTelemetry.headers();
        expect(fake.calls, 0);
        expect(first.containsKey('X-Location-Lat'), isFalse);
      } finally {
        GeolocatorPlatform.instance = original;
      }
    },
  );
}
