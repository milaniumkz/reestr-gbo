import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reestr_ts_demo/data/api_client.dart';
import 'package:reestr_ts_demo/data/repositories.dart';

void main() {
  InspectionRepository repo(http.Client client, {String? role}) =>
      InspectionRepository(
        ApiClient(baseUrl: 'http://127.0.0.1/api/v1', httpClient: client)
          ..inspectionWorkspace = role,
      );

  http.Response body(Map<String, dynamic> value) =>
      http.Response(jsonEncode(value), 200);

  testWidgets(
    'one stalled page cannot keep an entire role queue waiting forever',
    (t) async {
      final stalled = Completer<http.Response>();
      final found = <String>[];
      final inspections = repo(
        MockClient((r) async {
          final status = r.url.queryParameters['status'];
          final page = r.url.queryParameters['page'];
          found.add('$status:$page');
          if (page == '2') return stalled.future;
          if (page == '1') {
            return body({
              'items': [
                {'id': 'synthetic', 'status': 'submitted'},
              ],
              'total': 101,
            });
          }
          return body({'items': []});
        }),
        role: 'quality_control',
      );
      final result = expectLater(
        inspections.list(),
        throwsA(isA<TimeoutException>()),
      );
      await t.pump();
      expect(
        found,
        containsAll(<String>['submitted:1', 'submitted:2', 'null:null']),
      );
      await t.pump(const Duration(seconds: 26));
      await result;
      stalled.complete(body({'items': []}));
      await t.pump();
      expect(found, hasLength(3));
    },
  );

  testWidgets(
    'a lost inspector submission is reconciled without issuing another write',
    (t) async {
      final stalled = Completer<http.Response>();
      var writes = 0, reads = 0;
      final inspections = repo(
        MockClient((r) async {
          if (r.method == 'PATCH') {
            writes++;
            return stalled.future;
          }
          reads++;
          return body({'id': 'fixture', 'status': 'submitted'});
        }),
      );
      final result = inspections.submitToQuality('fixture');
      await t.pump();
      expect(writes, 1);
      expect(reads, 0);
      await t.pump(const Duration(seconds: 36));
      expect((await result).status, 'submitted');
      expect(writes, 1);
      expect(reads, 1);
      stalled.complete(body({'id': 'fixture', 'status': 'submitted'}));
      await t.pump();
      expect(writes, 1);
    },
  );
}
