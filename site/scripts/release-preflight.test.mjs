import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { parsePolarCheckoutUrl } from '../src/lib/checkout.ts';

const release = await readFile(new URL('../../.github/workflows/release.yml', import.meta.url), 'utf8');
const pattern = /polar_checkout_pattern='([^']+)'/.exec(release)?.[1];

const urls = [
  'https://buy.polar.sh/polar_cl_example',
  'https://polar.sh/vitrine/checkout/example',
  'https://sandbox.polar.sh/example',
  'http://buy.polar.sh/example',
  'https://buy.polar.sh',
  'https://buy.polar.sh/',
  'https://buy.polar.sh/?a=1',
  'https://buy.polar.sh:8443/example',
  'https://user:pw@buy.polar.sh/example',
  'https://buy.polar.sh@evil.example/x',
  'https://buy.polar.sh.evil.example/x',
  'https://evil.example/buy.polar.sh/x',
  'https://buy.polar.sh/has space',
  'https://example.com/not-polar',
];

test('release preflight applies the same PRO checkout rule as the site', () => {
  assert.ok(pattern, 'release.yml must define polar_checkout_pattern');
  assert.match(
    release,
    /\[\[ "\$\{PUBLIC_POLAR_CHECKOUT_PRO\}" =~ \$\{polar_checkout_pattern\} \]\]/,
    'the preflight must test PUBLIC_POLAR_CHECKOUT_PRO against polar_checkout_pattern',
  );
  for (const url of urls) {
    const preflight = spawnSync('bash', ['-c', '[[ "$1" =~ $2 ]]', 'bash', url, pattern]).status === 0;
    assert.equal(preflight, parsePolarCheckoutUrl(url) !== '', `preflight and site disagree on ${url}`);
  }
});
