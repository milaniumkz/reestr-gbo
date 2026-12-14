import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reestr_ts_demo/main.dart';
import 'package:reestr_ts_demo/data/inspection_recovery.dart';
import 'inspection_recovery_test.dart'
    show MemoryRecovery, repositories, snapshot;
import 'test_fonts.dart';

const oldId = '11111111-1111-4111-8111-111111111111';

class DelayedRecovery extends MemoryRecovery {
  final drafts = <String, InspectionRecoverySnapshot>{};
  final pending = Completer<InspectionRecoverySnapshot?>();
  bool reading = false;
  bool blockStartup;
  DelayedRecovery({required this.blockStartup}) {
    drafts[oldId] = InspectionRecoverySnapshot(
      fields: {...snapshot().fields, 'localDraftId': oldId},
      files: {},
    );
  }
  @override
  Future<InspectionRecoverySnapshot?> read(String owner) async {
    if (!blockStartup) return null;
    reading = true;
    return pending.future;
  }

  @override
  Future<InspectionRecoverySnapshot?> readDraft(String owner, String id) async {
    if (!blockStartup && id == oldId && !pending.isCompleted) {
      reading = true;
      return pending.future;
    }
    return drafts[id];
  }

  @override
  Future<void> save(String owner, InspectionRecoverySnapshot data) async {
    drafts[data.fields['localDraftId'] as String] = data;
  }

  @override
  Future<List<InspectionRecoveryDraft>> list(String owner) async => [
    for (final entry in drafts.entries)
      InspectionRecoveryDraft(
        id: entry.key,
        fields: entry.value.fields,
        savedAt: '2026-12-04T01:00:00Z',
      ),
  ];
}

void main() {
  setUpAll(loadTestFonts);
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'accessToken': 'old',
      'refreshToken': 'refresh',
      'lastRoleCode': 'inspection_org',
      'lastOrganizationBin': '123456789012',
      'diagnosticLocationAsked': true,
    }),
  );
  Future<void> pumpUntil(WidgetTester t, bool Function() condition) async {
    for (var n = 0; n < 100 && !condition(); n++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(condition(), isTrue);
  }

  Future<void> start(WidgetTester t) async {
    final button = find.text('Новая инспекция');
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pump(const Duration(milliseconds: 500));
  }

  void blank(WidgetTester t) {
    final values = t
        .widgetList<TextField>(find.byType(TextField))
        .map((f) => f.controller?.text)
        .toList();
    expect(values, isNot(contains('RECOVERED OWNER')));
    expect(values, isNot(contains('777')));
    expect(find.byType(TextField), findsAtLeastNWidgets(3));
  }

  testWidgets(
    'a late startup recovery cannot replace an explicitly started new inspection',
    (t) async {
      final store = DelayedRecovery(blockStartup: true);
      await t.pumpWidget(
        MaterialApp(
          home: ErsiDemo(
            initialScreen: 14,
            repositories: repositories(),
            recoveryStore: store,
          ),
        ),
      );
      await pumpUntil(t, () => store.reading);
      await start(t);
      blank(t);
      store.pending.complete(store.drafts[oldId]);
      await t.pumpAndSettle();
      blank(t);
      expect(store.drafts[oldId]!.fields['ownerName'], 'RECOVERED OWNER');
      expect(store.drafts.keys.where((id) => id != oldId), hasLength(1));
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'New wins over a pending explicit old-draft read without deleting the old draft',
    (t) async {
      final store = DelayedRecovery(blockStartup: false);
      await t.pumpWidget(
        MaterialApp(
          home: ErsiDemo(
            initialScreen: 14,
            repositories: repositories(),
            recoveryStore: store,
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('RECOVERED OWNER'));
      await t.tap(find.text('RECOVERED OWNER'));
      await pumpUntil(t, () => store.reading);
      await start(t);
      blank(t);
      store.pending.complete(store.drafts[oldId]);
      await t.pumpAndSettle();
      blank(t);
      expect(store.drafts[oldId]!.fields['ownerName'], 'RECOVERED OWNER');
      expect(store.drafts.keys.where((id) => id != oldId), hasLength(1));
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('an unrelated inspection rebuild keeps live composing text', (
    t,
  ) async {
    final store = DelayedRecovery(blockStartup: false);
    await t.pumpWidget(
      MaterialApp(
        home: ErsiDemo(
          initialScreen: 14,
          repositories: repositories(),
          recoveryStore: store,
        ),
      ),
    );
    await t.pumpAndSettle();
    await start(t);
    Finder field(String label) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label,
    );
    final name = field('ФИО / НАИМЕНОВАНИЕ');
    final address = field('АДРЕС ВЛАДЕЛЬЦА ТРАНСПОРТА');
    await t.ensureVisible(name);
    await t.tap(name);
    await t.pump();
    final current = t.widget<TextField>(name).controller!;
    const composing = TextEditingValue(
      text: 'Н',
      selection: TextSelection.collapsed(offset: 1),
      composing: TextRange(start: 0, end: 1),
    );
    // Rebuild the form while the editor has not yet sent committed input.
    current.value = composing;
    t.widget<TextField>(address).onChanged?.call('ТЕСТОВЫЙ АДРЕС');
    await t.pump();
    expect(current.value, composing);

    await t.enterText(name, 'НОВЫЙ ВЛАДЕЛЕЦ');
    await t.pump(const Duration(milliseconds: 400));
    final created = store.drafts.entries.singleWhere((e) => e.key != oldId);
    expect(created.value.fields['ownerName'], 'НОВЫЙ ВЛАДЕЛЕЦ');
    expect(store.drafts[oldId]!.fields['ownerName'], 'RECOVERED OWNER');
    await t.pumpWidget(const SizedBox());
  });
}
