import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'api_client.dart';
import 'draft_transport_retry.dart';
import '../platform/session_refresh_lock.dart';
import 'public_offer.dart';
import 'app_environment.dart';
import 'models.dart';
import 'package:shared_preferences/shared_preferences.dart';

const qualityInspectionStatuses = {'submitted', 'quality_approved', 'approved'};

class PasswordLoginResult {
  const PasswordLoginResult({this.user, this.passwordChangeToken});
  final AppUser? user;
  final String? passwordChangeToken;
}

/// A saved credential exists, but the server has not verified it yet.
class SessionRestoreUnavailable implements Exception {
  const SessionRestoreUnavailable();
}

class AuthRepository {
  AuthRepository(this._api);

  final ApiClient _api;

  Future<PasswordLoginResult> login(
    String phone,
    String password,
    String role, {
    String? bin,
  }) => withSessionRefreshLock(
    () => _loginLocked(phone, password, role, bin: bin),
  );

  Future<PasswordLoginResult> _loginLocked(
    String phone,
    String password,
    String role, {
    String? bin,
  }) async {
    if (AppEnvironment.isDemo) {
      return PasswordLoginResult(
        user: AppUser(id: 'demo', phone: phone, roles: [role]),
      );
    }
    final response = await _api.postJson('/auth/login', {
      'phone': phone,
      'password': password,
      'offerVersion': publicOfferVersion,
      'role': role,
      if (bin != null && bin.isNotEmpty) 'bin': bin,
      'deviceName': 'ЕРСИ ГБО приложение',
    });
    if (response['requiresPasswordChange'] == true) {
      await clearLocalSession();
      final token = response['passwordChangeToken']?.toString();
      if (token == null || token.isEmpty) throw StateError('Повторите вход');
      return PasswordLoginResult(passwordChangeToken: token);
    }
    final user = await _storeAuthResponse(response);
    await _storeLoginContext(_resolvedRole(role, user), bin);
    return PasswordLoginResult(user: user);
  }

  Future<AppUser> changeInitialPassword(
    String token,
    String password,
    String confirmation,
    String role, {
    String? bin,
  }) => withSessionRefreshLock(
    () => _changeInitialPasswordLocked(
      token,
      password,
      confirmation,
      role,
      bin: bin,
    ),
  );

  Future<AppUser> _changeInitialPasswordLocked(
    String token,
    String password,
    String confirmation,
    String role, {
    String? bin,
  }) async {
    if (AppEnvironment.isDemo) {
      return AppUser(id: 'demo', phone: '', roles: [role]);
    }
    final response = await _api.postJson('/auth/password/change', {
      'passwordChangeToken': token,
      'newPassword': password,
      'confirmation': confirmation,
    });
    final user = await _storeAuthResponse(response);
    await _storeLoginContext(_resolvedRole(role, user), bin);
    return user;
  }

  Future<String> requestRecovery(
    String bin,
    String phone,
    String fullName,
  ) async {
    final value = await _api.postJson('/auth/recovery/request', {
      'bin': bin,
      'phone': phone,
      'fullName': fullName,
    });
    return value['message'].toString();
  }

  Future<List<dynamic>> recoveryRequests() async =>
      (await _api.getJson('/auth/recovery/requests'))['items'] as List<dynamic>;
  Future<String> approveRecovery(String id) async => (await _api.postJson(
    '/auth/recovery/requests/$id/approve',
    {},
  ))['token'].toString();
  Future<String> changePersonalPassword(
    String bin,
    String phone,
    String oldPassword,
    String password,
    String confirmation,
  ) async {
    final value = await _api.postJson('/auth/password/update', {
      'bin': bin,
      'phone': phone,
      'oldPassword': oldPassword,
      'newPassword': password,
      'confirmation': confirmation,
    });
    await clearLocalSession();
    return value['message'].toString();
  }

  String _resolvedRole(String requested, AppUser user) {
    if (requested == 'nca' || requested == 'government') {
      if (user.roles.contains('government') && !user.roles.contains('nca')) {
        return 'government';
      }
      if (user.roles.contains('nca') && !user.roles.contains('government')) {
        return 'nca';
      }
    }
    return requested;
  }

