import type { APIRoute } from 'astro';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { buildRssXml, parseChangelog } from '~/lib/rss';

export const prerender = true;

export const GET: APIRoute = () => {
  const changelogPath = resolve(process.cwd(), '..', 'CHANGELOG.md');
  const markdown = readFileSync(changelogPath, 'utf8');
  const releases = parseChangelog(markdown).slice(0, 20);
  const xml = buildRssXml(releases);

  return new Response(xml, {
    headers: {
      'Content-Type': 'application/rss+xml; charset=utf-8',
    },
  });
};
