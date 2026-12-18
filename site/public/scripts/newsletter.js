(function () {
  var TURNSTILE_SCRIPT_URL = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
  var turnstileLoadPromise = null;

  function removeElement(el) {
    if (el && el.parentNode) {
      el.parentNode.removeChild(el);
    }
  }

  function loadTurnstileScript() {
    if (window.turnstile && typeof window.turnstile.render === 'function') {
      return Promise.resolve(window.turnstile);
    }
    if (turnstileLoadPromise) {
      return turnstileLoadPromise;
    }
    turnstileLoadPromise = new Promise(function (resolve, reject) {
      var script = document.createElement('script');
      script.src = TURNSTILE_SCRIPT_URL;
      script.async = true;
      script.defer = true;
      script.onload = function () {
        if (window.turnstile && typeof window.turnstile.render === 'function') {
          resolve(window.turnstile);
        } else {
          turnstileLoadPromise = null;
          removeElement(script);
          reject(new Error('Turnstile API unavailable'));
        }
      };
      script.onerror = function () {
        turnstileLoadPromise = null;
        removeElement(script);
        reject(new Error('Failed to load Turnstile'));
      };
      (document.head || document.documentElement).appendChild(script);
    });
    return turnstileLoadPromise;
  }

  function createTimeoutSignal(ms) {
    if (typeof AbortSignal !== 'undefined' && typeof AbortSignal.timeout === 'function') {
      return { signal: AbortSignal.timeout(ms), cleanup: function () {} };
    }
    if (typeof AbortController !== 'undefined') {
      var controller = new AbortController();
      var timer = setTimeout(function () { controller.abort(); }, ms);
      return {
        signal: controller.signal,
        cleanup: function () { clearTimeout(timer); },
      };
    }
    return { signal: undefined, cleanup: function () {} };
  }

  function setStatusText(statusEl, text, kind) {
    statusEl.textContent = text;
    if (kind) {
      statusEl.setAttribute('data-state', kind);
    } else {
      statusEl.removeAttribute('data-state');
    }
  }

  function setStatusWithRssLink(statusEl, prefix, rssLabel, kind) {
    statusEl.textContent = '';
    statusEl.appendChild(document.createTextNode(prefix + ' '));
    var link = document.createElement('a');
    link.href = '/rss.xml';
    link.textContent = rssLabel || 'RSS';
    statusEl.appendChild(link);
    statusEl.appendChild(document.createTextNode('.'));
    if (kind) {
      statusEl.setAttribute('data-state', kind);
    } else {
      statusEl.removeAttribute('data-state');
    }
  }

  function isValidEmail(input) {
    var value = (input.value || '').trim();
    if (!value) return false;
    if (input.validity && typeof input.validity.valid === 'boolean') {
      return input.validity.valid && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
    }
    return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
  }

  var forms = document.querySelectorAll('[data-newsletter-form]');
  forms.forEach(function (form) {
    if (form.dataset.newsletterBound) return;
    form.dataset.newsletterBound = '1';

    var emailInput = form.querySelector('input[type="email"]');
    var crossPromoInput = form.querySelector('input[name="crossPromo"]');
    var submitButton = form.querySelector('button[type="submit"]');
    var container = form.querySelector('[data-turnstile-container]');
    var statusEl = form.querySelector('[data-newsletter-status]');
    if (!emailInput || !submitButton || !statusEl) return;

    var siteKey = (form.dataset.turnstileSiteKey || '').trim();
    var endpoint = form.dataset.endpoint;
    var product = form.dataset.product;
    var lang = form.dataset.lang;
    var source = form.dataset.source;
    var submitLabel = submitButton.textContent;

    var widgetId = null;
    var turnstileToken = '';
    var turnstileRequested = false;
    var turnstileFailed = false;
    var widgetErrored = false;
    var turnstileErrorShown = false;
    var submitting = false;

    function showTurnstileError(show) {
      show();
      turnstileErrorShown = true;
    }

    function showError() {
      setStatusWithRssLink(statusEl, form.dataset.msgError || '', form.dataset.rssLabel || 'RSS', 'error');
    }

    function resetWidget() {
      if (widgetId != null && window.turnstile && typeof window.turnstile.reset === 'function') {
        try { window.turnstile.reset(widgetId); } catch (_) { /* ignore */ }
      }
    }

    function ensureTurnstile() {
      if (!siteKey || turnstileRequested || !container) return;
      turnstileRequested = true;
      turnstileFailed = false;
      widgetErrored = false;
      container.hidden = false;
      loadTurnstileScript().then(function (turnstile) {
        if (widgetId != null) return;
        var theme = document.body && document.body.classList && document.body.classList.contains('vitrine-dark')
          ? 'dark'
          : 'light';
        var rendered = turnstile.render(container, {
          sitekey: siteKey,
          theme: theme,
          language: lang,
          callback: function (token) {
            turnstileToken = token || '';
            widgetErrored = false;
            if (turnstileErrorShown) {
              turnstileErrorShown = false;
              setStatusText(statusEl, '', '');
            }
          },
          'expired-callback': function () {
            turnstileToken = '';
          },
          'error-callback': function () {
            turnstileToken = '';
            widgetErrored = true;
            showTurnstileError(showError);
          },
        });
        if (typeof rendered !== 'string' || !rendered) {
          throw new Error('Turnstile render failed');
        }
        widgetId = rendered;
      }).catch(function () {
        turnstileRequested = false;
        turnstileFailed = true;
        container.hidden = true;
        showTurnstileError(showError);
      });
    }

    function onInteract() {
      if (siteKey && !turnstileFailed) {
        ensureTurnstile();
      }
    }

    form.addEventListener('focusin', onInteract);
    if (crossPromoInput) {
      crossPromoInput.addEventListener('change', onInteract);
    }

    emailInput.addEventListener('input', function () {
      var trimmed = (emailInput.value || '').trim();
      if (emailInput.getAttribute('aria-invalid') === 'true' && (!trimmed || isValidEmail(emailInput))) {
        emailInput.removeAttribute('aria-invalid');
        setStatusText(statusEl, '', '');
      }
    });

    emailInput.addEventListener('blur', function () {
      if ((emailInput.value || '').trim() && !isValidEmail(emailInput)) {
        emailInput.setAttribute('aria-invalid', 'true');
      }
    });

    form.addEventListener('submit', function (event) {
      event.preventDefault();
      if (submitting) return;
      turnstileErrorShown = false;

      var email = (emailInput.value || '').trim();
      if (!isValidEmail(emailInput)) {
        emailInput.setAttribute('aria-invalid', 'true');
        setStatusText(statusEl, form.dataset.msgInvalidEmail || '', 'error');
        if (typeof emailInput.focus === 'function') emailInput.focus();
        return;
      }
      emailInput.removeAttribute('aria-invalid');

      if (!siteKey) {
        setStatusWithRssLink(
          statusEl,
          form.dataset.msgUnavailable || '',
          form.dataset.rssLabel || 'RSS',
          'info',
        );
        return;
      }

      if (turnstileFailed) {
        showTurnstileError(showError);
        ensureTurnstile();
        return;
      }

      if (widgetErrored) {
        widgetErrored = false;
        turnstileToken = '';
        resetWidget();
        showTurnstileError(showError);
        return;
      }

      ensureTurnstile();

      var token = turnstileToken;
      if (!token && widgetId != null && window.turnstile && typeof window.turnstile.getResponse === 'function') {
        token = window.turnstile.getResponse(widgetId) || '';
      }
      if (!token) {
        showTurnstileError(function () {
          setStatusText(statusEl, form.dataset.msgTurnstilePending || '', 'error');
        });
        return;
      }

      submitting = true;
      submitButton.disabled = true;
      submitButton.textContent = form.dataset.msgSubmitting || submitLabel;
      setStatusText(statusEl, form.dataset.msgSubmitting || '', 'info');

      var payload = {
        email: email,
        product: product,
        lang: lang,
        crossPromo: Boolean(crossPromoInput && crossPromoInput.checked),
        source: source,
        turnstileToken: token,
      };

      var timeout = { signal: undefined, cleanup: function () {} };
      Promise.resolve().then(function () {
        timeout = createTimeoutSignal(15000);
        return fetch(endpoint, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(payload),
          signal: timeout.signal,
        });
      }).then(function (response) {
        if (response.ok) {
          if (typeof form.reset === 'function') {
            form.reset();
          } else {
            emailInput.value = '';
            if (crossPromoInput) crossPromoInput.checked = false;
          }
          setStatusText(statusEl, form.dataset.msgSuccess || '', 'success');
          return;
        }
        return response.json().catch(function () { return {}; }).then(function (body) {
          var code = body && body.error;
          if (code === 'invalid_email') {
            emailInput.setAttribute('aria-invalid', 'true');
            setStatusText(statusEl, form.dataset.msgInvalidEmail || '', 'error');
          } else if (code === 'turnstile_failed') {
            setStatusText(statusEl, form.dataset.msgTurnstilePending || '', 'error');
          } else if (response.status === 429) {
            setStatusText(statusEl, form.dataset.msgRateLimited || '', 'error');
          } else {
            showError();
          }
        });
      }).catch(showError).finally(function () {
        timeout.cleanup();
        submitting = false;
        submitButton.disabled = false;
        submitButton.textContent = submitLabel;
        turnstileToken = '';
        resetWidget();
      });
    });
  });
})();
