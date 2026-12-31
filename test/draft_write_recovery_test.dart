import 'package:flutter_test/flutter_test.dart';
import 'package:reestr_ts_demo/data/api_client.dart';
import 'package:reestr_ts_demo/data/draft_write_recovery.dart';

void main() {
  const fields = {
    'screen': 19,
    'localDraftId': 'draft',
    'organizationId': 'org',
    'ownerName': 'SAVED OWNER',
    'vehicleVin': 'VIN',
  };
  Map<String, dynamic> row({
    int version = 2,
    Map<String, dynamic>? data,
    Map<String, dynamic> files = const {},
    String owner = 'inspector',
  }) => {
    'id': 'draft',
    'userId': owner,
    'organizationId': 'org',
    'version': version,
    'fields': data ?? fields,
    'files': files,
  };
  const conflict = ApiException(409, 'conflict');
  const unavailable = ApiException(503, 'response lost');
  test(
    'accepts JSON numeric normalization in unchanged GPS positions',
    () async {
      final data = {
        ...fields,
        'vehiclePhotoPosition': {'latitude': 51.0, 'accuracy': 4.0},
      };
      final result = await recoverDraftWrite(
        write: (v) async => row(
          data: {
            ...fields,
            'vehiclePhotoPosition': {'latitude': 51, 'accuracy': 4},
          },
        ),
        read: () async => throw StateError('unexpected read'),
        id: 'draft',
        owner: 'inspector',
        organizationId: 'org',
        version: 1,
        fields: data,
        photoChecksums: {},
        knownPhotoChecksums: {},
      );
      expect(result['version'], 2);
    },
  );
  test(
    'recovers a lost partial checkpoint before accepting the pending photo',
    () async {
      final versions = <int>[];
      final partial = {
        ...fields,
        'screen': 15,
        'ownerName': '',
        'vehicleVin': '',
      };
      final result = await recoverDraftWrite(
        write: (v) async {
          versions.add(v);
          if (v != 2) throw conflict;
          return row(version: 3);
        },
        read: () async => row(data: partial),
        id: 'draft',
        owner: 'inspector',
        organizationId: 'org',
        version: 0,
        fields: fields,
        photoChecksums: {},
        knownPhotoChecksums: {},
      );
      expect(versions, [0, 2]);
      expect(result['fields'], fields);
    },
  );
  test(
    'rebases disjoint server changes already present in the local form',
    () async {
      final versions = <int>[];
      final base = {...fields, 'ownerName': 'OLD OWNER', 'vehicleVin': ''};
      final remote = {...base, 'vehicleVin': 'VIN'};
      await recoverDraftWrite(
        write: (v) async {
          versions.add(v);
          if (v == 1) throw conflict;
          return row(version: 3);
        },
        read: () async => row(data: remote),
        knownFields: base,
        id: 'draft',
        owner: 'inspector',
        organizationId: 'org',
        version: 1,
        fields: fields,
        photoChecksums: {},
        knownPhotoChecksums: {},
      );
      expect(versions, [1, 2]);
    },
  );
  test(
    'does not restore a field cleared on the server after acknowledgement',
    () async {
      var writes = 0;
      await expectLater(
        recoverDraftWrite(
          write: (v) async {
            writes++;
            throw conflict;
          },
          read: () async => row(data: {...fields, 'ownerName': ''}),
          knownFields: fields,
          id: 'draft',
          owner: 'inspector',
          organizationId: 'org',
          version: 1,
          fields: fields,
          photoChecksums: {},
          knownPhotoChecksums: {},
        ),
        throwsA(isA<ApiException>()),
      );
      expect(writes, 1);
    },
  );
  test('does not replace an unknown explicit boolean value', () async {
    var writes = 0;
    await expectLater(
      recoverDraftWrite(
        write: (v) async {
          writes++;
          throw conflict;
        },
        read: () async => row(data: {...fields, 'usesTwoCylinders': false}),
        id: 'draft',
        owner: 'inspector',
        organizationId: 'org',
        version: 0,
        fields: {...fields, 'usesTwoCylinders': true},
        photoChecksums: {},
        knownPhotoChecksums: {},
      ),
      throwsA(isA<ApiException>()),
    );
    expect(writes, 1);
  });
  for (final failure in [conflict, unavailable]) {
    test(
      'confirms a committed form after ${failure.statusCode} without another write',
      () async {
        var writes = 0;
        final result = await recoverDraftWrite(
          write: (v) async {
            writes++;
            throw failure;
          },
          read: () async => row(),
          id: 'draft',
          owner: 'inspector',
          organizationId: 'org',
          version: 1,
          fields: fields,
          photoChecksums: {},
          knownPhotoChecksums: {},
        );
        expect(result['version'], 2);
        expect(writes, 1);
      },
    );
  }
  test(
    'confirms an uploaded original by checksum after a lost reply',
    () async {
      var writes = 0;
      final result = await recoverDraftWrite(
        write: (v) async {
          writes++;
          throw unavailable;
        },
        read: () async => row(
          files: {
            'primary_vehicle': {'checksum': 'original'},
          },
        ),
        id: 'draft',
        owner: 'inspector',
        organizationId: 'org',
        version: 1,
        fields: fields,
        photoType: 'primary_vehicle',
        photoChecksums: {'primary_vehicle': 'original'},
        knownPhotoChecksums: {},
      );
      expect(result['version'], 2);
      expect(writes, 1);
    },
  );
  test(
    'retries a stale checkpoint once without changing business fields',
    () async {
      final versions = <int>[];
      final result = await recoverDraftWrite(
        write: (v) async {
          versions.add(v);
          if (v == 1) throw conflict;
          return row(version: 3);
        },
        read: () async => row(data: {...fields, 'screen': 18}),
        id: 'draft',
        owner: 'inspector',
        organizationId: 'org',
        version: 1,
        fields: fields,
        photoChecksums: {},
        knownPhotoChecksums: {},
      );
      expect(result['version'], 3);
      expect(versions, [1, 2]);
    },
  );
  test('rebases a new local edit only against the acknowledged form', () async {
    final versions = <int>[];
    final base = {...fields, 'ownerName': 'OLD OWNER'};
    await recoverDraftWrite(
      write: (v) async {
        versions.add(v);
        if (v == 1) throw conflict;
        return row(version: 3);
      },
      read: () async => row(data: base),
      knownFields: base,
      id: 'draft',
      owner: 'inspector',
      organizationId: 'org',
      version: 1,
      fields: fields,
      photoChecksums: {},
      knownPhotoChecksums: {},
    );
    expect(versions, [1, 2]);
  });
  test('retries photo upload only while remote content is known', () async {
    final versions = <int>[];
    await recoverDraftWrite(
      write: (v) async {
        versions.add(v);
        if (v == 1) throw conflict;
        return row(
          version: 3,
          files: {
            'primary_vehicle': {'checksum': 'new'},
          },
        );
      },
      read: () async => row(
        files: {
          'primary_vehicle': {'checksum': 'old'},
        },
      ),
      id: 'draft',
      owner: 'inspector',
      organizationId: 'org',
      version: 1,
      fields: fields,
      photoType: 'primary_vehicle',
      photoChecksums: {'primary_vehicle': 'new'},
      knownPhotoChecksums: {'primary_vehicle': 'old'},
    );
    expect(versions, [1, 2]);
  });
  for (final mode in [
    'different-fields',
    'different-photo',
    'unknown-photo',
    'removed-photo',
    'wrong-owner',
  ]) {
    test('preserves a real conflict: $mode', () async {
      var writes = 0;
      await expectLater(
        recoverDraftWrite(
          write: (v) async {
            writes++;
            throw conflict;
          },
          read: () async => row(
            owner: mode == 'wrong-owner' ? 'other' : 'inspector',
            data: mode == 'different-fields'
                ? {...fields, 'vehicleVin': 'OTHER VIN'}
                : null,
            files: mode == 'different-photo'
                ? {
                    'primary_vehicle': {'checksum': 'foreign'},
                  }
                : mode == 'unknown-photo'
                ? {
                    'foreign': {'checksum': 'foreign'},
                  }
                : {},
          ),
          id: 'draft',
          owner: 'inspector',
          organizationId: 'org',
          version: 1,
          fields: fields,
          photoChecksums: {'primary_vehicle': 'new'},
          knownPhotoChecksums: mode == 'removed-photo'
              ? {'primary_vehicle': 'old'}
              : {},
        ),
        throwsA(same(conflict)),
      );
      expect(writes, 1);
    });
  }
  for (final status in [400, 401, 403, 413, 429]) {
    test('does not retry a $status validation or access refusal', () async {
      var reads = 0;
      final failure = ApiException(status, 'refused');
      await expectLater(
        recoverDraftWrite(
          write: (v) async => throw failure,
          read: () async {
            reads++;
            return row();
          },
          id: 'draft',
          owner: 'inspector',
          organizationId: 'org',
          version: 1,
          fields: fields,
          photoChecksums: {},
          knownPhotoChecksums: {},
        ),
        throwsA(same(failure)),
      );
      expect(reads, 0);
    });
  }
  test(
    'keeps the original error if server confirmation is unavailable',
    () async {
      await expectLater(
        recoverDraftWrite(
          write: (v) async => throw unavailable,
          read: () async => throw StateError('network still offline'),
          id: 'draft',
          owner: 'inspector',
          organizationId: 'org',
          version: 1,
          fields: fields,
          photoChecksums: {},
          knownPhotoChecksums: {},
        ),
        throwsA(same(unavailable)),
      );
    },
  );
  test(
    'position measurement flags and timestamp do not turn a confirmed write into a conflict',
    () async {
      final sent = {
        ...fields,
        'inspectionPosition': {
          'latitude': 51.1,
          'longitude': 71.2,
          'timestamp': 1,
          'has_altitude': false,
          'altitude': 0.0,
        },
      };
      final result = await recoverDraftWrite(
        write: (v) async => row(
          data: {
            ...fields,
            'inspectionPosition': {
              'longitude': 71.2,
              'latitude': 51.1,
              'timestamp': 2,
              'altitude': 0,
            },
          },
        ),
        read: () async => throw StateError('unexpected read'),
        id: 'draft',
        owner: 'inspector',
        organizationId: 'org',
        version: 1,
        fields: sent,
        photoChecksums: {},
        knownPhotoChecksums: {},
      );
      expect(result['version'], 2);
    },
  );
  test(
    'different recorded coordinates remain a conflict and diagnostic contains only field names',
    () async {
      String? reason;
      final sent = {
        ...fields,
        'inspectionPosition': {'latitude': 51.1, 'longitude': 71.2},
      };
      await expectLater(
        recoverDraftWrite(
          write: (v) async => row(
            data: {
              ...fields,
              'inspectionPosition': {'latitude': 52.1, 'longitude': 71.2},
            },
          ),
          read: () async => row(
            data: {
              ...fields,
              'inspectionPosition': {'latitude': 52.1, 'longitude': 71.2},
            },
          ),
          id: 'draft',
          owner: 'inspector',
          organizationId: 'org',
          version: 1,
          fields: sent,
          photoChecksums: {},
          knownPhotoChecksums: {},
          onMismatch: (value) => reason = value,
        ),
        throwsA(isA<ApiException>()),
      );
      expect(reason, 'fields.inspectionPosition');
    },
  );

  test(
    'photo acknowledgement tolerates navigation only and avoids another upload',
    () async {
      var writes = 0;
      final result = await recoverDraftWrite(
        write: (_) async {
          writes++;
          throw unavailable;
        },
        read: () async => row(
          data: {...fields, 'screen': 20},
          files: {
            'primary_vehicle': {'checksum': 'original'},
          },
        ),
        id: 'draft',
        owner: 'inspector',
        organizationId: 'org',
        version: 1,
        fields: fields,
        photoType: 'primary_vehicle',
        photoChecksums: {'primary_vehicle': 'original'},
        knownPhotoChecksums: {},
      );
      expect(result['version'], 2);
      expect(writes, 1);
    },
  );
  test(
    'outer transport retry reads first instead of replaying stale POST',
    () async {
      var writes = 0;
      final result = await recoverDraftWrite(
        readBeforeWrite: true,
        write: (_) async {
          writes++;
          throw StateError('no repeat');
        },
        read: () async => row(
          files: {
            'primary_vehicle': {'checksum': 'original'},
          },
        ),
        id: 'draft',
        owner: 'inspector',
        organizationId: 'org',
        version: 1,
        fields: fields,
        photoType: 'primary_vehicle',
        photoChecksums: {'primary_vehicle': 'original'},
        knownPhotoChecksums: {},
      );
      expect(result['version'], 2);
      expect(writes, 0);
    },
  );
  test(
    'read-before-write retries only after compatible authoritative read',
    () async {
      final writes = <int>[];
      await recoverDraftWrite(
        readBeforeWrite: true,
        write: (v) async {
          writes.add(v);
          return row(
            version: 3,
            files: {
              'primary_vehicle': {'checksum': 'original'},
            },
          );
        },
        read: () async => row(),
        id: 'draft',
        owner: 'inspector',
        organizationId: 'org',
        version: 1,
        fields: fields,
        photoType: 'primary_vehicle',
        photoChecksums: {'primary_vehicle': 'original'},
        knownPhotoChecksums: {},
      );
      expect(writes, [2]);
    },
  );
  test(
    'read-before-write foreign photo stops as conflict without POST',
    () async {
      var writes = 0;
      await expectLater(
        recoverDraftWrite(
          readBeforeWrite: true,
          write: (_) async {
            writes++;
            return row();
          },
          read: () async => row(
            files: {
              'primary_vehicle': {'checksum': 'foreign'},
            },
          ),
          id: 'draft',
          owner: 'inspector',
          organizationId: 'org',
          version: 1,
          fields: fields,
          photoType: 'primary_vehicle',
          photoChecksums: {'primary_vehicle': 'original'},
          knownPhotoChecksums: {},
        ),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 409)),
      );
      expect(writes, 0);
    },
  );
  for (final code in [
    'DRAFT_BUSY',
    'DRAFT_DELIVERED',
    'DRAFT_LEASE_REQUIRED',
  ]) {
    test(
      'typed conflict $code cannot be treated as committed photo or retried',
      () async {
        var reads = 0;
        final denied = ApiException(409, 'denied', code: code);
        await expectLater(
          recoverDraftWrite(
            write: (_) async => throw denied,
            read: () async {
              reads++;
              return row(
                files: {
                  'primary_vehicle': {'checksum': 'original'},
                },
              );
            },
            id: 'draft',
            owner: 'inspector',
            organizationId: 'org',
            version: 1,
            fields: fields,
            photoType: 'primary_vehicle',
            photoChecksums: {'primary_vehicle': 'original'},
            knownPhotoChecksums: {},
          ),
          throwsA(same(denied)),
        );
        expect(reads, 0);
      },
    );
  }
  test('read-before-write cannot recreate a missing existing draft', () async {
    var writes = 0;
    await expectLater(
      recoverDraftWrite(
        readBeforeWrite: true,
        write: (_) async {
          writes++;
          return row();
        },
        read: () async => throw const ApiException(404, 'gone'),
        id: 'draft',
        owner: 'inspector',
        organizationId: 'org',
        version: 1,
        fields: fields,
        photoChecksums: {},
        knownPhotoChecksums: {},
      ),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 404)),
    );
    expect(writes, 0);
  });
  test(
    'authoritative absence permits only new draft create with fixed version zero',
    () async {
      final writes = <int>[];
      await recoverDraftWrite(
        readBeforeWrite: true,
        write: (v) async {
          writes.add(v);
          return row(version: 1);
        },
        read: () async => throw const ApiException(404, 'not created'),
        id: 'draft',
        owner: 'inspector',
        organizationId: 'org',
        version: 0,
        fields: fields,
        photoChecksums: {},
        knownPhotoChecksums: {},
      );
      expect(writes, [0]);
    },
  );
}
