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
  const rgba = typeof color === 'string' ? parseColor(color) : color;
  assert.equal(rgba[3], 1, 'luminance() requires an opaque composited color');
  const rgb = rgba
    .slice(0, 3)
    .map((channel) => channel / 255)
    .map((v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
  return rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722;
}

function contrastRatio(fg, bg) {
  const bgColor = typeof bg === 'string' ? parseColor(bg) : bg;
  assert.equal(bgColor[3], 1, 'contrastRatio() requires an opaque composited background');
  const rawFg = typeof fg === 'string' ? parseColor(fg) : fg;
  const fgColor = rawFg[3] < 1 ? composite(rawFg, bgColor) : rawFg;
  const l1 = luminance(fgColor);
  const l2 = luminance(bgColor);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

function parseTopLevelRuleBlocks(css) {
  const clean = css.replace(/\/\*[\s\S]*?\*\//g, '');
  const blocks = [];
  let i = 0;
  while (i < clean.length) {
    const open = clean.indexOf('{', i);
    if (open === -1) break;
    const header = clean.slice(i, open).trim();
    let depth = 1;
    let j = open + 1;
    while (j < clean.length && depth > 0) {
      if (clean[j] === '{') depth += 1;
      else if (clean[j] === '}') depth -= 1;
      j += 1;
    }
    const body = clean.slice(open + 1, j - 1);
    if (!header.startsWith('@')) {
      blocks.push({ selector: header, body });
    }
    i = j;
  }
  return blocks;
}

function extractCssTokens(css, selectors) {
  const allowed = new Set(Array.isArray(selectors) ? selectors : [selectors]);
  const tokens = {};
  const matched = new Set();
  for (const { selector, body } of parseTopLevelRuleBlocks(css)) {
    const parts = selector.split(',').map((s) => s.trim());
    const hit = parts.find((part) => allowed.has(part));
    if (!hit) continue;
    matched.add(hit);
    for (const decl of body.matchAll(/(--[\w-]+)\s*:\s*([^;]+);/g)) {
      tokens[decl[1]] = decl[2].trim();
    }
  }
  for (const selector of allowed) {
    assert.ok(matched.has(selector), `Expected CSS token block for ${selector}`);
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
  const rootTokens = extractCssTokens(css, [':root']);
  const darkTokens = { ...rootTokens, ...extractCssTokens(css, ['body.vitrine-dark']) };
  const solidLightTokens = { ...rootTokens, ...extractCssTokens(css, ['body.vitrine-solid']) };
  const solidDarkTokens = {
    ...rootTokens,
    ...extractCssTokens(css, ['body.vitrine-dark', 'body.vitrine-solid']),
    ...extractCssTokens(css, ['body.vitrine-dark.vitrine-solid']),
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
