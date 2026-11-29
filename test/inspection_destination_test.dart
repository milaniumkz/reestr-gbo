import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reestr_ts_demo/main.dart';
import 'inspection_recovery_test.dart' as recovery;
import 'test_fonts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reestr_ts_demo/data/api_client.dart';
import 'package:reestr_ts_demo/data/repositories.dart';
import 'package:reestr_ts_demo/widgets/inspection_destination_dialog.dart';

void main() {
  setUpAll(loadTestFonts);
  testWidgets(
    'saving a partial review keeps the draft without submitting or requiring photos',
    (t) async {
      SharedPreferences.setMockInitialValues({
        'accessToken': 'old',
        'refreshToken': 'refresh',
        'lastRoleCode': 'inspection_org',
        'lastOrganizationBin': '123456789012',
        'diagnosticLocationAsked': true,
      });
      final store = recovery.MemoryRecovery()
        ..entries['inspector'] = recovery.snapshot(screen: 23);
      await t.pumpWidget(
        MaterialApp(
          home: ErsiDemo(
            repositories: recovery.repositories(),
            recoveryStore: store,
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Завершить заполнение'));
      await t.tap(find.text('Завершить заполнение'));
      await t.pumpAndSettle();
      await t.tap(find.text('Продолжить заполнение'));
      await t.pumpAndSettle();
      expect(find.text('Завершить заполнение'), findsOneWidget);
      await t.ensureVisible(find.text('Завершить заполнение'));
      await t.tap(find.text('Завершить заполнение'));
      await t.pumpAndSettle();
      await t.tap(find.text('Сохранить в черновики'));
      await t.pumpAndSettle();
      expect(find.text('Завершить заполнение'), findsNothing);
      expect(
        store.entries['inspector']!.fields['ownerName'],
        'RECOVERED OWNER',
      );
      expect(store.entries['inspector']!.fields['screen'], 23);
      expect(store.entries['inspector']!.fields['draftInspectionId'], isNull);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        MaterialApp(
          home: ErsiDemo(
            repositories: recovery.repositories(),
            recoveryStore: store,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Завершить заполнение'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  for (final choice in InspectionDestination.values) {
    testWidgets(
      'destination dialog returns $choice only after explicit choice',
      (t) async {
        InspectionDestination? selected;
        await t.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    selected = await chooseInspectionDestination(context);
                  },
                  child: const Text('Finish'),
                ),
              ),
            ),
          ),
        );
        await t.tap(find.text('Finish'));
        await t.pumpAndSettle();
        expect(selected, isNull);
        expect(find.text('Сохранить в черновики'), findsOneWidget);
        expect(find.text('Отправить в отдел качества'), findsOneWidget);
        await t.tap(
          find.text(
            choice == InspectionDestination.draft
                ? 'Сохранить в черновики'
                : 'Отправить в отдел качества',
          ),
        );
        await t.pumpAndSettle();
        expect(selected, choice);
      },
    );
  }
  testWidgets('cancelling the dialog neither saves nor submits', (t) async {
    InspectionDestination? selected;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await chooseInspectionDestination(context);
              },
              child: const Text('Finish'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Finish'));
    await t.pumpAndSettle();
    await t.tap(find.text('Продолжить заполнение'));
    await t.pumpAndSettle();
    expect(selected, isNull);
    expect(find.text('Finish'), findsOneWidget);
  });
  for (final mode in [
    'confirmed',
    'lost',
    'advanced',
    'unchanged',
    'rejected',
    'wrong-id',
  ]) {
    test('quality delivery confirmation: $mode', () async {
      var patches = 0, reads = 0;
      final repositories = AppRepositories(
        api: ApiClient(
          baseUrl: 'https://example.test',
          httpClient: MockClient((request) async {
            if (request.method == 'PATCH') {
              patches++;
              expect(jsonDecode(request.body)['status'], 'submitted');
              if (mode == 'lost' || mode == 'advanced') {
                return http.Response(
                  jsonEncode({'message': 'Response unavailable'}),
                  503,
                );
              }
              if (mode == 'rejected') {
                return http.Response(
                  jsonEncode({'message': 'Не хватает документов'}),
                  400,
                  headers: {'content-type': 'application/json; charset=utf-8'},
                );
              }
              return http.Response(
                jsonEncode({
                  'id': mode == 'wrong-id' ? 'other' : 'inspection',
                  'status': mode == 'unchanged' ? 'draft' : 'submitted',
                }),
                200,
              );
            }
            reads++;
            return http.Response(
              jsonEncode({
                'id': mode == 'wrong-id' ? 'other' : 'inspection',
                'status': mode == 'advanced'
                    ? 'quality_approved'
                    : mode == 'unchanged' || mode == 'rejected'
                    ? 'draft'
                    : 'submitted',
              }),
              200,
            );
          }),
        ),
      );
      if (mode == 'unchanged' || mode == 'wrong-id') {
        await expectLater(
          repositories.inspections.submitToQuality('inspection'),
          throwsStateError,
        );
      } else if (mode == 'rejected') {
        await expectLater(
          repositories.inspections.submitToQuality('inspection'),
          throwsA(
            isA<ApiException>().having(
              (e) => e.message,
              'message',
              contains('документов'),
            ),
          ),
        );
      } else {
        final result = await repositories.inspections.submitToQuality(
          'inspection',
        );
        expect(result.id, 'inspection');
        expect(qualityInspectionStatuses.contains(result.status), true);
      }
      expect(patches, 1);
      expect(reads, mode == 'confirmed' ? 0 : 1);
    });
  }
}
