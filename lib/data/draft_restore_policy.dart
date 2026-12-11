import 'package:crypto/crypto.dart';
import 'dart:convert';
import 'inspection_recovery.dart';

enum DraftRestoreChoice { local, server, merge, conflict }

Object? _canonical(Object? value) {
  if (value is num && value.isFinite && value == value.roundToDouble()) {
    return value.toInt();
  }
  if (value is Map) {
    final keys = value.keys.map((k) => k.toString()).toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}

bool _same(Map a, Map b) {
  Map form(Map v) => {...v}
    ..remove('remoteVersion')
    ..remove('screen')
    ..remove('correctionReturnStep');
  return jsonEncode(_canonical(form(a))) == jsonEncode(_canonical(form(b)));
}

/// Never replace an unacknowledged local edit just because the remote counter
/// advanced (for example, a committed request whose reply was lost).
DraftRestoreChoice draftRestoreChoice(
  InspectionRecoverySnapshot? local,
  Map<String, dynamic> remote,
) {
  if (local == null) return DraftRestoreChoice.server;
  final version = (remote['version'] as num).toInt();
  if (version <= ((local.fields['remoteVersion'] as num?)?.toInt() ?? 0)) {
    return DraftRestoreChoice.local;
  }
  if (local.serverSynced) return DraftRestoreChoice.server;
  final fields = remote['fields'] as Map;
  final files = remote['files'] as Map? ?? {};
  final knownPhotos = files.entries.every((e) {
    final bytes = local.files[e.key];
    return e.value is Map &&
        bytes != null &&
        sha256.convert(bytes).toString() == e.value['checksum'];
  });
  if (knownPhotos &&
      (_same(local.fields, fields) ||
          (local.acknowledgedFields != null &&
              _same(local.acknowledgedFields!, fields)))) {
    return DraftRestoreChoice.local;
  }
  const content = [
    'inspectionCertificateNumber',
    'ownerId',
    'ownerName',
    'ownerPhone',
    'ownerAddress',
    'vehiclePlate',
    'vehicleVin',
    'vehicleMakeModel',
    'cylinderNumber',
    'secondCylinderNumber',
    'draftInspectionId',
    'draftVehicleId',
    'vehicleYear',
    'vehicleColor',
    'cylinderMaker',
    'cylinderVolume',
    'cylinderProductionDate',
    'cylinderFuel',
    'reducerName',
    'controlUnitName',
    'cylinderShape',
    'usesTwoCylinders',
    'secondCylinderValues',
    'cylinderPhotoName',
    'vehiclePhotoName',
    'techPassportPhotoName',
    'documentFileName',
    'packageDocumentNames',
  ];
  bool empty(Object? value) =>
      value == null ||
      value == '' ||
      value == false ||
      (value is Map && value.values.every(empty)) ||
      (value is List && value.every(empty));
  final blank = content.every((k) => empty(fields[k])) && files.isEmpty;
  if (blank) return DraftRestoreChoice.local;
  return mergeDraftRecovery(local, remote) == null
      ? DraftRestoreChoice.conflict
      : DraftRestoreChoice.merge;
}

/// Combine disjoint unsent edits with the current server checkpoint. Missing
/// legacy defaults are not competing edits. Real edits of the same value/file
/// remain conflicts; neither copy is discarded.
InspectionRecoverySnapshot? mergeDraftRecovery(
  InspectionRecoverySnapshot local,
  Map<String, dynamic> remote,
) {
  final theirs = Map<String, dynamic>.from(remote['fields'] as Map);
  final base = local.acknowledgedFields;
  final conflict = Object();
  bool same(Object? a, Object? b) =>
      jsonEncode(_canonical(a)) == jsonEncode(_canonical(b));
  bool empty(Object? v) =>
      v == null ||
      v == '' ||
      v == false ||
      (v is Map && v.values.every(empty)) ||
      (v is List && v.every(empty));
  Object? merge(Object? ours, Object? theirs, Object? before, bool known) {
    if (same(ours, theirs)) return ours;
    if (known && same(ours, before)) return theirs;
    if (known && same(theirs, before)) return ours;
    if (ours is Map && theirs is Map) {
      final result = <String, dynamic>{};
      for (final key in {...ours.keys, ...theirs.keys}) {
        final value = merge(
          ours[key],
          theirs[key],
          before is Map ? before[key] : null,
          known && before is Map && before.containsKey(key),
        );
        if (identical(value, conflict)) return conflict;
        result[key as String] = value;
      }
      return result;
    }
    if (!known) {
      if (empty(ours)) return theirs;
      if (empty(theirs)) return ours;
    }
    return conflict;
  }

  final fields = <String, dynamic>{};
  const location = {
    'inspectionPosition',
    'inspectionAddress',
    'cylinderPhotoPosition',
    'vehiclePhotoPosition',
    'techPassportPhotoPosition',
    'packageDocumentPositions',
  };
  for (final key in {...local.fields.keys, ...theirs.keys}) {
    if (key == 'remoteVersion') continue;
    final ours = local.fields[key], other = theirs[key];
    if (key == 'screen') {
      final a = (ours as num?)?.toInt() ?? 15,
          b = (other as num?)?.toInt() ?? 15;
      fields[key] = a > b ? a : b;
      continue;
    }
    if (key == 'correctionReturnStep') {
      fields[key] = ours ?? other;
      continue;
    }
    // Keep the original recorded inspection point. A later browser request for
    // GPS is metadata, not a competing edit of the owner/vehicle fields.
    if (location.contains(key)) {
      fields[key] = empty(other) ? ours : other;
      continue;
    }
    final value = merge(
      ours,
      other,
      base?[key],
      base?.containsKey(key) == true,
    );
    if (identical(value, conflict)) return null;
    fields[key] = value;
  }
  for (final entry in (remote['files'] as Map? ?? {}).entries) {
    final bytes = local.files[entry.key];
    if (bytes != null &&
        (entry.value is! Map ||
            sha256.convert(bytes).toString() != entry.value['checksum'])) {
      return null;
    }
  }
  fields['remoteVersion'] = (remote['version'] as num).toInt();
  return InspectionRecoverySnapshot(
    fields: fields,
    files: {...local.files},
    acknowledgedFields: theirs,
  );
}
