import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reestr_ts_demo/data/api_client.dart';
import 'package:reestr_ts_demo/data/repositories.dart';

void main() {
  final certificate = {'issuedAt': '2026-12-11T00:00:00Z', 'number': 'QA1'};
  for (final transition in [
    ('quality_approved', 'quality_approved', false),
    ('approved', 'approved', true),
    ('rejected', 'submitted', false),
    ('rejected', 'rejected', false),
  ]) {
    test('lost acknowledgement is verified by a read: $transition', () async {
      final calls = <String>[];
      final api = ApiClient(
        baseUrl: 'https://example.test',
        httpClient: MockClient((req) async {
          calls.add(req.method);
          if (req.method == 'PATCH') {
            throw http.ClientException('lost response');
          }
          return http.Response(
            jsonEncode({
              'id': 'qa',
              'status': transition.$2,
              if (transition.$3) 'certificate': certificate,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final result = await InspectionRepository(api)
          .confirmInspectionTransition(
            'qa',
            action: transition.$1,
            expected: {transition.$2},
            requireIssuedCertificate: transition.$3,
          );
      expect(result.status, transition.$2);
      expect(calls, ['PATCH', 'GET']);
    });
  }

  test(
    'a second status read recovers a temporarily unavailable confirmation',
    () async {
      final calls = <String>[];
      final api = ApiClient(
        baseUrl: 'https://example.test',
        httpClient: MockClient((req) async {
          calls.add(req.method);
          if (calls.length <= 2) {
            throw http.ClientException('offline');
          }
          return http.Response(
            jsonEncode({'id': 'qa', 'status': 'quality_approved'}),
            200,
          );
        }),
      );
      final result = await InspectionRepository(api)
          .confirmInspectionTransition(
            'qa',
            action: 'quality_approved',
            expected: const {'quality_approved'},
          );
      expect(result.status, 'quality_approved');
      expect(calls, ['PATCH', 'GET', 'GET']);
    },
  );

  test(
    'a status alone does not prove that the certificate was issued',
    () async {
      final calls = <String>[];
      final api = ApiClient(
        baseUrl: 'https://example.test',
        httpClient: MockClient((req) async {
          calls.add(req.method);
          return http.Response(
            jsonEncode({'id': 'qa', 'status': 'approved'}),
            200,
          );
        }),
      );
      await expectLater(
        InspectionRepository(api).confirmInspectionTransition(
          'qa',
          action: 'approved',
          expected: const {'approved'},
          requireIssuedCertificate: true,
        ),
        throwsA(isA<ApiException>()),
      );
      expect(calls, ['PATCH', 'GET']);
    },
  );
}
