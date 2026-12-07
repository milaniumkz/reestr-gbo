// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:html' as html;
import 'dart:typed_data';

// Only the display derivative enters CanvasKit. Upload and recovery always use
// the original camera bytes. Weak keys do not retain discarded/retaken photos.
final _previews = Expando<Future<Uint8List>>();
Future<Uint8List> photoPreviewBytes(List<int> original) =>
    _previews[original] ??= _prepare(original);

Future<Uint8List> _prepare(List<int> original) async {
  final bytes = original is Uint8List ? original : Uint8List.fromList(original);
  final url = html.Url.createObjectUrlFromBlob(html.Blob([bytes]));
  final image = html.ImageElement();
  html.CanvasElement? canvas;
  try {
    final ready = Completer<void>();
    final loaded = image.onLoad.listen((_) {
      if (!ready.isCompleted) ready.complete();
    });
    final failed = image.onError.listen((_) {
      if (!ready.isCompleted) {
        ready.completeError(
          StateError('Не удалось открыть фото. Переснимите его.'),
        );
      }
    });
    try {
      image.src = url;
      await ready.future.timeout(const Duration(seconds: 15));
    } finally {
      await loaded.cancel();
      await failed.cancel();
    }
    final w = image.naturalWidth, h = image.naturalHeight;
    if (w < 1 || h < 1) {
      throw StateError('Не удалось открыть фото. Переснимите его.');
    }
    final scale = 1800 / (w > h ? w : h);
    canvas = html.CanvasElement(
      width: scale < 1 ? (w * scale).round() : w,
      height: scale < 1 ? (h * scale).round() : h,
    );
    canvas.context2D.drawImageScaled(
      image,
      0,
      0,
      canvas.width!,
      canvas.height!,
    );
    // PNG avoids another lossy encode of text in the preview.
    final blob = await canvas
        .toBlob('image/png')
        .timeout(const Duration(seconds: 10));
    final reader = html.FileReader();
    final complete = reader.onLoadEnd.first;
    reader.readAsArrayBuffer(blob);
    await complete.timeout(const Duration(seconds: 10));
    final result = reader.result;
    if (reader.error != null) {
      throw StateError('Не удалось открыть фото. Переснимите его.');
    }
    if (result is ByteBuffer) return Uint8List.view(result);
    if (result is Uint8List) return result;
    throw StateError('Не удалось открыть фото. Переснимите его.');
  } finally {
    image.src = '';
    html.Url.revokeObjectUrl(url);
    // Release the browser-side pixel surface immediately, before Skia decoding.
    if (canvas != null) {
      canvas.width = 1;
      canvas.height = 1;
    }
  }
}
