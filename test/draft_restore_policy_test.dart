import 'package:flutter_test/flutter_test.dart';
import 'package:reestr_ts_demo/data/inspection_recovery.dart';
import 'package:reestr_ts_demo/data/draft_restore_policy.dart';

void main() {
  const base = {
    'localDraftId': 'draft',
    'organizationId': 'org',
    'screen': 15,
    'ownerName': 'OWNER',
  };
  Map<String, dynamic> remote(Map fields, {Map files = const {}}) => {
    'version': 3,
    'fields': fields,
    'files': files,
  };
  test('blank server cannot erase unsent fields and original photo', () {
    final local = InspectionRecoverySnapshot(
      fields: {...base, 'remoteVersion': 1, 'vehiclePlate': '376PVA03'},
      files: {
        'primary_tech': [1, 2, 3],
      },
    );
    expect(
      draftRestoreChoice(local, remote({'screen': 15})),
      DraftRestoreChoice.local,
    );
  });
  test(
    'lost acknowledgement keeps newer local fields against acknowledged base',
    () {
      final local = InspectionRecoverySnapshot(
        fields: {...base, 'remoteVersion': 1, 'vehiclePlate': '376PVA03'},
        files: {},
        acknowledgedFields: base,
      );
      expect(
        draftRestoreChoice(local, remote({...base, 'screen': 16})),
        DraftRestoreChoice.local,
      );
    },
  );
  test('fully synchronized local copy can adopt colleagues later changes', () {
    final local = InspectionRecoverySnapshot(
      fields: {...base, 'remoteVersion': 1},
      files: {},
      serverSynced: true,
    );
    expect(
      draftRestoreChoice(local, remote({...base, 'ownerName': 'UPDATED'})),
      DraftRestoreChoice.server,
    );
  });
  test(
    'conflicting unsent changes retain both copies rather than overwrite',
    () {
      final local = InspectionRecoverySnapshot(
        fields: {...base, 'remoteVersion': 1},
        files: {},
        acknowledgedFields: {...base, 'ownerName': 'BASE'},
      );
      expect(
        draftRestoreChoice(local, remote({...base, 'ownerName': 'COLLEAGUE'})),
        DraftRestoreChoice.conflict,
      );
    },
  );
  test('remote originals prevent treating the server record as blank', () {
    final local = InspectionRecoverySnapshot(fields: base, files: {});
    expect(
      draftRestoreChoice(
        local,
        remote(
          {'screen': 15},
          files: {
            'primary_tech': {'checksum': 'remote'},
          },
        ),
      ),
      DraftRestoreChoice.conflict,
    );
  });
  test(
    'same fields do not authorize overwriting an unknown remote original',
    () {
      final local = InspectionRecoverySnapshot(
        fields: {...base, 'remoteVersion': 1},
        files: {
          'primary_tech': [1, 2, 3],
        },
      );
      expect(
        draftRestoreChoice(
          local,
          remote(
            base,
            files: {
              'primary_tech': {'checksum': 'another-original'},
            },
          ),
        ),
        DraftRestoreChoice.conflict,
      );
    },
  );
  test('partially entered cylinder data is not an empty remote record', () {
    final local = InspectionRecoverySnapshot(fields: base, files: {});
    expect(
      draftRestoreChoice(local, remote({'screen': 17, 'cylinderVolume': '93'})),
      DraftRestoreChoice.conflict,
    );
  });
}
