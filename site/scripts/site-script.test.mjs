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

test('surface appearance stays Solid until Glass is picked, then remembers it', () => {
  const storage = {};
  const bench = loadSiteScript({ storage });
  const pressed = () => bench.surfaces.map((chip) => chip.attributes['aria-pressed']);
  assert.equal(bench.body.classList.contains('vitrine-glass'), false);
  assert.deepEqual(pressed(), ['false', 'true']);

  bench.click('surfaces', bench.surfaces[0]);
  assert.equal(bench.body.classList.contains('vitrine-glass'), true);
  assert.deepEqual(pressed(), ['true', 'false']);
  assert.equal(storage['vitrine-landing-surface'], 'glass');

  const reloaded = loadSiteScript({ storage });
  assert.equal(reloaded.body.classList.contains('vitrine-glass'), true);
  assert.deepEqual(reloaded.surfaces.map((chip) => chip.attributes['aria-pressed']), ['true', 'false']);
});
