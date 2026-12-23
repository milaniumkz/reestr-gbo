import 'inspection_position.dart';
import 'package:geolocator/geolocator.dart';

/// One inspection point shared by the form and its photos. Restore this point
/// with the draft; never silently substitute the inspector's current address.
class InspectionLocationSession {
  InspectionLocationSession({
    required this.locate,
    required this.resolve,
    Position? position,
    this.address = '',
  }) : _position = normalizeInspectionPosition(position);
  final Future<Position?> Function(bool allowPrompt) locate;
  final Future<String> Function(Position position) resolve;
  Position? _position;
  Position? get position => _position;
  set position(Position? value) =>
      _position = normalizeInspectionPosition(value);
  String address;
  Future<Position?>? _positionRequest;
  Future<String>? _addressRequest;

  static bool validAddress(String value) =>
      value.trim().isNotEmpty && !value.trim().toUpperCase().startsWith('GPS');

  // Only entering the form may start GPS. Keep the result even on failure.
  Future<Position?> start() {
    if (position != null) return Future.value(position);
    return _positionRequest ??= _capture();
  }

  Future<Position?> _capture() async {
    try {
      final fix = await locate(true);
      position ??= fix;
    } catch (_) {
      // Opening the draft again creates a new session for another attempt.
    }
    return position;
  }

  Future<Position?> point() async => position ?? await _positionRequest;

  Future<Position?> ready() async {
    final current = await point();
    if (current == null) return null;
    if (validAddress(address)) return current;
    try {
      final value = await (_addressRequest ??= resolve(current));
      if (!validAddress(value)) {
        throw StateError('Адрес инспекции не определился. Продолжить нельзя.');
      }
      address = value.trim();
      return current;
    } catch (_) {
      _addressRequest = null;
      rethrow;
    }
  }
}