  Future<void> _storeLoginContext(String role, String? bin) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('lastRoleCode', role);
    if (bin != null && bin.isNotEmpty) {
      await prefs.setString('lastOrganizationBin', bin);
    } else {
      await prefs.remove('lastOrganizationBin');
    }
  }

  Future<AppUser?> restoreSession() =>
      withSessionRefreshLock(_restoreSessionLocked);

  Future<AppUser?> _restoreSessionLocked() async {
    if (AppEnvironment.isDemo) return null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final sessionExpiresAt = prefs.getString('sessionExpiresAt');
    if (sessionExpiresAt != null) {
      final expiresAt = DateTime.tryParse(sessionExpiresAt);
      if (expiresAt != null && !DateTime.now().isBefore(expiresAt)) {
        await _api.invalidateSession();
        await clearLocalSession();
        return null;
      }
    }
    final refreshToken = prefs.getString('refreshToken');
    if (refreshToken == null) return null;
    try {
      final response = await _api.postJson('/auth/refresh', {
        'refreshToken': refreshToken,
      });
      await prefs.reload();
      if (prefs.getString('refreshToken') != refreshToken) return null;
      return _storeAuthResponse(response);
    } on ApiException catch (error) {
      await prefs.reload();
      if (prefs.getString('refreshToken') != refreshToken) return null;
      if (error.statusCode == 401 || error.statusCode == 403) {
        await _api.invalidateSession();
        await clearLocalSession();
        return null;
      }
      if (error.statusCode == 0 ||
          error.statusCode == 408 ||
          error.statusCode == 429 ||
          error.statusCode >= 500) {
        throw const SessionRestoreUnavailable();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> restoreLastRoleCode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('lastRoleCode');
  }

  Future<String?> restoreLastOrganizationBin() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('lastOrganizationBin');
  }

  Future<void> logout() async {
    await clearLocalSession();
  }

  Future<void> clearLocalSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('accessToken');
    await prefs.remove('refreshToken');
    await prefs.remove('sessionUser');
    await prefs.remove('lastRoleCode');
    await prefs.remove('lastOrganizationBin');
    await prefs.remove('sessionExpiresAt');
    _api.setAccessToken(null);
  }

  Future<AppUser> _storeAuthResponse(Map<String, dynamic> response) async {
    final accessToken = response['accessToken']?.toString();
    final refreshToken = response['refreshToken']?.toString();
    _api.setAccessToken(accessToken);
    final prefs = await SharedPreferences.getInstance();
    if (accessToken != null) await prefs.setString('accessToken', accessToken);
    if (refreshToken != null) {
      await prefs.setString('refreshToken', refreshToken);
    }
    final sessionExpiresAt = response['sessionExpiresAt']?.toString();
    if (sessionExpiresAt != null && sessionExpiresAt.isNotEmpty) {
      await prefs.setString('sessionExpiresAt', sessionExpiresAt);
    }
    final user = AppUser.fromJson(response['user'] as Map<String, dynamic>);
    await prefs.setString('sessionUser', jsonEncode(user.toJson()));
    return user;
  }
}

class RegistryRepository {
  RegistryRepository(this._api);

  final ApiClient _api;

