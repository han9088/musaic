{{flutter_js}}
{{flutter_build_config}}
const config = {
  wasmAllowList: {blink: true, webkit: true, gecko: true},
};

function setStartupProgress(value) {
  const bar = document.querySelector('#musaic-startup [role="progressbar"]');
  bar?.style.setProperty('--progress', `${value}%`);
  bar?.setAttribute('aria-valuenow', value);
}

// Musaic owns offline caching; do not register Flutter's legacy worker.
_flutter.loader.load({
  config,
  onEntrypointLoaded: async (initializer) => {
    setStartupProgress(45);
    const runner = await initializer.initializeEngine(config);
    setStartupProgress(70);
    await runner.runApp();
  },
});
