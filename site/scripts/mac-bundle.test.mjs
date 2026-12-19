import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { content } from '../src/i18n/content.ts';
import { parsePolarCheckoutUrl } from '../src/lib/checkout.ts';
import { validateLocalizedHomes } from './localization-contract.mjs';

const execFileAsync = promisify(execFile);
const siteRoot = fileURLToPath(new URL('..', import.meta.url));
const astroBin = join(siteRoot, 'node_modules', 'astro', 'bin', 'astro.mjs');
const TEST_BUNDLE_URL = 'https://buy.polar.sh/polar_cl_testbundle';

const [globalCss, deployWorkflow] = await Promise.all([
  readFile(new URL('../src/styles/global.css', import.meta.url), 'utf8'),
  readFile(new URL('../../.github/workflows/deploy-site.yml', import.meta.url), 'utf8'),
]);

async function buildIntoTempDir(bundleEnv, proEnv) {
  const outDir = await mkdtemp(join(tmpdir(), 'vitrine-site-bundle-'));
  const env = { ...process.env };
  if (bundleEnv === undefined) {
    delete env.PUBLIC_POLAR_CHECKOUT_MAC_BUNDLE;
  } else {
    env.PUBLIC_POLAR_CHECKOUT_MAC_BUNDLE = bundleEnv;
  }
  if (proEnv !== undefined) {
    env.PUBLIC_POLAR_CHECKOUT_PRO = proEnv;
  }
  try {
    await execFileAsync(process.execPath, [astroBin, 'build', '--outDir', outDir], {
      cwd: siteRoot,
      env,
    });
    const [english, spanish] = await Promise.all([
      readFile(join(outDir, 'index.html'), 'utf8'),
      readFile(join(outDir, 'es.html'), 'utf8'),
    ]);
    return { english, spanish };
  } finally {
    await rm(outDir, { recursive: true, force: true });
  }
}

test('parsePolarCheckoutUrl accepts only valid https://buy.polar.sh/... checkout URLs', () => {
  assert.equal(parsePolarCheckoutUrl(TEST_BUNDLE_URL), TEST_BUNDLE_URL);
  assert.equal(parsePolarCheckoutUrl(`  ${TEST_BUNDLE_URL}  `), TEST_BUNDLE_URL);
  assert.equal(
    parsePolarCheckoutUrl('https://buy.polar.sh/polar_cl_testbundle?discount=early'),
    'https://buy.polar.sh/polar_cl_testbundle?discount=early',
  );

  for (const invalid of [
    undefined,
    '',
    '   ',
    'http://buy.polar.sh/polar_cl_testbundle',
    'https://buy.polar.sh',
    'https://buy.polar.sh/',
    'https://buy.polar.sh///',
    'https://buy.polar.sh.evil.com/polar_cl_testbundle',
    'https://example.com/polar_cl_testbundle',
    'https://buy.polar.sh:8443/polar_cl_testbundle',
    'https://user:pass@buy.polar.sh/polar_cl_testbundle',
    'https://buy.polar.sh/polar_cl testbundle',
    'https://buy.polar.sh/polar_cl\n_testbundle',
    'javascript:alert(1)',
  ]) {
    assert.equal(parsePolarCheckoutUrl(invalid), '', `Expected rejection for ${JSON.stringify(invalid)}`);
  }
});

test('EN/ES content keys stay in parity and carry the bilingual Mac Local-First Suite copy', () => {
  assert.deepEqual(
    Object.keys(content.en.home).sort(),
    Object.keys(content.es.home).sort(),
    'EN and ES home copy keys must match',
  );
  assert.equal(content.en.home['pro.bundle.title'], 'Mac Local-First Suite');
  assert.equal(
    content.en.home['pro.bundle.desc'],
    'Gancho Pro + Vitrine PRO + Portavoz PRO — 3 perpetual licenses + 1 year of updates each.',
  );
  assert.equal(content.en.home['pro.bundle.window'], 'through March 15, 2027');
  assert.equal(content.en.home['pro.bundle.cta'], 'Get the 3-app bundle');

  assert.equal(content.es.home['pro.bundle.title'], 'Suite Mac Local-First');
  assert.equal(
    content.es.home['pro.bundle.desc'],
    'Gancho Pro + Vitrine PRO + Portavoz PRO — 3 licencias perpetuas + 1 año de actualizaciones cada una.',
  );
  assert.equal(content.es.home['pro.bundle.window'], 'hasta el 15 de marzo de 2027');
  assert.equal(content.es.home['pro.bundle.cta'], 'Obtener el bundle de 3 apps');
});

test('bundle callout styles use a full border with zero left accent bars', () => {
  const rules = [...globalCss.matchAll(/([^{}]+)\{([^{}]*)\}/g)]
    .filter(([, selector]) => /\.pro-bundle\b|\.pro-offers\b/.test(selector));
  assert.ok(rules.length > 0, 'Expected .pro-bundle CSS rules in global.css');

  const cardRule = rules.find(([, selector]) => selector.trim() === '.pro-bundle');
  assert.ok(cardRule, 'Expected .pro-bundle root rule');
  assert.match(cardRule[2], /\bborder:\s*1px solid var\(--border\)/, '.pro-bundle must use a full border');

  for (const [, selector, body] of rules) {
    assert.doesNotMatch(selector, /::before|::after/, `${selector.trim()} must not add a decorative pseudo-element strip`);
    assert.doesNotMatch(body, /\bborder-left\b|\bborder-inline-start\b/i, `${selector.trim()} must not add a left accent bar`);
    assert.doesNotMatch(
      body,
      /inset\s+[1-9]\d*(?:px|rem|em|pt)\s+0\b|[1-9]\d*(?:px|rem|em|pt)\s+0\b[^;]*inset/i,
      `${selector.trim()} must not add a leading inset strip`,
    );
  }
});

