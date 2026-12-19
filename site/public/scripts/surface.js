/* Surface appearance mirrors the app setting: the site chrome stays Solid until a
   visitor picks Glass. Storage can be blocked in sandboxed previews, so it is optional. */
(function () {
  var KEY = "vitrine-landing-surface";
  var buttons = Array.prototype.slice.call(document.querySelectorAll("[data-surface]"));
  function apply(surface) {
    document.body.classList.toggle("vitrine-glass", surface === "glass");
    buttons.forEach(function (b) {
      var pressed = b.dataset.surface === surface;
      b.classList.toggle("active", pressed);
      b.setAttribute("aria-pressed", String(pressed));
    });
  }
  var stored = null;
  try { stored = localStorage.getItem(KEY); } catch (e) { /* ignore */ }
  apply(stored === "glass" ? "glass" : "solid");
  buttons.forEach(function (b) {
    b.addEventListener("click", function () {
      try { localStorage.setItem(KEY, b.dataset.surface); } catch (e) { /* ignore */ }
      apply(b.dataset.surface);
    });
  });
})();
