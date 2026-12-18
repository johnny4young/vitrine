(function () {
  function lsGet(k) { try { return localStorage.getItem(k); } catch (_) { return null; } }
  function lsSet(k, v) { try { localStorage.setItem(k, v); } catch (_) { /* ignore */ } }

  var KEY = 'vitrine-landing-b-appearance';
  var SURFACE_KEY = 'vitrine-landing-surface';
  var schemeButtons = Array.from(document.querySelectorAll('[data-scheme]'));
  var light = document.getElementById('set-light');
  var dark = document.getElementById('set-dark');
  if (light && schemeButtons.indexOf(light) === -1) { light.dataset.scheme = 'light'; schemeButtons.push(light); }
  if (dark && schemeButtons.indexOf(dark) === -1) { dark.dataset.scheme = 'dark'; schemeButtons.push(dark); }
  var surfaceButtons = Array.from(document.querySelectorAll('[data-surface]'));
  var metaScheme = document.querySelector('meta[name="color-scheme"]');

  function bindPreference(options) {
    function apply(raw) {
      var next = raw === options.activeValue ? options.activeValue : options.defaultValue;
      var active = next === options.activeValue;
      document.body.classList.toggle(options.bodyClass, active);
      if (options.onApply) options.onApply(next);
      options.buttons.forEach(function (button) {
        var pressed = button.dataset[options.attr] === next;
        button.classList.toggle('active', pressed);
        button.setAttribute('aria-pressed', String(pressed));
      });
    }
    apply(lsGet(options.storageKey) || options.defaultValue);
    options.buttons.forEach(function (button) {
      button.addEventListener('click', function () {
        var next = button.dataset[options.attr] === options.activeValue ? options.activeValue : options.defaultValue;
        lsSet(options.storageKey, next);
        apply(next);
      });
    });
    return apply;
  }

  var applyScheme = bindPreference({
    buttons: schemeButtons,
    attr: 'scheme',
    storageKey: KEY,
    defaultValue: 'light',
    activeValue: 'dark',
    bodyClass: 'vitrine-dark',
    onApply: function (next) {
      if (metaScheme && metaScheme.tagName === 'META') metaScheme.setAttribute('content', next);
    },
  });
  var applySurface = bindPreference({
    buttons: surfaceButtons,
    attr: 'surface',
    storageKey: SURFACE_KEY,
    defaultValue: 'glass',
    activeValue: 'solid',
    bodyClass: 'vitrine-solid',
  });

  window.addEventListener('storage', function (event) {
    if (event.key === KEY || event.key === null) applyScheme(event.key === null ? (lsGet(KEY) || 'light') : (event.newValue || 'light'));
    if (event.key === SURFACE_KEY || event.key === null) applySurface(event.key === null ? (lsGet(SURFACE_KEY) || 'glass') : (event.newValue || 'glass'));
  });
  window.addEventListener('pageshow', function (event) {
    if (!event.persisted) return;
    applyScheme(lsGet(KEY) || 'light');
    applySurface(lsGet(SURFACE_KEY) || 'glass');
  });
})();
