import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:reestr_ts_demo/data/draft_photo_singleflight.dart';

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
}
