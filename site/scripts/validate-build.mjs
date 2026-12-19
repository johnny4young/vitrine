import { validateLocalizedHomes, validateLanguageLinks } from './localization-contract.mjs';
import { parsePolarCheckoutUrl } from '../src/lib/checkout.ts';
import { readFile, stat } from 'node:fs/promises';
import { join, resolve } from 'node:path';

const root = new URL('../dist/', import.meta.url);

async function read(relative) {
  return readFile(new URL(relative, root), 'utf8');
}

function requireText(source, expected, label) {
  if (!source.includes(expected)) {
    throw new Error(`${label}: missing ${expected}`);
  }
}

function requireAbsent(source, unexpected, label) {
  if (source.includes(unexpected)) {
    throw new Error(`${label}: must not include ${unexpected}`);
  }
}

async function requireMissing(relative) {
  try {
    await stat(join(root.pathname, relative));
  } catch (error) {
    if (error.code === 'ENOENT') return;
    throw error;
  }
  throw new Error(`Static output must not contain ${relative}`);
}

const english = await read('index.html');
const spanish = await read('es.html');
requireText(spanish, 'Pon tu código', 'Spanish static hero');
requireAbsent(spanish, 'Put your code', 'Spanish static hero');
const cli = await read('cli.html');
const spanishCli = await read('es/cli.html');
validateLocalizedHomes(english, spanish);
for (const [html, page, locale] of [[english, 'home', 'en'], [spanish, 'home', 'es'], [cli, 'cli', 'en'], [spanishCli, 'cli', 'es']]) {
  validateLanguageLinks(html, page, locale);
}
const download = await read('download.html');
const notFound = await read('404.html');
const robots = await read('robots.txt');
const headers = await read('_headers');
const rss = await read('rss.xml');
const siteScript = await readFile(new URL('../public/scripts/site.js', import.meta.url), 'utf8');
const newsletterScript = await read('scripts/newsletter.js');
const projectSpec = await readFile(resolve(process.cwd(), '..', 'project.yml'), 'utf8');
const readme = await readFile(resolve(process.cwd(), '..', 'README.md'), 'utf8');
const cliUsage = await readFile(
  resolve(process.cwd(), '..', 'Vitrine', 'CLI', 'CLIUsage.swift'),
  'utf8',
);
const cliSchema = await readFile(
  resolve(process.cwd(), '..', 'Vitrine', 'CLI', 'CLIArgumentSchema.swift'),
  'utf8',
);
const version = projectSpec.match(/^\s*MARKETING_VERSION:\s*"?([0-9]+\.[0-9]+\.[0-9]+)"?\s*$/m)?.[1];

if (!version) {
  throw new Error('Could not read MARKETING_VERSION from project.yml.');
}