test('deploy-site workflow wires PUBLIC_POLAR_CHECKOUT_MAC_BUNDLE from repository variables', () => {
  assert.match(
    deployWorkflow,
    /PUBLIC_POLAR_CHECKOUT_MAC_BUNDLE:\s*\$\{\{\s*vars\.PUBLIC_POLAR_CHECKOUT_MAC_BUNDLE\s*\}\}/,
  );
});

test('default build omits the bundle callout when PUBLIC_POLAR_CHECKOUT_MAC_BUNDLE is unset or invalid', async () => {
  for (const bundleEnv of [undefined, '', 'https://example.com/not-polar']) {
    const { english, spanish } = await buildIntoTempDir(bundleEnv);
    validateLocalizedHomes(english, spanish);
    for (const [html, locale] of [[english, 'en'], [spanish, 'es']]) {
      assert.doesNotMatch(html, /data-mac-bundle/, `${locale}: bundle block must be omitted`);
      assert.doesNotMatch(html, /pro-bundle/, `${locale}: bundle classes must be omitted`);
      assert.doesNotMatch(html, /Mac Local-First Suite|Suite Mac Local-First/, `${locale}: bundle title must be omitted`);
      assert.doesNotMatch(html, /Get the 3-app bundle|Obtener el bundle de 3 apps/, `${locale}: bundle CTA must be omitted`);
      assert.doesNotMatch(html, /href=""/, `${locale}: must not emit empty href links`);
    }
  }
});

test('build with valid PUBLIC_POLAR_CHECKOUT_MAC_BUNDLE renders the bilingual bundle callout', async () => {
  const { english, spanish } = await buildIntoTempDir(TEST_BUNDLE_URL);
  validateLocalizedHomes(english, spanish);

  const cases = [
    [english, 'en', {
      title: 'Mac Local-First Suite',
      desc: 'Gancho Pro + Vitrine PRO + Portavoz PRO — 3 perpetual licenses + 1 year of updates each.',
      window: 'through March 15, 2027',
      cta: 'Get the 3-app bundle',
    }],
    [spanish, 'es', {
      title: 'Suite Mac Local-First',
      desc: 'Gancho Pro + Vitrine PRO + Portavoz PRO — 3 licencias perpetuas + 1 año de actualizaciones cada una.',
      window: 'hasta el 15 de marzo de 2027',
      cta: 'Obtener el bundle de 3 apps',
    }],
  ];

  for (const [html, locale, expected] of cases) {
    const proSection = html.match(/<section id="pro"[\s\S]*?<\/section>/)?.[0];
    assert.ok(proSection, `${locale}: missing #pro section`);
    const proCardIndex = proSection.indexOf('class="pro-card"');
    const bundleMatch = proSection.match(/<article class="pro-bundle" data-mac-bundle>[\s\S]*?<\/article>/);
    assert.ok(bundleMatch, `${locale}: bundle callout must render inside #pro`);
    assert.ok(proCardIndex >= 0 && bundleMatch.index > proCardIndex, `${locale}: bundle callout must appear directly below .pro-card`);

    const bundle = bundleMatch[0];
    assert.ok(bundle.includes(expected.title), `${locale}: missing bundle title`);
    assert.ok(bundle.includes(expected.desc), `${locale}: missing bundle description`);
    assert.ok(bundle.includes('$59'), `${locale}: missing $59 early adopter price`);
    assert.ok(bundle.includes('<del class="pro-bundle-was">$79</del>'), `${locale}: missing struck-through <del>$79</del>`);
    assert.ok(bundle.includes(expected.window), `${locale}: missing bundle promo window`);
    assert.ok(bundle.includes(`href="${TEST_BUNDLE_URL}"`), `${locale}: missing exact Polar checkout URL`);
    assert.ok(bundle.includes(`>${expected.cta}</a>`), `${locale}: missing localized bundle CTA`);
    assert.doesNotMatch(bundle, /border-left|border-inline-start/i, `${locale}: bundle markup must not inline a left accent bar`);
  }
});

test('build rejects non-Polar PUBLIC_POLAR_CHECKOUT_PRO in both Pro CTA and JSON-LD', async () => {
  const { english, spanish } = await buildIntoTempDir(undefined, 'https://example.com/not-polar');
  validateLocalizedHomes(english, spanish);
  for (const [html, locale] of [[english, 'en'], [spanish, 'es']]) {
    assert.doesNotMatch(html, /example\.com\/not-polar/, `${locale}: non-Polar Pro URL must be rejected`);
    assert.ok(html.includes('"url":"https://vitrineframe.app/#pro"'), `${locale}: JSON-LD offer must fall back to #pro`);
  }
});
