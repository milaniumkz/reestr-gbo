import 'package:crypto/crypto.dart';
import 'dart:convert';
import 'inspection_recovery.dart';

enum DraftRestoreChoice { local, server, conflict }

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
  return blank ? DraftRestoreChoice.local : DraftRestoreChoice.conflict;
}
