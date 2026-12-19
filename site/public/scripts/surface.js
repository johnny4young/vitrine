/* Header appearance controls (Light/Dark + Glass/Solid) run on every page that renders
   Header.astro. Storage can be blocked in sandboxed previews, so reads/writes are optional. */
(function () {
  function lsGet(k) { try { return localStorage.getItem(k); } catch (e) { return null; } }
  function lsSet(k, v) { try { localStorage.setItem(k, v); } catch (e) { /* ignore */ } }

  var APPEARANCE_KEY = "vitrine-landing-b-appearance";
  var light = document.getElementById("set-light");
  var dark = document.getElementById("set-dark");
  function applyAppearance(mode) {
    var isDark = mode === "dark";
    document.body.classList.toggle("vitrine-dark", isDark);
    if (light && dark) {
      light.classList.toggle("active", !isDark);
      dark.classList.toggle("active", isDark);
      light.setAttribute("aria-pressed", String(!isDark));
      dark.setAttribute("aria-pressed", String(isDark));
    }
  }
  applyAppearance(lsGet(APPEARANCE_KEY) || "light");
  if (light && dark) {
    light.addEventListener("click", function () { lsSet(APPEARANCE_KEY, "light"); applyAppearance("light"); });
    dark.addEventListener("click", function () { lsSet(APPEARANCE_KEY, "dark"); applyAppearance("dark"); });
  }

  var SURFACE_KEY = "vitrine-landing-surface";
  var toggles = Array.prototype.slice.call(document.querySelectorAll("[data-surface-toggle]"));
  function applySurface(surface) {
    var glass = surface !== "solid";
    document.body.classList.toggle("vitrine-solid", !glass);
    toggles.forEach(function (b) {
      b.classList.toggle("active", glass);
      b.setAttribute("aria-pressed", String(glass));
    });
  }
  applySurface(lsGet(SURFACE_KEY) === "solid" ? "solid" : "glass");
  toggles.forEach(function (b) {
    b.addEventListener("click", function () {
      var next = document.body.classList.contains("vitrine-solid") ? "glass" : "solid";
      lsSet(SURFACE_KEY, next);
      applySurface(next);
    });
  });
})();
