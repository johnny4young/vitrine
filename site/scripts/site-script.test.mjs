import assert from 'node:assert/strict';
import test from 'node:test';
import { loadSiteScript, loadSurfaceScript } from './site-script-harness.mjs';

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

test('surface appearance is Glass until it is turned off, then remembers Solid', () => {
  const storage = {};
  const header = loadSurfaceScript(storage);
  assert.equal(header.body.classList.contains('vitrine-solid'), false);
  assert.deepEqual(header.pressed(), ['true']);

  header.pick(0);
  assert.equal(header.body.classList.contains('vitrine-solid'), true);
  assert.deepEqual(header.pressed(), ['false']);
  assert.equal(storage['vitrine-landing-surface'], 'solid');

  const reloaded = loadSurfaceScript(storage);
  assert.equal(reloaded.body.classList.contains('vitrine-solid'), true);
  assert.deepEqual(reloaded.pressed(), ['false']);

  reloaded.pick(0);
  assert.equal(reloaded.body.classList.contains('vitrine-solid'), false);
  assert.equal(storage['vitrine-landing-surface'], 'glass');
});

test('header appearance script toggles and persists Light/Dark without site.js or cli-docs.js', () => {
  const storage = {};
  const header = loadSurfaceScript(storage);
  assert.equal(header.body.classList.contains('vitrine-dark'), false);
  assert.equal(header.light.attributes['aria-pressed'], 'true');
  assert.equal(header.dark.attributes['aria-pressed'], 'false');

  header.pickDark();
  assert.equal(header.body.classList.contains('vitrine-dark'), true);
  assert.equal(header.light.attributes['aria-pressed'], 'false');
  assert.equal(header.dark.attributes['aria-pressed'], 'true');
  assert.equal(storage['vitrine-landing-b-appearance'], 'dark');

  const reloaded = loadSurfaceScript(storage);
  assert.equal(reloaded.body.classList.contains('vitrine-dark'), true);
  assert.equal(reloaded.dark.attributes['aria-pressed'], 'true');

  reloaded.pickLight();
  assert.equal(reloaded.body.classList.contains('vitrine-dark'), false);
  assert.equal(storage['vitrine-landing-b-appearance'], 'light');
});
