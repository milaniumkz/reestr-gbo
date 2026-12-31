import 'api_client.dart';
import 'draft_restore_policy.dart';
import 'inspection_recovery.dart';

typedef DraftRecord = Map<String, dynamic>;

const draftSyncConflictMessage =
    'Не удалось сохранить изменения на сервере. Данные и фото сохранены на этом устройстве. Переснимать фото не нужно.';

Object? _stableValue(Object? value, {bool position = false}) {
  if (value is Map) {
    if (position && value['latitude'] is num && value['longitude'] is num) {
      // Measurement flags/timestamps differ between browser/geolocator versions.
      // The actual recorded coordinates must still match exactly.
      return {'latitude': value['latitude'], 'longitude': value['longitude']};
    }
    return {
      for (final key in value.keys)
        if (value[key] != null)
          key: _stableValue(
            value[key],
            position:
                key.toString().endsWith('Position') ||
                (position && value[key] is Map),
          ),
    };
  }
  if (value is List) return value.map((v) => _stableValue(v)).toList();
  return value;
}

bool _equal(Object? a, Object? b) {
  if (a is num && b is num) return a == b;
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((k) => b.containsKey(k) && _equal(a[k], b[k]));
  }
  if (a is List && b is List) {
    return a.length == b.length &&
        List.generate(a.length, (i) => i).every((i) => _equal(a[i], b[i]));
  }
  return a == b;
}

Map _form(Map input, {bool navigation = true}) {
  final fields = {...input}..remove('remoteVersion');
  if (!navigation) {
    fields
      ..remove('screen')
      ..remove('correctionReturnStep');
  }
  return {
    for (final e in fields.entries)
      if (e.value != null)
        e.key: _stableValue(
          e.value,
          position:
              e.key.toString().endsWith('Position') ||
              e.key == 'packageDocumentPositions',
        ),
  };
}

bool _sameForm(Map a, Map b) =>
    _equal(_form(a, navigation: false), _form(b, navigation: false));

// A missing acknowledgement can leave an early, incomplete server checkpoint.
// Reuse the restore merger only when its result is exactly the current form.
// Unknown non-empty values (including false/0) cannot be replaced without a base.
bool _preservesUnacknowledgedValues(
  Object? remote,
  Object? local,
  Object? base,
  bool known,
) {
  if (remote is Map && local is Map) {
    return remote.keys.every(
      (key) => _preservesUnacknowledgedValues(
        remote[key],
        local[key],
        base is Map ? base[key] : null,
        known && base is Map && base.containsKey(key),
      ),
    );
  }
  if (known) return true;
  if (remote == null || remote == '') return true;
  if (remote is Map && remote.isEmpty) return true;
  if (remote is List && remote.isEmpty) return true;
  return _equal(remote, local);
}

