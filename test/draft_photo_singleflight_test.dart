import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:reestr_ts_demo/data/draft_photo_singleflight.dart';
import 'package:reestr_ts_demo/data/api_client.dart';

void main() {
  test(
    'identical rapid confirmation before local checkpoint joins one request',
    () async {
      final flight = DraftPhotoSingleFlight();
      final checkpoint = Completer<void>();
      const key = ('owner', 'org', 'draft', 'slot', 'file', 'checksum');
      var writes = 0;
      final a = flight.run(key, () async {
        await checkpoint.future;
        writes++;
      });
      final b = flight.run(key, () async {
        writes++;
      });
      expect(identical(a, b), isTrue);
      checkpoint.complete();
      await Future.wait([a, b]);
      expect(writes, 1);
    },
  );
  test(
    'replacement, separate slot or account cannot join a pending original',
    () async {
      final flight = DraftPhotoSingleFlight();
      final checkpoint = Completer<void>();
      final first = flight.run((
        'owner',
        'org',
        'draft',
        'slot',
        'file',
        'old',
      ), () => checkpoint.future);
      var writes = 0;
      for (final key in [
        ('owner', 'org', 'draft', 'slot', 'file', 'new'),
        ('other', 'org', 'draft', 'slot', 'file', 'old'),
        ('owner', 'new-org', 'draft', 'slot', 'file', 'old'),
        ('owner', 'org', 'draft', 'other-slot', 'file', 'old'),
        ('owner', 'org', 'other-draft', 'slot', 'file', 'old'),
      ]) {
        await expectLater(
          flight.run(key, () async {
            writes++;
          }),
          throwsStateError,
        );
      }
      checkpoint.complete();
      await first;
      await flight.run(
        ('owner', 'org', 'draft', 'slot', 'file', 'new'),
        () async {
          writes++;
        },
      );
      expect(writes, 1);
    },
  );
  test(
    'failure clears only its flight and permits a deliberate retry',
    () async {
      final flight = DraftPhotoSingleFlight();
      await expectLater(
        flight.run('key', () async {
          throw StateError('failed');
        }),
        throwsStateError,
      );
      var writes = 0;
      await flight.run('key', () async {
        writes++;
      });
      expect(writes, 1);
    },
  );
  test(
    'out of order background completions cannot lower queued generation',
    () {
      final queue = DraftCheckpointGenerations();
      expect(queue.observe('draft', 3), isTrue);
      expect(queue.observe('draft', 1), isFalse);
      expect(queue.isCurrent('draft', 2), isFalse);
      expect(queue.observe('draft', 4), isTrue);
      expect(queue.isCurrent('draft', 3), isFalse);
      expect(queue.isCurrent('draft', 4), isTrue);
      expect(queue.observe('other', 1), isTrue);
    },
  );

  test(
    'foreground exhaustion carries read-first requirement into later background checkpoint',
    () async {
      final state = DraftWriteAcknowledgements();
      const key = ('owner', 'org', 'draft', 'photo-slot');
      final calls = <bool>[];
      Future<void> noWait(Duration _) async {}
      await expectLater(
        state.run(key, (readFirst) async {
          calls.add(readFirst);
          throw const ApiException(503, 'unknown acknowledgement');
        }, wait: noWait),
        throwsA(isA<ApiException>()),
      );
      expect(calls, [false, true, true]);
      expect(
        await state.run(key, (readFirst) async {
          calls.add(readFirst);
          return 1;
        }, wait: noWait),
        1,
      );
      expect(calls, [false, true, true, true]);
      await state.run(key, (readFirst) async {
        expect(readFirst, isFalse);
      });
    },
  );
  test(
    'uncertainty is scoped by owner org draft and slot; typed conflict stops it',
    () async {
      final state = DraftWriteAcknowledgements();
      const key = ('owner', 'org', 'draft', 'slot');
      await expectLater(
        state.run(key, (_) async {
          throw const ApiException(500, 'unknown');
        }),
        throwsA(isA<ApiException>()),
      );
      for (final other in [
        ('other', 'org', 'draft', 'slot'),
        ('owner', 'other', 'draft', 'slot'),
        ('owner', 'org', 'other', 'slot'),
        ('owner', 'org', 'draft', 'other'),
      ]) {
        await state.run(other, (readFirst) async {
          expect(readFirst, isFalse);
        });
      }
      await expectLater(
        state.run(key, (readFirst) async {
          expect(readFirst, isTrue);
          throw const ApiException(409, 'busy', code: 'DRAFT_BUSY');
        }),
        throwsA(isA<ApiException>()),
      );
      await state.run(key, (readFirst) async {
        expect(readFirst, isFalse);
      });
    },
  );
}
