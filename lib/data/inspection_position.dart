import 'package:geolocator/geolocator.dart';

/// Safari may report NaN for unavailable heading/speed while latitude and
/// longitude are valid. JSON cannot encode those optional measurements.
Position? normalizeInspectionPosition(Position? value) {
  if (value == null ||
      !value.latitude.isFinite ||
      !value.longitude.isFinite ||
      value.latitude.abs() > 90 ||
      value.longitude.abs() > 180) {
    return null;
  }
  if ([
    value.accuracy,
    value.altitude,
    value.altitudeAccuracy,
    value.heading,
    value.headingAccuracy,
    value.speed,
    value.speedAccuracy,
  ].every((n) => n.isFinite)) {
    return value;
  }
  double finite(double number) => number.isFinite ? number : 0;
  return Position(
    latitude: value.latitude,
    longitude: value.longitude,
    timestamp: value.timestamp,
    accuracy: finite(value.accuracy),
    altitude: finite(value.altitude),
    altitudeAccuracy: finite(value.altitudeAccuracy),
    heading: finite(value.heading),
    headingAccuracy: finite(value.headingAccuracy),
    speed: finite(value.speed),
    speedAccuracy: finite(value.speedAccuracy),
    floor: value.floor,
    isMocked: value.isMocked,
  );
}

Map<String, dynamic>? inspectionPositionJson(Position? value) =>
    normalizeInspectionPosition(value)?.toJson();
