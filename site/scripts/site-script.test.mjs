import assert from 'node:assert/strict';
import test from 'node:test';
import { loadSiteScript } from './site-script-harness.mjs';

function copyButton(clipboard) {
  const site = loadSiteScript({ clipboard });
  site.element('copy-brew').dataset = { copiedLabel: 'Copiado', errorLabel: 'No se pudo copiar' };
  return { ...site, copy: () => site.click('copy-brew'), feedback: site.element('install-feedback') };
}

test('install copy feedback clears so a repeated copy is announced again', async () => {
  const { copy, feedback, timers } = copyButton({ writeText: () => Promise.resolve() });
  copy();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(feedback.textContent, 'Copiado');
  timers.splice(0).forEach((callback) => callback());
  assert.equal(feedback.textContent, '');
});

test('install copy failure is reported without the clipboard API', () => {
  const { copy, feedback } = copyButton(undefined);
  copy();
  assert.equal(feedback.textContent, 'No se pudo copiar');
});

test('demo video stays paused under Reduce Motion and plays only on click', () => {
  const { video, videoButton } = loadSiteScript({ reducedMotion: true, videoOptions: {} });
  assert.equal(video.controls, false);
  assert.equal(videoButton.hidden, false);
  assert.equal(video.playCalls, 0);
  assert.equal(video.paused, true);
  assert.equal(videoButton.classList.contains('paused'), true);
  assert.equal(videoButton.attributes['aria-label'], 'Play video');

  videoButton.emit('click');
  assert.equal(video.playCalls, 1);
  assert.equal(video.paused, false);
  assert.equal(videoButton.classList.contains('paused'), false);
  assert.equal(videoButton.attributes['aria-label'], 'Pause video');
});

test('demo video defers playback until visible and respects user pause', () => {
  const { video, videoButton, observed, intersect, mediaQuery } = loadSiteScript({
    reducedMotion: false, videoOptions: {}, withIntersectionObserver: true,
  });
  assert.deepEqual(observed, [video]);
  assert.equal(video.playCalls, 0);

  intersect(true);
  assert.equal(video.playCalls, 1);
  assert.equal(video.paused, false);

  // User pauses explicitly: scrolling out and back must not resume.
  videoButton.emit('click');
  assert.equal(video.paused, true);
  intersect(false);
  intersect(true);
  assert.equal(video.playCalls, 1);

  // User resumes explicitly, then Reduce Motion turns on and stops playback.
  videoButton.emit('click');
  assert.equal(video.paused, false);
  mediaQuery.setMatches(true);
  assert.equal(video.paused, true);
  assert.equal(videoButton.attributes['aria-label'], 'Play video');
});

test('rejected video.play() resets paused state so the toggle stays on Play', async () => {
  const { video, videoButton } = loadSiteScript({
    reducedMotion: true, videoOptions: { rejectPlay: true },
  });
  videoButton.emit('click');
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(video.paused, true);
  assert.equal(videoButton.classList.contains('paused'), true);
  assert.equal(videoButton.attributes['aria-label'], 'Play video');
});

test('appearance and surface switchers default to Light and Glass and toggle in one click', () => {
  const site = loadSiteScript();
  const [headerLight, headerDark, heroLight, heroDark] = site.schemeButtons;
  const [heroSolid, heroGlass, benchSolid, benchGlass] = site.surfaceButtons;

  assert.equal(site.body.classList.contains('vitrine-dark'), false);
  assert.equal(site.body.classList.contains('vitrine-solid'), false);
  assert.equal(site.metaScheme.attributes.content, 'light');
  assert.equal(heroLight.attributes['aria-pressed'], 'true');
  assert.equal(heroDark.attributes['aria-pressed'], 'false');
  assert.equal(heroGlass.attributes['aria-pressed'], 'true');
  assert.equal(heroSolid.attributes['aria-pressed'], 'false');
  assert.equal(benchGlass.attributes['aria-pressed'], 'true');

  heroDark.emit('click');
  assert.equal(site.body.classList.contains('vitrine-dark'), true);
  assert.equal(site.metaScheme.attributes.content, 'dark');
  assert.equal(site.storage.get('vitrine-landing-b-appearance'), 'dark');
  assert.equal(headerDark.attributes['aria-pressed'], 'true');
  assert.equal(headerLight.attributes['aria-pressed'], 'false');
  assert.equal(heroDark.attributes['aria-pressed'], 'true');
  assert.equal(heroDark.classList.contains('active'), true);

  heroSolid.emit('click');
  assert.equal(site.body.classList.contains('vitrine-solid'), true);
  assert.equal(site.storage.get('vitrine-landing-surface'), 'solid');
  assert.equal(heroSolid.attributes['aria-pressed'], 'true');
  assert.equal(benchSolid.attributes['aria-pressed'], 'true');
  assert.equal(heroGlass.attributes['aria-pressed'], 'false');
  assert.equal(benchGlass.attributes['aria-pressed'], 'false');

  benchGlass.emit('click');
  assert.equal(site.body.classList.contains('vitrine-solid'), false);
  assert.equal(site.storage.get('vitrine-landing-surface'), 'glass');
  assert.equal(heroGlass.attributes['aria-pressed'], 'true');
  assert.equal(benchGlass.attributes['aria-pressed'], 'true');

  headerLight.emit('click');
  assert.equal(site.body.classList.contains('vitrine-dark'), false);
  assert.equal(site.metaScheme.attributes.content, 'light');
  assert.equal(heroLight.attributes['aria-pressed'], 'true');
});

