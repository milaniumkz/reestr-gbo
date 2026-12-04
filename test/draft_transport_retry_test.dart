import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:reestr_ts_demo/data/api_client.dart';
import 'package:reestr_ts_demo/data/draft_transport_retry.dart';
import 'package:reestr_ts_demo/data/draft_write_recovery.dart';

void main() {
  for (final error in [
    const ApiException(0, 'network'),
    const ApiException(503, 'unavailable'),
    TimeoutException('timeout'),
    http.ClientException('offline'),
  ]) {
    test('recovers a temporary draft transport failure: $error', () async {
      var calls = 0;
      final delays = <Duration>[];
      final result = await retryDraftTransport(
        () async {
          if (++calls < 3) throw error;
          return 'saved';
        },
        wait: (d) async {
          delays.add(d);
        },
      );
      expect(result, 'saved');
      expect(calls, 3);
      expect(delays.length, 2);
    });
  }
  for (final code in [400, 401, 403, 409, 413, 422]) {
    test('never retries rejection $code', () async {
      var calls = 0;
      await expectLater(
        retryDraftTransport(() async {
          calls++;
          throw ApiException(code, 'denied');
        }, wait: (_) async {}),
        throwsA(isA<ApiException>()),
      );
      expect(calls, 1);
    });
  }
  test('persistent outage has a finite retry limit', () async {
    var calls = 0;
    await expectLater(
      retryDraftTransport(() async {
        calls++;
        throw const ApiException(503, 'unavailable');
      }, wait: (_) async {}),
      throwsA(isA<ApiException>()),
    );
    expect(calls, 3);
  });
  test(
    'retry of a lost response confirms original commit instead of duplicating it',
    () async {
      var writes = 0, reads = 0;
      const fields = {
        'localDraftId': 'draft',
        'organizationId': 'org',
        'screen': 15,
      };
      final row = <String, dynamic>{
        'id': 'draft',
        'userId': 'owner',
        'organizationId': 'org',
        'version': 1,
        'fields': fields,
        'files': <String, dynamic>{},
      };
      final result = await retryDraftTransport(
        () => recoverDraftWrite(
          write: (v) async {
            writes++;
            throw const ApiException(503, 'lost');
          },
          read: () async {
            reads++;
            return row;
          },
          id: 'draft',
          owner: 'owner',
          organizationId: 'org',
          version: 0,
          fields: fields,
          photoChecksums: {},
          knownPhotoChecksums: {},
        ),
        wait: (_) async {},
      );
      expect(result['version'], 1);
      expect(writes, 1);
      expect(reads, 1);
    },
  );
}
