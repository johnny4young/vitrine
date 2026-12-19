import type { APIRoute } from 'astro';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { releasedVersion } from '~/lib/project';
import { buildRssXml, parseChangelog, releasedOnly } from '~/lib/rss';

export const prerender = true;

export const GET: APIRoute = () => {
  const changelogPath = resolve(process.cwd(), '..', 'CHANGELOG.md');
  const markdown = readFileSync(changelogPath, 'utf8');
  const releases = releasedOnly(parseChangelog(markdown), releasedVersion).slice(0, 20);
  const xml = buildRssXml(releases);

  return new Response(xml, {
    headers: {
      'Content-Type': 'application/rss+xml; charset=utf-8',
    },
  });
};
