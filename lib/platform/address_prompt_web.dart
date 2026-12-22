import 'dart:js_interop';

@JS('window.prompt')
external String? promptAddress(String label, String value);

@JS('navigator.userAgent')
external String get _userAgent;

bool get isAppleMobile => RegExp('iPhone|iPad|iPod').hasMatch(_userAgent);
