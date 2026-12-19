/* Surface appearance mirrors the app setting: Glass chrome by default, Solid once a
   visitor turns Glass off. Storage can be blocked in sandboxed previews, so it is optional. */
(function () {
  var KEY = "vitrine-landing-surface";
  var toggles = Array.prototype.slice.call(document.querySelectorAll("[data-surface-toggle]"));
  function apply(surface) {
    var glass = surface !== "solid";
    document.body.classList.toggle("vitrine-solid", !glass);
    toggles.forEach(function (b) {
      b.classList.toggle("active", glass);
      b.setAttribute("aria-pressed", String(glass));
    });
  }
  var stored = null;
  try { stored = localStorage.getItem(KEY); } catch (e) { /* ignore */ }
  apply(stored === "solid" ? "solid" : "glass");
  toggles.forEach(function (b) {
    b.addEventListener("click", function () {
      var next = document.body.classList.contains("vitrine-solid") ? "glass" : "solid";
      try { localStorage.setItem(KEY, next); } catch (e) { /* ignore */ }
      apply(next);
    });
  });
})();
