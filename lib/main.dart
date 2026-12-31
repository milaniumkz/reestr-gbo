import 'data/draft_restore_policy.dart';
import 'platform/draft_exit.dart';
import 'platform/inspection_navigation.dart';
import 'data/draft_transport_retry.dart';
import 'data/draft_photo_singleflight.dart';
import 'data/inspection_position.dart';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'identity/inspector_identity_page.dart';
import 'data/inspection_location_session.dart';
import 'widgets/quality_certificate_uploads.dart';
import 'widgets/certificate_number_availability.dart';
import 'widgets/inspection_destination_dialog.dart';
import 'platform/web_updates.dart';
import 'platform/inspection_recovery_store.dart';
import 'data/inspection_recovery.dart';
import 'platform/web_install.dart';
import 'widgets/bank_invoice_screen.dart';
import 'widgets/password_access_screen.dart';
import 'widgets/photo_rotation_scope.dart';
import 'l10n/app_language.dart';
import 'inspection_input.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'data/client_telemetry.dart';
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'widgets/uppercase_text.dart';
import 'widgets/document_image_frame.dart';
import 'widgets/safe_photo_preview.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:url_launcher/url_launcher.dart';

import 'data/app_environment.dart';
import 'data/public_offer.dart';
import 'data/api_client.dart';
import 'data/models.dart';
import 'data/repositories.dart';
import 'data/draft_write_recovery.dart';
import 'platform/browser_geolocation.dart';
import 'platform/local_file_picker.dart';
import 'widgets/document_camera_screen.dart';
import 'widgets/captured_photo_preview.dart';
import 'widgets/cylinder_label_photo_guide.dart';

const _draftRestoreConflict = ApiException(
  409,
  'Есть несохранённые изменения на этом телефоне и другая версия на сервере. Обе версии сохранены; обратитесь к администратору.',
  code: 'DRAFT_RESTORE_CONFLICT',
);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) {
    PaintingBinding.instance.imageCache.maximumSizeBytes = 32 * 1024 * 1024;
  }
  runApp(const ErsiGboApp());
}

const darkGreen = Color(0xFF003C2B);
const green = Color(0xFF007A4D);
const softGreen = Color(0xFFEAF7F0);
const mint = Color(0xFFF1F8F4);
const mintDeep = Color(0xFFD9F2E5);
const ink = Color(0xFF173A30);
const muted = Color(0xFF7F918A);
const line = Color(0xFFDDEBE5);
const warn = Color(0xFFF0A11A);
const danger = Color(0xFFD64545);
const blue = Color(0xFF2E7AAE);
const designWidth = 430.0;
const designHeight = 932.0;
const pagePadding = 22.0;
const cardRadius = 18.0;
bool _validCylinderProductionDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final date = DateTime.tryParse(value);
  return date != null &&
      date.year >= 1900 &&
      !date.isAfter(DateTime.now()) &&
      date.toIso8601String().startsWith(value);
}

const protectedInspectionDocuments = <String>{
  'gas_work_record',
  'cylinder_work_record',
  'gas_inspection_report',
  'cylinder_inspection_report',
  'cylinder_work_record_2',
  'cylinder_inspection_report_2',
};
const inspectionPackageDocuments = <String, String>{
  'applicant_application': 'Заявка заявителя',
  'gas_work_record': 'Рабочая запись ГБО (подписи)',
  'cylinder_work_record': 'Рабочая запись баллона (подписи)',
  'gas_inspection_report': 'Отчет инспекции ГБО (подпись и печать)',
  'cylinder_inspection_report': 'Отчет инспекции баллона (подпись и печать)',
};
const secondCylinderDocumentTypes = <String>{
  'cylinder_label_2',
  'cylinder_work_record_2',
  'cylinder_inspection_report_2',
};
Map<String, String> cylinderPackageDocuments(bool two) => {
  ...inspectionPackageDocuments,
  if (two) ...{
    'cylinder_work_record': 'Рабочая запись первого баллона (подписи)',
    'cylinder_inspection_report':
        'Отчет инспекции первого баллона (подпись и печать)',
    'cylinder_work_record_2': 'Рабочая запись второго баллона (подписи)',
    'cylinder_inspection_report_2':
        'Отчет инспекции второго баллона (подпись и печать)',
  },
};
const inspectionRequiredLabels = <String, String>{
  'cylinder_label': 'фото бирки баллона',
  'cylinder_label_2': 'Фото бирки второго баллона',
  'cylinder_work_record_2': 'Рабочая запись второго баллона (подписи)',
  'cylinder_inspection_report_2':
      'Отчет инспекции второго баллона (подпись и печать)',
  'second_cylinder_serial': 'номер второго баллона',
  'vehicle_photo': 'фото автомобиля',
  'tech_passport': 'техпаспорт (фото или PDF)',
  'tech_passport_vehicle_mismatch':
      'техпаспорт для текущих VIN и государственного номера',
  ...inspectionPackageDocuments,
  'certificate_document': 'Свидетельство (рус./каз.)',
  'certificate_document_2': 'Свидетельство второго баллона (рус./каз.)',
  'gas_cylinder': 'данные баллона',
  'tech_passport_back': 'Техпаспорт — обратная сторона',
  'fuel_type': 'тип газа (СНГ или КПГ)',
  'cylinder_produced_at': 'дату выпуска баллона',
  'vehicle_owner': 'данные владельца',
};
const cylinderShapeRequiredMessage =
    'Выберите тип баллона: тороидальный либо цилиндрический';
const lawExtractTitle = 'Приказ №600 от 18 ноября 2021 года';
const independentServiceNotice =
    'ЕРСИ ГБО — независимый частный сервис. Приложение и разработчик не связаны с государственными органами, не представляют их и не предоставляют государственные услуги. Материалы о законодательстве приведены только для справки.';
final officialLawUri = Uri.parse(
  'https://www.adilet.zan.kz/rus/docs/V2100025219',
);
const lawExtractText =
    'Приказ № 600 Министра индустрии и инфраструктурного развития РК от 18 ноября 2021 года внес изменения в Правила организации и проведения обязательного технического осмотра механических транспортных средств.\n\n'
    'Данный приказ напрямую регулирует требования к автомобилям с газобаллонным оборудованием (ГБО) при прохождении техосмотра.\n\n'
    'Основные требования приказа № 600 для ГБО:\n\n'
    'Проверка герметичности: На техосмотре в обязательном порядке контролируется отсутствие утечек газа из элементов ГБО и в местах их соединений, а также целостность всей конструкции.\n\n'
    'Маркировка баллонов: Проверяется наличие четкого серийного номера и нестираемых обозначений «Сжиженный нефтяной газ» (СНГ) или «Компримированный природный газ» (КПГ) на каждом баллоне.\n\n'
    'Периодические испытания (освидетельствование): Установлено, что ГБО должно проходить периодические испытания в специализированных аккредитованных организациях. Периодичность этих испытаний должна строго совпадать со сроками освидетельствования баллонов, указанными заводом-изготовителем в паспорте (как правило, раз в 2 года для пропана).\n\n'
    'Приказ N°600 вступил в действие с 01 января 2025 г.';

void _showLawExtract(
  BuildContext context, {
  String title = lawExtractTitle,
  String text = lawExtractText,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (context) => SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        minChildSize: 0.42,
        maxChildSize: 0.92,
        builder: (context, controller) => Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: ink,
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: SingleChildScrollView(
                  controller: controller,
                  child: Column(
                    children: [
                      const _ServiceNotice(),
                      const SizedBox(height: 14),
                      Text(
                        text,
                        style: const TextStyle(
                          color: ink,
                          height: 1.45,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              _PrimaryButton(
                text: 'Закрыть',
                icon: Icons.check_rounded,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void _showInfoDialog(
  BuildContext context, {
  required String title,
  required String text,
}) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(text),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Закрыть'),
        ),
      ],
    ),
  );
}

String _normalizeKzPhone(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '';
  final digits = trimmed.replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty) return '+7';
  if (digits.startsWith('7')) return '+$digits';
  if (digits.startsWith('8')) return '+7${digits.substring(1)}';
  return '+7$digits';
}

String _normalizeCertificateNumber(String value) {
  return value.replaceAll(RegExp(r'\s+'), '').trim().toUpperCase();
}

String _dateOnly(String value) {
  if (value.trim().isEmpty) return '';
  return value.split('T').first;
}

String _todayIsoDate() {
  final now = DateTime.now();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${now.year}-${two(now.month)}-${two(now.day)}';
}

String _displayDate(String isoDate) {
  final value = _dateOnly(isoDate);
  final parts = value.split('-');
  if (parts.length == 3) return '${parts[2]}.${parts[1]}.${parts[0]}';
  return value;
}

String _plusYearsIso(String isoDate, int years) {
  final date = DateTime.tryParse(_dateOnly(isoDate));
  if (date == null) return '';
  final next = DateTime(date.year + years, date.month, date.day);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${next.year}-${two(next.month)}-${two(next.day)}';
}

String _normalizeFuelType(String value) {
  final normalized = value.trim().toUpperCase();
  if (normalized == 'LPG' ||
      normalized == 'СНГ' ||
      normalized.contains('СЖИЖ')) {
    return 'СНГ';
  }
  if (normalized == 'CNG' ||
      normalized == 'КПГ' ||
      normalized.contains('КОМПРИМ')) {
    return 'КПГ';
  }
  return '';
}

class _KzPhoneFormatter extends TextInputFormatter {
  const _KzPhoneFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final normalized = _normalizeKzPhone(newValue.text);
    return TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );
  }
}

class _PlateNumberFormatter extends TextInputFormatter {
  const _PlateNumberFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final normalized = newValue.text
        .replaceAll(RegExp(r'[^0-9a-zA-Zа-яА-Я]'), '')
        .toUpperCase();
    return TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );
  }
}

class _CertificateNumberFormatter extends TextInputFormatter {
  const _CertificateNumberFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final normalized = _normalizeCertificateNumber(newValue.text);
    return TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );
  }
}

class ResponsiveMetrics {
  const ResponsiveMetrics({
    required this.screenWidth,
    required this.screenHeight,
    required this.safeTop,
    required this.safeBottom,
  });

  factory ResponsiveMetrics.of(BuildContext context) {
    final media = MediaQuery.of(context);
    return ResponsiveMetrics(
      screenWidth: media.size.width,
      screenHeight: media.size.height,
      safeTop: media.padding.top,
      safeBottom: media.padding.bottom,
    );
  }

  final double screenWidth;
  final double screenHeight;
  final double safeTop;
  final double safeBottom;

  bool get isDesktop => screenWidth >= 900;
  bool get isCompact => screenWidth < 380;
  bool get isShort => screenHeight < 760;
  bool get isLargePhone => screenWidth >= 414;
  double get pagePadding => isDesktop
      ? 32
      : isCompact
      ? 16
      : (isLargePhone ? 22 : 20);
  double get gapS => isDesktop ? 14 : (isCompact ? 8 : 10);
  double get gapM => isDesktop ? 22 : (isCompact ? 12 : 16);
  double get gapL => isDesktop ? 32 : (isShort ? 20 : 26);
  double get headerPaddingY => isDesktop ? 20 : (isCompact ? 14 : 18);
  double get bottomNavHeight => isDesktop ? 76 : (isCompact ? 74 : 84);
  double get bottomNavMargin => isDesktop ? 16 : (isCompact ? 8 : 12);
}

const screenTitles = [
  '01. Заставка',
  '02. Выбор роли',
  '03. Вход в компанию',
  '04. Смена временного пароля',
  '05. Главная пользователя',
  '06. Поиск по VIN',
  '07. Поиск по БИН/ИИН',
  '08. Результаты поиска',
  '09. Карточка свидетельства',
  '10. Просмотр документа',
  '11. Информация по закону',
  '12. Карта организаций',
  '13. Карточка инспекционного органа',
  '14. Карточка установщика',
  '15. Главная инспекционного органа',
  '16. Инспекция: БИН/ИИН',
  '17. Инспекция: данные автомобиля',
  '18. Инспекция: данные баллона',
  '19. Инспекция: фото бирки',
  '20. Инспекция: фото с камеры',
  '21. Инспекция: фото техпаспорта',
  '22. Инспекция: срок 2 года',
  '23. Инспекция: скан свидетельства',
  '24. Инспекция: проверка данных',
  '25. Тарифы',
  '26. Способ оплаты',
  '27. Успешная оплата',
  '28. Баланс инспекционного органа',
  '29. Главная оператора',
  '30. Центр видеоконтроля НЦА',
  '31. Прямая трансляция камеры',
  '32. API интеграция камер',
  '33. Аудит видеосессии',
  '34. Управление инспекционными органами',
  '35. Блокировка инспекционного органа',
  '36. Реклама и продвижение',
  '37. Кабинет госучреждения',
  '38. Государственный просмотр реестра',
  '39. Уведомления',
  '40. Профиль и безопасность',
  '41. Детали инспекции',
];

String _absoluteFileUrl(String viewUrl) {
  if (viewUrl.isEmpty) return '';
  final uri = Uri.tryParse(viewUrl);
  if (uri != null && uri.hasScheme) return viewUrl;
  final origin = AppEnvironment.apiBaseUrl.replaceFirst(
    RegExp(r'/api/v1/?$'),
    '',
  );
  return '$origin${viewUrl.startsWith('/') ? '' : '/'}$viewUrl';
}

bool _looksLikeImageUrl(String value) {
  final lower = value.toLowerCase();
  return lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.png') ||
      lower.endsWith('.webp') ||
      lower.contains('image');
}

String _roleLabelFromCode(String roleCode) {
  return switch (roleCode) {
    'inspection_org' => 'Инспекционный орган',
    'government' => 'Контрольный орган',
    'nca' => 'Контрольный орган',
    _ => 'Проверка свидетельства',
  };
}

Future<Position?> _tryCurrentPosition({bool allowPrompt = true}) async {
  try {
    if (kIsWeb) {
      return await requestBrowserPosition(allowPrompt: allowPrompt);
    }
    if (!kIsWeb) {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return null;
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && allowPrompt) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return null;
    }
    return await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 15),
      ),
    );
  } catch (_) {
    return null;
  }
}

int _homeScreenForRoleCode(String roleCode) {
  return switch (roleCode) {
    'inspection_org' => 14,
    'operator' => 28,
    'government' => 36,
    'nca' => 36,
    _ => 4,
  };
}

class ErsiGboApp extends StatelessWidget {
  const ErsiGboApp({super.key});

  @override
  Widget build(BuildContext context) {
    return LocalizedApp(
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: green),
        scaffoldBackgroundColor: mint,
        fontFamily: 'Roboto',
      ),
      home: const ErsiDemo(),
    );
  }
}

class ErsiDemo extends StatefulWidget {
  const ErsiDemo({
    super.key,
    this.initialScreen = 0,
    this.showStepper = false,
    this.recoveryStore,
    this.repositories,
  });

  final AppRepositories? repositories;
  final int initialScreen;
  final bool showStepper;
  final InspectionRecoveryStore? recoveryStore;

  @override
  State<ErsiDemo> createState() => _ErsiDemoState();
}

class _ErsiDemoState extends State<ErsiDemo> with WidgetsBindingObserver {
  late int screen = widget.initialScreen.clamp(0, 40);
  bool _webInspectionInProgress = false;
  late final InspectionRecoveryStore _recovery =
      widget.recoveryStore ?? InspectionRecoveryStore();
  Timer? _recoveryTimer;
  bool _restoringRecovery = false;
  bool _recoveryWarningShown = false;
  bool _recoveryCompleted = false;
  String? _localDraftId;
  int _lastDraftStep = 15;
  List<InspectionRecoveryDraft> _savedDrafts = [];
  final _draftVersions = <String, int>{};
  final _draftFiles = <String, Map<String, dynamic>>{};
  Timer? _remoteDraftTimer;
  Future<void> _remoteDraftQueue = Future.value();
  bool _draftConflict = false;
  final _draftSyncErrors = <String, String>{};
  final _draftsWaitingForConnection = <String>{};
  bool _openingDraft = false;
  bool _startingInspection = false;
  int _inspectionIntent = 0;

  final _draftAuthors = <String, String>{};
  final _draftAuthorNames = <String, String>{};
  final _draftEditors = <String, String>{};
  final _releasedDraftIds = <String>{};
  final _draftAccessDeniedIds = <String>{};
  final _draftReleases = <String, Future<void>>{};
  final _draftsWaitingForOnlineClaim = <String>{};
  String? _activeEditingDraftId;
  Timer? _draftLeaseTimer;
  Timer? _draftRetryTimer;
  int _draftRetryAttempt = 0;

  String _ensureDraftToken(String owner, String id, {bool fresh = false}) {
    final token = fresh
        ? newInspectionDraftId()
        : repositories.api.draftEditorTokens[id] ??
              draftEditorToken(owner, id) ??
              newInspectionDraftId();
    repositories.api.draftEditorTokens[id] = token;
    rememberDraftEditorToken(owner, id, token);
    return token;
  }

  void _startDraftLease(String owner, String id) {
    if (_draftReleases.containsKey(id)) return;
    _activeEditingDraftId = id;
    _releasedDraftIds.remove(id);
    _draftAccessDeniedIds.remove(id);
    _draftLeaseTimer?.cancel();
    _draftLeaseTimer = Timer.periodic(const Duration(seconds: 45), (_) async {
      if (!mounted || currentUser?.id != owner || _activeEditingDraftId != id) {
        return;
      }
      if (!_openingDraft && (!_canRecover || screen < 15 || screen > 23)) {
        unawaited(_releaseDraftEditor(owner, id));
        return;
      }
      try {
        await repositories.inspections.claimDraft(id, heartbeat: true);
      } catch (error) {
        if (error is ApiException &&
            error.statusCode == 409 &&
            mounted &&
            _activeEditingDraftId == id) {
          _draftLeaseTimer?.cancel();
          if (error.code == 'DRAFT_LEASE_REQUIRED') {
            _scheduleDraftRetry(owner, id, reclaim: true);
          } else {
            _draftConflict = true;
            super.setState(() => apiState = error.message);
          }
        }
      }
    });
  }

  Future<void> _releaseDraftEditor(
    String owner,
    String id, {
    bool checkpointSaved = false,
  }) {
    return _draftReleases.putIfAbsent(
      id,
      () => _finishDraftRelease(owner, id, checkpointSaved: checkpointSaved)
          .whenComplete(() {
            _draftReleases.remove(id);
          }),
    );
  }

  Future<void> _finishDraftRelease(
    String owner,
    String id, {
    required bool checkpointSaved,
  }) async {
    if (_activeEditingDraftId == id) {
      _activeEditingDraftId = null;
      _draftLeaseTimer?.cancel();
    }
    // Capture/enqueue the final form before unlocking. No late background save
    // may renew a lease after another inspector has opened the same draft.
    if (!checkpointSaved &&
        _localDraftId == id &&
        _canRecover &&
        !_finishedDraftIds.contains(id)) {
      await _persistInspectionRecovery(immediateRemote: true);
    }
    _releasedDraftIds.add(id);
    if (_localDraftId == id) _remoteDraftTimer?.cancel();
    _remoteDraftQueue = _remoteDraftQueue.then((_) async {
      if (currentUser?.id != owner) return;
      try {
        await repositories.inspections.releaseDraft(id);
      } catch (_) {}
    });
    await _remoteDraftQueue;
  }

  bool _handleDraftPageLifecycle(bool leaving) {
    // Native phone cameras can suspend the page without ending the editor.
    // Keep both the in-memory photo flow and its server lease intact.
    if (_capturingPhoto || _checkingSelectedFile) return false;
    if (leaving) {
      final id = _activeEditingDraftId;
      if (id == null) return true;
      _draftLeaseTimer?.cancel();
      _remoteDraftTimer?.cancel();
      _recoveryTimer?.cancel();
      _activeEditingDraftId = null;
      _releasedDraftIds.add(id);
      _draftConflict = true;
    } else if (_canRecover &&
        _localDraftId != null &&
        screen >= 15 &&
        screen <= 23) {
      unawaited(_restoreDraftAfterPageReturn());
    }
    return true;
  }

  Future<void> _restoreDraftAfterPageReturn() async {
    final owner = currentUser?.id, id = _localDraftId;
    if (_openingDraft || owner == null || id == null) return;
    _openingDraft = true;
    try {
      await _remoteDraftQueue;
      if (!mounted || currentUser?.id != owner || _localDraftId != id) return;
      _ensureDraftToken(owner, id);
      await repositories.inspections.claimDraft(id);
      if (!mounted || currentUser?.id != owner || _localDraftId != id) return;
      _startDraftLease(owner, id);
      _draftConflict = false;
      // BFCache preserves the live form. Reacquire only its lease; never reload
      // fields/photos from a potentially older checkpoint over the user's work.
      await _persistInspectionRecovery(
        immediateRemote: true,
        retryRemote: true,
      );
    } catch (error) {
      if (mounted && currentUser?.id == owner && _localDraftId == id) {
        _releasedDraftIds.remove(id);
        if (isDraftTransportFailure(error) ||
            (error is ApiException && error.code == 'DRAFT_LEASE_REQUIRED')) {
          _scheduleDraftRetry(owner, id, reclaim: true);
        } else {
          super.setState(
            () => apiState = error is ApiException
                ? error.message
                : draftSyncConflictMessage,
          );
        }
      }
    } finally {
      _openingDraft = false;
    }
  }

  void _rememberInspectionNavigation() {
    final owner = currentUser?.id, id = _localDraftId;
    if (_canRecover &&
        screen >= 15 &&
        screen <= 23 &&
        owner != null &&
        id != null) {
      setActiveInspectionDraft(owner, id);
    } else {
      clearActiveInspectionDraft();
      final editing = _activeEditingDraftId;
      if (editing != null && owner != null) {
        unawaited(_releaseDraftEditor(owner, editing));
      }
    }
  }

  int? _correctionReturnStep;
  bool _lastDraftLocalSaveOk = true;

  bool get _canRecover =>
      !_recoveryCompleted &&
      (kIsWeb || widget.recoveryStore != null) &&
      currentUser != null &&
      _roleCode == 'inspection_org' &&
      !_isQualityControl &&
      !_isInspectionManager &&
      !_editingQualityInspection;
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (!_restoringRecovery &&
        !_checkingSelectedFile &&
        !_capturingPhoto &&
        _canRecover &&
        screen >= 15 &&
        screen <= 23) {
      _recoveryTimer?.cancel();
      _recoveryTimer = Timer(
        const Duration(milliseconds: 300),
        () => unawaited(_persistInspectionRecovery()),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      unawaited(_persistInspectionRecovery());
    }
  }

  int? _webPreviousScreen;
  late final AppRepositories repositories =
      widget.repositories ?? AppRepositories.current();
  String sessionNotice = "";
  String controlRoleCode = 'nca';
  String vinQuery = '';
  String authPhone = '';
  String authBin = '';
  String authPassword = '';
  String newPassword = '';
  String confirmPassword = '';
  String? passwordChangeToken;
  String lastSearchQuery = '';
  String inspectionCertificateNumber = '';
  String ownerId = '';
  String ownerName = '';
  String ownerPhone = '';
  String ownerAddress = '';
  bool _ownerNextBusy = false;
  String ownerKind = 'Физическое лицо';
  String inspectionIssuedAt = _todayIsoDate();
  String vehiclePlate = '';
  String vehicleVin = '';
  String vehicleMakeModel = '';
  String vehicleYear = '';
  String vehicleColor = '';
  String cylinderNumber = '';
  bool usesTwoCylinders = false;
  String secondCylinderNumber = '';
  Map<String, String> secondCylinderValues = {};
  Map<String, dynamic>? get _secondCylinderPayload => !usesTwoCylinders
      ? null
      : {
          ...secondCylinderValues,
          'volumeLiters':
              int.tryParse(secondCylinderValues['volumeLiters'] ?? '') ?? 0,
        };
  List<String> get _missingSecondCylinderFields => !usesTwoCylinders
      ? []
      : [
          if ((secondCylinderValues['manufacturer'] ?? '').trim().isEmpty)
            'производитель второго баллона',
          if ((int.tryParse(secondCylinderValues['volumeLiters'] ?? '') ?? 0) <=
              0)
            'объем второго баллона',
          if (!const [
            'Тороидальный',
            'Цилиндрический',
          ].contains(secondCylinderValues['shape']))
            'тип второго баллона',
          if (!_validCylinderProductionDate(
            secondCylinderValues['producedAt'] ?? '',
          ))
            'дату выпуска второго баллона',
        ];
  Map<String, String> get _inspectionPackageDocuments =>
      cylinderPackageDocuments(usesTwoCylinders);

  void _setTwoCylinders(bool value) {
    setState(() {
      usesTwoCylinders = value;
      if (!value) {
        secondCylinderNumber = '';
        secondCylinderValues = {};
      }
      _resetSecondCylinderDocuments();
    });
  }

  void _resetSecondCylinderDocuments() {
    packageDocumentPositions = {...packageDocumentPositions}
      ..removeWhere((key, _) => secondCylinderDocumentTypes.contains(key));
    packageDocumentNames = {...packageDocumentNames}
      ..removeWhere((key, _) => secondCylinderDocumentTypes.contains(key));
    packageDocumentBytes = {...packageDocumentBytes}
      ..removeWhere((key, _) => secondCylinderDocumentTypes.contains(key));
    packageDocumentUploaded = {...packageDocumentUploaded}
      ..removeWhere((key, _) => secondCylinderDocumentTypes.contains(key));
  }

  String cylinderMaker = '';
  String cylinderVolume = '';
  String cylinderProductionDate = '';
  String cylinderFuel = '';
  String reducerName = '';
  String controlUnitName = '';
  String cylinderShape = '';
  String publicPlateNumber = '';
  String publicVinLast3 = '';
  String? draftVehicleId;
  String? draftInspectionId;
  RegistryVehicle? publicCertificateResult;
  RegistryVehicle? selectedRegistryVehicle;
  bool publicCertificateSearched = false;
  bool publicCertificateChecking = false;
  String? cylinderPhotoName;
  List<int>? cylinderPhotoBytes;
  Position? cylinderPhotoPosition;
  bool cylinderPhotoUploaded = false;
  String? vehiclePhotoName;
  List<int>? vehiclePhotoBytes;
  Position? vehiclePhotoPosition;
  bool vehiclePhotoUploaded = false;
  String? techPassportPhotoName;
  List<int>? techPassportPhotoBytes;
  Position? techPassportPhotoPosition;
  bool techPassportPhotoUploaded = false;
  String? documentFileName;
  bool qualityConfirmed = false;
  bool qualityBusy = false;
  bool _inspectionSubmitting = false;
  bool _checkingSelectedFile = false;
  bool _capturingPhoto = false;
  final Map<String, String> _photoReviewNotices = {};
  Map<String, String> packageDocumentNames = const {};
  Map<String, List<int>> packageDocumentBytes = const {};
  Map<String, Position> packageDocumentPositions = const {};
  Map<String, bool> packageDocumentUploaded = const {};
  bool protectedInspectionPhotosLocked = false;
  AppUser? currentUser;
  String role = 'Проверка свидетельства';
  String apiState = AppEnvironment.isDemo ? 'Demo data' : 'API connecting';
  List<RegistryVehicle> registryResults = const [];
  List<RegistryVehicle> controlCertificates = const [];
  String controlPlateNumber = '';
  String controlVinLast3 = '';
  String controlDateFrom = '';
  String controlDateTo = '';
  List<AppNotification> notifications = const [];
  List<ViewHistoryItem> viewHistory = const [];
  List<OrganizationSummary> organizations = const [];
  List<AppBanner> banners = const [];
  List<String> reducerOptions = const [];
  List<String> controlUnitOptions = const [];
  List<String> cylinderMakerOptions = const [];
  String legalTitle = lawExtractTitle;
  String legalExcerpt =
      'Приказ Министра индустрии и инфраструктурного развития РК внес изменения в правила обязательного технического осмотра механических транспортных средств.';
  String legalBody = lawExtractText;
  List<InspectionSummary> myInspections = const [];
  InspectionSummary? selectedInspection;
  OrganizationMemberSummary? selectedEmployee;
  String employeeActivityDateFrom = '';
  String employeeActivityDateTo = '';
  final List<int> _history = [];
  bool promoted = true;
  bool authBusy = false;
  bool bootstrapping = true;

  Timer? _qualityQueueTimer;
  Timer? _sessionRestoreRetry;
  bool _sessionRestorePending = false;
  bool _initialDataLoading = false;

  void _retrySessionRestore() {
    if (!mounted || !_sessionRestorePending || _initialDataLoading) return;
    _sessionRestoreRetry?.cancel();
    unawaited(_loadInitialData());
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    repositories.onSessionInvalidated = _onSessionInvalidated;
    configureWebUpdates(_handleWebUpdate);
    configureDraftPageLifecycle(_handleDraftPageLifecycle);
    _loadInitialData();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recoveryTimer?.cancel();
    _remoteDraftTimer?.cancel();
    _qualityQueueTimer?.cancel();
    _sessionRestoreRetry?.cancel();
    _draftLeaseTimer?.cancel();
    _draftRetryTimer?.cancel();
    repositories.onSessionInvalidated = null;
    configureWebUpdates(null);
    configureDraftPageLifecycle(null);
    setWebPushAvailable(false);
    super.dispose();
  }

  Future<Map<String, dynamic>> _handleWebUpdate(
    String action,
    Map<String, dynamic> payload,
  ) async {
    if (!mounted) return {'ok': false};
    if (action == 'release-current') {
      setState(() => apiState = 'Установлена актуальная версия сайта');
      return {'ok': true};
    }
    if (action == 'save') {
      if (bootstrapping ||
          authBusy ||
          _capturingPhoto ||
          _checkingSelectedFile ||
          _openingDraft ||
          _inspectionSubmitting ||
          qualityBusy ||
          _editingQualityInspection ||
          screen == 3 ||
          screen == 40 ||
          (screen == 2 && authPassword.isNotEmpty) ||
          Navigator.of(context).canPop()) {
        return {'ok': false};
      }
      if (_canRecover &&
          (_localDraftId != null || (screen >= 15 && screen <= 23))) {
        final owner = currentUser!.id;
        await _persistInspectionRecovery();
        final id = _localDraftId;
        _remoteDraftTimer?.cancel();
        if (kIsWeb) _queueDraftSync(owner, _inspectionRecoverySnapshot());
        try {
          await _remoteDraftQueue.timeout(const Duration(seconds: 20));
        } catch (_) {}
        return {
          'ok':
              mounted &&
              currentUser?.id == owner &&
              _localDraftId == id &&
              id != null &&
              _fullySyncedDraftIds.contains(id),
        };
      }
      return {'ok': !(screen >= 15 && screen <= 23)};
    }
    if (currentUser == null || bootstrapping || screen < 4) {
      return {'ok': false};
    }
    if (action == 'push-status') {
      return {
        'ok': true,
        ...await repositories.api.getJson('/notifications/push'),
      };
    }
    if (action == 'push-subscribe') {
      return repositories.api.postJson('/notifications/push', payload);
    }
    if (action == 'push-unsubscribe') {
      return repositories.api.postJson(
        '/notifications/push/unsubscribe',
        payload,
      );
    }
    return {'ok': false};
  }

  void _forgetDraftAccount() {
    final owner = currentUser?.id, editing = _activeEditingDraftId;
    if (owner != null && editing != null) {
      unawaited(_releaseDraftEditor(owner, editing));
    }
    _draftLeaseTimer?.cancel();
    _activeEditingDraftId = null;
    _inspectionIntent++;
    clearActiveInspectionDraft();
    _remoteDraftTimer?.cancel();
    _draftRetryTimer?.cancel();
    _recoveryTimer?.cancel();
    _localDraftId = null;
    _savedDrafts = [];
    _pendingDraftPhotos.clear();
    _draftWriteAcknowledgements.clear();
    _queuedDraftGenerations.clear();
    _draftVersions.clear();
    _draftFiles.clear();
    _draftFieldJson.clear();
    _remoteDraftIds.clear();
    _draftsWaitingForOnlineClaim.clear();
    _draftsWaitingForConnection.clear();
    _draftAccessDeniedIds.clear();
    _fullySyncedDraftIds.clear();
    _draftConflict = false;
    _openingDraft = false;
    _correctionReturnStep = null;
    _inspectionLocation = _newInspectionLocation();
  }

  void _onSessionInvalidated() {
    if (!mounted) return;
    unawaited(_persistInspectionRecovery());
    setState(() {
      authPhone = currentUser?.phone ?? authPhone;
      _forgetDraftAccount();
      currentUser = null;
      authPassword = '';
      passwordChangeToken = null;
      newPassword = '';
      confirmPassword = '';
      myInspections = const [];
      selectedInspection = null;
      selectedEmployee = null;
      controlCertificates = const [];
      organizations = const [];
      notifications = const [];
      viewHistory = const [];
      _history.clear();
      screen = 2;
      sessionNotice =
          'Сеанс завершён. Войдите повторно. После входа с временным паролем потребуется установить собственный пароль.';
    });
  }

  InspectionRecoverySnapshot _inspectionRecoverySnapshot() =>
      InspectionRecoverySnapshot(
        fields: {
          'screen': screen >= 15 && screen <= 23 ? screen : _lastDraftStep,
          'localDraftId': _localDraftId,
          'remoteVersion': _localDraftId == null
              ? 0
              : _draftVersions[_localDraftId] ?? 0,
          'organizationId': _currentInspectionOrganization?.id,
          'inspectionCertificateNumber': inspectionCertificateNumber,
          'ownerId': ownerId,
          'ownerName': ownerName,
          'correctionReturnStep': _correctionReturnStep,
          'inspectionPosition': inspectionPositionJson(
            _inspectionLocation.position,
          ),
          'inspectionAddress': _inspectionLocation.address,
          'ownerPhone': ownerPhone,
          'ownerAddress': ownerAddress,
          'ownerKind': ownerKind,
          'inspectionIssuedAt': inspectionIssuedAt,
          'vehiclePlate': vehiclePlate,
          'vehicleVin': vehicleVin,
          'vehicleMakeModel': vehicleMakeModel,
          'vehicleYear': vehicleYear,
          'vehicleColor': vehicleColor,
          'cylinderNumber': cylinderNumber,
          'secondCylinderNumber': secondCylinderNumber,
          'cylinderMaker': cylinderMaker,
          'cylinderVolume': cylinderVolume,
          'cylinderProductionDate': cylinderProductionDate,
          'cylinderFuel': cylinderFuel,
          'reducerName': reducerName,
          'controlUnitName': controlUnitName,
          'cylinderShape': cylinderShape,
          'draftVehicleId': draftVehicleId,
          'draftInspectionId': draftInspectionId,
          'cylinderPhotoName': cylinderPhotoName,
          'vehiclePhotoName': vehiclePhotoName,
          'techPassportPhotoName': techPassportPhotoName,
          'documentFileName': documentFileName,
          'usesTwoCylinders': usesTwoCylinders,
          'cylinderPhotoUploaded': cylinderPhotoUploaded,
          'vehiclePhotoUploaded': vehiclePhotoUploaded,
          'techPassportPhotoUploaded': techPassportPhotoUploaded,
          'protectedInspectionPhotosLocked': protectedInspectionPhotosLocked,
          'secondCylinderValues': {...secondCylinderValues},
          'packageDocumentNames': {...packageDocumentNames},
          'packageDocumentUploaded': {...packageDocumentUploaded},
          'photoReviewNotices': {..._photoReviewNotices},
          'cylinderPhotoPosition': inspectionPositionJson(
            cylinderPhotoPosition,
          ),
          'vehiclePhotoPosition': inspectionPositionJson(vehiclePhotoPosition),
          'techPassportPhotoPosition': inspectionPositionJson(
            techPassportPhotoPosition,
          ),
          'packageDocumentPositions': {
            for (final e in packageDocumentPositions.entries)
              if (inspectionPositionJson(e.value) != null)
                e.key: inspectionPositionJson(e.value),
          },
        },
        files: {
          'primary_cylinder': ?cylinderPhotoBytes,
          'primary_vehicle': ?vehiclePhotoBytes,
          'primary_tech': ?techPassportPhotoBytes,
          ...packageDocumentBytes,
        },
      );

  Future<void> _persistInspectionRecovery({
    bool immediateRemote = false,
    bool retryRemote = false,
  }) async {
    if (!_canRecover ||
        _restoringRecovery ||
        (_localDraftId == null && (screen < 15 || screen > 23))) {
      return;
    }
    _recoveryTimer?.cancel();
    _localDraftId ??= newInspectionDraftId();
    if (screen >= 15 && screen <= 23) _lastDraftStep = screen;
    final owner = currentUser!.id;
    if (screen >= 15 && screen <= 23) {
      setActiveInspectionDraft(owner, _localDraftId!);
    }
    final snapshot = _inspectionRecoverySnapshot();
    final id = _localDraftId!;
    _snapshotGenerations[snapshot] = _draftGenerations[id] =
        (_draftGenerations[id] ?? 0) + 1;
    _fullySyncedDraftIds.remove(id);
    _lastDraftLocalSaveOk = false;
    try {
      await _recovery.save(owner, snapshot);
      if (!mounted || currentUser?.id != owner) return;
      if (_localDraftId == id) {
        _lastDraftLocalSaveOk = true;
        _remoteDraftTimer?.cancel();
      }
      if (kIsWeb) {
        _queueDraftSync(owner, snapshot, retry: retryRemote);
      }
      if (screen < 15 || screen > 23) unawaited(_loadSavedDrafts());
    } catch (_) {
      if (kIsWeb) _queueDraftSync(owner, snapshot, retry: retryRemote);
      if (mounted &&
          currentUser?.id == owner &&
          _localDraftId == id &&
          !_recoveryWarningShown) {
        _recoveryWarningShown = true;
        setState(
          () => apiState =
              'Не удалось сохранить восстановление формы на телефоне. Не закрывайте страницу до отправки инспекции.',
        );
      }
    }
  }

  final _pendingDraftPhotos = <String, PickedLocalFile>{};
  final _draftHashes = Expando<String>();
  final _draftFieldJson = <String, String>{};
  final _remoteDraftIds = <String>{};
  final _finishedDraftIds = <String>{};
  final _fullySyncedDraftIds = <String>{};
  final _draftGenerations = <String, int>{};
  final _snapshotGenerations = Expando<int>();
  final _queuedDraftGenerations = DraftCheckpointGenerations();
  final _photoChecks = DraftPhotoSingleFlight();
  final _draftWriteAcknowledgements = DraftWriteAcknowledgements();

  void _queueDraftSync(
    String owner,
    InspectionRecoverySnapshot snapshot, {
    bool retry = false,
  }) {
    if (!kIsWeb ||
        _checkingSelectedFile ||
        (_draftConflict && !retry) ||
        (!retry &&
            _draftAccessDeniedIds.contains(snapshot.fields['localDraftId'])) ||
        _releasedDraftIds.contains(snapshot.fields["localDraftId"])) {
      return;
    }
    final queuedId = snapshot.fields['localDraftId'] as String?;
    final generation = _snapshotGenerations[snapshot] ??=
        _draftGenerations[queuedId] ?? 0;
    if (queuedId != null &&
        !_queuedDraftGenerations.observe(queuedId, generation)) {
      return;
    }
    _remoteDraftQueue = _remoteDraftQueue.then((_) async {
      // Coalesce queued edits during slow uploads/outages. The last full
      // snapshot includes all fields and originals; do not replay old forms.
      if (queuedId != null &&
          !_queuedDraftGenerations.isCurrent(queuedId, generation)) {
        return;
      }
      if (!mounted ||
          currentUser?.id != owner ||
          (_draftConflict && !retry) ||
          (!retry && _draftAccessDeniedIds.contains(queuedId))) {
        return;
      }
      final f = {...snapshot.fields}..remove('remoteVersion');
      final id = f['localDraftId'] as String?;
      final org = f['organizationId'] as String?;
      if (id == null || org == null || _finishedDraftIds.contains(id)) return;
      _ensureDraftToken(owner, id);
      _snapshotGenerations[snapshot] ??= _draftGenerations[id] ?? 0;
      final checksums = <String, String>{
        for (final file in snapshot.files.entries)
          if (file.key != 'applicant_questionnaire')
            file.key: _draftHashes[file.value] ??= sha256
                .convert(file.value)
                .toString(),
      };
      Future<Map<String, dynamic>> writeSafely(
        int version,
        Future<Map<String, dynamic>> Function(int) write, {
        String? photoType,
      }) {
        return _draftWriteAcknowledgements.run(
          (owner, org, id, photoType),
          (readFirst) => recoverDraftWrite(
            readBeforeWrite: readFirst,
            write: (expected) {
              if (!mounted || currentUser?.id != owner) {
                throw const ApiException(403, 'Заполнение инспекции прервано');
              }
              return write(expected);
            },
            onMismatch: ClientTelemetry.recordDraftMismatch,
            read: () {
              if (!mounted || currentUser?.id != owner) {
                throw const ApiException(403, 'Заполнение инспекции прервано');
              }
              return repositories.inspections.draft(id);
            },
            id: id,
            owner: _draftAuthors[id] ?? owner,
            organizationId: org,
            version: version,
            fields: f,
            photoChecksums: checksums,
            knownPhotoChecksums: {
              for (final entry in (_draftFiles[id] ?? {}).entries)
                if (entry.value is Map && entry.value['checksum'] is String)
                  entry.key: entry.value['checksum'] as String,
            },
            knownFields: _draftFieldJson[id] == null
                ? null
                : Map<String, dynamic>.from(
                    jsonDecode(_draftFieldJson[id]!) as Map,
                  ),
            photoType: photoType,
          ),
        );
      }

      try {
        var version =
            _draftVersions[id] ??
            (snapshot.fields['remoteVersion'] as num?)?.toInt() ??
            0;
        if (_draftsWaitingForOnlineClaim.contains(id)) {
          final claim = await repositories.inspections.claimDraft(id);
          if (!mounted || currentUser?.id != owner) return;
          if (claim['version'] != version) {
            // Do not overwrite a newer shared checkpoint after editing offline.
            // The local snapshot remains available on this device.
            try {
              await repositories.inspections.releaseDraft(id);
            } catch (_) {}
            throw const ApiException(409, draftSyncConflictMessage);
          }
          _draftAuthors[id] = claim['userId'] as String? ?? owner;
          _draftFiles[id] = Map<String, dynamic>.from(
            claim['files'] as Map? ?? {},
          );
          _draftFieldJson[id] = jsonEncode(claim['fields']);
          _draftsWaitingForOnlineClaim.remove(id);
          if (_localDraftId == id && screen >= 15 && screen <= 23) {
            _startDraftLease(owner, id);
          }
        }
        final encoded = jsonEncode(f);
        Map<String, dynamic>? record;
        if (_draftFieldJson[id] != encoded || version == 0) {
          record = await writeSafely(
            version,
            (expected) =>
                repositories.inspections.saveDraft(id, org, expected, f),
          );
          if (!mounted || currentUser?.id != owner) return;
          version = (record['version'] as num).toInt();
          _draftVersions[id] = version;
          _draftFieldJson[id] = encoded;
          _remoteDraftIds.add(id);
          if (_localDraftId == id &&
              screen >= 15 &&
              screen <= 23 &&
              !_releasedDraftIds.contains(id)) {
            _startDraftLease(owner, id);
          }
          _draftFiles[id] = Map<String, dynamic>.from(
            record['files'] as Map? ?? {},
          );
        }
        for (final file in snapshot.files.entries) {
          if (file.key == 'applicant_questionnaire') continue;
          if (!mounted || currentUser?.id != owner) return;
          final checksum = _draftHashes[file.value] ??= sha256
              .convert(file.value)
              .toString();
          if ((_draftFiles[id]?[file.key] as Map?)?['checksum'] == checksum) {
            continue;
          }
          final name = switch (file.key) {
            'primary_cylinder' => f['cylinderPhotoName'],
            'primary_vehicle' => f['vehiclePhotoName'],
            'primary_tech' => f['techPassportPhotoName'],
            _ => (f['packageDocumentNames'] as Map?)?[file.key],
          };
          record = await writeSafely(
            version,
            (expected) => repositories.inspections.saveDraftFile(
              id,
              file.key,
              expected,
              name as String? ?? file.key,
              file.value,
            ),
            photoType: file.key,
          );
          if (!mounted || currentUser?.id != owner) return;
          version = (record['version'] as num).toInt();
          _draftVersions[id] = version;
          _draftFiles[id] = Map<String, dynamic>.from(
            record['files'] as Map? ?? {},
          );
        }
        if (mounted && currentUser?.id == owner) {
          await _recovery.markVersion(
            owner,
            id,
            version,
            fields: snapshot.fields,
            files: snapshot.files,
          );
          if (_localDraftId == id) {
            _draftRetryAttempt = 0;
            _draftRetryTimer?.cancel();
            _draftConflict = false;
          }
          _draftAccessDeniedIds.remove(id);
          final previousError = _draftSyncErrors.remove(id);
          _draftsWaitingForConnection.remove(id);
          if (_localDraftId == id &&
              previousError != null &&
              apiState == previousError) {
            super.setState(() => apiState = '');
          }
          if (_snapshotGenerations[snapshot] == _draftGenerations[id]) {
            _fullySyncedDraftIds.add(id);
          }
          if (screen < 15 || screen > 23) await _loadSavedDrafts();
        }
      } catch (error) {
        if (mounted &&
            currentUser?.id == owner &&
            error is ApiException &&
            error.statusCode == 403) {
          _draftAccessDeniedIds.add(id);
        }
        if (mounted && currentUser?.id == owner && _localDraftId == id) {
          if (isDraftTransportFailure(error)) {
            _draftsWaitingForConnection.add(id);
          } else {
            _draftsWaitingForConnection.remove(id);
          }
          final message = error is ApiException
              ? (error.statusCode == 409
                    ? (error.code != null
                          ? error.message
                          : draftSyncConflictMessage)
                    : error.message)
              : 'Черновик сохранён на телефоне. Пока не удалось сохранить его на сервере.';
          _draftSyncErrors[id] = message;
          final transient = isDraftTransportFailure(error);
          final expiredLease =
              error is ApiException && error.code == 'DRAFT_LEASE_REQUIRED';
          if (transient || expiredLease) {
            _scheduleDraftRetry(owner, id, reclaim: expiredLease);
          } else {
            super.setState(() => apiState = message);
            if (error is ApiException &&
                (error.statusCode == 403 || error.statusCode == 409)) {
              // Permission and genuine revision refusals are not transport
              // failures. Preserve local recovery and stop background writes
              // until the inspector explicitly retries or reopens the draft.
              _draftConflict = true;
              _draftRetryTimer?.cancel();
              if (error.statusCode == 403) _draftLeaseTimer?.cancel();
            }
          }
        }
      }
    });
  }

  void _scheduleDraftRetry(String owner, String id, {bool reclaim = false}) {
    _draftRetryTimer?.cancel();
    final seconds = [3, 8, 15, 30][_draftRetryAttempt.clamp(0, 3)];
    _draftRetryAttempt++;
    _draftRetryTimer = Timer(Duration(seconds: seconds), () async {
      if (!mounted ||
          currentUser?.id != owner ||
          _localDraftId != id ||
          !_canRecover ||
          screen < 15 ||
          screen > 23 ||
          _releasedDraftIds.contains(id) ||
          _finishedDraftIds.contains(id)) {
        return;
      }
      if (_capturingPhoto || _checkingSelectedFile || _openingDraft) {
        _scheduleDraftRetry(owner, id, reclaim: reclaim);
        return;
      }
      if (reclaim) {
        try {
          // Claim respects another editor's lease. Never replace the form.
          await repositories.inspections.claimDraft(id);
          if (!mounted || currentUser?.id != owner || _localDraftId != id) {
            return;
          }
          _startDraftLease(owner, id);
        } catch (error) {
          if (isDraftTransportFailure(error)) {
            _scheduleDraftRetry(owner, id, reclaim: true);
          } else if (mounted && _localDraftId == id) {
            _draftConflict = true;
            super.setState(
              () => apiState = error is ApiException
                  ? error.message
                  : draftSyncConflictMessage,
            );
          }
          return;
        }
      }
      await _persistInspectionRecovery(
        immediateRemote: true,
        retryRemote: true,
      );
    });
  }

  Future<void> _loadSavedDrafts() async {
    if (!_canRecover) return;
    final owner = currentUser!.id, org = _currentInspectionOrganization?.id;
    final merged = <String, InspectionRecoveryDraft>{};
    try {
      for (final d in await _recovery.list(owner)) {
        if (d.fields['organizationId'] == org) merged[d.id] = d;
      }
    } catch (_) {}
    if (kIsWeb) {
      try {
        for (final row in await repositories.inspections.listDrafts()) {
          if (row['organizationId'] != org) continue;
          final id = row['id'] as String;
          _draftAuthors[id] = row['userId'] as String? ?? owner;
          _draftAuthorNames[id] = row['authorName'] as String? ?? '';
          if (row['locked'] == true) {
            _draftEditors[id] = row['editorName'] as String? ?? '';
          } else {
            _draftEditors.remove(id);
          }
          _remoteDraftIds.add(id);
          final fields = Map<String, dynamic>.from(row['fields'] as Map)
            ..['remoteVersion'] = row['version'];
          // Keep a newer, unsynced local copy visible instead of overwriting it.
          final local = merged[id];
          if (local == null &&
              _remoteFilesComplete(
                fields,
                Map<String, dynamic>.from(row['files'] as Map? ?? {}),
              )) {
            _fullySyncedDraftIds.add(id);
          }
          if (local == null ||
              DateTime.tryParse(
                    local.savedAt,
                  )?.isAfter(DateTime.parse(row['updatedAt'] as String)) !=
                  true) {
            merged[id] = InspectionRecoveryDraft(
              id: id,
              fields: fields,
              savedAt: row['updatedAt'] as String,
            );
          }
        }
      } catch (_) {}
    }
    if (!mounted || currentUser?.id != owner) return;
    final sent = myInspections
        .where((item) => qualityInspectionStatuses.contains(item.status))
        .map((item) => item.id)
        .toSet();
    merged.removeWhere(
      (id, draft) =>
          _finishedDraftIds.contains(id) ||
          sent.contains(draft.fields['draftInspectionId']),
    );
    setState(
      () =>
          _savedDrafts = merged.values.toList()
            ..sort((a, b) => b.savedAt.compareTo(a.savedAt)),
    );
  }

  bool _hasServerDraftCheckpoint(String id, Map<String, dynamic>? fields) {
    if (_remoteDraftIds.contains(id)) return true;
    final version = fields?['remoteVersion'];
    // The organization list is capped. A server-acknowledged local revision
    // can still be resumed even when newer drafts pushed it out of that list.
    return version is num &&
        version > 0 &&
        fields?['organizationId'] == _currentInspectionOrganization?.id &&
        RegExp(
          r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
        ).hasMatch(id);
  }

  Future<InspectionRecoverySnapshot> _mergeRecoveredDraft(
    String owner,
    String id,
    InspectionRecoverySnapshot local,
    Map<String, dynamic> record,
  ) async {
    final merged = mergeDraftRecovery(local, record);
    if (merged == null) throw _draftRestoreConflict;
    final files = {...merged.files};
    for (final type in (record['files'] as Map? ?? {}).keys) {
      if (type != 'applicant_questionnaire' && !files.containsKey(type)) {
        files[type as String] = await repositories.inspections.draftFile(
          id,
          type,
        );
      }
    }
    final snapshot = InspectionRecoverySnapshot(
      fields: merged.fields,
      files: files,
      acknowledgedFields: merged.acknowledgedFields,
      pendingPhotos: local.pendingPhotos,
    );
    await _recovery.save(owner, snapshot);
    return snapshot;
  }

  Future<void> _resumeSavedDraft(InspectionRecoveryDraft draft) async {
    if (!_canRecover || _openingDraft) return;
    final owner = currentUser!.id;
    final intent = ++_inspectionIntent;
    if (_localDraftId != null && !_recoveryCompleted) {
      await _persistInspectionRecovery();
    }
    final editing = _activeEditingDraftId;
    if (editing != null && editing != draft.id) {
      await _releaseDraftEditor(owner, editing);
    }
    _remoteDraftTimer?.cancel();
    await _remoteDraftQueue;
    if (!mounted || currentUser?.id != owner || intent != _inspectionIntent) {
      return;
    }
    await _draftReleases[draft.id];
    if (!mounted || currentUser?.id != owner || intent != _inspectionIntent) {
      return;
    }
    _releasedDraftIds.remove(draft.id);
    _openingDraft = true;
    setState(() => apiState = 'Загрузка черновика');
    try {
      final local = await _recovery.readDraft(owner, draft.id);
      if (!mounted || currentUser?.id != owner || intent != _inspectionIntent) {
        return;
      }
      var localOnly = false;
      try {
        if (kIsWeb && _hasServerDraftCheckpoint(draft.id, local?.fields)) {
          final editorToken = _ensureDraftToken(owner, draft.id, fresh: true);
          final record = await repositories.inspections.claimDraft(
            draft.id,
            takeoverOwn: true,
          );
          if (!mounted ||
              currentUser?.id != owner ||
              intent != _inspectionIntent) {
            await repositories.inspections.releaseDraft(
              draft.id,
              editorToken: editorToken,
            );
            return;
          }
          _remoteDraftIds.add(draft.id);
          _draftAuthors[draft.id] = record['userId'] as String? ?? owner;
          final version = (record['version'] as num).toInt();
          final remoteFiles = Map<String, dynamic>.from(
            record['files'] as Map? ?? {},
          );
          _draftFiles[draft.id] = remoteFiles;
          _draftFieldJson[draft.id] = jsonEncode(record['fields']);
          final choice = draftRestoreChoice(local, record);
          if (choice == DraftRestoreChoice.conflict) {
            await repositories.inspections.releaseDraft(
              draft.id,
              editorToken: editorToken,
            );
            throw _draftRestoreConflict;
          }
          if (choice == DraftRestoreChoice.merge && local != null) {
            await _mergeRecoveredDraft(owner, draft.id, local, record);
          }
          if (choice == DraftRestoreChoice.local && local != null) {
            await _recovery.markVersion(owner, draft.id, version);
          }
          if (choice == DraftRestoreChoice.server) {
            final fields = Map<String, dynamic>.from(record['fields'] as Map)
              ..['remoteVersion'] = version;
            _restoreStagedPhotoNames(fields, remoteFiles);
            final files = <String, List<int>>{};
            for (final type in remoteFiles.keys) {
              if (type == 'applicant_questionnaire') continue;
              files[type] = await repositories.inspections.draftFile(
                draft.id,
                type,
              );
            }
            if (!mounted ||
                currentUser?.id != owner ||
                intent != _inspectionIntent) {
              await repositories.inspections.releaseDraft(
                draft.id,
                editorToken: editorToken,
              );
              return;
            }
            await _recovery.save(
              owner,
              InspectionRecoverySnapshot(
                fields: fields,
                files: files,
                pendingPhotos: local?.pendingPhotos ?? const {},
              ),
            );
            await _recovery.markVersion(
              owner,
              draft.id,
              version,
              fields: fields,
              files: files,
            );
          }
          if (!mounted ||
              currentUser?.id != owner ||
              intent != _inspectionIntent) {
            await repositories.inspections.releaseDraft(
              draft.id,
              editorToken: editorToken,
            );
            return;
          }
          _draftVersions[draft.id] = version;
          _startDraftLease(owner, draft.id);
        }
      } catch (error) {
        if (!kIsWeb ||
            local == null ||
            local.fields['organizationId'] !=
                _currentInspectionOrganization?.id ||
            !isDraftTransportFailure(error)) {
          rethrow;
        }
        localOnly = true;
      }
      _recoveryCompleted = false;
      if (!await _restoreInspectionRecovery(
        draftId: draft.id,
        intent: intent,
        localOnly: localOnly,
      )) {
        throw StateError('Черновик недоступен');
      }
      // This was an explicit open, not a background retry. The restore has
      // checked the signed-in owner and active organization before showing it.
      _draftAccessDeniedIds.remove(draft.id);
    } catch (error) {
      if (mounted && currentUser?.id == owner && intent == _inspectionIntent) {
        final editing = _activeEditingDraftId;
        if (editing == draft.id) {
          _activeEditingDraftId = null;
          _draftLeaseTimer?.cancel();
          unawaited(repositories.inspections.releaseDraft(draft.id));
        }
        setState(
          () => apiState = error is ApiException
              ? error.message
              : 'Не удалось открыть черновик. Повторите попытку.',
        );
      }
    } finally {
      if (intent == _inspectionIntent) _openingDraft = false;
    }
  }

  void _restoreStagedPhotoNames(
    Map<String, dynamic> fields,
    Map<String, dynamic> files,
  ) {
    for (final pair in [
      ('primary_cylinder', 'cylinderPhotoName'),
      ('primary_vehicle', 'vehiclePhotoName'),
      ('primary_tech', 'techPassportPhotoName'),
    ]) {
      final file = files[pair.$1];
      if ((fields[pair.$2] as String?)?.isNotEmpty != true &&
          file is Map &&
          file['name'] is String) {
        fields[pair.$2] = file['name'];
      }
    }
    final names = Map<String, dynamic>.from(
      fields['packageDocumentNames'] as Map? ?? {},
    );
    for (final entry in files.entries) {
      if (!entry.key.startsWith('primary_') &&
          entry.key != 'applicant_questionnaire' &&
          (names[entry.key] as String?)?.isNotEmpty != true &&
          entry.value is Map &&
          entry.value['name'] is String) {
        names[entry.key] = entry.value['name'];
      }
    }
    fields['packageDocumentNames'] = names;
  }

  bool _remoteFilesComplete(
    Map<String, dynamic> fields,
    Map<String, dynamic> files,
  ) {
    final linked =
        fields['draftInspectionId'] is String &&
        (fields['draftInspectionId'] as String).isNotEmpty;
    for (final pair in [
      ('primary_cylinder', 'cylinderPhotoName', 'cylinderPhotoUploaded'),
      ('primary_vehicle', 'vehiclePhotoName', 'vehiclePhotoUploaded'),
      ('primary_tech', 'techPassportPhotoName', 'techPassportPhotoUploaded'),
    ]) {
      if ((fields[pair.$2] as String?)?.isNotEmpty == true &&
          !files.containsKey(pair.$1) &&
          !(linked && fields[pair.$3] == true)) {
        return false;
      }
    }
    final uploaded = fields['packageDocumentUploaded'] as Map? ?? {};
    for (final type in (fields['packageDocumentNames'] as Map? ?? {}).keys) {
      if (type == 'applicant_questionnaire') continue;
      if (!files.containsKey(type) && !(linked && uploaded[type] == true)) {
        return false;
      }
    }
    // Existing inspection attachments are loaded through the owned business
    // record on resume; submission still checks actual server readiness.
    return true;
  }

  bool _hasSyncedDraftFile(String type, List<int> bytes) {
    final checksum = _draftHashes[bytes] ??= sha256.convert(bytes).toString();
    return (_draftFiles[_localDraftId]?[type] as Map?)?['checksum'] == checksum;
  }

  Widget? _draftCards() {
    if (_isInspectionManager || _isQualityControl || _savedDrafts.isEmpty) {
      return null;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr(context, 'Черновики организации'), style: _section),
        for (final draft in _savedDrafts)
          _ListTileCard(
            icon: Icons.edit_note_rounded,
            title: (draft.fields['vehiclePlate'] as String?)?.isNotEmpty == true
                ? draft.fields['vehiclePlate'] as String
                : (draft.fields['ownerName'] as String?)?.isNotEmpty == true
                ? draft.fields['ownerName'] as String
                : 'Новая инспекция',
            subtitle: [
              draft.fields['inspectionCertificateNumber'] ?? '',
              _draftAuthorNames[draft.id] ?? '',
              if (_draftEditors.containsKey(draft.id))
                '${tr(context, 'Редактирует')}: ${_draftEditors[draft.id]}',
              _shortDateTime(draft.savedAt),
              tr(
                context,
                _fullySyncedDraftIds.contains(draft.id)
                    ? 'Сохранено на сервере'
                    : 'Сохраняется на сервере',
              ),
            ].where((v) => v.toString().isNotEmpty).join(' · '),
            status: _draftEditors.containsKey(draft.id)
                ? 'Занят'
                : 'Продолжить',
            onTap: () => _resumeSavedDraft(draft),
          ),
      ],
    );
  }

  Future<bool> _restoreInspectionRecovery({
    String? draftId,
    int? intent,
    bool localOnly = false,
  }) async {
    final selection = intent ?? _inspectionIntent;
    if (!_canRecover || selection != _inspectionIntent) return false;
    final owner = currentUser!.id;
    bool current() =>
        mounted && selection == _inspectionIntent && currentUser?.id == owner;
    _restoringRecovery = true;
    try {
      final initial = draftId == null
          ? await _recovery.read(owner)
          : await _recovery.readDraft(owner, draftId);
      if (!current() || initial == null) return false;
      var saved = initial;
      final storedId =
          saved.fields['localDraftId'] as String? ?? draftId ?? 'legacy';
      try {
        if (kIsWeb &&
            !localOnly &&
            _hasServerDraftCheckpoint(storedId, saved.fields) &&
            _activeEditingDraftId != storedId) {
          await _draftReleases[storedId];
          if (!current()) return false;
          final editorToken = _ensureDraftToken(owner, storedId, fresh: true);
          final record = await repositories.inspections.claimDraft(
            storedId,
            takeoverOwn: true,
          );
          if (!current()) {
            await repositories.inspections.releaseDraft(
              storedId,
              editorToken: editorToken,
            );
            return false;
          }
          _remoteDraftIds.add(storedId);
          _draftAuthors[storedId] = record['userId'] as String? ?? owner;
          final remoteFiles = Map<String, dynamic>.from(
            record['files'] as Map? ?? {},
          );
          _draftFiles[storedId] = remoteFiles;
          _draftFieldJson[storedId] = jsonEncode(record['fields']);
          final version = (record['version'] as num).toInt();
          final choice = draftRestoreChoice(saved, record);
          if (choice == DraftRestoreChoice.conflict) {
            await repositories.inspections.releaseDraft(
              storedId,
              editorToken: editorToken,
            );
            throw _draftRestoreConflict;
          }
          if (choice == DraftRestoreChoice.merge) {
            saved = await _mergeRecoveredDraft(owner, storedId, saved, record);
          }
          if (choice == DraftRestoreChoice.local) {
            saved = InspectionRecoverySnapshot(
              fields: {...saved.fields, 'remoteVersion': version},
              files: saved.files,
              pendingPhotos: saved.pendingPhotos,
              acknowledgedFields: saved.acknowledgedFields,
              serverSynced: saved.serverSynced,
            );
            await _recovery.markVersion(owner, storedId, version);
          }
          if (choice == DraftRestoreChoice.server) {
            final files = <String, List<int>>{};
            for (final type in remoteFiles.keys) {
              if (type == 'applicant_questionnaire') continue;
              files[type] = await repositories.inspections.draftFile(
                storedId,
                type,
              );
            }
            if (!current()) {
              await repositories.inspections.releaseDraft(
                storedId,
                editorToken: editorToken,
              );
              return false;
            }
            final fields = {
              ...Map<String, dynamic>.from(record['fields'] as Map),
              'remoteVersion': version,
            };
            _restoreStagedPhotoNames(fields, remoteFiles);
            saved = InspectionRecoverySnapshot(
              fields: fields,
              files: files,
              pendingPhotos: saved.pendingPhotos,
            );
            await _recovery.save(owner, saved);
            await _recovery.markVersion(
              owner,
              storedId,
              version,
              fields: fields,
              files: files,
            );
          }
          if (!current()) {
            await repositories.inspections.releaseDraft(
              storedId,
              editorToken: editorToken,
            );
            return false;
          }
          _startDraftLease(owner, storedId);
        }
      } catch (error) {
        if (!kIsWeb || !isDraftTransportFailure(error)) rethrow;
        localOnly = true;
      }

      if (kIsWeb &&
          saved.fields['organizationId'] ==
              _currentInspectionOrganization?.id &&
          !RegExp(r'^[a-f0-9]{8}-[a-f0-9-]{27}$').hasMatch(storedId)) {
        final id = newInspectionDraftId();
        saved = InspectionRecoverySnapshot(
          fields: {...saved.fields, 'localDraftId': id},
          files: saved.files,
        );
        await _recovery.save(owner, saved);
        if (!current()) return false;
        await _recovery.clearDraft(owner, storedId);
      }
      final f = saved.fields;
      final target = f['screen'];
      if (target is! int ||
          target < 15 ||
          target > 23 ||
          f['organizationId'] is! String ||
          f['organizationId'] != _currentInspectionOrganization?.id) {
        return false;
      }
      InspectionSummary? detail;
      final id = f['draftInspectionId'];
      if (!localOnly && id is String && id.isNotEmpty) {
        try {
          detail = await repositories.inspections.detail(id);
        } catch (error) {
          if (!kIsWeb || !isDraftTransportFailure(error)) rethrow;
          localOnly = true;
        }
        if (!current()) return false;
        if (detail != null && !['draft', 'rejected'].contains(detail.status)) {
          await _recovery.clearDraft(
            owner,
            f['localDraftId'] as String? ?? 'legacy',
          );
          return false;
        }
      }
      if (!current()) return false;
      if (localOnly && kIsWeb) {
        final localId = f['localDraftId'] as String?;
        if (localId != null) {
          _releasedDraftIds.remove(localId);
          if (_hasServerDraftCheckpoint(localId, f)) {
            _draftsWaitingForOnlineClaim.add(localId);
          }
        }
      }
      Position? position(dynamic data) =>
          data is Map ? Position.fromMap(data) : null;
      _pendingDraftPhotos
        ..clear()
        ..addAll({
          for (final e in saved.pendingPhotos.entries)
            e.key: PickedLocalFile(
              name: e.value.name,
              bytes: Uint8List.fromList(e.value.bytes),
            ),
        });
      final restoredFiles = saved.files;
      _inspectionLocation = _newInspectionLocation()
        ..position = position(f['inspectionPosition'])
        ..address = f['inspectionAddress'] as String? ?? '';
      if (detail != null) _adoptSavedInspectionLocation(detail);
      _inspectionLocation.position ??=
          position(f['cylinderPhotoPosition']) ??
          position(f['vehiclePhotoPosition']) ??
          position(f['techPassportPhotoPosition']);
      setWebUpdateBusy('screen', true);
      setState(() {
        _localDraftId = f['localDraftId'] as String?;
        _lastDraftStep = target;
        final correction = f['correctionReturnStep'];
        _correctionReturnStep =
            correction is int && correction > target && correction <= 23
            ? correction
            : null;
        _recoveryCompleted = false;
        _draftConflict = false;
        if (_localDraftId != null) {
          _draftVersions[_localDraftId!] =
              (f['remoteVersion'] as num?)?.toInt() ?? 0;
        }
        if (f['inspectionCertificateNumber'] is String) {
          inspectionCertificateNumber =
              f['inspectionCertificateNumber'] as String;
        }
        if (f['ownerId'] is String) ownerId = f['ownerId'] as String;
        if (f['ownerName'] is String) ownerName = f['ownerName'] as String;
        if (f['ownerPhone'] is String) ownerPhone = f['ownerPhone'] as String;
        if (f['ownerAddress'] is String) {
          ownerAddress = f['ownerAddress'] as String;
        }
        if (f['ownerKind'] is String) ownerKind = f['ownerKind'] as String;
        if (f['inspectionIssuedAt'] is String) {
          inspectionIssuedAt = f['inspectionIssuedAt'] as String;
        }
        if (f['vehiclePlate'] is String) {
          vehiclePlate = f['vehiclePlate'] as String;
        }
        if (f['vehicleVin'] is String) vehicleVin = f['vehicleVin'] as String;
        if (f['vehicleMakeModel'] is String) {
          vehicleMakeModel = f['vehicleMakeModel'] as String;
        }
        if (f['vehicleYear'] is String) {
          vehicleYear = f['vehicleYear'] as String;
        }
        if (f['vehicleColor'] is String) {
          vehicleColor = f['vehicleColor'] as String;
        }
        if (f['cylinderNumber'] is String) {
          cylinderNumber = f['cylinderNumber'] as String;
        }
        if (f['secondCylinderNumber'] is String) {
          secondCylinderNumber = f['secondCylinderNumber'] as String;
        }
        if (f['cylinderMaker'] is String) {
          cylinderMaker = f['cylinderMaker'] as String;
        }
        if (f['cylinderVolume'] is String) {
          cylinderVolume = f['cylinderVolume'] as String;
        }
        if (f['cylinderProductionDate'] is String) {
          cylinderProductionDate = f['cylinderProductionDate'] as String;
        }
        if (f['cylinderFuel'] is String) {
          cylinderFuel = f['cylinderFuel'] as String;
        }
        if (f['reducerName'] is String) {
          reducerName = f['reducerName'] as String;
        }
        if (f['controlUnitName'] is String) {
          controlUnitName = f['controlUnitName'] as String;
        }
        if (f['cylinderShape'] is String) {
          cylinderShape = f['cylinderShape'] as String;
        }
        draftVehicleId = f['draftVehicleId'] as String?;
        draftInspectionId = f['draftInspectionId'] as String?;
        cylinderPhotoName = f['cylinderPhotoName'] as String?;
        vehiclePhotoName = f['vehiclePhotoName'] as String?;
        techPassportPhotoName = f['techPassportPhotoName'] as String?;
        documentFileName = f['documentFileName'] as String?;
        usesTwoCylinders = f['usesTwoCylinders'] == true;
        cylinderPhotoUploaded = f['cylinderPhotoUploaded'] == true;
        vehiclePhotoUploaded = f['vehiclePhotoUploaded'] == true;
        techPassportPhotoUploaded = f['techPassportPhotoUploaded'] == true;
        protectedInspectionPhotosLocked =
            f['protectedInspectionPhotosLocked'] == true;
        secondCylinderValues = Map<String, String>.from(
          f['secondCylinderValues'] as Map? ?? {},
        );
        packageDocumentNames = Map<String, String>.from(
          f['packageDocumentNames'] as Map? ?? {},
        )..remove('applicant_questionnaire');
        packageDocumentUploaded = Map<String, bool>.from(
          f['packageDocumentUploaded'] as Map? ?? {},
        )..remove('applicant_questionnaire');
        _photoReviewNotices
          ..clear()
          ..addAll(
            Map<String, String>.from(f['photoReviewNotices'] as Map? ?? {})
              ..remove('applicant_questionnaire'),
          );
        cylinderPhotoPosition = position(f['cylinderPhotoPosition']);
        vehiclePhotoPosition = position(f['vehiclePhotoPosition']);
        techPassportPhotoPosition = position(f['techPassportPhotoPosition']);
        packageDocumentPositions = {
          for (final e in (f['packageDocumentPositions'] as Map? ?? {}).entries)
            e.key as String: Position.fromMap(e.value),
        };
        packageDocumentPositions.remove('applicant_questionnaire');
        _photoReviewNotices.remove('applicant_questionnaire');
        cylinderPhotoBytes = restoredFiles['primary_cylinder'];
        vehiclePhotoBytes = restoredFiles['primary_vehicle'];
        techPassportPhotoBytes = restoredFiles['primary_tech'];
        packageDocumentBytes = {...restoredFiles}
          ..removeWhere(
            (key, _) =>
                key.startsWith('primary_') || key == 'applicant_questionnaire',
          );
        selectedInspection = detail;
        if (detail != null) {
          final types = detail.files.map((file) => file.type).toSet();
          cylinderPhotoUploaded =
              cylinderPhotoUploaded && types.contains('cylinder_label');
          vehiclePhotoUploaded =
              vehiclePhotoUploaded && types.contains('vehicle_photo');
          techPassportPhotoUploaded =
              techPassportPhotoUploaded && types.contains('tech_passport');
          packageDocumentUploaded.updateAll(
            (key, value) => value && types.contains(key),
          );
        }
        _history
          ..clear()
          ..add(_homeScreenForRoleCode(_roleCode));
        screen = target;
        _webInspectionInProgress = true;
        apiState = localOnly
            ? 'Черновик открыт с этого устройства. Серверное сохранение продолжится после восстановления связи.'
            : 'Незавершённая инспекция восстановлена. Продолжайте с сохранённого шага.';
      });
      _rememberInspectionNavigation();
      if (localOnly) {
        _recoveryTimer?.cancel();
        _recoveryTimer = Timer(
          const Duration(milliseconds: 400),
          () => unawaited(_persistInspectionRecovery(immediateRemote: true)),
        );
      }
      unawaited(_warmInspectionLocation());
      return true;
    } catch (error) {
      if (current() && error is ApiException) {
        setState(() => apiState = error.message);
      }
      return false;
    } finally {
      if (selection == _inspectionIntent) _restoringRecovery = false;
    }
  }

  Future<void> _loadInitialData() async {
    if (_initialDataLoading) return;
    _initialDataLoading = true;
    final intent = _inspectionIntent;
    try {
      // Verify the saved session first, without rendering private drafts or
      // letting slow public data obscure the reconnect state.
      final restoredRoleCode =
          await repositories.auth.restoreLastRoleCode() ?? 'public_check';
      final restoredBin =
          await repositories.auth.restoreLastOrganizationBin() ?? '';
      final restoredUser = await repositories.auth.restoreSession();
      if (!mounted) return;
      _sessionRestorePending = false;
      try {
        banners = await repositories.banners.listPublic();
      } catch (_) {
        banners = const [];
      }
      try {
        final equipment = await repositories.equipment.listPublic();
        reducerOptions = equipment.reducers;
        controlUnitOptions = equipment.controlUnits;
        cylinderMakerOptions = equipment.cylinderMakers;
      } catch (_) {
        reducerOptions = const [];
        controlUnitOptions = const [];
        cylinderMakerOptions = const [];
      }
      try {
        final legal = await repositories.legal.active();
        if (legal != null) {
          legalTitle = legal.title;
          legalExcerpt = legal.excerpt.isEmpty ? legal.body : legal.excerpt;
          legalBody = legal.body;
        }
      } catch (_) {}
      if (currentUser == null && passwordChangeToken == null) {
        currentUser = restoredUser;
      }
      if (currentUser != null || sessionNotice.isNotEmpty) {
        authBin = restoredBin;
        controlRoleCode = restoredRoleCode == 'government'
            ? 'government'
            : 'nca';
        role = _roleLabelFromCode(restoredRoleCode);
      }
      if (currentUser != null) {
        if (!await _ensureInspectorIdentity()) {
          if (mounted) setState(() => bootstrapping = false);
          return;
        }
        role = _roleLabelFromCode(restoredRoleCode);
        organizations = await repositories.organizations.list();
        await _restoreInspectionWorkspace();
        if (!await _ensureInspectorIdentity()) {
          if (mounted) setState(() => bootstrapping = false);
          return;
        }
        if (restoredRoleCode == 'inspection_org') {
          myInspections = await repositories.inspections.list(
            organizationId: _currentInspectionOrganization?.id,
          );
          _ensureQualityQueueRefresh();
        }
        if (restoredRoleCode == 'nca' || restoredRoleCode == 'government') {
          controlCertificates = await repositories.certificates.list();
        }
        if (restoredRoleCode == 'inspection_org' ||
            restoredRoleCode == 'nca' ||
            restoredRoleCode == 'government') {
          notifications = await repositories.notifications.list();
          viewHistory = await repositories.audit.myViews();
        }
      }
      await _loadSavedDrafts();
      final active = currentUser == null
          ? null
          : activeInspectionDraft(currentUser!.id);
      final recovered =
          intent == _inspectionIntent && (!kIsWeb || active != null)
          ? await _restoreInspectionRecovery(
              draftId: kIsWeb ? active : null,
              intent: intent,
            )
          : false;
      if (mounted) {
        setState(() {
          bootstrapping = false;
          if (intent != _inspectionIntent) return;
          apiState = recovered
              ? 'Незавершённая инспекция восстановлена. Продолжайте с сохранённого шага.'
              : currentUser == null
              ? AppEnvironment.isDemo
                    ? 'Demo data'
                    : 'API online'
              : 'Session restored';
          if (!recovered &&
              currentUser != null &&
              widget.initialScreen == 0 &&
              screen <= 3) {
            screen = _homeScreenForRoleCode(_roleCode);
          }
          _rememberInspectionNavigation();
        });
      }
    } on SessionRestoreUnavailable {
      if (!mounted) return;
      setState(() {
        _sessionRestorePending = true;
        bootstrapping = false;
      });
      _sessionRestoreRetry?.cancel();
      _sessionRestoreRetry = Timer(
        const Duration(seconds: 8),
        _retrySessionRestore,
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          bootstrapping = false;
          apiState = 'API offline';
        });
      }
    } finally {
      _initialDataLoading = false;
    }
  }

  Future<void> _loadOrganizations() async {
    try {
      final items = await repositories.organizations.list();
      if (mounted) {
        setState(() {
          organizations = items;
          apiState = 'Organizations loaded';
        });
      }
    } catch (_) {
      if (mounted) setState(() => apiState = 'Organizations API error');
    }
  }

  Future<void> _loadMyInspections({bool silent = false}) async {
    final owner = currentUser?.id;
    final workspace = repositories.api.inspectionWorkspace;
    final organizationId = _currentInspectionOrganization?.id;
    try {
      final items = await repositories.inspections.list(
        organizationId: organizationId,
      );
      if (mounted &&
          currentUser?.id == owner &&
          repositories.api.inspectionWorkspace == workspace &&
          _currentInspectionOrganization?.id == organizationId) {
        final known = myInspections
            .where((item) => item.status == 'submitted')
            .map((item) => item.id)
            .toSet();
        final newlySubmitted =
            _isQualityControl &&
            items.any(
              (item) => item.status == 'submitted' && !known.contains(item.id),
            );
        setState(() {
          myInspections = items;
          if (!silent) apiState = 'Инспекции загружены';
          _ensureQualityQueueRefresh();
        });
        if (silent && newlySubmitted) {
          unawaited(_loadNotifications(silent: true));
        }
      }
    } catch (_) {
      if (mounted && !silent) {
        setState(() => apiState = 'Ошибка загрузки инспекций');
      }
    }
  }

  void _ensureQualityQueueRefresh() {
    if (!_isQualityControl || _qualityQueueTimer != null) return;
    _qualityQueueTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted &&
          _isQualityControl &&
          [14, 24, 25, 26, 27, 28].contains(screen)) {
        unawaited(_loadMyInspections(silent: true));
      } else if (mounted && _isQualityControl && screen == 38) {
        unawaited(_loadNotifications(silent: true));
      }
    });
  }

  OrganizationSummary? get _currentInspectionOrganization {
    if (_roleCode != 'inspection_org') return null;
    final bin = authBin.trim();
    for (final org in organizations) {
      if (org.type == 'inspection_org' && org.bin == bin) return org;
    }
    final userId = currentUser?.id ?? '';
    if (userId.isNotEmpty) {
      for (final org in organizations) {
        if (org.type == 'inspection_org' &&
            org.members.any((member) => member.userId == userId)) {
          return org;
        }
      }
    }
    for (final org in organizations) {
      if (org.type == 'inspection_org') return org;
    }
    return null;
  }

  bool get _ownsQualityReview =>
      _isQualityControl &&
      selectedInspection?.status == 'submitted' &&
      selectedInspection?.isReviewAssignedTo(currentUser?.id ?? '') == true;

  bool get _editingQualityInspection =>
      _ownsQualityReview &&
      selectedInspection?.status == 'submitted' &&
      draftInspectionId == selectedInspection?.id;

  Future<void> _rotateInspectionPhoto(
    InspectionFileInfo file,
    int turns,
  ) async {
    final inspection = selectedInspection;
    if (inspection == null || !_ownsQualityReview || qualityBusy) return;
    setState(() => qualityBusy = true);
    try {
      final updated = await repositories.inspections.rotatePhoto(
        inspectionId: inspection.id,
        file: file,
        turns: turns,
      );
      if (!mounted) return;
      setState(() {
        final index = inspection.files.indexWhere((item) => item.id == file.id);
        if (index >= 0) {
          inspection.files[index] = updated;
        }
        apiState = 'Поворот фотографии сохранён';
      });
    } on ApiException catch (error) {
      if (mounted) setState(() => apiState = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => apiState =
              'Не удалось сохранить поворот фотографии. Обновите инспекцию перед повтором',
        );
      }
    } finally {
      if (mounted) setState(() => qualityBusy = false);
    }
  }

  InspectionLocationSession _newInspectionLocation() =>
      InspectionLocationSession(
        locate: (allowPrompt) => _tryCurrentPosition(allowPrompt: allowPrompt),
        resolve: (point) => repositories.inspections.resolveInspectionAddress(
          point.latitude,
          point.longitude,
        ),
      );
  late InspectionLocationSession _inspectionLocation = _newInspectionLocation();

  Future<void> _warmInspectionLocation() async {
    final location = _inspectionLocation;
    final owner = currentUser?.id;
    final id = _localDraftId;
    try {
      final fix = await location.start();
      if (fix == null) return;
      if (!mounted ||
          currentUser?.id != owner ||
          _localDraftId != id ||
          !identical(location, _inspectionLocation)) {
        return;
      }
      await _persistInspectionRecovery(immediateRemote: true);
      if (!mounted ||
          !identical(location, _inspectionLocation) ||
          InspectionLocationSession.validAddress(location.address)) {
        return;
      }
      try {
        await location.ready();
      } catch (_) {
        // Persist valid coordinates even when reverse geocoding is unavailable.
      }
      if (location.position == null) return;
      if (mounted &&
          currentUser?.id == owner &&
          _localDraftId == id &&
          identical(location, _inspectionLocation)) {
        await _persistInspectionRecovery(immediateRemote: true);
      }
    } catch (_) {
      /* The form remains editable; Continue shows any failure. */
    }
  }

  Future<Position> _bestInspectionPosition() async {
    final point = await _inspectionLocation.point();
    if (point != null) return point;
    throw StateError(
      'Не удалось получить координаты. Проверьте доступ к геолокации.',
    );
  }

  void _adoptSavedInspectionLocation(InspectionSummary detail) {
    if (_inspectionLocation.position == null &&
        detail.inspectionLat != null &&
        detail.inspectionLng != null) {
      _inspectionLocation.position = Position(
        latitude: detail.inspectionLat!,
        longitude: detail.inspectionLng!,
        timestamp: DateTime.tryParse(detail.createdAt) ?? DateTime.now(),
        accuracy: 0,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      );
    }
    if (!InspectionLocationSession.validAddress(_inspectionLocation.address) &&
        InspectionLocationSession.validAddress(detail.inspectionAddress)) {
      _inspectionLocation.address = detail.inspectionAddress;
    }
  }

  Future<bool> _restoreInspectionPoint() async {
    if (AppEnvironment.isDemo) return true;
    final id = draftInspectionId;
    if (id == null) return true;
    if (_inspectionLocation.position != null) return true;
    final location = _inspectionLocation;
    final owner = currentUser?.id;
    final detail = selectedInspection?.id == id
        ? selectedInspection!
        : await repositories.inspections.detail(id);
    if (!mounted ||
        currentUser?.id != owner ||
        !identical(location, _inspectionLocation)) {
      return false;
    }
    _adoptSavedInspectionLocation(detail);
    return true;
  }

  String? _inspectionWorkspaceSelection;
  bool _switchingInspectionWorkspace = false;

  Set<String> get _inspectionWorkspaceRoles => {
    for (final member
        in _currentInspectionOrganization?.members ??
            const <OrganizationMemberSummary>[])
      if (member.userId == currentUser?.id)
        if (member.role == 'inspection_org')
          'inspector'
        else if ([
          'inspector',
          'quality_control',
          'admin',
        ].contains(member.role))
          member.role,
  };

  String get _inspectionWorkspaceRole {
    final roles = _inspectionWorkspaceRoles;
    final prefix = '${currentUser?.id}:${_currentInspectionOrganization?.id}:';
    final selected = _inspectionWorkspaceSelection;
    if (selected != null && selected.startsWith(prefix)) {
      final role = selected.substring(prefix.length);
      if (roles.contains(role)) return role;
    }
    return roles.contains('quality_control')
        ? 'quality_control'
        : roles.contains('admin')
        ? 'admin'
        : 'inspector';
  }

  Future<void> _restoreInspectionWorkspace() async {
    final prefs = await SharedPreferences.getInstance();
    _inspectionWorkspaceSelection = prefs.getString('inspectionWorkspaceRole');
    repositories.api.inspectionWorkspace = _roleCode == 'inspection_org'
        ? _inspectionWorkspaceRole
        : null;
  }

  Future<void> _switchInspectionWorkspace(String role) async {
    if (_switchingInspectionWorkspace ||
        screen != 14 ||
        !_inspectionWorkspaceRoles.contains(role) ||
        role == _inspectionWorkspaceRole) {
      return;
    }
    setState(() => _switchingInspectionWorkspace = true);
    try {
      final owner = currentUser?.id, org = _currentInspectionOrganization?.id;
      if (_canRecover && _localDraftId != null) {
        await _persistInspectionRecovery(immediateRemote: true);
        if (!_lastDraftLocalSaveOk) return;
      }
      if (!mounted ||
          currentUser?.id != owner ||
          _currentInspectionOrganization?.id != org) {
        return;
      }
      repositories.api.inspectionWorkspace = role;
      if (role == 'inspector' && !await _ensureInspectorIdentity()) return;
      final key = '$owner:$org:$role';
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('inspectionWorkspaceRole', key);
      if (!mounted || currentUser?.id != owner || screen != 14) return;
      setState(() {
        _forgetDraftAccount();
        _restoringRecovery = false;
        _recoveryCompleted = false;
        _lastDraftLocalSaveOk = true;
        _inspectionWorkspaceSelection = key;
        selectedInspection = null;
        _history.clear();
        apiState = '';
      });
      await _loadMyInspections(silent: true);
      await _loadSavedDrafts();
    } finally {
      if (mounted) setState(() => _switchingInspectionWorkspace = false);
    }
  }

  Widget? _inspectionWorkspacePicker() {
    if (_inspectionWorkspaceRoles.length < 2) return null;
    const labels = {
      'inspector': 'Инспектор',
      'quality_control': 'Отдел качества',
      'admin': 'Руководитель',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DropdownButtonFormField<String>(
        key: ValueKey(_inspectionWorkspaceRole),
        initialValue: _inspectionWorkspaceRole,
        isExpanded: true,
        decoration: InputDecoration(labelText: tr(context, 'Режим работы')),
        items: [
          for (final entry in labels.entries)
            if (_inspectionWorkspaceRoles.contains(entry.key))
              DropdownMenuItem(
                value: entry.key,
                child: Text(tr(context, entry.value)),
              ),
        ],
        onChanged: _switchingInspectionWorkspace
            ? null
            : (role) {
                if (role != null) unawaited(_switchInspectionWorkspace(role));
              },
      ),
    );
  }

  bool get _isInspectionManager => _inspectionWorkspaceRole == 'admin';
  bool get _isQualityControl => _inspectionWorkspaceRole == 'quality_control';

  Future<void> _releaseQualityReview() async {
    final item = selectedInspection;
    if (item == null || !_ownsQualityReview || qualityBusy) return;
    setState(() => qualityBusy = true);
    try {
      await repositories.inspections.releaseQualityReview(item.id);
      await _loadMyInspections(silent: true);
      if (!mounted) return;
      setState(() {
        selectedInspection = null;
        draftInspectionId = null;
        draftVehicleId = null;
        apiState = 'Инспекция возвращена в доступные';
      });
      go(14);
    } catch (error) {
      if (mounted) setState(() => apiState = error.toString());
    } finally {
      if (mounted) setState(() => qualityBusy = false);
    }
  }

  Future<void> _uploadQualityCertificate({bool second = false}) async {
    final inspection = selectedInspection;
    if (inspection == null || qualityBusy || !_isQualityControl) return;
    final owner = currentUser?.id;
    bool current() =>
        mounted &&
        currentUser?.id == owner &&
        _isQualityControl &&
        screen == 40 &&
        selectedInspection?.id == inspection.id;
    setState(() => qualityBusy = true);
    try {
      final file = kIsWeb
          ? await pickLocalFile(const ['pdf', 'jpg', 'jpeg', 'png'])
          : await _pickPluginFile(const ['pdf', 'jpg', 'jpeg', 'png']);
      if (file == null || !current()) return;
      setState(() => qualityConfirmed = false);
      await repositories.inspections
          .uploadPhoto(
            inspectionId: inspection.id,
            type: second ? 'certificate_document_2' : 'certificate_document',
            filename: file.name,
            bytes: file.bytes,
          )
          .timeout(const Duration(seconds: 90));
      final detail = await repositories.inspections.detail(inspection.id);
      if (current()) {
        setState(() {
          selectedInspection = detail;
          apiState = 'Свидетельство загружено. Подтвердите проверку качества.';
        });
      }
    } catch (error) {
      if (current()) {
        setState(
          () => apiState = isDraftTransportFailure(error)
              ? 'Не удалось подтвердить загрузку. Обновите инспекцию перед повтором.'
              : _apiErrorText(error.toString()),
        );
      }
    } finally {
      if (mounted) setState(() => qualityBusy = false);
    }
  }

  String _inspectionStatusUpdateError(Object error) =>
      isDraftTransportFailure(error)
      ? 'Не удалось подтвердить новый этап. Проверьте состояние инспекции после восстановления связи.'
      : _apiErrorText(error.toString());

  Future<void> _confirmQuality() async {
    final inspection = selectedInspection;
    if (inspection == null || !qualityConfirmed || qualityBusy) return;
    setState(() {
      qualityBusy = true;
      apiState = 'Передаём инспекцию руководителю…';
    });
    try {
      final detail = await repositories.inspections.confirmInspectionTransition(
        inspection.id,
        action: 'quality_approved',
        expected: const {'quality_approved', 'approved'},
        confirmed: true,
      );
      if (mounted && screen == 40 && selectedInspection?.id == inspection.id) {
        setState(() {
          selectedInspection = detail;
          qualityConfirmed = false;
          apiState = 'Инспекция передана руководителю на утверждение';
        });
      }
      unawaited(_loadMyInspections(silent: true));
    } catch (error) {
      if (mounted && screen == 40 && selectedInspection?.id == inspection.id) {
        setState(() => apiState = _inspectionStatusUpdateError(error));
      }
    } finally {
      if (mounted) setState(() => qualityBusy = false);
    }
  }

  Future<void> _loadControlCertificates({String q = ''}) async {
    try {
      final items = await repositories.certificates.list(q: q, limit: 200);
      if (!mounted) return;
      setState(() {
        controlCertificates = items;
        apiState = 'Реестр загружен';
      });
    } catch (_) {
      if (mounted) setState(() => apiState = 'Ошибка загрузки реестра');
    }
  }

  Future<void> _searchControlCertificates() async {
    final plate = controlPlateNumber.trim();
    final vin3 = controlVinLast3.trim();
    if ((plate.isEmpty && vin3.isNotEmpty) ||
        (plate.isNotEmpty && vin3.length != 3)) {
      setState(() => apiState = 'Введите госномер и последние 3 VIN');
      return;
    }
    try {
      final items = await repositories.certificates.list(
        plateNumber: plate,
        vinLast3: vin3,
        dateFrom: controlDateFrom,
        dateTo: controlDateTo,
        limit: 200,
      );
      if (!mounted) return;
      setState(() {
        controlCertificates = items;
        apiState = items.isEmpty
            ? 'Свидетельства не найдены'
            : 'Найдено свидетельств: ${items.length}';
      });
    } catch (_) {
      if (mounted) setState(() => apiState = 'Ошибка поиска свидетельств');
    }
  }

  Future<void> _clearControlCertificateFilters() async {
    setState(() {
      controlPlateNumber = '';
      controlVinLast3 = '';
      controlDateFrom = '';
      controlDateTo = '';
    });
    await _loadControlCertificates();
  }

  Future<void> _loadNotifications({bool silent = false}) async {
    final owner = currentUser?.id;
    try {
      final items = await repositories.notifications.list();
      if (!mounted || currentUser?.id != owner) return;
      setState(() {
        notifications = items;
        if (!silent) apiState = 'Уведомления загружены';
      });
    } catch (_) {
      if (mounted && !silent) {
        setState(() => apiState = 'Ошибка загрузки уведомлений');
      }
    }
  }

  Future<void> _loadViewHistory() async {
    try {
      final items = await repositories.audit.myViews();
      if (!mounted) return;
      setState(() {
        viewHistory = items;
        apiState = 'История загружена';
      });
    } catch (_) {
      if (mounted) setState(() => apiState = 'Ошибка загрузки истории');
    }
  }

  Future<void> _openNotification(AppNotification notification) async {
    if (notification.entity == 'web_release') {
      try {
        await repositories.api.patchJson(
          '/notifications/${notification.id}/read',
          {},
        );
      } catch (_) {}
      if (mounted) checkWebRelease();
      return;
    }

    if (notification.entity == 'password_recovery_request' &&
        _isInspectionManager) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              PasswordAccessScreen(auth: repositories.auth, manager: true),
        ),
      );
      return;
    }
    if (notification.entity == 'certificate' &&
        notification.entityId.isNotEmpty) {
      await _openControlCertificate(
        RegistryVehicle(
          vin: '',
          plateNumber: '',
          make: '',
          model: '',
          certificateNumber: notification.entityId,
          validUntil: '',
        ),
      );
      return;
    }
    if (notification.entity == 'inspection') {
      if (_isQualityControl &&
          RegExp(
            r'^[a-fA-F0-9]{8}-[a-fA-F0-9-]{27}$',
          ).hasMatch(notification.entityId)) {
        try {
          final detail = await repositories.inspections.detail(
            notification.entityId,
          );
          if (!mounted) return;
          await _openInspectionDetail(detail);
        } catch (error) {
          if (mounted) {
            setState(
              () => apiState = error is ApiException
                  ? error.message
                  : 'Не удалось загрузить данные',
            );
          }
        }
        return;
      }
      go(_roleCode == 'inspection_org' ? 14 : 37);
      return;
    }
    go(_roleCode == 'inspection_org' ? 14 : 37);
  }

  Future<void> _openControlCertificate(RegistryVehicle vehicle) async {
    final number =
        (vehicle.certificateId.isNotEmpty
                ? vehicle.certificateId
                : vehicle.certificateNumber)
            .trim();
    if (number.isEmpty) {
      setState(() => apiState = 'Номер свидетельства не указан');
      return;
    }
    setState(() => apiState = 'Загрузка свидетельства');
    try {
      final detail = await repositories.certificates.detail(number);
      await repositories.audit.trackView(
        entity: 'certificate',
        entityId: number,
        title: detail.certificateNumber,
      );
      if (!mounted) return;
      setState(() {
        selectedRegistryVehicle = detail;
        apiState = 'Свидетельство открыто';
      });
      go(8);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        selectedRegistryVehicle = vehicle;
        apiState = 'Ошибка открытия свидетельства';
      });
      go(8);
    }
  }

  Future<void> _trackOrganizationView(String id, String title) async {
    try {
      await repositories.audit.trackView(
        entity: 'organization',
        entityId: id,
        title: title,
      );
      await _loadViewHistory();
    } catch (_) {
      // History tracking must not block map usage.
    }
  }

  String _apiErrorText(String message) => message
      .replaceFirst(RegExp(r'^ApiException\(\d+\):\s*'), '')
      .replaceFirst('Exception: ', '');

  Future<void> _passwordLogin() async {
    if (authBusy) return;
    if (authPassword.isEmpty) {
      setState(() => apiState = 'Введите пароль');
      return;
    }
    setState(() => authBusy = true);
    try {
      final result = await repositories.auth.login(
        _normalizeKzPhone(authPhone),
        authPassword,
        _roleCode,
        bin: authBin.trim(),
      );
      if (!mounted) return;
      setState(() => authPassword = '');
      if (result.passwordChangeToken != null) {
        setState(() {
          _forgetDraftAccount();
          currentUser = null;
          passwordChangeToken = result.passwordChangeToken;
          sessionNotice = '';
          _history.clear();
          newPassword = '';
          confirmPassword = '';
          apiState = 'Установите собственный пароль';
        });
        go(3);
      } else if (result.user != null) {
        await _enterAuthenticated(result.user!);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => apiState = error is ApiException
              ? error.message
              : 'Не удалось выполнить вход',
        );
      }
    } finally {
      if (mounted) setState(() => authBusy = false);
    }
  }

  Future<void> _completePasswordChange() async {
    if (authBusy) return;
    if (passwordChangeToken == null) {
      setState(() => apiState = 'Сначала войдите по временному паролю');
      go(2);
      return;
    }
    if (newPassword.length < 8) {
      setState(
        () => apiState = 'Новый пароль должен содержать минимум 8 символов',
      );
      return;
    }
    if (newPassword != confirmPassword) {
      setState(() => apiState = 'Пароли не совпадают');
      return;
    }
    setState(() => authBusy = true);
    try {
      final user = await repositories.auth.changeInitialPassword(
        passwordChangeToken!,
        newPassword,
        confirmPassword,
        _roleCode,
        bin: authBin.trim(),
      );
      if (!mounted) return;
      setState(() {
        passwordChangeToken = null;
        newPassword = '';
        confirmPassword = '';
      });
      await _enterAuthenticated(user);
    } catch (error) {
      if (mounted) {
        setState(
          () => apiState = error is ApiException
              ? error.message
              : 'Не удалось изменить пароль',
        );
      }
    } finally {
      if (mounted) setState(() => authBusy = false);
    }
  }

  Future<bool> _ensureInspectorIdentity() async {
    if (AppEnvironment.isDemo) return true;
    try {
      final status = await repositories.api.getJson('/auth/identity/status');
      if (status['verified'] == true) return true;
      if (status['required'] != true) {
        throw StateError('Invalid identity status');
      }
      if (!mounted) return false;
      final verified = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => InspectorIdentityPage(api: repositories.api),
        ),
      );
      if (verified == true) {
        final confirmed = await repositories.api.getJson(
          '/auth/identity/status',
        );
        if (confirmed['verified'] == true) return true;
      }
      await _logout();
    } catch (_) {
      await _logout();
      if (mounted) {
        setState(
          () => apiState = 'Не удалось проверить доступ. Войдите заново.',
        );
      }
    }
    return false;
  }

  Future<void> _enterAuthenticated(AppUser user) async {
    _recoveryCompleted = false;
    if (!mounted) return;
    if (currentUser?.id != user.id) _forgetDraftAccount();
    final intent = _inspectionIntent;
    setState(() {
      currentUser = user;
      sessionNotice = '';
      if (user.roles.contains('government') && !user.roles.contains('nca')) {
        controlRoleCode = 'government';
      } else if (user.roles.contains('nca') &&
          !user.roles.contains('government')) {
        controlRoleCode = 'nca';
      }
      apiState = 'Authorized';
    });
    if (!await _ensureInspectorIdentity()) return;
    if (_roleCode == 'inspection_org') {
      await _loadOrganizations();
      await _restoreInspectionWorkspace();
      if (!await _ensureInspectorIdentity()) return;
      await _loadMyInspections();
    }
    if (_roleCode == 'nca' || _roleCode == 'government') {
      await _loadControlCertificates();
    }
    if (['inspection_org', 'nca', 'government'].contains(_roleCode)) {
      await _loadNotifications();
      await _loadViewHistory();
    }
    await _loadSavedDrafts();
    if (!mounted || currentUser?.id != user.id || intent != _inspectionIntent) {
      return;
    }
    final recovered =
        !kIsWeb && await _restoreInspectionRecovery(intent: intent);
    if (mounted && currentUser?.id == user.id && intent == _inspectionIntent) {
      if (!recovered) go(_homeScreenForRoleCode(_roleCode));
    }
  }

  Future<void> _searchRegistry(String query) async {
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) {
      if (mounted) setState(() => apiState = 'Введите запрос');
      return;
    }
    try {
      final results = await repositories.registry.search(normalizedQuery);
      if (mounted) {
        setState(() {
          lastSearchQuery = normalizedQuery;
          registryResults = results;
          selectedRegistryVehicle = null;
          apiState = 'Registry loaded';
        });
        go(7);
      }
    } catch (_) {
      if (mounted) setState(() => apiState = 'Registry API error');
    }
  }

  Future<void> _publicCertificateCheck() async {
    if (publicCertificateChecking) return;
    final plate = publicPlateNumber.trim();
    final vin3 = publicVinLast3.trim();
    if (plate.isEmpty || vin3.length != 3) {
      setState(() => apiState = 'Введите госномер и последние 3 VIN');
      return;
    }
    try {
      setState(() {
        publicCertificateChecking = true;
        apiState = 'Поиск свидетельства...';
      });
      final position = await _tryCurrentPosition();
      final result = await repositories.registry.publicCertificateCheck(
        plateNumber: plate,
        vinLast3: vin3,
        lat: position?.latitude,
        lng: position?.longitude,
      );
      if (!mounted) return;
      setState(() {
        publicCertificateSearched = true;
        publicCertificateResult = result;
        publicCertificateChecking = false;
        apiState = result == null
            ? 'Свидетельство не найдено'
            : 'Свидетельство найдено';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          publicCertificateChecking = false;
          apiState = 'Сервер недоступен, попробуйте ещё раз';
        });
      }
    }
  }

  Future<void> _pickImportXlsx() async {
    try {
      final file = kIsWeb
          ? await pickLocalFile(const ['xlsx'])
          : await _pickPluginFile(const ['xlsx']);
      final bytes = file?.bytes;
      if (file == null || bytes == null || bytes.isEmpty) {
        if (mounted) setState(() => apiState = 'Файл не выбран');
        return;
      }
      if (mounted) setState(() => apiState = 'Загрузка XLSX...');
      final importResult = await repositories.certificates.importXlsx(
        filename: file.name,
        bytes: bytes,
        asInspectionDraft: true,
        organizationBin: authBin.trim(),
      );
      if (!importResult.ok && importResult.status == 'needs_input') {
        _applyPartialXlsxImport(importResult);
        return;
      }
      if (importResult.ok && importResult.inspectionId.isNotEmpty) {
        await _loadMyInspections(silent: true);
        if (!mounted) return;
        setState(() => apiState = 'Инспекция заполнена из XLSX');
        try {
          final inspection = await repositories.inspections.detail(
            importResult.inspectionId,
          );
          await _continueInspectionDraft(
            inspection,
            forceDataStep: inspection.status == 'rejected',
          );
        } catch (_) {
          if (!mounted) return;
          setState(
            () =>
                apiState = 'Инспекция заполнена из XLSX, откройте ее в списке',
          );
        }
        return;
      }
      if (importResult.ok) {
        await _loadMyInspections(silent: true);
        if (!mounted) return;
        setState(() => apiState = 'Инспекция заполнена из XLSX');
        return;
      }
      if (mounted) {
        setState(() {
          apiState = importResult.missing.isEmpty
              ? 'Ошибка импорта XLSX'
              : 'Заполните поля из XLSX: ${_missingXlsxLabels(importResult.missing).join(', ')}';
        });
      }
    } catch (error) {
      if (mounted) setState(() => apiState = _xlsxImportErrorText(error));
    }
  }

  void _applyPartialXlsxImport(CertificateImportResult result) {
    final data = result.partial;
    setState(() {
      cylinderShape = '';
      usesTwoCylinders = false;
      secondCylinderNumber = '';
      secondCylinderValues = {};
      inspectionCertificateNumber = _nonEmpty(
        data['certificateNumber'],
        inspectionCertificateNumber,
      );
      ownerName = _nonEmpty(data['ownerName'], ownerName);
      ownerPhone = _nonEmpty(data['ownerPhone'], ownerPhone);
      ownerAddress = _nonEmpty(data['ownerAddress'], ownerAddress);
      inspectionIssuedAt = _dateOnly(
        _nonEmpty(data['issuedAt'], inspectionIssuedAt),
      );
      vehiclePlate = _nonEmpty(data['plateNumber'], vehiclePlate);
      vehicleVin = _nonEmpty(data['vin'], vehicleVin);
      final parsedMakeModel = [
        data['make'] ?? '',
        data['model'] ?? '',
      ].where((item) => item.trim().isNotEmpty).join(' ').trim();
      if (parsedMakeModel.isNotEmpty) vehicleMakeModel = parsedMakeModel;
      cylinderNumber = _nonEmpty(data['cylinderSerial'], cylinderNumber);
      cylinderMaker = _nonEmpty(data['cylinderManufacturer'], cylinderMaker);
      cylinderVolume = _nonEmpty(data['volumeLiters'], cylinderVolume);
      cylinderFuel = _normalizeFuelType(
        _nonEmpty(data['fuelType'], cylinderFuel),
      );
      reducerName = _nonEmpty(data['reducerName'], reducerName);
      controlUnitName = _nonEmpty(data['controlUnitName'], controlUnitName);
      final producedAt = data['producedAt'] ?? '';
      if (producedAt.length >= 10) {
        cylinderProductionDate = producedAt.substring(0, 10);
      }
      draftInspectionId = null;
      draftVehicleId = null;
      protectedInspectionPhotosLocked = false;
      final labels = _missingXlsxLabels(result.missing);
      apiState = 'Заполните недостающие поля: ${labels.join(', ')}';
    });
    if (result.missing.any(
      (item) => [
        'ownerName',
        'ownerAddress',
        'certificateNumber',
        'reportNumber',
      ].contains(item),
    )) {
      go(15);
    } else if (result.missing.any(
      (item) => ['vin', 'plateNumber', 'make', 'model'].contains(item),
    )) {
      go(16);
    } else {
      go(17);
    }
  }

  String _nonEmpty(String? value, String fallback) {
    final clean = value?.trim() ?? '';
    return clean.isEmpty || clean == '0' ? fallback : clean;
  }

  List<String> _missingXlsxLabels(List<String> fields) {
    const labels = {
      'reportNumber': 'номер отчета',
      'certificateNumber': 'номер свидетельства',
      'ownerName': 'ФИО / наименование владельца',
      'ownerAddress': 'адрес проживания владельца',
      'vin': 'VIN',
      'plateNumber': 'госномер',
      'make': 'марка',
      'model': 'модель',
      'cylinderSerial': 'номер баллона',
      'cylinderManufacturer': 'производитель баллона',
      'producedAt': 'полная дата выпуска баллона',
      'volumeLiters': 'объем баллона',
      'reducerName': 'название редуктора',
      'controlUnitName': 'название ЭБУ',
    };
    return fields.map((field) => labels[field] ?? field).toList();
  }

  Future<PickedLocalFile?> _pickPluginFile(List<String> extensions) async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: extensions,
    );
    if (files.isEmpty) return null;
    final file = files.single;
    final bytes = await file.readAsBytes();
    return PickedLocalFile(name: file.name, bytes: bytes);
  }

  String _xlsxImportErrorText(Object error) {
    if (error is ApiException) {
      if (error.statusCode == 401) {
        return 'Сессия истекла. Выйдите и войдите заново по паролю.';
      }
      if (error.statusCode == 403) {
        return 'Нет доступа к импорту XLSX. Войдите как инспекционный орган или руководитель ИО.';
      }
      return _xlsxImportMessage(error.message);
    }
    final message = error.toString();
    return _xlsxImportMessage(message);
  }

  String _xlsxImportMessage(String message) {
    if (message.contains('Required fields not found')) {
      return 'В XLSX не найдены обязательные поля';
    }
    if (message.contains('Cylinder volume')) {
      return 'В XLSX не найден объем баллона';
    }
    if (message.contains('Only .xlsx')) {
      return 'Загрузите файл XLSX';
    }
    if (message.contains('already') || message.contains('уже есть')) {
      return 'Свидетельство с таким номером уже есть в реестре';
    }
    if (message.contains('organization') || message.contains('организац')) {
      return 'Не найден инспекционный орган для этого XLSX';
    }
    final clean = message
        .replaceFirst(RegExp(r'^ApiException\\(\\d+\\):\\s*'), '')
        .replaceFirst('Exception: ', '')
        .trim();
    if (clean.isEmpty) return 'Ошибка импорта XLSX';
    return 'Ошибка импорта XLSX: $clean';
  }

  Future<PickedLocalFile?> _captureReviewedPhoto({
    required String title,
    required double frameAspectRatio,
    required bool requireDocumentBounds,
    bool labelContext = false,
    required String photoType,
  }) {
    final languageCode = Localizations.localeOf(context).languageCode;
    final owner = currentUser?.id, draft = _localDraftId;
    var pendingPhoto = _canRecover ? _pendingDraftPhotos[photoType] : null;
    return capturePhotoWithPreview(
      context,
      title: title,
      requireLabelContext: labelContext,
      validate: (file) {
        if (currentUser?.id != owner || _localDraftId != draft) {
          throw StateError('Заполнение инспекции прервано');
        }
        return _validateSelectedFile(photoType, title, file);
      },
      capture: () async {
        if (pendingPhoto != null) {
          final original = pendingPhoto;
          pendingPhoto = null;
          return original;
        }

        if (kIsWeb) {
          final file = await pickLocalFile(
            const ['jpg', 'jpeg', 'png', 'heic', 'webp'],
            camera: true,
            languageCode: languageCode,
            frameAspectRatio: frameAspectRatio,
            requireDocumentBounds: requireDocumentBounds,
            preserveFullFrame: labelContext,
            workRecord: const {
              'gas_work_record',
              'cylinder_work_record',
              'cylinder_work_record_2',
            }.contains(photoType),
          );

          if (file != null &&
              draft != null &&
              owner != null &&
              _canRecover &&
              currentUser?.id == owner &&
              _localDraftId == draft) {
            // Keep the original before allocating the preview or waiting on HTTP.
            // Pending images still require explicit acceptance and moderation.
            _pendingDraftPhotos[photoType] = file;
            try {
              await _recovery.stashPhoto(
                owner,
                draft,
                photoType,
                file.name,
                file.bytes,
              );
            } catch (_) {
              // Validation retries the local checkpoint after saving the form.
            }
          }
          return file;
        }
        return Navigator.of(context).push<PickedLocalFile>(
          MaterialPageRoute(
            builder: (_) => DocumentCameraScreen(
              title: title,
              frameAspectRatio: frameAspectRatio,
              requireDocumentBounds: requireDocumentBounds,
            ),
          ),
        );
      },
    );
  }

  Future<void> _captureInspectionPhoto(String kind) async {
    if (_capturingPhoto || _checkingSelectedFile) return;
    final captureStep = screen;
    setState(() => _capturingPhoto = true);
    setWebUpdateBusy("camera", true);
    final checkpoint = _persistInspectionRecovery();
    _rememberInspectionNavigation();
    try {
      if (!mounted) return;
      final file = await _captureReviewedPhoto(
        title: kind == 'tech_passport'
            ? 'Фото техпаспорта'
            : kind == 'cylinder'
            ? 'Фото бирки баллона'
            : 'Фото автомобиля',
        frameAspectRatio: 1.6,
        requireDocumentBounds: kind == 'tech_passport',
        labelContext: kind == 'cylinder',
        photoType: _inspectionPhotoType(kind),
      );
      await checkpoint;
      if (file == null) return;
      final filename = file.name;
      final bytes = file.bytes;
      const Position? position = null;
      if (!mounted) return;
      setState(() {
        if (kind == 'cylinder') {
          cylinderPhotoName = filename;
          cylinderPhotoBytes = bytes;
          cylinderPhotoPosition = position;
          cylinderPhotoUploaded = false;
        }
        if (kind == 'vehicle') {
          vehiclePhotoName = filename;
          vehiclePhotoBytes = bytes;
          vehiclePhotoPosition = position;
          vehiclePhotoUploaded = false;
        }
        if (kind == 'tech_passport') {
          techPassportPhotoName = filename;
          techPassportPhotoBytes = bytes;
          techPassportPhotoPosition = position;
          techPassportPhotoUploaded = false;
        }
        apiState =
            _photoReviewNotices[_inspectionPhotoType(kind)] ?? 'Фото выбрано';
      });
      await _persistInspectionRecovery(immediateRemote: true);
      _rememberInspectionNavigation();
      _finishPhotoLocation(_inspectionPhotoType(kind), bytes);
    } catch (error) {
      final message = error is StateError
          ? error.message
          : _uploadErrorText(error);
      if (mounted) setState(() => apiState = message);
    } finally {
      setWebUpdateBusy('camera', false);
      if (mounted) {
        setState(() => _capturingPhoto = false);
        if (screen == captureStep) {
          WidgetsBinding.instance.scheduleForcedFrame();
        }
      }
    }
  }

  bool get _techPassportPdf =>
      techPassportPhotoName?.toLowerCase().endsWith('.pdf') ??
      (selectedInspection?.files.any(
            (file) =>
                file.type == 'tech_passport' &&
                file.objectKey.toLowerCase().endsWith('.pdf'),
          ) ??
          false);

  Future<void> _pickTechPassportFile({required bool pdf}) async {
    if (_capturingPhoto || _checkingSelectedFile) return;
    setState(() => _capturingPhoto = true);
    setWebUpdateBusy("camera", true);
    final checkpoint = _persistInspectionRecovery();
    _rememberInspectionNavigation();
    try {
      final extensions = pdf
          ? const ['pdf']
          : const ['jpg', 'jpeg', 'png', 'webp'];
      final file = kIsWeb
          ? await pickLocalFile(extensions)
          : await _pickPluginFile(extensions);
      await checkpoint;
      if (file == null) return;
      if (file.bytes.isEmpty) throw StateError('Файл пустой');
      if (file.bytes.length > 12 * 1024 * 1024) {
        throw StateError('Максимальный размер техпаспорта — 12 МБ');
      }
      if (pdf &&
          (file.bytes.length < 5 ||
              String.fromCharCodes(file.bytes.take(5)) != '%PDF-')) {
        throw StateError('Выберите настоящий PDF-файл техпаспорта');
      }
      await _validateSelectedFile('tech_passport', 'Техпаспорт', file);
      const Position? position = null;
      if (!mounted) return;
      setState(() {
        techPassportPhotoName = file.name;
        techPassportPhotoBytes = file.bytes;
        techPassportPhotoPosition = position;
        techPassportPhotoUploaded = false;
        if (pdf) {
          packageDocumentNames = {...packageDocumentNames}
            ..remove('tech_passport_back');
          packageDocumentBytes = {...packageDocumentBytes}
            ..remove('tech_passport_back');
          packageDocumentUploaded = {...packageDocumentUploaded}
            ..remove('tech_passport_back');
          packageDocumentPositions = {...packageDocumentPositions}
            ..remove('tech_passport_back');
        }
        apiState =
            _photoReviewNotices['tech_passport'] ??
            'Техпаспорт выбран. PDF проверяется по содержимому и данным автомобиля; фотография — только по качеству снимка';
      });
      await _persistInspectionRecovery(immediateRemote: true);
      _rememberInspectionNavigation();
      _finishPhotoLocation('tech_passport', file.bytes);
    } catch (error) {
      if (mounted) {
        setState(
          () => apiState = error is StateError
              ? error.message.toString()
              : 'Не удалось выбрать техпаспорт',
        );
      }
    } finally {
      setWebUpdateBusy('camera', false);
      if (mounted) setState(() => _capturingPhoto = false);
    }
  }

  void _finishPhotoLocation(String type, List<int> bytes) {
    final owner = currentUser?.id;
    final draft = draftInspectionId;
    final localId = _localDraftId;
    final pending = _inspectionLocation.point();
    unawaited(
      pending.then((position) {
        if (!mounted ||
            currentUser?.id != owner ||
            draftInspectionId != draft ||
            _localDraftId != localId) {
          return;
        }
        final same = switch (type) {
          'cylinder_label' => identical(cylinderPhotoBytes, bytes),
          'vehicle_photo' => identical(vehiclePhotoBytes, bytes),
          'tech_passport' => identical(techPassportPhotoBytes, bytes),
          _ => identical(packageDocumentBytes[type], bytes),
        };
        if (!same) return;
        setState(() {
          if (type == 'cylinder_label') {
            cylinderPhotoPosition = position;
          } else if (type == 'vehicle_photo') {
            vehiclePhotoPosition = position;
          } else if (type == 'tech_passport') {
            techPassportPhotoPosition = position;
          } else if (position != null) {
            packageDocumentPositions = {
              ...packageDocumentPositions,
              type: position,
            };
          }
        });
      }),
    );
  }

  Future<Map<String, dynamic>> _checkAndStagePhoto(
    String type,
    PickedLocalFile file,
  ) async {
    final owner = currentUser?.id, id = _localDraftId;
    final org = _currentInspectionOrganization?.id;
    bool sameContext() =>
        mounted &&
        currentUser?.id == owner &&
        _localDraftId == id &&
        _currentInspectionOrganization?.id == org;
    if (!kIsWeb || !_canRecover || owner == null || id == null) {
      return repositories.inspections.checkPhoto(
        type: type,
        filename: file.name,
        bytes: file.bytes,
      );
    }
    final task = _remoteDraftQueue.then((_) async {
      if (!sameContext()) {
        throw StateError('Заполнение инспекции прервано');
      }
      if (_draftConflict) {
        throw StateError(_draftSyncErrors[id] ?? draftSyncConflictMessage);
      }
      final version = _draftVersions[id];
      if (version == null ||
          !_remoteDraftIds.contains(id) ||
          _draftFieldJson[id] == null) {
        return repositories.inspections.checkPhoto(
          type: type,
          filename: file.name,
          bytes: file.bytes,
        );
      }
      final slot = switch (type) {
        'cylinder_label' => 'primary_cylinder',
        'vehicle_photo' => 'primary_vehicle',
        'tech_passport' => 'primary_tech',
        _ => type,
      };
      final fields = Map<String, dynamic>.from(
        jsonDecode(_draftFieldJson[id]!) as Map,
      );
      final known = <String, String>{
        for (final e in (_draftFiles[id] ?? {}).entries)
          if (e.value is Map && e.value['checksum'] is String)
            e.key: e.value['checksum'] as String,
      };
      final checksum = _draftHashes[file.bytes] ??= sha256
          .convert(file.bytes)
          .toString();
      final record = await _draftWriteAcknowledgements.run(
        (owner, fields['organizationId'] as String, id, slot),
        (readFirst) => recoverDraftWrite(
          readBeforeWrite: readFirst,
          onMismatch: ClientTelemetry.recordDraftMismatch,
          write: (expected) {
            if (!sameContext()) {
              throw const ApiException(403, 'Заполнение инспекции прервано');
            }
            return repositories.inspections.saveDraftFile(
              id,
              slot,
              expected,
              file.name,
              file.bytes,
            );
          },
          read: () {
            if (!sameContext()) {
              throw const ApiException(403, 'Заполнение инспекции прервано');
            }
            return repositories.inspections.draft(id);
          },
          id: id,
          owner: _draftAuthors[id] ?? owner,
          organizationId: fields['organizationId'] as String,
          version: version,
          fields: fields,
          photoChecksums: {...known, slot: checksum},
          knownPhotoChecksums: known,
          knownFields: fields,
          photoType: slot,
        ),
      );
      if (!sameContext()) {
        throw StateError('Заполнение инспекции прервано');
      }
      _draftVersions[id] = (record['version'] as num).toInt();
      _draftFiles[id] = Map<String, dynamic>.from(record['files'] as Map);
      _fullySyncedDraftIds.remove(id);
      final verified = (_draftFiles[id]?[slot] as Map?)?['verification'];
      if (verified is Map) return Map<String, dynamic>.from(verified);
      // Rolling upgrade: an older backend still screens the original upload,
      // but does not return the review reason in its draft response.
      return repositories.inspections.checkPhoto(
        type: type,
        filename: file.name,
        bytes: file.bytes,
      );
    });
    _remoteDraftQueue = task.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return task;
  }

  Future<void> _validateSelectedFile(
    String type,
    String label,
    PickedLocalFile file,
  ) {
    final owner = currentUser?.id;
    final org = _currentInspectionOrganization?.id;
    final id = _localDraftId;
    final checksum = _draftHashes[file.bytes] ??= sha256
        .convert(file.bytes)
        .toString();
    return _photoChecks.run((
      owner,
      org,
      id,
      type,
      file.name,
      checksum,
    ), () => _validateSelectedFileOnce(type, label, file, owner, org, id));
  }

  Future<void> _validateSelectedFileOnce(
    String type,
    String label,
    PickedLocalFile file,
    String? owner,
    String? org,
    String? id,
  ) async {
    if (_checkingSelectedFile) {
      throw StateError('Дождитесь завершения проверки файла');
    }
    bool sameContext() =>
        mounted &&
        currentUser?.id == owner &&
        _currentInspectionOrganization?.id == org &&
        (id == null || _localDraftId == id);
    final checkpoint = _persistInspectionRecovery(
      immediateRemote: true,
      retryRemote: true,
    );
    // The checkpoint assigns a new ID synchronously before its first await.
    // Bind that ID now, not after storage, when the user may have switched.
    id ??= _localDraftId;
    final checkpointId = id;
    await checkpoint;
    if (!sameContext()) throw StateError('Заполнение инспекции прервано');
    if (_canRecover &&
        owner != null &&
        checkpointId != null &&
        !file.name.toLowerCase().endsWith('.pdf')) {
      _pendingDraftPhotos[type] = file;
      try {
        await _recovery.stashPhoto(
          owner,
          checkpointId,
          type,
          file.name,
          file.bytes,
        );
      } catch (_) {
        /* Server verification can still persist the original. */
      }
    }
    if (!sameContext()) throw StateError('Заполнение инспекции прервано');
    setState(() {
      _checkingSelectedFile = true;
      apiState = 'Проверка файла: $label';
    });
    try {
      final checked = await _checkAndStagePhoto(type, file);
      if (!sameContext()) throw StateError('Заполнение инспекции прервано');
      if (![
        'manual_review',
        'local_checked',
      ].contains(checked['moderationStatus'])) {
        throw StateError(
          'Сервер не подтвердил проверку файла. Повторите загрузку.',
        );
      }
      _pendingDraftPhotos.remove(type);
      _photoReviewNotices.remove(type);
      if (checked['moderationStatus'] == 'manual_review') {
        _photoReviewNotices[type] =
            'Контроль качества: $label — ${checked['moderationReason'] ?? 'Требуется ручная проверка'}';
      }
    } catch (error) {
      if (!sameContext()) rethrow;
      if (isDraftTransportFailure(error) && _canRecover) {
        _pendingDraftPhotos.remove(type);
        // Accept the original into the local outbox. The same guarded server
        // upload/moderation runs on background retry before final submission.
        // A network outage must never ask the inspector to retake a good shot.
        return;
      }
      if (error is ApiException &&
          checkpointId != null &&
          (error.statusCode == 403 || error.statusCode == 409)) {
        if (error.statusCode == 403) {
          _draftAccessDeniedIds.add(checkpointId);
          _draftLeaseTimer?.cancel();
        }
        _draftConflict = true;
        _draftRetryTimer?.cancel();
        _draftSyncErrors[checkpointId] =
            error.statusCode == 409 && error.code == null
            ? draftSyncConflictMessage
            : error.message;
      }
      final message =
          error is ApiException && error.statusCode == 409 && error.code == null
          ? draftSyncConflictMessage
          : _uploadErrorText(error);
      final detail = message.startsWith('Ошибка:')
          ? message
          : 'Ошибка: $label — $message';
      if (mounted) setState(() => apiState = detail);
      throw StateError(detail);
    } finally {
      if (mounted) setState(() => _checkingSelectedFile = false);
    }
  }

  String _uploadErrorText(Object error) {
    if (error is StateError) return error.message.toString();
    if (error is ApiException) {
      return error.message;
    }
    final text = error.toString();
    if (text.contains('401')) return 'Сессия истекла, войдите заново';
    if (text.contains('403')) return 'Нет доступа к инспекционному органу';
    if (text.contains('400')) return 'Проверьте данные инспекции';
    if (text.contains('413')) return 'Файл слишком большой';
    return 'Ошибка загрузки фото';
  }

  Future<void> _pickInspectionDocument(
    String type,
    String label, {
    bool camera = false,
  }) async {
    if (_capturingPhoto || _checkingSelectedFile) return;
    if (_isQualityControl && protectedInspectionDocuments.contains(type)) {
      setState(
        () =>
            apiState = 'Рабочие записи и отчёты доступны только для просмотра',
      );
      return;
    }
    setState(() => _capturingPhoto = true);
    setWebUpdateBusy("camera", true);
    final checkpoint = _persistInspectionRecovery();
    _rememberInspectionNavigation();
    try {
      PickedLocalFile? file;
      if (camera) {
        file = await _captureReviewedPhoto(
          title: label,
          photoType: type,
          labelContext: type == 'cylinder_label' || type == 'cylinder_label_2',
          requireDocumentBounds: type != 'cylinder_label_2',
          frameAspectRatio:
              (type == 'tech_passport_back' || type == 'cylinder_label_2')
              ? 1.6
              : .71,
        );
      } else {
        final extensions =
            (type == 'tech_passport_back' || type == 'cylinder_label_2')
            ? const ['jpg', 'jpeg', 'png']
            : const ['pdf', 'jpg', 'jpeg', 'png'];
        Future<PickedLocalFile?> pick() =>
            kIsWeb ? pickLocalFile(extensions) : _pickPluginFile(extensions);
        if (type == 'cylinder_label' || type == 'cylinder_label_2') {
          file = await capturePhotoWithPreview(
            context,
            title: label,
            capture: pick,
            requireLabelContext: true,
            validate: (file) => _validateSelectedFile(type, label, file),
          );
        } else {
          file = await pick();
        }
      }
      await checkpoint;
      if (file == null) {
        if (mounted) setState(() => apiState = 'Документ не выбран');
        return;
      }
      if (!camera && type != 'cylinder_label' && type != 'cylinder_label_2') {
        await _validateSelectedFile(type, label, file);
      }
      final selectedFile = file;
      final bytes = selectedFile.bytes;
      if (bytes.isEmpty) {
        if (mounted) setState(() => apiState = 'Файл пустой');
        return;
      }
      if (mounted) {
        final nextDocumentPositions = {...packageDocumentPositions}
          ..remove(type);
        setState(() {
          packageDocumentNames = {
            ...packageDocumentNames,
            type: selectedFile.name,
          };
          packageDocumentBytes = {...packageDocumentBytes, type: bytes};
          packageDocumentPositions = nextDocumentPositions;
          packageDocumentUploaded = {...packageDocumentUploaded, type: false};
          documentFileName = selectedFile.name;
          apiState = _photoReviewNotices[type] ?? 'Документ выбран: $label';
        });
        await _persistInspectionRecovery(immediateRemote: true);
        _rememberInspectionNavigation();
        _finishPhotoLocation(type, bytes);
      }
    } catch (error) {
      final message = error is StateError
          ? error.message
          : (error is PlatformException &&
                    error.code.toLowerCase().contains('denied')) ||
                error.toString().contains('NotAllowedError')
          ? 'Разрешите доступ к камере в настройках приложения'
          : 'Не удалось выбрать или сфотографировать документ';
      if (mounted) setState(() => apiState = message);
    } finally {
      setWebUpdateBusy('camera', false);
      if (mounted) setState(() => _capturingPhoto = false);
    }
  }

  bool get _hasCylinderShape =>
      const ['Тороидальный', 'Цилиндрический'].contains(cylinderShape);

  Future<String> _ensureInspectionDraft() async {
    if (draftInspectionId == null && !_hasCylinderShape) {
      throw StateError(cylinderShapeRequiredMessage);
    }
    final missing = <String>[
      if (ownerName.trim().isEmpty) 'ФИО / наименование владельца',
      if (ownerKind == 'Юридическое лицо' &&
          !RegExp(r'^\d{12}$').hasMatch(ownerId.trim()))
        'БИН из 12 цифр',
      if (inspectionCertificateNumber.trim().isEmpty) 'номер свидетельства',
      if (ownerAddress.trim().isEmpty) 'адрес проживания клиента',
      if (vehiclePlate.trim().isEmpty) 'госномер',
      if (vehicleVin.trim().isEmpty) 'VIN',
      if (cylinderNumber.trim().isEmpty) 'номер баллона',
      if (usesTwoCylinders && secondCylinderNumber.trim().isEmpty)
        'номер второго баллона',
      if (usesTwoCylinders &&
          secondCylinderNumber.trim().toUpperCase() ==
              cylinderNumber.trim().toUpperCase())
        'разные номера первого и второго баллонов',
      if ((int.tryParse(cylinderVolume.trim()) ?? 0) <= 0) 'объем баллона',
      if (cylinderMaker.trim().isEmpty) 'производитель баллона',
      ..._missingSecondCylinderFields,
      if (!_validCylinderProductionDate(cylinderProductionDate))
        'полную дату выпуска баллона',
      if (!const ['СНГ', 'КПГ'].contains(cylinderFuel.trim()))
        'тип газа (СНГ или КПГ)',
      if (reducerName.trim().isEmpty) 'название редуктора',
      if (controlUnitName.trim().isEmpty)
        'название электронного блока управления',
    ];
    if (missing.isNotEmpty) {
      throw StateError('Заполните: ${missing.join(', ')}');
    }
    if (_editingQualityInspection) {
      if (!await _restoreInspectionPoint()) {
        throw StateError(
          'Не удалось получить координаты. Проверьте доступ к геолокации.',
        );
      }
      final parts = vehicleMakeModel.trim().split(RegExp(r'\s+'));
      final detail = await repositories.inspections.updateQualityData(
        draftInspectionId!,
        {
          'certificateNumber': _normalizeCertificateNumber(
            inspectionCertificateNumber,
          ),
          'inspectionDate': _dateOnly(inspectionIssuedAt),
          'usesTwoCylinders': usesTwoCylinders,
          'secondCylinder': _secondCylinderPayload,
          'secondCylinderSerial': usesTwoCylinders
              ? secondCylinderNumber.trim()
              : null,
          'owner': {
            'fullName': ownerName.trim(),
            'kind': ownerKind == 'Юридическое лицо'
                ? 'legal_entity'
                : 'individual',
            if (ownerKind == 'Юридическое лицо') 'bin': ownerId.trim(),
            if (ownerKind != 'Юридическое лицо') 'iin': ownerId.trim(),
            'phone': ownerPhone.trim(),
            'address': ownerAddress.trim(),
          },
          'vehicle': {
            'vin': vehicleVin.trim().toUpperCase(),
            'plateNumber': vehiclePlate.trim().toUpperCase(),
            'make': parts.first,
            'model': parts.skip(1).join(' '),
            'year': int.tryParse(vehicleYear.trim()),
          },
          'cylinder': {
            'serialNumber': cylinderNumber.trim(),
            'shape': cylinderShape,
            'manufacturer': cylinderMaker.trim(),
            'volumeLiters': int.tryParse(cylinderVolume.trim()) ?? 0,
            'fuelType': cylinderFuel,
            'reducerName': reducerName.trim(),
            'controlUnitName': controlUnitName.trim(),
            'producedAt': cylinderProductionDate.trim(),
          },
        },
      );
      selectedInspection = detail;
      return detail.id;
    }
    final organizationId = await _inspectionOrganizationId();
    if (draftInspectionId != null && !await _restoreInspectionPoint()) {
      throw StateError(
        'Не удалось получить координаты. Проверьте доступ к геолокации.',
      );
    }
    final position = !AppEnvironment.isDemo
        ? await _inspectionLocation.point()
        : await _bestInspectionPosition();
    if (position == null) {
      throw StateError(
        'Не удалось получить координаты. Проверьте доступ к геолокации.',
      );
    }
    final certificateNumber = _normalizeCertificateNumber(
      inspectionCertificateNumber,
    );
    final makeModelParts = vehicleMakeModel.trim().split(RegExp(r'\s+'));
    final make = makeModelParts.isEmpty || makeModelParts.first.isEmpty
        ? 'Не указано'
        : makeModelParts.first;
    final model = makeModelParts.length <= 1
        ? 'Не указано'
        : makeModelParts.sublist(1).join(' ');
    if (kIsWeb && !AppEnvironment.isDemo) {
      final owner = currentUser?.id;
      final privateId = _localDraftId ??= newInspectionDraftId();
      await _persistInspectionRecovery(
        immediateRemote: true,
        retryRemote: true,
      );
      await _remoteDraftQueue.timeout(const Duration(seconds: 100));
      if (!mounted || currentUser?.id != owner || _localDraftId != privateId) {
        throw StateError('Заполнение инспекции прервано');
      }
      if (_draftConflict || !_fullySyncedDraftIds.contains(privateId)) {
        if (!_draftConflict &&
            _draftsWaitingForConnection.contains(privateId)) {
          throw const ApiException(
            0,
            'Нет связи. Данные сохранены на устройстве.',
          );
        }
        throw StateError(
          'Сначала сохраните актуальный черновик на сервере. Повторите сохранение.',
        );
      }
      final detail = await repositories.inspections.saveInspectorDraft({
        'draftKey': privateId,
        'draftVersion': _draftVersions[privateId],
        'draftToken': repositories.api.draftEditorTokens[privateId],
        'organizationId': organizationId,
        if (draftInspectionId != null) 'inspectionId': draftInspectionId,
        'certificateNumber': certificateNumber,
        'inspectionDate': _dateOnly(inspectionIssuedAt),
        'usesTwoCylinders': usesTwoCylinders,
        'secondCylinderSerial': usesTwoCylinders
            ? secondCylinderNumber.trim()
            : null,
        'secondCylinder': _secondCylinderPayload,
        'lat': position.latitude,
        'lng': position.longitude,
        'address': _inspectionLocation.address,
        'owner': {
          'fullName': ownerName.trim(),
          'phone': ownerPhone.trim(),
          'kind': ownerKind == 'Юридическое лицо'
              ? 'legal_entity'
              : 'individual',
          if (ownerKind == 'Юридическое лицо') 'bin': ownerId.trim(),
          if (ownerKind != 'Юридическое лицо') 'iin': ownerId.trim(),
          'address': ownerAddress.trim(),
        },
        'vehicle': {
          'vin': vehicleVin.trim().toUpperCase(),
          'plateNumber': vehiclePlate.trim().toUpperCase(),
          'make': make,
          'model': model,
          'year': int.tryParse(vehicleYear.trim()),
        },
        'cylinder': {
          'serialNumber': cylinderNumber.trim(),
          'shape': cylinderShape,
          'manufacturer': cylinderMaker.trim(),
          'volumeLiters': int.tryParse(cylinderVolume.trim()) ?? 0,
          'fuelType': cylinderFuel.trim(),
          'reducerName': reducerName.trim(),
          'controlUnitName': controlUnitName.trim(),
          'producedAt': cylinderProductionDate.trim(),
        },
      });
      draftInspectionId = detail.id;
      draftVehicleId = detail.vehicleId;
      selectedInspection = detail;
      // The server uses the private UUID for initial creation, so even a lost
      // response retries the same business record. Persist legacy links too.
      await _persistInspectionRecovery(immediateRemote: true);
      await _loadMyInspections();
      return detail.id;
    }
    final vehicleId = await repositories.inspections.createVehicle(
      vin: vehicleVin.trim().toUpperCase(),
      plateNumber: vehiclePlate.trim().toUpperCase(),
      make: make,
      model: model,
      year: null,
      ownerPhone: ownerPhone.trim().isNotEmpty
          ? ownerPhone.trim()
          : '+7000${vehicleVin.trim().hashCode.abs().toString().padLeft(9, '0').substring(0, 9)}',
      ownerName: ownerName.trim().isEmpty ? 'Владелец ТС' : ownerName.trim(),
      ownerIin: ownerKind == 'Юридическое лицо' ? '' : ownerId.trim(),
      ownerKind: ownerKind == 'Юридическое лицо'
          ? 'legal_entity'
          : 'individual',
      ownerBin: ownerKind == 'Юридическое лицо' ? ownerId.trim() : '',
      ownerAddress: ownerAddress.trim(),
      cylinderSerial: cylinderNumber.trim(),
      cylinderShape: cylinderShape,
      cylinderManufacturer: cylinderMaker.trim().isEmpty
          ? 'Не указано'
          : cylinderMaker.trim(),
      volumeLiters: int.tryParse(cylinderVolume.trim()) ?? 0,
      producedDate: cylinderProductionDate.trim(),
      fuelType: cylinderFuel.trim(),
      inspectionDate: _dateOnly(inspectionIssuedAt),
      reducerName: reducerName.trim(),
      controlUnitName: controlUnitName.trim(),
    );
    if (draftInspectionId != null) {
      final detail = await repositories.inspections.updateData(
        inspectionId: draftInspectionId!,
        vehicleId: vehicleId,
        certificateNumber: certificateNumber,
        usesTwoCylinders: usesTwoCylinders,
        secondCylinderSerial: secondCylinderNumber.trim(),
        secondCylinder: _secondCylinderPayload,
      );
      draftVehicleId = vehicleId;
      selectedInspection = detail;
      await _loadMyInspections();
      return draftInspectionId!;
    }
    final inspectionId = await repositories.inspections.create(
      organizationId,
      vehicleId,
      certificateNumber: certificateNumber,
      usesTwoCylinders: usesTwoCylinders,
      secondCylinderSerial: secondCylinderNumber.trim(),
      secondCylinder: _secondCylinderPayload,
      lat: position.latitude,
      lng: position.longitude,
    );
    draftVehicleId = vehicleId;
    draftInspectionId = inspectionId;
    // Persist the server ID before uploading files or refreshing other screens.
    await _persistInspectionRecovery();
    await _loadMyInspections();
    return inspectionId;
  }

  Future<void> _chooseInspectionDestination() async {
    if (_inspectionSubmitting || _checkingSelectedFile) return;
    if (_editingQualityInspection) return _submitInspection();
    final owner = currentUser?.id;
    final draft = _localDraftId ??= newInspectionDraftId();
    setState(() => _inspectionSubmitting = true);
    InspectionDestination? destination;
    try {
      destination = await chooseInspectionDestination(context);
    } finally {
      if (mounted) setState(() => _inspectionSubmitting = false);
    }
    if (!mounted ||
        screen != 23 ||
        currentUser?.id != owner ||
        _localDraftId != draft) {
      return;
    }
    if (destination == InspectionDestination.draft) {
      await _saveInspectionAsDraft();
    } else if (destination == InspectionDestination.quality) {
      await _submitInspection();
    }
  }

  void _leaveSavedInspection(
    String message, {
    String? submittedDraftId,
    InspectionSummary? submittedInspection,
  }) {
    _remoteDraftTimer?.cancel();
    _recoveryTimer?.cancel();
    final restoring = _restoringRecovery;
    _restoringRecovery = true;
    try {
      if (submittedInspection != null) selectedInspection = submittedInspection;
      go(submittedInspection == null ? 14 : 40);
      setState(() {
        _localDraftId = null;
        _lastDraftStep = 15;
        _correctionReturnStep = null;
        _recoveryCompleted = false;
        _draftConflict = false;
        _history.removeWhere((step) => step >= 15 && step <= 23);
        if (submittedDraftId != null) {
          _savedDrafts.removeWhere((draft) => draft.id == submittedDraftId);
        }
        _webInspectionInProgress = false;
        apiState = message;
        cylinderPhotoBytes = null;
        vehiclePhotoBytes = null;
        techPassportPhotoBytes = null;
        packageDocumentBytes = const {};
        draftVehicleId = null;
        draftInspectionId = null;
        protectedInspectionPhotosLocked = false;
      });
    } finally {
      _restoringRecovery = restoring;
    }
    markWebChangesSaved();
  }

  Future<void> _saveInspectionAsDraft() async {
    if (_inspectionSubmitting || !_canRecover) return;
    final owner = currentUser!.id;
    final id = _localDraftId ??= newInspectionDraftId();
    setState(() => _inspectionSubmitting = true);
    try {
      await _persistInspectionRecovery(
        immediateRemote: true,
        retryRemote: true,
      );
      if (kIsWeb) await _remoteDraftQueue.timeout(const Duration(seconds: 100));
      if (!mounted ||
          currentUser?.id != owner ||
          _localDraftId != id ||
          screen != 23) {
        return;
      }
      final saved = (kIsWeb
          ? _fullySyncedDraftIds.contains(id) && !_draftConflict
          : _lastDraftLocalSaveOk);
      if (!saved) {
        throw StateError(
          _draftSyncErrors[id] ??
              'Не удалось сохранить черновик на сервере. Не закрывайте страницу и повторите сохранение.',
        );
      }
      _leaveSavedInspection('Инспекция сохранена в черновики');
      await _loadSavedDrafts();
    } catch (error) {
      if (mounted && currentUser?.id == owner) {
        setState(
          () => apiState = error is StateError
              ? error.message
              : 'Не удалось сохранить черновик. Повторите сохранение.',
        );
      }
    } finally {
      if (mounted) setState(() => _inspectionSubmitting = false);
    }
  }

  Future<void> _finishQualitySubmission(
    String owner,
    String? id,
    InspectionSummary submitted,
  ) async {
    if (!mounted || currentUser?.id != owner || _localDraftId != id) return;
    _recoveryCompleted = true;
    if (id != null) _finishedDraftIds.add(id);
    _remoteDraftTimer?.cancel();
    await _remoteDraftQueue;
    _recoveryTimer?.cancel();
    if (!mounted || currentUser?.id != owner || _localDraftId != id) return;
    try {
      if (id != null) {
        await _recovery.clearDraft(owner, id);
        if (kIsWeb) {
          await repositories.inspections.removeDraft(id);
          // The server confirmed removal after an accepted quality submission.
          // A subsequent release of that deleted draft is unnecessary.
          if (_activeEditingDraftId == id) {
            _activeEditingDraftId = null;
            _draftLeaseTimer?.cancel();
          }
          _releasedDraftIds.add(id);
        }
      } else {
        await _recovery.clear(owner);
      }
    } catch (_) {}
    if (!mounted || currentUser?.id != owner || _localDraftId != id) return;
    _leaveSavedInspection(
      'Инспекция отправлена в отдел качества',
      submittedDraftId: id,
      submittedInspection: submitted,
    );
    unawaited(_loadMyInspections(silent: true));
    unawaited(_loadSavedDrafts());
  }

  Future<void> _submitInspection() async {
    if (_inspectionSubmitting || _checkingSelectedFile) return;
    final ownerAtClick = currentUser?.id;
    final draftAtClick = _localDraftId;
    final intentAtClick = _inspectionIntent;
    final retryInPlace =
        kIsWeb &&
        screen == 23 &&
        !_editingQualityInspection &&
        draftAtClick != null;
    bool stillOnTheSameReview() =>
        mounted &&
        screen == 23 &&
        _inspectionIntent == intentAtClick &&
        currentUser?.id == ownerAtClick &&
        _localDraftId == draftAtClick;
    setState(() => _inspectionSubmitting = true);
    Future<Position?>? finishRequest;
    Future<void> submitOnce() async {
      if (_editingQualityInspection) {
        final id = await _ensureInspectionDraft();
        await _uploadPendingInspectionFiles(id);
        final detail = await repositories.inspections.detail(id);
        if (!mounted) return;
        setState(() {
          selectedInspection = detail;
          qualityConfirmed = false;
          draftInspectionId = null;
          draftVehicleId = null;
          apiState = 'Исправления сохранены';
        });
        await _loadMyInspections();
        _webInspectionInProgress = false;
        markWebChangesSaved();
        go(40);
        return;
      }

      final owner = currentUser?.id;
      if (owner == null) throw StateError('Войдите в аккаунт инспектора');
      if (draftInspectionId != null) {
        final privateId = _localDraftId;
        final existing = await repositories.inspections.detail(
          draftInspectionId!,
        );
        if (qualityInspectionStatuses.contains(existing.status)) {
          await _finishQualitySubmission(owner, privateId, existing);
          return;
        }
      }
      final missingLocal = <String>[
        if (usesTwoCylinders && !_hasPackagePhoto('cylinder_label_2'))
          'Фото бирки второго баллона',
        if (!_hasInspectionPhoto(cylinderPhotoUploaded, cylinderPhotoBytes))
          'фото бирки баллона',
        if (!_hasInspectionPhoto(vehiclePhotoUploaded, vehiclePhotoBytes))
          'фото автомобиля',
        if (!_hasInspectionPhoto(
          techPassportPhotoUploaded,
          techPassportPhotoBytes,
        ))
          'фото техпаспорта',
        for (final entry in _inspectionPackageDocuments.entries)
          if (!_hasPackagePhoto(entry.key)) entry.value,
      ];
      if (missingLocal.isNotEmpty) {
        final message = 'Не хватает: ${missingLocal.join(', ')}';
        setState(() => apiState = message);
        _goToMissingInspectionStep(message);
        return;
      }
      final inspectionId = await _ensureInspectionDraft();
      final privateId = _localDraftId;
      setState(() => apiState = 'Загрузка фото и документов');
      await _uploadPendingInspectionFiles(inspectionId);
      final readiness = await repositories.inspections.readiness(inspectionId);
      if (!readiness.ready) {
        final missing = readiness.missing
            .map((item) => inspectionRequiredLabels[item] ?? item)
            .join(', ');
        final message = 'Не хватает: $missing';
        setState(() => apiState = message);
        _goToMissingInspectionStep(message);
        return;
      }
      final finish = await (finishRequest ??= _tryCurrentPosition());
      if (!mounted ||
          currentUser?.id != owner ||
          _inspectionIntent != intentAtClick ||
          _localDraftId != privateId ||
          (retryInPlace && !stillOnTheSameReview())) {
        return;
      }
      if (finish == null) {
        throw StateError(
          'Ошибка: не удалось определить место завершения инспекции. Разрешите геолокацию и повторите отправку.',
        );
      }
      final confirmed = await repositories.inspections.submitToQuality(
        inspectionId,
        draftId: _localDraftId,
        finishPosition: {
          'latitude': finish.latitude,
          'longitude': finish.longitude,
        },
      );
      if (!mounted || currentUser?.id != owner) return;
      await _finishQualitySubmission(owner, privateId, confirmed);
    }

    try {
      const waits = [1, 2, 4, 8, 12];
      for (var attempt = 0; ; attempt++) {
        try {
          await submitOnce();
          break;
        } catch (error) {
          if (!retryInPlace ||
              !isDraftTransportFailure(error) ||
              attempt >= waits.length) {
            rethrow;
          }
          if (!stillOnTheSameReview()) return;
          setState(
            () => apiState =
                'Ждём связи. Данные сохранены, отправка продолжится в этом окне.',
          );
          await Future<void>.delayed(Duration(seconds: waits[attempt]));
          if (!stillOnTheSameReview()) return;
        }
      }
    } catch (error) {
      final message = error is StateError
          ? error.message
          : error is ApiException
          ? _inspectionSubmitErrorText(error)
          : 'Ошибка отправки инспекции: ${error.toString()}';
      if (mounted) {
        setState(() => apiState = message);
        await _persistInspectionRecovery();
        if (mounted &&
            !(error is ApiException &&
                (error.statusCode == 403 || error.statusCode == 409))) {
          _goToMissingInspectionStep(message);
        }
      }
    } finally {
      if (mounted) setState(() => _inspectionSubmitting = false);
    }
  }

  String _inspectionSubmitErrorText(ApiException error) {
    if (error.statusCode == 401) {
      return 'Сессия истекла. Войдите заново по паролю.';
    }
    if (error.statusCode == 403) {
      if (error.message.contains('leader') ||
          error.message.contains('руковод')) {
        return 'Только руководитель ИО может отправить свидетельство в реестр';
      }
      return 'Нет доступа к этой инспекции';
    }
    final clean = error.message
        .replaceFirst(RegExp(r'^ApiException\(\d+\):\s*'), '')
        .replaceFirst('Exception: ', '')
        .trim();
    if (clean.isEmpty) return 'Ошибка отправки инспекции';
    return clean.startsWith('Ошибка:') ? clean : 'Ошибка: $clean';
  }

  void _goToMissingInspectionStep(String message) {
    // A conflicting number is not a missing form field. Keep the filled review.
    if (message.toLowerCase().contains('с таким номером')) return;
    final lower = message.toLowerCase();
    if (screen == 23) _correctionReturnStep = 23;
    if (lower.contains('бирк')) {
      go(18);
      return;
    }
    if (lower.contains('фото автомобиля')) {
      go(19);
      return;
    }
    if (_inspectionPackageDocuments.values.any(
      (label) => lower.contains(label.toLowerCase()),
    )) {
      go(22);
      return;
    }
    if (message.toLowerCase().contains('техпаспорт')) {
      go(20);
      return;
    }
    if (message.contains('владель') ||
        message.contains('свидетель') ||
        message.contains('телефон') ||
        message.contains('адрес проживания')) {
      go(15);
      return;
    }
    if (message.contains('госномер') || message.contains('VIN')) {
      go(16);
      return;
    }
    if (message.contains('тип газа') ||
        message.contains('баллон') ||
        message.contains('редуктор') ||
        message.contains('электронного блока')) {
      go(17);
      return;
    }
    if (message.contains('техпаспорта')) go(20);
  }

  Future<void> _uploadPendingInspectionFiles(String inspectionId) async {
    if (kIsWeb && _localDraftId != null) {
      _remoteDraftTimer?.cancel();
      final snapshot = _inspectionRecoverySnapshot();
      _queueDraftSync(currentUser!.id, snapshot);
      await _remoteDraftQueue;
      if (_draftConflict) {
        throw StateError(draftSyncConflictMessage);
      }
    }
    String uploadFilename(String kind, String? name, List<int> bytes) {
      if (name?.trim().isNotEmpty == true) return name!;
      final signature = String.fromCharCodes(bytes.take(12));
      final extension = signature.startsWith('%PDF-')
          ? 'pdf'
          : bytes.length >= 4 &&
                bytes[0] == 137 &&
                signature.substring(1, 4) == 'PNG'
          ? 'png'
          : signature.startsWith('RIFF') && signature.endsWith('WEBP')
          ? 'webp'
          : 'jpg';
      return '$kind.$extension';
    }

    Future<void> uploadPhotoIfNeeded({
      required String kind,
      required String? filename,
      required List<int>? bytes,
      required Position? position,
      required bool uploaded,
    }) async {
      if (uploaded || bytes == null || bytes.isEmpty) return;
      final effectiveName = uploadFilename(kind, filename, bytes);
      if (kind == 'tech_passport' &&
          effectiveName.toLowerCase().endsWith('.pdf') &&
          mounted) {
        setState(
          () => apiState =
              'Проверка техпаспорта: распознавание документа и данных автомобиля',
        );
      }
      final resolvedPosition = position ?? await _inspectionLocation.point();
      final draftType = kind == 'cylinder'
          ? 'primary_cylinder'
          : kind == 'vehicle'
          ? 'primary_vehicle'
          : 'primary_tech';
      if (_localDraftId != null && _hasSyncedDraftFile(draftType, bytes)) {
        await repositories.inspections.attachDraftFile(
          _localDraftId!,
          inspectionId,
          draftType,
          lat: resolvedPosition?.latitude,
          lng: resolvedPosition?.longitude,
        );
      } else {
        await repositories.inspections.uploadPhoto(
          inspectionId: inspectionId,
          type: _inspectionPhotoType(kind),
          filename: effectiveName,
          bytes: bytes,
          lat: resolvedPosition?.latitude,
          lng: resolvedPosition?.longitude,
        );
      }
      if (!mounted) return;
      setState(() {
        if (kind == 'cylinder') cylinderPhotoUploaded = true;
        if (kind == 'vehicle') vehiclePhotoUploaded = true;
        if (kind == 'tech_passport') techPassportPhotoUploaded = true;
      });
    }

    await uploadPhotoIfNeeded(
      kind: 'cylinder',
      filename: cylinderPhotoName,
      bytes: cylinderPhotoBytes,
      position: cylinderPhotoPosition,
      uploaded: cylinderPhotoUploaded,
    );
    await uploadPhotoIfNeeded(
      kind: 'vehicle',
      filename: vehiclePhotoName,
      bytes: vehiclePhotoBytes,
      position: vehiclePhotoPosition,
      uploaded: vehiclePhotoUploaded,
    );
    await uploadPhotoIfNeeded(
      kind: 'tech_passport',
      filename: techPassportPhotoName,
      bytes: techPassportPhotoBytes,
      position: techPassportPhotoPosition,
      uploaded: techPassportPhotoUploaded,
    );

    for (final entry in packageDocumentBytes.entries) {
      if (entry.key == 'applicant_questionnaire') continue;
      if (!usesTwoCylinders &&
          secondCylinderDocumentTypes.contains(entry.key)) {
        continue;
      }
      if (packageDocumentUploaded[entry.key] == true) continue;
      final position =
          packageDocumentPositions[entry.key] ??
          await _inspectionLocation.point();
      if (_localDraftId != null &&
          _hasSyncedDraftFile(entry.key, entry.value)) {
        await repositories.inspections.attachDraftFile(
          _localDraftId!,
          inspectionId,
          entry.key,
          lat: position?.latitude,
          lng: position?.longitude,
        );
      } else {
        await repositories.inspections.uploadPhoto(
          inspectionId: inspectionId,
          type: entry.key,
          filename: uploadFilename(
            entry.key,
            packageDocumentNames[entry.key],
            entry.value,
          ),
          bytes: entry.value,
          lat: position?.latitude,
          lng: position?.longitude,
        );
      }
      if (!mounted) return;
      setState(() {
        packageDocumentUploaded = {...packageDocumentUploaded, entry.key: true};
      });
    }
  }

  Future<void> _approveInspectionToRegistry(
    InspectionSummary inspection,
  ) async {
    if (qualityBusy) return;
    if (!_isInspectionManager) {
      setState(() => apiState = 'Только руководитель ИО отправляет в реестр');
      return;
    }
    setState(() {
      qualityBusy = true;
      apiState = 'Отправляем свидетельство в реестр…';
    });
    try {
      final detail = await repositories.inspections.confirmInspectionTransition(
        inspection.id,
        action: 'approved',
        expected: const {'approved'},
        requireIssuedCertificate: true,
      );
      if (mounted && screen == 40 && selectedInspection?.id == inspection.id) {
        setState(() {
          selectedInspection = detail;
          apiState = 'Свидетельство отправлено в реестр';
        });
      }
      unawaited(_loadMyInspections(silent: true));
    } catch (error) {
      if (mounted && screen == 40 && selectedInspection?.id == inspection.id) {
        setState(() => apiState = _inspectionStatusUpdateError(error));
      }
    } finally {
      if (mounted) setState(() => qualityBusy = false);
    }
  }

  Future<void> _returnInspectionForCorrection(
    InspectionSummary inspection,
  ) async {
    if (qualityBusy) return;
    if (!_isInspectionManager && !_isQualityControl) {
      setState(
        () => apiState =
            'Только контроль качества или руководитель ИО возвращает на исправление',
      );
      return;
    }
    final managerReturn = inspection.status == 'quality_approved';
    setState(() {
      qualityBusy = true;
      apiState = 'Возвращаем инспекцию на исправление…';
    });
    try {
      final detail = await repositories.inspections.confirmInspectionTransition(
        inspection.id,
        action: 'rejected',
        expected: {managerReturn ? 'submitted' : 'rejected'},
      );
      if (mounted && screen == 40 && selectedInspection?.id == inspection.id) {
        setState(() {
          selectedInspection = detail;
          qualityConfirmed = false;
          apiState = managerReturn
              ? 'Инспекция возвращена в контроль качества на исправление'
              : 'Инспекция отправлена инспектору на исправление';
        });
      }
      unawaited(_loadMyInspections(silent: true));
    } catch (error) {
      if (mounted && screen == 40 && selectedInspection?.id == inspection.id) {
        setState(() => apiState = _inspectionStatusUpdateError(error));
      }
    } finally {
      if (mounted) setState(() => qualityBusy = false);
    }
  }

  Future<String> _inspectionOrganizationId() async {
    if (organizations.isEmpty) {
      organizations = await repositories.organizations.list(type: _roleCode);
    }
    final bin = authBin.trim();
    final exact = organizations.where((item) => item.bin == bin);
    final own = exact.isNotEmpty
        ? exact.first
        : organizations.firstWhere(
            (item) => item.type == _roleCode && item.id.isNotEmpty,
            orElse: () => organizations.first,
          );
    if (own.id.isEmpty) throw StateError('Organization not found');
    return own.id;
  }

  String _inspectionPhotoType(String kind) {
    return switch (kind) {
      'cylinder' => 'cylinder_label',
      'vehicle' => 'vehicle_photo',
      'tech_passport' => 'tech_passport',
      _ => 'photo',
    };
  }

  Future<void> _goOwnerNext() async {
    if (_ownerNextBusy) return;
    final missing = <String>[
      if (ownerName.trim().isEmpty) 'ФИО / наименование владельца',
      if (ownerKind == 'Юридическое лицо' &&
          !RegExp(r'^\d{12}$').hasMatch(ownerId.trim()))
        'БИН из 12 цифр',
      if (inspectionCertificateNumber.trim().isEmpty) 'номер свидетельства',
    ];
    if (missing.isNotEmpty) {
      setState(() => apiState = 'Заполните: ${missing.join(', ')}');
      return;
    }
    final number = _normalizeCertificateNumber(inspectionCertificateNumber);
    final userId = currentUser?.id;
    final inspectionId = draftInspectionId;
    final vin = vehicleVin;
    final bin = authBin.trim();
    final location = _inspectionLocation;
    bool stillCurrent() =>
        mounted &&
        screen == 15 &&
        currentUser?.id == userId &&
        identical(location, _inspectionLocation) &&
        draftInspectionId == inspectionId &&
        vehicleVin == vin &&
        authBin.trim() == bin &&
        _normalizeCertificateNumber(inspectionCertificateNumber) == number;
    _ownerNextBusy = true;
    setState(() => apiState = 'Проверка номера свидетельства');
    try {
      final availability = await repositories.inspections
          .checkCertificateNumber(
            number,
            inspectionId: inspectionId,
            vehicleVin: vin,
            organizationId: await _inspectionOrganizationId(),
          );
      if (!stillCurrent()) return;
      if (!availability.allowed) {
        if (mounted) {
          setState(
            () => apiState =
                'Свидетельство с таким номером уже есть в этом инспекционном органе',
          );
        }
        return;
      }
      InspectionSummary? resumed;
      if (inspectionId == null && availability.resumeInspectionId != null) {
        resumed = await repositories.inspections.detail(
          availability.resumeInspectionId!,
        );
        if (!stillCurrent()) return;
        if (resumed.createdById != userId ||
            !['draft', 'rejected'].contains(resumed.status) ||
            _normalizeCertificateNumber(resumed.certificateNumber) != number) {
          throw StateError(
            'Свидетельство с таким номером уже есть в этом инспекционном органе',
          );
        }
        // Keep the current private form and photos. Only attach its business
        // identity; never open a new form or replace newer entered values.
      }
      if (!AppEnvironment.isDemo) {
        if (draftInspectionId != null) {
          if (!await _restoreInspectionPoint()) return;
        }
        if (await _inspectionLocation.point() == null) {
          throw StateError(
            'Не удалось получить координаты. Проверьте доступ к геолокации.',
          );
        }
      }
      if (!stillCurrent()) return;
      if (resumed != null) {
        draftInspectionId = resumed.id;
        draftVehicleId = resumed.vehicleId;
        selectedInspection = resumed;
        if (vehicleVin.trim().isEmpty) vehicleVin = resumed.vehicleVin;
        if (vehiclePlate.trim().isEmpty) vehiclePlate = resumed.vehiclePlate;
        if (vehicleMakeModel.trim().isEmpty) {
          vehicleMakeModel = resumed.vehicleName;
        }
        if (vehicleYear.trim().isEmpty) vehicleYear = resumed.vehicleYear;
        if (ownerAddress.trim().isEmpty) ownerAddress = resumed.ownerAddress;
        if (ownerPhone.trim().isEmpty) ownerPhone = resumed.ownerPhone;
        if (cylinderNumber.trim().isEmpty) {
          cylinderNumber = resumed.cylinderSerial;
          cylinderShape = resumed.cylinderShape;
          cylinderMaker = resumed.cylinderManufacturer;
          cylinderVolume = resumed.cylinderVolume;
          reducerName = resumed.reducerName;
          controlUnitName = resumed.controlUnitName;
          cylinderFuel = resumed.cylinderFuelType;
          cylinderProductionDate = resumed.cylinderProducedAt;
          usesTwoCylinders = resumed.usesTwoCylinders;
          secondCylinderNumber = resumed.secondCylinderSerial;
          secondCylinderValues = resumed.secondCylinder.formValues;
        }
        final types = resumed.files.map((file) => file.type).toSet();
        if (cylinderPhotoBytes?.isNotEmpty != true &&
            types.contains('cylinder_label')) {
          cylinderPhotoUploaded = true;
        }
        if (vehiclePhotoBytes?.isNotEmpty != true &&
            types.contains('vehicle_photo')) {
          vehiclePhotoUploaded = true;
        }
        if (techPassportPhotoBytes?.isNotEmpty != true &&
            types.contains('tech_passport')) {
          techPassportPhotoUploaded = true;
        }
        for (final file in resumed.files) {
          if (_inspectionPackageDocuments.containsKey(file.type) &&
              packageDocumentBytes[file.type]?.isNotEmpty != true) {
            packageDocumentUploaded[file.type] = true;
            packageDocumentNames.putIfAbsent(
              file.type,
              () => inspectionRequiredLabels[file.type] ?? file.type,
            );
          }
        }
      }
      setState(() => apiState = '');
      go(16);
      await _persistInspectionRecovery(immediateRemote: true);
    } catch (error) {
      if (stillCurrent()) {
        setState(
          () => apiState = error is ApiException
              ? error.message
              : error is StateError
              ? error.message
              : 'Ошибка проверки номера',
        );
      }
    } finally {
      _ownerNextBusy = false;
      if (mounted &&
          screen == 15 &&
          !stillCurrent() &&
          apiState == 'Проверка номера свидетельства') {
        setState(() => apiState = '');
      }
    }
  }

  void _goVehicleNext() {
    final missing = <String>[
      if (vehiclePlate.trim().isEmpty) 'госномер',
      if (vehicleVin.trim().isEmpty) 'VIN',
    ];
    if (missing.isNotEmpty) {
      setState(() => apiState = 'Заполните: ${missing.join(', ')}');
      return;
    }
    go(17);
  }

  Future<void> _goCylinderNext() async {
    if (!_hasCylinderShape) {
      setState(() => apiState = cylinderShapeRequiredMessage);
      return;
    }
    final missing = <String>[
      if (!const ['СНГ', 'КПГ'].contains(cylinderFuel.trim()))
        'тип газа (СНГ или КПГ)',
      if (cylinderNumber.trim().isEmpty) 'номер баллона',
      if (usesTwoCylinders && secondCylinderNumber.trim().isEmpty)
        'номер второго баллона',
      if (usesTwoCylinders &&
          secondCylinderNumber.trim().toUpperCase() ==
              cylinderNumber.trim().toUpperCase())
        'разные номера первого и второго баллонов',
      if ((int.tryParse(cylinderVolume.trim()) ?? 0) <= 0) 'объем баллона',
      if (cylinderMaker.trim().isEmpty) 'производитель баллона',
      ..._missingSecondCylinderFields,
      if (!_validCylinderProductionDate(cylinderProductionDate))
        'полную дату выпуска баллона',
      if (reducerName.trim().isEmpty) 'название редуктора',
      if (controlUnitName.trim().isEmpty)
        'название электронного блока управления',
    ];
    if (missing.isNotEmpty) {
      setState(() => apiState = 'Заполните: ${missing.join(', ')}');
      return;
    }
    setState(() => apiState = '');
    go(18);
  }

  Future<void> _startNewInspection() async {
    if (_startingInspection ||
        _capturingPhoto ||
        _checkingSelectedFile ||
        _inspectionSubmitting) {
      return;
    }
    final intent = ++_inspectionIntent;
    final owner = currentUser?.id;
    _startingInspection = true;
    _openingDraft = false;
    _restoringRecovery = false;
    try {
      if ((_localDraftId != null || (screen >= 15 && screen <= 23)) &&
          !_recoveryCompleted) {
        await _persistInspectionRecovery();
      }
      if (!mounted || currentUser?.id != owner || intent != _inspectionIntent) {
        return;
      }
      _remoteDraftTimer?.cancel();
      if (kIsWeb && _localDraftId != null && !_recoveryCompleted) {
        _queueDraftSync(currentUser!.id, _inspectionRecoverySnapshot());
      }
      if (!_lastDraftLocalSaveOk) {
        await _remoteDraftQueue;
        if (_localDraftId == null || !_remoteDraftIds.contains(_localDraftId)) {
          if (mounted &&
              currentUser?.id == owner &&
              intent == _inspectionIntent) {
            setState(
              () => apiState =
                  _draftSyncErrors[_localDraftId] ??
                  'Не удалось сохранить черновик на сервере. Не закрывайте страницу и повторите сохранение.',
            );
          }
          return;
        }
      }
      if (!mounted || currentUser?.id != owner || intent != _inspectionIntent) {
        return;
      }
      final editing = _activeEditingDraftId;
      if (editing != null && owner != null) {
        // The previous editor is already checkpointed above. Queue its release
        // after its final write, but do not make a different draft wait on it.
        unawaited(_releaseDraftEditor(owner, editing, checkpointSaved: true));
      }
      _pendingDraftPhotos.clear();
      _localDraftId = newInspectionDraftId();
      _lastDraftStep = 15;
      _correctionReturnStep = null;
      _inspectionLocation = _newInspectionLocation();
      _draftConflict = false;
      _recoveryCompleted = false;
      setState(() {
        selectedInspection = null;
        draftVehicleId = null;
        draftInspectionId = null;
        inspectionCertificateNumber = '';
        ownerId = '';
        ownerName = '';
        ownerPhone = '';
        ownerAddress = '';
        ownerKind = 'Физическое лицо';
        inspectionIssuedAt = _todayIsoDate();
        vehiclePlate = '';
        vehicleVin = '';
        vehicleMakeModel = '';
        vehicleYear = '';
        vehicleColor = '';
        cylinderNumber = '';
        usesTwoCylinders = false;
        secondCylinderNumber = '';
        secondCylinderValues = {};
        cylinderMaker = '';
        cylinderVolume = '';
        cylinderProductionDate = '';
        cylinderFuel = '';
        reducerName = '';
        controlUnitName = '';
        cylinderShape = '';
        cylinderPhotoName = null;
        cylinderPhotoBytes = null;
        cylinderPhotoPosition = null;
        cylinderPhotoUploaded = false;
        vehiclePhotoName = null;
        vehiclePhotoBytes = null;
        vehiclePhotoPosition = null;
        vehiclePhotoUploaded = false;
        techPassportPhotoName = null;
        techPassportPhotoBytes = null;
        techPassportPhotoPosition = null;
        techPassportPhotoUploaded = false;
        documentFileName = null;
        packageDocumentNames = const {};
        packageDocumentBytes = const {};
        packageDocumentPositions = const {};
        packageDocumentUploaded = const {};
        protectedInspectionPhotosLocked = false;
        _history
          ..clear()
          ..add(_homeScreenForRoleCode(_roleCode));
        screen = 15;
        _webInspectionInProgress = true;
        apiState = '';
      });
      _rememberInspectionNavigation();
      unawaited(_warmInspectionLocation());
      await _persistInspectionRecovery();
    } finally {
      _startingInspection = false;
    }
  }

  String get _roleCode {
    if (role.startsWith('Проверка')) return 'public_check';
    if (role.startsWith('Инсп')) return 'inspection_org';
    if (role.startsWith('Оператор')) return 'operator';
    if (role.startsWith('НЦА')) return 'nca';
    if (role.startsWith('Контроль')) return controlRoleCode;
    if (role.startsWith('Гос')) return 'government';
    return 'public_check';
  }

  bool _hasInspectionPhoto(bool uploaded, List<int>? bytes) =>
      uploaded || bytes?.isNotEmpty == true;

  bool _hasPackagePhoto(String type) => _hasInspectionPhoto(
    packageDocumentUploaded[type] == true,
    packageDocumentBytes[type],
  );

  bool get _requiresApplicantPhotos =>
      !_editingQualityInspection ||
      selectedInspection?.requireApplicantPhotos == true;

  ({int step, String message})? _missingPhotoBefore(int target) {
    if (target > 18 &&
        !_hasInspectionPhoto(cylinderPhotoUploaded, cylinderPhotoBytes)) {
      return (step: 18, message: 'Ошибка: Добавьте фото бирки баллона');
    }
    if (target > 18 &&
        usesTwoCylinders &&
        !_hasPackagePhoto('cylinder_label_2')) {
      return (step: 18, message: 'Добавьте фото бирки второго баллона');
    }
    if (target > 19 &&
        !_hasInspectionPhoto(vehiclePhotoUploaded, vehiclePhotoBytes)) {
      return (step: 19, message: 'Ошибка: Добавьте фото автомобиля');
    }
    if (target > 20 &&
        !_hasInspectionPhoto(
          techPassportPhotoUploaded,
          techPassportPhotoBytes,
        )) {
      return (step: 20, message: 'Ошибка: Добавьте техпаспорт');
    }
    if (target > 22) {
      final missing = _inspectionPackageDocuments.entries.where(
        (entry) =>
            (_requiresApplicantPhotos ||
                protectedInspectionDocuments.contains(entry.key)) &&
            !_hasPackagePhoto(entry.key),
      );
      if (missing.isNotEmpty) {
        return (
          step: 22,
          message:
              'Не хватает: ${missing.map((entry) => entry.value).join(', ')}',
        );
      }
    }
    return null;
  }

  void go(int index) {
    if (_capturingPhoto || _checkingSelectedFile || _openingDraft) return;
    final requested =
        _correctionReturnStep != null &&
            screen >= 15 &&
            screen < 23 &&
            index == screen + 1
        ? _correctionReturnStep!
        : index.clamp(0, 40);
    final target = passwordChangeToken != null && requested >= 4
        ? 3
        : sessionNotice.isNotEmpty &&
              currentUser == null &&
              _roleCode != 'public_check' &&
              requested >= 4
        ? 2
        : requested;
    if (target == screen) return;
    _inspectionIntent++;
    if (target >= 15 && target <= 23 && target > screen) {
      final missing = _missingPhotoBefore(target);
      if (missing != null) {
        setState(() => apiState = missing.message);
        if (missing.step != screen) go(missing.step);
        return;
      }
    }
    if (screen >= 15 && screen <= 23) {
      _lastDraftStep = screen;
      unawaited(_persistInspectionRecovery());
    }
    if (target < 15 || target > 23) {
      _webInspectionInProgress = false;
      unawaited(_loadSavedDrafts());
    }
    if (target >= 15 && target <= 23) {
      _webInspectionInProgress = true;
      setWebUpdateBusy('screen', true);
    }
    setState(() {
      _history.add(screen);
      screen = target;
      if (target == _correctionReturnStep) _correctionReturnStep = null;
    });
    _rememberInspectionNavigation();
    if (target == 38) unawaited(_loadNotifications(silent: true));
    if (target >= 15 && target <= 23) {
      unawaited(_persistInspectionRecovery());
    }
  }

  bool _isAuthScreen(int index) => index >= 0 && index <= 3;

  bool get _hasEnteredMainFlow =>
      screen >= 4 || currentUser != null || _history.any((item) => item >= 4);

  bool _canReturnTo(int index) {
    if (_hasEnteredMainFlow && _isAuthScreen(index)) return false;
    return true;
  }

  bool get _canGoBackNow {
    if (screen >= 15 &&
        screen <= 23 &&
        (_capturingPhoto ||
            _checkingSelectedFile ||
            _openingDraft ||
            _inspectionSubmitting)) {
      return false;
    }
    if (screen > 15 && screen <= 23) return true;
    final home = _homeScreenForRoleCode(_roleCode);
    return _history.any(_canReturnTo) ||
        (_hasEnteredMainFlow && screen != home && !_isAuthScreen(screen));
  }

  void back() {
    if (screen >= 15 && screen <= 23) {
      if (_capturingPhoto ||
          _checkingSelectedFile ||
          _openingDraft ||
          _inspectionSubmitting) {
        return;
      }
      _inspectionIntent++;
      // Inspection steps have a fixed order, independent of how the draft opened.
      _history.removeWhere((step) => step >= 15 && step <= 23);
      if (screen > 15) {
        setState(() => screen -= 1);
        _rememberInspectionNavigation();
        _lastDraftStep = screen;
        unawaited(_persistInspectionRecovery());
        return;
      }
      _lastDraftStep = screen;
      unawaited(_persistInspectionRecovery());
      _webInspectionInProgress = false;
    }
    if (screen == 3 && passwordChangeToken != null) {
      setState(() {
        passwordChangeToken = null;
        newPassword = '';
        confirmPassword = '';
        _history.clear();
        screen = 2;
      });
      return;
    }
    _inspectionIntent++;
    final home = _homeScreenForRoleCode(_roleCode);
    while (_history.isNotEmpty) {
      final previous = _history.removeLast();
      if (!_canReturnTo(previous)) continue;
      setState(() => screen = previous);
      _rememberInspectionNavigation();
      return;
    }
    if (_hasEnteredMainFlow && screen != home && !_isAuthScreen(screen)) {
      setState(() => screen = home);
    }
    _rememberInspectionNavigation();
  }

  void next() => go(screen + 1);

  Future<void> _openInspectionDetail(InspectionSummary inspection) async {
    if (!_isQualityControl &&
        (inspection.status == 'draft' || inspection.status == 'rejected')) {
      // The private form may contain newer fields and original files that a
      // failed submission has not yet copied into the business record.
      final owner = currentUser?.id;
      final intent = ++_inspectionIntent;
      await _loadSavedDrafts();
      if (!mounted || currentUser?.id != owner || intent != _inspectionIntent) {
        return;
      }
      final matching = _savedDrafts
          .where((draft) => draft.fields['draftInspectionId'] == inspection.id)
          .toList();
      if (matching.isNotEmpty) {
        await _resumeSavedDraft(matching.first);
        return;
      }
      await _continueInspectionDraft(
        inspection,
        forceDataStep: inspection.status == 'rejected',
      );
      return;
    }
    final owner = currentUser?.id;
    final workspace = repositories.api.inspectionWorkspace;
    final from = screen;
    final intent = ++_inspectionIntent;
    bool current() =>
        mounted &&
        currentUser?.id == owner &&
        repositories.api.inspectionWorkspace == workspace &&
        screen == from &&
        _inspectionIntent == intent;
    setState(() => apiState = 'Загрузка инспекции');
    try {
      String? claimError;
      if (_isQualityControl && inspection.status == 'submitted') {
        try {
          await repositories.inspections.claimQualityReview(inspection.id);
        } on ApiException catch (error) {
          if (error.statusCode != 409) rethrow;
          claimError = error.message;
        }
      }
      if (!current()) return;
      final detail = await repositories.inspections.detail(inspection.id);
      if (!current()) return;
      setState(() {
        selectedInspection = detail;
        qualityConfirmed = false;
        apiState = claimError ?? 'Инспекция загружена';
      });
      go(40);
      if (_isQualityControl) unawaited(_loadMyInspections(silent: true));
    } catch (error) {
      if (!current()) return;
      setState(
        () => apiState = error is ApiException
            ? error.message
            : 'Не удалось открыть инспекцию. Повторите попытку.',
      );
    }
  }

  Future<void> _continueInspectionDraft(
    InspectionSummary inspection, {
    bool forceDataStep = false,
    bool lockProtectedPhotos = false,
  }) async {
    if (_openingDraft) return;
    final owner = currentUser?.id;
    final intent = ++_inspectionIntent;
    if (_localDraftId != null && !_recoveryCompleted) {
      await _persistInspectionRecovery();
    }
    if (!mounted || currentUser?.id != owner || intent != _inspectionIntent) {
      return;
    }
    _remoteDraftTimer?.cancel();
    if (kIsWeb && _localDraftId != null && !_recoveryCompleted) {
      _queueDraftSync(currentUser!.id, _inspectionRecoverySnapshot());
    }
    _localDraftId = newInspectionDraftId();
    _lastDraftStep = 15;
    _correctionReturnStep = null;
    _inspectionLocation = _newInspectionLocation();
    _draftConflict = false;
    _recoveryCompleted = false;
    _openingDraft = true;
    setState(() => apiState = 'Загрузка черновика');
    try {
      final detail = await repositories.inspections.detail(inspection.id);
      if (!mounted || currentUser?.id != owner || intent != _inspectionIntent) {
        return;
      }
      final fileTypes = detail.files.map((file) => file.type).toSet();
      final packageUploaded = <String, bool>{
        for (final type in [
          ...cylinderPackageDocuments(detail.usesTwoCylinders).keys,
          'cylinder_label_2',
          'tech_passport_back',
        ])
          type: fileTypes.contains(type),
      };
      final packageNames = <String, String>{
        for (final file in detail.files)
          if ((cylinderPackageDocuments(
                    detail.usesTwoCylinders,
                  ).containsKey(file.type) ||
                  file.type == 'cylinder_label_2') ||
              file.type == 'tech_passport_back')
            file.type: inspectionRequiredLabels[file.type] ?? file.type,
      };
      setState(() {
        cylinderPhotoBytes = null;
        cylinderPhotoName = null;
        vehiclePhotoBytes = null;
        vehiclePhotoName = null;
        techPassportPhotoBytes = null;
        techPassportPhotoName = null;
        packageDocumentBytes = {};
        packageDocumentPositions = {};
        selectedInspection = detail;
        _adoptSavedInspectionLocation(detail);
        draftInspectionId = detail.id;
        draftVehicleId = detail.vehicleId.isEmpty ? null : detail.vehicleId;
        inspectionCertificateNumber = detail.certificateNumber;
        ownerKind = detail.ownerKind == 'legal_entity'
            ? 'Юридическое лицо'
            : 'Физическое лицо';
        ownerId = detail.ownerKind == 'legal_entity'
            ? detail.ownerBin
            : detail.ownerIin;
        ownerName = detail.ownerName;
        ownerPhone = detail.ownerPhone;
        ownerAddress = detail.ownerAddress;
        inspectionIssuedAt = detail.cylinderInspectedAt.isNotEmpty
            ? detail.cylinderInspectedAt
            : detail.certificateIssuedAt.isNotEmpty
            ? detail.certificateIssuedAt
            : detail.createdAt.isNotEmpty
            ? detail.createdAt
            : _todayIsoDate();
        vehiclePlate = detail.vehiclePlate;
        vehicleVin = detail.vehicleVin;
        vehicleMakeModel = detail.vehicleName;
        vehicleYear = detail.vehicleYear;
        cylinderNumber = detail.cylinderSerial;
        cylinderShape = '';
        usesTwoCylinders = detail.usesTwoCylinders;
        secondCylinderNumber = detail.secondCylinderSerial;
        secondCylinderValues = detail.secondCylinder.formValues;
        cylinderShape = detail.cylinderShape;
        cylinderMaker = detail.cylinderManufacturer;
        cylinderVolume = detail.cylinderVolume;
        reducerName = detail.reducerName;
        controlUnitName = detail.controlUnitName;
        cylinderFuel = detail.cylinderFuelType;
        cylinderProductionDate = detail.cylinderProducedAt;
        cylinderPhotoUploaded = fileTypes.contains('cylinder_label');
        vehiclePhotoUploaded = fileTypes.contains('vehicle_photo');
        techPassportPhotoUploaded = fileTypes.contains('tech_passport');
        packageDocumentUploaded = packageUploaded;
        packageDocumentNames = packageNames;
        protectedInspectionPhotosLocked = lockProtectedPhotos;
        apiState = 'Черновик открыт';
      });
      _openingDraft = false;
      if (forceDataStep) {
        go(15);
      } else if (!cylinderPhotoUploaded ||
          (usesTwoCylinders &&
              packageDocumentUploaded['cylinder_label_2'] != true)) {
        go(18);
      } else if (!vehiclePhotoUploaded) {
        go(19);
      } else if (!techPassportPhotoUploaded) {
        go(20);
      } else if (!_inspectionPackageDocuments.keys.every(fileTypes.contains)) {
        go(22);
      } else {
        go(23);
      }
      unawaited(_warmInspectionLocation());
    } catch (_) {
      if (mounted && currentUser?.id == owner && intent == _inspectionIntent) {
        setState(() => apiState = 'Ошибка открытия черновика');
      }
    } finally {
      if (intent == _inspectionIntent) _openingDraft = false;
    }
  }

  Future<void> _logout() async {
    await _persistInspectionRecovery();
    _remoteDraftTimer?.cancel();
    if (kIsWeb &&
        currentUser != null &&
        _localDraftId != null &&
        !_recoveryCompleted) {
      _queueDraftSync(currentUser!.id, _inspectionRecoverySnapshot());
      try {
        await _remoteDraftQueue.timeout(const Duration(seconds: 20));
      } catch (_) {}
    }
    await repositories.auth.logout();
    if (!mounted) return;
    setState(() {
      _forgetDraftAccount();
      currentUser = null;
      role = 'Проверка свидетельства';
      authPhone = '+7';
      authBin = '';
      authPassword = '';
      passwordChangeToken = null;
      newPassword = '';
      confirmPassword = '';
      myInspections = const [];
      selectedEmployee = null;
      employeeActivityDateFrom = '';
      employeeActivityDateTo = '';
      _history.clear();
      screen = 0;
      sessionNotice = '';
      _webInspectionInProgress = false;
      markWebChangesSaved();
      apiState = 'Вы вышли из аккаунта';
    });
  }

  @override
  Widget build(BuildContext context) {
    if (screen >= 15 && screen <= 23) _webInspectionInProgress = true;
    if (_webPreviousScreen != null && _webPreviousScreen! <= 3 && screen >= 4) {
      markWebChangesSaved();
    }
    _webPreviousScreen = screen;
    setWebPushAvailable(currentUser != null && !bootstrapping && screen >= 4);
    setWebUpdateBusy(
      'screen',
      bootstrapping ||
          _webInspectionInProgress ||
          (screen == 2 && (authBusy || authPassword.isNotEmpty)) ||
          screen == 3 ||
          screen == 40 ||
          qualityBusy ||
          _inspectionSubmitting,
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) back();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        backgroundColor: const Color(0xFFEFF7F3),
        body: Center(
          child: DesignFrame(
            child: _NavScope(
              go: go,
              back: back,
              canGoBack: _canGoBackNow,
              publicMode: _roleCode == 'public_check',
              homeScreen: _homeScreenForRoleCode(_roleCode),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: KeyedSubtree(
                      key: ValueKey('ersi-screen-$screen'),
                      child: InspectionInputScope(
                        enabled: screen >= 15 && screen <= 23,
                        onCompleted: () => unawaited(
                          _persistInspectionRecovery(immediateRemote: true),
                        ),
                        child: PhotoRotationScope(
                          busy: qualityBusy,
                          onRotate: _ownsQualityReview
                              ? _rotateInspectionPhoto
                              : null,
                          child: _QualityInspectionScope(
                            number:
                                _isQualityControl &&
                                    (screen == 40 ||
                                        (screen >= 15 &&
                                            screen <= 23 &&
                                            _editingQualityInspection))
                                ? selectedInspection?.certificateNumber
                                : null,
                            child: _buildScreen(),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (screen <= 2)
                    const Positioned(
                      top: 12,
                      right: 16,
                      child: SafeArea(bottom: false, child: LanguageSwitch()),
                    ),
                  if (widget.showStepper)
                    Positioned(
                      right: 12,
                      top: 6,
                      child: _ScreenStepper(
                        index: screen,
                        onPrev: () => go(screen - 1),
                        onNext: () => go(screen + 1),
                      ),
                    ),
                  if (!AppEnvironment.isDemo &&
                      _AppAlertBanner.shouldShow(apiState))
                    Positioned(
                      left: 18,
                      right: 18,
                      top: screen <= 2 ? 82 : 16,
                      child: _AppAlertBanner(
                        text: apiState,
                        onClose: () => setState(() => apiState = ''),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildScreen() {
    if (_sessionRestorePending) {
      return _SessionReconnect(onRetry: _retrySessionRestore);
    }
    if (bootstrapping && widget.initialScreen == 0) {
      return const _SessionLoading();
    }
    return switch (screen) {
      0 => _Splash(
        legalTitle: legalTitle,
        legalExcerpt: legalExcerpt,
        legalBody: legalBody,
        onObserver: () {
          setState(() => role = 'Проверка свидетельства');
          go(4);
        },
        onActivity: () => go(1),
      ),
      1 => _RoleSelect(
        selected: role,
        onRole: (value) {
          setState(() => role = value);
          if (value == 'Проверка свидетельства') go(4);
        },
        onNext: () => go(2),
      ),
      2 => _Login(
        role: role,
        notice: sessionNotice,
        phone: authPhone,
        bin: authBin,
        onPhone: (value) => setState(() => authPhone = value),
        onBin: (value) => setState(() => authBin = value),
        password: authPassword,
        onPassword: (value) => setState(() => authPassword = value),
        onForgot: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PasswordAccessScreen(
              auth: repositories.auth,
              bin: authBin,
              phone: authPhone,
            ),
          ),
        ),
        onLogin: _passwordLogin,
        isLoading: authBusy,
      ),
      3 => _PasswordChangeScreen(
        newPassword: newPassword,
        confirmation: confirmPassword,
        busy: authBusy,
        onPassword: (value) => setState(() => newPassword = value),
        onConfirmation: (value) => setState(() => confirmPassword = value),
        onConfirm: _completePasswordChange,
        onBack: () {
          setState(() {
            passwordChangeToken = null;
            newPassword = '';
            confirmPassword = '';
          });
          go(2);
        },
      ),
      4 => _UserHome(
        go: go,
        banners: banners,
        plateNumber: publicPlateNumber,
        vinLast3: publicVinLast3,
        result: publicCertificateResult,
        searched: publicCertificateSearched,
        checking: publicCertificateChecking,
        onPlateNumber: (value) => setState(() {
          publicPlateNumber = value;
          publicCertificateSearched = false;
          publicCertificateChecking = false;
          publicCertificateResult = null;
        }),
        onVinLast3: (value) => setState(() {
          publicVinLast3 = value;
          publicCertificateSearched = false;
          publicCertificateChecking = false;
          publicCertificateResult = null;
        }),
        onSearch: _publicCertificateCheck,
      ),
      5 => _SearchVin(
        value: vinQuery,
        onChanged: (value) => setState(() => vinQuery = value),
        onSearch: () => _searchRegistry(vinQuery),
      ),
      6 => _SearchBin(
        value: vinQuery,
        onChanged: (value) => setState(() => vinQuery = value),
        onSearch: () => _searchRegistry(vinQuery),
      ),
      7 => _Results(
        query: lastSearchQuery,
        results: registryResults,
        onOpen: (vehicle) {
          setState(() => selectedRegistryVehicle = vehicle);
          go(8);
        },
      ),
      8 => _Certificate(
        go: go,
        vehicle:
            publicCertificateResult ??
            selectedRegistryVehicle ??
            (registryResults.isEmpty ? null : registryResults.first),
      ),
      9 => _DocumentView(
        vehicle:
            publicCertificateResult ??
            selectedRegistryVehicle ??
            (registryResults.isEmpty ? null : registryResults.first),
      ),
      10 => _LawInfo(title: legalTitle, excerpt: legalExcerpt, body: legalBody),
      11 => _OrgMap(
        go: go,
        organizations: organizations,
        certificates: controlCertificates,
        onReload: _loadOrganizations,
        onOpenCertificate: _openControlCertificate,
        onOpenOrganization: _trackOrganizationView,
      ),
      12 => _InspectionOrgCard(go: go),
      13 => _InstallerCard(go: go),
      14 => _InspectorHome(
        workspacePicker: _inspectionWorkspacePicker(),
        localDrafts: _draftCards(),
        go: go,
        inspections: myInspections,
        organization: _currentInspectionOrganization,
        onTopUp: _currentInspectionOrganization == null
            ? null
            : () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => BankInvoiceScreen(
                    payments: repositories.payments,
                    organizationId: _currentInspectionOrganization!.id,
                    organizationName: _currentInspectionOrganization!.name,
                  ),
                ),
              ),
        isManager: _isInspectionManager,
        isQualityControl: _isQualityControl,
        reviewerId: currentUser?.id ?? '',
        onReload: () async {
          await Future.wait([_loadOrganizations(), _loadMyInspections()]);
        },
        onNewInspection: _startNewInspection,
        onImportXlsx: _pickImportXlsx,
        onOpenInspection: _openInspectionDetail,
      ),
      15 => _OwnerStep(
        certificateScopeKey:
            '${currentUser?.id}:${_currentInspectionOrganization?.id}:$draftInspectionId:$vehicleVin',
        checkCertificateNumber: (number) async {
          final inspectionId = draftInspectionId;
          final vin = vehicleVin;
          final organizationId = await _inspectionOrganizationId();
          return repositories.inspections.isCertificateNumberAvailable(
            _normalizeCertificateNumber(number),
            inspectionId: inspectionId,
            vehicleVin: vin,
            organizationId: organizationId,
          );
        },
        reviewFiles:
            selectedInspection?.files
                .where(
                  (file) => [
                    'applicant_application',
                    'tech_passport',
                    'tech_passport_back',
                  ].contains(file.type),
                )
                .toList() ??
            const [],
        inspectionDate: inspectionIssuedAt,
        ownerPhone: ownerPhone,
        ownerIin: ownerId,
        editingQuality: _editingQualityInspection,
        onInspectionDate: (value) => setState(() => inspectionIssuedAt = value),
        onOwnerPhone: (value) => setState(() => ownerPhone = value),
        onOwnerIin: (value) => setState(() => ownerId = value),
        certificateNumber: inspectionCertificateNumber,
        ownerName: ownerName,
        ownerAddress: ownerAddress,
        ownerKind: ownerKind,
        onCertificateNumber: (value) => setState(
          () =>
              inspectionCertificateNumber = _normalizeCertificateNumber(value),
        ),
        onOwnerKind: (value) => setState(() {
          if (ownerKind != value) ownerId = '';
          ownerKind = value;
        }),
        onOwnerName: (value) => setState(() => ownerName = value),
        onOwnerAddress: (value) => setState(() => ownerAddress = value),
        onNext: _goOwnerNext,
      ),
      16 => _VehicleStep(
        reviewFiles:
            selectedInspection?.files
                .where(
                  (file) => [
                    'tech_passport',
                    'tech_passport_back',
                    'vehicle_photo',
                  ].contains(file.type),
                )
                .toList() ??
            const [],
        year: vehicleYear,
        editingQuality: _editingQualityInspection,
        onYear: (value) => setState(() => vehicleYear = value),
        plate: vehiclePlate,
        vin: vehicleVin,
        makeModel: vehicleMakeModel,
        onPlate: (value) => setState(() => vehiclePlate = value.toUpperCase()),
        onVin: (value) => setState(() => vehicleVin = value.toUpperCase()),
        onMakeModel: (value) => setState(() => vehicleMakeModel = value),
        onNext: _goVehicleNext,
      ),
      17 => _CylinderStep(
        reviewFiles:
            selectedInspection?.files
                .where(
                  (file) => [
                    'cylinder_label',
                    'cylinder_label_2',
                  ].contains(file.type),
                )
                .toList() ??
            const [],
        editingQuality: _editingQualityInspection,
        usesTwoCylinders: usesTwoCylinders,
        secondNumber: secondCylinderNumber,
        secondValues: secondCylinderValues,
        onSecondValue: (key, value) => setState(
          () => secondCylinderValues = {...secondCylinderValues, key: value},
        ),
        onTwoCylinders: _setTwoCylinders,
        onSecondNumber: (value) => setState(() {
          secondCylinderNumber = value;
          _resetSecondCylinderDocuments();
        }),
        number: cylinderNumber,
        maker: cylinderMaker,
        volume: cylinderVolume,
        year: cylinderProductionDate,
        fuel: cylinderFuel,
        reducerName: reducerName,
        controlUnitName: controlUnitName,
        reducerOptions: reducerOptions,
        controlUnitOptions: controlUnitOptions,
        makerOptions: cylinderMakerOptions,
        shape: cylinderShape,
        onNumber: (value) => setState(() => cylinderNumber = value),
        onMaker: (value) => setState(() => cylinderMaker = value),
        onVolume: (value) => setState(() => cylinderVolume = value),
        onYear: (value) => setState(() => cylinderProductionDate = value),
        onFuel: (value) => setState(() => cylinderFuel = value),
        onReducerName: (value) => setState(() => reducerName = value),
        onControlUnitName: (value) => setState(() => controlUnitName = value),
        onShape: (value) => setState(() {
          cylinderShape = value;
          if (apiState == cylinderShapeRequiredMessage) apiState = '';
        }),
        onNext: _goCylinderNext,
      ),
      18 => _PhotoStep(
        step: 4,
        labelPhoto: true,
        title: usesTwoCylinders
            ? 'Фото бирки первого баллона'
            : 'Фото бирки баллона',
        secondary: usesTwoCylinders
            ? Column(
                children: [
                  const SizedBox(height: 12),
                  const Text('Фото бирки второго баллона', style: _section),
                  _PrimaryButton(
                    text: 'Камера: второй баллон',
                    icon: Icons.camera_alt_rounded,
                    onTap: () => _pickInspectionDocument(
                      'cylinder_label_2',
                      'Фото бирки второго баллона',
                      camera: true,
                    ),
                  ),
                  _PrimaryButton(
                    text: 'Выбрать файл: второй баллон',
                    icon: Icons.upload_file_rounded,
                    onTap: () => _pickInspectionDocument(
                      'cylinder_label_2',
                      'Фото бирки второго баллона',
                    ),
                  ),
                  if (packageDocumentNames['cylinder_label_2'] != null)
                    Text(
                      packageDocumentUploaded['cylinder_label_2'] == true
                          ? 'Загружено'
                          : 'Фото выбрано',
                      style: _section,
                    ),
                  for (final file
                      in selectedInspection?.files.where(
                            (file) =>
                                file.type == 'cylinder_label_2' &&
                                file.cylinderSerial ==
                                    secondCylinderNumber.trim(),
                          ) ??
                          <InspectionFileInfo>[])
                    _InspectionFileCard(file: file),
                ],
              )
            : null,
        caption: 'Бирка целиком и баллон вокруг неё',
        photoName: cylinderPhotoName,
        photoBytes: cylinderPhotoBytes,
        uploaded: cylinderPhotoUploaded,
        locked: protectedInspectionPhotosLocked && cylinderPhotoUploaded,
        onCamera: () => _captureInspectionPhoto('cylinder'),
        onNext: () => go(19),
      ),
      19 => _PhotoStep(
        step: 5,
        title: 'Фото автомобиля',
        caption: 'Сфотографируйте автомобиль целиком',
        photoName: vehiclePhotoName,
        photoBytes: vehiclePhotoBytes,
        uploaded: vehiclePhotoUploaded,
        locked: protectedInspectionPhotosLocked && vehiclePhotoUploaded,
        onCamera: () => _captureInspectionPhoto('vehicle'),
        onNext: () => go(20),
      ),
      20 => _PhotoStep(
        step: 6,
        title: 'Техпаспорт',
        passportMode: true,
        onUploadPhoto: () => _pickTechPassportFile(pdf: false),
        onUploadPdf: () => _pickTechPassportFile(pdf: true),
        existingFiles:
            selectedInspection?.files
                .where((file) => file.type == 'tech_passport')
                .toList() ??
            const [],
        caption: 'Сфотографируйте бумажный техпаспорт или загрузите файл',
        photoName: techPassportPhotoName,
        photoBytes: techPassportPhotoBytes,
        uploaded: techPassportPhotoUploaded,
        locked:
            !_editingQualityInspection &&
            protectedInspectionPhotosLocked &&
            techPassportPhotoUploaded,
        secondary: _techPassportPdf
            ? null
            : Column(
                children: [
                  const SizedBox(height: 16),
                  const Text(
                    'ОБРАТНАЯ СТОРОНА ТЕХПАСПОРТА — НЕОБЯЗАТЕЛЬНО',
                    style: _section,
                  ),
                  if (packageDocumentBytes['tech_passport_back'] != null)
                    _PhotoBox(
                      caption: 'Обратная сторона техпаспорта',
                      imageBytes: packageDocumentBytes['tech_passport_back'],
                      onTap: () => _pickInspectionDocument(
                        'tech_passport_back',
                        'Обратная сторона техпаспорта',
                        camera: true,
                      ),
                    ),
                  for (final file
                      in selectedInspection?.files.where(
                            (file) => file.type == 'tech_passport_back',
                          ) ??
                          <InspectionFileInfo>[])
                    if (packageDocumentBytes['tech_passport_back'] == null)
                      _InspectionFileCard(file: file),
                  _PrimaryButton(
                    text: 'Загрузить фото второй стороны',
                    icon: Icons.upload_file_rounded,
                    onTap: () => _pickInspectionDocument(
                      'tech_passport_back',
                      'Обратная сторона техпаспорта',
                    ),
                  ),
                  _PrimaryButton(
                    text: 'Сфотографировать вторую сторону',
                    icon: Icons.camera_alt_rounded,
                    onTap: () => _pickInspectionDocument(
                      'tech_passport_back',
                      'Обратная сторона техпаспорта',
                      camera: true,
                    ),
                  ),
                ],
              ),
        onCamera: () => _captureInspectionPhoto('tech_passport'),
        onNext: () => go(21),
      ),
      21 => _ValidityStep(
        issuedAt: inspectionIssuedAt,
        validUntil: _plusYearsIso(inspectionIssuedAt, 2),
        onNext: () => go(22),
      ),
      22 => _DocumentScanStep(
        usesTwoCylinders: usesTwoCylinders,
        names: packageDocumentNames,
        uploaded: packageDocumentUploaded,
        selected: packageDocumentBytes.entries
            .where((entry) => entry.value.isNotEmpty)
            .map((entry) => entry.key)
            .toSet(),
        readOnly: _isQualityControl,
        requireApplicantPhotos: _requiresApplicantPhotos,
        onCamera: (type, label) =>
            _pickInspectionDocument(type, label, camera: true),
        onUpload: _pickInspectionDocument,
        onNext: () => go(23),
      ),
      23 => _ReviewStep(
        busy: _inspectionSubmitting,
        onSubmit: _chooseInspectionDestination,
        editingQuality: _editingQualityInspection,
      ),
      24 => _InspectorHome(
        localDrafts: _draftCards(),
        go: go,
        inspections: myInspections,
        organization: _currentInspectionOrganization,
        isManager: _isInspectionManager,
        isQualityControl: _isQualityControl,
        reviewerId: currentUser?.id ?? '',
        onReload: _loadMyInspections,
        onNewInspection: _startNewInspection,
        onImportXlsx: _pickImportXlsx,
        onOpenInspection: _openInspectionDetail,
      ),
      25 => _InspectorHome(
        go: go,
        inspections: myInspections,
        organization: _currentInspectionOrganization,
        isManager: _isInspectionManager,
        isQualityControl: _isQualityControl,
        reviewerId: currentUser?.id ?? '',
        onReload: _loadMyInspections,
        onNewInspection: _startNewInspection,
        onImportXlsx: _pickImportXlsx,
        onOpenInspection: _openInspectionDetail,
      ),
      26 => _InspectorHome(
        go: go,
        inspections: myInspections,
        organization: _currentInspectionOrganization,
        isManager: _isInspectionManager,
        isQualityControl: _isQualityControl,
        reviewerId: currentUser?.id ?? '',
        onReload: _loadMyInspections,
        onNewInspection: _startNewInspection,
        onImportXlsx: _pickImportXlsx,
        onOpenInspection: _openInspectionDetail,
      ),
      27 => _InspectorHome(
        go: go,
        inspections: myInspections,
        organization: _currentInspectionOrganization,
        isManager: _isInspectionManager,
        isQualityControl: _isQualityControl,
        reviewerId: currentUser?.id ?? '',
        onReload: _loadMyInspections,
        onNewInspection: _startNewInspection,
        onImportXlsx: _pickImportXlsx,
        onOpenInspection: _openInspectionDetail,
      ),
      28 => _OperatorHome(go: go),
      29 => _VideoCenter(go: go),
      30 => _LiveCamera(),
      31 => _CameraApi(),
      32 => _VideoAudit(),
      33 => _ManageInspectors(go: go),
      34 => _BlockInspector(),
      35 => _Promotion(
        promoted: promoted,
        onChanged: (value) => setState(() => promoted = value),
      ),
      36 => _GovHome(
        go: go,
        certificates: controlCertificates,
        onReload: _loadControlCertificates,
      ),
      37 => _GovRegistry(
        go: go,
        certificates: controlCertificates,
        plateNumber: controlPlateNumber,
        vinLast3: controlVinLast3,
        dateFrom: controlDateFrom,
        dateTo: controlDateTo,
        onPlateNumber: (value) => setState(() => controlPlateNumber = value),
        onVinLast3: (value) => setState(() => controlVinLast3 = value),
        onDateFrom: (value) => setState(() => controlDateFrom = value),
        onDateTo: (value) => setState(() => controlDateTo = value),
        onSearch: _searchControlCertificates,
        onClear: _clearControlCertificateFilters,
        onReload: _loadControlCertificates,
        onOpen: _openControlCertificate,
      ),
      38 => _Notifications(
        go: go,
        notifications: notifications,
        onReload: _loadNotifications,
        onOpen: _openNotification,
      ),
      39 => _ProfileSecurity(
        go: go,
        onPassword: () async {
          final changed = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => PasswordAccessScreen(
                auth: repositories.auth,
                change: true,
                bin: authBin,
                phone: currentUser?.phone ?? '',
              ),
            ),
          );
          if (changed == true && mounted) _logout();
        },
        onRecoveryRequests: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                PasswordAccessScreen(auth: repositories.auth, manager: true),
          ),
        ),
        onLogout: _logout,
        user: currentUser,
        roleLabel: role,
        history: viewHistory,
        inspectionOrganization: _currentInspectionOrganization,
        inspections: myInspections,
        isInspectionManager: _isInspectionManager,
        selectedEmployee: selectedEmployee,
        employeeActivityDateFrom: employeeActivityDateFrom,
        employeeActivityDateTo: employeeActivityDateTo,
        onSelectEmployee: (employee) =>
            setState(() => selectedEmployee = employee),
        onCloseEmployee: () => setState(() => selectedEmployee = null),
        onEmployeeDateFrom: (value) =>
            setState(() => employeeActivityDateFrom = value),
        onEmployeeDateTo: (value) =>
            setState(() => employeeActivityDateTo = value),
        onReloadHistory: _loadViewHistory,
        language: Localizations.localeOf(context).languageCode == 'kk'
            ? 'Қазақша'
            : 'Русский',
        onLanguage: (value) => AppLanguage.maybeOf(
          context,
        )?.setLocale(Locale(value == 'Қазақша' ? 'kk' : 'ru')),
      ),
      _ => _InspectionDetailScreen(
        inspection: selectedInspection,
        canApprove:
            _isInspectionManager &&
            selectedInspection?.status == 'quality_approved',
        canEdit: _ownsQualityReview,
        isQualityControl: _isQualityControl,
        onReleaseQuality: _releaseQualityReview,
        canReturn:
            (_ownsQualityReview) ||
            (_isInspectionManager &&
                selectedInspection?.status == 'quality_approved'),
        canQualityReview: _ownsQualityReview,
        qualityConfirmed: qualityConfirmed,
        qualityBusy: qualityBusy,
        onUploadQuality: () => _uploadQualityCertificate(),
        onUploadSecondQuality: () => _uploadQualityCertificate(second: true),
        onConfirmQuality: _confirmQuality,
        onQualityChecked: (value) => setState(() => qualityConfirmed = value),
        onApprove: selectedInspection == null
            ? null
            : () => _approveInspectionToRegistry(selectedInspection!),
        onEdit: selectedInspection == null
            ? null
            : () => _continueInspectionDraft(
                selectedInspection!,
                forceDataStep: true,
                lockProtectedPhotos: false,
              ),
        onReturnForCorrection: selectedInspection == null
            ? null
            : () => _returnInspectionForCorrection(selectedInspection!),
      ),
    };
  }
}

class _NavScope extends InheritedWidget {
  const _NavScope({
    required this.go,
    required this.back,
    required this.canGoBack,
    required this.publicMode,
    required this.homeScreen,
    required super.child,
  });

  final void Function(int) go;
  final VoidCallback back;
  final bool canGoBack;
  final bool publicMode;
  final int homeScreen;

  static void Function(int)? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<_NavScope>()?.go;
  }

  static VoidCallback? backOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<_NavScope>()?.back;
  }

  static bool canGoBackOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<_NavScope>()?.canGoBack ??
        false;
  }

  static bool publicModeOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<_NavScope>()
            ?.publicMode ??
        false;
  }

  static int homeScreenOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<_NavScope>()
            ?.homeScreen ??
        4;
  }

  @override
  bool updateShouldNotify(_NavScope oldWidget) =>
      go != oldWidget.go ||
      back != oldWidget.back ||
      canGoBack != oldWidget.canGoBack ||
      publicMode != oldWidget.publicMode ||
      homeScreen != oldWidget.homeScreen;
}

class DesignFrame extends StatelessWidget {
  const DesignFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 900;
        final app = SizedBox(
          width: constraints.maxWidth,
          height: constraints.maxHeight,
          child: DecoratedBox(
            decoration: const BoxDecoration(color: mint),
            child: child,
          ),
        );

        if (isDesktop) {
          return DecoratedBox(
            decoration: const BoxDecoration(color: Color(0xFFEFF7F3)),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: app,
              ),
            ),
          );
        }

        return SizedBox(
          width: constraints.maxWidth,
          height: constraints.maxHeight,
          child: app,
        );
      },
    );
  }
}

class _ScreenStepper extends StatelessWidget {
  const _ScreenStepper({
    required this.index,
    required this.onPrev,
    required this.onNext,
  });

  final int index;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [BoxShadow(color: Color(0x1A00351F), blurRadius: 12)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: index == 0 ? null : onPrev,
            icon: const Icon(Icons.chevron_left, size: 18),
          ),
          Text(
            '${index + 1}/${screenTitles.length}',
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: index == screenTitles.length - 1 ? null : onNext,
            icon: const Icon(Icons.chevron_right, size: 18),
          ),
        ],
      ),
    );
  }
}

enum _AlertTone { success, warning, error, loading }

class _AppAlertBanner extends StatelessWidget {
  const _AppAlertBanner({required this.text, required this.onClose});

  final String text;
  final VoidCallback onClose;

  static bool shouldShow(String text) {
    final value = text.trim();
    if (value.isEmpty) return false;
    final normalized = value.toLowerCase();
    const routine = {
      'api connecting',
      'api online',
      'organizations loaded',
      'инспекции загружены',
      'реестр загружен',
      'уведомления загружены',
      'история загружена',
      'registry loaded',
      'session restored',
      'demo data',
    };
    return !routine.contains(normalized);
  }

  @override
  Widget build(BuildContext context) {
    final tone = _toneFor(text);
    final color = _colorFor(tone);
    final icon = _iconFor(tone);
    final title = _titleFor(tone, text);
    final body = _messageFor(text);
    return Material(
      color: Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 460),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.98),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: color.withValues(alpha: 0.22)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x22002F22),
              blurRadius: 24,
              offset: Offset(0, 12),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    body,
                    maxLines:
                        tone == _AlertTone.error ||
                            text.toLowerCase().contains('геолокац')
                        ? null
                        : 4,
                    overflow:
                        tone == _AlertTone.error ||
                            text.toLowerCase().contains('геолокац')
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: ink,
                      fontSize: 12,
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onClose,
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Icon(Icons.close_rounded, color: muted, size: 18),
              ),
            ),
          ],
        ),
      ),
    );
  }

  _AlertTone _toneFor(String value) {
    final lower = value.toLowerCase();
    if (lower.startsWith('контроль качества:')) return _AlertTone.warning;
    if (lower.startsWith('ошибка:') ||
        (lower.startsWith('черновик') &&
            (lower.contains('редактирует') || lower.contains('измен'))) ||
        (lower.startsWith('откройте') && lower.contains('черновик'))) {
      return _AlertTone.error;
    }
    if (lower.contains('ошибка') ||
        lower.contains('error') ||
        lower.contains('offline') ||
        lower.contains('недоступ') ||
        lower.contains('не удалось') ||
        lower.contains('не различим') ||
        lower.contains('переснимите')) {
      return _AlertTone.error;
    }
    if (lower.contains('загрузка') ||
        lower.contains('поиск') ||
        lower.contains('проверка') ||
        lower.contains('loading')) {
      return _AlertTone.loading;
    }
    if (lower.contains('выберите') ||
        lower.contains('введите') ||
        lower.contains('заполните') ||
        lower.contains('не хватает') ||
        lower.contains('не найден') ||
        lower.contains('уже есть') ||
        lower.contains('только') ||
        lower.contains('разрешите') ||
        lower.contains('включите')) {
      return _AlertTone.warning;
    }
    return _AlertTone.success;
  }

  Color _colorFor(_AlertTone tone) => switch (tone) {
    _AlertTone.error => danger,
    _AlertTone.warning => warn,
    _AlertTone.loading => green,
    _AlertTone.success => green,
  };

  IconData _iconFor(_AlertTone tone) => switch (tone) {
    _AlertTone.error => Icons.error_outline_rounded,
    _AlertTone.warning => Icons.info_outline_rounded,
    _AlertTone.loading => Icons.sync_rounded,
    _AlertTone.success => Icons.check_circle_outline_rounded,
  };

  String _titleFor(_AlertTone tone, String value) {
    final lower = value.toLowerCase();
    if (lower.contains('парол')) return 'ВХОД';
    return switch (tone) {
      _AlertTone.error => 'Не удалось выполнить действие',
      _AlertTone.warning => 'Проверьте данные',
      _AlertTone.loading => 'Выполняется действие',
      _AlertTone.success => 'Готово',
    };
  }

  String _messageFor(String value) {
    return switch (value.trim()) {
      'Authorized' => 'Вход выполнен.',
      'API offline' =>
        'Сервер сейчас недоступен. Проверьте подключение и попробуйте ещё раз.',
      'Login API error' =>
        'Не удалось выполнить вход. Проверьте пароль и данные организации.',
      'Registry API error' =>
        'Не удалось загрузить реестр. Попробуйте ещё раз.',
      'Inspection API error' =>
        'Не удалось открыть инспекцию. Попробуйте ещё раз.',
      _ => value,
    };
  }
}

class _QualityInspectionScope extends InheritedWidget {
  const _QualityInspectionScope({required this.number, required super.child});
  final String? number;
  static String? numberOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_QualityInspectionScope>()
      ?.number;
  @override
  bool updateShouldNotify(_QualityInspectionScope oldWidget) =>
      number != oldWidget.number;
}

class _AppScreen extends StatelessWidget {
  const _AppScreen({
    required this.title,
    required this.subtitle,
    required this.child,
    this.showNav = true,
    this.activeNav = 0,
    this.go,
    this.action,
    this.leadingBack = false,
    this.paymentNav = false,
    this.videoNav = false,
  });

  final String title;
  final String subtitle;
  final Widget child;
  final bool showNav;
  final int activeNav;
  final void Function(int)? go;
  final Widget? action;
  final bool leadingBack;
  final bool paymentNav;
  final bool videoNav;

  @override
  Widget build(BuildContext context) {
    final metrics = ResponsiveMetrics.of(context);
    final body = Column(
      children: [
        _Header(
          title: title,
          subtitle: subtitle,
          action: action,
          leadingBack: leadingBack,
        ),
        Expanded(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(
              metrics.pagePadding,
              metrics.gapS,
              metrics.pagePadding,
              metrics.gapL,
            ),
            child: child,
          ),
        ),
        if (showNav)
          _BottomNav(
            active: activeNav,
            go: go,
            paymentMode: paymentNav,
            videoMode: videoNav,
          ),
      ],
    );
    return Stack(
      children: [
        const Positioned.fill(child: _EcoBackground()),
        SafeArea(child: body),
      ],
    );
  }
}

class _EcoBackground extends StatelessWidget {
  const _EcoBackground();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: mint,
      child: Stack(
        children: [
          Positioned(right: -56, top: -52, child: _Circle(162, mintDeep)),
          Positioned(
            left: -170,
            top: 188,
            child: _Circle(360, Color(0x0D007A4D)),
          ),
          Positioned(
            right: -140,
            bottom: 210,
            child: _Circle(320, Color(0x10007A4D)),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.subtitle,
    this.action,
    this.leadingBack = false,
  });
  final String title;
  final String subtitle;
  final Widget? action;
  final bool leadingBack;

  @override
  Widget build(BuildContext context) {
    final metrics = ResponsiveMetrics.of(context);
    final number = _QualityInspectionScope.numberOf(context);
    final hasNumber = number != null && number.isNotEmpty;
    final canGoBack = leadingBack || _NavScope.canGoBackOf(context);
    final back = _NavScope.backOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        metrics.pagePadding,
        metrics.isCompact ? 8 : 12,
        metrics.pagePadding,
        metrics.isCompact ? 8 : 10,
      ),
      child: _Card(
        elevated: true,
        color: Colors.white,
        padding: EdgeInsets.symmetric(
          horizontal: metrics.isCompact ? 14 : 18,
          vertical: metrics.headerPaddingY,
        ),
        child: Row(
          children: [
            if (canGoBack)
              InkWell(
                onTap: back,
                borderRadius: BorderRadius.circular(21),
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: const BoxDecoration(
                    color: softGreen,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.chevron_left_rounded,
                    color: green,
                    size: 30,
                  ),
                ),
              )
            else
              const _MiniLogo(size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hasNumber)
                    Text(
                      '${tr(context, 'Инспекция')} № $number',
                      key: const ValueKey('quality-inspection-number'),
                      style: const TextStyle(
                        color: green,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  Text(
                    title,
                    maxLines: metrics.isCompact ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ink,
                      fontSize: metrics.isCompact
                          ? (title.length > 24 ? 16 : 19)
                          : (title.length > 26 ? 17 : 21),
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}

class _HeaderIconAction extends StatelessWidget {
  const _HeaderIconAction({required this.icon, required this.onPressed});
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(21),
      child: Container(
        width: 42,
        height: 42,
        decoration: const BoxDecoration(
          color: softGreen,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: green, size: 22),
      ),
    );
  }
}

class _BottomNav extends StatelessWidget {
  const _BottomNav({
    required this.active,
    this.go,
    this.paymentMode = false,
    this.videoMode = false,
  });
  final int active;
  final void Function(int)? go;
  final bool paymentMode;
  final bool videoMode;

  @override
  Widget build(BuildContext context) {
    final metrics = ResponsiveMetrics.of(context);
    final navigate = go ?? _NavScope.maybeOf(context);
    final homeScreen = _NavScope.homeScreenOf(context);
    final publicMode = _NavScope.publicModeOf(context);
    final iconBox = metrics.isCompact ? 38.0 : 44.0;
    final navIconSize = metrics.isCompact ? 20.0 : 22.0;
    final items = publicMode
        ? [
            (Icons.home_rounded, 'Главная', homeScreen),
            (Icons.map_rounded, 'Карта', 11),
            (Icons.gavel_rounded, 'Закон', 10),
          ]
        : paymentMode
        ? [
            (Icons.home_rounded, 'Главная', homeScreen),
            (Icons.receipt_long_rounded, 'Новая', 15),
            (Icons.camera_alt_rounded, 'Камеры', 29),
            (Icons.person_rounded, 'Профиль', 39),
          ]
        : videoMode
        ? [
            (Icons.home_rounded, 'Обзор', 28),
            (Icons.videocam_rounded, 'Видео', 29),
            (Icons.person_rounded, 'Агенты', 33),
            (Icons.share_rounded, 'API', 31),
            (Icons.person_rounded, 'Профиль', 39),
          ]
        : [
            (Icons.home_rounded, 'Главная', homeScreen),
            (Icons.search_rounded, 'Поиск', 5),
            (Icons.map_rounded, 'Карта', 11),
            (Icons.notifications_rounded, 'Увед.', 38),
            (Icons.person_rounded, 'Профиль', 39),
          ];
    return Container(
      height: metrics.bottomNavHeight,
      margin: EdgeInsets.fromLTRB(
        metrics.isCompact ? 10 : 16,
        0,
        metrics.isCompact ? 10 : 16,
        metrics.bottomNavMargin,
      ),
      padding: EdgeInsets.symmetric(
        horizontal: metrics.isCompact ? 8 : 16,
        vertical: metrics.isCompact ? 4 : 7,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1A00351F),
            blurRadius: 22,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          for (var i = 0; i < items.length; i++)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => navigate?.call(items[i].$3),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(
                      child: Container(
                        width: iconBox,
                        height: iconBox,
                        decoration: BoxDecoration(
                          color: active == i ? green : Colors.transparent,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          items[i].$1,
                          color: active == i ? Colors.white : muted,
                          size: navIconSize,
                        ),
                      ),
                    ),
                    SizedBox(height: metrics.isCompact ? 1 : 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        items[i].$2,
                        maxLines: 1,
                        style: TextStyle(
                          color: active == i ? green : muted,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash({
    required this.legalTitle,
    required this.legalExcerpt,
    required this.legalBody,
    required this.onObserver,
    required this.onActivity,
  });
  final String legalTitle;
  final String legalExcerpt;
  final String legalBody;
  final VoidCallback onObserver;
  final VoidCallback onActivity;

  @override
  Widget build(BuildContext context) {
    final metrics = ResponsiveMetrics.of(context);
    return ColoredBox(
      color: darkGreen,
      child: Stack(
        children: [
          Positioned(
            right: -42,
            top: -42,
            child: _Circle(150, green.withValues(alpha: 0.38)),
          ),
          Positioned(
            left: 86,
            top: 150,
            child: _Circle(250, green.withValues(alpha: 0.72)),
          ),
          Positioned(
            left: -120,
            bottom: -90,
            child: _Circle(260, Colors.black.withValues(alpha: 0.12)),
          ),
          SafeArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                metrics.pagePadding,
                0,
                metrics.pagePadding,
                metrics.gapL,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight:
                      metrics.screenHeight -
                      metrics.safeTop -
                      metrics.safeBottom -
                      metrics.gapL,
                ),
                child: Column(
                  children: [
                    SizedBox(height: metrics.isShort ? 20 : 48),
                    const _LogoBig(),
                    SizedBox(height: metrics.isShort ? 24 : 36),
                    const Text(
                      'ЕРСИ ГБО',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 30,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Единый реестр свидетельств\nинспекций ГБО',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white70,
                        height: 1.35,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 180),
                        child: Container(
                          height: 31,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          alignment: Alignment.center,
                          child: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'ЭКО-СИСТЕМА БЕЗОПАСНОСТИ',
                              style: TextStyle(
                                color: Color(0xFFC7D6D0),
                                fontSize: 9,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _SplashLawCard(
                      title: legalTitle,
                      excerpt: legalExcerpt,
                      body: legalBody,
                    ),
                    const SizedBox(height: 16),
                    _PrimaryButton(
                      text: 'Наблюдатель (проверка свидетельства ГБО)',
                      icon: Icons.visibility_rounded,
                      onTap: onObserver,
                    ),
                    const SizedBox(height: 10),
                    _PrimaryButton(
                      text: 'Деятельность',
                      icon: Icons.business_center_rounded,
                      onTap: onActivity,
                    ),
                    TextButton(
                      onPressed: () => launchUrl(
                        publicOfferUri,
                        mode: LaunchMode.externalApplication,
                      ),
                      child: const Text(
                        'Публичная оферта',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SessionReconnect extends StatelessWidget {
  const _SessionReconnect({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: mint,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded, color: green, size: 48),
              const SizedBox(height: 16),
              Text(
                tr(context, 'Ожидаем соединение'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: ink,
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                tr(
                  context,
                  'Для доступа к черновикам нужно подтвердить вход. После восстановления связи проверка повторится автоматически.',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(color: ink),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: onRetry,
                child: Text(tr(context, 'Повторить проверку')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SessionLoading extends StatelessWidget {
  const _SessionLoading();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: mint,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _MiniLogo(size: 72),
            SizedBox(height: 18),
            CircularProgressIndicator(color: green),
            SizedBox(height: 14),
            Text(
              'Восстанавливаем сессию',
              style: TextStyle(
                color: ink,
                fontSize: 16,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleSelect extends StatelessWidget {
  const _RoleSelect({
    required this.selected,
    required this.onRole,
    required this.onNext,
  });
  final String selected;
  final ValueChanged<String> onRole;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final roles = [
      (
        'Инспекционный орган',
        'Периодическое освидетельствование ГБО (фотофиксация и оформление свидетельства)',
        Icons.business_rounded,
      ),
      ('Контрольный орган', '', Icons.account_balance_rounded),
    ];
    return _AppScreen(
      title: 'Способ доступа',
      subtitle: 'Выберите роль в системе',
      showNav: false,
      leadingBack: true,
      child: Column(
        children: [
          for (final item in roles)
            _RoleCard(
              icon: item.$3,
              title: item.$1,
              subtitle: item.$2,
              badge: item.$1 == 'Инспекционный орган'
                  ? 'ПАРОЛЬ + БИН'
                  : 'ПАРОЛЬ',
              selected: selected == item.$1,
              onTap: () {
                onRole(item.$1);
                onNext();
              },
            ),
        ],
      ),
    );
  }
}

class _Login extends StatelessWidget {
  const _Login({
    required this.role,
    required this.phone,
    required this.password,
    required this.onPassword,
    required this.bin,
    required this.onPhone,
    required this.onBin,
    required this.onLogin,
    required this.onForgot,
    this.isLoading = false,
    this.notice = '',
  });

  final String notice;
  final String role;
  final String phone;
  final String password;
  final ValueChanged<String> onPassword;
  final String bin;
  final ValueChanged<String> onPhone;
  final ValueChanged<String> onBin;
  final VoidCallback onLogin;
  final VoidCallback onForgot;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Вход в компанию',
      subtitle: 'Доступ по номеру организации',
      showNav: false,
      leadingBack: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (notice.isNotEmpty) ...[
            _InfoBox(title: 'Требуется повторный вход', text: notice),
            const SizedBox(height: 16),
          ],
          const _HintPill(text: 'ЗАЩИЩЕННЫЙ ДОСТУП'),
          const SizedBox(height: 26),
          if (role.startsWith('Инспекционный') || role.startsWith('Установщик'))
            _Input(
              label: role.startsWith('Владелец')
                  ? 'ИИН / БИН'
                  : 'БИН ОРГАНИЗАЦИИ',
              value: bin,
              hint: role.startsWith('Владелец')
                  ? 'Необязательно'
                  : 'Введите БИН',
              keyboardType: TextInputType.number,
              onChanged: onBin,
            ),
          const SizedBox(height: 20),
          _Input(
            label: 'ТЕЛЕФОН СОТРУДНИКА',
            value: phone,
            hint: '+7 ...',

            keyboardType: TextInputType.phone,
            inputFormatters: const [_KzPhoneFormatter()],
            onChanged: onPhone,
          ),
          _Input(
            label: 'Пароль',
            value: password,
            hint: 'Введите пароль',
            obscureText: true,
            keyboardType: TextInputType.visiblePassword,
            onChanged: onPassword,
          ),
          const SizedBox(height: 26),
          const _SecurityPanel(),
          const SizedBox(height: 34),
          const Center(
            child: Text(
              'Нажимая «Войти», вы принимаете условия публичной оферты.',
              textAlign: TextAlign.center,
              style: _muted,
            ),
          ),
          Center(
            child: TextButton(
              onPressed: () => launchUrl(
                publicOfferUri,
                mode: LaunchMode.externalApplication,
              ),
              child: const Text('Публичная оферта'),
            ),
          ),
          const SizedBox(height: 12),
          _PrimaryButton(
            text: isLoading ? 'Входим...' : 'Войти',
            icon: Icons.login_rounded,
            onTap: isLoading ? null : onLogin,
          ),
          TextButton(
            onPressed: isLoading ? null : onForgot,
            child: const Text('Забыли пароль'),
          ),
          const SizedBox(height: 34),
          Center(
            child: TextButton(
              onPressed: () => launchUrl(
                Uri.parse(
                  '${AppEnvironment.apiBaseUrl.replaceFirst(RegExp(r'/api/v1/?$'), '')}/privacy.html',
                ),
                mode: LaunchMode.externalApplication,
              ),
              child: const Text('Политика конфиденциальности'),
            ),
          ),
        ],
      ),
    );
  }
}

class _PasswordChangeScreen extends StatelessWidget {
  const _PasswordChangeScreen({
    required this.newPassword,
    required this.confirmation,
    required this.busy,
    required this.onPassword,
    required this.onConfirmation,
    required this.onConfirm,
    required this.onBack,
  });
  final String newPassword;
  final String confirmation;
  final bool busy;
  final ValueChanged<String> onPassword;
  final ValueChanged<String> onConfirmation;
  final VoidCallback onConfirm;
  final VoidCallback onBack;
  @override
  Widget build(BuildContext context) => _AppScreen(
    title: 'Обязательная смена пароля',
    subtitle: 'Первый вход',
    showNav: false,
    child: Column(
      children: [
        const _InfoBox(
          title: 'Установите свой пароль',
          text:
              'Для продолжения работы замените временный пароль. Новый пароль — минимум 8 символов.',
        ),
        const SizedBox(height: 20),
        _Input(
          label: 'Новый пароль',
          value: newPassword,
          obscureText: true,
          keyboardType: TextInputType.visiblePassword,
          onChanged: onPassword,
        ),
        _Input(
          label: 'Повторите пароль',
          value: confirmation,
          obscureText: true,
          keyboardType: TextInputType.visiblePassword,
          onChanged: onConfirmation,
        ),
        _PrimaryButton(
          text: busy ? 'Сохраняем...' : 'Сменить пароль и войти',
          onTap: busy ? null : onConfirm,
        ),
        const SizedBox(height: 16),
        TextButton(
          onPressed: busy ? null : onBack,
          child: const Text('Вернуться ко входу'),
        ),
      ],
    ),
  );
}

class _UserHome extends StatelessWidget {
  const _UserHome({
    required this.go,
    required this.banners,
    required this.plateNumber,
    required this.vinLast3,
    required this.result,
    required this.searched,
    required this.checking,
    required this.onPlateNumber,
    required this.onVinLast3,
    required this.onSearch,
  });
  final void Function(int) go;
  final List<AppBanner> banners;
  final String plateNumber;
  final String vinLast3;
  final RegistryVehicle? result;
  final bool searched;
  final bool checking;
  final ValueChanged<String> onPlateNumber;
  final ValueChanged<String> onVinLast3;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'ЕРСИ ГБО',
      subtitle: 'Проверка свидетельства',
      activeNav: 0,
      go: go,
      action: _HeaderIconAction(
        icon: Icons.manage_accounts_rounded,
        onPressed: () => go(1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _InfoBox(
            title: 'Публичная проверка',
            text:
                'Введите полный госномер и последние 3 символа VIN-кода. Авторизация не требуется.',
          ),
          const SizedBox(height: 14),
          _AdBanner(banners: banners),
          const SizedBox(height: 14),
          _Input(
            label: 'Госномер',
            value: plateNumber,
            hint: 'Например 777AAA02',
            inputFormatters: const [_PlateNumberFormatter()],
            onChanged: onPlateNumber,
          ),
          _Input(
            label: 'Последние 3 VIN',
            value: vinLast3,
            hint: 'Например 567',
            onChanged: (value) => onVinLast3(value.toUpperCase()),
          ),
          _PrimaryButton(
            text: checking ? 'Поиск...' : 'Найти свидетельство',
            icon: Icons.search_rounded,
            onTap: checking ? null : onSearch,
          ),
          const SizedBox(height: 18),
          if (result != null) ...[
            _CertificatePreview(vehicle: result!, onTap: () => go(8)),
          ] else if (searched) ...[
            const _EmptyState(
              icon: Icons.search_off_rounded,
              title: 'Свидетельство не найдено',
              subtitle: 'Проверьте госномер и последние 3 символа VIN-кода',
            ),
          ] else
            const _EmptyState(
              icon: Icons.fact_check_rounded,
              title: 'Введите данные для проверки',
              subtitle: 'Если свидетельство есть в реестре, оно появится здесь',
            ),
          const SizedBox(height: 18),
          _QuickAction(
            Icons.gavel_rounded,
            'Информация по закону',
            () => go(10),
          ),
        ],
      ),
    );
  }
}

class _CertificatePreview extends StatelessWidget {
  const _CertificatePreview({required this.vehicle, required this.onTap});
  final RegistryVehicle vehicle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _Card(
      onTap: onTap,
      elevated: true,
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          const _MiniLogo(size: 68),
          const SizedBox(height: 14),
          const Text(
            'СВИДЕТЕЛЬСТВО ГБО',
            style: TextStyle(
              color: ink,
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            vehicle.certificateNumber.isEmpty
                ? 'Номер свидетельства'
                : vehicle.certificateNumber,
            style: const TextStyle(color: green, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 14),
          Text(
            '${vehicle.plateNumber}\n${vehicle.vin}\n${vehicle.make} ${vehicle.model}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: ink,
              height: 1.45,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          if (vehicle.organizationName.isNotEmpty)
            Text(
              vehicle.organizationName,
              textAlign: TextAlign.center,
              style: const TextStyle(color: ink, fontWeight: FontWeight.w800),
            ),
          Text(
            vehicle.accreditationLabel,
            textAlign: TextAlign.center,
            style: const TextStyle(color: muted, height: 1.4),
          ),

          _Chip(
            vehicle.validUntil.isEmpty ? 'Найдено' : 'до ${vehicle.validUntil}',
          ),
        ],
      ),
    );
  }
}

class _SearchVin extends StatelessWidget {
  const _SearchVin({
    required this.value,
    required this.onChanged,
    required this.onSearch,
  });
  final String value;
  final ValueChanged<String> onChanged;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Поиск по VIN',
      subtitle: 'Введите VIN автомобиля',
      activeNav: 1,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Chip('БЕСПЛАТНО'),
          const SizedBox(height: 18),
          const Text(
            'VIN КОД',
            style: TextStyle(
              color: muted,
              fontSize: 10,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 8),
          _Input(
            label: 'VIN',
            value: value,
            hint: 'Введите VIN, госномер, ИИН или БИН',
            onChanged: onChanged,
          ),
          _PrimaryButton(
            text: 'Найти автомобиль',
            icon: Icons.search_rounded,
            onTap: onSearch,
          ),
          const SizedBox(height: 20),
          _EmptyState(
            icon: Icons.directions_car_rounded,
            title: 'VIN указан в техпаспорте',
            subtitle: 'или на кузове автомобиля',
          ),
          const SizedBox(height: 18),
          const Text('Подсказка', style: _section),
          const SizedBox(height: 10),
          const _ListTileCard(
            icon: Icons.info_outline_rounded,
            title: 'Введите реальные данные',
            subtitle: 'VIN, госномер, номер свидетельства, ИИН или БИН',
            status: 'API',
          ),
        ],
      ),
    );
  }
}

class _SearchBin extends StatelessWidget {
  const _SearchBin({
    required this.value,
    required this.onChanged,
    required this.onSearch,
  });
  final String value;
  final ValueChanged<String> onChanged;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Поиск по БИН/ИИН',
      subtitle: 'Проверка владельца',
      activeNav: 1,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Pills(
            values: const ['Предприятие', 'Физ. лицо'],
            selected: 'Предприятие',
          ),
          const SizedBox(height: 12),
          const Text(
            'БИН / ИИН',
            style: TextStyle(
              color: muted,
              fontSize: 10,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 8),
          _Input(
            label: 'БИН / ИИН',
            value: value,
            hint: 'Введите БИН или ИИН',
            keyboardType: TextInputType.number,
            onChanged: onChanged,
          ),
          _PrimaryButton(
            text: 'Найти',
            icon: Icons.search_rounded,
            onTap: onSearch,
          ),
          const SizedBox(height: 16),
          const _InfoBox(
            title: 'Защита персональных данных',
            text: 'Доступ к подробным данным ограничен ролью и регионом.',
          ),
          const SizedBox(height: 18),
          const Text('Подсказка', style: _section),
          const SizedBox(height: 10),
          const _ListTileCard(
            icon: Icons.info_outline_rounded,
            title: 'Поиск идет по реестру',
            subtitle:
                'Введите реальные БИН, ИИН, VIN, госномер или номер свидетельства',
            status: 'API',
          ),
        ],
      ),
    );
  }
}

class _Results extends StatelessWidget {
  const _Results({
    required this.query,
    required this.results,
    required this.onOpen,
  });
  final String query;
  final List<RegistryVehicle> results;
  final ValueChanged<RegistryVehicle> onOpen;

  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Результаты поиска',
      subtitle: 'Найдено ${results.length} записей',
      activeNav: 1,
      child: Column(
        children: [
          _SearchBarCard(hint: query.isEmpty ? 'Запрос не задан' : query),
          const SizedBox(height: 10),
          if (results.isEmpty)
            const _EmptyState(
              icon: Icons.search_off_rounded,
              title: 'Ничего не найдено',
              subtitle:
                  'Проверьте VIN, госномер, ИИН, БИН или номер свидетельства',
            )
          else
            for (final item in results)
              _ListTileCard(
                icon: Icons.description_rounded,
                title: item.certificateNumber.isEmpty
                    ? item.vin
                    : item.certificateNumber,
                subtitle:
                    '${item.make} ${item.model} · ${item.plateNumber.isEmpty ? item.vin : item.plateNumber}',
                status: item.validUntil.isEmpty
                    ? 'Реестр'
                    : 'до ${item.validUntil}',
                onTap: () => onOpen(item),
              ),
        ],
      ),
    );
  }
}

class _Certificate extends StatelessWidget {
  const _Certificate({required this.go, required this.vehicle});
  final void Function(int) go;
  final RegistryVehicle? vehicle;

  @override
  Widget build(BuildContext context) {
    final item = vehicle;
    if (item == null) {
      return const _AppScreen(
        title: 'Свидетельство',
        subtitle: 'Запись не выбрана',
        activeNav: 1,
        leadingBack: true,
        child: _EmptyState(
          icon: Icons.search_off_rounded,
          title: 'Свидетельство не найдено',
          subtitle: 'Вернитесь к поиску и выберите запись из реестра',
        ),
      );
    }
    final vehicleTitle = [
      item.make,
      item.model,
    ].where((value) => value.trim().isNotEmpty).join(' ');
    final documents = item.documents;
    return _Watermark(
      child: _AppScreen(
        title: 'Свидетельство',
        subtitle: item.certificateNumber.isEmpty
            ? 'Действительно и доступно для проверки'
            : '№ ${item.certificateNumber}',
        activeNav: 1,
        leadingBack: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CertificateHero(validUntil: item.validUntil, onTap: () => go(9)),
            const SizedBox(height: 16),
            const Text('Основные сведения', style: _section),
            const SizedBox(height: 10),
            _CertificateDetailsCard(
              rows: [
                (
                  Icons.directions_car_rounded,
                  'АВТОМОБИЛЬ',
                  [
                    vehicleTitle.isEmpty ? 'ТС' : vehicleTitle,
                    item.plateNumber,
                  ].where((value) => value.trim().isNotEmpty).join(' · '),
                ),
                (Icons.badge_rounded, 'VIN', item.vin.isEmpty ? '-' : item.vin),
                (
                  Icons.person_rounded,
                  'ВЛАДЕЛЕЦ',
                  [
                    item.ownerName.isEmpty ? 'Не указан' : item.ownerName,
                  ].where((value) => value.trim().isNotEmpty).join(' · '),
                ),
                (
                  Icons.home_rounded,
                  'МЕСТО ЖИТЕЛЬСТВА',
                  item.ownerAddress.isEmpty ? 'Не указано' : item.ownerAddress,
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('Инспекция и выдача', style: _section),
            const SizedBox(height: 10),
            _CertificateDetailsCard(
              rows: [
                (
                  Icons.verified_rounded,
                  'СТАТУС СВИДЕТЕЛЬСТВА',
                  [
                    item.certificateNumber.isEmpty
                        ? ''
                        : '№ ${item.certificateNumber}',
                    item.certificateStatus.isEmpty
                        ? 'active'
                        : item.certificateStatus,
                    item.certificateIssuedAt.isEmpty
                        ? ''
                        : 'выдано ${item.certificateIssuedAt}',
                  ].where((value) => value.trim().isNotEmpty).join(' · '),
                ),
                (
                  Icons.assignment_turned_in_rounded,
                  'ИНСПЕКЦИЯ',
                  [
                    item.inspectionStatus.isEmpty
                        ? 'статус не указан'
                        : _inspectionStatusLabel(item.inspectionStatus),
                    item.inspectionCreatedAt.isEmpty
                        ? ''
                        : 'создана ${item.inspectionCreatedAt}',
                  ].where((value) => value.trim().isNotEmpty).join(' · '),
                ),
                (
                  Icons.apartment_rounded,
                  'ИНСПЕКЦИОННЫЙ ОРГАН',
                  [
                    item.organizationName.isEmpty
                        ? 'Не указан'
                        : item.organizationName,
                    item.accreditationLabel,
                    item.organizationBin.isEmpty
                        ? ''
                        : 'БИН ${item.organizationBin}',
                  ].where((value) => value.trim().isNotEmpty).join(' · '),
                ),
                (
                  Icons.location_on_rounded,
                  'АДРЕС ОРГАНИЗАЦИИ',
                  [
                    item.organizationAddress,
                    item.organizationRegion,
                  ].where((value) => value.trim().isNotEmpty).join(' · '),
                ),
                if (item.inspectionAddress.isNotEmpty)
                  (
                    Icons.my_location_rounded,
                    'МЕСТО ИНСПЕКЦИИ',
                    item.inspectionAddress,
                  ),
                (
                  Icons.pin_drop_rounded,
                  'КООРДИНАТЫ ИНСПЕКЦИИ',
                  item.inspectionLat == null || item.inspectionLng == null
                      ? 'Не сохранены'
                      : '${item.inspectionLat!.toStringAsFixed(6)}, ${item.inspectionLng!.toStringAsFixed(6)}',
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('Газобаллонное оборудование', style: _section),
            const SizedBox(height: 10),
            _CertificateDetailsCard(
              rows: [
                (
                  Icons.local_fire_department_rounded,
                  'ТИП ГАЗА',
                  item.cylinderFuelType.isEmpty
                      ? 'Не указан'
                      : item.cylinderFuelType,
                ),
                (
                  Icons.horizontal_rule_rounded,
                  'БАЛЛОН',
                  [
                    item.cylinderSerial.isEmpty
                        ? '№ не указан'
                        : '№ ${item.cylinderSerial}',
                    item.cylinderManufacturer.isEmpty
                        ? 'производитель не указан'
                        : item.cylinderManufacturer,
                    item.cylinderVolume.isEmpty
                        ? ''
                        : '${item.cylinderVolume} л',
                  ].where((value) => value.trim().isNotEmpty).join(' · '),
                ),
                if (item.cylinderShape.isNotEmpty)
                  (Icons.category_rounded, 'ТИП БАЛЛОНА', item.cylinderShape),

                (
                  Icons.event_rounded,
                  'ДАТА ВЫПУСКА БАЛЛОНА',
                  item.cylinderProducedAt.isEmpty
                      ? 'Не указано'
                      : _displayDate(item.cylinderProducedAt),
                ),
                (
                  Icons.settings_input_component_rounded,
                  'РЕДУКТОР',
                  item.reducerName.isEmpty ? 'Не указан' : item.reducerName,
                ),
                (
                  Icons.memory_rounded,
                  'ЭБУ',
                  item.controlUnitName.isEmpty
                      ? 'Не указан'
                      : item.controlUnitName,
                ),
                (
                  Icons.event_available_rounded,
                  'ОСВИДЕТЕЛЬСТВОВАНИЕ',
                  item.cylinderValidUntil.isEmpty
                      ? 'Срок не указан'
                      : 'до ${item.cylinderValidUntil}',
                ),
                if (item.usesTwoCylinders)
                  ..._secondCylinderRows(
                    item.secondCylinder,
                    item.secondCylinderSerial,
                  ),
                if (item.organizationName.isNotEmpty)
                  (
                    Icons.apartment_rounded,
                    'ИНСПЕКЦИОННЫЙ ОРГАН',
                    '${item.organizationName} · ${item.accreditationLabel}',
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('Пакет документов', style: _section),
            const SizedBox(height: 10),
            if (documents.isEmpty)
              const _EmptyState(
                icon: Icons.folder_open_rounded,
                title: 'Документы не прикреплены',
                subtitle: 'В реестре пока нет загруженных файлов по инспекции',
              )
            else
              for (final document in documents)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _CertificateDocumentCard(document: document),
                ),
            const SizedBox(height: 6),
            _PrimaryButton(
              text: 'Открыть просмотр',
              icon: Icons.visibility_rounded,
              onTap: () => go(9),
            ),
          ],
        ),
      ),
    );
  }
}

class _CertificateHero extends StatelessWidget {
  const _CertificateHero({required this.validUntil, required this.onTap});
  final String validUntil;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final metrics = ResponsiveMetrics.of(context);
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(minHeight: metrics.isCompact ? 132 : 120),
      padding: EdgeInsets.fromLTRB(
        metrics.isCompact ? 18 : 22,
        metrics.isCompact ? 16 : 18,
        metrics.isCompact ? 18 : 22,
        metrics.isCompact ? 16 : 18,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF006D45),
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33007A4D),
            blurRadius: 22,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const _LightStatusPill(),
                const SizedBox(height: 20),
                Text(
                  validUntil.isEmpty
                      ? 'Срок действия указан в реестре'
                      : 'До $validUntil',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
          InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(18),
            child: const Padding(
              padding: EdgeInsets.all(10),
              child: Text(
                'QR',
                style: TextStyle(
                  color: Colors.white70,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LightStatusPill extends StatelessWidget {
  const _LightStatusPill();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: const [
          Icon(Icons.check_circle_rounded, color: Color(0xFFBFD5CC), size: 14),
          SizedBox(width: 6),
          Text(
            'ДЕЙСТВУЕТ',
            style: TextStyle(
              color: Color(0xFFBFD5CC),
              fontSize: 10,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _CertificateDetailsCard extends StatelessWidget {
  const _CertificateDetailsCard({required this.rows});
  final List<(IconData, String, String)> rows;

  @override
  Widget build(BuildContext context) {
    return _Card(
      elevated: true,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            Row(
              children: [
                CircleAvatar(
                  radius: 17,
                  backgroundColor: softGreen,
                  child: Icon(rows[i].$1, color: green, size: 20),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        rows[i].$2,
                        style: const TextStyle(
                          color: muted,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        rows[i].$3,
                        style: const TextStyle(
                          color: ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (i != rows.length - 1) const SizedBox(height: 16),
          ],
        ],
      ),
    );
  }
}

class _InspectionDetailScreen extends StatelessWidget {
  const _InspectionDetailScreen({
    required this.inspection,
    this.isQualityControl = false,
    this.onReleaseQuality,
    required this.canApprove,
    required this.canEdit,
    required this.canReturn,
    required this.canQualityReview,
    required this.qualityConfirmed,
    required this.qualityBusy,
    required this.onUploadQuality,
    required this.onUploadSecondQuality,
    required this.onConfirmQuality,
    required this.onQualityChecked,
    required this.onApprove,
    required this.onEdit,
    required this.onReturnForCorrection,
  });
  final bool isQualityControl;
  final VoidCallback? onReleaseQuality;
  final InspectionSummary? inspection;
  final bool canApprove;
  final bool canEdit;
  final bool canReturn;
  final bool canQualityReview;
  final bool qualityConfirmed;
  final bool qualityBusy;
  final VoidCallback onUploadQuality;
  final VoidCallback onUploadSecondQuality;
  final VoidCallback onConfirmQuality;
  final ValueChanged<bool> onQualityChecked;
  final VoidCallback? onApprove;
  final VoidCallback? onEdit;
  final VoidCallback? onReturnForCorrection;

  @override
  Widget build(BuildContext context) {
    final item = inspection;
    if (item == null) {
      return const _AppScreen(
        title: 'Инспекция',
        subtitle: 'Запись не выбрана',
        activeNav: 0,
        leadingBack: true,
        child: _EmptyState(
          icon: Icons.description_rounded,
          title: 'Инспекция не открыта',
          subtitle: 'Вернитесь в список и выберите нужное свидетельство',
        ),
      );
    }
    final files = item.files;
    final qualityLayout = isQualityControl;
    return _Watermark(
      child: _AppScreen(
        title: item.certificateNumber.isEmpty
            ? 'Инспекция ${item.createdAt}'
            : 'Свидетельство ${item.certificateNumber}',
        subtitle: _inspectionStatusLabel(item.status),
        activeNav: 0,
        leadingBack: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _GreenHero(
              title: item.vehiclePlate.isEmpty
                  ? 'Госномер не указан'
                  : item.vehiclePlate,
              subtitle: item.vehicleVin.isEmpty
                  ? 'VIN не указан'
                  : 'VIN ${item.vehicleVin}',
              button: item.certificateNumber.isEmpty
                  ? 'Инспекция'
                  : 'Свидетельство',
              onTap: null,
            ),
            if (item.status == 'submitted' && item.qualityReviewerId.isNotEmpty)
              _InfoBox(
                title: 'На проверке',
                text:
                    '${item.qualityReviewerName.isEmpty ? 'Сотрудник контроля качества' : item.qualityReviewerName} · ${_shortDateTime(item.qualityReviewStartedAt)}',
              ),
            if (isQualityControl && item.status == 'submitted') ...[
              const SizedBox(height: 12),
              const Text('Контроль качества', style: _section),
              QualityCertificateUploads(
                usesTwoCylinders: item.usesTwoCylinders,
                firstSerial: item.cylinderSerial,
                secondSerial: item.secondCylinderSerial,
                firstUploaded:
                    item.qualityDocumentUploaded &&
                    files.any((file) => file.type == 'certificate_document'),
                secondUploaded:
                    item.secondQualityDocumentUploaded &&
                    files.any((file) => file.type == 'certificate_document_2'),
                busy: qualityBusy,
                canUpload: canQualityReview,
                onUploadFirst: onUploadQuality,
                onUploadSecond: onUploadSecondQuality,
              ),
            ],
            if (canQualityReview) ...[
              CheckboxListTile(
                title: const Text('Подтверждаю'),
                subtitle: const Text(
                  'Документы проверены, свидетельство загружено',
                ),
                value: qualityConfirmed,
                onChanged:
                    qualityBusy ||
                        !item.qualityDocumentUploaded ||
                        (item.usesTwoCylinders &&
                            (!item.secondQualityDocumentUploaded ||
                                !files.any(
                                  (file) =>
                                      file.type == 'certificate_document_2',
                                ))) ||
                        !files.any(
                          (file) => file.type == 'certificate_document',
                        )
                    ? null
                    : (value) => onQualityChecked(value ?? false),
              ),
              _PrimaryButton(
                text: 'Передать руководителю на утверждение',
                onTap:
                    qualityBusy ||
                        !qualityConfirmed ||
                        !item.qualityDocumentUploaded ||
                        (item.usesTwoCylinders &&
                            (!item.secondQualityDocumentUploaded ||
                                !files.any(
                                  (file) =>
                                      file.type == 'certificate_document_2',
                                ))) ||
                        !files.any(
                          (file) => file.type == 'certificate_document',
                        )
                    ? null
                    : onConfirmQuality,
              ),
            ],
            if (canApprove && onApprove != null) ...[
              const SizedBox(height: 12),
              _PrimaryButton(
                text: 'Утвердить и отправить в реестр',
                icon: Icons.verified_rounded,
                onTap: qualityBusy ? null : onApprove!,
              ),
            ],
            if (canQualityReview && onReleaseQuality != null)
              _PrimaryButton(
                text: 'Вернуть в доступные',
                icon: Icons.assignment_return_rounded,
                onTap: qualityBusy ? null : onReleaseQuality,
              ),
            if (canEdit && onEdit != null) ...[
              const SizedBox(height: 12),
              _PrimaryButton(
                text: 'Редактировать данные',
                icon: Icons.edit_rounded,
                onTap: onEdit!,
              ),
            ],
            if (canReturn && onReturnForCorrection != null) ...[
              const SizedBox(height: 12),
              _PrimaryButton(
                text: item.status == 'quality_approved'
                    ? 'Вернуть в контроль качества'
                    : 'Вернуть инспектору на исправление',
                icon: Icons.assignment_return_rounded,
                onTap: qualityBusy ? null : onReturnForCorrection!,
              ),
            ],
            const SizedBox(height: 16),
            const Text('Участники и действия', style: _section),
            const SizedBox(height: 10),
            _CertificateDetailsCard(
              rows: [
                (
                  Icons.person_rounded,
                  'СОЗДАЛ СВИДЕТЕЛЬСТВО',
                  item.createdByName.isEmpty
                      ? 'Не указан'
                      : '${item.createdByName} · ${item.createdAt}',
                ),
                (
                  Icons.send_rounded,
                  'ОТПРАВИЛ В КОНТРОЛЬ КАЧЕСТВА',
                  [
                    item.submittedByName,
                    item.submittedAt,
                  ].where((value) => value.isNotEmpty).join(' · '),
                ),
                (
                  Icons.verified_rounded,
                  'ПОДТВЕРДИЛ КОНТРОЛЬ КАЧЕСТВА',
                  item.qualityConfirmedByName.isEmpty
                      ? 'Не подтверждено'
                      : '${item.qualityConfirmedByName} · ${item.qualityConfirmedAt}',
                ),
                (
                  Icons.fact_check_rounded,
                  'УТВЕРДИЛ И ОТПРАВИЛ В РЕЕСТР',
                  item.approvedByName.isEmpty
                      ? 'Не утверждено'
                      : '${item.approvedByName} · ${item.approvedAt}',
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('Данные свидетельства', style: _section),
            const SizedBox(height: 10),
            _QualityDataWithPhotos(
              enabled: qualityLayout,
              files: files
                  .where(
                    (file) => [
                      'certificate_document',
                      'certificate_document_2',
                    ].contains(file.type),
                  )
                  .toList(),
              child: _CertificateDetailsCard(
                rows: [
                  (
                    Icons.description_rounded,
                    'НОМЕР',
                    item.certificateNumber.isEmpty
                        ? 'Не выдано'
                        : item.certificateNumber,
                  ),
                  (
                    Icons.event_available_rounded,
                    'СРОК ДЕЙСТВИЯ',
                    item.certificateValidUntil.isEmpty
                        ? 'Не указан'
                        : 'до ${item.certificateValidUntil}',
                  ),
                  (
                    Icons.apartment_rounded,
                    'ИНСПЕКЦИОННЫЙ ОРГАН',
                    item.organizationName.isEmpty
                        ? 'Не указан'
                        : '${item.organizationName} · ${item.accreditationLabel}',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Text('Автомобиль и владелец', style: _section),
            const SizedBox(height: 10),
            _QualityDataWithPhotos(
              enabled: qualityLayout,
              photoColumns: const ['applicant_application', 'tech_passport'],
              files: files
                  .where(
                    (file) => [
                      'applicant_application',
                      'tech_passport',
                      'tech_passport_back',
                    ].contains(file.type),
                  )
                  .toList(),
              child: _CertificateDetailsCard(
                rows: [
                  (
                    Icons.directions_car_rounded,
                    'ТС',
                    [
                      item.vehicleName.isEmpty
                          ? 'Модель не указана'
                          : item.vehicleName,
                      item.vehiclePlate,
                    ].where((value) => value.trim().isNotEmpty).join(' · '),
                  ),
                  (
                    Icons.badge_rounded,
                    'VIN',
                    item.vehicleVin.isEmpty ? '-' : item.vehicleVin,
                  ),
                  (
                    Icons.person_rounded,
                    'ВЛАДЕЛЕЦ',
                    [
                      item.ownerName.isEmpty ? 'Не указан' : item.ownerName,
                    ].where((value) => value.trim().isNotEmpty).join(' · '),
                  ),
                  (
                    Icons.home_rounded,
                    'АДРЕС ВЛАДЕЛЬЦА ТРАНСПОРТА',
                    item.ownerAddress.isEmpty
                        ? 'Не указано'
                        : item.ownerAddress,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Text('Место проведения инспекции', style: _section),
            const SizedBox(height: 10),
            _CertificateDetailsCard(
              rows: [
                (
                  Icons.location_on_rounded,
                  'АДРЕС',
                  item.inspectionAddress.isEmpty
                      ? (item.inspectionLat != null &&
                                item.inspectionLng != null
                            ? 'Координаты сохранены. Адрес уточняется'
                            : 'Местоположение не определено')
                      : item.inspectionAddress,
                ),
                (
                  Icons.my_location_rounded,
                  'КООРДИНАТЫ',
                  item.inspectionLat == null || item.inspectionLng == null
                      ? 'Не сохранены'
                      : '${item.inspectionLat!.toStringAsFixed(6)}, ${item.inspectionLng!.toStringAsFixed(6)}',
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('ГБО и баллон', style: _section),
            const SizedBox(height: 10),
            _QualityDataWithPhotos(
              enabled: qualityLayout,
              files: files
                  .where(
                    (file) => [
                      'cylinder_label',
                      'cylinder_label_2',
                    ].contains(file.type),
                  )
                  .toList(),
              child: _CertificateDetailsCard(
                rows: [
                  (
                    Icons.local_fire_department_rounded,
                    'ТИП ГАЗА',
                    item.cylinderFuelType.isEmpty
                        ? 'Не указан'
                        : item.cylinderFuelType,
                  ),
                  (
                    Icons.horizontal_rule_rounded,
                    'БАЛЛОН',
                    [
                      item.cylinderSerial.isEmpty
                          ? '№ не указан'
                          : '№ ${item.cylinderSerial}',
                      item.cylinderManufacturer.isEmpty
                          ? 'производитель не указан'
                          : item.cylinderManufacturer,
                      item.cylinderVolume.isEmpty
                          ? ''
                          : '${item.cylinderVolume} л',
                    ].where((value) => value.trim().isNotEmpty).join(' · '),
                  ),
                  if (item.cylinderShape.isNotEmpty)
                    (Icons.category_rounded, 'ТИП БАЛЛОНА', item.cylinderShape),

                  (
                    Icons.event_rounded,
                    'ДАТА ВЫПУСКА БАЛЛОНА',
                    item.cylinderProducedAt.isEmpty
                        ? 'Не указана'
                        : _displayDate(item.cylinderProducedAt),
                  ),
                  (
                    Icons.event_rounded,
                    'СРОК БАЛЛОНА',
                    item.cylinderValidUntil.isEmpty
                        ? 'Не указан'
                        : 'до ${item.cylinderValidUntil}',
                  ),
                  (
                    Icons.settings_input_component_rounded,
                    'РЕДУКТОР',
                    item.reducerName.isEmpty ? 'Не указан' : item.reducerName,
                  ),
                  (
                    Icons.memory_rounded,
                    'ЭБУ',
                    item.controlUnitName.isEmpty
                        ? 'Не указан'
                        : item.controlUnitName,
                  ),
                  if (item.usesTwoCylinders)
                    ..._secondCylinderRows(
                      item.secondCylinder,
                      item.secondCylinderSerial,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Text('Фото и документы', style: _section),
            const SizedBox(height: 10),
            if (files.isEmpty)
              const _InfoBox(
                title: 'Файлы не загружены',
                text: 'После загрузки фото и документов они появятся здесь.',
              )
            else
              for (final file in files.where(
                (file) =>
                    !qualityLayout ||
                    ![
                      'certificate_document',
                      'certificate_document_2',
                      'applicant_application',
                      'tech_passport',
                      'tech_passport_back',
                      'cylinder_label',
                    ].contains(file.type),
              ))
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _InspectionFileCard(file: file),
                ),
          ],
        ),
      ),
    );
  }
}

class _QualityDataWithPhotos extends StatelessWidget {
  const _QualityDataWithPhotos({
    required this.enabled,
    required this.files,
    required this.child,
    this.photoColumns = const [],
  });
  final List<String> photoColumns;
  final bool enabled;
  final List<InspectionFileInfo> files;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    if (photoColumns.isNotEmpty) {
      final columns = <Widget>[
        child,
        for (final type in photoColumns)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!files.any((file) => file.type == type))
                _InfoBox(
                  title: inspectionRequiredLabels[type] ?? type,
                  text: 'Фото не загружено',
                ),
              for (final file in files.where(
                (file) =>
                    file.type == type ||
                    (type == 'tech_passport' &&
                        file.type == 'tech_passport_back'),
              ))
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _InspectionFileCard(file: file),
                ),
            ],
          ),
      ];
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth < 900
              ? 900.0
              : constraints.maxWidth;
          final row = SizedBox(
            width: width,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var index = 0; index < columns.length; index++) ...[
                  if (index > 0) const SizedBox(width: 16),
                  Expanded(child: columns[index]),
                ],
              ],
            ),
          );
          return constraints.maxWidth < 900
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: row,
                )
              : row;
        },
      );
    }
    if (files.isEmpty) return child;
    final photos = Column(
      children: [
        for (final file in files)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _InspectionFileCard(file: file),
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 700
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: child),
                const SizedBox(width: 16),
                Expanded(child: photos),
              ],
            )
          : Column(children: [child, const SizedBox(height: 12), photos]),
    );
  }
}

class _InspectionFileCard extends StatelessWidget {
  const _InspectionFileCard({required this.file});
  final InspectionFileInfo file;

  @override
  Widget build(BuildContext context) {
    final title = inspectionRequiredLabels[file.type] ?? file.type;
    final url = _absoluteFileUrl(file.viewUrl);
    return _Card(
      elevated: true,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: softGreen,
                child: Icon(
                  file.isImage
                      ? Icons.image_rounded
                      : Icons.picture_as_pdf_rounded,
                  color: green,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: ink,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      file.createdAt.isEmpty
                          ? 'Файл инспекции'
                          : 'Загружено ${file.createdAt}',
                      style: const TextStyle(
                        color: muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const _Chip('Просмотр'),
            ],
          ),
          if (file.moderationStatus == 'manual_review' ||
              file.moderationStatus == 'local_checked') ...[
            const SizedBox(height: 12),
            _InfoBox(
              title: file.moderationStatus == 'manual_review'
                  ? 'Нужна ручная проверка'
                  : 'Локальная проверка',
              text: file.moderationReason,
            ),
          ],
          PhotoRotationButtons(file: file),
          if (file.isImage && url.isNotEmpty) ...[
            const SizedBox(height: 12),
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _openFullScreenImage(context, url, title),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: DocumentImageFrame(
                  image: NetworkImage(url),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.network(
                        url,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) => Container(
                          color: mint,
                          alignment: Alignment.center,
                          child: const Text(
                            'Не удалось открыть изображение',
                            style: TextStyle(
                              color: muted,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                      const Positioned(
                        right: 10,
                        bottom: 10,
                        child: _Chip('Открыть'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ] else if (url.isNotEmpty) ...[
            const SizedBox(height: 12),
            _PrimaryButton(
              text: 'Открыть просмотр',
              icon: Icons.visibility_rounded,
              onTap: () =>
                  launchUrl(Uri.parse(url), mode: LaunchMode.inAppBrowserView),
            ),
          ],
        ],
      ),
    );
  }
}

class _CertificateDocumentCard extends StatelessWidget {
  const _CertificateDocumentCard({required this.document});
  final InspectionDocumentInfo document;

  @override
  Widget build(BuildContext context) {
    final title = inspectionRequiredLabels[document.type] ?? document.type;
    final url = _absoluteFileUrl(document.viewUrl);
    final isImage =
        _looksLikeImageUrl(document.viewUrl) ||
        _looksLikeImageUrl(document.objectKey);
    return _Card(
      elevated: true,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: softGreen,
                child: Icon(
                  isImage ? Icons.image_rounded : Icons.description_rounded,
                  color: green,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: ink,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const _Chip('без скачивания'),
            ],
          ),
          if (isImage && url.isNotEmpty) ...[
            const SizedBox(height: 12),
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _openFullScreenImage(context, url, title),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: DocumentImageFrame(
                  image: NetworkImage(url),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.network(
                        url,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) => Container(
                          color: mint,
                          alignment: Alignment.center,
                          child: const Text(
                            'Файл недоступен для просмотра',
                            style: TextStyle(
                              color: muted,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                      const _WatermarkOverlay(),
                      const Positioned(
                        right: 10,
                        bottom: 10,
                        child: _Chip('Открыть'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ] else if (url.isNotEmpty) ...[
            const SizedBox(height: 12),
            _PrimaryButton(
              text: 'Открыть просмотр',
              icon: Icons.visibility_rounded,
              onTap: () =>
                  launchUrl(Uri.parse(url), mode: LaunchMode.inAppBrowserView),
            ),
            const SizedBox(height: 8),
            const Text(
              'Документ доступен только для просмотра.',
              style: TextStyle(color: muted, fontWeight: FontWeight.w700),
            ),
          ] else ...[
            const SizedBox(height: 10),
            const Text(
              'Документ прикреплен к реестру. Скачивание и печать отключены.',
              style: TextStyle(color: muted, fontWeight: FontWeight.w700),
            ),
          ],
        ],
      ),
    );
  }
}

void _openFullScreenImage(BuildContext context, String url, String title) {
  final number = _QualityInspectionScope.numberOf(context);
  final heading = number != null && number.isNotEmpty
      ? '${tr(context, 'Инспекция')} № $number · $title'
      : title;
  showDialog<void>(
    context: context,
    barrierColor: Colors.black,
    builder: (context) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                minScale: 0.7,
                maxScale: 5,
                child: Center(
                  child: Image.network(
                    url,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) => const Text(
                      'Файл недоступен для просмотра',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 12,
              top: 12,
              right: 12,
              child: Row(
                children: [
                  IconButton.filled(
                    style: IconButton.styleFrom(backgroundColor: Colors.white),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: ink),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      heading,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Positioned.fill(
              child: IgnorePointer(child: _WatermarkOverlay()),
            ),
          ],
        ),
      ),
    ),
  );
}

class _DocumentView extends StatelessWidget {
  const _DocumentView({required this.vehicle});
  final RegistryVehicle? vehicle;

  @override
  Widget build(BuildContext context) {
    final item = vehicle;
    final docLines = item == null
        ? const <String>[]
        : [
            if (item.certificateNumber.isNotEmpty)
              '№ ${item.certificateNumber}',
            if (item.vin.isNotEmpty) 'VIN ${item.vin}',
            if (item.plateNumber.isNotEmpty) item.plateNumber,
            if (item.validUntil.isNotEmpty) 'Действует до ${item.validUntil}',
          ];
    return _Watermark(
      child: _AppScreen(
        title: 'Просмотр свидетельства',
        subtitle: 'Без скачивания и печати',
        activeNav: 1,
        leadingBack: true,
        child: Column(
          children: [
            Container(
              constraints: const BoxConstraints(minHeight: 420),
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(22, 26, 22, 26),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22),
                boxShadow: const [
                  BoxShadow(color: Color(0x1200351F), blurRadius: 18),
                ],
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const _MiniLogo(size: 82),
                  const SizedBox(height: 22),
                  const Text(
                    'СВИДЕТЕЛЬСТВО ГБО',
                    style: TextStyle(
                      color: ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    item?.certificateNumber.isEmpty ?? true
                        ? 'Номер не указан'
                        : '№ ${item!.certificateNumber}',
                    style: const TextStyle(
                      color: muted,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 36),
                  Text(
                    docLines.isEmpty
                        ? 'Данные не выбраны'
                        : docLines.join('\n'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: ink,
                      height: 1.8,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 26),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _QrButton(),
                      CircleAvatar(
                        backgroundColor: green,
                        child: Icon(Icons.check_rounded, color: Colors.white),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Скачивание и печать недоступны',
                    style: TextStyle(
                      color: danger,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Данные пакета документов', style: _section),
                  const SizedBox(height: 10),
                  if (item == null || item.documents.isEmpty)
                    const Text(
                      'Файлы инспекции не прикреплены к найденной записи.',
                      style: TextStyle(
                        color: muted,
                        fontWeight: FontWeight.w700,
                      ),
                    )
                  else
                    for (final document in item.documents)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _CertificateDocumentCard(document: document),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QrButton extends StatelessWidget {
  const _QrButton();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 70,
      height: 62,
      decoration: BoxDecoration(
        color: green,
        borderRadius: BorderRadius.circular(14),
      ),
      child: const Center(
        child: Text(
          'QR',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900),
        ),
      ),
    );
  }
}

class _LawInfo extends StatelessWidget {
  const _LawInfo({
    required this.title,
    required this.excerpt,
    required this.body,
  });

  final String title;
  final String excerpt;
  final String body;

  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Информация по закону',
      subtitle: 'Правила и условия проверки',
      activeNav: _NavScope.publicModeOf(context) ? 2 : 3,
      child: Column(
        children: [
          const _ServiceNotice(),
          const SizedBox(height: 14),
          _ListTileCard(
            icon: Icons.policy_rounded,
            title: title,
            subtitle: excerpt,
            status: 'Подробнее',
            onTap: () => _showLawExtract(context, title: title, text: body),
          ),
        ],
      ),
    );
  }
}

class _ServiceNotice extends StatelessWidget {
  const _ServiceNotice();

  @override
  Widget build(BuildContext context) {
    const color = ink;
    return Column(
      children: [
        Text(
          independentServiceNotice,
          textAlign: TextAlign.center,
          style: TextStyle(color: color, fontSize: 13, height: 1.4),
        ),
        TextButton.icon(
          onPressed: () =>
              launchUrl(officialLawUri, mode: LaunchMode.externalApplication),
          icon: const Icon(Icons.open_in_new_rounded, size: 16),
          label: const Text('Официальный источник: Әділет — приказ №600'),
          style: TextButton.styleFrom(foregroundColor: color),
        ),
      ],
    );
  }
}

class _OrgMap extends StatelessWidget {
  const _OrgMap({
    required this.go,
    required this.organizations,
    required this.certificates,
    required this.onReload,
    required this.onOpenCertificate,
    required this.onOpenOrganization,
  });
  final void Function(int) go;
  final List<OrganizationSummary> organizations;
  final List<RegistryVehicle> certificates;
  final Future<void> Function() onReload;
  final ValueChanged<RegistryVehicle> onOpenCertificate;
  final Future<void> Function(String id, String title) onOpenOrganization;

  @override
  Widget build(BuildContext context) {
    final mapItems = _mapOrganizations(organizations);
    final canGoBack = _NavScope.canGoBackOf(context);
    final back = _NavScope.backOf(context);
    final publicMode = _NavScope.publicModeOf(context);
    return Stack(
      children: [
        Positioned.fill(
          child: _OsmOrganizationsMap(
            organizations: mapItems,
            certificates: certificates,
            onOpenCertificate: onOpenCertificate,
            onOpenOrganization: onOpenOrganization,
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: _Card(
              elevated: true,
              color: Colors.white.withValues(alpha: 0.94),
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
              child: Row(
                children: [
                  if (canGoBack)
                    InkWell(
                      onTap: back,
                      borderRadius: BorderRadius.circular(19),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: const BoxDecoration(
                          color: softGreen,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.chevron_left_rounded,
                          color: green,
                          size: 28,
                        ),
                      ),
                    )
                  else
                    const _MiniLogo(size: 38),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Карта организаций',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: ink,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          [
                            'организации ${mapItems.length}',
                            if (certificates.isNotEmpty)
                              'инспекции ${certificates.where((item) => item.inspectionLat != null && item.inspectionLng != null).length}',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: muted,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton.filledTonal(
                    onPressed: onReload,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 0,
          child: SafeArea(
            top: false,
            child: _BottomNav(active: publicMode ? 1 : 2, go: go),
          ),
        ),
      ],
    );
  }
}

class _InspectionOrgCard extends StatelessWidget {
  const _InspectionOrgCard({required this.go});
  final void Function(int) go;

  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Инспекционный орган',
      subtitle: 'Карточка организации',
      activeNav: 2,
      leadingBack: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _GreenPanel(
            title: 'Инспекция №3',
            subtitle: 'Алматы · активна',
            trailing: const _WhiteMiniPill('На карте'),
          ),
          const SizedBox(height: 14),
          const Text('Услуги', style: _section),
          const SizedBox(height: 10),
          const _InfoBox(
            title: 'Оформление свидетельств ГБО',
            text: 'Выдача справок\nВидео сопровождение\nГрафик: 09:00-18:00',
          ),
          const _ListTileCard(
            icon: Icons.location_on_rounded,
            title: 'Адрес инспекции',
            subtitle: 'Алматы, ул. Абая 48',
            status: 'Открыть',
          ),
          _DualButtons(
            left: 'Позвонить',
            right: 'Маршрут',
            onLeft: () => launchUrl(Uri(scheme: 'tel', path: '+77001112233')),
            onRight: () => launchUrl(
              Uri.parse(
                'https://www.openstreetmap.org/?mlat=43.238949&mlon=76.889709#map=17/43.238949/76.889709',
              ),
              mode: LaunchMode.externalApplication,
            ),
          ),
          const SizedBox(height: 12),
          _OsmOrganizationsMap(
            height: 138,
            organizations: _mapOrganizations(const [
              OrganizationSummary(
                id: 'local-inspection-3',
                name: 'Инспекция №3',
                bin: '240101300003',
                status: 'active',
                region: 'Алматы',
                type: 'inspection_org',
                address: 'ул. Абая 48',
                lat: 43.237156,
                lng: 76.945618,
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

class _InstallerCard extends StatelessWidget {
  const _InstallerCard({required this.go});
  final void Function(int) go;

  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Установщик ГБО',
      subtitle: 'Карточка установщика',
      activeNav: 2,
      leadingBack: true,
      child: Column(
        children: [
          _GreenHero(
            title: 'EcoGas Install',
            subtitle: 'Продвинутый установщик',
            button: 'Акция',
            onTap: () => _showInfoDialog(
              context,
              title: 'Акция установщика',
              text: 'Информация о платном размещении и условиях продвижения.',
            ),
          ),
          const _InfoBox(
            title: 'Профиль компании',
            text: 'Установка ГБО\nРемонт\nДокументы\nЕжедневно: 09:00-19:00',
          ),
          const _InfoBox(
            title: 'Специализация установщика',
            text: 'Метан · пропан\nГарантия 12 месяцев\nВыездная диагностика',
          ),
          const _GreenHero(
            title: 'Сертифицированная установка',
            subtitle: 'Разрешение действует до 2028',
            button: 'PDF',
            onTap: null,
          ),
          _DualButtons(
            left: 'Позвонить',
            right: 'Построить маршрут',
            onLeft: () => launchUrl(Uri(scheme: 'tel', path: '+77005259736')),
            onRight: () => launchUrl(
              Uri.parse(
                'https://www.openstreetmap.org/?mlat=43.2500&mlon=76.9300#map=17/43.2500/76.9300',
              ),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ],
      ),
    );
  }
}

class _InspectorHome extends StatelessWidget {
  const _InspectorHome({
    this.workspacePicker,
    this.localDrafts,
    required this.go,
    required this.inspections,
    required this.organization,
    required this.isManager,
    this.onTopUp,
    required this.isQualityControl,
    this.reviewerId = '',
    required this.onReload,
    required this.onNewInspection,
    required this.onImportXlsx,
    required this.onOpenInspection,
  });
  final void Function(int) go;
  final List<InspectionSummary> inspections;
  final Widget? localDrafts;
  final Widget? workspacePicker;
  final OrganizationSummary? organization;
  final bool isManager;
  final VoidCallback? onTopUp;
  final bool isQualityControl;
  final String reviewerId;
  final VoidCallback onReload;
  final VoidCallback onNewInspection;
  final VoidCallback onImportXlsx;
  final ValueChanged<InspectionSummary> onOpenInspection;

  @override
  Widget build(BuildContext context) {
    final active = inspections.where((item) => item.status != 'draft').toList();
    final pending = inspections
        .where(
          (item) =>
              item.status ==
                  (isQualityControl ? 'submitted' : 'quality_approved') &&
              (!isQualityControl || item.qualityReviewerId.isEmpty),
        )
        .toList();
    final mine = inspections
        .where(
          (item) =>
              isQualityControl &&
              item.status == 'submitted' &&
              item.isReviewAssignedTo(reviewerId),
        )
        .toList();
    return _AppScreen(
      title: 'Инспекционный орган',
      subtitle: organization?.name.isNotEmpty == true
          ? '${organization!.name} · ${isQualityControl
                ? 'контроль качества'
                : isManager
                ? 'руководитель'
                : 'сотрудник'}'
          : isManager
          ? 'Руководитель'
          : 'Сотрудник',
      activeNav: 0,
      go: go,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ?workspacePicker,
          if (isManager) ...[
            _Card(
              elevated: true,
              child: Column(
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.account_balance_wallet_rounded,
                        color: green,
                        size: 32,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Ваш баланс', style: _section),
                            const SizedBox(height: 6),
                            Text(
                              organization == null
                                  ? '—'
                                  : '${organization!.balanceAmount.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (match) => '${match[1]} ')} ${organization!.balanceCurrency == 'KZT' ? '₸' : organization!.balanceCurrency}',
                              style: const TextStyle(
                                color: green,
                                fontSize: 28,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: onReload,
                        tooltip: 'Обновить',
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _PrimaryButton(
                    text: 'Пополнить',
                    icon: Icons.add_rounded,
                    onTap: onTopUp,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          if (!isQualityControl && (!isManager || workspacePicker == null))
            _GreenHero(
              title: 'Инспекции ГБО',
              subtitle: 'создание и фотофиксация свидетельств',
              button: 'Новая',
              onTap: onNewInspection,
            ),
          Row(
            children: [
              Expanded(
                child: _StatCard(active.length.toString(), 'создано', green),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatCard(
                  pending.length.toString(),
                  isQualityControl ? 'доступно' : 'на проверке',
                  warn,
                ),
              ),
            ],
          ),
          if ((isManager || isQualityControl) && pending.isNotEmpty) ...[
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                isQualityControl
                    ? 'Доступны для проверки'
                    : 'Ожидают утверждения руководителя',
                style: _section,
              ),
            ),
            for (final item in pending)
              _ListTileCard(
                icon: Icons.verified_rounded,
                title: item.certificateNumber.isEmpty
                    ? item.vehiclePlate
                    : 'Свидетельство ${item.certificateNumber}',
                subtitle: [
                  item.vehiclePlate,
                  item.createdByName.isEmpty
                      ? item.createdByPhone
                      : item.createdByName,
                  _shortDateTime(item.submittedAt),
                ].where((value) => value.trim().isNotEmpty).join(' · '),
                status: 'Проверить',
                onTap: () => onOpenInspection(item),
              ),
          ],
          if (!isQualityControl && (!isManager || workspacePicker == null)) ...[
            const SizedBox(height: 12),
            _PrimaryButton(
              text: 'Новая инспекция',
              icon: Icons.add_rounded,
              onTap: onNewInspection,
            ),
            const SizedBox(height: 10),
            _PrimaryButton(
              text: 'Загрузить XLSX свидетельство',
              icon: Icons.upload_file_rounded,
              onTap: onImportXlsx,
            ),
          ],
          if (localDrafts != null && !isQualityControl && !isManager)
            localDrafts!,
          if (isQualityControl && mine.isNotEmpty) ...[
            const Text('Мои проверки', style: _section),
            for (final item in mine)
              _ListTileCard(
                icon: Icons.fact_check_rounded,
                title: item.vehiclePlate,
                subtitle: item.certificateNumber,
                status: 'На проверке у вас',
                onTap: () => onOpenInspection(item),
              ),
          ],
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Row(
              children: [
                const Expanded(child: Text('Мои инспекции', style: _section)),
                IconButton(
                  tooltip: tr(context, 'Обновить'),
                  onPressed: onReload,
                  icon: const Icon(Icons.refresh_rounded, color: green),
                ),
              ],
            ),
          ),
          if (active.isEmpty)
            const _InfoBox(
              title: 'Инспекций пока нет',
              text:
                  'Созданные инспекции появятся здесь после сохранения на сервере.',
            )
          else
            for (final item in active)
              _ListTileCard(
                icon: Icons.description_rounded,
                title: item.vehiclePlate.isEmpty
                    ? 'Инспекция ${item.createdAt}'
                    : item.vehiclePlate,
                subtitle: [
                  item.vehicleName.isEmpty ? 'ТС' : item.vehicleName,
                  'VIN ${item.vehicleVin.isEmpty ? '-' : item.vehicleVin}',
                  'фото ${item.photoCount}',
                  item.createdByName.isEmpty
                      ? item.createdByPhone
                      : item.createdByName,
                ].where((value) => value.trim().isNotEmpty).join(' · '),
                status:
                    item.status == 'submitted' &&
                        item.qualityReviewerId.isNotEmpty
                    ? 'На проверке: ${item.qualityReviewerName.isEmpty ? 'сотрудник контроля качества' : item.qualityReviewerName}'
                    : _inspectionStatusLabel(item.status),
                onTap: () => onOpenInspection(item),
              ),
        ],
      ),
    );
  }
}

String _inspectionStatusLabel(String status) {
  return switch (status) {
    'draft' => 'Черновик',
    'submitted' => 'Контроль качества',
    'quality_approved' => 'На утверждении руководителя',
    'approved' => 'В реестре',
    'rejected' => 'На исправлении',
    'blocked' => 'Заблокировано',
    _ => status.isEmpty ? 'Новый' : status,
  };
}

String _shortDateTime(String value) {
  if (value.trim().isEmpty) return '';
  final date = DateTime.tryParse(value);
  if (date == null) return value.split('T').first;
  final local = date.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.day)}.${two(local.month)}.${local.year} ${two(local.hour)}:${two(local.minute)}';
}

class _OwnerStep extends StatelessWidget {
  const _OwnerStep({
    required this.certificateScopeKey,
    required this.checkCertificateNumber,
    this.reviewFiles = const [],
    required this.certificateNumber,
    required this.inspectionDate,
    required this.ownerPhone,
    required this.ownerIin,
    required this.editingQuality,
    required this.onInspectionDate,
    required this.onOwnerPhone,
    required this.onOwnerIin,
    required this.ownerName,
    required this.ownerAddress,
    required this.ownerKind,
    required this.onCertificateNumber,
    required this.onOwnerKind,
    required this.onOwnerName,
    required this.onOwnerAddress,
    required this.onNext,
  });
  final String inspectionDate;
  final String certificateScopeKey;
  final Future<bool> Function(String number) checkCertificateNumber;
  final String ownerPhone;
  final String ownerIin;
  final bool editingQuality;
  final ValueChanged<String> onInspectionDate;
  final ValueChanged<String> onOwnerPhone;
  final ValueChanged<String> onOwnerIin;
  final String certificateNumber;
  final String ownerName;
  final String ownerAddress;
  final String ownerKind;
  final ValueChanged<String> onCertificateNumber;
  final ValueChanged<String> onOwnerKind;
  final ValueChanged<String> onOwnerName;
  final ValueChanged<String> onOwnerAddress;
  final Future<void> Function() onNext;

  final List<InspectionFileInfo> reviewFiles;
  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: editingQuality ? 'Исправление инспекции' : 'Новая инспекция',
      subtitle: 'Данные владельца',
      activeNav: 1,
      leadingBack: true,
      paymentNav: true,
      child: _QualityDataWithPhotos(
        enabled: editingQuality,
        photoColumns: const ['applicant_application', 'tech_passport'],
        files: reviewFiles,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ProgressDots(step: 1),
            const SizedBox(height: 12),
            _Pills(
              values: const ['Физическое лицо', 'Юридическое лицо'],
              selected: ownerKind,
              onSelected: onOwnerKind,
            ),
            const SizedBox(height: 26),
            CertificateNumberAvailability(
              value: certificateNumber,
              scopeKey: certificateScopeKey,
              check: checkCertificateNumber,
              child: _Input(
                label: 'Номер свидетельства',
                value: certificateNumber,
                hint: 'Введите номер свидетельства',
                inputFormatters: const [_CertificateNumberFormatter()],
                onChanged: onCertificateNumber,
              ),
            ),
            _Input(
              label: 'ФИО / наименование',
              value: ownerName,
              hint: 'Введите владельца',
              onChanged: onOwnerName,
            ),
            _Input(
              label: 'Адрес владельца транспорта',
              value: ownerAddress,
              hint: 'Введите адрес проживания',
              onChanged: onOwnerAddress,
            ),
            _DateFilterInput(
              label: 'Дата инспекции',
              value: inspectionDate,
              onChanged: onInspectionDate,
            ),
            if (editingQuality) ...[
              _Input(
                label: 'Телефон владельца',
                value: ownerPhone,
                onChanged: onOwnerPhone,
                keyboardType: TextInputType.phone,
              ),
            ],
            if (editingQuality || ownerKind == 'Юридическое лицо')
              _Input(
                label: ownerKind == 'Юридическое лицо'
                    ? 'БИН владельца'
                    : 'ИИН владельца',
                value: ownerIin,
                hint: ownerKind == 'Юридическое лицо'
                    ? 'Введите БИН из 12 цифр'
                    : null,
                onChanged: onOwnerIin,
                keyboardType: TextInputType.number,
                inputFormatters: ownerKind == 'Юридическое лицо'
                    ? [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(12),
                      ]
                    : null,
              ),
            const SizedBox(height: 120),
            _PrimaryButton(
              text: 'Продолжить',
              onTap: () => unawaited(onNext()),
            ),
          ],
        ),
      ),
    );
  }
}

class _CylinderStep extends StatelessWidget {
  const _CylinderStep({
    this.usesTwoCylinders = false,
    this.secondNumber = '',
    this.secondValues = const {},
    this.onSecondValue,
    this.onTwoCylinders,
    this.onSecondNumber,
    this.reviewFiles = const [],
    this.editingQuality = false,
    required this.number,
    required this.maker,
    required this.volume,
    required this.year,
    required this.fuel,
    required this.reducerName,
    required this.controlUnitName,
    required this.reducerOptions,
    required this.controlUnitOptions,
    required this.makerOptions,
    required this.shape,
    required this.onNumber,
    required this.onMaker,
    required this.onVolume,
    required this.onYear,
    required this.onFuel,
    required this.onReducerName,
    required this.onControlUnitName,
    required this.onShape,
    required this.onNext,
  });
  final bool usesTwoCylinders;
  final String secondNumber;
  final Map<String, String> secondValues;
  final void Function(String, String)? onSecondValue;
  final ValueChanged<bool>? onTwoCylinders;
  final ValueChanged<String>? onSecondNumber;
  final String number;
  final String maker;
  final String volume;
  final String year;
  final String fuel;
  final String reducerName;
  final String controlUnitName;
  final List<String> reducerOptions;
  final List<String> controlUnitOptions;
  final List<String> makerOptions;
  final String shape;
  final ValueChanged<String> onNumber;
  final ValueChanged<String> onMaker;
  final ValueChanged<String> onVolume;
  final ValueChanged<String> onYear;
  final ValueChanged<String> onFuel;
  final ValueChanged<String> onReducerName;
  final ValueChanged<String> onControlUnitName;
  final ValueChanged<String> onShape;
  final VoidCallback onNext;

  final List<InspectionFileInfo> reviewFiles;
  final bool editingQuality;
  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Новая инспекция',
      subtitle: 'Данные газового баллона',
      activeNav: 1,
      leadingBack: true,
      paymentNav: true,
      child: _QualityDataWithPhotos(
        enabled: editingQuality,
        files: reviewFiles,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ProgressDots(step: 3),
            const SizedBox(height: 12),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr(context, 'Используются два баллона')),
              value: usesTwoCylinders,
              onChanged: onTwoCylinders == null
                  ? null
                  : (value) => onTwoCylinders!(value ?? false),
            ),
            if (usesTwoCylinders) const Text('Первый баллон', style: _section),
            _Pills(
              values: const ['Тороидальный', 'Цилиндрический'],
              selected: shape,
              onSelected: onShape,
            ),
            const SizedBox(height: 14),
            _Input(
              label: usesTwoCylinders
                  ? 'Номер первого баллона'
                  : 'Номер баллона',
              value: number,
              hint: 'Введите номер баллона',
              onChanged: onNumber,
            ),
            _EquipmentPicker(
              label: 'Производитель',
              value: maker,
              options: makerOptions,
              otherHint: 'Введите производителя',
              onChanged: onMaker,
            ),
            _Input(
              label: 'Объем',
              value: volume,
              hint: 'Например 54 л',
              keyboardType: TextInputType.number,
              onChanged: onVolume,
            ),
            _DateFilterInput(
              label: 'Дата выпуска баллона (обязательно)',
              value: year,
              firstDate: DateTime(1900),
              lastDate: DateTime.now(),
              onChanged: onYear,
            ),
            if (usesTwoCylinders) ...[
              const SizedBox(height: 24),
              const Text('Второй баллон', style: _section),
              const SizedBox(height: 12),
              const Text('Тип второго баллона', style: _section),
              _Pills(
                values: const ['Тороидальный', 'Цилиндрический'],
                selected: secondValues['shape'] ?? '',
                onSelected: (v) => onSecondValue?.call('shape', v),
              ),
              _Input(
                label: 'Номер второго баллона',
                value: secondNumber,
                onChanged: onSecondNumber,
              ),
              _EquipmentPicker(
                label: 'Производитель второго баллона',
                value: secondValues['manufacturer'] ?? '',
                options: makerOptions,
                otherHint: 'Введите производителя',
                onChanged: (v) => onSecondValue?.call('manufacturer', v),
              ),
              _Input(
                label: 'Объем второго баллона',
                value: secondValues['volumeLiters'] ?? '',
                keyboardType: TextInputType.number,
                onChanged: (v) => onSecondValue?.call('volumeLiters', v),
              ),
              _DateFilterInput(
                label: 'Дата выпуска второго баллона',
                value: secondValues['producedAt'] ?? '',
                firstDate: DateTime(1900),
                lastDate: DateTime.now(),
                onChanged: (v) => onSecondValue?.call('producedAt', v),
              ),
            ],
            if (usesTwoCylinders)
              const Padding(
                padding: EdgeInsets.only(top: 20, bottom: 12),
                child: Text('Общие данные ГБО', style: _section),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(left: 4, bottom: 8),
                    child: Text(
                      'Тип газа (обязательно)',
                      style: TextStyle(
                        color: muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  _Pills(
                    values: const ['СНГ', 'КПГ'],
                    selected: _normalizeFuelType(fuel),
                    onSelected: onFuel,
                  ),
                ],
              ),
            ),
            _EquipmentPicker(
              label: 'Название редуктора',
              value: reducerName,
              options: reducerOptions,
              otherHint: 'Введите название редуктора',
              onChanged: onReducerName,
            ),
            _EquipmentPicker(
              label: 'Электронный блок управления',
              value: controlUnitName,
              options: controlUnitOptions,
              otherHint: 'Введите название ЭБУ',
              onChanged: onControlUnitName,
            ),
            const SizedBox(height: 62),
            _PrimaryButton(text: 'Продолжить', onTap: onNext),
          ],
        ),
      ),
    );
  }
}

class _VehicleStep extends StatelessWidget {
  const _VehicleStep({
    this.reviewFiles = const [],
    required this.plate,
    required this.year,
    required this.editingQuality,
    required this.onYear,
    required this.vin,
    required this.makeModel,
    required this.onPlate,
    required this.onVin,
    required this.onMakeModel,
    required this.onNext,
  });
  final String year;
  final bool editingQuality;
  final ValueChanged<String> onYear;
  final String plate;
  final String vin;
  final String makeModel;
  final ValueChanged<String> onPlate;
  final ValueChanged<String> onVin;
  final ValueChanged<String> onMakeModel;
  final VoidCallback onNext;

  final List<InspectionFileInfo> reviewFiles;
  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Новая инспекция',
      subtitle: 'Данные транспортного средства',
      activeNav: 1,
      leadingBack: true,
      paymentNav: true,
      child: _QualityDataWithPhotos(
        enabled: editingQuality,
        files: reviewFiles,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ProgressDots(step: 2),
            const SizedBox(height: 26),
            _Input(
              label: 'Государственный номер',
              value: plate,
              hint: 'Введите госномер',
              inputFormatters: const [_PlateNumberFormatter()],
              onChanged: onPlate,
            ),
            _Input(
              label: 'VIN',
              value: vin,
              hint: 'Введите VIN',
              onChanged: onVin,
            ),
            _Input(
              label: 'Марка и модель',
              value: makeModel,
              hint: 'Введите марку и модель',
              onChanged: onMakeModel,
            ),
            if (editingQuality)
              _Input(
                label: 'Год автомобиля',
                value: year,
                onChanged: onYear,
                keyboardType: TextInputType.number,
              ),
            const SizedBox(height: 84),
            _PrimaryButton(text: 'Продолжить', onTap: onNext),
          ],
        ),
      ),
    );
  }
}

class _PhotoStep extends StatelessWidget {
  const _PhotoStep({
    required this.step,
    required this.title,
    required this.caption,
    required this.photoName,
    required this.photoBytes,
    required this.uploaded,
    this.locked = false,
    this.passportMode = false,
    this.labelPhoto = false,
    this.onUploadPhoto,
    this.onUploadPdf,
    this.existingFiles = const [],
    this.secondary,
    required this.onCamera,
    required this.onNext,
  });
  final int step;
  final String title;
  final String caption;
  final String? photoName;
  final List<int>? photoBytes;
  final bool uploaded;
  final bool locked;
  final bool passportMode;
  final bool labelPhoto;
  final VoidCallback? onUploadPhoto, onUploadPdf;
  final List<InspectionFileInfo> existingFiles;
  final Widget? secondary;
  final VoidCallback onCamera;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: title,
      subtitle: passportMode
          ? 'Бумажный техпаспорт или электронный PDF'
          : 'Фото оригинала',
      activeNav: 1,
      leadingBack: true,
      paymentNav: true,
      child: Column(
        children: [
          _ProgressDots(step: step),
          const SizedBox(height: 14),
          if (labelPhoto) const CylinderLabelPhotoGuide(),
          if (passportMode) ...[
            _PrimaryButton(
              text: 'Сфотографировать бумажный техпаспорт',
              icon: Icons.camera_alt_rounded,
              onTap: locked ? null : onCamera,
            ),
            _PrimaryButton(
              text: 'Загрузить фото техпаспорта',
              icon: Icons.photo_library_rounded,
              onTap: locked ? null : onUploadPhoto,
            ),
            _PrimaryButton(
              text: 'Загрузить электронный PDF',
              icon: Icons.picture_as_pdf_rounded,
              onTap: locked ? null : onUploadPdf,
            ),
          ],
          if (passportMode && photoName?.toLowerCase().endsWith('.pdf') == true)
            _InfoBox(
              title: 'Электронный техпаспорт PDF',
              text:
                  '${photoName!}\nПроверка содержимого выполняется при отправке',
            )
          else if (passportMode &&
              uploaded &&
              photoBytes == null &&
              existingFiles.isNotEmpty)
            for (final file in existingFiles) _InspectionFileCard(file: file)
          else
            _PhotoBox(
              caption: locked
                  ? 'Фото уже загружено и зафиксировано'
                  : photoName == null
                  ? caption
                  : 'Фото выбрано: $photoName',
              imageBytes: photoBytes,
              onTap: locked ? null : onCamera,
              tall: true,
            ),
          if (passportMode)
            const _InfoBox(
              title: 'Проверка техпаспорта',
              text:
                  'PDF должен содержать техпаспорт этого автомобиля: проверяются VIN и государственный номер. Для фотографии проверяется только качество снимка, без распознавания текста. Каспи и другие приложения: сохраните PDF и выберите его в файлах.',
            )
          else
            const _InfoBox(
              title: 'Контроль качества',
              text: '• без бликов\n• номер читается\n• год выпуска виден',
            ),
          if (!passportMode)
            _PrimaryButton(
              text: locked
                  ? 'Фото зафиксировано'
                  : photoName == null
                  ? (passportMode
                        ? 'Сфотографировать бумажный техпаспорт'
                        : 'Сделать фото')
                  : (passportMode
                        ? 'Сфотографировать бумажный техпаспорт'
                        : 'Выбрать другое фото'),
              icon: locked ? Icons.lock_rounded : Icons.camera_alt_rounded,
              onTap: locked ? null : onCamera,
            ),
          ?secondary,
          if (uploaded || photoBytes?.isNotEmpty == true) ...[
            const SizedBox(height: 12),
            _PrimaryButton(
              text: 'Далее',
              icon: Icons.check_rounded,
              onTap: onNext,
            ),
          ],
        ],
      ),
    );
  }
}

class _DocumentScanStep extends StatelessWidget {
  const _DocumentScanStep({
    this.usesTwoCylinders = false,
    required this.names,
    required this.uploaded,
    this.selected = const {},
    required this.onUpload,
    required this.onCamera,
    this.readOnly = false,
    this.requireApplicantPhotos = true,
    required this.onNext,
  });
  final bool usesTwoCylinders;
  final Map<String, String> names;
  final Map<String, bool> uploaded;
  final Set<String> selected;
  final void Function(String type, String label) onUpload;
  final void Function(String type, String label) onCamera;
  final bool readOnly;
  final bool requireApplicantPhotos;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final documents = cylinderPackageDocuments(usesTwoCylinders);
    final allSelected = documents.keys
        .where(
          (type) =>
              requireApplicantPhotos ||
              protectedInspectionDocuments.contains(type),
        )
        .every((type) => uploaded[type] == true || selected.contains(type));
    return _AppScreen(
      title: 'Пакет документов',
      subtitle: requireApplicantPhotos
          ? (usesTwoCylinders
                ? '7 обязательных файлов'
                : '5 обязательных файлов')
          : 'Документы инспекции',
      activeNav: 1,
      leadingBack: true,
      paymentNav: true,
      child: Column(
        children: [
          _ProgressDots(step: 7),
          const SizedBox(height: 14),
          const _InfoBox(
            title: 'Загрузите полный комплект',
            text:
                'Наблюдатель увидит свидетельство и техпаспорт. Контрольный орган увидит весь пакет.',
          ),
          const SizedBox(height: 10),
          if (readOnly)
            const _InfoBox(
              title: 'Документы инспектора защищены',
              text:
                  'Рабочие записи и отчёты инспекции можно просматривать, но нельзя заменять.',
            ),
          for (final entry in documents.entries)
            Column(
              children: [
                _ListTileCard(
                  icon: names.containsKey(entry.key)
                      ? Icons.check_circle_rounded
                      : Icons.upload_file_rounded,
                  title: entry.value,
                  subtitle: names[entry.key] ?? 'PDF, JPG, PNG',
                  status:
                      readOnly &&
                          protectedInspectionDocuments.contains(entry.key)
                      ? 'Зафиксировано'
                      : uploaded[entry.key] == true
                      ? 'Загружено'
                      : names.containsKey(entry.key)
                      ? 'Выбрано'
                      : 'Выбрать',
                  onTap:
                      readOnly &&
                          protectedInspectionDocuments.contains(entry.key)
                      ? null
                      : () => onUpload(entry.key, entry.value),
                ),
                if (!readOnly ||
                    !protectedInspectionDocuments.contains(entry.key))
                  Row(
                    children: [
                      Expanded(
                        child: _PrimaryButton(
                          text: 'Файл',
                          icon: Icons.upload_file_rounded,
                          onTap: () => onUpload(entry.key, entry.value),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _PrimaryButton(
                          text: 'Камера',
                          icon: Icons.camera_alt_rounded,
                          onTap: () => onCamera(entry.key, entry.value),
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 12),
              ],
            ),
          if (allSelected) ...[
            const SizedBox(height: 12),
            _PrimaryButton(
              text: 'Далее',
              icon: Icons.check_rounded,
              onTap: onNext,
            ),
          ],
        ],
      ),
    );
  }
}

class _ValidityStep extends StatelessWidget {
  const _ValidityStep({
    required this.issuedAt,
    required this.validUntil,
    required this.onNext,
  });

  final String issuedAt;
  final String validUntil;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final issueDate = issuedAt.isEmpty ? _todayIsoDate() : issuedAt;
    final expiryDate = validUntil.isEmpty
        ? _plusYearsIso(issueDate, 2)
        : validUntil;
    return _AppScreen(
      title: 'Срок действия',
      subtitle: '2 года',
      activeNav: 1,
      child: Column(
        children: [
          _ProgressDots(step: 6),
          const SizedBox(height: 12),
          _Input(label: 'Дата выдачи', value: _displayDate(issueDate)),
          _Input(label: 'Дата окончания', value: _displayDate(expiryDate)),
          _GreenPanel(
            title: '730 дней',
            subtitle: 'Срок действия свидетельства',
            trailing: const Icon(
              Icons.calendar_month_rounded,
              color: Colors.white70,
              size: 34,
            ),
          ),
          const _ToggleRow('НЦА контроль', true),
          const _ToggleRow('QR подпись', true),
          const _ToggleRow('В реестр', true),
          const _ToggleRow('Без штрафов', true),
          _PrimaryButton(text: 'Продолжить', onTap: onNext),
        ],
      ),
    );
  }
}

class _ReviewStep extends StatelessWidget {
  const _ReviewStep({
    required this.onSubmit,
    this.editingQuality = false,
    this.busy = false,
  });
  final bool busy;
  final bool editingQuality;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final checks = [
      'Владелец',
      'Автомобиль',
      'Баллон',
      'Фото',
      'Пакет документов',
      'Подтверждение данных',
    ];
    return _AppScreen(
      title: 'Проверка данных',
      subtitle: editingQuality
          ? 'Исправления контроля качества'
          : 'Выберите, куда сохранить инспекцию',
      activeNav: 1,
      child: Column(
        children: [
          _ProgressDots(step: 8),
          const SizedBox(height: 12),
          for (final c in checks)
            _ListTileCard(
              icon: Icons.check_circle_rounded,
              title: c,
              subtitle: 'Данные заполнены',
              status: 'Готово',
            ),
          _PrimaryButton(
            text: editingQuality
                ? 'Сохранить исправления'
                : 'Завершить заполнение',
            icon: busy ? Icons.hourglass_top_rounded : Icons.send_rounded,
            onTap: busy ? null : onSubmit,
          ),
        ],
      ),
    );
  }
}

class _OperatorHome extends StatelessWidget {
  const _OperatorHome({required this.go});
  final void Function(int) go;

  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Панель оператора',
      subtitle: 'АЦТО · региональный контроль',
      activeNav: 0,
      child: Column(
        children: [
          Row(
            children: const [
              Expanded(child: _StatCard('12', 'на проверке', green)),
              SizedBox(width: 10),
              Expanded(child: _StatCard('4', 'риски', warn)),
            ],
          ),
          const SizedBox(height: 12),
          _PrimaryButton(
            text: 'Открыть очередь',
            icon: Icons.playlist_add_check_rounded,
            onTap: () => go(23),
          ),
          _ListTileCard(
            icon: Icons.description_rounded,
            title: 'ИИН 8601******',
            subtitle: 'Toyota Camry · Алматы',
            status: 'Новая',
            onTap: () => go(23),
          ),
          _ListTileCard(
            icon: Icons.description_rounded,
            title: 'ИИН 9002******',
            subtitle: 'Kia Sportage · Турксиб',
            status: 'Проверка',
          ),
        ],
      ),
    );
  }
}

class _VideoCenter extends StatelessWidget {
  const _VideoCenter({required this.go});
  final void Function(int) go;

  @override
  Widget build(BuildContext context) {
    const cameras = [
      ('CAM-08 · Алматы', 'LIVE'),
      ('CAM-03 · Астана', 'LIVE'),
      ('CAM-12 · Шымкент', 'REC'),
      ('CAM-21 · Караганда', 'LIVE'),
    ];
    return _AppScreen(
      title: 'Видеоцентр НЦА',
      subtitle: 'Онлайн-контроль инспекций',
      activeNav: 1,
      videoNav: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _VideoStatsRow(),
          const SizedBox(height: 18),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 1.28,
            children: [
              for (final camera in cameras)
                _CameraCard(
                  title: camera.$1,
                  status: camera.$2,
                  onTap: () => go(30),
                ),
            ],
          ),
          const SizedBox(height: 28),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text('Карта событий', style: _section),
          ),
          const SizedBox(height: 12),
          _OsmOrganizationsMap(
            height: 240,
            organizations: _mapOrganizations(const [
              OrganizationSummary(
                id: 'local-inspection-3',
                name: 'Инспекция №3',
                bin: '240101300003',
                status: 'active',
                region: 'Алматы',
                type: 'inspection_org',
                address: 'пр. Достык 132',
                lat: 43.237156,
                lng: 76.945618,
              ),
              OrganizationSummary(
                id: 'local-installer',
                name: 'EcoGas Install',
                bin: '123456789012',
                status: 'active',
                region: 'Алматы',
                type: 'installer',
                address: 'ул. Абая 48',
                lat: 43.238949,
                lng: 76.889709,
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

class _VideoStatsRow extends StatelessWidget {
  const _VideoStatsRow();

  @override
  Widget build(BuildContext context) {
    const items = [
      (Icons.videocam_rounded, '6 LIVE', danger),
      (Icons.camera_alt_rounded, '24 камеры', green),
      (Icons.warning_rounded, '2 события', warn),
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final item in items)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: item.$3.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(item.$1, color: item.$3, size: 14),
                const SizedBox(width: 6),
                Text(
                  item.$2,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: item.$3,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _LiveCamera extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: darkGreen,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                const CircleAvatar(radius: 18, backgroundColor: Colors.white),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'CAM-08 · LIVE',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      SizedBox(height: 5),
                      Text(
                        'Алматы · EcoGas Service',
                        style: TextStyle(color: Colors.white70, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: Colors.white24),
                ),
                child: Stack(
                  children: const [
                    Positioned(left: 18, top: 18, child: _LiveBadge()),
                    Positioned(
                      right: 18,
                      top: 18,
                      child: _WhiteMiniPill('НЦА ONLINE'),
                    ),
                    Center(
                      child: SizedBox(
                        width: 320,
                        height: 260,
                        child: _LargeCarOutline(),
                      ),
                    ),
                    Positioned(
                      left: 18,
                      bottom: 46,
                      child: Text(
                        'INSP-2026-04122 · 777 AAA 02',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    Positioned(
                      left: 18,
                      bottom: 22,
                      child: Text(
                        '12:42:08 · запись защищена',
                        style: TextStyle(color: Colors.white54, fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'CAM-08 · LIVE · 19.09.2026 11:48',
              style: TextStyle(color: Colors.white70, fontSize: 11),
            ),
            const SizedBox(height: 4),
            const LinearProgressIndicator(
              value: .72,
              minHeight: 4,
              color: green,
              backgroundColor: Colors.white24,
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: const [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: Colors.white,
                  child: Icon(Icons.camera_alt_rounded, color: green),
                ),
                CircleAvatar(
                  radius: 28,
                  backgroundColor: Colors.white,
                  child: Icon(Icons.check_rounded, color: green),
                ),
                CircleAvatar(
                  radius: 28,
                  backgroundColor: Color(0xFFFFF2D8),
                  child: Icon(Icons.warning_rounded, color: warn),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: danger,
        borderRadius: BorderRadius.circular(13),
      ),
      child: const Text(
        '• LIVE',
        style: TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _LargeCarOutline extends StatelessWidget {
  const _LargeCarOutline();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _LargeCarOutlinePainter());
  }
}

class _LargeCarOutlinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white70
      ..strokeWidth = 2.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(size.width * .10, size.height * .62)
      ..lineTo(size.width * .20, size.height * .28)
      ..lineTo(size.width * .38, size.height * .10)
      ..lineTo(size.width * .74, size.height * .10)
      ..lineTo(size.width * .88, size.height * .32)
      ..lineTo(size.width * .96, size.height * .62)
      ..moveTo(size.width * .10, size.height * .62)
      ..quadraticBezierTo(
        size.width * .04,
        size.height * .64,
        size.width * .04,
        size.height * .76,
      )
      ..lineTo(size.width * .04, size.height * .90)
      ..quadraticBezierTo(
        size.width * .04,
        size.height * .98,
        size.width * .13,
        size.height * .98,
      )
      ..lineTo(size.width * .92, size.height * .98)
      ..quadraticBezierTo(
        size.width * .98,
        size.height * .98,
        size.width * .98,
        size.height * .88,
      )
      ..lineTo(size.width * .98, size.height * .72)
      ..quadraticBezierTo(
        size.width * .98,
        size.height * .62,
        size.width * .90,
        size.height * .62,
      )
      ..lineTo(size.width * .10, size.height * .62);
    canvas.drawPath(path, paint);
    canvas.drawCircle(Offset(size.width * .23, size.height * .99), 18, paint);
    canvas.drawCircle(Offset(size.width * .79, size.height * .99), 18, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _CameraApi extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final cams = ['CAM-08', 'CAM-05', 'CAM-12', 'CAM-03'];
    return _AppScreen(
      title: 'API интеграция камер',
      subtitle: 'Подключение IP/API камер',
      activeNav: 3,
      leadingBack: true,
      action: _HeaderIconAction(
        onPressed: () => _showInfoDialog(
          context,
          title: 'API камер',
          text: 'Ссылка на API-интеграцию подготовлена для администратора.',
        ),
        icon: Icons.share_rounded,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _ApiCompactPanel(),
          const SizedBox(height: 24),
          const Padding(
            padding: EdgeInsets.only(left: 4, right: 4, bottom: 14),
            child: Row(
              children: [
                Expanded(child: Text('Камеры', style: _section)),
                Text(
                  'Добавить',
                  style: TextStyle(
                    color: green,
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
          for (final cam in cams) _ApiCameraCard(cam: cam),
          const SizedBox(height: 28),
          _PrimaryButton(
            text: 'Создать API-токен',
            icon: Icons.lock_rounded,
            onTap: () => _showInfoDialog(
              context,
              title: 'API-токен',
              text: 'Токен создается и привязывается к инспекционному органу.',
            ),
          ),
          const SizedBox(height: 10),
          const _ApiSyncStamp(),
        ],
      ),
    );
  }
}

class _ApiCompactPanel extends StatelessWidget {
  const _ApiCompactPanel();

  @override
  Widget build(BuildContext context) {
    final metrics = ResponsiveMetrics.of(context);
    return Container(
      constraints: BoxConstraints(minHeight: metrics.isCompact ? 76 : 68),
      padding: EdgeInsets.fromLTRB(
        metrics.isCompact ? 16 : 20,
        metrics.isCompact ? 12 : 13,
        metrics.isCompact ? 16 : 20,
        metrics.isCompact ? 12 : 13,
      ),
      decoration: BoxDecoration(
        color: green,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x22007A4D),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          const Icon(Icons.share_rounded, color: Colors.white, size: 24),
          SizedBox(width: metrics.isCompact ? 12 : 18),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'REST / Webhook / RTSP',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Версия API v1.6 · защищенный токен',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Color(0xBFFFFFFF),
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: 64,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(17),
            ),
            alignment: Alignment.center,
            child: const Text(
              'Online',
              style: TextStyle(
                color: Color(0x6600351F),
                fontSize: 10,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ApiCameraCard extends StatelessWidget {
  const _ApiCameraCard({required this.cam});
  final String cam;

  @override
  Widget build(BuildContext context) {
    final details = {
      'CAM-08': 'EcoGas Service · RTSP',
      'CAM-05': 'Инспекция № 3 · Webhook',
      'CAM-12': 'City GBO Center · RTSP',
      'CAM-03': 'Gas Control KZ · API',
    };
    final failed = cam == 'CAM-12';
    return _Card(
      elevated: true,
      padding: const EdgeInsets.fromLTRB(15, 11, 10, 11),
      child: Row(
        children: [
          const CircleAvatar(
            radius: 18,
            backgroundColor: softGreen,
            child: Icon(Icons.camera_alt_rounded, color: green, size: 18),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  cam,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _bold,
                ),
                const SizedBox(height: 4),
                Text(
                  details[cam]!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _muted,
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              _Chip(failed ? 'Ошибка' : 'Online'),
              const SizedBox(height: 6),
              const Text(
                'Настроить',
                style: TextStyle(
                  color: green,
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ApiSyncStamp extends StatelessWidget {
  const _ApiSyncStamp();

  @override
  Widget build(BuildContext context) {
    return _Card(
      color: const Color(0xFFF0FAF5),
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Последняя синхронизация',
            style: TextStyle(
              color: muted,
              fontSize: 10,
              fontWeight: FontWeight.w800,
            ),
          ),
          SizedBox(height: 12),
          Text(
            '19.06.2026 · 12:42:18',
            style: TextStyle(
              color: green,
              fontSize: 12,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _VideoAudit extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Аудит видеосессии',
      subtitle: '1238-12-147',
      activeNav: 1,
      leadingBack: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _VideoAuditPanel(),
          const SizedBox(height: 28),
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 18),
            child: Text('Хронология', style: _section),
          ),
          const _VideoAuditTimeline(),
          const SizedBox(height: 34),
          _PrimaryButton(
            text: 'Открыть полное видео',
            icon: Icons.videocam_rounded,
            onTap: () => _showInfoDialog(
              context,
              title: 'Полное видео',
              text: 'Видеоархив доступен после подключения HLS-сессии камеры.',
            ),
          ),
        ],
      ),
    );
  }
}

class _VideoAuditPanel extends StatelessWidget {
  const _VideoAuditPanel();

  @override
  Widget build(BuildContext context) {
    final metrics = ResponsiveMetrics.of(context);
    return Container(
      constraints: BoxConstraints(minHeight: metrics.isCompact ? 96 : 86),
      padding: EdgeInsets.fromLTRB(
        metrics.isCompact ? 14 : 18,
        metrics.isCompact ? 14 : 16,
        metrics.isCompact ? 14 : 18,
        metrics.isCompact ? 14 : 16,
      ),
      decoration: BoxDecoration(
        color: green,
        borderRadius: BorderRadius.circular(17),
        boxShadow: const [
          BoxShadow(
            color: Color(0x22007A4D),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '12:38-12:47',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  '9 минут · запись сохранена',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Color(0xBFFFFFFF),
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: metrics.isCompact ? 74 : 82,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
            ),
            alignment: Alignment.center,
            child: const Text(
              'Проверено',
              style: TextStyle(
                color: Color(0x6600351F),
                fontSize: 10,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VideoAuditTimeline extends StatelessWidget {
  const _VideoAuditTimeline();

  @override
  Widget build(BuildContext context) {
    const rows = [
      ('12:38:02', 'Сессия начата', Icons.videocam_rounded, green),
      ('12:39:14', 'VIN распознан', Icons.directions_car_rounded, green),
      ('12:41:08', 'Фото бирки сохранено', Icons.camera_alt_rounded, green),
      (
        '12:44:40',
        'Нарушений не обнаружено',
        Icons.check_circle_rounded,
        green,
      ),
      ('12:47:03', 'Сессия завершена', Icons.lock_open_rounded, blue),
    ];
    return Padding(
      padding: const EdgeInsets.only(left: 18, right: 14),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++)
            SizedBox(
              height: i == rows.length - 1 ? 68 : 78,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Column(
                    children: [
                      CircleAvatar(radius: 8, backgroundColor: rows[i].$4),
                      if (i != rows.length - 1)
                        Container(width: 1, height: 54, color: line),
                    ],
                  ),
                  const SizedBox(width: 18),
                  SizedBox(
                    width: 70,
                    child: Text(
                      rows[i].$1,
                      style: const TextStyle(
                        color: muted,
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      rows[i].$2,
                      style: const TextStyle(
                        color: darkGreen,
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Icon(rows[i].$3, color: rows[i].$4, size: 18),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ManageInspectors extends StatelessWidget {
  const _ManageInspectors({required this.go});
  final void Function(int) go;

  @override
  Widget build(BuildContext context) {
    final rows = [
      'EcoGas Service',
      'Auto Service',
      'Kobe Agent',
      'Gas Control KZ',
      'Sky Auto Center',
    ];
    return _AppScreen(
      title: 'Инспекционные органы',
      subtitle: 'Управление и блокировки',
      activeNav: 3,
      child: Column(
        children: [
          const _SearchBarCard(hint: 'ИИН, название или регион'),
          _Pills(
            values: const ['Все', 'Активные', 'Заблокированные'],
            selected: 'Все',
          ),
          const SizedBox(height: 12),
          for (final row in rows)
            _ListTileCard(
              icon: Icons.business_rounded,
              title: row,
              subtitle: 'Алматы · 18 заявок',
              status: row == 'Gas Control KZ' ? 'Блок' : 'Активен',
              onTap: () => go(34),
            ),
          _PrimaryButton(
            text: 'Добавить инспекционный орган',
            onTap: () => _showInfoDialog(
              context,
              title: 'Добавление инспекционного органа',
              text: 'Создание организации выполняется через админку.',
            ),
          ),
        ],
      ),
    );
  }
}

class _BlockInspector extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Блокировка инспекционного органа',
      subtitle: 'Gas Control KZ',
      activeNav: 3,
      child: Column(
        children: [
          const _ListTileCard(
            icon: Icons.business_rounded,
            title: 'Gas Control KZ',
            subtitle: 'Алматы · активный профиль',
            status: 'Активен',
          ),
          const _Input(
            label: 'Причина блокировки',
            value: 'Нарушение технических требований',
          ),
          const _Input(
            label: 'Комментарий',
            value: 'Опишите детали блокировки',
          ),
          const _WarningCard(
            text:
                'После блокировки организация не сможет создавать свидетельства.',
          ),
          _DangerButton(
            text: 'Заблокировать доступ',
            onTap: () => _showInfoDialog(
              context,
              title: 'Блокировка доступа',
              text:
                  'Доступ инспекционного органа будет заблокирован после подтверждения администратором.',
            ),
          ),
        ],
      ),
    );
  }
}

class _Promotion extends StatelessWidget {
  const _Promotion({required this.promoted, required this.onChanged});
  final bool promoted;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Реклама и продвижение',
      subtitle: 'Установщики на карте',
      activeNav: 3,
      child: Column(
        children: [
          Row(
            children: const [
              Expanded(child: _StatCard('6', 'баннеров', green)),
              SizedBox(width: 10),
              Expanded(child: _StatCard('12', 'точек', warn)),
            ],
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            value: promoted,
            onChanged: onChanged,
            title: const Text('Платное продвижение', style: _bold),
            subtitle: const Text('Показывать выше на карте'),
            activeThumbColor: green,
          ),
          const _ListTileCard(
            icon: Icons.campaign_rounded,
            title: 'Баннер на главной',
            subtitle: 'активен до 30.09.2026',
            status: 'Активен',
          ),
          const _ListTileCard(
            icon: Icons.place_rounded,
            title: 'EcoGas Install · карта',
            subtitle: 'продвинутый показ',
            status: 'Продвижение',
          ),
        ],
      ),
    );
  }
}

class _GovHome extends StatelessWidget {
  const _GovHome({
    required this.go,
    required this.certificates,
    required this.onReload,
  });
  final void Function(int) go;
  final List<RegistryVehicle> certificates;
  final Future<void> Function({String q}) onReload;

  @override
  Widget build(BuildContext context) {
    final filesCount = certificates.fold<int>(
      0,
      (sum, item) => sum + item.documents.length,
    );
    return _AppScreen(
      title: 'Контрольный орган',
      subtitle: 'Доступ для просмотра',
      activeNav: 0,
      go: go,
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _StatCard(
                  certificates.length.toString(),
                  'опубликовано',
                  green,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: _StatCard(filesCount.toString(), 'файлов', warn)),
            ],
          ),
          const SizedBox(height: 12),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 1.65,
            children: [
              _QuickAction(Icons.search_rounded, 'Реестр', () => go(37)),
              _QuickAction(Icons.map_rounded, 'Карта', () => go(11)),
            ],
          ),
          const SizedBox(height: 12),
          _PrimaryButton(
            text: 'Обновить реестр',
            icon: Icons.refresh_rounded,
            onTap: () => onReload(),
          ),
        ],
      ),
    );
  }
}

class _GovRegistry extends StatelessWidget {
  const _GovRegistry({
    required this.go,
    required this.certificates,
    required this.plateNumber,
    required this.vinLast3,
    required this.dateFrom,
    required this.dateTo,
    required this.onPlateNumber,
    required this.onVinLast3,
    required this.onDateFrom,
    required this.onDateTo,
    required this.onSearch,
    required this.onClear,
    required this.onReload,
    required this.onOpen,
  });
  final void Function(int) go;
  final List<RegistryVehicle> certificates;
  final String plateNumber;
  final String vinLast3;
  final String dateFrom;
  final String dateTo;
  final ValueChanged<String> onPlateNumber;
  final ValueChanged<String> onVinLast3;
  final ValueChanged<String> onDateFrom;
  final ValueChanged<String> onDateTo;
  final Future<void> Function() onSearch;
  final Future<void> Function() onClear;
  final Future<void> Function({String q}) onReload;
  final ValueChanged<RegistryVehicle> onOpen;

  @override
  Widget build(BuildContext context) {
    return _Watermark(
      child: _AppScreen(
        title: 'Реестр свидетельств',
        subtitle: 'Государственный просмотр',
        activeNav: 1,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Поиск свидетельства',
                    style: TextStyle(
                      color: ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _Input(
                    label: 'Госномер',
                    hint: 'Например 123ABC02',
                    value: plateNumber,
                    inputFormatters: const [_PlateNumberFormatter()],
                    onChanged: onPlateNumber,
                  ),
                  _Input(
                    label: 'Последние 3 VIN',
                    hint: '123',
                    value: vinLast3,
                    inputFormatters: [
                      LengthLimitingTextInputFormatter(3),
                      const _UppercaseFormatter(),
                    ],
                    onChanged: onVinLast3,
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: _DateFilterInput(
                          label: 'Дата от',
                          value: dateFrom,
                          onChanged: onDateFrom,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _DateFilterInput(
                          label: 'Дата до',
                          value: dateTo,
                          onChanged: onDateTo,
                        ),
                      ),
                    ],
                  ),
                  _PrimaryButton(
                    text: 'Найти свидетельства',
                    icon: Icons.search_rounded,
                    onTap: onSearch,
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: onClear,
                    icon: const Icon(Icons.close_rounded),
                    label: const Text('Сбросить фильтры'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _PrimaryButton(
              text: 'Обновить опубликованные свидетельства',
              icon: Icons.refresh_rounded,
              onTap: () => onReload(),
            ),
            const SizedBox(height: 12),
            if (certificates.isEmpty)
              const _EmptyState(
                icon: Icons.description_rounded,
                title: 'Опубликованных свидетельств нет',
                subtitle: 'Нажмите обновить или проверьте публикацию инспекций',
              )
            else
              for (final item in certificates)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _ListTileCard(
                    icon: Icons.description_rounded,
                    title: item.certificateNumber.isEmpty
                        ? 'Свидетельство'
                        : item.certificateNumber,
                    subtitle: [
                      item.plateNumber,
                      item.vin.isEmpty ? '' : 'VIN ${item.vin}',
                      item.ownerName.isEmpty
                          ? 'владелец не указан'
                          : item.ownerName,
                      item.organizationName.isEmpty
                          ? ''
                          : 'ИО: ${item.organizationName}',
                      item.accreditationLabel,
                    ].where((value) => value.trim().isNotEmpty).join(' · '),
                    status: item.validUntil.isEmpty
                        ? 'Действует'
                        : 'до ${item.validUntil}',
                    onTap: () => onOpen(item),
                  ),
                ),
            const _WarningCard(
              text:
                  'Просмотр журналируется. Скачивание и печать документов отключены.',
            ),
          ],
        ),
      ),
    );
  }
}

class _UppercaseFormatter extends TextInputFormatter {
  const _UppercaseFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final normalized = newValue.text
        .replaceAll(RegExp(r'[^0-9a-zA-Zа-яА-Я]'), '')
        .toUpperCase();
    return TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );
  }
}

class _DateFilterInput extends StatelessWidget {
  const _DateFilterInput({
    required this.label,
    required this.value,
    required this.onChanged,
    this.firstDate,
    this.lastDate,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final DateTime? firstDate;
  final DateTime? lastDate;

  Future<void> _pick(BuildContext context) async {
    final initial = DateTime.tryParse(value) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstDate ?? DateTime(2020),
      lastDate: lastDate ?? DateTime(2035),
    );
    if (picked == null) return;
    onChanged(_formatDate(picked));
  }

  static String _formatDate(DateTime date) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)}';
  }

  @override
  Widget build(BuildContext context) {
    return _Input(
      label: label,
      hint: 'ГГГГ-ММ-ДД',
      value: value,
      suffix: 'Дата',
      readOnly: true,
      onTap: () => _pick(context),
    );
  }
}

class _Notifications extends StatelessWidget {
  const _Notifications({
    required this.go,
    required this.notifications,
    required this.onReload,
    required this.onOpen,
  });
  final void Function(int) go;
  final List<AppNotification> notifications;
  final Future<void> Function() onReload;
  final ValueChanged<AppNotification> onOpen;

  @override
  Widget build(BuildContext context) {
    return _AppScreen(
      title: 'Уведомления',
      subtitle: 'События реестра',
      activeNav: 3,
      go: go,
      child: Column(
        children: [
          _PrimaryButton(
            text: 'Обновить уведомления',
            icon: Icons.refresh_rounded,
            onTap: onReload,
          ),
          const SizedBox(height: 12),
          if (notifications.isEmpty)
            const _EmptyState(
              icon: Icons.notifications_none_rounded,
              title: 'Событий нет',
              subtitle: 'После реальных действий в системе они появятся здесь',
            )
          else
            for (final item in notifications)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _ListTileCard(
                  icon: item.entity == 'inspection'
                      ? Icons.assignment_rounded
                      : Icons.verified_rounded,
                  title: item.title.isEmpty ? 'Событие системы' : item.title,
                  subtitle: [
                    item.body,
                    item.createdAt.isEmpty ? '' : item.createdAt,
                  ].where((value) => value.trim().isNotEmpty).join(' · '),
                  status: item.read ? 'Прочитано' : 'Новое',
                  onTap: () => onOpen(item),
                ),
              ),
        ],
      ),
    );
  }
}

class _ProfileSecurity extends StatelessWidget {
  const _ProfileSecurity({
    required this.go,
    required this.onLogout,
    required this.onPassword,
    required this.onRecoveryRequests,
    required this.user,
    required this.roleLabel,
    required this.history,
    required this.inspectionOrganization,
    required this.inspections,
    required this.isInspectionManager,
    required this.selectedEmployee,
    required this.employeeActivityDateFrom,
    required this.employeeActivityDateTo,
    required this.onSelectEmployee,
    required this.onCloseEmployee,
    required this.onEmployeeDateFrom,
    required this.onEmployeeDateTo,
    required this.onReloadHistory,
    required this.language,
    required this.onLanguage,
  });
  final void Function(int) go;
  final VoidCallback onLogout;
  final VoidCallback onPassword;
  final VoidCallback onRecoveryRequests;
  final AppUser? user;
  final String roleLabel;
  final List<ViewHistoryItem> history;
  final OrganizationSummary? inspectionOrganization;
  final List<InspectionSummary> inspections;
  final bool isInspectionManager;
  final OrganizationMemberSummary? selectedEmployee;
  final String employeeActivityDateFrom;
  final String employeeActivityDateTo;
  final ValueChanged<OrganizationMemberSummary> onSelectEmployee;
  final VoidCallback onCloseEmployee;
  final ValueChanged<String> onEmployeeDateFrom;
  final ValueChanged<String> onEmployeeDateTo;
  final Future<void> Function() onReloadHistory;
  final String language;
  final ValueChanged<String> onLanguage;

  @override
  Widget build(BuildContext context) {
    final roles = user?.roles.join(', ') ?? 'сессия не восстановлена';
    final phone = user?.phone.trim().isEmpty ?? true
        ? 'Телефон не указан'
        : user!.phone;
    final employees =
        inspectionOrganization?.members
            .where((member) => !member.isManager)
            .toList() ??
        const <OrganizationMemberSummary>[];
    return _AppScreen(
      title: 'Профиль',
      subtitle: 'Данные пользователя',
      activeNav: 4,
      go: go,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Card(
            elevated: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Информация о пользователе', style: _section),
                const SizedBox(height: 14),
                _InfoLine(icon: Icons.phone_rounded, text: phone),
                _InfoLine(icon: Icons.badge_rounded, text: roleLabel),
                _InfoLine(icon: Icons.verified_user_rounded, text: roles),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: onPassword,
            icon: const Icon(Icons.password),
            label: const Text('Сменить пароль'),
          ),
          if (kIsWeb)
            TextButton.icon(
              onPressed: openWebInstall,
              icon: const Icon(Icons.install_mobile),
              label: const Text('Установить на главный экран'),
            ),
          if (isInspectionManager)
            TextButton.icon(
              onPressed: onRecoveryRequests,
              icon: const Icon(Icons.lock_reset),
              label: const Text('Заявки восстановления доступа'),
            ),
          if (isInspectionManager) ...[
            const SizedBox(height: 16),
            _Card(
              elevated: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Сотрудники ИО', style: _section),
                  const SizedBox(height: 12),
                  if (employees.isEmpty)
                    const Text(
                      'Сотрудники еще не добавлены',
                      style: TextStyle(
                        color: muted,
                        fontWeight: FontWeight.w700,
                      ),
                    )
                  else
                    for (final employee in employees)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _EmployeeActivityCard(
                          employee: employee,
                          inspections: inspections,
                          selected: selectedEmployee?.userId == employee.userId,
                          onTap: () => onSelectEmployee(employee),
                        ),
                      ),
                  if (selectedEmployee != null) ...[
                    const SizedBox(height: 6),
                    _EmployeeDetailPanel(
                      employee: selectedEmployee!,
                      inspections: inspections,
                      dateFrom: employeeActivityDateFrom,
                      dateTo: employeeActivityDateTo,
                      onDateFrom: onEmployeeDateFrom,
                      onDateTo: onEmployeeDateTo,
                      onClose: onCloseEmployee,
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              const Expanded(
                child: Text('История просмотров', style: _section),
              ),
              IconButton.filledTonal(
                onPressed: onReloadHistory,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (history.isEmpty)
            const _EmptyState(
              icon: Icons.history_rounded,
              title: 'История пустая',
              subtitle:
                  'Просмотренные свидетельства и организации появятся здесь',
            )
          else
            for (final item in history.take(30))
              _ListTileCard(
                icon: item.entity == 'organization'
                    ? Icons.apartment_rounded
                    : Icons.description_rounded,
                title: item.title.isEmpty
                    ? (item.entity == 'organization'
                          ? 'Инспекционный орган'
                          : 'Свидетельство')
                    : item.title,
                subtitle: [
                  item.entityId,
                  item.createdAt,
                ].where((value) => value.trim().isNotEmpty).join(' · '),
                status: item.entity == 'organization'
                    ? 'Организация'
                    : 'Свидетельство',
              ),
          const SizedBox(height: 16),
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Смена языка', style: _section),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _LanguageChoice(
                      label: 'Русский',
                      selected: language == 'Русский',
                      onTap: () => onLanguage('Русский'),
                    ),
                    _LanguageChoice(
                      label: 'Қазақша',
                      selected: language == 'Қазақша',
                      onTap: () => onLanguage('Қазақша'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          _PlainLogoutButton(text: 'Выйти из аккаунта', onTap: onLogout),
        ],
      ),
    );
  }
}

class _EmployeeActivityCard extends StatelessWidget {
  const _EmployeeActivityCard({
    required this.employee,
    required this.inspections,
    required this.selected,
    required this.onTap,
  });

  final OrganizationMemberSummary employee;
  final List<InspectionSummary> inspections;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final employeeInspections = inspections.where((inspection) {
      return inspection.createdByPhone == employee.phone ||
          inspection.submittedByPhone == employee.phone ||
          inspection.createdByName == employee.fullName ||
          inspection.submittedByName == employee.fullName;
    }).toList();
    final submitted = employeeInspections
        .where((inspection) => inspection.status == 'submitted')
        .length;
    final approved = employeeInspections
        .where((inspection) => inspection.status == 'approved')
        .length;
    final lastIssued = employeeInspections.isEmpty
        ? ''
        : employeeInspections
              .map(
                (inspection) => inspection.submittedAt.isEmpty
                    ? inspection.createdAt
                    : inspection.submittedAt,
              )
              .where((value) => value.trim().isNotEmpty)
              .fold<String>(
                '',
                (prev, value) => prev.compareTo(value) > 0 ? prev : value,
              );
    return _Card(
      onTap: onTap,
      color: selected ? softGreen : Colors.white,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CircleAvatar(
                radius: 18,
                backgroundColor: softGreen,
                child: Icon(Icons.person_rounded, color: green, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      employee.fullName.isEmpty
                          ? 'Сотрудник ИО'
                          : employee.fullName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: ink,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      employee.phone.isEmpty
                          ? 'Телефон не указан'
                          : employee.phone,
                      style: const TextStyle(
                        color: muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              _Chip('${employeeInspections.length} шт.'),
            ],
          ),
          const SizedBox(height: 10),
          _InfoLine(
            icon: Icons.login_rounded,
            text: employee.lastLoginAt.isEmpty
                ? 'В систему еще не входил'
                : 'Последний вход: ${_shortDateTime(employee.lastLoginAt)}',
          ),
          _InfoLine(
            icon: Icons.assignment_turned_in_rounded,
            text: 'На проверке: $submitted · в реестре: $approved',
          ),
          if (lastIssued.isNotEmpty)
            _InfoLine(
              icon: Icons.schedule_rounded,
              text: 'Последнее оформление: ${_shortDateTime(lastIssued)}',
            ),
        ],
      ),
    );
  }
}

class _EmployeeDetailPanel extends StatelessWidget {
  const _EmployeeDetailPanel({
    required this.employee,
    required this.inspections,
    required this.dateFrom,
    required this.dateTo,
    required this.onDateFrom,
    required this.onDateTo,
    required this.onClose,
  });

  final OrganizationMemberSummary employee;
  final List<InspectionSummary> inspections;
  final String dateFrom;
  final String dateTo;
  final ValueChanged<String> onDateFrom;
  final ValueChanged<String> onDateTo;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final related = _employeeInspections(employee, inspections)
        .where((item) => _employeeInspectionInRange(item, dateFrom, dateTo))
        .toList();
    final events = _employeeActivityEvents(employee, related, dateFrom, dateTo);
    final issued = related
        .where(
          (item) => item.status == 'approved' || item.approvedAt.isNotEmpty,
        )
        .length;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(cardRadius),
        border: Border.all(color: green.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Карточка сотрудника', style: _section),
              ),
              IconButton.filledTonal(
                onPressed: onClose,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _InfoLine(
            icon: Icons.person_rounded,
            text: employee.fullName.isEmpty
                ? 'ФИО не указано'
                : employee.fullName,
          ),
          _InfoLine(
            icon: Icons.phone_rounded,
            text: employee.phone.isEmpty ? 'Телефон не указан' : employee.phone,
          ),
          _InfoLine(
            icon: Icons.login_rounded,
            text: employee.lastLoginAt.isEmpty
                ? 'В систему еще не входил'
                : 'Последний вход: ${_shortDateTime(employee.lastLoginAt)}',
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _DateFilterInput(
                  label: 'Дата от',
                  value: dateFrom,
                  onChanged: onDateFrom,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DateFilterInput(
                  label: 'Дата до',
                  value: dateTo,
                  onChanged: onDateTo,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text('Журнал действий (${events.length})', style: _section),
          const SizedBox(height: 8),
          if (events.isEmpty)
            const Text(
              'За выбранный период действий нет',
              style: TextStyle(color: muted, fontWeight: FontWeight.w700),
            )
          else
            for (final event in events.take(20))
              _InfoLine(icon: event.icon, text: event.text),
          const SizedBox(height: 12),
          Text(
            'Свидетельства: выбрано ${related.length}, выдано $issued',
            style: _section,
          ),
          const SizedBox(height: 8),
          if (related.isEmpty)
            const Text(
              'Свидетельств по сотруднику нет',
              style: TextStyle(color: muted, fontWeight: FontWeight.w700),
            )
          else
            for (final item in related.take(20))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _ListTileCard(
                  icon: Icons.description_rounded,
                  title: item.certificateNumber.isEmpty
                      ? 'Свидетельство без номера'
                      : 'Свидетельство ${item.certificateNumber}',
                  subtitle: [
                    item.vehiclePlate,
                    item.vehicleVin,
                    item.ownerName,
                    _shortDateTime(
                      item.submittedAt.isEmpty
                          ? item.createdAt
                          : item.submittedAt,
                    ),
                  ].where((value) => value.trim().isNotEmpty).join(' · '),
                  status: _inspectionStatusLabel(item.status),
                ),
              ),
        ],
      ),
    );
  }
}

class _EmployeeActivityEvent {
  const _EmployeeActivityEvent(this.date, this.icon, this.text);
  final DateTime date;
  final IconData icon;
  final String text;
}

List<InspectionSummary> _employeeInspections(
  OrganizationMemberSummary employee,
  List<InspectionSummary> inspections,
) {
  return inspections.where((inspection) {
    return _sameEmployee(
          employee,
          inspection.createdByPhone,
          inspection.createdByName,
        ) ||
        _sameEmployee(
          employee,
          inspection.submittedByPhone,
          inspection.submittedByName,
        ) ||
        _sameEmployee(
          employee,
          inspection.approvedByPhone,
          inspection.approvedByName,
        );
  }).toList();
}

bool _sameEmployee(
  OrganizationMemberSummary employee,
  String phone,
  String name,
) {
  final employeePhone = employee.phone.trim();
  final employeeName = employee.fullName.trim();
  return (employeePhone.isNotEmpty && phone.trim() == employeePhone) ||
      (employeeName.isNotEmpty && name.trim() == employeeName);
}

bool _employeeInspectionInRange(
  InspectionSummary item,
  String dateFrom,
  String dateTo,
) {
  return [
    item.createdAt,
    item.submittedAt,
    item.approvedAt,
  ].any((value) => _dateInRange(value, dateFrom, dateTo));
}

List<_EmployeeActivityEvent> _employeeActivityEvents(
  OrganizationMemberSummary employee,
  List<InspectionSummary> inspections,
  String dateFrom,
  String dateTo,
) {
  final events = <_EmployeeActivityEvent>[];
  void add(String date, IconData icon, String text) {
    final parsed = _parseDateAny(date);
    if (parsed != null && _dateInRange(date, dateFrom, dateTo)) {
      events.add(_EmployeeActivityEvent(parsed, icon, text));
    }
  }

  add(
    employee.lastLoginAt,
    Icons.login_rounded,
    'Вход в систему: ${_shortDateTime(employee.lastLoginAt)}',
  );
  for (final item in inspections) {
    final title = item.certificateNumber.isEmpty
        ? item.vehiclePlate
        : item.certificateNumber;
    if (_sameEmployee(employee, item.createdByPhone, item.createdByName)) {
      add(item.createdAt, Icons.add_circle_rounded, 'Создал инспекцию: $title');
    }
    if (_sameEmployee(employee, item.submittedByPhone, item.submittedByName)) {
      add(item.submittedAt, Icons.send_rounded, 'Отправил на проверку: $title');
    }
    if (_sameEmployee(employee, item.approvedByPhone, item.approvedByName)) {
      add(
        item.approvedAt,
        Icons.verified_rounded,
        'Подтвердил в реестр: $title',
      );
    }
  }
  events.sort((a, b) => b.date.compareTo(a.date));
  return events;
}

bool _dateInRange(String value, String from, String to) {
  final date = _parseDateAny(value);
  if (date == null) return from.trim().isEmpty && to.trim().isEmpty;
  final fromDate = _parseDateAny(from);
  final toDate = _parseDateAny(to);
  if (fromDate != null) {
    final start = DateTime(fromDate.year, fromDate.month, fromDate.day);
    if (date.isBefore(start)) return false;
  }
  if (toDate != null) {
    final end = DateTime(toDate.year, toDate.month, toDate.day, 23, 59, 59);
    if (date.isAfter(end)) return false;
  }
  return true;
}

DateTime? _parseDateAny(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  return DateTime.tryParse(trimmed);
}

class _LanguageChoice extends StatelessWidget {
  const _LanguageChoice({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: softGreen,
      backgroundColor: Colors.white,
      side: BorderSide(color: selected ? green : line),
      labelStyle: TextStyle(
        color: selected ? green : ink,
        fontWeight: FontWeight.w900,
      ),
    );
  }
}

class _PlainLogoutButton extends StatelessWidget {
  const _PlainLogoutButton({required this.text, required this.onTap});
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: ink,
          side: const BorderSide(color: line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w900)),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.child,
    this.color = Colors.white,
    this.elevated = false,
    this.onTap,
    this.padding = const EdgeInsets.all(14),
  });
  final Widget child;
  final Color color;
  final bool elevated;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(cardRadius),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(cardRadius),
          child: Container(
            width: double.infinity,
            padding: padding,
            decoration: BoxDecoration(
              border: Border.all(
                color: color == Colors.white ? line : Colors.transparent,
              ),
              borderRadius: BorderRadius.circular(cardRadius),
              boxShadow: elevated
                  ? const [
                      BoxShadow(
                        color: Color(0x1A00351F),
                        blurRadius: 22,
                        offset: Offset(0, 10),
                      ),
                    ]
                  : null,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _ListTileCard extends StatelessWidget {
  const _ListTileCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.status,
    this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final String? status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return _Card(
      onTap: onTap,
      elevated: true,
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: softGreen,
            child: Icon(icon, color: green, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _bold,
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _muted,
                ),
              ],
            ),
          ),
          if (status != null) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Align(
                alignment: Alignment.centerRight,
                child: _Chip(status!),
              ),
            ),
          ],
          if (status == null)
            const Icon(Icons.chevron_right_rounded, color: muted),
        ],
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String badge;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final metrics = ResponsiveMetrics.of(context);
    return _Card(
      onTap: onTap,
      elevated: true,
      padding: EdgeInsets.fromLTRB(
        metrics.isCompact ? 12 : 16,
        metrics.isCompact ? 12 : 14,
        metrics.isCompact ? 12 : 16,
        metrics.isCompact ? 12 : 14,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: metrics.isCompact ? 92 : 84),
        child: Row(
          children: [
            Container(
              width: metrics.isCompact ? 48 : 54,
              height: metrics.isCompact ? 48 : 54,
              decoration: BoxDecoration(
                color: selected ? const Color(0xFFDDF3E9) : softGreen,
                shape: BoxShape.circle,
                border: Border.all(color: line),
              ),
              child: Icon(icon, color: green, size: 28),
            ),
            SizedBox(width: metrics.isCompact ? 10 : 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: metrics.isCompact ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: green,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: _muted,
                    ),
                  ],
                  const SizedBox(height: 6),
                  Align(alignment: Alignment.centerLeft, child: _Chip(badge)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: darkGreen, size: 34),
          ],
        ),
      ),
    );
  }
}

class _Input extends StatefulWidget {
  const _Input({
    required this.label,
    required this.value,
    this.hint,
    this.suffix,
    this.keyboardType,
    this.inputFormatters,
    this.readOnly = false,
    this.obscureText = false,
    this.onTap,
    this.onChanged,
  });

  final String label;
  final String value;
  final String? hint;
  final String? suffix;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final bool readOnly;
  final bool obscureText;
  final VoidCallback? onTap;
  final ValueChanged<String>? onChanged;

  @override
  State<_Input> createState() => _InputState();
}

class _InputState extends State<_Input> {
  late final TextEditingController _controller;
  final _focus = FocusNode();
  bool _inInspection = false;
  VoidCallback? _onCompleted;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
    _focus.addListener(() {
      if (!_focus.hasFocus) _onCompleted?.call();
    });
  }

  @override
  void didUpdateWidget(covariant _Input oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Rebuilds caused by location, autosave or another field do not change
    // this field's model. Do not overwrite typing/IME input during that frame.
    if (widget.value != _controller.text &&
        (!_inInspection || widget.value != oldWidget.value)) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _onCompleted = null;
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _onCompleted = InspectionInputScope.completionOf(context);
    _inInspection = InspectionInputScope.enabledOf(context);
    final inspectionText =
        _inInspection &&
        !widget.obscureText &&
        ![
          TextInputType.number,
          TextInputType.phone,
          TextInputType.datetime,
          TextInputType.emailAddress,
          TextInputType.url,
          TextInputType.visiblePassword,
        ].contains(widget.keyboardType);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: _controller,
        focusNode: _focus,
        onFieldSubmitted: (_) => _onCompleted?.call(),
        autofillHints: const [],
        enableSuggestions: false,
        readOnly: widget.readOnly,
        obscureText: widget.obscureText,
        onTap: widget.onTap,
        keyboardType: widget.keyboardType,
        hintLocales: inspectionText
            ? [
                Localizations.localeOf(context).languageCode == 'kk'
                    ? const Locale('kk', 'KZ')
                    : const Locale('ru', 'RU'),
              ]
            : null,
        textCapitalization: inspectionText
            ? TextCapitalization.characters
            : TextCapitalization.none,
        inputFormatters: [
          ...?widget.inputFormatters,
          if (inspectionText) const InspectionUppercaseFormatter(),
        ],
        onChanged: widget.onChanged,
        style: const TextStyle(color: ink, fontWeight: FontWeight.w800),
        decoration: InputDecoration(
          labelText: tr(context, widget.label).toUpperCase(),
          hintText: widget.hint == null
              ? null
              : tr(context, widget.hint!).toUpperCase(),
          suffixText: widget.suffix,
          prefixIcon: const Icon(Icons.lock_outline_rounded, size: 18),
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: line),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: line),
          ),
        ),
      ),
    );
  }
}

class _EquipmentPicker extends StatefulWidget {
  const _EquipmentPicker({
    required this.label,
    required this.value,
    required this.options,
    required this.otherHint,
    required this.onChanged,
  });

  final String label;
  final String value;
  final List<String> options;
  final String otherHint;
  final ValueChanged<String> onChanged;

  @override
  State<_EquipmentPicker> createState() => _EquipmentPickerState();
}

class _EquipmentPickerState extends State<_EquipmentPicker> {
  bool _otherMode = false;

  @override
  Widget build(BuildContext context) {
    final cleanOptions =
        widget.options
            .map((item) => item.trim())
            .where((item) => item.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    if (cleanOptions.isEmpty) {
      return _Input(
        label: widget.label,
        value: widget.value,
        hint: widget.otherHint,
        onChanged: widget.onChanged,
      );
    }
    final isKnown =
        widget.value.trim().isNotEmpty && cleanOptions.contains(widget.value);
    final dropdownValue = _otherMode
        ? 'Иное'
        : widget.value.trim().isEmpty
        ? ''
        : isKnown
        ? widget.value
        : 'Иное';
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: DropdownButtonFormField<String>(
            initialValue: dropdownValue,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: tr(context, widget.label).toUpperCase(),
              prefixIcon: const Icon(Icons.tune_rounded, size: 18),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: line),
              ),
            ),
            items: [
              const DropdownMenuItem(
                value: '',
                child: Text('Выберите из списка'),
              ),
              for (final option in cleanOptions)
                DropdownMenuItem(value: option, child: Text(option)),
              const DropdownMenuItem(value: 'Иное', child: Text('Иное')),
            ],
            onChanged: (next) {
              setState(() => _otherMode = next == 'Иное');
              widget.onChanged(next == 'Иное' ? '' : next ?? '');
            },
          ),
        ),
        if (dropdownValue == 'Иное')
          _Input(
            label: '${widget.label} - иное',
            value: widget.value,
            hint: widget.otherHint,
            onChanged: widget.onChanged,
          ),
      ],
    );
  }
}

class _SearchBarCard extends StatelessWidget {
  const _SearchBarCard({required this.hint});
  final String hint;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 70,
      child: TextField(
        style: const TextStyle(fontWeight: FontWeight.w800),
        decoration: InputDecoration(
          prefixIcon: const Padding(
            padding: EdgeInsets.only(left: 12, right: 8),
            child: Icon(Icons.search_rounded, color: green, size: 28),
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 56),
          hintText: tr(context, hint),
          hintStyle: const TextStyle(
            color: muted,
            fontSize: 13,
            fontWeight: FontWeight.w800,
          ),
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 22,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: const BorderSide(color: line),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: const BorderSide(color: line),
          ),
        ),
      ),
    );
  }
}

class _AdBanner extends StatefulWidget {
  const _AdBanner({required this.banners});

  final List<AppBanner> banners;

  @override
  State<_AdBanner> createState() => _AdBannerState();
}

class _AdBannerState extends State<_AdBanner> {
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant _AdBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.banners.length != widget.banners.length) {
      _index = 0;
      _syncTimer();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _syncTimer() {
    _timer?.cancel();
    if (widget.banners.length < 2) return;
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || widget.banners.isEmpty) return;
      setState(() => _index = (_index + 1) % widget.banners.length);
    });
  }

  Future<void> _openLink(String linkUrl) async {
    if (linkUrl.trim().isEmpty) return;
    final uri = Uri.tryParse(linkUrl.trim());
    if (uri == null || !uri.hasScheme) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final metrics = ResponsiveMetrics.of(context);
    final banner = widget.banners.isEmpty
        ? null
        : widget.banners[_index % widget.banners.length];
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: banner == null ? null : () => _openLink(banner.linkUrl),
      child: Container(
        width: double.infinity,
        constraints: BoxConstraints(minHeight: metrics.isCompact ? 124 : 116),
        padding: EdgeInsets.fromLTRB(
          metrics.isCompact ? 16 : 20,
          metrics.isCompact ? 14 : 18,
          metrics.isCompact ? 16 : 22,
          metrics.isCompact ? 14 : 18,
        ),
        decoration: BoxDecoration(
          color: green,
          borderRadius: BorderRadius.circular(22),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33007A4D),
              blurRadius: 22,
              offset: Offset(0, 12),
            ),
          ],
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'ПЛАТНОЕ РАЗМЕЩЕНИЕ',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  SizedBox(height: 10),
                  Text(
                    banner?.title.isNotEmpty == true
                        ? banner!.title
                        : 'Премиальный рекламный баннер',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(
                    banner?.linkUrl.isNotEmpty == true
                        ? 'Нажмите, чтобы открыть'
                        : 'Любая разрешенная тематика · по договору',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              width: metrics.isCompact ? 64 : 84,
              height: metrics.isCompact ? 58 : 70,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
              ),
              clipBehavior: Clip.antiAlias,
              child: banner == null
                  ? const Icon(
                      Icons.image_outlined,
                      color: Color(0xFF9ADDBD),
                      size: 32,
                    )
                  : Image.network(
                      _absoluteFileUrl(banner.imageUrl),
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) => const Icon(
                        Icons.image_outlined,
                        color: Color(0xFF9ADDBD),
                        size: 32,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GreenHero extends StatelessWidget {
  const _GreenHero({
    required this.title,
    required this.subtitle,
    required this.button,
    required this.onTap,
  });
  final String title;
  final String subtitle;
  final String button;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 116),
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
      decoration: BoxDecoration(
        color: green,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33007A4D),
            blurRadius: 22,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          if (onTap != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: FilledButton.tonal(
                onPressed: onTap,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    button,
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GreenPanel extends StatelessWidget {
  const _GreenPanel({
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 108,
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
      decoration: BoxDecoration(
        color: const Color(0xFF006D45),
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(
            color: Color(0x28007A4D),
            blurRadius: 18,
            offset: Offset(0, 9),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 14), trailing!],
        ],
      ),
    );
  }
}

class _WhiteMiniPill extends StatelessWidget {
  const _WhiteMiniPill(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: green,
          fontSize: 11,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction(this.icon, this.text, this.onTap);
  final IconData icon;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _Card(
      onTap: onTap,
      elevated: true,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: softGreen,
              shape: BoxShape.circle,
              border: Border.all(color: line),
            ),
            child: Icon(icon, color: green, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: green,
                fontSize: 13,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoBox extends StatelessWidget {
  const _InfoBox({required this.title, required this.text});
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => _Card(
    elevated: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: _bold),
        const SizedBox(height: 8),
        Text(text, style: _muted),
      ],
    ),
  );
}

class _SecurityPanel extends StatelessWidget {
  const _SecurityPanel();

  @override
  Widget build(BuildContext context) => const _InfoBox(
    title: 'Корпоративное подтверждение',
    text: 'Вход по личному паролю и активному статусу организации.',
  );
}

class _WarningCard extends StatelessWidget {
  const _WarningCard({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => _Card(
    color: const Color(0xFFFFF8E8),
    child: Row(
      children: [
        const Icon(Icons.warning_amber_rounded, color: warn),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: Color(0xFF8A5A00),
              fontWeight: FontWeight.w800,
              fontSize: 12,
            ),
          ),
        ),
      ],
    ),
  );
}

class _Chip extends StatelessWidget {
  const _Chip(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final c =
        text.contains('Блок') ||
            text.contains('Ошибка') ||
            text.contains('Риск')
        ? danger
        : text.contains('Провер') ||
              text.contains('Архив') ||
              text.contains('Огран') ||
              text.contains('Черн')
        ? warn
        : green;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: c, fontSize: 10, fontWeight: FontWeight.w900),
      ),
    );
  }
}

class _Pills extends StatelessWidget {
  const _Pills({required this.values, required this.selected, this.onSelected});
  final List<String> values;
  final String selected;
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemBuilder: (context, i) {
          final active = values[i] == selected;
          final chip = Chip(
            label: Text(
              values[i],
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            backgroundColor: active ? green : Colors.white,
            labelStyle: TextStyle(
              color: active ? Colors.white : muted,
              fontWeight: FontWeight.w900,
              fontSize: 12,
            ),
            side: const BorderSide(color: line),
          );
          if (onSelected == null) return chip;
          return InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => onSelected!(values[i]),
            child: chip,
          );
        },
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemCount: values.length,
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({required this.text, required this.onTap, this.icon});
  final String text;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final isLong = text.length > 34;
    return SizedBox(
      width: double.infinity,
      height: isLong ? 64 : 52,
      child: FilledButton.icon(
        onPressed: onTap,
        icon: Icon(icon ?? Icons.check_circle_rounded),
        label: Text(
          text,
          maxLines: isLong ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: FontWeight.w900,
            fontSize: isLong ? 12 : 14,
            height: 1.15,
          ),
        ),
        style: FilledButton.styleFrom(
          backgroundColor: green,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    );
  }
}

class _DangerButton extends StatelessWidget {
  const _DangerButton({required this.text, required this.onTap});
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    height: 52,
    child: FilledButton(
      onPressed: onTap,
      style: FilledButton.styleFrom(backgroundColor: danger),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w900)),
      ),
    ),
  );
}

class _DualButtons extends StatelessWidget {
  const _DualButtons({
    required this.left,
    required this.right,
    this.onLeft,
    this.onRight,
  });
  final String left;
  final String right;
  final VoidCallback? onLeft;
  final VoidCallback? onRight;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: OutlinedButton(
          onPressed:
              onLeft ??
              () => _showInfoDialog(
                context,
                title: left,
                text: 'Действие открыто для просмотра.',
              ),
          child: FittedBox(fit: BoxFit.scaleDown, child: Text(left)),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: FilledButton(
          onPressed:
              onRight ??
              () => _showInfoDialog(
                context,
                title: right,
                text: 'Действие открыто для просмотра.',
              ),
          style: FilledButton.styleFrom(backgroundColor: green),
          child: FittedBox(fit: BoxFit.scaleDown, child: Text(right)),
        ),
      ),
    ],
  );
}

class _LogoBig extends StatelessWidget {
  const _LogoBig();
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(28),
    child: Image.asset(
      'assets/branding/ersi-gbo.png',
      width: 146,
      height: 146,
      fit: BoxFit.contain,
      semanticLabel: 'ЕРСИ ГБО',
    ),
  );
}

class _MiniLogo extends StatelessWidget {
  const _MiniLogo({this.size = 42});
  final double size;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size / 5),
    child: Image.asset(
      'assets/branding/ersi-gbo.png',
      width: size,
      height: size,
      fit: BoxFit.contain,
      semanticLabel: 'ЕРСИ ГБО',
    ),
  );
}

class _Circle extends StatelessWidget {
  const _Circle(this.size, this.color);
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

class _SplashLawCard extends StatelessWidget {
  const _SplashLawCard({
    required this.title,
    required this.excerpt,
    required this.body,
  });

  final String title;
  final String excerpt;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => _showLawExtract(context, title: title, text: body),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.open_in_new_rounded,
                    color: Colors.white70,
                    size: 18,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                excerpt,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  height: 1.35,
                  fontWeight: FontWeight.w700,
                ),
              ),
              SizedBox(height: 8),
              Text(
                'Для автомобилей с ГБО контролируются герметичность системы, '
                'маркировка баллонов и наличие периодического освидетельствования '
                'в аккредитованных организациях. Нажмите, чтобы открыть полную выписку.',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 11,
                  height: 1.35,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HintPill extends StatelessWidget {
  const _HintPill({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: softGreen,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: green,
          fontSize: 12,
          fontWeight: FontWeight.w900,
        ),
      ),
    ),
  );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });
  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => _Card(
    elevated: true,
    child: Column(
      children: [
        Icon(icon, color: green, size: 44),
        const SizedBox(height: 10),
        Text(title, style: _bold),
        Text(subtitle, style: _muted),
      ],
    ),
  );
}

class _PhotoBox extends StatelessWidget {
  const _PhotoBox({
    required this.caption,
    required this.onTap,
    this.tall = false,
    this.imageBytes,
  });
  final String caption;
  final VoidCallback? onTap;
  final bool tall;
  final List<int>? imageBytes;

  @override
  Widget build(BuildContext context) {
    final original = imageBytes;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: imageBytes == null ? (tall ? 400 : 300) : null,
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: softGreen,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: line),
        ),
        child: imageBytes == null
            ? Column(
                mainAxisAlignment: tall
                    ? MainAxisAlignment.end
                    : MainAxisAlignment.center,
                children: [
                  CircleAvatar(
                    radius: tall ? 34 : 20,
                    backgroundColor: Colors.white,
                    child: Icon(
                      Icons.camera_alt_rounded,
                      color: green,
                      size: tall ? 30 : 24,
                    ),
                  ),
                  SizedBox(height: tall ? 128 : 16),
                  Text(caption, style: _bold),
                  Text(
                    tall
                        ? 'Текст должен быть резким и полностью видимым'
                        : 'Нажмите для открытия камеры',
                    style: _muted,
                  ),
                  if (tall) const SizedBox(height: 32),
                ],
              )
            : SafePhotoPreview(
                bytes: original!,
                builder: (preview) => DocumentImageFrame(
                  image: preview,
                  evictOnDispose: true,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image(
                          image: preview,
                          fit: BoxFit.contain,
                          gaplessPlayback: true,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class _ProgressDots extends StatelessWidget {
  const _ProgressDots({required this.step});
  final int step;

  @override
  Widget build(BuildContext context) => Row(
    children: List.generate(
      8,
      (i) => Expanded(
        child: Container(
          height: 5,
          margin: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
            color: i < step ? green : line,
            borderRadius: BorderRadius.circular(5),
          ),
        ),
      ),
    ),
  );
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow(this.title, this.value);
  final String title;
  final bool value;

  @override
  Widget build(BuildContext context) => _Card(
    child: Row(
      children: [
        Expanded(child: Text(title, style: _bold)),
        Switch(value: value, onChanged: (_) {}, activeThumbColor: green),
      ],
    ),
  );
}

class _StatCard extends StatelessWidget {
  const _StatCard(this.value, this.label, this.color);
  final String value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => _Card(
    elevated: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 24,
            fontWeight: FontWeight.w900,
          ),
        ),
        Text(label, style: _muted),
      ],
    ),
  );
}

class _MapOrganization {
  const _MapOrganization({
    required this.id,
    required this.name,
    required this.region,
    required this.address,
    required this.bin,
    required this.status,
    required this.phone,
    required this.point,
    this.accreditationLabel = '',
    required this.isInspection,
  });

  final String id;
  final String name;
  final String region;
  final String address;
  final String bin;
  final String status;
  final String phone;
  final LatLng point;
  final String accreditationLabel;
  final bool isInspection;
}

List<_MapOrganization> _mapOrganizations(List<OrganizationSummary> items) {
  return [
    for (var index = 0; index < items.length; index++)
      if (items[index].lat != null ||
          items[index].lng != null ||
          items[index].type == 'inspection_org')
        _MapOrganization(
          id: items[index].id,
          name: items[index].name.isEmpty
              ? 'Организация ${index + 1}'
              : items[index].name,
          region: items[index].region,
          address: items[index].address,
          bin: items[index].bin,
          accreditationLabel: items[index].accreditationLabel,
          status: items[index].status,
          phone: items[index].phone,
          point: LatLng(
            items[index].lat ?? (43.237156 + index * 0.004),
            items[index].lng ?? (76.945618 + index * 0.004),
          ),
          isInspection:
              items[index].type == 'inspection_org' ||
              items[index].name.toLowerCase().contains('инсп'),
        ),
  ];
}

class _OsmOrganizationsMap extends StatefulWidget {
  const _OsmOrganizationsMap({
    required this.organizations,
    this.certificates = const [],
    this.onOpenCertificate,
    this.onOpenOrganization,
    this.height,
  });

  final List<_MapOrganization> organizations;
  final List<RegistryVehicle> certificates;
  final ValueChanged<RegistryVehicle>? onOpenCertificate;
  final Future<void> Function(String id, String title)? onOpenOrganization;
  final double? height;

  @override
  State<_OsmOrganizationsMap> createState() => _OsmOrganizationsMapState();
}

class _OsmOrganizationsMapState extends State<_OsmOrganizationsMap> {
  final MapController _mapController = MapController();
  LatLng? userPoint;
  double zoom = 13;

  @override
  void initState() {
    super.initState();
    _loadUserLocation();
  }

  Future<void> _loadUserLocation() async {
    try {
      if (kIsWeb) {
        final position = await requestBrowserPosition();
        if (!mounted || position == null) return;
        final point = LatLng(position.latitude, position.longitude);
        setState(() {
          userPoint = point;
        });
        _mapController.move(point, 14);
        return;
      }
      if (!kIsWeb) {
        final enabled = await Geolocator.isLocationServiceEnabled();
        if (!enabled) return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      );
      if (!mounted) return;
      final point = LatLng(position.latitude, position.longitude);
      setState(() {
        userPoint = point;
      });
      _mapController.move(point, 14);
    } catch (_) {
      // Location is optional: if browser/device denies it, map falls back to organizations.
    }
  }

  void _showOrganization(_MapOrganization item) {
    if (item.isInspection && widget.onOpenOrganization != null) {
      unawaited(widget.onOpenOrganization!(item.id, item.name));
    }
    final issuedCertificates = widget.certificates
        .where(
          (certificate) =>
              (item.bin.isNotEmpty &&
                  certificate.organizationBin == item.bin) ||
              (item.name.isNotEmpty &&
                  certificate.organizationName == item.name),
        )
        .toList();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        final phone = item.phone.trim();
        return SafeArea(
          child: FractionallySizedBox(
            heightFactor: 0.86,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: item.isInspection
                            ? softGreen
                            : const Color(0xFFE8F3FA),
                        child: Icon(
                          item.isInspection
                              ? Icons.verified_rounded
                              : Icons.business_rounded,
                          color: item.isInspection ? green : blue,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: ink,
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            Text(
                              item.isInspection
                                  ? 'Инспекционный орган'
                                  : 'Установщик',
                              style: const TextStyle(
                                color: muted,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  if (item.isInspection)
                    _InfoLine(
                      icon: Icons.verified_rounded,
                      text: item.accreditationLabel,
                    ),
                  if (item.bin.isNotEmpty)
                    _InfoLine(
                      icon: Icons.badge_rounded,
                      text: 'БИН ${item.bin}',
                    ),
                  if (item.region.isNotEmpty)
                    _InfoLine(icon: Icons.map_rounded, text: item.region),
                  if (item.address.isNotEmpty)
                    _InfoLine(icon: Icons.place_rounded, text: item.address),
                  if (phone.isNotEmpty)
                    _InfoLine(icon: Icons.phone_rounded, text: phone),
                  const SizedBox(height: 18),
                  if (item.isInspection)
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Выданные свидетельства: ${issuedCertificates.length}',
                              style: _bold,
                            ),
                            const SizedBox(height: 10),
                            if (issuedCertificates.isEmpty)
                              const Text(
                                'По этому инспекционному органу опубликованных свидетельств нет.',
                                style: TextStyle(
                                  color: muted,
                                  fontWeight: FontWeight.w700,
                                ),
                              )
                            else
                              for (final certificate in issuedCertificates)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: _ListTileCard(
                                    icon: Icons.description_rounded,
                                    title: certificate.certificateNumber.isEmpty
                                        ? 'Свидетельство'
                                        : certificate.certificateNumber,
                                    subtitle:
                                        [
                                              certificate.plateNumber,
                                              certificate.ownerName,
                                            ]
                                            .where(
                                              (value) =>
                                                  value.trim().isNotEmpty,
                                            )
                                            .join(' · '),
                                    status: certificate.validUntil.isEmpty
                                        ? 'Активно'
                                        : 'до ${certificate.validUntil}',
                                    onTap: widget.onOpenCertificate == null
                                        ? null
                                        : () {
                                            Navigator.of(context).pop();
                                            widget.onOpenCertificate!(
                                              certificate,
                                            );
                                          },
                                  ),
                                ),
                            const SizedBox(height: 10),
                          ],
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  _PrimaryButton(
                    text: phone.isEmpty ? 'Телефон не указан' : 'Позвонить',
                    icon: Icons.call_rounded,
                    onTap: phone.isEmpty
                        ? null
                        : () => launchUrl(Uri(scheme: 'tel', path: phone)),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final organizations = widget.organizations;
    final inspectionCertificates = widget.certificates
        .where(
          (item) => item.inspectionLat != null && item.inspectionLng != null,
        )
        .toList();
    final center =
        userPoint ??
        (inspectionCertificates.isNotEmpty
            ? LatLng(
                inspectionCertificates.first.inspectionLat!,
                inspectionCertificates.first.inspectionLng!,
              )
            : organizations.isEmpty
            ? const LatLng(43.238949, 76.889709)
            : organizations.first.point);
    final isFullScreen = widget.height == null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(isFullScreen ? 0 : 22),
      child: LayoutBuilder(
        builder: (context, constraints) => Container(
          height: widget.height ?? constraints.maxHeight,
          width: double.infinity,
          decoration: BoxDecoration(
            color: const Color(0xFFE5F1EC),
            borderRadius: BorderRadius.circular(isFullScreen ? 0 : 22),
            border: isFullScreen ? null : Border.all(color: line),
          ),
          child: Stack(
            children: [
              FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  initialCenter: center,
                  initialZoom: userPoint != null
                      ? 13
                      : organizations.length > 2
                      ? 10.5
                      : 12.2,
                  interactionOptions: const InteractionOptions(
                    flags: InteractiveFlag.all,
                  ),
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'kz.ersi.gbo',
                  ),
                  MarkerLayer(
                    markers: [
                      if (userPoint != null)
                        Marker(
                          point: userPoint!,
                          width: 46,
                          height: 46,
                          child: const CircleAvatar(
                            backgroundColor: Color(0xFF007A4D),
                            child: Icon(
                              Icons.my_location_rounded,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      for (final item in organizations)
                        Marker(
                          point: item.point,
                          width: 48,
                          height: 58,
                          child: GestureDetector(
                            onTap: () => _showOrganization(item),
                            child: Icon(
                              Icons.location_on_rounded,
                              color: item.isInspection ? green : blue,
                              size: 44,
                              shadows: const [
                                Shadow(
                                  color: Color(0x55000000),
                                  blurRadius: 8,
                                  offset: Offset(0, 3),
                                ),
                              ],
                            ),
                          ),
                        ),
                      for (final certificate in inspectionCertificates)
                        Marker(
                          point: LatLng(
                            certificate.inspectionLat!,
                            certificate.inspectionLng!,
                          ),
                          width: 52,
                          height: 62,
                          child: GestureDetector(
                            onTap: widget.onOpenCertificate == null
                                ? null
                                : () => widget.onOpenCertificate!(certificate),
                            child: const Icon(
                              Icons.assignment_turned_in_rounded,
                              color: warn,
                              size: 42,
                              shadows: [
                                Shadow(
                                  color: Color(0x55000000),
                                  blurRadius: 8,
                                  offset: Offset(0, 3),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              Positioned(
                left: 12,
                top: isFullScreen ? 104 : 12,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: const [
                      BoxShadow(color: Color(0x18003C2B), blurRadius: 10),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.location_on_rounded,
                          color: green,
                          size: 18,
                        ),
                        const SizedBox(width: 4),
                        const Text('ИО', style: TextStyle(fontSize: 11)),
                        const SizedBox(width: 10),
                        const Icon(
                          Icons.assignment_turned_in_rounded,
                          color: warn,
                          size: 18,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Инспекции ${inspectionCertificates.length}',
                          style: const TextStyle(fontSize: 11),
                        ),
                        const SizedBox(width: 10),
                        const Icon(
                          Icons.location_on_rounded,
                          color: blue,
                          size: 18,
                        ),
                        const SizedBox(width: 4),
                        const Text(
                          'Установщики',
                          style: TextStyle(fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 16,
                bottom: isFullScreen ? 112 : 16,
                child: Column(
                  children: [
                    _MapButton(
                      icon: Icons.add_rounded,
                      onTap: () {
                        zoom = (zoom + 1).clamp(3, 18);
                        _mapController.move(_mapController.camera.center, zoom);
                      },
                    ),
                    const SizedBox(height: 8),
                    _MapButton(
                      icon: Icons.remove_rounded,
                      onTap: () {
                        zoom = (zoom - 1).clamp(3, 18);
                        _mapController.move(_mapController.camera.center, zoom);
                      },
                    ),
                    const SizedBox(height: 8),
                    _MapButton(
                      icon: Icons.my_location_rounded,
                      onTap: () {
                        final point = userPoint;
                        if (point != null) _mapController.move(point, 14);
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: green, size: 19),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: ink,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
        ),
      ],
    ),
  );
}

class _MapButton extends StatelessWidget {
  const _MapButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(16),
    elevation: 4,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(width: 46, height: 46, child: Icon(icon, color: green)),
    ),
  );
}

class _CameraCard extends StatelessWidget {
  const _CameraCard({
    required this.title,
    required this.status,
    required this.onTap,
  });
  final String title;
  final String status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 150;
        return Container(
          decoration: BoxDecoration(
            color: darkGreen,
            borderRadius: BorderRadius.circular(18),
          ),
          padding: EdgeInsets.all(compact ? 8 : 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Align(alignment: Alignment.topLeft, child: _Chip(status)),
              _CarOutline(height: compact ? 20 : 38),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: compact ? 11 : 14,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  Text(
                    status == 'REC' ? 'запись · событие' : 'онлайн · инспекция',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: compact ? 9 : 11,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _CarOutline extends StatelessWidget {
  const _CarOutline({this.height = 38});
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: height,
      child: CustomPaint(painter: _CarOutlinePainter()),
    );
  }
}

class _CarOutlinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white70
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(size.width * .12, size.height * .72)
      ..lineTo(size.width * .26, size.height * .40)
      ..lineTo(size.width * .62, size.height * .40)
      ..lineTo(size.width * .80, size.height * .72)
      ..lineTo(size.width * .92, size.height * .72);
    canvas.drawPath(path, paint);
    canvas.drawCircle(Offset(size.width * .28, size.height * .78), 4, paint);
    canvas.drawCircle(Offset(size.width * .74, size.height * .78), 4, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _Watermark extends StatelessWidget {
  const _Watermark({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      child,
      const Positioned.fill(
        child: IgnorePointer(
          child: Opacity(
            opacity: 0.06,
            child: Center(
              child: RotatedBox(
                quarterTurns: 1,
                child: Text(
                  'ВСЕ КОПИИ НЕ ДЕЙСТВИТЕЛЬНЫ · ЕРСИ ГБО',
                  style: TextStyle(
                    fontSize: 18,
                    color: darkGreen,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

class _WatermarkOverlay extends StatelessWidget {
  const _WatermarkOverlay();

  @override
  Widget build(BuildContext context) => const IgnorePointer(
    child: Center(
      child: Opacity(
        opacity: 0.14,
        child: RotatedBox(
          quarterTurns: 1,
          child: Text(
            'ТОЛЬКО ПРОСМОТР · ЕРСИ ГБО',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: 18,
              shadows: [Shadow(color: darkGreen, blurRadius: 8)],
            ),
          ),
        ),
      ),
    ),
  );
}

const _section = TextStyle(
  color: ink,
  fontSize: 18,
  fontWeight: FontWeight.w900,
);
const _bold = TextStyle(
  color: ink,
  fontSize: 14,
  fontWeight: FontWeight.w900,
  height: 1.25,
);
const _muted = TextStyle(
  color: muted,
  fontSize: 12,
  fontWeight: FontWeight.w700,
  height: 1.35,
);

List<(IconData, String, String)> _secondCylinderRows(
  CylinderDetails data,
  String serial,
) {
  String show(String value) => value.isEmpty ? 'Не указано' : value;
  return [
    (Icons.horizontal_rule_rounded, 'БАЛЛОН 2', show(serial)),
    (
      Icons.factory_rounded,
      'ПРОИЗВОДИТЕЛЬ ВТОРОГО БАЛЛОНА',
      show(data.manufacturer),
    ),
    (Icons.category_rounded, 'ТИП ВТОРОГО БАЛЛОНА', show(data.shape)),
    (
      Icons.propane_tank_rounded,
      'ОБЪЕМ ВТОРОГО БАЛЛОНА',
      data.volume.isEmpty ? 'Не указано' : '${data.volume} л',
    ),
    (
      Icons.event_rounded,
      'ДАТА ВЫПУСКА ВТОРОГО БАЛЛОНА',
      data.producedAt.isEmpty ? 'Не указано' : _displayDate(data.producedAt),
    ),
    (
      Icons.event_available_rounded,
      'ДАТА ИНСПЕКЦИИ ВТОРОГО БАЛЛОНА',
      data.inspectedAt.isEmpty ? 'Не указано' : _displayDate(data.inspectedAt),
    ),
    (
      Icons.event_available_rounded,
      'СРОК ВТОРОГО БАЛЛОНА',
      data.validUntil.isEmpty ? 'Не указано' : _displayDate(data.validUntil),
    ),
  ];
}