bool _canRebaseWithoutChangingForm(
  DraftRecord remote,
  DraftRecord fields,
  DraftRecord? knownFields,
) {
  final remoteFields = Map<String, dynamic>.from(remote['fields'] as Map);
  if (!_preservesUnacknowledgedValues(
    _form(remoteFields, navigation: false),
    _form(fields, navigation: false),
    knownFields == null ? null : _form(knownFields, navigation: false),
    knownFields != null,
  )) {
    return false;
  }
  // File compatibility was checked separately against every known checksum.
  // This operation merges fields only and never downloads/replaces an original.
  final merged = mergeDraftRecovery(
    InspectionRecoverySnapshot(
      fields: fields,
      files: const {},
      acknowledgedFields: knownFields,
    ),
    {...remote, 'files': <String, dynamic>{}},
  );
  return merged != null && _sameForm(merged.fields, fields);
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
  void Function(String? reason)? onMismatch,
  bool readBeforeWrite = false,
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

  bool recoverable(Object error) =>
      error is! ApiException ||
      (error.statusCode == 409 && error.code == null) ||
      error.statusCode == 408 ||
      error.statusCode >= 500 ||
      error.statusCode == 0;

  bool applied(DraftRecord row) {
    if (!compatible(row)) {
      onMismatch?.call(
        row['id'] != id
            ? 'row_id'
            : row['userId'] != owner
            ? 'row_author'
            : row['organizationId'] != organizationId
            ? 'row_org'
            : 'row_version_or_files',
      );
      return false;
    }
    // A photo POST never changes the form. A navigation-only checkpoint
    // can advance during a lost acknowledgement; exact bytes and all business
    // fields still have to match before confirming the upload.
    final matchesForm = photoType == null
        ? _equal(_form(row['fields'] as Map), _form(fields))
        : _sameForm(row['fields'] as Map, fields);
    if (!matchesForm) {
      final a = _form(row['fields'] as Map), b = _form(fields);
      final changed = {
        ...a.keys,
        ...b.keys,
      }.where((k) => !_equal(a[k], b[k])).take(2).join('.');
      onMismatch?.call('fields.$changed');
      return false;
    }
    if (photoType != null &&
        ((row['files'] as Map)[photoType] as Map?)?['checksum'] !=
            photoChecksums[photoType]) {
      onMismatch?.call('photo_checksum');
      return false;
    }
    return true;
  }

  try {
    if (readBeforeWrite) {
      // A transport retry must read first; the previous write may have
      // committed even though its status lookup failed.
      throw const ApiException(503, draftSyncConflictMessage);
    }
    final row = await write(version);
    if (!applied(row)) throw conflict;
    onMismatch?.call(null);
    return row;
  } catch (error, stack) {
    if (!recoverable(error)) rethrow;
    // Transport errors/timeouts can occur after the write has committed.
    DraftRecord remote;
    try {
      remote = await read();
    } catch (readError) {
      // Only an authoritative 404 may confirm an absent brand-new draft.
      // Its fixed UUID and server version/unique constraint fence races.
      if (version == 0 &&
          photoType == null &&
          readError is ApiException &&
          readError.statusCode == 404) {
        if (readBeforeWrite) {
          final created = await write(0);
          if (!applied(created)) throw conflict;
          onMismatch?.call(null);
          return created;
        }
        // Let the bounded outer transport retry confirm absence before create.
        Error.throwWithStackTrace(error, stack);
      }
      if (readError is ApiException && !recoverable(readError)) rethrow;
      Error.throwWithStackTrace(error, stack);
    }
    if (!compatible(remote)) {
      if (error is ApiException && error.statusCode == 409) rethrow;
      throw conflict;
    }
    if (applied(remote)) {
      onMismatch?.call(null);
      return remote;
    }
    // Rebase once only if the form is still exactly our acknowledged base.
    final unchangedBase =
        knownFields != null && _sameForm(remote['fields'] as Map, knownFields);
    final sameFormForPhoto =
        photoType != null && _sameForm(remote['fields'] as Map, fields);
    final sameFormForCheckpoint =
        photoType == null && _sameForm(remote['fields'] as Map, fields);
    if (!unchangedBase &&
        !sameFormForPhoto &&
        !sameFormForCheckpoint &&
        !_canRebaseWithoutChangingForm(remote, fields, knownFields)) {
      if (error is ApiException && error.statusCode == 409) rethrow;
      throw conflict;
    }
    // The rebase write itself can commit and lose its response. Before the
    // outer transport retry sends the old revision again, confirm only an
    // exact match; never perform another rebase from this handler.
    DraftRecord retried;
    try {
      retried = await write((remote['version'] as num).toInt());
    } catch (retryError, retryStack) {
      if (!recoverable(retryError)) rethrow;
      DraftRecord confirmed;
      try {
        confirmed = await read();
      } catch (readError) {
        if (readError is ApiException && !recoverable(readError)) rethrow;
        Error.throwWithStackTrace(retryError, retryStack);
      }
      if (!applied(confirmed)) {
        // A known incompatible row is not an outage. An unchanged compatible
        // row can still be retried only after a new exact read.
        if (!compatible(confirmed) ||
            !_sameForm(confirmed['fields'] as Map, remote['fields'] as Map)) {
          throw conflict;
        }
        Error.throwWithStackTrace(retryError, retryStack);
      }
      onMismatch?.call(null);
      return confirmed;
    }
    if (!applied(retried)) throw conflict;
    onMismatch?.call(null);
    return retried;
  }
}
