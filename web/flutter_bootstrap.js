{{flutter_js}}
{{flutter_build_config}}
// Musaic owns offline caching; do not register Flutter's legacy worker.
_flutter.loader.load({
  config: {
    wasmAllowList: {blink: true, webkit: true, gecko: true},
  },
});
