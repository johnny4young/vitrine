export const latestReleasePage = 'https://github.com/johnny4young/vitrine/releases/latest';
const repository = '/johnny4young/vitrine';

function repositoryURL(value, path) {
  try {
    const url = new URL(value);
    return url.origin === 'https://github.com' && !url.username && !url.password
      && !url.search && !url.hash && url.pathname === path ? url.href : null;
  } catch {
    return null;
  }
}

// Decimal MB/KB matches Finder and Safari Downloads on macOS.
export function formatDownloadSize(bytes) {
  if (typeof bytes !== 'number' || !Number.isFinite(bytes) || bytes <= 0) return null;
  if (bytes >= 999_950_000) return `${(bytes / 1_000_000_000).toFixed(1).replace(/\.0$/, '')} GB`;
  if (bytes >= 999_500) return `${(bytes / 1_000_000).toFixed(1).replace(/\.0$/, '')} MB`;
  if (bytes >= 999.5) return `${Math.round(bytes / 1_000)} KB`;
  return `${Math.max(1, Math.round(bytes))} B`;
}

// Never infer a downloadable version from source metadata or a draft release.
export function publishedDownload(release) {
  if (!release || release.draft !== false || release.prerelease !== false
    || typeof release.tag_name !== 'string' || !/^v\d+\.\d+\.\d+$/.test(release.tag_name)) return null;
  const tag = release.tag_name;
  const page = repositoryURL(release.html_url, `${repository}/releases/tag/${tag}`);
  if (!page) return null;
  const asset = Array.isArray(release.assets) ? release.assets.find((candidate) =>
    candidate?.name === `Vitrine-${tag.slice(1)}.dmg` && candidate.state === 'uploaded'
    && typeof candidate.size === 'number' && Number.isFinite(candidate.size) && candidate.size > 0
    && repositoryURL(candidate.browser_download_url,
      `${repository}/releases/download/${tag}/${candidate.name}`)) : null;
  return {
    version: tag,
    url: asset?.browser_download_url ?? page,
    size: asset?.size ?? null,
  };
}

export function applyPublishedDownload(root, download) {
  if (!root || !download) return;
  const { version, url, size } = download;
  if (version) {
    root.querySelectorAll('[data-version]').forEach((element) => { element.textContent = version; });
  }
  if (url) {
    root.querySelectorAll('[data-download]').forEach((element) => { element.href = url; });
  }
  const formatted = formatDownloadSize(size);
  if (!formatted) return;
  root.querySelectorAll('[data-dmg-size]').forEach((element) => {
    const template = element.dataset?.dmgFormat;
    element.textContent = template?.includes('{size}')
      ? template.replace('{size}', formatted)
      : formatted;
  });
}

export async function fetchPublishedDownload() {
  const response = await fetch(`https://api.github.com/repos${repository}/releases/latest`, {
    headers: { Accept: 'application/vnd.github+json' }, signal: AbortSignal.timeout(5000),
  });
  if (!response.ok) throw new Error('Published release unavailable');
  const download = publishedDownload(await response.json());
  if (!download) throw new Error('Invalid published release');
  return download;
}
