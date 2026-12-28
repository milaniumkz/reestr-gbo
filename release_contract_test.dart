import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reestr_ts_demo/data/api_client.dart';
import 'package:reestr_ts_demo/data/repositories.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final status in [403, 404, 409]) {
    test('release $status is handled only as missing when it is 404', () async {
      var calls = 0;
      final repo = InspectionRepository(ApiClient(
        baseUrl: 'http://127.0.0.1/api/v1',
        httpClient: MockClient((request) async {
          calls++;
          expect(request.method, 'POST');
          expect(request.url.path, '/api/v1/inspection-drafts/fixture/release');
          return http.Response('{"message":"Refused"}', status);
        }),
      ));
      if (status == 404) {
        await repo.releaseDraft('fixture');
      } else {
        await expectLater(
          repo.releaseDraft('fixture'),
          throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', status)),
        );
      }
      expect(calls, 1);
    });
  }
  test('missing draft save, detail and delete remain rejected; no masking', () async {
    final methods = <String>[];
    final repo = InspectionRepository(ApiClient(
      baseUrl: 'http://127.0.0.1/api/v1',
      httpClient: MockClient((request) async {
        methods.add(request.method);
        expect(request.url.path, '/api/v1/inspection-drafts/fixture');
        return http.Response('{"message":"Refused"}', 404);
      }),
    ));
    final denied = throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 404));
    await expectLater(repo.saveDraft('fixture', 'org', 1, {}), denied);
    await expectLater(repo.draft('fixture'), denied);
    await expectLater(repo.removeDraft('fixture'), denied);
    expect(methods, ['PUT', 'GET', 'DELETE']);
  });
}