  Future<List<RegistryVehicle>> search(String query) async {
    if (AppEnvironment.isDemo) {
      return const [
        RegistryVehicle(
          vin: 'XTA210990Y1234567',
          plateNumber: '777 AAA 02',
          make: 'Lada',
          model: 'Vesta',
          certificateNumber: 'ERSI-2026-000001',
          validUntil: '2027-08-15',
        ),
      ];
    }
    final response = await _api.getJson(
      '/registry/search?q=${Uri.encodeQueryComponent(query)}',
    );
    final items = response['items'] as List<dynamic>? ?? const [];
    return items
        .map((item) => RegistryVehicle.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<RegistryVehicle?> publicCertificateCheck({
    required String plateNumber,
    required String vinLast3,
    double? lat,
    double? lng,
  }) async {
    final location = lat == null || lng == null
        ? ''
        : '&lat=${Uri.encodeQueryComponent(lat.toStringAsFixed(6))}&lng=${Uri.encodeQueryComponent(lng.toStringAsFixed(6))}';
    final response = await _api.getJson(
      '/registry/public-check?plateNumber=${Uri.encodeQueryComponent(plateNumber)}&vinLast3=${Uri.encodeQueryComponent(vinLast3)}$location',
    );
    if (response['found'] != true ||
        response['item'] is! Map<String, dynamic>) {
      return null;
    }
    return RegistryVehicle.fromJson(response['item'] as Map<String, dynamic>);
  }
}

class OrganizationRepository {
  OrganizationRepository(this._api);

  final ApiClient _api;

  Future<List<OrganizationSummary>> list({String? type}) async {
    if (AppEnvironment.isDemo) {
      return const [
        OrganizationSummary(
          id: 'demo-installer',
          name: 'EcoGas Service',
          bin: '123456789012',
          status: 'active',
          region: 'Алматы',
          type: 'installer',
          address: 'Алматы, ул. Абая 48',
          lat: 43.238949,
          lng: 76.889709,
        ),
        OrganizationSummary(
          id: 'demo-inspection-org',
          name: 'Инспекция №3',
          bin: '240101300003',
          status: 'active',
          region: 'Алматы',
          type: 'inspection_org',
          address: 'Алматы, пр. Достык 132',
          lat: 43.237156,
          lng: 76.945618,
        ),
      ];
    }
    final suffix = type == null
        ? ''
        : '?type=${Uri.encodeQueryComponent(type)}';
    final response = await _api.getJson('/organizations$suffix');
    final items = response['items'] as List<dynamic>? ?? const [];
    return items
        .map(
          (item) => OrganizationSummary.fromJson(item as Map<String, dynamic>),
        )
        .toList();
  }
}

class CertificateRepository {
  CertificateRepository(this._api);
  final ApiClient _api;

  Future<List<RegistryVehicle>> list({
    String q = '',
    int limit = 100,
    String plateNumber = '',
    String vinLast3 = '',
    String dateFrom = '',
    String dateTo = '',
  }) async {
    if (AppEnvironment.isDemo) {
      return const [
        RegistryVehicle(
          vin: 'XTA210990Y1234567',
          plateNumber: '777AAA02',
          make: 'Lada',
          model: 'Vesta',
          certificateNumber: 'ERSI-2026-000001',
          validUntil: '2027-08-15',
        ),
      ];
    }
    final params = <String, String>{
      'limit': '$limit',
      if (q.trim().isNotEmpty) 'q': q.trim(),
      if (plateNumber.trim().isNotEmpty) 'plateNumber': plateNumber.trim(),
      if (vinLast3.trim().isNotEmpty) 'vinLast3': vinLast3.trim(),
      if (dateFrom.trim().isNotEmpty) 'dateFrom': dateFrom.trim(),
      if (dateTo.trim().isNotEmpty) 'dateTo': dateTo.trim(),
    };
    final response = await _api.getJson(
      Uri(path: '/certificates', queryParameters: params).toString(),
    );
    final items = response['items'] is List<dynamic>
        ? response['items'] as List<dynamic>
        : response['data'] is List<dynamic>
        ? response['data'] as List<dynamic>
        : response['results'] is List<dynamic>
        ? response['results'] as List<dynamic>
        : response['certificates'] is List<dynamic>
        ? response['certificates'] as List<dynamic>
        : const <dynamic>[];
    return items
        .whereType<Map<String, dynamic>>()
        .map(RegistryVehicle.fromCertificateJson)
        .toList();
  }

  Future<RegistryVehicle> detail(String number) async {
    if (AppEnvironment.isDemo) {
      return const RegistryVehicle(
        vin: 'XTA210990Y1234567',
        plateNumber: '777AAA02',
        make: 'Lada',
        model: 'Vesta',
        certificateNumber: 'ERSI-2026-000001',
        validUntil: '2027-08-15',
      );
    }
    final response = await _api.getJson(
      '/certificates/${Uri.encodeComponent(number)}',
    );
    return RegistryVehicle.fromCertificateJson(response);
  }

  Future<CertificateVerification> verify(String number) async {
    if (AppEnvironment.isDemo) {
      return const CertificateVerification(
        valid: true,
        status: 'active',
        number: 'ERSI-2026-000001',
        validUntil: '2027-08-15',
      );
    }
    final response = await _api.getJson(
      '/certificates/${Uri.encodeComponent(number)}/verify',
    );
    return CertificateVerification.fromJson(response);
  }

  Future<CertificateImportResult> importXlsx({
    required String filename,
    required List<int> bytes,
    bool asInspectionDraft = false,
    String organizationBin = '',
  }) async {
    if (AppEnvironment.isDemo) {
      return const CertificateImportResult(
        ok: true,
        status: 'completed',
        certificateNumber: 'ERSI-2026-000001',
        createdCount: 1,
        updatedCount: 0,
        errorCount: 0,
      );
    }
    final response = await _api.postMultipart(
      '/certificates/import-xlsx',
      fieldName: 'file',
      filename: filename,
      bytes: bytes,
      contentType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      fields: {
        if (asInspectionDraft) 'mode': 'inspectionDraft',
        if (organizationBin.isNotEmpty) 'organizationBin': organizationBin,
      },
    );
    return CertificateImportResult.fromJson(response);
  }
}

class BannerRepository {
  BannerRepository(this._api);

  final ApiClient _api;

  Future<List<AppBanner>> listPublic() async {
    if (AppEnvironment.isDemo) return const [];
    final response = await _api.getJson('/banners/public');
    final items = response['items'] as List<dynamic>? ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(AppBanner.fromJson)
        .where((item) => item.imageUrl.isNotEmpty)
        .toList();
  }
}

class EquipmentRepository {
  EquipmentRepository(this._api);

  final ApiClient _api;

  Future<
    ({
      List<String> reducers,
      List<String> controlUnits,
      List<String> cylinderMakers,
    })
  >
  listPublic() async {
    if (AppEnvironment.isDemo) {
      return (
        reducers: const <String>[],
        controlUnits: const <String>[],
        cylinderMakers: const <String>[],
      );
    }
    final response = await _api.getJson('/equipment/public');
    final items = response['items'] as List<dynamic>? ?? const [];
    final reducers = <String>[];
    final controlUnits = <String>[];
    final cylinderMakers = <String>[];
    for (final item in items.whereType<Map<String, dynamic>>()) {
      final name = item['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      if (item['type'] == 'reducer') reducers.add(name);
      if (item['type'] == 'control_unit') controlUnits.add(name);
      if (item['type'] == 'cylinder_manufacturer') cylinderMakers.add(name);
    }
    return (
      reducers: reducers,
      controlUnits: controlUnits,
      cylinderMakers: cylinderMakers,
    );
  }
}

class LegalRepository {
  LegalRepository(this._api);

  final ApiClient _api;

  Future<({String title, String excerpt, String body})?> active() async {
    if (AppEnvironment.isDemo) return null;
    final response = await _api.getJson('/legal/public/active');
    final item = response['item'];
    if (item is! Map<String, dynamic>) return null;
    final title = item['title']?.toString().trim() ?? '';
    final body = item['body']?.toString().trim() ?? '';
    if (title.isEmpty || body.isEmpty) return null;
    return (
      title: title,
      excerpt: item['excerpt']?.toString().trim() ?? '',
      body: body,
    );
  }
}

class InspectionRepository {
  InspectionRepository(this._api);
  final ApiClient _api;
  static const _readLimit = Duration(seconds: 25);
  static const _statusLimit = Duration(seconds: 35);

  Future<String> resolveInspectionAddress(double lat, double lng) async {
    final response = await _api.postJson('/inspections/location/resolve', {
      'lat': lat,
      'lng': lng,
    });
    return response['address']?.toString() ?? '';
  }

  Future<String> resolveSavedInspectionAddress(String id) async {
    final response = await _api.postJson(
      '/inspections/$id/location/resolve',
      {},
    );
    return response['address']?.toString() ?? '';
  }

  Future<String> createVehicle({
    required String vin,
    required String plateNumber,
    required String make,
    required String model,
    required int? year,
    required String ownerPhone,
    required String ownerName,
    required String ownerIin,
    String ownerKind = 'individual',
    String ownerBin = '',
    required String ownerAddress,
    String cylinderShape = '',
    required String cylinderSerial,
    required String cylinderManufacturer,
    required int volumeLiters,
    required String producedDate,
    required String fuelType,
    required String inspectionDate,
    required String reducerName,
    required String controlUnitName,
  }) async {
    if (AppEnvironment.isDemo) return 'demo-vehicle';
    final inspectedAt = DateTime.parse(inspectionDate);

    final targetYear = inspectedAt.year + (fuelType == 'СНГ' ? 2 : 3);
    final lastDay = DateTime(targetYear, inspectedAt.month + 1, 0).day;
    final validUntil = DateTime(
      targetYear,
      inspectedAt.month,
      inspectedAt.day > lastDay ? lastDay : inspectedAt.day,
    );
    final response = await _api.postJson('/vehicles', {
      'vin': vin,
      'plateNumber': plateNumber,
      'make': make,
      'model': model,
      ...year == null ? const <String, dynamic>{} : {'year': year},
      'owner': {
        'phone': ownerPhone,
        'fullName': ownerName,
        'kind': ownerKind,
        if (ownerKind == 'legal_entity') 'bin': ownerBin,
        if (ownerKind != 'legal_entity' && ownerIin.isNotEmpty) 'iin': ownerIin,
        if (ownerAddress.isNotEmpty) 'address': ownerAddress,
      },
      'cylinder': {
        'fuelType': fuelType,
        'inspectedAt': inspectionDate,
        'serialNumber': cylinderSerial,
        if (cylinderShape.isNotEmpty) 'shape': cylinderShape,
        'manufacturer': cylinderManufacturer,
        'volumeLiters': volumeLiters,
        'reducerName': reducerName,
        'controlUnitName': controlUnitName,
        'producedAt': producedDate,
        'validUntil': validUntil.toIso8601String().split('T').first,
      },
    });
    return response['id']?.toString() ?? '';
  }

  Future<String> create(
    String organizationId,
    String vehicleId, {
    required String certificateNumber,
    bool usesTwoCylinders = false,
    String secondCylinderSerial = '',
    Map<String, dynamic>? secondCylinder,
    double? lat,
    double? lng,
  }) async {
    if (AppEnvironment.isDemo) return 'demo-inspection';
    final response = await _api.postJson('/inspections', {
      'organizationId': organizationId,
      'vehicleId': vehicleId,
      'certificateNumber': certificateNumber,
      'usesTwoCylinders': usesTwoCylinders,
      'secondCylinderSerial': usesTwoCylinders ? secondCylinderSerial : null,
      if (secondCylinder != null && usesTwoCylinders)
        'secondCylinder': secondCylinder,
      ...lat == null ? const <String, dynamic>{} : {'lat': lat},
      ...lng == null ? const <String, dynamic>{} : {'lng': lng},
    });
    return response['id']?.toString() ?? '';
  }

  Future<bool> isCertificateNumberAvailable(
    String number, {
    String? inspectionId,
    String? vehicleVin,
    required String organizationId,
  }) async => (await checkCertificateNumber(
    number,
    inspectionId: inspectionId,
    vehicleVin: vehicleVin,
    organizationId: organizationId,
  )).allowed;

  Future<({bool allowed, String? resumeInspectionId})> checkCertificateNumber(
    String number, {
    String? inspectionId,
    String? vehicleVin,
    required String organizationId,
  }) async {
    if (AppEnvironment.isDemo) return (allowed: true, resumeInspectionId: null);
    final response = await _api.getJson(
      '/inspections/certificate-number/${Uri.encodeComponent(number)}/availability?organizationId=${Uri.encodeQueryComponent(organizationId)}${inspectionId == null ? '' : '&inspectionId=${Uri.encodeQueryComponent(inspectionId)}'}${vehicleVin == null || vehicleVin.trim().isEmpty ? '' : '&vehicleVin=${Uri.encodeQueryComponent(vehicleVin.trim().toUpperCase())}'}',
    );
    return (
      allowed: response['available'] == true || response['resumable'] == true,
      resumeInspectionId: response['resumable'] == true
          ? response['inspectionId'] as String?
          : null,
    );
  }

  Future<List<InspectionSummary>> list({
    int limit = 20,
    String? organizationId,
  }) async {
    if (AppEnvironment.isDemo) return const [];
    final workspace = _api.inspectionWorkspace;
    final status = workspace == 'quality_control'
        ? 'submitted'
        : workspace == 'admin'
        ? 'quality_approved'
        : null;
    String url(Map<String, String> query) => Uri(
      path: '/inspections',
      queryParameters: {...query, 'organizationId': ?organizationId},
    ).toString();
    List<InspectionSummary> parse(Map<String, dynamic> response) =>
        (response['items'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(InspectionSummary.fromJson)
            .toList();
    final listClock = Stopwatch()..start();
    Future<Map<String, dynamic>> readPage(String path) {
      final remaining = _readLimit - listClock.elapsed;
      if (remaining <= Duration.zero) {
        return Future.error(TimeoutException('Inspection list timeout'));
      }
      return _api.getJson(path).timeout(remaining);
    }

    Future<List<InspectionSummary>> queue() async {
      if (status == null) return [];
      final items = <InspectionSummary>[];
      for (var page = 1; ; page++) {
        final response = await readPage(
          url({'limit': '100', 'page': '$page', 'status': status}),
        );
        final batch = parse(response);
        items.addAll(batch.where((item) => item.status == status));
        final total = (response['total'] as num?)?.toInt();
        if (total == null || batch.isEmpty || page * 100 >= total) break;
      }
      return items;
    }

    // The work queue is independent of the recent-history page. In particular,
    // an old draft submitted today must remain visible until it is processed.
    final results = await Future.wait([
      queue(),
      readPage(url({'limit': '$limit'})).then(parse),
    ], eagerError: true);
    final unique = <String, InspectionSummary>{};
    for (final items in results) {
      for (final item in items) {
        unique.putIfAbsent(item.id, () => item);
      }
    }
    return unique.values.toList();
  }

  Future<InspectionSummary> detail(
    String inspectionId, {
    Duration timeout = _readLimit,
  }) async {
    final response = await _api
        .getJson('/inspections/$inspectionId')
        .timeout(timeout);
    return InspectionSummary.fromJson(response);
  }

  Future<InspectionSummary> setStatus(
    String inspectionId,
    String status, {
    bool? confirmed,
    String? draftId,
    Map<String, double>? finishPosition,
  }) async {
    final response = await _api.patchJson('/inspections/$inspectionId/status', {
      'status': status,
      'confirmed': ?confirmed,
      'finishPosition': ?finishPosition,
      'draftId': ?draftId,
      if (draftId != null) 'draftToken': _api.draftEditorTokens[draftId],
    });
    return InspectionSummary.fromJson(response);
  }

  /// A lost PATCH response is not evidence that delivery failed. Confirm the
  /// actual record before retaining it as an unsent draft or reporting success.
  Future<InspectionSummary> submitToQuality(
    String id, {
    String? draftId,
    Map<String, double>? finishPosition,
  }) async {
    bool confirmed(InspectionSummary item) =>
        item.id == id && qualityInspectionStatuses.contains(item.status);
    try {
      final result = await setStatus(
        id,
        'submitted',
        draftId: draftId,
        finishPosition: finishPosition,
      ).timeout(_statusLimit);
      if (confirmed(result)) return result;
    } catch (error, stack) {
      try {
        final actual = await detail(id);
        if (confirmed(actual)) return actual;
      } catch (_) {}
      Error.throwWithStackTrace(error, stack);
    }
    final actual = await detail(id);
    if (confirmed(actual)) return actual;
    throw StateError(
      'Инспекция осталась в черновике и не отправлена в отдел качества. Повторите отправку.',
    );
  }

  /// Quality and management screens use the actual result without reloading
  /// the whole queue. If the response was interrupted, confirm by inspection ID.
  Future<InspectionSummary> confirmInspectionTransition(
    String id, {
    required String action,
    required Set<String> expected,
    bool? confirmed,
    bool requireIssuedCertificate = false,
  }) async {
    bool matches(InspectionSummary item) =>
        item.id == id &&
        expected.contains(item.status) &&
        (!requireIssuedCertificate || item.certificateIssuedAt.isNotEmpty);
    Future<InspectionSummary?> readProof() async {
      // A weak phone can still have older photo/queue reads in flight. Give
      // the proof read time to arrive, then retry only that harmless read.
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final record = await detail(
            id,
            timeout: Duration(seconds: attempt == 0 ? 35 : 20),
          );
          return matches(record) ? record : null;
        } catch (error) {
          if (!isDraftTransportFailure(error) || attempt == 1) rethrow;
        }
      }
      return null;
    }

    try {
      final result = await setStatus(
        id,
        action,
        confirmed: confirmed,
      ).timeout(_statusLimit);
      if (matches(result)) return result;
    } catch (error, stack) {
      try {
        final record = await readProof();
        if (record != null) return record;
      } catch (_) {}
      Error.throwWithStackTrace(error, stack);
    }
    final record = await readProof();
    if (record != null) return record;
    throw const ApiException(
      409,
      'Сервер не подтвердил новый этап инспекции. Обновите данные и повторите действие.',
    );
  }

  Future<void> claimQualityReview(String id) async {
    await _api
        .postJson('/inspections/$id/quality-review/claim', {})
        .timeout(_readLimit);
  }

  Future<void> releaseQualityReview(String id) async {
    await _api
        .postJson('/inspections/$id/quality-review/release', {})
        .timeout(_readLimit);
  }

  Future<InspectionSummary> saveInspectorDraft(
    Map<String, dynamic> data,
  ) async {
    return InspectionSummary.fromJson(
      await _api.postJson('/inspections/draft-save', data),
    );
  }

  Future<InspectionSummary> updateQualityData(
    String id,
    Map<String, dynamic> data,
  ) async {
    return InspectionSummary.fromJson(
      await _api.patchJson('/inspections/$id/review-data', data),
    );
  }

  Future<InspectionSummary> updateData({
    required String inspectionId,
    required String vehicleId,
    required String certificateNumber,
    bool usesTwoCylinders = false,
    String secondCylinderSerial = '',
    Map<String, dynamic>? secondCylinder,
  }) async {
    final response = await _api.patchJson('/inspections/$inspectionId/data', {
      'vehicleId': vehicleId,
      'certificateNumber': certificateNumber,
      'usesTwoCylinders': usesTwoCylinders,
      'secondCylinderSerial': usesTwoCylinders ? secondCylinderSerial : null,
      if (secondCylinder != null && usesTwoCylinders)
        'secondCylinder': secondCylinder,
    });
    return InspectionSummary.fromJson(response);
  }

  Future<({bool ready, List<String> missing})> readiness(
    String inspectionId,
  ) async {
    final response = await _api
        .getJson('/inspections/$inspectionId/readiness')
        .timeout(_readLimit);
    return (
      ready: response['ready'] == true,
      missing: (response['missing'] as List<dynamic>? ?? const [])
          .map((item) => item.toString())
          .toList(),
    );
  }

  Future<InspectionFileInfo> rotatePhoto({
    required String inspectionId,
    required InspectionFileInfo file,
    required int turns,
  }) async {
    final response = await _api.postJson(
      '/inspections/$inspectionId/photos/${file.id}/rotate',
      {'turns': turns, 'objectKey': file.objectKey},
    );
    return InspectionFileInfo.fromJson(response);
  }

  Future<List<Map<String, dynamic>>> listDrafts() async {
    final response = await _api
        .getJson('/inspection-drafts')
        .timeout(const Duration(seconds: 15));
    return [
      for (final item in response['items'] as List? ?? [])
        Map<String, dynamic>.from(item),
    ];
  }

  Future<Map<String, dynamic>> claimDraft(
    String id, {
    bool heartbeat = false,
    bool takeoverOwn = false,
  }) => _api
      .postJson('/inspection-drafts/$id/${heartbeat ? 'heartbeat' : 'claim'}', {
        if (!heartbeat && takeoverOwn) 'takeoverOwn': true,
      })
      .timeout(const Duration(seconds: 20))
      .then(_api.rememberDraftLease);
  Future<void> releaseDraft(String id, {String? editorToken}) async {
    try {
      await retryDraftTransport(
        () => _api
            .postJson(
              '/inspection-drafts/$id/release',
              {},
              extraHeaders: {'X-Draft-Editor': ?editorToken},
            )
            .timeout(const Duration(seconds: 15)),
      );
    } on ApiException catch (error) {
      // A missing or no-longer-accessible draft cannot have a lease this
      // caller can release. Do not treat this as success for writes or reads.
      if (error.statusCode != 404) rethrow;
    }
    if (editorToken == null || _api.draftEditorTokens[id] == editorToken) {
      _api.forgetDraftLease(id);
    }
  }

  Future<Map<String, dynamic>> draft(String id) => _api
      .getJson('/inspection-drafts/$id')
      .timeout(const Duration(seconds: 20));
  Future<Map<String, dynamic>> saveDraft(
    String id,
    String organization,
    int version,
    Map<String, dynamic> fields,
  ) => _api
      .putJson('/inspection-drafts/$id', {
        'organizationId': organization,
        'version': version,
        'fields': fields,
      })
      .timeout(const Duration(seconds: 20))
      .then(_api.rememberDraftLease);
  Future<Map<String, dynamic>> saveDraftFile(
    String id,
    String type,
    int version,
    String name,
    List<int> bytes,
  ) => _api
      .postMultipart(
        '/inspection-drafts/$id/files/$type',
        fieldName: 'file',
        filename: name,
        bytes: bytes,
        contentType: _contentTypeFor(name),
        fields: {'version': '$version'},
      )
      .timeout(const Duration(seconds: 60))
      .then(_api.rememberDraftLease);
  Future<Uint8List> draftFile(String id, String type) => _api
      .getBytes('/inspection-drafts/$id/files/$type')
      .timeout(const Duration(seconds: 60));
  Future<void> removeDraft(String id) async {
    await _api
        .deleteJson('/inspection-drafts/$id')
        .timeout(const Duration(seconds: 20));
    _api.forgetDraftLease(id);
  }

  Future<void> attachDraftFile(
    String id,
    String inspectionId,
    String type, {
    double? lat,
    double? lng,
  }) async {
    await _api
        .postJson('/inspection-drafts/$id/attach/$inspectionId', {
          'type': type,
          'lat': ?lat,
          'lng': ?lng,
        })
        .timeout(const Duration(seconds: 90));
  }

  Future<Map<String, dynamic>> checkPhoto({
    required String type,
    required String filename,
    required List<int> bytes,
  }) async {
    if (AppEnvironment.isDemo) return {'moderationStatus': 'local_checked'};
    return _api
        .postMultipart(
          '/inspections/photo-moderation/check',
          fieldName: 'file',
          filename: filename,
          bytes: bytes,
          contentType: _contentTypeFor(filename),
          fields: {'type': type},
        )
        .timeout(const Duration(seconds: 40));
  }

  Future<void> uploadPhoto({
    required String inspectionId,
    required String type,
    required String filename,
    required List<int> bytes,
    double? lat,
    double? lng,
    String? draftId,
  }) async {
    if (AppEnvironment.isDemo) return;
    await _api.postMultipart(
      '/inspections/$inspectionId/photos',
      fieldName: 'file',
      filename: filename,
      bytes: bytes,
      contentType: _contentTypeFor(filename),
      fields: {
        'type': type,
        'draftId': ?draftId,
        if (draftId != null && _api.draftEditorTokens[draftId] != null)
          'draftToken': _api.draftEditorTokens[draftId]!,
        if (lat != null) 'lat': lat.toString(),
        if (lng != null) 'lng': lng.toString(),
      },
    );
  }
}

String _contentTypeFor(String filename) {
  final lower = filename.toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.pdf')) return 'application/pdf';
  return 'image/jpeg';
}

class PaymentRepository {
  PaymentRepository(this._api);
  final ApiClient _api;

  Future<Map<String, dynamic>> createBankInvoice(
    String organizationId,
    String amount,
    String requestKey,
  ) => _api.postJson('/payments/bank-invoices', {
    'organizationId': organizationId,
    'amount': amount,
    'requestKey': requestKey,
  });
  Future<List<dynamic>> bankInvoices(String organizationId) async =>
      (await _api.getJson(
            '/payments/bank-invoices?organizationId=${Uri.encodeQueryComponent(organizationId)}',
          ))['items']
          as List<dynamic>;
  Future<Uint8List> bankInvoicePdf(String id) =>
      _api.getBytes('/payments/bank-invoices/${Uri.encodeComponent(id)}/pdf');

  Future<String> createInvoice(int amount, String purpose) async {
    if (AppEnvironment.isDemo) return 'demo-payment-url';
    final response = await _api.postJson('/payments/invoice', {
      'amount': amount,
      'purpose': purpose,
    });
    return response['payUrl']?.toString() ?? '';
  }
}

class CameraRepository {
  CameraRepository(this._api);
  final ApiClient _api;

  Future<List<Map<String, dynamic>>> list() async {
    if (AppEnvironment.isDemo) return const [];
    final response = await _api.getJson('/cameras');
    return (response['items'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
  }
}

class ProfileRepository {
  ProfileRepository(this._api);
  final ApiClient _api;

  Future<AppUser?> me() async {
    if (AppEnvironment.isDemo) return null;
    final response = await _api.getJson('/auth/me');
    return AppUser.fromJson(response);
  }
}

class NotificationRepository {
  NotificationRepository(this._api);
  final ApiClient _api;

  Future<List<AppNotification>> list() async {
    if (AppEnvironment.isDemo) return const [];
    final response = await _api.getJson('/notifications');
    final items = response['items'] as List<dynamic>? ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(AppNotification.fromJson)
        .toList();
  }
}

class AuditRepository {
  AuditRepository(this._api);
  final ApiClient _api;

  Future<List<ViewHistoryItem>> myViews() async {
    if (AppEnvironment.isDemo) return const [];
    final response = await _api.getJson('/audit/my-views');
    final items = response['items'] as List<dynamic>? ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(ViewHistoryItem.fromJson)
        .toList();
  }

  Future<void> trackView({
    required String entity,
    required String entityId,
    String title = '',
  }) async {
    if (AppEnvironment.isDemo || entityId.trim().isEmpty) return;
    await _api.postJson('/audit/view', {
      'entity': entity,
      'entityId': entityId,
      if (title.trim().isNotEmpty) 'title': title,
    });
  }
}

class AppRepositories {
  AppRepositories({required ApiClient api})
    : _api = api,
      auth = AuthRepository(api),
      registry = RegistryRepository(api),
      organizations = OrganizationRepository(api),
      banners = BannerRepository(api),
      equipment = EquipmentRepository(api),
      legal = LegalRepository(api),
      certificates = CertificateRepository(api),
      inspections = InspectionRepository(api),
      payments = PaymentRepository(api),
      cameras = CameraRepository(api),
      profile = ProfileRepository(api),
      notifications = NotificationRepository(api),
      audit = AuditRepository(api);

  factory AppRepositories.current() {
    return AppRepositories(api: ApiClient(baseUrl: AppEnvironment.apiBaseUrl));
  }

  final ApiClient _api;
  ApiClient get api => _api;
  set onSessionInvalidated(void Function()? callback) {
    _api.onSessionInvalidated = callback;
  }

  final AuthRepository auth;
  final RegistryRepository registry;
  final OrganizationRepository organizations;
  final BannerRepository banners;
  final EquipmentRepository equipment;
  final LegalRepository legal;
  final CertificateRepository certificates;
  final InspectionRepository inspections;
  final PaymentRepository payments;
  final CameraRepository cameras;
  final ProfileRepository profile;
  final NotificationRepository notifications;
  final AuditRepository audit;
}
