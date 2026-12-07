import 'dart:typed_data';

Future<Uint8List> photoPreviewBytes(List<int> original) async =>
    original is Uint8List ? original : Uint8List.fromList(original);
