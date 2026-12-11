import 'dart:async';
import 'package:http/http.dart' as http;
import 'api_client.dart';

bool isDraftTransportFailure(Object error) =>
    error is TimeoutException ||
    error is http.ClientException ||
    (error is ApiException &&
        (error.statusCode == 0 ||
            [408, 502, 503, 504].contains(error.statusCode)));

/// Retry only the guarded draft operation: it verifies the committed version
/// before any second write. Validation, access denials and conflicts stop here.
Future<T> retryDraftTransport<T>(
  Future<T> Function() operation, {
  Future<void> Function(Duration)? wait,
}) async {
  for (var attempt = 0; ; attempt++) {
    try {
      return await operation();
    } catch (error) {
      final transient = isDraftTransportFailure(error);
      if (!transient || attempt >= 2) rethrow;
      await (wait ?? Future<void>.delayed)(
        Duration(milliseconds: attempt == 0 ? 750 : 2000),
      );
    }
  }
}
