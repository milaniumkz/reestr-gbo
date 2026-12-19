import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:reestr_ts_demo/data/inspection_location_session.dart';

final point = Position(
  latitude: 43.2,
  longitude: 76.9,
  timestamp: DateTime(2026, 12, 3),
  accuracy: 5,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);
void main() {
  test(
    'one GPS request and one address lookup for all steps and photos',
    () async {
      var locations = 0, addresses = 0;
      final pending = Completer<Position?>();
      final session = InspectionLocationSession(
        locate: (prompt) {
          locations++;
          return pending.future;
        },
        resolve: (p) async {
          addresses++;
          return 'Астана, улица Тест 1';
        },
      );
      final a = session.ready(allowPrompt: true);
      final b = session.point();
      pending.complete(point);
      expect(await a, same(point));
      expect(await b, same(point));
      for (var n = 0; n < 10; n++) {
        expect(await session.ready(), same(point));
        expect(await session.point(), same(point));
      }
      expect(locations, 1);
      expect(addresses, 1);
    },
  );
  test(
    'a restored draft never queries GPS or resolves an already saved address',
    () async {
      final session = InspectionLocationSession(
        position: Position.fromMap(point.toJson()),
        address: 'Астана, улица Тест 1',
        locate: (_) async => throw StateError('must not request GPS'),
        resolve: (_) async => throw StateError('must not resolve again'),
      );
      final restored = await session.ready();
      expect(restored!.latitude, point.latitude);
      expect((await session.point())!.longitude, point.longitude);
    },
  );
  test(
    'address lookup retries reuse the captured point without another GPS request',
    () async {
      var locations = 0, addresses = 0;
      final session = InspectionLocationSession(
        locate: (_) async {
          locations++;
          return point;
        },
        resolve: (_) async {
          addresses++;
          if (addresses == 1) throw StateError('temporary outage');
          return 'Астана, улица Тест 1';
        },
      );
      await expectLater(session.ready(allowPrompt: true), throwsStateError);
      expect(await session.ready(allowPrompt: true, retry: true), same(point));
      expect(locations, 1);
      expect(addresses, 2);
    },
  );
  test('a legacy draft background lookup never asks for permission', () async {
    final prompts = <bool>[];
    final session = InspectionLocationSession(
      locate: (allowed) async {
        prompts.add(allowed);
        return null;
      },
      resolve: (_) async => '',
    );
    expect(await session.ready(), isNull);
    expect(prompts, [false]);
    // Only an explicit user retry may request permission when no saved point exists.
    expect(await session.ready(allowPrompt: true, retry: true), isNull);
    expect(prompts, [false, true]);
  });
  test('each new inspection owns a separate location session', () async {
    var locations = 0;
    InspectionLocationSession create() => InspectionLocationSession(
      locate: (_) async {
        locations++;
        return point;
      },
      resolve: (_) async => 'Астана, улица Тест 1',
    );
    await create().ready(allowPrompt: true);
    await create().ready(allowPrompt: true);
    expect(locations, 2);
  });
  test('a GPS placeholder is never treated as a resolved address', () async {
    final session = InspectionLocationSession(
      position: point,
      address: 'GPS 43.2, 76.9',
      locate: (_) async => throw StateError('unexpected GPS'),
      resolve: (_) async => 'GPS 43.2, 76.9',
    );
    await expectLater(session.ready(), throwsStateError);
  });

  test(
    'GPS timeout is not cached and parallel silent retries share a fix',
    () async {
      final prompts = <bool>[];
      final session = InspectionLocationSession(
        locate: (allowed) async {
          prompts.add(allowed);
          return prompts.length == 1 ? null : point;
        },
        resolve: (_) async => 'Астана, улица Тест 1',
      );
      expect(await session.ready(allowPrompt: true), isNull);
      expect(await Future.wait([session.point(), session.ready()]), [
        point,
        point,
      ]);
      expect(prompts, [true, false]);
    },
  );
  test('late GPS response preserves restored draft point', () async {
    final pending = Completer<Position?>();
    final session = InspectionLocationSession(
      locate: (_) => pending.future,
      resolve: (_) async => '',
    );
    final first = session.point();
    session.position = point;
    pending.complete(null);
    expect(await first, same(point));
  });
}
