(function () {
  var TURNSTILE_SCRIPT_URL = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
  var turnstileLoadPromise = null;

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
          reject(new Error('Turnstile API unavailable'));
        }
      };
      script.onerror = function () {
        turnstileLoadPromise = null;
        reject(new Error('Failed to load Turnstile'));
      };
      (document.head || document.documentElement).appendChild(script);
    });
    return turnstileLoadPromise;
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
    var submitting = false;

    function ensureTurnstile() {
      if (!siteKey || turnstileRequested || !container) return;
      turnstileRequested = true;
      turnstileFailed = false;
      container.hidden = false;
      loadTurnstileScript().then(function (turnstile) {
        if (widgetId !== null) return;
        var theme = document.body && document.body.classList && document.body.classList.contains('vitrine-dark')
          ? 'dark'
          : 'light';
        widgetId = turnstile.render(container, {
          sitekey: siteKey,
          theme: theme,
          language: lang,
          callback: function (token) {
            turnstileToken = token || '';
          },
          'expired-callback': function () {
            turnstileToken = '';
          },
          'error-callback': function () {
            turnstileToken = '';
          },
        });
      }).catch(function () {
        turnstileRequested = false;
        turnstileFailed = true;
        container.hidden = true;
        showError();
      });
    }

    function showError() {
      setStatusWithRssLink(statusEl, form.dataset.msgError || '', form.dataset.rssLabel || 'RSS', 'error');
    }

    function onInteract() {
      if (siteKey) {
        ensureTurnstile();
      }
    }

    form.addEventListener('focusin', onInteract);
    form.addEventListener('pointerdown', onInteract);

    emailInput.addEventListener('input', function () {
      if (emailInput.getAttribute('aria-invalid') === 'true' && isValidEmail(emailInput)) {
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
        showError();
        ensureTurnstile();
        return;
      }
      ensureTurnstile();

      var token = turnstileToken;
      if (!token && widgetId !== null && window.turnstile && typeof window.turnstile.getResponse === 'function') {
        token = window.turnstile.getResponse(widgetId) || '';
      }
      if (!token) {
        setStatusText(statusEl, form.dataset.msgTurnstilePending || '', 'error');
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

      fetch(endpoint, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(15000),
      }).then(function (response) {
        if (response.ok) {
          emailInput.value = '';
          if (crossPromoInput) crossPromoInput.checked = false;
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
        submitting = false;
        submitButton.disabled = false;
        submitButton.textContent = submitLabel;
        turnstileToken = '';
        if (widgetId !== null && window.turnstile && typeof window.turnstile.reset === 'function') {
          window.turnstile.reset(widgetId);
        }
      });
    });
  });
})();
