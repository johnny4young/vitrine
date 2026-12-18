import assert from 'node:assert/strict';
import { test } from 'node:test';
import { applyPublishedDownload, formatDownloadSize, publishedDownload } from '../public/scripts/release.js';

const release = {
  draft: false, prerelease: false, tag_name: 'v1.2.3',
  html_url: 'https://github.com/johnny4young/vitrine/releases/tag/v1.2.3',
  assets: [{ name: 'Vitrine-1.2.3.dmg', state: 'uploaded', size: 16419118,
    browser_download_url: 'https://github.com/johnny4young/vitrine/releases/download/v1.2.3/Vitrine-1.2.3.dmg' }],
};

test('uses a published stable release and its uploaded DMG, not the source version', () => {
  assert.deepEqual(publishedDownload(release), {
    version: 'v1.2.3',
    url: release.assets[0].browser_download_url,
    size: 16419118,
  });
});

test('rejects drafts, prereleases, malformed payloads and foreign release pages', () => {
  for (const input of [null, {}, { ...release, draft: true }, { ...release, prerelease: true },
    { ...release, tag_name: 'v1.2.4-beta' }, { ...release, html_url: 'javascript:alert(1)' },
    { ...release, html_url: release.html_url.replace('github.com', 'example.com') }]) {
    assert.equal(publishedDownload(input), null);
  }
});

test('missing, unfinished, empty or foreign assets fall back to the published release page', () => {
  const asset = release.assets[0];
  for (const assets of [null, [], [null], [{ ...asset, size: 0 }], [{ ...asset, size: -5 }],
    [{ ...asset, size: Number.NaN }], [{ ...asset, size: Number.POSITIVE_INFINITY }],
    [{ ...asset, size: '16419118' }], [{ ...asset, state: 'new' }],
    [{ ...asset, name: 'Vitrine-9.9.9.dmg' }], [{ ...asset, browser_download_url: 'javascript:alert(1)' }],
    [{ ...asset, browser_download_url: asset.browser_download_url.replace('github.com', 'example.com') }]]) {
    assert.deepEqual(publishedDownload({ ...release, assets }), {
      version: 'v1.2.3',
      url: release.html_url,
      size: null,
    });
  }
});

test('formatDownloadSize formats byte counts cleanly and rejects invalid inputs', () => {
  assert.equal(formatDownloadSize(16419118), '16.4 MB');
  assert.equal(formatDownloadSize(16_000_000), '16 MB');
  assert.equal(formatDownloadSize(1_500_000_000), '1.5 GB');
  assert.equal(formatDownloadSize(999_950_000), '1 GB');
  assert.equal(formatDownloadSize(999_949_999), '999.9 MB');
  assert.equal(formatDownloadSize(999_500), '1 MB');
  assert.equal(formatDownloadSize(999_499), '999 KB');
  assert.equal(formatDownloadSize(24_500), '25 KB');
  assert.equal(formatDownloadSize(999.5), '1 KB');
  assert.equal(formatDownloadSize(999.4), '999 B');
  assert.equal(formatDownloadSize(42), '42 B');
  assert.equal(formatDownloadSize(0.4), '1 B');
  for (const invalid of [null, undefined, 0, -1, Number.NaN, Number.POSITIVE_INFINITY, '16419118']) {
    assert.equal(formatDownloadSize(invalid), null);
  }
});

test('applyPublishedDownload hydrates version, links, and localized DMG size with clean fallback', () => {
  const versionEl = { textContent: 'release' };
  const downloadEl = { href: '/download' };
  const enSizeEl = { textContent: 'Signed DMG', dataset: { dmgFormat: '{size} DMG' } };
  const esSizeEl = { textContent: 'DMG firmado', dataset: { dmgFormat: 'DMG de {size}' } };
  const bareSizeEl = { textContent: 'DMG', dataset: {} };
  const root = {
    querySelectorAll(selector) {
      if (selector === '[data-version]') return [versionEl];
      if (selector === '[data-download]') return [downloadEl];
      if (selector === '[data-dmg-size]') return [enSizeEl, esSizeEl, bareSizeEl];
      return [];
    },
  };

  applyPublishedDownload(root, { version: 'v2.3.0', url: release.html_url, size: null });
  assert.equal(versionEl.textContent, 'v2.3.0');
  assert.equal(downloadEl.href, release.html_url);
  assert.equal(enSizeEl.textContent, 'Signed DMG');
  assert.equal(esSizeEl.textContent, 'DMG firmado');
  assert.equal(bareSizeEl.textContent, 'DMG');

  applyPublishedDownload(root, publishedDownload(release));
  assert.equal(versionEl.textContent, 'v1.2.3');
  assert.equal(downloadEl.href, release.assets[0].browser_download_url);
  assert.equal(enSizeEl.textContent, '16.4 MB DMG');
  assert.equal(esSizeEl.textContent, 'DMG de 16.4 MB');
  assert.equal(bareSizeEl.textContent, '16.4 MB');
});
