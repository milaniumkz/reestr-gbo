import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:reestr_ts_demo/data/inspection_position.dart';
import 'package:reestr_ts_demo/data/inspection_location_session.dart';

Position point({
  double latitude = 51.1,
  double longitude = 71.4,
  double heading = double.nan,
  double speed = double.infinity,
}) => Position(
  latitude: latitude,
  longitude: longitude,
  timestamp: DateTime.utc(2026, 12, 4),
  accuracy: 5,
  altitude: double.nan,
  altitudeAccuracy: double.infinity,
  heading: heading,
  headingAccuracy: double.nan,
  speed: speed,
  speedAccuracy: double.nan,
  floor: 2,
  isMocked: false,
);
void main() {
  test(
    'unknown optional Safari measurements never block JSON or change the actual point',
    () {
      final raw = point();
      expect(
        () => jsonEncode(raw.toJson()),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );
      final fixed = normalizeInspectionPosition(raw)!;
      expect(fixed.latitude, 51.1);
      expect(fixed.longitude, 71.4);
      expect(fixed.accuracy, 5);
      expect(fixed.timestamp, raw.timestamp);
      expect(fixed.floor, 2);
      expect(fixed.heading, 0);
      expect(fixed.speed, 0);
      expect(fixed.altitude, 0);
      expect(() => jsonEncode(inspectionPositionJson(raw)), returnsNormally);
    },
  );
  test(
    'invalid actual coordinates are rejected rather than replaced by zero',
    () {
      for (final raw in [
        point(latitude: double.nan),
        point(longitude: double.infinity),
        point(latitude: 91),
        point(longitude: -181),
      ]) {
        expect(normalizeInspectionPosition(raw), isNull);
        expect(inspectionPositionJson(raw), isNull);
      }
    },
  );
  test(
    'a session normalizes fresh and restored points with one GPS request',
    () async {
      var requests = 0;
      final session = InspectionLocationSession(
        locate: (_) async {
          requests++;
          return point();
        },
        resolve: (_) async => 'Астана, улица Тест 1',
      );
      expect(await session.point(), isNull);
      expect(requests, 0);
      await session.start();
      expect((await session.ready())!.heading, 0);
      await session.ready();
      expect(requests, 1);
      session.position = point();
      expect(() => jsonEncode(session.position!.toJson()), returnsNormally);
      final restored = InspectionLocationSession(
        position: point(),
        locate: (_) async => throw StateError('Unexpected GPS'),
        resolve: (_) async => 'Address',
      );
      expect((await restored.point())!.speed, 0);
    },
  );
}
