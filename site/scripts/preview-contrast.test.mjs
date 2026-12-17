import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { loadSiteScript } from './site-script-harness.mjs';

function parseColor(value) {
  const hex = value.trim().match(/^#([\da-f]{6})$/i);
  if (hex) {
    return [...hex[1].matchAll(/../g)].map(([pair]) => parseInt(pair, 16)).concat(1);
  }
  const rgba = value.trim().match(/^rgba?\(\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)(?:\s*,\s*([\d.]+))?\s*\)$/i);
  assert.ok(rgba, `Unsupported color token: ${value}`);
  return [Number(rgba[1]), Number(rgba[2]), Number(rgba[3]), rgba[4] === undefined ? 1 : Number(rgba[4])];
}

function composite(top, bottom) {
  const alpha = top[3];
  return [
    top[0] * alpha + bottom[0] * (1 - alpha),
    top[1] * alpha + bottom[1] * (1 - alpha),
    top[2] * alpha + bottom[2] * (1 - alpha),
    1,
  ];
}

function luminance(color) {
  const rgb = (typeof color === 'string' ? parseColor(color) : color)
    .slice(0, 3)
    .map((channel) => channel / 255)
    .map((v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
  return rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722;
}

function contrastRatio(fg, bg) {
  const l1 = luminance(fg);
  const l2 = luminance(bg);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

function extractCssTokens(css, selectorPattern) {
  const tokens = {};
  for (const match of css.matchAll(new RegExp(`^\\s*${selectorPattern}\\s*\\{([\\s\\S]*?)\\n\\s*\\}`, 'gm'))) {
    for (const decl of match[1].matchAll(/(--[\w-]+)\s*:\s*([^;]+);/g)) {
      tokens[decl[1]] = decl[2].trim();
    }
  }
  return tokens;
}

function resolveToken(tokens, value) {
  const visited = new Set();
  let current = value;
  while (/^var\((--[\w-]+)\)$/.test(current)) {
    const key = current.match(/^var\((--[\w-]+)\)$/)[1];
    assert.ok(!visited.has(key), `Circular CSS variable ${key}`);
    visited.add(key);
    assert.ok(tokens[key], `Missing CSS variable ${key}`);
    current = tokens[key];
  }
  return current;
}

for (const theme of ['one-dark', 'one-light', 'dracula']) {
  test(`preview filename keeps readable contrast after theme and snippet changes: ${theme}`, () => {
    const bench = loadSiteScript();
    bench.click('themes', bench.themes.find(e => e.dataset.theme === theme));
    for (const [index, name] of ['Counter.swift', 'api.ts', 'main.py'].entries()) {
      bench.click('langs', bench.langs[index]);
      assert.equal(bench.element('benchName').textContent, name);
      assert.match(bench.element('benchName').style.color, /^#[\da-f]{6}$/i);
      assert.match(bench.element('benchCard').style.background, /^#[\da-f]{6}$/i);
      assert.ok(contrastRatio(bench.element('benchName').style.color, bench.element('benchCard').style.background) >= 4.5);
      assert.equal(bench.element('benchName').style.color, bench.element('benchCode').style.color);
    }
  });
}

test('all four appearance combinations (Light/Dark × Solid/Glass) maintain WCAG AA contrast', async () => {
  const css = await readFile(new URL('../src/styles/global.css', import.meta.url), 'utf8');
  const rootTokens = extractCssTokens(css, ':root');
  const darkTokens = { ...rootTokens, ...extractCssTokens(css, 'body\\.vitrine-dark') };
  const solidLightTokens = { ...rootTokens, ...extractCssTokens(css, 'body\\.vitrine-solid') };
  const solidDarkTokens = {
    ...darkTokens,
    ...extractCssTokens(css, 'body\\.vitrine-solid'),
    ...extractCssTokens(css, 'body\\.vitrine-dark\\.vitrine-solid'),
  };

  const modes = [
    {
      name: 'light-glass',
      tokens: rootTokens,
      backdrops: ['#eef0f5', composite(parseColor('rgba(6, 182, 212, 0.16)'), parseColor('#f5f6fb'))],
    },
    { name: 'light-solid', tokens: solidLightTokens, backdrops: ['#f6f7fb'] },
    {
      name: 'dark-glass',
      tokens: darkTokens,
      backdrops: ['#14151c', composite(parseColor('rgba(124, 140, 255, 0.25)'), parseColor('#0e0f15'))],
    },
    { name: 'dark-solid', tokens: solidDarkTokens, backdrops: ['#0e0f15'] },
  ];

  for (const { name, tokens, backdrops } of modes) {
    for (const backdrop of backdrops) {
      const surface = composite(
        parseColor(resolveToken(tokens, tokens['--chrome-surface'])),
        typeof backdrop === 'string' ? parseColor(backdrop) : backdrop,
      );
      for (const fgToken of ['--text-primary', '--text-secondary', '--text-tertiary', '--accent']) {
        const ratio = contrastRatio(parseColor(resolveToken(tokens, tokens[fgToken])), surface);
        assert.ok(ratio >= 4.5, `${name}: ${fgToken} on --chrome-surface measured ${ratio.toFixed(2)}:1 (< 4.5:1)`);
      }

      const activePillRatio = contrastRatio(parseColor(resolveToken(tokens, tokens['--accent'])), surface);
      assert.ok(activePillRatio >= 3.0, `${name}: active pill --accent vs --chrome-surface measured ${activePillRatio.toFixed(2)}:1`);
    }

    const accent = parseColor(resolveToken(tokens, tokens['--accent']));
    const accentContrast = parseColor(resolveToken(tokens, tokens['--accent-contrast']));
    const activeTextRatio = contrastRatio(accentContrast, accent);
    assert.ok(activeTextRatio >= 4.5, `${name}: --accent-contrast on --accent measured ${activeTextRatio.toFixed(2)}:1`);

    // Hero salon code windows over brightest gradient stops in both Glass and Solid.
    for (const stop of ['#f09819', '#06b6d4', '#38ef7d']) {
      const winBg = composite(parseColor(resolveToken(tokens, tokens['--win-bg'])), parseColor(stop));
      const codeRatio = contrastRatio('#c8cad6', winBg);
      const fnameRatio = contrastRatio(composite(parseColor('rgba(255,255,255,0.78)'), winBg), winBg);
      assert.ok(codeRatio >= 4.5, `${name}: hero code on ${stop} measured ${codeRatio.toFixed(2)}:1`);
      assert.ok(fnameRatio >= 4.5, `${name}: hero filename on ${stop} measured ${fnameRatio.toFixed(2)}:1`);
    }
  }
});
