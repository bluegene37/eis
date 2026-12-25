// Gene - Dec, 5, 2026: Shared security helpers for SSRF prevention, bounded JSON parsing,
// HMAC-SHA256 webhook signature verification, rate limiting, and sanitized HTTP 500 errors.
import type { SupabaseClient } from '@supabase/supabase-js';
import { errorResponse } from './cors.ts';

export class HttpSecurityError extends Error {
  readonly status: number;
  constructor(message: string, status = 400) {
    super(message);
    this.status = status;
  }
}

export function timingSafeEqualStr(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  if (ab.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < ab.length; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff === 0;
}

// Gene - Dec, 24, 2026: tighten SSRF host checks, add IPv6 CIDR + DNS resolution checks, and support fail-closed rate limiting
/*
function isPrivateOrBlockedHost(hostname: string): boolean {
  const h = hostname.trim().toLowerCase().replace(/^\[|\]$/g, '');
  if (!h) return true;
  if (
    h === 'localhost' ||
    h.endsWith('.localhost') ||
    h.endsWith('.local') ||
    h.endsWith('.internal') ||
    h === 'metadata' ||
    h === 'metadata.google.internal' ||
    h === '0.0.0.0' ||
    h === '::' ||
    h === '::1'
  ) {
    return true;
  }

  // IPv4 private, loopback, link-local, carrier-grade NAT, benchmark, and reserved ranges
  const ipv4Match = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(h);
  if (ipv4Match) {
    const a = Number(ipv4Match[1]);
    const b = Number(ipv4Match[2]);
    const c = Number(ipv4Match[3]);
    const d = Number(ipv4Match[4]);
    if (a > 255 || b > 255 || c > 255 || d > 255) return true;
    if (a === 10 || a === 127 || a === 0 || a >= 224) return true;
    if (a === 169 && b === 254) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 198 && (b === 18 || b === 19)) return true;
    if (a === 100 && b >= 64 && b <= 127) return true;
  }

  // Block IPv6-mapped IPv4, ULA, link-local fe80::/10, and multicast ff00::/8
  if (
    h.startsWith('::ffff:') ||
    h.startsWith('0:0:0:0:0:ffff:') ||
    h.startsWith('fc') ||
    h.startsWith('fd') ||
    /^fe[89ab][0-9a-f]:/i.test(h) ||
    h.startsWith('ff')
  ) {
    return true;
  }
  return false;
}
*/
function isPrivateOrBlockedHost(hostname: string): boolean {
  const h = hostname
    .trim()
    .toLowerCase()
    .replace(/^\[|\]$/g, '')
    .replace(/\.+$/, '');
  if (!h) return true;
  if (
    h === 'localhost' ||
    h.endsWith('.localhost') ||
    h.endsWith('.local') ||
    h.endsWith('.internal') ||
    h.endsWith('.nip.io') ||
    h.endsWith('.sslip.io') ||
    h.endsWith('.xip.io') ||
    h.endsWith('.localtest.me') ||
    h.endsWith('.lvh.me') ||
    h === 'metadata' ||
    h === 'metadata.google.internal' ||
    h === '0.0.0.0' ||
    h === '::' ||
    h === '::1' ||
    h === '0:0:0:0:0:0:0:0' ||
    h === '0:0:0:0:0:0:0:1'
  ) {
    return true;
  }

  // IPv4 private, loopback, link-local, CGNAT, documentation, benchmark, and reserved ranges
  const ipv4Match = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(h);
  if (ipv4Match) {
    const a = Number(ipv4Match[1]);
    const b = Number(ipv4Match[2]);
    const c = Number(ipv4Match[3]);
    const d = Number(ipv4Match[4]);
    if (a > 255 || b > 255 || c > 255 || d > 255) return true;
    if (a === 10 || a === 127 || a === 0 || a >= 224) return true;
    if (a === 169 && b === 254) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 192 && b === 0 && (c === 0 || c === 2)) return true;
    if (a === 198 && (b === 18 || b === 19)) return true;
    if (a === 198 && b === 51 && c === 100) return true;
    if (a === 203 && b === 0 && c === 113) return true;
    if (a === 100 && b >= 64 && b <= 127) return true;
  }

  // Block IPv6-mapped IPv4, NAT64, discard, ULA, link-local, site-local, and multicast
  if (
    h.startsWith('::ffff:') ||
    h.startsWith('0:0:0:0:0:ffff:') ||
    h.startsWith('64:ff9b:') ||
    h.startsWith('64:ff9b:1:') ||
    h.startsWith('100::') ||
    h.startsWith('fc') ||
    h.startsWith('fd') ||
    /^fe[89ab][0-9a-f]:/i.test(h) ||
    /^fe[cdef][0-9a-f]:/i.test(h) ||
    h.startsWith('ff')
  ) {
    return true;
  }
  return false;
}

