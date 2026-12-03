import 'dart:convert';
import 'api_client.dart';

typedef DraftRecord = Map<String, dynamic>;

const draftSyncConflictMessage =
    'Не удалось сохранить изменения на сервере. Данные и фото сохранены на этом устройстве. Переснимать фото не нужно.';

Object? _canonical(Object? value) {
  if (value is num && value.isFinite && value == value.roundToDouble()) {
    return value.toInt();
  }
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}

bool _sameForm(Map a, Map b) {
  Map form(Map input) => {...input}
    ..remove('remoteVersion')
    ..remove('screen')
    ..remove('correctionReturnStep');
  return jsonEncode(_canonical(form(a))) == jsonEncode(_canonical(form(b)));
}

/// Recover a lost acknowledgement only when every remote field/file is known.
/// A different form or unknown photo remains a conflict; never overwrite it.
Future<DraftRecord> recoverDraftWrite({
  required Future<DraftRecord> Function(int version) write,
  required Future<DraftRecord> Function() read,
  required String id,
  required String owner,
  required String organizationId,
  required int version,
  required DraftRecord fields,
  required Map<String, String> photoChecksums,
  required Map<String, String> knownPhotoChecksums,
  DraftRecord? knownFields,
  String? photoType,
}) async {
  final conflict = ApiException(409, draftSyncConflictMessage);
  bool compatible(DraftRecord row) {
    if (row['id'] != id ||
        row['userId'] != owner ||
        row['organizationId'] != organizationId ||
        row['version'] is! num ||
        (row['version'] as num).toInt() < version ||
        row['fields'] is! Map ||
        row['files'] is! Map) {
      return false;
    }
    final remote = row['files'] as Map;
    for (final entry in remote.entries) {
      final checksum = entry.value is Map ? entry.value['checksum'] : null;
      if (checksum is! String ||
          (photoChecksums[entry.key] != checksum &&
              knownPhotoChecksums[entry.key] != checksum)) {
        return false;
      }
    }
    if (knownPhotoChecksums.keys.any((key) => !remote.containsKey(key))) {
      return false;
    }
    return true;
  }

  bool applied(DraftRecord row) =>
      compatible(row) &&
      jsonEncode(
            _canonical({...row['fields'] as Map}..remove('remoteVersion')),
          ) ==
          jsonEncode(_canonical({...fields}..remove('remoteVersion'))) &&
      (photoType == null ||
          ((row['files'] as Map)[photoType] as Map?)?['checksum'] ==
              photoChecksums[photoType]);
  try {
    final row = await write(version);
    if (!applied(row)) throw conflict;
    return row;
  } catch (error, stack) {
    if (error is ApiException &&
        error.statusCode != 409 &&
        error.statusCode < 500) {
      rethrow;
    }
    // Transport errors/timeouts can occur after the write has committed.
    DraftRecord remote;
    try {
      remote = await read();
    } catch (_) {
      Error.throwWithStackTrace(error, stack);
    }
    if (!compatible(remote)) Error.throwWithStackTrace(error, stack);
    if (applied(remote)) return remote;
    // Rebase once only if the form is still exactly our acknowledged base.
    final unchangedBase =
        knownFields != null && _sameForm(remote['fields'] as Map, knownFields);
    final sameFormForPhoto =
        photoType != null && _sameForm(remote['fields'] as Map, fields);
    final sameFormForCheckpoint =
        photoType == null && _sameForm(remote['fields'] as Map, fields);
    if (!unchangedBase && !sameFormForPhoto && !sameFormForCheckpoint) {
      Error.throwWithStackTrace(error, stack);
    }
    final retried = await write((remote['version'] as num).toInt());
    if (!applied(retried)) throw conflict;
    return retried;
  }
}