test('appearance and surface switchers restore stored values, sync storage events, and tolerate blocked storage', () => {
  const restored = loadSiteScript({
    initialStorage: {
      'vitrine-landing-b-appearance': 'dark',
      'vitrine-landing-surface': 'solid',
    },
  });
  assert.equal(restored.body.classList.contains('vitrine-dark'), true);
  assert.equal(restored.body.classList.contains('vitrine-solid'), true);
  assert.equal(restored.metaScheme.attributes.content, 'dark');
  assert.equal(restored.schemeButtons[3].attributes['aria-pressed'], 'true');
  assert.equal(restored.surfaceButtons[0].attributes['aria-pressed'], 'true');

  restored.emitStorage('unrelated-key', 'dark');
  assert.equal(restored.body.classList.contains('vitrine-dark'), true);
  assert.equal(restored.body.classList.contains('vitrine-solid'), true);

  restored.emitStorage('vitrine-landing-b-appearance', 'light');
  restored.emitStorage('vitrine-landing-surface', 'glass');
  assert.equal(restored.body.classList.contains('vitrine-dark'), false);
  assert.equal(restored.body.classList.contains('vitrine-solid'), false);
  assert.equal(restored.metaScheme.attributes.content, 'light');
  assert.equal(restored.schemeButtons[0].attributes['aria-pressed'], 'true');
  assert.equal(restored.schemeButtons[3].attributes['aria-pressed'], 'false');
  assert.equal(restored.surfaceButtons[1].attributes['aria-pressed'], 'true');
  assert.equal(restored.surfaceButtons[0].attributes['aria-pressed'], 'false');

  // localStorage.clear() emits key === null and resets both preferences to defaults.
  restored.schemeButtons[3].emit('click');
  restored.surfaceButtons[0].emit('click');
  restored.storage.clear();
  restored.emitStorage(null, null);
  assert.equal(restored.body.classList.contains('vitrine-dark'), false);
  assert.equal(restored.body.classList.contains('vitrine-solid'), false);
  assert.equal(restored.metaScheme.attributes.content, 'light');

  // BFCache restore re-reads stored preferences when persisted is true.
  restored.storage.set('vitrine-landing-b-appearance', 'dark');
  restored.storage.set('vitrine-landing-surface', 'solid');
  restored.emitPageShow(false);
  assert.equal(restored.body.classList.contains('vitrine-dark'), false);
  restored.emitPageShow(true);
  assert.equal(restored.body.classList.contains('vitrine-dark'), true);
  assert.equal(restored.body.classList.contains('vitrine-solid'), true);
  assert.equal(restored.metaScheme.attributes.content, 'dark');
  assert.equal(restored.schemeButtons[3].attributes['aria-pressed'], 'true');
  assert.equal(restored.surfaceButtons[0].attributes['aria-pressed'], 'true');

  const blocked = loadSiteScript({ throwStorage: true });
  blocked.schemeButtons[3].emit('click');
  blocked.surfaceButtons[0].emit('click');
  assert.equal(blocked.body.classList.contains('vitrine-dark'), true);
  assert.equal(blocked.body.classList.contains('vitrine-solid'), true);
});
