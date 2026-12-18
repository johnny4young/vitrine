/**
 * Accepts only an HTTPS Polar checkout URL on buy.polar.sh with a non-empty
 * path (rejecting custom ports, embedded credentials, and whitespace).
 */
export function parsePolarCheckoutUrl(raw: string | undefined): string {
  const value = (raw ?? '').trim();
  if (!value || /\s/.test(value)) return '';
  let parsed: URL;
  try {
    parsed = new URL(value);
  } catch {
    return '';
  }
  if (
    parsed.protocol !== 'https:' ||
    parsed.hostname !== 'buy.polar.sh' ||
    parsed.port !== '' ||
    parsed.username !== '' ||
    parsed.password !== '' ||
    parsed.pathname.replace(/^\/+/, '').length === 0
  ) {
    return '';
  }
  return parsed.href;
}
