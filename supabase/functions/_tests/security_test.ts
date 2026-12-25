// Gene - Dec, 25, 2026: unit tests for SSRF validation, CIDR allowlists, HMAC webhooks, and SLA retry backoff
import { computeRetryNextAt } from '../_shared/invoice_pipeline.ts';
import {
  assertSafeOutboundUrl,
  computeHmacSha256Hex,
  isIpAllowedByCidrs,
  isValidIpOrCidr,
  timingSafeEqualStr,
  verifyInboundWebhookSignature,
} from '../_shared/security.ts';
import {
  assert,
  assertEquals,
  assertRejects,
  assertThrows,
} from './assert.ts';

Deno.test('timingSafeEqualStr compares equal and unequal strings', () => {
  assert(timingSafeEqualStr('abc123', 'abc123'));
  assert(!timingSafeEqualStr('abc123', 'abc124'));
  assert(!timingSafeEqualStr('abc', 'abcd'));
});

Deno.test('isValidIpOrCidr and isIpAllowedByCidrs handle IPv4 and IPv6 CIDRs', () => {
  assert(isValidIpOrCidr('192.168.1.0/24'));
  assert(isValidIpOrCidr('2001:db8::/32'));
  assert(!isValidIpOrCidr('192.168.1.0/33'));
  assert(!isValidIpOrCidr('not-an-ip'));

  assert(isIpAllowedByCidrs('203.177.12.5', ['203.177.12.0/24']));
  assert(isIpAllowedByCidrs('::ffff:203.177.12.5', ['203.177.12.0/24']));
  assert(!isIpAllowedByCidrs('203.177.13.5', ['203.177.12.0/24']));
  assert(isIpAllowedByCidrs('2001:db8:abcd::1', ['2001:db8::/32']));
  assert(!isIpAllowedByCidrs('2001:db9::1', ['2001:db8::/32']));
});

Deno.test('assertSafeOutboundUrl blocks HTTP, localhost, private ranges, and non-BIR hosts', () => {
  const valid = assertSafeOutboundUrl(
    'https://eis-cert.bir.gov.ph/api/v2.01/invoices',
    { allowBirOnly: true },
  );
  assertEquals(valid.hostname, 'eis-cert.bir.gov.ph');

  assertThrows(
    () => assertSafeOutboundUrl('http://eis-cert.bir.gov.ph/api'),
    'HTTPS',
  );
  assertThrows(
    () => assertSafeOutboundUrl('https://127.0.0.1/hook'),
    'Blocked outbound host',
  );
  assertThrows(
    () => assertSafeOutboundUrl('https://169.254.169.254/latest/meta-data'),
    'Blocked outbound host',
  );
  assertThrows(
    () => assertSafeOutboundUrl('https://evil.example.com/api', { allowBirOnly: true }),
    '*.bir.gov.ph',
  );
});

Deno.test('verifyInboundWebhookSignature accepts valid HMAC and rejects expired or tampered signatures', async () => {
  const secret = 'test-webhook-secret';
  const rawText = '{"invoice":"SI-001"}';
  const ts = Math.floor(Date.now() / 1000).toString();
  const sigHex = await computeHmacSha256Hex(secret, `${ts}.${rawText}`);

  const validReq = new Request('https://example.com/hook', {
    method: 'POST',
    headers: {
      'x-eis-timestamp': ts,
      'x-eis-signature': `sha256=${sigHex}`,
    },
  });
  await verifyInboundWebhookSignature({
    req: validReq,
    rawText,
    connector: 'xero',
    secret,
    required: true,
  });

  const tamperedReq = new Request('https://example.com/hook', {
    method: 'POST',
    headers: {
      'x-eis-timestamp': ts,
      'x-eis-signature': `sha256=${'0'.repeat(64)}`,
    },
  });
  await assertRejects(
    () =>
      verifyInboundWebhookSignature({
        req: tamperedReq,
        rawText,
        connector: 'xero',
        secret,
        required: true,
      }),
    'Invalid X-EIS-Signature',
  );

  const staleTs = (Math.floor(Date.now() / 1000) - 3600).toString();
  const staleSig = await computeHmacSha256Hex(secret, `${staleTs}.${rawText}`);
  const staleReq = new Request('https://example.com/hook', {
    method: 'POST',
    headers: {
      'x-eis-timestamp': staleTs,
      'x-eis-signature': staleSig,
    },
  });
  await assertRejects(
    () =>
      verifyInboundWebhookSignature({
        req: staleReq,
        rawText,
        connector: 'xero',
        secret,
        required: true,
      }),
    'replay window',
  );
});

Deno.test('computeRetryNextAt schedules 5m/15m/45m/2h/6h backoff and clamps before SLA deadline', () => {
  const nowMs = Date.UTC(2026, 11, 25, 12, 0, 0);
  const farDeadline = new Date(nowMs + 72 * 60 * 60 * 1000).toISOString();

  const expectedMin = [5, 15, 45, 120, 360];
  for (let attempt = 1; attempt <= 5; attempt++) {
    const nextIso = computeRetryNextAt(attempt, farDeadline, nowMs);
    const deltaMin = (new Date(nextIso).getTime() - nowMs) / 60000;
    const base = expectedMin[attempt - 1];
    assert(
      deltaMin >= base * 0.89 && deltaMin <= base * 1.11,
      `Attempt ${attempt} delta ${deltaMin}m outside expected ~${base}m window`,
    );
  }

  const tightDeadlineMs = nowMs + 10 * 60 * 1000;
  const clampedIso = computeRetryNextAt(
    5,
    new Date(tightDeadlineMs).toISOString(),
    nowMs,
  );
  assert(new Date(clampedIso).getTime() < tightDeadlineMs);
});
