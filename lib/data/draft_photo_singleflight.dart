import 'dart:async';

/// The photo confirmation callback can be invoked again before its first
/// asynchronous local checkpoint finishes. Join only the identical original
/// for the same account, organization, draft and slot; don't join a replacement.
class DraftPhotoSingleFlight {
  Object? _key;
  Future<void>? _pending;

  Future<void> run(Object key, Future<void> Function() action) {
    final pending = _pending;
    if (pending != null) {
      if (_key == key) return pending;
      return Future.error(StateError('Дождитесь завершения проверки файла'));
    }
    final result = Completer<void>();
    _key = key;
    _pending = result.future;
    Future<void> finish() async {
      try {
        await action();
        _pending = null;
        _key = null;
        result.complete();
      } catch (error, stack) {
        _pending = null;
        _key = null;
        result.completeError(error, stack);
      }
    }

    unawaited(finish());
    return result.future;
  }
}

/// Local storage acknowledgements may complete in a different order than edits.
/// Never let an older enqueue lower the generation already observed.
class DraftCheckpointGenerations {
  final _latest = <String, int>{};

  bool observe(String id, int generation) {
    if (generation < (_latest[id] ?? 0)) return false;
    _latest[id] = generation;
    return true;
  }

  bool isCurrent(String id, int generation) => generation >= (_latest[id] ?? 0);

  void clear() => _latest.clear();
}
