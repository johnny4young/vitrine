import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const css = await readFile(new URL('../src/styles/global.css', import.meta.url), 'utf8');
const marker = '@media (prefers-reduced-motion: reduce) {';
const start = css.indexOf(marker);
const reduced = css.slice(start + marker.length, css.indexOf('\n  }', start));
const rules = (text) => [...text.matchAll(/([^{}]+)\{([^{}]*)\}/g)]
  .map(([, selector, body]) => ({ selector: selector.trim(), body }));

test('Reduce Motion neutralizes every hover and press transform', () => {
  assert.ok(start >= 0, 'Missing the Reduce Motion block');
  const motion = rules(css.slice(0, start))
    .filter(({ selector, body }) => /:(hover|active)\b/.test(selector) && /transform:\s*(?!none)/.test(body));
  assert.ok(motion.length > 0);
  for (const { selector } of motion) {
    assert.ok(rules(reduced).some((rule) => rule.selector.split(',').map((s) => s.trim()).includes(selector)
      && /transform:\s*none/.test(rule.body)), `${selector} still moves under Reduce Motion`);
  }
  assert.match(reduced, /html\s*\{\s*scroll-behavior:\s*auto;/);
});

test('CLI examples can shrink below their code width in narrow viewports', () => {
  assert.match(css, /\.cli-example\s*\{[^}]*\bmin-width:\s*0;/);
});

test('video toggle overrides the global focus ring for contrast over media', () => {
  const rule = rules(css.slice(0, start)).find(({ selector }) => selector === '.video-toggle:focus-visible');
  assert.ok(rule, 'Missing .video-toggle:focus-visible rule');
  assert.match(rule.body, /\boutline:/);
  assert.match(rule.body, /\bbox-shadow:/);
  assert.doesNotMatch(rule.body, /var\(--focus-ring\)/);
});

test('Windows stay Solid until Glass is picked, and under Reduce Transparency or Increase Contrast', () => {
  const solid = /\{\s*--glass-mix:\s*100%;\s*--glass-blur:\s*none;\s*\}/;
  assert.match(css, new RegExp(String.raw`\n  body\s*` + solid.source));
  assert.match(css, /body\.vitrine-glass\s*\{\s*--glass-mix:\s*\d+%;\s*--glass-blur:\s*blur\(/);
  assert.match(css, new RegExp(String.raw`@media \(prefers-reduced-transparency: reduce\), \(prefers-contrast: more\) \{\s*body\.vitrine-glass\s*` + solid.source));
  for (const selector of ['.frame .win', '.bench-card']) {
    const rule = rules(css).find((r) => r.selector === selector);
    assert.match(rule.body, /var\(--glass-mix\)/, `${selector} ignores the surface appearance`);
    assert.match(rule.body, /backdrop-filter:\s*var\(--glass-blur\)/, `${selector} ignores the surface appearance`);
  }
});
