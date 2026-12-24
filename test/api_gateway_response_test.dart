import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reestr_ts_demo/data/api_client.dart';
import 'package:reestr_ts_demo/data/draft_transport_retry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final status in [502, 503, 504]) {
    test(
      'HTML gateway $status retains status and permits draft retry',
      () async {
        var calls = 0;
        final client = ApiClient(
          baseUrl: 'http://127.0.0.1/api/v1',
          httpClient: MockClient(
            (_) async => ++calls == 1
                ? http.Response('<h1>Internal proxy details</h1>', status)
                : http.Response('{"version":1}', 200),
          ),
        );
        await expectLater(
          retryDraftTransport(
            () => client.putJson('/inspection-drafts/fixture', {'version': 0}),
            wait: (_) async {},
          ),
          completion({'version': 1}),
        );
        expect(calls, 2);
      },
    );
  }

  test(
    'invalid success payload is not treated as a successful write',
    () async {
      final client = ApiClient(
        baseUrl: 'http://127.0.0.1/api/v1',
        httpClient: MockClient(
          (_) async => http.Response('<h1>Not JSON</h1>', 200),
        ),
      );
      await expectLater(client.getJson('/fixture'), throwsFormatException);
    },
  );

  test(
    'an HTML access denial is not retried or leaked to the screen',
    () async {
      var calls = 0;
      final client = ApiClient(
        baseUrl: 'http://127.0.0.1/api/v1',
        httpClient: MockClient((_) async {
          calls++;
          return http.Response('<h1>Internal proxy details</h1>', 403);
        }),
      );
      await expectLater(
        retryDraftTransport(
          () => client.getJson('/fixture'),
          wait: (_) async {},
        ),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'HTTP status', 403)
              .having((e) => e.message, 'message', isNot(contains('proxy'))),
        ),
      );
      expect(calls, 1);
    },
  );
}
