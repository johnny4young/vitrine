import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { loadSiteScript } from './site-script-harness.mjs';

function luminance(hex) {
  assert.match(hex, /^#[\da-f]{6}$/i, 'the title must receive an explicit opaque theme color');
  const rgb = hex.slice(1).match(/../g).map(value => parseInt(value, 16) / 255)
    .map(v => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
  return rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722;
}

const css = await readFile(new URL('../src/styles/global.css', import.meta.url), 'utf8');
const glassMix = Number(css.match(/body\.vitrine-glass \{ --glass-mix: (\d+)%;/)[1]) / 100;
// Glass lets the stage show through the card; check it over the lightest and darkest stage.
const overStage = (hex, stage) => '#' + hex.slice(1).match(/../g)
  .map((value) => Math.round(parseInt(value, 16) * glassMix + stage * (1 - glassMix)).toString(16).padStart(2, '0')).join('');
const ratio = (a, b) => (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);

for (const theme of ['one-dark', 'one-light', 'dracula']) {
  test(`preview filename keeps readable contrast after theme and snippet changes: ${theme}`, () => {
    const bench = loadSiteScript();
    bench.click('themes', bench.themes.find(e => e.dataset.theme === theme));
    for (const [index, name] of ['Counter.swift', 'api.ts', 'main.py'].entries()) {
      bench.click('langs', bench.langs[index]);
      assert.equal(bench.element('benchName').textContent, name);
      const fg = luminance(bench.element('benchName').style.color);
      const card = bench.element('benchCard').style['--card-bg'];
      for (const bg of [card, overStage(card, 255), overStage(card, 0)]) assert.ok(ratio(fg, luminance(bg)) >= 4.5, bg);
      assert.equal(bench.element('benchName').style.color, bench.element('benchCode').style.color);
    }
  });
}