requireText(english, '<html lang="en"', 'English route');
requireText(spanish, '<html lang="es"', 'Spanish route');
requireText(english, 'hreflang="es"', 'English alternate language');
requireText(spanish, 'hreflang="en"', 'Spanish alternate language');
requireText(cli, '<html lang="en"', 'English CLI route');
requireText(spanishCli, '<html lang="es"', 'Spanish CLI route');
requireText(cli, 'href="https://vitrineframe.app/cli"', 'English CLI canonical');
requireText(cli, 'hreflang="es" href="https://vitrineframe.app/es/cli"', 'CLI Spanish alternate');
requireText(spanishCli, 'hreflang="en" href="https://vitrineframe.app/cli"', 'CLI English alternate');
requireText(cli, 'id="cli-search"', 'Searchable CLI reference');
requireText(cli, 'data-search-card', 'Searchable CLI entries');
requireText(cli, 'src="/screenshots/workspace-recipe-cli.png"', 'CLI visual evidence');
requireText(cli, 'src="/scripts/cli-docs.js"', 'CLI interactions');
requireText(spanishCli, 'Problemas frecuentes y soluciones', 'Spanish CLI troubleshooting');
requireText(english, 'application/ld+json', 'English structured data');
requireText(spanish, 'application/ld+json', 'Spanish structured data');
requireText(english, `"softwareVersion":"${version}"`, 'Project version sync');
requireText(english, '"operatingSystem":"macOS 26 Tahoe or later"', 'Tahoe metadata floor');
requireText(english, '"processorRequirements":"Apple silicon"', 'Apple silicon metadata');
requireText(english, 'macOS 26+ on Apple silicon', 'English deployment floor');
requireText(english, 'Native Swift ·', 'English native Swift positioning');
requireText(english, 'local rendering, zero cloud uploads', 'English scoped zero cloud uploads claim');
requireAbsent(english, '&amp;amp;', 'English double-escaped entity');
requireText(english, 'id="bench"', 'Style bench');
requireText(english, 'id="appearance-switcher"', 'Hero appearance switcher');
requireText(spanish, 'id="appearance-switcher"', 'Spanish hero appearance switcher');
requireText(english, 'id="surfaces"', 'Style bench surface switcher');
requireText(spanish, 'id="surfaces"', 'Spanish style bench surface switcher');
for (const [html, label] of [[english, 'English'], [spanish, 'Spanish']]) {
  requireText(html, '<meta name="color-scheme" content="light">', `${label} color-scheme meta`);
  for (const attr of ['data-scheme="light"', 'data-scheme="dark"', 'data-surface="solid"', 'data-surface="glass"']) {
    const count = [...html.matchAll(new RegExp(attr.replace(/"/g, '\\"'), 'g'))].length;
    if (count !== 2) {
      throw new Error(`${label} switcher ${attr}: expected 2 occurrences, found ${count}`);
    }
  }
  const salonTag = html.match(/<div\b[^>]*\bclass="[^"]*\bsalon\b[^"]*"[^>]*>/);
  if (!salonTag) {
    throw new Error(`${label}: missing .salon wrapper`);
  }
  if (/\baria-hidden\s*=\s*"true"/i.test(salonTag[0])) {
    throw new Error(`${label}: appearance switcher must not sit inside aria-hidden`);
  }
}
for (const label of ['>Light<', '>Dark<', '>Solid<', '>Glass<']) {
  requireText(english, label, `English appearance label ${label}`);
}
for (const label of ['>Claro<', '>Oscuro<', '>Sólido<', '>Cristal<']) {
  requireText(spanish, label, `Spanish appearance label ${label}`);
}
requireText(english, 'class="salon"', 'Gallery hero');
requireText(english, 'id="responsive"', 'Responsive board');
requireText(english, 'id="whats-new"', 'Changelog section');
requireText(english, `data-release-version="${version}"`, 'Release highlights version sync');
requireText(english, 'Export .cast recordings as video.', 'Release highlight');
requireText(english, '33 syntax languages', 'Shipped language catalog claim');
requireText(english, 'DMG installs can enable the CLI from Settings.', 'CLI installation claim');
requireText(english, 'There is <strong>no expiring trial</strong>', 'No-expiry evaluation policy');
requireText(english, 'Perpetual PRO license + 1 year of included updates', 'English perpetual license and update policy');
requireText(english, 'optional renewal after 12 months', 'English optional renewal policy');
requireText(english, 'March 15, 2027', 'English Early Adopter window');
requireText(english, 'Homebrew and the signed, notarized DMG are the canonical channels.', 'Canonical distribution policy');
requireText(english, 'no Vitrine cloud renderer', 'Rendering privacy claim');
requireText(english, 'Pasted HTML is rendered offline', 'HTML rendering boundary');
requireText(english, 'src="/scripts/site.js"', 'English interactions');
requireText(spanish, 'src="/scripts/site.js"', 'Spanish interactions');
requireText(spanish, 'Exporta grabaciones .cast en video.', 'Spanish release highlight');
requireText(spanish, '33 lenguajes de sintaxis', 'Spanish language catalog claim');
requireText(spanish, 'puedes activar la CLI desde Ajustes', 'Spanish CLI installation claim');
requireText(spanish, 'No hay una prueba que caduque', 'Spanish no-expiry evaluation policy');
requireText(spanish, 'Licencia PRO perpetua + 1 año de actualizaciones incluidas', 'Spanish perpetual license and update policy');
requireText(spanish, 'renovación opcional después de 12 meses', 'Spanish optional renewal policy');
requireText(spanish, '15 de marzo de 2027', 'Spanish Early Adopter window');
const macBundleCheckoutUrl = parsePolarCheckoutUrl(process.env.PUBLIC_POLAR_CHECKOUT_MAC_BUNDLE);
if (macBundleCheckoutUrl) {
  requireText(english, 'data-mac-bundle', 'English bundle callout');
  requireText(spanish, 'data-mac-bundle', 'Spanish bundle callout');
  requireText(english, `href="${macBundleCheckoutUrl}"`, 'English bundle checkout URL');
  requireText(spanish, `href="${macBundleCheckoutUrl}"`, 'Spanish bundle checkout URL');
  requireText(english, 'Mac Local-First Suite', 'English bundle title');
  requireText(spanish, 'Suite Mac Local-First', 'Spanish bundle title');
  requireText(english, '<del class="pro-bundle-was">$79</del>', 'English bundle regular price');
  requireText(spanish, '<del class="pro-bundle-was">$79</del>', 'Spanish bundle regular price');
} else {
  requireAbsent(english, 'data-mac-bundle', 'English unconfigured bundle callout');
  requireAbsent(spanish, 'data-mac-bundle', 'Spanish unconfigured bundle callout');
  requireAbsent(english, 'Mac Local-First Suite', 'English unconfigured bundle title');
  requireAbsent(spanish, 'Suite Mac Local-First', 'Spanish unconfigured bundle title');
}
requireText(spanish, 'son los canales canónicos', 'Spanish canonical distribution policy');
requireText(spanish, 'macOS 26+ en Apple silicon', 'Spanish deployment floor');
requireText(spanish, 'Swift nativo ·', 'Spanish native Swift positioning');
requireText(spanish, 'renderizado local, sin envíos a la nube', 'Spanish scoped zero cloud uploads claim');
requireAbsent(spanish, '&amp;amp;', 'Spanish double-escaped entity');
for (const [html, label, format, fallback] of [
  [english, 'English', '{size} DMG', 'Signed DMG'],
  [spanish, 'Spanish', 'DMG de {size}', 'DMG firmado'],
]) {
  const hooks = [...html.matchAll(/<b\b[^>]*\bdata-dmg-size\b[^>]*>([^<]+)<\/b>/g)];
  if (hooks.length !== 2) {
    throw new Error(`${label} DMG size hooks: expected 2, found ${hooks.length}`);
  }
  for (const [tag, text] of hooks) {
    if (!tag.includes(`data-dmg-format="${format}"`) || !format.includes('{size}')) {
      throw new Error(`${label} DMG size hook missing format template ${format}: ${tag}`);
    }
    if (text !== fallback) {
      throw new Error(`${label} DMG size fallback mismatch: expected ${fallback}, found ${text}`);
    }
  }
}
requireAbsent(english, '2026 launch period', 'Stale English pricing window');
requireAbsent(spanish, 'periodo de lanzamiento de 2026', 'Stale Spanish pricing window');
requireAbsent(english, 'Early bird · 2026 only', 'Stale English pricing badge');
requireAbsent(spanish, 'Lanzamiento · solo 2026', 'Stale Spanish pricing badge');
requireAbsent(english, 'macOS 15+', 'Stale English deployment floor');
requireAbsent(spanish, 'macOS 15+', 'Stale Spanish deployment floor');
requireAbsent(english, '160+ languages', 'Stale language catalog claim');
requireAbsent(spanish, '160+ lenguajes', 'Stale Spanish language catalog claim');
requireAbsent(english, 'fully local', 'Overbroad local-rendering claim');
requireAbsent(spanish, 'todo local', 'Overbroad Spanish local-rendering claim');
requireText(readme, '33 syntax languages', 'README language catalog claim');
requireText(readme, 'does **not** add it to your', 'README DMG CLI claim');
requireText(readme, 'Basic `vgrab <command>` terminal capture is **free**', 'README free vgrab claim');
requireText(readme, 'direct-download PRO license', 'README advanced CLI licensing claim');
requireText(readme, 'There is **no expiring trial**', 'README no-expiry evaluation policy');
requireText(readme, 'Homebrew and the signed, notarized DMG are', 'README canonical distribution policy');
requireText(readme, 'https://vitrineframe.app/cli', 'README CLI documentation route');
requireAbsent(readme, '160+ languages', 'README stale language catalog claim');
requireAbsent(siteScript, 'data-i18n', 'No runtime translation pass');
requireAbsent(siteScript, 'document.documentElement.lang =', 'Locale is determined by the route');
requireAbsent(siteScript, 'raw.githubusercontent.com', 'Static release highlights');
requireText(headers, "connect-src 'self' https://api.github.com https://updates.johnny4young.dev;", 'Website connection policy');
requireText(headers, "script-src 'self' 'unsafe-inline' https://challenges.cloudflare.com;", 'Website script policy');
requireText(headers, 'frame-src https://challenges.cloudflare.com;', 'Website frame policy');
requireText(headers, 'Content-Type: application/rss+xml; charset=utf-8', 'RSS MIME header');
requireAbsent(headers, 'raw.githubusercontent.com', 'Website connection policy');
const siteWideHeaders = headers.split(/\n\s*\n/).find((block) => block.startsWith('/*\n')) ?? '';
requireText(siteWideHeaders, 'Permissions-Policy:', 'Site-wide Permissions-Policy');
requireText(rss, '<?xml version="1.0" encoding="UTF-8"?>', 'RSS XML declaration');
requireText(rss, '<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom">', 'RSS 2.0 root element');
requireText(rss, 'href="https://vitrineframe.app/rss.xml"', 'RSS atom self link');
const firstRssTitle = rss.match(/<item>[\s\S]*?<title>([^<]+)<\/title>/)?.[1];
if (firstRssTitle !== `Vitrine ${version}`) {
  throw new Error(`RSS latest release sync: expected Vitrine ${version}, found ${firstRssTitle}`);
}
if (/<title>[^<]*Unreleased[^<]*<\/title>/i.test(rss)) {
  throw new Error('RSS excludes Unreleased: found Unreleased item title');
}
for (const [html, label] of [[english, 'English'], [spanish, 'Spanish'], [cli, 'English CLI'], [spanishCli, 'Spanish CLI']]) {
  requireText(html, '<link rel="alternate" type="application/rss+xml" title="Vitrine Releases" href="/rss.xml">', `${label} RSS autodiscovery link`);
  if (!/<footer\b[\s\S]*?<a\b[^>]*\bhref="\/rss\.xml"/.test(html)) {
    throw new Error(`${label} RSS footer link: missing <a href="/rss.xml"> inside <footer>`);
  }
  requireText(html, 'src="/scripts/newsletter.js"', `${label} newsletter script`);
  requireAbsent(html, 'challenges.cloudflare.com', `${label} must lazy-load Turnstile on interaction`);
}
requireText(english, 'data-product="vitrine"', 'English newsletter product');
requireText(english, 'data-lang="en"', 'English newsletter locale');
requireText(english, 'Also notify me when new apps launch', 'English newsletter cross-promo');
requireText(english, '>Subscribe</button>', 'English newsletter submit');
requireText(spanish, 'data-product="vitrine"', 'Spanish newsletter product');
requireText(spanish, 'data-lang="es"', 'Spanish newsletter locale');
requireText(spanish, 'También avísame cuando lance nuevas apps', 'Spanish newsletter cross-promo');
requireText(spanish, '>Suscribirme</button>', 'Spanish newsletter submit');
requireAbsent(download, 'src="/scripts/site.js"', 'Download route');
for (const [html, label] of [[english, 'English'], [spanish, 'Spanish'], [download, 'Download route']]) {
  requireText(html, "from '/scripts/release.js'", `${label} release lookup`);
}
requireAbsent(notFound, 'src="/scripts/site.js"', '404 route');
requireText(notFound, 'noindex', '404 crawl policy');
requireText(robots, 'sitemap-index.xml', 'robots sitemap');

try {
  Function(siteScript);
} catch (error) {
  throw new Error(`site.js must parse as valid JavaScript: ${error.message}`);
}

try {
  Function(newsletterScript);
} catch (error) {
  throw new Error(`newsletter.js must parse as valid JavaScript: ${error.message}`);
}

const packageJson = JSON.parse(await readFile(new URL('../package.json', import.meta.url), 'utf8'));
const dependencyNames = Object.keys({
  ...packageJson.dependencies,
  ...packageJson.devDependencies,
});
if (dependencyNames.some((name) => name === 'react' || name.startsWith('@astrojs/react')) ) {
  throw new Error('The static site must not depend on React.');
}

const png = await readFile(new URL('../public/og-card.png', import.meta.url));
if (png.toString('ascii', 1, 4) !== 'PNG') {
  throw new Error('og-card.png is not a PNG.');
}
const width = png.readUInt32BE(16);
const height = png.readUInt32BE(20);
if (width !== 1200 || height !== 630) {
  throw new Error(`og-card.png must be 1200x630, found ${width}x${height}.`);
}

const schemaSynopses = [...cliSchema.matchAll(/synopsis:\s*"([^"]+)"/g)].map((match) => match[1]);
const documentedFlags = new Set([
  ...[...cliUsage.matchAll(/(?<![A-Za-z0-9])(--[a-z][a-z-]*|-[oqeh])(?=[\s,/<])/g)].map(
    (match) => match[1],
  ),
  ...schemaSynopses.flatMap((synopsis) => [...synopsis.matchAll(/--[a-z][a-z-]*/g)].map((m) => m[0])),
]);
for (const flag of documentedFlags) {
  requireText(cli, flag, `CLI option reference ${flag}`);
  requireText(spanishCli, flag, `Spanish CLI option reference ${flag}`);
}

for (const command of ['render', 'multi-size', 'steps', 'batch', 'recipe', 'list', 'version', 'shell-init', 'mcp']) {
  requireText(cli, `>${command}<`, `CLI command ${command}`);
}

const raySo = await read('compare/ray-so.html');
const spanishRaySo = await read('es/compare/ray-so.html');
requireAbsent(raySo, '(⌘⇧S)', 'Ray.so comparison page');
requireAbsent(spanishRaySo, '(⌘⇧S)', 'Spanish Ray.so comparison page');
requireText(raySo, 'src="/scripts/appearance.js"', 'Compare page appearance script');
requireText(spanishRaySo, 'src="/scripts/appearance.js"', 'Spanish compare page appearance script');
const appearanceScript = await read('scripts/appearance.js');
try {
  Function(appearanceScript);
} catch (error) {
  throw new Error(`appearance.js must parse as valid JavaScript: ${error.message}`);
}

for (const required of [
  'rss.xml',
  'scripts/newsletter.js',
  'sitemap-index.xml',
  'sitemap-0.xml',
  'es.html',
  'cli.html',
  'es/cli.html',
  'download.html',
  'compare/carbon.html',
  'compare/freeze.html',
  'compare/ray-so.html',
  'es/compare/carbon.html',
  'es/compare/freeze.html',
  'es/compare/ray-so.html',
]) {
  await stat(join(root.pathname, required));
}
await requireMissing('es/index.html');
await requireMissing('download/index.html');

const internalLinks = [...[english, spanish, cli, spanishCli, download].join('').matchAll(/href="(\/[^"]*)"/g)].map((match) => match[1]);
for (const href of internalLinks) {
  if (href.startsWith('/#') || href === '/') continue;
  const pathname = href.split('#')[0].replace(/^\//, '');
  const target = pathname.includes('.') ? pathname : `${pathname}.html`;
  await stat(join(root.pathname, target));
}

console.log('✓ site build, metadata, crawl files, links, and social card validated');
