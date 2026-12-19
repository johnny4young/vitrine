import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';
import { content } from '../src/i18n/content.ts';
import { releasedVersion } from '../src/lib/project.ts';
import { buildRssXml, parseChangelog, releasedOnly } from '../src/lib/rss.ts';

const es = content.es.ui;

const dist = new URL('../dist/', import.meta.url);
const [rssXml, englishHtml, spanishHtml, globalCss, newsletterJs] = await Promise.all([
  readFile(new URL('rss.xml', dist), 'utf8'),
  readFile(new URL('index.html', dist), 'utf8'),
  readFile(new URL('es.html', dist), 'utf8'),
  readFile(new URL('../src/styles/global.css', import.meta.url), 'utf8'),
  readFile(new URL('../public/scripts/newsletter.js', import.meta.url), 'utf8'),
]);
const changelog = await readFile(new URL('../../CHANGELOG.md', import.meta.url), 'utf8');

const RFC822_UTC = /^(Sun|Mon|Tue|Wed|Thu|Fri|Sat), \d{2} (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \d{4} \d{2}:\d{2}:\d{2} GMT$/;

test('dist/rss.xml is valid RSS 2.0 with real released changelog entries', () => {
  assert.ok(rssXml.startsWith('<?xml version="1.0" encoding="UTF-8"?>\n'));
  assert.ok(rssXml.includes('<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom">'));
  assert.ok(rssXml.includes('<atom:link href="https://vitrineframe.app/rss.xml" rel="self" type="application/rss+xml" />'));
  assert.doesNotMatch(rssXml, /<title>[^<]*Unreleased[^<]*<\/title>/i, 'Unreleased section must not appear as an RSS item');
  assert.doesNotMatch(rssXml, /<link>[^<]*vUnreleased[^<]*<\/link>/i, 'Unreleased section must not appear as an RSS link');
  assert.doesNotMatch(rssXml, /\[[^\]]+\]:\s*https?:\/\//, 'Markdown link definitions must not leak into RSS items');

  const items = [...rssXml.matchAll(/<item>([\s\S]*?)<\/item>/g)].map((match) => match[1]);
  assert.equal(items.length, 20, 'The feed carries the 20 most recent releases');

  const titles = items.map((item) => item.match(/<title>([^<]+)<\/title>/)?.[1]);
  assert.equal(titles[0], `Vitrine ${releasedOnly(parseChangelog(changelog), releasedVersion)[0].version}`);

  for (const item of items) {
    const pubDate = item.match(/<pubDate>([^<]+)<\/pubDate>/)?.[1];
    assert.ok(pubDate && RFC822_UTC.test(pubDate), `Invalid RFC 822 pubDate: ${pubDate}`);
    const link = item.match(/<link>([^<]+)<\/link>/)?.[1];
    assert.match(link ?? '', /^https:\/\/github\.com\/johnny4young\/vitrine\/releases\/tag\/v/);
    const description = item.match(/<description>([\s\S]*?)<\/description>/)?.[1];
    const inner = description?.replace(/^<!\[CDATA\[([\s\S]*)\]\]>$/, '$1').trim();
    assert.ok(inner && inner.length > 0, 'Every RSS item must have a non-empty description');
  }

  // Verify no stray unescaped ampersands exist anywhere in the XML output.
  assert.doesNotMatch(rssXml, /&(?!(?:amp|lt|gt|quot|apos|#\d+|#x[0-9a-fA-F]+);)/);
});

test('RSS strips nested inline markdown but keeps code spans verbatim', () => {
  const [release] = parseChangelog([
    '## [9.9.9] - 2026-12-20',
    '- See **[Docs](https://x.test)** now.',
    '- A [**New**](https://x.test) link.',
    '- Badge [![badge](img.svg)](https://x.test) end.',
    '- Keep `**raw** [x](y)` as code.',
  ].join('\n'));
  assert.deepEqual(release.bullets.map((bullet) => bullet.text), [
    'See Docs now.',
    'A New link.',
    'Badge badge end.',
    'Keep **raw** [x](y) as code.',
  ]);
});

test('RSS builder fails closed on empty or unreleased-only changelogs and escapes XML entities', () => {
  assert.throws(() => buildRssXml([]), /0 released versions/);
  assert.throws(() => buildRssXml(parseChangelog('')), /0 released versions/);
  assert.throws(
    () => buildRssXml(parseChangelog('# Changelog\n\n## [Unreleased]\n\n### Added\n\n- Pending feature\n')),
    /0 released versions/,
  );

  const sample = parseChangelog([
    '# Changelog',
    '',
    '## [Unreleased]',
    '- Draft entry',
    '',
    '## [9.9.9] - 2026-12-20',
    '### Fixed',
    '- Escaped <tag> & "quotes" and \'apostrophes\' properly, even ]]> markers.',
    '- Preserved inline code like `__init__`, `**/*.swift`, and `arr[0](x)` verbatim.',
    '',
    '[9.9.9]: https://github.com/johnny4young/vitrine/releases/tag/v9.9.9',
  ].join('\n'));
  assert.equal(sample.length, 1);
  const xml = buildRssXml(sample);
  assert.ok(xml.includes('&lt;tag&gt; &amp; &quot;quotes&quot; and &apos;apostrophes&apos;'));
  assert.ok(xml.includes('__init__, **/*.swift, and arr[0](x) verbatim.'), 'Inline code spans must not be mangled');
  assert.ok(!xml.includes('[9.9.9]: https://'), 'Reference link definitions must be stripped');
  assert.ok(!xml.includes('Draft entry'));
  // Readers render descriptions as HTML, so sections and bullets need real markup.
  assert.ok(xml.includes('<description><![CDATA[<h3>Fixed</h3><ul><li>Escaped &lt;tag&gt;'));
  assert.ok(xml.includes('even ]]&gt; markers.</li>'), 'Content must not close the CDATA section');

  // A release heading that does not parse, omits a date, or has an invalid calendar date must fail the build.
  for (const heading of [
    '## [2.0.0] – 2026-01-02',
    '## [2.0.0] - 2026-01-02 [YANKED]',
    '## 2.0.0',
    '## [2.0.0]',
    '## [2.0.0] - 2026-02-29',
  ]) {
    assert.throws(
      () => parseChangelog(['## [2.0.1] - 2026-01-03', '- Kept', '', heading, '- Orphan'].join('\n')),
      /Unrecognized CHANGELOG heading|Invalid CHANGELOG release date|missing a release date/,
      heading,
    );
  }
});

test('newsletter form renders in EN and ES without third-party scripts on initial load', () => {
  for (const [html, locale, expected] of [
    [englishHtml, 'en', { heading: 'Release updates', crossPromo: 'Also notify me when new apps launch', submit: 'Subscribe' }],
    [spanishHtml, 'es', { heading: 'Novedades por correo', crossPromo: 'También avísame cuando lance nuevas apps', submit: 'Suscribirme' }],
  ]) {
    const formMatch = html.match(/<form\b[^>]*data-newsletter-form[\s\S]*?<\/form>/);
    assert.ok(formMatch, `${locale}: newsletter form must render statically`);
    const form = formMatch[0];
    assert.match(form, /^<form\b[^>]*\bmethod="post"/, `${locale}: a submit before JS loads must not put the email in the URL`);
    assert.ok(form.includes('data-endpoint="https://updates.johnny4young.dev/api/subscribe"'));
    assert.ok(form.includes('data-product="vitrine"'));
    assert.ok(form.includes(`data-lang="${locale}"`));
    assert.ok(form.includes('data-source="site"'));
    assert.match(form, /\bdata-turnstile-site-key(?:="[^"]*")?/, `${locale}: missing data-turnstile-site-key attribute`);
    assert.ok(form.includes('data-turnstile-container'));
    assert.ok(form.includes('data-newsletter-status'));
    assert.ok(form.includes('type="submit"'));
    assert.ok(form.includes('type="email"'));
    assert.ok(form.includes('autocomplete="email"'));
    assert.ok(form.includes('aria-describedby="updates-disclosure updates-status"'));
    assert.ok(form.includes('name="crossPromo"'));
    assert.ok(form.includes('aria-live="polite"'));
    for (const attr of ['data-msg-submitting', 'data-msg-success', 'data-msg-invalid-email',
      'data-msg-turnstile-pending', 'data-msg-unavailable', 'data-msg-error', 'data-msg-rate-limited', 'data-rss-label']) {
      assert.match(form, new RegExp(`${attr}="[^"]+"`), `${locale}: missing non-empty ${attr}`);
    }
    assert.ok(form.includes(expected.heading));
    assert.ok(form.includes(expected.crossPromo));
    assert.ok(form.includes(`>${expected.submit}</button>`));
    const disclosure = form.match(/<p\b[^>]*id="updates-disclosure"[^>]*>([\s\S]*?)<\/p>/);
    assert.ok(disclosure, `${locale}: missing signup disclosure`);
    assert.ok(form.indexOf('id="updates-disclosure"') > form.indexOf('id="updates-email"'), `${locale}: disclosure sits under the field`);
    const facts = [/updates\.johnny4young\.dev/, /Cloudflare Turnstile/, /\b48\b/, /Cloudflare D1/, /Resend/, /updates@johnny4young\.dev/,
      locale === 'es' ? /confirmaci[oó]n/i : /confirm/i, locale === 'es' ? /cancelar la suscripci[oó]n/i : /unsubscribe/i];
    for (const fact of facts) assert.match(disclosure[1], fact, `${locale}: disclosure must state ${fact}`);
    assert.ok(!html.includes('challenges.cloudflare.com'), `${locale}: must not load Turnstile on initial page load`);
    assert.match(html, /<script\b[^>]*\bsrc="\/scripts\/newsletter\.js"/, `${locale}: newsletter.js script tag missing`);
    assert.match(html, /<footer\b[\s\S]*?<a\b[^>]*\bhref="\/rss\.xml"/, `${locale}: footer RSS anchor missing`);
  }
});

test('newsletter.js reads its endpoint and payload fields only from the form', () => {
  assert.doesNotMatch(newsletterJs, /updates\.johnny4young\.dev|['"`]vitrine['"`]/);
});

test('signup fallback copy is written for readers, not developers', () => {
  for (const ui of [content.en.ui, es]) {
    assert.doesNotMatch(ui.updatesUnavailable, /\bbuild\b/i);
  }
});

test('newsletter and footer styles contain no left accent bars and avoid :user-invalid on cleared required field', () => {
  const rules = [...globalCss.matchAll(/([^{}]+)\{([^{}]*)\}/g)]
    .filter(([, selector]) => /\.updates-|\.footer-updates/.test(selector));
  assert.ok(rules.length > 0, 'Expected newsletter CSS rules in global.css');
  for (const [, selector, body] of rules) {
    assert.doesNotMatch(selector, /:user-invalid\b/, `${selector.trim()} must not trigger red border after reset on required input`);
    assert.doesNotMatch(body, /\bborder-left\b|\bborder-inline-start\b/i, `${selector.trim()} must not add a left accent bar`);
    assert.doesNotMatch(body, /inset\s+[1-9]\d*(?:px|rem|em|pt)\s+0\b|[1-9]\d*(?:px|rem|em|pt)\s+0\b[^;]*inset/i, `${selector.trim()} must not add a leading inset strip`);
  }
});

function createNewsletterEnv({
  siteKey = '',
  fetchImpl = null,
  turnstileToken = 'tok_test_123',
  scriptLoads = true,
  hasAbortTimeout = true,
} = {}) {
  const appendedScripts = [];
  const makeNode = (tag, extras = {}) => {
    const attributes = {};
    const listeners = {};
    const children = [];
    const node = {
      tagName: tag.toUpperCase(),
      attributes,
      listeners,
      children,
      parentNode: null,
      value: '',
      checked: false,
      disabled: false,
      hidden: false,
      setAttribute(k, v) { attributes[k] = String(v); },
      getAttribute(k) { return attributes[k] ?? null; },
      removeAttribute(k) { delete attributes[k]; },
      appendChild(child) {
        child.parentNode = this;
        children.push(child);
        return child;
      },
      removeChild(child) {
        const index = children.indexOf(child);
        if (index !== -1) children.splice(index, 1);
        child.parentNode = null;
        return child;
      },
      addEventListener(type, fn) {
        if (!listeners[type]) listeners[type] = [];
        listeners[type].push(fn);
      },
      emit(type, event = {}) {
        for (const fn of listeners[type] ?? []) fn.call(this, event);
      },
      focus() {},
      get textContent() {
        return children.map((child) => child.textContent ?? '').join('');
      },
      set textContent(value) {
        children.length = 0;
        const str = value == null ? '' : String(value);
        if (str) children.push({ nodeType: 3, textContent: str });
      },
    };
    const { textContent: initialText, ...rest } = extras;
    Object.assign(node, rest);
    if (initialText !== undefined) node.textContent = initialText;
    return node;
  };

  const emailInput = makeNode('input', { type: 'email' });
  const crossPromoInput = makeNode('input', { type: 'checkbox', name: 'crossPromo' });
  const submitButton = makeNode('button', { type: 'submit', textContent: 'Subscribe' });
  const container = makeNode('div', { hidden: true });
  const statusEl = makeNode('p');
  let resetFormCalls = 0;
  const form = makeNode('form', {
    dataset: {
      endpoint: 'https://updates.johnny4young.dev/api/subscribe',
      product: 'vitrine',
      lang: 'es',
      source: 'site',
      turnstileSiteKey: siteKey,
      msgSubmitting: es.updatesSubmitting,
      msgSuccess: es.updatesSuccess,
      msgInvalidEmail: es.updatesInvalidEmail,
      msgTurnstilePending: es.updatesTurnstilePending,
      msgUnavailable: es.updatesUnavailable,
      msgError: es.updatesError,
      msgRateLimited: es.updatesRateLimited,
      rssLabel: 'RSS',
    },
    reset() {
      resetFormCalls += 1;
      emailInput.value = '';
      crossPromoInput.checked = false;
    },
    querySelector(selector) {
      if (selector === 'input[type="email"]') return emailInput;
      if (selector === 'input[name="crossPromo"]') return crossPromoInput;
      if (selector === 'button[type="submit"]') return submitButton;
      if (selector === '[data-turnstile-container]') return container;
      if (selector === '[data-newsletter-status]') return statusEl;
      return null;
    },
  });

  let renderCalls = 0;
  let renderOptions = null;
  let resetCalls = 0;
  const windowObj = {};
  const head = makeNode('head');
  const origAppend = head.appendChild.bind(head);
  head.appendChild = (script) => {
    origAppend(script);
    appendedScripts.push(script);
    if (!scriptLoads) {
      if (typeof script.onerror === 'function') script.onerror();
      return script;
    }
    windowObj.turnstile = {
      render(_el, opts) {
        renderCalls += 1;
        renderOptions = opts;
        if (typeof opts.callback === 'function') opts.callback(turnstileToken);
        return 'widget-1';
      },
      getResponse() { return turnstileToken; },
      reset() { resetCalls += 1; },
    };
    if (typeof script.onload === 'function') script.onload();
    return script;
  };
  const documentObj = {
    body: { classList: { contains: () => false } },
    head,
    createElement(tag) { return makeNode(tag); },
    createTextNode(text) { return { nodeType: 3, textContent: text }; },
    querySelectorAll(selector) { return selector === '[data-newsletter-form]' ? [form] : []; },
  };

  const fetchCalls = [];
  const context = {
    window: windowObj,
    document: documentObj,
    AbortController,
    AbortSignal: hasAbortTimeout ? AbortSignal : {},
    setTimeout,
    clearTimeout,
    fetch: fetchImpl ?? (async (url, opts) => {
      fetchCalls.push({ url, opts });
      return { ok: true, status: 200 };
    }),
  };

  vm.runInNewContext(newsletterJs, context);
  const submit = () => {
    let prevented = false;
    form.emit('submit', { preventDefault() { prevented = true; } });
    return prevented;
  };
  return {
    form, emailInput, crossPromoInput, submitButton, container, statusEl, head,
    appendedScripts, fetchCalls, submit,
    get renderCalls() { return renderCalls; },
    get renderOptions() { return renderOptions; },
    get resetCalls() { return resetCalls; },
    get resetFormCalls() { return resetFormCalls; },
  };
}

test('newsletter.js falls back to localized RSS note when site key is empty without loading Turnstile', () => {
  const env = createNewsletterEnv({ siteKey: '' });
  assert.equal(env.appendedScripts.length, 0);

  env.form.emit('focusin');
  assert.equal(env.appendedScripts.length, 0, 'Must not load Turnstile when site key is empty');

  env.emailInput.value = 'reader@example.com';
  assert.equal(env.submit(), true);

  assert.equal(env.fetchCalls.length, 0);
  const link = env.statusEl.children.find((node) => node.tagName === 'A');
  assert.ok(link, 'Status note must include a clickable RSS link');
  assert.equal(link.href, '/rss.xml');
  assert.equal(env.statusEl.textContent, `${es.updatesUnavailable} RSS.`);
});

test('newsletter.js lazy-loads Turnstile only on form control interaction and submits expected JSON payload', async () => {
  const env = createNewsletterEnv({ siteKey: '0x4AAAAAA_test_key' });
  assert.equal(env.appendedScripts.length, 0, 'Zero third-party scripts on initial load');

  // Touching/scrolling over the form container must not load Turnstile.
  env.form.emit('pointerdown');
  assert.equal(env.appendedScripts.length, 0, 'Scrolling over the disclosure must not load Turnstile');

  env.form.emit('focusin');
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(env.appendedScripts.length, 1);
  assert.equal(
    env.appendedScripts[0].src,
    'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit',
  );
  assert.equal(env.renderCalls, 1);
  assert.equal(env.renderOptions.language, 'es', 'The widget follows the page locale');
  assert.equal(env.container.hidden, false);

  // Subsequent interactions must not inject a second Turnstile script.
  env.form.emit('focusin');
  assert.equal(env.appendedScripts.length, 1);

  env.emailInput.value = 'dev@example.com';
  env.crossPromoInput.checked = true;
  assert.equal(env.submit(), true);
  assert.equal(env.submitButton.disabled, true, 'Submit button disables while request is in flight');
  await new Promise((resolve) => setImmediate(resolve));
  await new Promise((resolve) => setImmediate(resolve));

  assert.equal(env.fetchCalls.length, 1);
  assert.equal(env.fetchCalls[0].url, 'https://updates.johnny4young.dev/api/subscribe');
  assert.equal(env.fetchCalls[0].opts.method, 'POST');
  assert.ok(env.fetchCalls[0].opts.signal instanceof AbortSignal, 'A hung endpoint must not leave the button stuck');
  assert.deepEqual(JSON.parse(env.fetchCalls[0].opts.body), {
    email: 'dev@example.com',
    product: 'vitrine',
    lang: 'es',
    crossPromo: true,
    source: 'site',
    turnstileToken: 'tok_test_123',
  });
  assert.equal(env.statusEl.attributes['data-state'], 'success');
  assert.equal(env.statusEl.textContent, es.updatesSuccess);
  assert.equal(env.resetFormCalls, 1, 'Successful submit resets the form cleanly');
  assert.equal(env.emailInput.value, '');
  assert.equal(env.crossPromoInput.checked, false);
  assert.equal(env.submitButton.disabled, false);
  assert.equal(env.resetCalls, 1);
});

test('newsletter.js offers RSS instead of an empty check when Turnstile cannot load or errors', async () => {
  const env = createNewsletterEnv({ siteKey: '0x4AAAAAA_test_key', scriptLoads: false });
  env.form.emit('focusin');
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(env.container.hidden, true, 'No empty widget slot after a failed load');
  assert.equal(env.head.children.length, 0, 'Failed Turnstile script tag is removed');

  // Focusing the submit button before submit must not clobber turnstileFailed.
  env.form.emit('focusin');
  env.emailInput.value = 'reader@example.com';
  assert.equal(env.submit(), true);
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(env.fetchCalls.length, 0);
  assert.equal(env.statusEl.attributes['data-state'], 'error');
  assert.equal(env.statusEl.textContent, `${es.updatesError} RSS.`);
  assert.ok(env.statusEl.children.some((node) => node.tagName === 'A' && node.href === '/rss.xml'));

  // Widget runtime error-callback surfaces error + RSS fallback and resets on retry.
  const runtimeErr = createNewsletterEnv({ siteKey: '0x4AAAAAA_test_key' });
  runtimeErr.form.emit('focusin');
  await new Promise((resolve) => setImmediate(resolve));
  runtimeErr.renderOptions['error-callback']();
  assert.equal(runtimeErr.statusEl.attributes['data-state'], 'error');
  assert.equal(runtimeErr.statusEl.textContent, `${es.updatesError} RSS.`);
  runtimeErr.emailInput.value = 'reader@example.com';
  assert.equal(runtimeErr.submit(), true);
  assert.equal(runtimeErr.resetCalls, 1, 'Submit after widget error resets the Turnstile widget');
  assert.equal(runtimeErr.fetchCalls.length, 0);
  runtimeErr.renderOptions.callback('tok_resolved');
  assert.equal(runtimeErr.statusEl.attributes['data-state'], undefined, 'A solved check clears its own error');

  runtimeErr.emailInput.value = 'not-an-email';
  runtimeErr.submit();
  runtimeErr.renderOptions.callback('tok_again');
  assert.equal(runtimeErr.statusEl.textContent, es.updatesInvalidEmail, 'A solved check keeps the field error');
});

test('newsletter.js explains Worker errors, recovers on network/JSON failures, and works without AbortSignal.timeout', async () => {
  const cases = [
    [400, { ok: false, error: 'invalid_email' }, es.updatesInvalidEmail],
    [400, { ok: false, error: 'turnstile_failed' }, es.updatesTurnstilePending],
    [429, { ok: false, error: 'rate_limited' }, es.updatesRateLimited],
    [502, { ok: false, error: 'email_delivery_failed' }, `${es.updatesError} RSS.`],
  ];
  for (const [status, body, expected] of cases) {
    const env = createNewsletterEnv({
      siteKey: '0x4AAAAAA_test_key',
      fetchImpl: async () => ({ ok: false, status, json: async () => body }),
    });
    env.form.emit('focusin');
    await new Promise((resolve) => setImmediate(resolve));
    env.emailInput.value = 'reader@example.com';
    assert.equal(env.submit(), true);
    for (let i = 0; i < 4; i += 1) await new Promise((resolve) => setImmediate(resolve));
    assert.ok(expected, `${body.error}: missing copy`);
    assert.equal(env.statusEl.textContent, expected, body.error);
    assert.equal(env.statusEl.attributes['data-state'], 'error', body.error);
    assert.equal(env.submitButton.disabled, false, `${body.error}: button re-enabled`);
    env.renderOptions.callback('tok_resolved');
    assert.equal(env.statusEl.textContent, expected, `${body.error}: a re-solved check keeps the request error`);
  }

  // Network rejection & missing AbortSignal.timeout still re-enable the button cleanly.
  const offline = createNewsletterEnv({
    siteKey: '0x4AAAAAA_test_key',
    hasAbortTimeout: false,
    fetchImpl: async () => { throw new TypeError('network down'); },
  });
  offline.form.emit('focusin');
  await new Promise((resolve) => setImmediate(resolve));
  offline.emailInput.value = 'reader@example.com';
  assert.equal(offline.submit(), true);
  for (let i = 0; i < 4; i += 1) await new Promise((resolve) => setImmediate(resolve));
  assert.equal(offline.submitButton.disabled, false);
  assert.equal(offline.statusEl.attributes['data-state'], 'error');
  assert.equal(offline.statusEl.textContent, `${es.updatesError} RSS.`);

  // Clearing a mistyped email clears aria-invalid.
  offline.emailInput.value = 'bad';
  offline.emailInput.emit('blur');
  assert.equal(offline.emailInput.getAttribute('aria-invalid'), 'true');
  offline.emailInput.value = '';
  offline.emailInput.emit('input');
  assert.equal(offline.emailInput.getAttribute('aria-invalid'), null);
});
