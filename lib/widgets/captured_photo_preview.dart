import 'dart:typed_data';
import 'package:flutter/material.dart' hide Text;
import '../platform/local_file.dart';
import '../platform/photo_preview.dart';
import 'uppercase_text.dart';
import 'cylinder_label_photo_guide.dart';

enum _PhotoDecision { use, retake }

/// Camera streams are closed by the capture implementation before review.
/// Only an explicitly accepted shot is returned to the inspection form.
Future<PickedLocalFile?> capturePhotoWithPreview(
  BuildContext context, {
  required String title,
  required Future<PickedLocalFile?> Function() capture,
  bool requireLabelContext = false,
  Future<void> Function(PickedLocalFile)? validate,
}) async {
  while (context.mounted) {
    final file = await capture();
    if (!context.mounted || file == null || file.bytes.isEmpty) return null;
    final preview = await photoPreviewBytes(file.bytes);
    if (!context.mounted) return null;
    final decision = await Navigator.of(context).push<_PhotoDecision>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _CapturedPhotoPreview(
          title: title,
          file: file,
          preview: preview,
          validate: validate,
          requireLabelContext: requireLabelContext,
        ),
      ),
    );
    if (!context.mounted || decision == null) return null;
    if (decision == _PhotoDecision.use) return file;
  }
  return null;
}

class _CapturedPhotoPreview extends StatefulWidget {
  const _CapturedPhotoPreview({
    required this.title,
    required this.file,
    required this.preview,
    this.validate,
    required this.requireLabelContext,
  });
  final Future<void> Function(PickedLocalFile)? validate;
  final bool requireLabelContext;
  final String title;
  final PickedLocalFile file;
  final Uint8List preview;
  @override
  State<_CapturedPhotoPreview> createState() => _CapturedPhotoPreviewState();
}

class _CapturedPhotoPreviewState extends State<_CapturedPhotoPreview> {
  late final ImageProvider _image;
  bool _checking = false;
  String? _error;
  Future<void> _accept() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      await widget.validate?.call(widget.file);
      if (mounted) Navigator.of(context).pop(_PhotoDecision.use);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error.toString().replaceFirst('Bad state: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  bool _readable = false;
  @override
  void initState() {
    super.initState();
    final bytes = widget.preview;
    _image = ResizeImage(
      MemoryImage(bytes),
      width: 1800,
      height: 1800,
      policy: ResizeImagePolicy.fit,
      allowUpscaling: false,
    );
  }

  @override
  void dispose() {
    // Repeated retakes must not retain old full-resolution images in the cache.
    _image.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_checking,
    child: Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Предпросмотр фото'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                widget.title,
                style: const TextStyle(color: Colors.white),
              ),
            ),
            Expanded(
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 5,
                child: SizedBox.expand(
                  child: Image(
                    image: _image,
                    fit: BoxFit.contain,
                    frameBuilder: (_, child, frame, loaded) {
                      if ((loaded || frame != null) && !_readable) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && !_readable) {
                            setState(() => _readable = true);
                          }
                        });
                      }
                      return child;
                    },
                    errorBuilder: (_, _, _) {
                      return const Center(
                        child: Text(
                          'Не удалось открыть фото. Переснимите его.',
                          style: TextStyle(color: Colors.white),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .55,
              ),
              child: SingleChildScrollView(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  color: Colors.white,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.requireLabelContext
                            ? labelPhotoInstructions
                            : 'Увеличьте фото и проверьте резкость. Если текст размыт — переснимите.',
                        textAlign: TextAlign.center,
                      ),
                      if (_error != null)
                        Text(
                          _error!,
                          style: const TextStyle(color: Colors.red),
                          textAlign: TextAlign.center,
                        ),
                      if (_checking) const LinearProgressIndicator(),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _checking
                                  ? null
                                  : () => Navigator.of(
                                      context,
                                    ).pop(_PhotoDecision.retake),
                              icon: const Icon(Icons.camera_alt_outlined),
                              label: const Text('Переснять'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton(
                              onPressed: !_checking && _readable
                                  ? _accept
                                  : null,
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF007A4D),
                              ),
                              child: const Text('Использовать фото'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
