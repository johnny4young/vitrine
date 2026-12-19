import { compareVersions } from './version.ts';

export interface ChangelogBullet {
  section: string;
  text: string;
}

export interface ChangelogRelease {
  version: string;
  date: string;
  pubDate: string;
  link: string;
  bullets: ChangelogBullet[];
}

const RELEASE_HEADING = /^## \[([^\]]+)\](?:\s*-\s*(\d{4}-\d{2}-\d{2}))?\s*$/;
const SECTION_HEADING = /^###\s+(.+?)\s*$/;
const BULLET_LINE = /^[-*]\s+(.+?)\s*$/;
const LINK_DEFINITION = /^\[[^\]]+\]:\s*https?:\/\//;
const STANDALONE_IMAGE = /^\s*!\[[^\]]*\]\([^)]+\)\s*$/;
const ILLEGAL_XML_CONTROL = /[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g;

export function escapeXml(value: string): string {
  return value
    .replace(ILLEGAL_XML_CONTROL, '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

// A link label may hold an image, so `[![alt](src)](href)` is one match.
const INLINE_MARKDOWN =
  /`([^`]+)`|!\[([^\]]*)\]\([^)]+\)|\[((?:!\[[^\]]*\]\([^)]+\)|[^\]])+)\]\([^)]+\)|\*\*([^*]+)\*\*|__([^_]+)__/g;

function stripInlineMarkdown(text: string): string {
  return text.replace(INLINE_MARKDOWN, (_, code, img, link, boldA, boldB) =>
    code ?? img ?? stripInlineMarkdown(link ?? boldA ?? boldB ?? ''),
  );
}

function cleanMarkdownInline(text: string): string {
  return stripInlineMarkdown(text).replace(/\s+/g, ' ').trim();
}

function toRfc822UtcDate(isoDate: string): string | null {
  const match = isoDate.match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!match) return null;
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const date = new Date(Date.UTC(year, month - 1, day, 0, 0, 0));
  if (
    date.getUTCFullYear() !== year ||
    date.getUTCMonth() !== month - 1 ||
    date.getUTCDate() !== day
  ) {
    return null;
  }
  return date.toUTCString();
}

export function parseChangelog(markdown: string): ChangelogRelease[] {
  const lines = markdown.split(/\r?\n/);
  const releases: ChangelogRelease[] = [];

  let current: ChangelogRelease | null = null;
  let currentSection = '';
  let activeBullet: ChangelogBullet | null = null;

  const flushBullet = () => {
    if (activeBullet) {
      activeBullet.text = cleanMarkdownInline(activeBullet.text);
      if (activeBullet.text && current) {
        current.bullets.push(activeBullet);
      }
      activeBullet = null;
    }
  };

  for (const rawLine of lines) {
    if (LINK_DEFINITION.test(rawLine)) {
      flushBullet();
      continue;
    }

    const releaseMatch = rawLine.match(RELEASE_HEADING);
    if (!releaseMatch && rawLine.startsWith('## ')) {
      throw new Error(`Unrecognized CHANGELOG heading: ${rawLine}`);
    }
    if (releaseMatch) {
      flushBullet();
      const version = releaseMatch[1].trim();
      const date = releaseMatch[2]?.trim() ?? '';
      currentSection = '';

      if (version.toLowerCase() === 'unreleased') {
        current = null;
        continue;
      }

      if (!date) {
        throw new Error(`CHANGELOG release [${version}] is missing a release date`);
      }

      const pubDate = toRfc822UtcDate(date);
      if (!pubDate) {
        throw new Error(`Invalid CHANGELOG release date for [${version}]: ${date}`);
      }

      current = {
        version,
        date,
        pubDate,
        link: `https://github.com/johnny4young/vitrine/releases/tag/v${encodeURIComponent(version)}`,
        bullets: [],
      };
      releases.push(current);
      continue;
    }

    if (!current) continue;

    const sectionMatch = rawLine.match(SECTION_HEADING);
    if (sectionMatch) {
      flushBullet();
      currentSection = sectionMatch[1].trim();
      continue;
    }

    if (STANDALONE_IMAGE.test(rawLine)) {
      continue;
    }

    const bulletMatch = rawLine.match(BULLET_LINE);
    if (bulletMatch) {
      flushBullet();
      activeBullet = {
        section: currentSection,
        text: bulletMatch[1],
      };
      continue;
    }

    if (activeBullet && /^\s+\S/.test(rawLine)) {
      activeBullet.text += ` ${rawLine.trim()}`;
      continue;
    }

    if (rawLine.trim() === '') {
      flushBullet();
    }
  }

  flushBullet();
  return releases;
}

export function formatReleaseDescription(release: ChangelogRelease): string {
  if (release.bullets.length === 0) {
    return `<p>Vitrine ${escapeXml(release.version)} release.</p>`;
  }

  let html = '';
  let lastSection: string | null = null;
  for (const bullet of release.bullets) {
    if (bullet.section !== lastSection) {
      if (lastSection !== null) html += '</ul>';
      if (bullet.section) html += `<h3>${escapeXml(bullet.section)}</h3>`;
      html += '<ul>';
      lastSection = bullet.section;
    }
    html += `<li>${escapeXml(bullet.text)}</li>`;
  }
  return `${html}</ul>`;
}

// A dated section lands with its version bump, before that release is public.
export function releasedOnly(releases: ChangelogRelease[], releasedVersion: string): ChangelogRelease[] {
  return releases.filter((release) => compareVersions(release.version, releasedVersion) <= 0);
}

export function buildRssXml(releases: ChangelogRelease[]): string {
  if (!Array.isArray(releases) || releases.length === 0) {
    throw new Error('Cannot generate RSS feed: 0 released versions parsed from CHANGELOG.md.');
  }

  const items = releases
    .map((release) => {
      const title = escapeXml(`Vitrine ${release.version}`);
      const link = escapeXml(release.link);
      const pubDate = escapeXml(release.pubDate);
      const description = formatReleaseDescription(release);
      return [
        '    <item>',
        `      <title>${title}</title>`,
        `      <link>${link}</link>`,
        `      <guid isPermaLink="true">${link}</guid>`,
        `      <pubDate>${pubDate}</pubDate>`,
        `      <description><![CDATA[${description}]]></description>`,
        '    </item>',
      ].join('\n');
    })
    .join('\n');

  return [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom">',
    '  <channel>',
    '    <title>Vitrine Releases</title>',
    '    <link>https://vitrineframe.app/</link>',
    '    <description>Release notes for Vitrine, the native macOS app for code and terminal captures.</description>',
    '    <language>en-us</language>',
    `    <lastBuildDate>${escapeXml(releases[0].pubDate)}</lastBuildDate>`,
    '    <atom:link href="https://vitrineframe.app/rss.xml" rel="self" type="application/rss+xml" />',
    items,
    '  </channel>',
    '</rss>',
    '',
  ].join('\n');
}