function ipv4ToInt(ip: string): number | null {
  const m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(ip.trim());
  if (!m) return null;
  const parts = [Number(m[1]), Number(m[2]), Number(m[3]), Number(m[4])];
  if (parts.some((p) => p < 0 || p > 255)) return null;
  return (((parts[0] << 24) >>> 0) + (parts[1] << 16) + (parts[2] << 8) + parts[3]) >>> 0;
}

function normalizeClientIp(ip: string): string {
  const cleaned = ip.trim().toLowerCase().replace(/^\[|\]$/g, '');
  const mapped = /^(?:::ffff:|0:0:0:0:0:ffff:)(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})$/.exec(
    cleaned,
  );
  return mapped ? mapped[1] : cleaned;
}

function ipv6ToBigInt(rawIp: string): bigint | null {
  const ip = rawIp.trim().toLowerCase().replace(/^\[|\]$/g, '');
  if (!ip.includes(':')) return null;

  let working = ip;
  let embeddedIpv4Groups: number[] = [];
  const lastColon = working.lastIndexOf(':');
  const tail = working.slice(lastColon + 1);
  if (tail.includes('.')) {
    const v4 = ipv4ToInt(tail);
    if (v4 === null) return null;
    embeddedIpv4Groups = [(v4 >>> 16) & 0xffff, v4 & 0xffff];
    working = `${working.slice(0, lastColon)}:`;
    if (working.endsWith('::')) {
      // keep trailing double colon
    } else {
      working = working.slice(0, -1);
    }
  }

  const dblParts = working.split('::');
  if (dblParts.length > 2) return null;

  const parseGroups = (seg: string): number[] | null => {
    if (!seg) return [];
    const tokens = seg.split(':');
    const out: number[] = [];
    for (const t of tokens) {
      if (!/^[0-9a-f]{1,4}$/.test(t)) return null;
      out.push(parseInt(t, 16));
    }
    return out;
  };

  const left = parseGroups(dblParts[0] ?? '');
  const right = dblParts.length === 2 ? parseGroups(dblParts[1] ?? '') : [];
  if (!left || !right) return null;

  let groups: number[];
  if (dblParts.length === 2) {
    const missing = 8 - (left.length + right.length + embeddedIpv4Groups.length);
    if (missing < 0) return null;
    groups = [...left, ...new Array(missing).fill(0), ...right, ...embeddedIpv4Groups];
  } else {
    groups = [...left, ...embeddedIpv4Groups];
    if (groups.length !== 8) return null;
  }

  let acc = 0n;
  for (const g of groups) {
    acc = (acc << 16n) | BigInt(g);
  }
  return acc;
}

export function isValidIpOrCidr(entry: string): boolean {
  const clean = entry.trim().toLowerCase();
  if (!clean) return false;
  if (!clean.includes('/')) {
    return ipv4ToInt(clean) !== null || ipv6ToBigInt(clean) !== null;
  }
  const parts = clean.split('/');
  if (parts.length !== 2 || !/^\d+$/.test(parts[1])) return false;
  const prefix = Number(parts[1]);
  if (ipv4ToInt(parts[0]) !== null) {
    return prefix >= 0 && prefix <= 32;
  }
  if (ipv6ToBigInt(parts[0]) !== null) {
    return prefix >= 0 && prefix <= 128;
  }
  return false;
}

