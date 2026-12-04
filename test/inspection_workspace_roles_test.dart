import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reestr_ts_demo/main.dart';
import 'package:reestr_ts_demo/data/api_client.dart';
import 'package:reestr_ts_demo/data/repositories.dart';
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'accessToken': 'test',
      'refreshToken': 'refresh',
      'lastRoleCode': 'inspection_org',
      'lastOrganizationBin': '123456789012',
      'diagnosticLocationAsked': true,
    }),
  );
  testWidgets(
    'three assigned workspaces switch independently and inspector checks video before showing creation',
    (t) async {
      t.view.physicalSize = const Size(430, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final checks = <String?>[];
      final api = ApiClient(
        baseUrl: 'https://synthetic',
        httpClient: MockClient((r) async {
          dynamic result = {'items': []};
          if (r.url.path == '/auth/refresh') {
            result = {
              'accessToken': 'test',
              'refreshToken': 'refresh',
              'user': {
                'sub': 'employee',
                'phone': '+77000000000',
                'roles': ['inspection_org'],
              },
            };
          }
          if (r.url.path == '/auth/identity/status') {
            checks.add(r.headers['X-Inspection-Workspace']);
            result = {
              'required': r.headers['X-Inspection-Workspace'] == 'inspector',
              'verified': true,
            };
          }
          if (r.url.path == '/organizations') {
            result = {
              'items': [
                {
                  'id': 'org',
                  'bin': '123456789012',
                  'type': 'inspection_org',
                  'name': 'Test IO',
                  'status': 'active',
                  'members': [
                    for (final role in [
                      'inspector',
                      'quality_control',
                      'admin',
                    ])
                      {
                        'id': role,
                        'userId': 'employee',
                        'role': role,
                        'user': {'id': 'employee'},
                      },
                  ],
                },
              ],
            };
          }
          return http.Response(
            jsonEncode(result),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final repo = AppRepositories(api: api);
      await t.pumpWidget(MaterialApp(home: ErsiDemo(repositories: repo)));
      await t.pumpAndSettle();
      Future<void> choose(String text) async {
        await t.ensureVisible(find.byType(DropdownButtonFormField<String>));
        await t.tap(find.byType(DropdownButtonFormField<String>));
        await t.pumpAndSettle();
        await t.tap(find.text(text).last);
        await t.pumpAndSettle();
      }

      expect(find.text('Новая инспекция'), findsNothing);
      await choose('Инспектор');
      expect(checks, contains('inspector'));
      expect(api.inspectionWorkspace, 'inspector');
      expect(find.text('Новая инспекция'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('inspectionWorkspaceRole'),
        'employee:org:inspector',
      );
      await choose('Руководитель');
      expect(api.inspectionWorkspace, 'admin');
      expect(find.text('Пополнить'), findsOneWidget);
      expect(find.text('Новая инспекция'), findsNothing);
      await choose('Отдел качества');
      expect(api.inspectionWorkspace, 'quality_control');
      expect(find.text('Пополнить'), findsNothing);
      expect(find.text('Новая инспекция'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'a single-role manager retains the existing XLSX actions without a workspace selector',
    (t) async {
      final api = ApiClient(
        baseUrl: 'https://synthetic',
        httpClient: MockClient((r) async {
          dynamic result = {'items': []};
          if (r.url.path == '/auth/refresh') {
            result = {
              'accessToken': 'test',
              'refreshToken': 'refresh',
              'user': {
                'sub': 'employee',
                'phone': '+77000000000',
                'roles': ['inspection_org'],
              },
            };
          }
          if (r.url.path == '/auth/identity/status') {
            result = {'required': false, 'verified': true};
          }
          if (r.url.path == '/organizations') {
            result = {
              'items': [
                {
                  'id': 'org',
                  'bin': '123456789012',
                  'type': 'inspection_org',
                  'name': 'Test IO',
                  'status': 'active',
                  'members': [
                    {'id': 'admin', 'userId': 'employee', 'role': 'admin'},
                  ],
                },
              ],
            };
          }
          return http.Response(
            jsonEncode(result),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      await t.pumpWidget(
        MaterialApp(
          home: ErsiDemo(repositories: AppRepositories(api: api)),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      expect(find.text('Загрузить XLSX свидетельство'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
}
