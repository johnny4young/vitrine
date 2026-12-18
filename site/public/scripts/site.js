/* localStorage is blocked in some sandboxed preview iframes — reading/writing it
     there throws, which would abort the whole script. Wrap it so a blocked store is
     a no-op, never fatal. */
  function lsGet(k) { try { return localStorage.getItem(k); } catch (e) { return null; } }
  function lsSet(k, v) { try { localStorage.setItem(k, v); } catch (e) { /* ignore */ } }
  /* appearance & surface switchers */
  (function () {
    var KEY = "vitrine-landing-b-appearance";
    var SURFACE_KEY = "vitrine-landing-surface";
    var schemeButtons = Array.from(document.querySelectorAll("[data-scheme]"));
    var light = document.getElementById("set-light"), dark = document.getElementById("set-dark");
    if (light && schemeButtons.indexOf(light) === -1) { light.dataset.scheme = "light"; schemeButtons.push(light); }
    if (dark && schemeButtons.indexOf(dark) === -1) { dark.dataset.scheme = "dark"; schemeButtons.push(dark); }
    var surfaceButtons = Array.from(document.querySelectorAll("[data-surface]"));
    var metaScheme = document.querySelector('meta[name="color-scheme"]');

    function bindPreference(options) {
      function apply(raw) {
        var next = raw === options.activeValue ? options.activeValue : options.defaultValue;
        var active = next === options.activeValue;
        document.body.classList.toggle(options.bodyClass, active);
        if (options.onApply) options.onApply(next);
        options.buttons.forEach(function (button) {
          var pressed = button.dataset[options.attr] === next;
          button.classList.toggle("active", pressed);
          button.setAttribute("aria-pressed", String(pressed));
        });
      }
      apply(lsGet(options.storageKey) || options.defaultValue);
      options.buttons.forEach(function (button) {
        button.addEventListener("click", function () {
          var next = button.dataset[options.attr] === options.activeValue ? options.activeValue : options.defaultValue;
          lsSet(options.storageKey, next);
          apply(next);
        });
      });
      return apply;
    }

    var applyScheme = bindPreference({
      buttons: schemeButtons,
      attr: "scheme",
      storageKey: KEY,
      defaultValue: "light",
      activeValue: "dark",
      bodyClass: "vitrine-dark",
      onApply: function (next) {
        if (metaScheme && metaScheme.tagName === "META") metaScheme.setAttribute("content", next);
      },
    });
    var applySurface = bindPreference({
      buttons: surfaceButtons,
      attr: "surface",
      storageKey: SURFACE_KEY,
      defaultValue: "glass",
      activeValue: "solid",
      bodyClass: "vitrine-solid",
    });

    if (typeof window !== "undefined" && typeof window.addEventListener === "function") {
      window.addEventListener("storage", function (event) {
        if (event.key === KEY || event.key === null) applyScheme(event.key === null ? (lsGet(KEY) || "light") : (event.newValue || "light"));
        if (event.key === SURFACE_KEY || event.key === null) applySurface(event.key === null ? (lsGet(SURFACE_KEY) || "glass") : (event.newValue || "glass"));
      });
      window.addEventListener("pageshow", function (event) {
        if (!event.persisted) return;
        applyScheme(lsGet(KEY) || "light");
        applySurface(lsGet(SURFACE_KEY) || "glass");
      });
    }
  })();

  /* ---------- style bench ---------- */
  (function () {
    var stage = document.getElementById("stage");
    var card = document.getElementById("benchCard");
    var codeEl = document.getElementById("benchCode");
    var nameEl = document.getElementById("benchName");

    var THEMES = {
      "one-dark":  { bg: "#1c1d24", fg: "#c8cad6", k:"#c792ea", t:"#82aaff", n:"#f78c6c", s:"#c3e88d", f:"#82aaff", c:"#6b6a86" },
      "one-light": { bg: "#fafafa", fg: "#383a42", k:"#a626a4", t:"#4078f2", n:"#986801", s:"#50a14f", f:"#4078f2", c:"#a0a1a7" },
      "dracula":   { bg: "#282a36", fg: "#f8f8f2", k:"#ff79c6", t:"#8be9fd", n:"#bd93f9", s:"#f1fa8c", f:"#50fa7b", c:"#6272a4" }
    };
    var SNIPPETS = {
      swift: { name: "Counter.swift", html:
        '<span class="k">import</span> SwiftUI\n\n<span class="k">struct</span> <span class="t">Counter</span> {\n  <span class="k">private(set) var</span> value = <span class="n">0</span>\n\n  <span class="k">mutating func</span> <span class="f">increment</span>(by step: <span class="t">Int</span> = <span class="n">1</span>) {\n    value += step\n  }\n}' },
      ts: { name: "api.ts", html:
        '<span class="k">export const</span> <span class="f">getUser</span> = <span class="k">async</span> (id: <span class="t">string</span>) =&gt; {\n  <span class="k">const</span> res = <span class="k">await</span> <span class="f">fetch</span>(<span class="s">`/api/u/${id}`</span>)\n  <span class="k">if</span> (!res.ok) <span class="k">throw new</span> <span class="t">Error</span>(<span class="s">"not found"</span>)\n  <span class="k">return</span> res.<span class="f">json</span>()\n}' },
      py: { name: "main.py", html:
        '<span class="k">def</span> <span class="f">greet</span>(name: <span class="t">str</span>) -&gt; <span class="t">str</span>:\n    <span class="c"># a tiny hello</span>\n    <span class="k">return</span> <span class="s">f"Hello, {name}!"</span>\n\n<span class="f">print</span>(<span class="f">greet</span>(<span class="s">"world"</span>))' }
    };
    var current = "swift";

    function paintTheme(name) {
      var th = THEMES[name];
      card.style.background = th.bg;
      codeEl.style.color = th.fg;
      nameEl.style.color = th.fg;
      codeEl.style.setProperty("--ck", th.k);
      ["k","t","n","s","f","c"].forEach(function (cls) {
        codeEl.querySelectorAll("." + cls).forEach(function (el) { el.style.color = th[cls]; });
      });
    }
    function paintSnippet(lang) {
      current = lang;
      codeEl.innerHTML = SNIPPETS[lang].html;
      nameEl.textContent = SNIPPETS[lang].name;
      var active = document.querySelector('#themes .chip[aria-pressed="true"]').dataset.theme;
      paintTheme(active);
    }
    function press(group, el) { group.querySelectorAll(".chip,.swatch").forEach(function (b) { b.setAttribute("aria-pressed", b === el ? "true" : "false"); }); }

    document.getElementById("swatches").addEventListener("click", function (e) {
      var b = e.target.closest(".swatch"); if (!b) return;
      stage.style.background = b.dataset.grad; press(this, b);
    });
    document.getElementById("themes").addEventListener("click", function (e) {
      var b = e.target.closest(".chip"); if (!b) return;
      press(this, b); paintTheme(b.dataset.theme);
    });
    document.getElementById("langs").addEventListener("click", function (e) {
      var b = e.target.closest(".chip"); if (!b) return;
      press(this, b); paintSnippet(b.dataset.lang);
    });
    paintTheme("one-dark");
  })();

  var clearFeedback;
  document.getElementById("copy-brew").addEventListener("click", function () {
    var button = this;
    var feedback = document.getElementById("install-feedback");
    var command = document.getElementById("brew-cmd").textContent;
    /* Clear the status so the same label is announced again on the next copy. */
    function show(label) {
      feedback.textContent = label;
      clearTimeout(clearFeedback);
      clearFeedback = setTimeout(function () { feedback.textContent = ""; }, 1800);
    }
    if (!navigator.clipboard) {
      show(button.dataset.errorLabel);
      return;
    }
    navigator.clipboard.writeText(command).then(function () {
      show(button.dataset.copiedLabel);
    }).catch(function () {
      show(button.dataset.errorLabel);
    });
  });

  /* ---------- story demo videos ---------- */
  (function () {
    var buttons = document.querySelectorAll(".video-toggle");
    if (!buttons.length) return;
    var reduced = typeof matchMedia === "function"
      ? matchMedia("(prefers-reduced-motion: reduce)")
      : { matches: false, addEventListener: function () {} };

    buttons.forEach(function (button) {
      var video = button.previousElementSibling;
      if (!video) return;
      var userPaused = false;
      function label() {
        button.classList.toggle("paused", video.paused);
        button.setAttribute("aria-label", video.paused ? button.dataset.play : button.dataset.pause);
      }
      function start() {
        var result = video.play();
        if (result && typeof result.catch === "function") {
          result.catch(function () { video.pause(); label(); });
        }
      }
      function stopForReducedMotion() {
        if (!reduced.matches) return;
        video.pause();
      }
      /* Native controls stay for visitors without JavaScript; here they would cover the code. */
      video.controls = false;
      button.hidden = false;
      button.addEventListener("click", function () {
        if (video.paused) { userPaused = false; start(); }
        else { userPaused = true; video.pause(); }
      });
      video.addEventListener("play", label);
      video.addEventListener("pause", label);
      reduced.addEventListener("change", stopForReducedMotion);
      if (typeof IntersectionObserver === "function") {
        new IntersectionObserver(function (entries) {
          entries.forEach(function (entry) {
            if (entry.isIntersecting) {
              if (!userPaused && !reduced.matches && video.paused) start();
            } else if (!video.paused) {
              video.pause();
            }
          });
        }).observe(video);
      } else if (!reduced.matches) {
        start();
      }
      stopForReducedMotion();
      label();
    });
  })();
