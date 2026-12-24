import 'package:flutter_test/flutter_test.dart';
import 'package:reestr_ts_demo/data/api_client.dart';
import 'package:reestr_ts_demo/data/draft_write_recovery.dart';

void main() {
  const base = <String, dynamic>{'screen': 20, 'localDraftId': 'draft', 'organizationId': 'org', 'ownerName': 'stable fixture'};
  final edited = <String, dynamic>{...base, 'ownerName': 'new local fixture'};
  const original = <String, String>{'primary_vehicle': 'fixture-original-sha'};
  const nextPhoto = <String, String>{...original, 'primary_tech': 'fixture-first-photo-sha'};
  const gateway = ApiException(502, 'synthetic upstream failure');
  const stale = ApiException(409, 'synthetic competing edit');
  Map<String, dynamic> row(int version, Map<String,dynamic> fields, Map<String,String> photos) => {
    'id': 'draft', 'userId': 'inspector', 'organizationId': 'org', 'version': version,
    'fields': fields,
    'files': {for (final e in photos.entries) e.key: {'checksum': e.value}}
  };

  for (final after in [false,true]) {
    test('502 ${after ? "after" : "before"} field commit on draft with stored original', () async {
      var remote = row(1, base, original);
      var requests = 0, commits = 0;
      final result = await recoverDraftWrite(
        write: (version) async {
          requests++;
          expect(version, remote['version']);
          if (requests == 1 && !after) throw gateway;
          remote = row(version+1, edited, original);
          commits++;
          if (requests == 1 && after) throw gateway;
          return remote;
        },
        read: () async => remote, id: 'draft', owner: 'inspector', organizationId: 'org',
        version: 1, fields: edited, knownFields: base,
        knownPhotoChecksums: original, photoChecksums: original,
      );
      expect(requests, after ? 1 : 2);
      expect(commits, 1);
      expect(result, row(2, edited, original));
    });
    test('first new photo 502 ${after ? "after" : "before"} commit; prior photo preserved', () async {
      var remote = row(1, base, original);
      var requests = 0, commits = 0;
      final result = await recoverDraftWrite(
        write: (version) async {
          requests++;
          expect(version, remote['version']);
          if (requests == 1 && !after) throw gateway;
          remote = row(version+1, base, nextPhoto);
          commits++;
          if (requests == 1 && after) throw gateway;
          return remote;
        },
        read: () async => remote, id: 'draft', owner: 'inspector', organizationId: 'org',
        version: 1, fields: base, knownFields: base,
        knownPhotoChecksums: original, photoChecksums: nextPhoto, photoType: 'primary_tech',
      );
      expect(requests, after ? 1 : 2);
      expect(commits, 1);
      expect(result, row(2, base, nextPhoto));
    });
  }

  test('real competing update rejects a stale editor and retains each original independently', () async {
    final remote = row(2, {...base, 'ownerName': 'different remote fixture'}, original);
    var writes = 0;
    await expectLater(recoverDraftWrite(
      write: (version) async { writes++; expect(version, 1); throw stale; },
      read: () async => remote, id: 'draft', owner: 'inspector', organizationId: 'org',
      version: 1, fields: edited, knownFields: base,
      knownPhotoChecksums: original, photoChecksums: original,
    ), throwsA(same(stale)));
    expect(writes, 1);
    expect(remote, row(2, {...base, 'ownerName': 'different remote fixture'}, original));
    expect(edited['ownerName'], 'new local fixture');
  });
}
