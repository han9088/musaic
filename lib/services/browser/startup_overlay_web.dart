import 'dart:js_interop';

@JS('document.getElementById')
external _StartupOverlay? _getElementById(String id);

extension type _StartupOverlay(JSObject _) implements JSObject {
  external void remove();
}

void removeStartupOverlay() => _getElementById('musaic-startup')?.remove();
