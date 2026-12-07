import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../platform/photo_preview.dart';

/// Keeps full camera originals out of the web renderer; never alters the file.
class SafePhotoPreview extends StatelessWidget {
  const SafePhotoPreview({
    super.key,
    required this.bytes,
    required this.builder,
  });
  final List<int> bytes;
  final Widget Function(ImageProvider image) builder;
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: photoPreviewBytes(bytes),
    builder: (context, snapshot) {
      if (snapshot.hasData) {
        return builder(
          ResizeImage.resizeIfNeeded(1200, null, MemoryImage(snapshot.data!)),
        );
      }
      if (snapshot.hasError) {
        return const SizedBox(
          height: 150,
          child: Center(child: Icon(Icons.image_not_supported_outlined)),
        );
      }
      return const SizedBox(
        height: 150,
        child: Center(child: CircularProgressIndicator()),
      );
    },
  );
}
