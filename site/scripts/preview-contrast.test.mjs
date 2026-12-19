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

for (const theme of ['one-dark', 'one-light', 'dracula']) {
  test(`preview filename keeps readable contrast after theme and snippet changes: ${theme}`, () => {
    const bench = loadSiteScript();
    bench.click('themes', bench.themes.find(e => e.dataset.theme === theme));
    for (const [index, name] of ['Counter.swift', 'api.ts', 'main.py'].entries()) {
      bench.click('langs', bench.langs[index]);
      assert.equal(bench.element('benchName').textContent, name);
      const fg = luminance(bench.element('benchName').style.color);
      const bg = luminance(bench.element('benchCard').style.background);
      assert.ok((Math.max(fg, bg) + 0.05) / (Math.min(fg, bg) + 0.05) >= 4.5);
      assert.equal(bench.element('benchName').style.color, bench.element('benchCode').style.color);
    }
  });
}

const css = await readFile(new URL('../src/styles/global.css', import.meta.url), 'utf8');
const tokens = (name) => [...css.matchAll(new RegExp(String.raw`--${name}:\s*(#[\da-f]{6})`, 'gi'))].map((m) => m[1]);
const chromeMix = Number(css.match(/body\.vitrine-glass \{ --chrome-mix: (\d+)%;/)[1]) / 100;
const over = (hex, backdrop) => '#' + hex.slice(1).match(/../g)
  .map((v) => Math.round(parseInt(v, 16) * chromeMix + backdrop * (1 - chromeMix)).toString(16).padStart(2, '0')).join('');
const contrast = (a, b) => { const [x, y] = [luminance(a), luminance(b)]; return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };

// Light then dark tokens; Glass nav text is checked over the darkest and lightest page content.
for (const [mode, index] of [['light', 0], ['dark', 1]]) {
  test(`Glass nav text stays readable over any page content: ${mode}`, () => {
    const nav = tokens('window')[index];
    for (const text of [tokens('text-primary')[index], tokens('text-secondary')[index]]) {
      for (const backdrop of [0, 255]) {
        const bg = over(nav, backdrop);
        assert.ok(contrast(text, bg) >= 4.5, `${text} on ${bg}`);
      }
    }
    // The active link sits on its own opaque tint, so Glass never thins it.
    assert.match(css, /\.navlink\.active \{[^}]*color-mix\(in srgb, var\(--accent\) 11%, var\(--window\)\)/);
    const accent = tokens('accent')[index];
    const tint = '#' + accent.slice(1).match(/../g).map((v, i) => Math.round(parseInt(v, 16) * 0.11
      + parseInt(nav.slice(1 + i * 2, 3 + i * 2), 16) * 0.89).toString(16).padStart(2, '0')).join('');
    assert.ok(contrast(accent, tint) >= 4.5, `${accent} on ${tint}`);
  });
}