/*
export function isIpAllowedByCidrs(
  clientIp: string,
  allowedCidrs: string[],
): boolean {
  const rules = allowedCidrs.map((c) => c.trim()).filter(Boolean);
  if (rules.length === 0) return true;
  const ip = clientIp.trim().toLowerCase();
  if (!ip) return false;
  const ipInt = ipv4ToInt(ip);

  for (const rule of rules) {
    const cleanRule = rule.toLowerCase();
    if (!cleanRule.includes('/')) {
      if (ip === cleanRule) return true;
      continue;
    }
    const [baseIp, prefixStr] = cleanRule.split('/');
    const prefix = Number(prefixStr);
    const baseInt = ipv4ToInt(baseIp ?? '');
    if (
      ipInt !== null &&
      baseInt !== null &&
      Number.isInteger(prefix) &&
      prefix >= 0 &&
      prefix <= 32
    ) {
      const mask = prefix === 0 ? 0 : ((0xffffffff << (32 - prefix)) >>> 0);
      if ((ipInt & mask) === (baseInt & mask)) return true;
    }
  }
  return false;
}
*/
export function isIpAllowedByCidrs(
  clientIp: string,
  allowedCidrs: string[],
): boolean {
  const rules = allowedCidrs.map((c) => c.trim()).filter(Boolean);
  if (rules.length === 0) return true;
  const ip = normalizeClientIp(clientIp);
  if (!ip) return false;
  const ipInt = ipv4ToInt(ip);
  const ipV6 = ipInt === null ? ipv6ToBigInt(ip) : null;

  for (const rule of rules) {
    const cleanRule = normalizeClientIp(rule);
    if (!cleanRule.includes('/')) {
      if (ip === cleanRule) return true;
      const ruleInt = ipv4ToInt(cleanRule);
      if (ipInt !== null && ruleInt !== null && ipInt === ruleInt) return true;
      const ruleV6 = ruleInt === null ? ipv6ToBigInt(cleanRule) : null;
      if (ipV6 !== null && ruleV6 !== null && ipV6 === ruleV6) return true;
      continue;
    }
    const parts = cleanRule.split('/');
    if (parts.length !== 2 || !/^\d+$/.test(parts[1])) continue;
    const prefix = Number(parts[1]);
    const baseInt = ipv4ToInt(parts[0]);
    if (ipInt !== null && baseInt !== null && prefix >= 0 && prefix <= 32) {
      const mask = prefix === 0 ? 0 : ((0xffffffff << (32 - prefix)) >>> 0);
      if ((ipInt & mask) === (baseInt & mask)) return true;
      continue;
    }
    const baseV6 = ipv6ToBigInt(parts[0]);
    if (ipV6 !== null && baseV6 !== null && prefix >= 0 && prefix <= 128) {
      const allOnes = (1n << 128n) - 1n;
      const mask = prefix === 0 ? 0n : allOnes ^ ((1n << BigInt(128 - prefix)) - 1n);
      if ((ipV6 & mask) === (baseV6 & mask)) return true;
    }
  }
  return false;
}

/*
function isPrivateOrBlockedHost(hostname: string): boolean {
  const h = hostname.trim().toLowerCase().replace(/^\[|\]$/g, '');
  if (!h) return true;
  if (
    h === 'localhost' ||
    h.endsWith('.localhost') ||
    h.endsWith('.local') ||
    h.endsWith('.internal') ||
    h === '0.0.0.0' ||
    h === '::' ||
    h === '::1'
  ) {
    return true;
  }

  // IPv4 private, loopback, link-local, carrier-grade NAT checks
  const ipv4Match = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(h);
  if (ipv4Match) {
    const a = Number(ipv4Match[1]);
    const b = Number(ipv4Match[2]);
    if (a === 10 || a === 127 || a === 0) return true;
    if (a === 169 && b === 254) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 100 && b >= 64 && b <= 127) return true;
  }

  // IPv6 ULA / link-local
  if (h.startsWith('fc') || h.startsWith('fd') || h.startsWith('fe80:')) {
    return true;
  }
  return false;
}
*/

export function assertSafeOutboundUrl(
  rawUrl: string,
  options?: { allowBirOnly?: boolean },
): URL {
  let parsed: URL;
  try {
    parsed = new URL(rawUrl.trim());
  } catch {
    throw new HttpSecurityError('Invalid outbound URL format.', 400);
  }

  if (parsed.protocol !== 'https:') {
    throw new HttpSecurityError(
      'Outbound URLs must use HTTPS.',
      400,
    );
  }
  if (parsed.username || parsed.password) {
    throw new HttpSecurityError(
      'Outbound URLs must not contain embedded credentials.',
      400,
    );
  }
  if (isPrivateOrBlockedHost(parsed.hostname)) {
    throw new HttpSecurityError(
      `Blocked outbound host (${parsed.hostname}) for SSRF protection.`,
      400,
    );
  }
  if (options?.allowBirOnly) {
    const host = parsed.hostname.toLowerCase();
    if (host !== 'bir.gov.ph' && !host.endsWith('.bir.gov.ph')) {
      throw new HttpSecurityError(
        `Direct BIR transmission host must be *.bir.gov.ph (got ${host}).`,
        400,
      );
    }
  }
  return parsed;
}

