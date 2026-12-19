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

  Future<Position?> point({
    bool allowPrompt = false,
    bool retry = false,
  }) async {
    if (position != null) return position;
    final pending = _positionRequest;
    if (pending != null) {
      final previous = await pending;
      if (previous != null || !retry) return previous;
    }
    return _positionRequest ??= locate(allowPrompt)
        .then((value) {
          position ??= value;
          return position;
        })
        .whenComplete(() {
          _positionRequest = null;
        });
  }

  Future<Position?> ready({
    bool allowPrompt = false,
    bool retry = false,
  }) async {
    final current = await point(allowPrompt: allowPrompt, retry: retry);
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
