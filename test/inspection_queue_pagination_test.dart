import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reestr_ts_demo/data/api_client.dart';
import 'package:reestr_ts_demo/data/repositories.dart';

Map<String, dynamic> row(String id, String status) => {
  'id': id,
  'status': status,
  'vehicle': {'plateNumber': id},
};
http.Response ok(Object value) => http.Response(
  jsonEncode(value),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'quality queue includes old records beyond recent history and every queue page',
    () async {
      final seen = <Uri>[];
      final api = ApiClient(
        baseUrl: 'https://example.test',
        httpClient: MockClient((r) async {
          seen.add(r.url);
          final q = r.url.queryParameters;
          expect(q['organizationId'], 'org-one');
          if (q['status'] == 'submitted') {
            final page = int.parse(q['page']!);
            return ok({
              'total': 101,
              'items': [
                for (var n = (page - 1) * 100; n < (page == 1 ? 100 : 101); n++)
                  row('old-$n', 'submitted'),
              ],
            });
          }
          return ok({
            'total': 957,
            'items': [
              row('old-0', 'draft'),
              for (var n = 1; n < 20; n++) row('new-$n', 'approved'),
            ],
          });
        }),
      )..inspectionWorkspace = 'quality_control';
      final result = await InspectionRepository(
        api,
      ).list(organizationId: 'org-one');
      expect(result.length, 120);
      expect(result.firstWhere((r) => r.id == 'old-100').status, 'submitted');
      expect(result.firstWhere((r) => r.id == 'old-0').status, 'submitted');
      expect(
        seen.where((r) => r.queryParameters['status'] == 'submitted').length,
        2,
      );
      expect(seen.length, 3);
    },
  );
  test(
    'manager queue follows selected mode; inspector keeps a bounded recent list',
    () async {
      final requests = <Uri>[];
      final api = ApiClient(
        baseUrl: 'https://example.test',
        httpClient: MockClient((r) async {
          requests.add(r.url);
          final status = r.url.queryParameters['status'];
          return ok({
            'total': 1,
            'items': [row(status ?? 'history', status ?? 'approved')],
          });
        }),
      );
      final repo = InspectionRepository(api);
      api.inspectionWorkspace = 'admin';
      expect(
        (await repo.list()).map((r) => r.id),
        contains('quality_approved'),
      );
      requests.clear();
      api.inspectionWorkspace = 'inspector';
      expect((await repo.list()).map((r) => r.id), ['history']);
      expect(requests.length, 1);
      expect(requests.single.queryParameters, {'limit': '20'});
    },
  );
  test(
    'queue transport failure is not presented as an empty successful queue',
    () async {
      final api = ApiClient(
        baseUrl: 'https://example.test',
        httpClient: MockClient(
          (r) async => r.url.queryParameters.containsKey('status')
              ? http.Response('{"message":"Unavailable"}', 503)
              : ok({
                  'items': [row('recent', 'approved')],
                }),
        ),
      )..inspectionWorkspace = 'quality_control';
      await expectLater(
        InspectionRepository(api).list(),
        throwsA(isA<ApiException>()),
      );
    },
  );
}