// Gene - Dec, 24, 2026: resolve A/AAAA records when available and block any private or metadata IP
export async function assertSafeOutboundUrlResolved(
  rawUrl: string,
  options?: { allowBirOnly?: boolean },
): Promise<URL> {
  const parsed = assertSafeOutboundUrl(rawUrl, options);
  const host = parsed.hostname
    .trim()
    .toLowerCase()
    .replace(/^\[|\]$/g, '')
    .replace(/\.+$/, '');
  if (ipv4ToInt(host) !== null || ipv6ToBigInt(host) !== null) {
    return parsed;
  }

  for (const recordType of ['A', 'AAAA'] as const) {
    let addrs: string[] = [];
    try {
      addrs = await Deno.resolveDns(host, recordType);
    } catch {
      continue;
    }
    for (const addr of addrs) {
      if (isPrivateOrBlockedHost(addr)) {
        throw new HttpSecurityError(
          `Blocked outbound host (${host}) resolving to private IP (${addr}).`,
          400,
        );
      }
    }
  }
  return parsed;
}

export async function readBoundedJsonBody(
  req: Request,
  maxBytes = 2 * 1024 * 1024,
): Promise<{ rawText: string; body: Record<string, unknown> }> {
  const contentLength = Number(req.headers.get('content-length') ?? '0');
  if (Number.isFinite(contentLength) && contentLength > maxBytes) {
    throw new HttpSecurityError(
      `Request body exceeds ${maxBytes} byte limit.`,
      413,
    );
  }

  const rawText = await req.text();
  const byteLen = new TextEncoder().encode(rawText).byteLength;
  if (byteLen > maxBytes) {
    throw new HttpSecurityError(
      `Request body exceeds ${maxBytes} byte limit.`,
      413,
    );
  }

  if (!rawText.trim()) {
    return { rawText: '', body: {} };
  }

  try {
    const parsed = JSON.parse(rawText);
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return { rawText, body: parsed as Record<string, unknown> };
    }
    return { rawText, body: { payload: parsed } };
  } catch {
    throw new HttpSecurityError('Invalid JSON request payload.', 400);
  }
}

async function importHmacKey(secret: string): Promise<CryptoKey> {
  return await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret).buffer,
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
}

