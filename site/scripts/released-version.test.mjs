import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { parseChangelog, releasedOnly } from '../src/lib/rss.ts';
import { resolveReleasedVersion } from '../src/lib/version.ts';
import { validateLocalizedHomes } from './localization-contract.mjs';

const execFileAsync = promisify(execFile);
const siteRoot = fileURLToPath(new URL('..', import.meta.url));
const astroBin = join(siteRoot, 'node_modules', 'astro', 'bin', 'astro.mjs');
const changelog = await readFile(new URL('../../CHANGELOG.md', import.meta.url), 'utf8');
const [newest, previous] = parseChangelog(changelog);

async function build(releasedVersion) {
  const outDir = await mkdtemp(join(tmpdir(), 'vitrine-site-released-'));
  try {
    await execFileAsync(process.execPath, [astroBin, 'build', '--outDir', outDir], {
      cwd: siteRoot,
      env: { ...process.env, SITE_RELEASED_VERSION: releasedVersion },
    });
    const read = (name) => readFile(join(outDir, name), 'utf8');
    const [english, spanish, rss] = await Promise.all([read('index.html'), read('es.html'), read('rss.xml')]);
    return { english, spanish, rss };
  } finally {
    await rm(outDir, { recursive: true, force: true });
  }
}

test('the released version falls back to project.yml and rejects anything but a shipped version', () => {
  assert.equal(resolveReleasedVersion(undefined, '2.3.0'), '2.3.0');
  assert.equal(resolveReleasedVersion('', '2.3.0'), '2.3.0');
  assert.equal(resolveReleasedVersion('2.2.0', '2.3.0'), '2.2.0');
  for (const invalid of ['v2.2.0', '2.2', 'latest', '2.4.0', '2.3.10']) {
    assert.throws(() => resolveReleasedVersion(invalid, '2.3.0'), invalid);
  }
});

test('RSS keeps only released sections', () => {
  const versions = releasedOnly(parseChangelog(changelog), previous.version).map((release) => release.version);
  assert.equal(versions[0], previous.version);
  assert.ok(!versions.includes(newest.version));
});

test('a build ahead of the newest release hides its highlights and version', async () => {
  const { english, spanish, rss } = await build(previous.version);
  validateLocalizedHomes(english, spanish);
  for (const [html, locale] of [[english, 'en'], [spanish, 'es']]) {
    assert.doesNotMatch(html, /id="whats-new"|#whats-new|data-release-version/, `${locale}: highlights must be hidden`);
    assert.match(html, new RegExp(`"softwareVersion":"${previous.version}"`), `${locale}: released version`);
  }
  assert.equal(rss.match(/<item>[\s\S]*?<title>([^<]+)<\/title>/)?.[1], `Vitrine ${previous.version}`);
  assert.ok(!rss.includes(`<title>Vitrine ${newest.version}</title>`), 'RSS must not list an unreleased version');
});

test('a build with an invalid released version fails', async () => {
  await assert.rejects(build('latest'));
});
