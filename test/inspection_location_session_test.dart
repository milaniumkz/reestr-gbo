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
      final start = session.start();
      final a = session.ready();
      final b = session.point();
      pending.complete(point);
      expect(await start, same(point));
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
      await session.start();
      await expectLater(session.ready(), throwsStateError);
      expect(await session.ready(), same(point));
      expect(locations, 1);
      expect(addresses, 2);
    },
  );
  test('only entering a draft without coordinates may request GPS', () async {
    final prompts = <bool>[];
    final session = InspectionLocationSession(
      locate: (allowed) async {
        prompts.add(allowed);
        return null;
      },
      resolve: (_) async => '',
    );
    expect(await session.ready(), isNull);
    expect(prompts, isEmpty);
    await session.start();
    await session.start();
    expect(await session.ready(), isNull);
    expect(prompts, [true]);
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
    await create().start();
    await create().start();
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
    'GPS timeout never causes another request during the inspection',
    () async {
      final prompts = <bool>[];
      final session = InspectionLocationSession(
        locate: (allowed) async {
          prompts.add(allowed);
          return prompts.length == 1 ? null : point;
        },
        resolve: (_) async => 'Астана, улица Тест 1',
      );
      expect(await session.start(), isNull);
      expect(await Future.wait([session.point(), session.ready()]), [
        null,
        null,
      ]);
      expect(prompts, [true]);
    },
  );
  test('late GPS response preserves restored draft point', () async {
    final pending = Completer<Position?>();
    final session = InspectionLocationSession(
      locate: (_) => pending.future,
      resolve: (_) async => '',
    );
    final first = session.start();
    session.position = point;
    pending.complete(null);
    expect(await first, same(point));
  });
}