export async function computeHmacSha256Hex(
  secret: string,
  message: string,
): Promise<string> {
  const key = await importHmacKey(secret);
  const sig = await crypto.subtle.sign(
    'HMAC',
    key,
    new TextEncoder().encode(message).buffer,
  );
  return Array.from(new Uint8Array(sig))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export async function computeHmacSha256Base64(
  secret: string,
  message: string,
): Promise<string> {
  const key = await importHmacKey(secret);
  const sig = await crypto.subtle.sign(
    'HMAC',
    key,
    new TextEncoder().encode(message).buffer,
  );
  let binary = '';
  for (const b of new Uint8Array(sig)) {
    binary += String.fromCharCode(b);
  }
  return btoa(binary);
}

export async function verifyInboundWebhookSignature(params: {
  req: Request;
  rawText: string;
  connector: string;
  secret: string;
  required: boolean;
}): Promise<void> {
  const { req, rawText, connector, secret, required } = params;
  const eisSig = req.headers.get('x-eis-signature')?.trim() ?? '';
  const eisTs = req.headers.get('x-eis-timestamp')?.trim() ?? '';
  const xeroSig = req.headers.get('x-xero-signature')?.trim() ?? '';
  const intuitSig = req.headers.get('intuit-signature')?.trim() ?? '';

  const hasAnySig = Boolean(eisSig || xeroSig || intuitSig);
  if (!hasAnySig) {
    if (required) {
      throw new HttpSecurityError(
        'Missing required webhook HMAC signature header (X-EIS-Signature / X-EIS-Timestamp).',
        401,
      );
    }
    return;
  }

  if (eisSig) {
    if (!eisTs) {
      throw new HttpSecurityError(
        'X-EIS-Timestamp header is required with X-EIS-Signature.',
        401,
      );
    }
    const tsNum = Number(eisTs);
    if (!Number.isFinite(tsNum)) {
      throw new HttpSecurityError('Invalid X-EIS-Timestamp value.', 401);
    }
    // Gene - Dec, 23, 2026: read HMAC clock skew window from EIS_HMAC_CLOCK_SKEW_SEC
    const envSkew = Number(Deno.env.get('EIS_HMAC_CLOCK_SKEW_SEC') ?? '300');
    const maxSkewSec = Number.isFinite(envSkew)
      ? Math.max(30, Math.min(900, Math.trunc(envSkew)))
      : 300;
    const nowSec = Math.floor(Date.now() / 1000);
    // if (Math.abs(nowSec - tsNum) > 300) {
    if (Math.abs(nowSec - tsNum) > maxSkewSec) {
      throw new HttpSecurityError(
        `Webhook timestamp outside ${maxSkewSec}-second replay window.`,
        401,
      );
    }
    const expectedHex = await computeHmacSha256Hex(
      secret,
      `${eisTs}.${rawText}`,
    );
    const normalized = eisSig.startsWith('sha256=')
      ? eisSig.slice('sha256='.length).toLowerCase()
      : eisSig.toLowerCase();
    if (!timingSafeEqualStr(normalized, expectedHex)) {
      throw new HttpSecurityError('Invalid X-EIS-Signature.', 401);
    }
    return;
  }

  if (connector === 'xero' && xeroSig) {
    const expectedB64 = await computeHmacSha256Base64(secret, rawText);
    if (!timingSafeEqualStr(xeroSig, expectedB64)) {
      throw new HttpSecurityError('Invalid x-xero-signature.', 401);
    }
    return;
  }

  if (connector === 'quickbooks' && intuitSig) {
    const expectedB64 = await computeHmacSha256Base64(secret, rawText);
    if (!timingSafeEqualStr(intuitSig, expectedB64)) {
      throw new HttpSecurityError('Invalid intuit-signature.', 401);
    }
    return;
  }

  throw new HttpSecurityError('Unsupported webhook signature header.', 401);
}

/*
export async function enforceRateLimit(
  serviceClient: SupabaseClient,
  bucketKey: string,
  limitPerMin = 120,
): Promise<void> {
  const { data, error } = await serviceClient.rpc('check_rate_limit', {
    p_bucket_key: bucketKey,
    p_limit: limitPerMin,
    p_window_seconds: 60,
  });
  if (error) {
    // Log rate-limit check failures server-side without breaking legitimate traffic on transient DB errors.
    console.error('[rate-limit] RPC check failed:', error.message);
    return;
  }
  const result = (data ?? {}) as Record<string, unknown>;
  if (result['allowed'] === false) {
    throw new HttpSecurityError(
      `Rate limit exceeded (${limitPerMin} requests/min). Retry after ${result['resetAt'] ?? '1m'}.`,
      429,
    );
  }
}
*/
// Gene - Dec, 24, 2026: support failClosed mode on sensitive rate-limited actions
export async function enforceRateLimit(
  serviceClient: SupabaseClient,
  bucketKey: string,
  limitPerMin = 120,
  options?: { failClosed?: boolean },
): Promise<void> {
  const { data, error } = await serviceClient.rpc('check_rate_limit', {
    p_bucket_key: bucketKey,
    p_limit: limitPerMin,
    p_window_seconds: 60,
  });
  if (error) {
    console.error('[rate-limit] RPC check failed:', error.message);
    if (options?.failClosed === true) {
      throw new HttpSecurityError(
        'Rate-limit check temporarily unavailable. Retry shortly.',
        503,
      );
    }
    return;
  }
  const result = (data ?? {}) as Record<string, unknown>;
  if (result['allowed'] === false) {
    throw new HttpSecurityError(
      `Rate limit exceeded (${limitPerMin} requests/min). Retry after ${result['resetAt'] ?? '1m'}.`,
      429,
    );
  }
}

export function safeInternalError(err: unknown, context: string): Response {
  const requestId = crypto.randomUUID().slice(0, 8);
  console.error(`[${context}] requestId=${requestId}`, err);
  return errorResponse(
    `Internal server error (ref: ${requestId}). Check Edge Function logs for details.`,
    500,
    { requestId },
  );
}

// Gene - Dec, 25, 2026: paginate PostgREST selects past the default 1000-row cap
export async function fetchAllPaginated<T>(
  fetchPage: (
    from: number,
    to: number,
  ) => PromiseLike<{ data: T[] | null; error: { message: string } | null }>,
  options?: { pageSize?: number; maxRows?: number },
): Promise<{ data: T[]; error: { message: string } | null }> {
  const pageSize = Math.max(1, Math.min(1000, options?.pageSize ?? 1000));
  const maxRows = Math.max(pageSize, options?.maxRows ?? 50000);
  const rows: T[] = [];

  for (let from = 0; from < maxRows; from += pageSize) {
    const to = Math.min(from + pageSize - 1, maxRows - 1);
    const { data, error } = await fetchPage(from, to);
    if (error) {
      return { data: rows, error };
    }
    const batch = data ?? [];
    rows.push(...batch);
    if (batch.length < pageSize) {
      break;
    }
  }
  return { data: rows, error: null };
}
