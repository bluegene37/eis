// Gene - Nov, 24, 2026: 3-Tier BIR EIS Gateway & Built-in Spec-Faithful Certification Simulator
// with Postgres duplicate-EisUniqueId checks and optional BIR_EGRESS_PROXY_URL support.
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  type BirEisPayloadV201,
  validateBirArithmetic,
  validateBirSchemaV201,
} from './bir_tax.ts';
// Gene - Dec, 5, 2026: enforce SSRF checks on BIR endpoints and track attempt latency/HTTP status
// Gene - Dec, 24, 2026: resolve DNS before outbound BIR or proxy requests
// import { assertSafeOutboundUrl } from './security.ts';
import {
  assertSafeOutboundUrlResolved,
  HttpSecurityError,
} from './security.ts';
import {
  type AesGcmEnvelope,
  decryptAes256Envelope,
  verifyBirPayloadJws,
} from './vault.ts';

export interface BirGatewayConfig {
  mode: string;
  simulateOutage: boolean;
  certEndpoint: string;
  prodEndpoint: string;
}

export interface BirGatewayReceipt {
  ackCode: string;
  accepted: boolean;
  birAckId: string | null;
  message: string;
  errors: string[];
  gatewayTier: string;
  processedAt: string;
  jwsThumbprint: string;
  httpStatus?: number;
  latencyMs?: number;
}

export interface GatewayTaxpayerInfo {
  tin: string;
  eisCertId: string;
  pttNumber: string;
  publicKeyJson: string;
  aesKeyHex: string;
  // Gene - Dec, 25, 2026: optional signing key fields for BIR ORUS OAuth2 client-assertion
  privateKeyJson?: string | null;
  keyId?: string | null;
}

// Gene - Dec, 25, 2026: cache BIR ORUS OAuth2 bearer tokens per taxpayer/key with a 60s expiry margin
const oauthTokenCache = new Map<
  string,
  { accessToken: string; expiresAtMs: number }
>();

function toBase64UrlNoPad(bytes: Uint8Array): string {
  let binary = '';
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
}

async function signOAuthClientAssertion(
  claims: Record<string, unknown>,
  privateKeyJson: string,
  keyId: string,
): Promise<string> {
  const enc = new TextEncoder();
  const header = toBase64UrlNoPad(
    enc.encode(JSON.stringify({ alg: 'RS256', typ: 'JWT', kid: keyId })),
  );
  const body = toBase64UrlNoPad(enc.encode(JSON.stringify(claims)));
  const signingInput = `${header}.${body}`;
  const privJwk = JSON.parse(privateKeyJson) as JsonWebKey;
  const key = await crypto.subtle.importKey(
    'jwk',
    privJwk,
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const sig = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    key,
    enc.encode(signingInput).buffer,
  );
  return `${signingInput}.${toBase64UrlNoPad(new Uint8Array(sig))}`;
}

async function getBirOAuthBearerToken(
  taxpayer: GatewayTaxpayerInfo,
): Promise<string | null> {
  const tokenUrl = Deno.env.get('BIR_OAUTH_TOKEN_URL')?.trim() ?? '';
  const clientId = Deno.env.get('BIR_CLIENT_ID')?.trim() ?? '';
  if (!tokenUrl || !clientId) return null;

  const keyId = taxpayer.keyId ?? `bir-${taxpayer.tin}-${taxpayer.eisCertId}`.toLowerCase();
  const cacheKey = `${taxpayer.tin}:${keyId}:${tokenUrl}`;
  const cached = oauthTokenCache.get(cacheKey);
  if (cached && cached.expiresAtMs - 60_000 > Date.now()) {
    return cached.accessToken;
  }

  const privateKeyJson =
    taxpayer.privateKeyJson?.trim() ||
    Deno.env.get('BIR_CLIENT_PRIVATE_KEY_JWK')?.trim() ||
    '';
  if (!privateKeyJson) {
    throw new Error('Missing RSA private key for BIR ORUS OAuth2 client assertion.');
  }

  await assertSafeOutboundUrlResolved(tokenUrl);

  const nowSec = Math.floor(Date.now() / 1000);
  const assertion = await signOAuthClientAssertion(
    {
      iss: clientId,
      sub: clientId,
      aud: tokenUrl,
      jti: crypto.randomUUID(),
      iat: nowSec,
      exp: nowSec + 300,
    },
    privateKeyJson,
    keyId,
  );

  const formBody = new URLSearchParams({
    grant_type: 'client_credentials',
    client_id: clientId,
    client_assertion_type:
      'urn:ietf:params:oauth:client-assertion-type:jwt-bearer',
    client_assertion: assertion,
  });

  const resp = await fetch(tokenUrl, {
    method: 'POST',
    redirect: 'error',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: formBody.toString(),
    signal: AbortSignal.timeout(5000),
  });

  if (resp.status < 200 || resp.status >= 300) {
    throw new Error(`BIR OAuth2 token endpoint returned HTTP ${resp.status}.`);
  }
  const tokenJson = (await resp.json()) as Record<string, unknown>;
  const accessToken = String(tokenJson['access_token'] ?? '').trim();
  if (!accessToken) {
    throw new Error('BIR OAuth2 response did not include access_token.');
  }
  const rawExpires = Number(tokenJson['expires_in'] ?? 3600);
  const expiresSec = Number.isFinite(rawExpires) && rawExpires > 0
    ? Math.trunc(rawExpires)
    : 3600;
  oauthTokenCache.set(cacheKey, {
    accessToken,
    expiresAtMs: Date.now() + expiresSec * 1000,
  });
  return accessToken;
}

function randomAckId(dateRef: string): string {
  const bytes = crypto.getRandomValues(new Uint8Array(4));
  const suffix = Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('')
    .toUpperCase();
  const datePart = dateRef.slice(0, 10).replace(/-/g, '');
  return `BIR-ACK-${datePart}-${suffix}`;
}

export async function loadWorkspaceGatewayConfig(
  serviceClient: SupabaseClient,
  workspaceId: string,
): Promise<BirGatewayConfig> {
  const { data } = await serviceClient
    .from('gateway_configs')
    .select('mode, simulate_outage, cert_endpoint, prod_endpoint')
    .eq('workspace_id', workspaceId)
    .maybeSingle();

  return {
    mode: String(data?.mode ?? 'MOCK_BIR_SIMULATOR'),
    simulateOutage: data?.simulate_outage === true,
    certEndpoint: String(
      data?.cert_endpoint ?? 'https://eis-cert.bir.gov.ph/api/v2.01/invoices',
    ),
    prodEndpoint: String(
      data?.prod_endpoint ?? 'https://eis.bir.gov.ph/api/v2.01/invoices',
    ),
  };
}

export async function transmitEnvelope(
  serviceClient: SupabaseClient,
  config: BirGatewayConfig,
  envelope: AesGcmEnvelope,
  taxpayer: GatewayTaxpayerInfo,
  options?: { allowDuplicateCheck?: boolean },
): Promise<BirGatewayReceipt> {
  const allowDuplicateCheck = options?.allowDuplicateCheck !== false;
  const startedAt = Date.now();
  const nowIso = new Date().toISOString();

  if (config.simulateOutage) {
    return {
      ackCode: 'NET503',
      accepted: false,
      birAckId: null,
      message:
        'BIR EIS Gateway unreachable (simulated 503 maintenance window). Queued for 3-day SLA retry.',
      errors: [
        'NET503: Upstream BIR EIS gateway unavailable; retained in retry queue.',
      ],
      gatewayTier: config.mode,
      processedAt: nowIso,
      jwsThumbprint: envelope.sha256Digest.slice(0, 16),
      httpStatus: 503,
      latencyMs: Date.now() - startedAt,
    };
  }

  if (config.mode !== 'MOCK_BIR_SIMULATOR') {
    const targetUrl =
      config.mode === 'BIR_CERT_SANDBOX'
        ? config.certEndpoint
        : config.prodEndpoint;
    const proxyUrl = Deno.env.get('BIR_EGRESS_PROXY_URL')?.trim() ?? '';
    // assertSafeOutboundUrl(targetUrl, { allowBirOnly: true });
    // if (proxyUrl.length > 0) {
    //   assertSafeOutboundUrl(proxyUrl);
    // }
    await assertSafeOutboundUrlResolved(targetUrl, { allowBirOnly: true });
    if (proxyUrl.length > 0) {
      await assertSafeOutboundUrlResolved(proxyUrl);
    }
    const fetchUrl = proxyUrl.length > 0 ? proxyUrl : targetUrl;

    try {
      // Gene - Dec, 25, 2026: attach ORUS OAuth2 bearer token when configured for sandbox/production
      const bearerToken = await getBirOAuthBearerToken(taxpayer);
      const response = await fetch(fetchUrl, {
        method: 'POST',
        // Gene - Dec, 23, 2026: disallow HTTP redirects to prevent SSRF redirect bypasses
        redirect: 'error',
        headers: {
          'Content-Type': 'application/json',
          'X-BIR-TIN': taxpayer.tin,
          'X-BIR-CERT-ID': taxpayer.eisCertId,
          'X-BIR-PTT': taxpayer.pttNumber,
          ...(bearerToken ? { Authorization: `Bearer ${bearerToken}` } : {}),
          ...(proxyUrl.length > 0 ? { 'X-BIR-Target-URL': targetUrl } : {}),
        },
        body: JSON.stringify(envelope),
        signal: AbortSignal.timeout(5000),
      });

      if (response.status < 200 || response.status >= 300) {
        return {
          ackCode: 'NET503',
          accepted: false,
          birAckId: null,
          message: `External BIR endpoint (${targetUrl}) returned HTTP ${response.status}. Queued for retry.`,
          errors: [`HTTP_${response.status} from ${targetUrl}`],
          gatewayTier: config.mode,
          processedAt: nowIso,
          jwsThumbprint: envelope.sha256Digest.slice(0, 16),
          httpStatus: response.status,
          latencyMs: Date.now() - startedAt,
        };
      }

      // const json = (await response.json()) as Record<string, unknown>;
      // return {
      //   ackCode: String(json['ackCode'] ?? 'ACK-200'),
      //   accepted: json['accepted'] !== false,
      //   birAckId:
      //     json['birAckId'] != null
      //       ? String(json['birAckId'])
      //       : randomAckId(nowIso),
      //   message: String(json['message'] ?? `Accepted by ${targetUrl}`),
      //   errors: [],
      //   gatewayTier: config.mode,
      //   processedAt: nowIso,
      //   jwsThumbprint: envelope.sha256Digest.slice(0, 16),
      //   httpStatus: response.status,
      //   latencyMs: Date.now() - startedAt,
      // };
      // Gene - Dec, 23, 2026: guard JSON decode on 2xx response and keep upstream error list
      let json: Record<string, unknown>;
      try {
        json = (await response.json()) as Record<string, unknown>;
      } catch {
        return {
          ackCode: 'NET503',
          accepted: false,
          birAckId: null,
          message: `Invalid JSON response from ${targetUrl}. Queued for retry.`,
          errors: [`INVALID_JSON from ${targetUrl}`],
          gatewayTier: config.mode,
          processedAt: nowIso,
          jwsThumbprint: envelope.sha256Digest.slice(0, 16),
          httpStatus: response.status,
          latencyMs: Date.now() - startedAt,
        };
      }
      const upstreamErrors = Array.isArray(json['errors'])
        ? json['errors'].map((e) => String(e))
        : [];
      return {
        ackCode: String(json['ackCode'] ?? 'ACK-200'),
        accepted: json['accepted'] !== false,
        birAckId:
          json['birAckId'] != null
            ? String(json['birAckId'])
            : randomAckId(nowIso),
        message: String(json['message'] ?? `Accepted by ${targetUrl}`),
        errors: upstreamErrors,
        gatewayTier: config.mode,
        processedAt: nowIso,
        jwsThumbprint: envelope.sha256Digest.slice(0, 16),
        httpStatus: response.status,
        latencyMs: Date.now() - startedAt,
      };
    } catch (err) {
      if (err instanceof HttpSecurityError) throw err;
      return {
        ackCode: 'NET503',
        accepted: false,
        birAckId: null,
        message: `Cannot reach ${targetUrl} without whitelisted PTT VPN/IP (${err}). Queued for 3-day retry.`,
        errors: [err instanceof Error ? err.message : String(err)],
        gatewayTier: config.mode,
        processedAt: nowIso,
        jwsThumbprint: envelope.sha256Digest.slice(0, 16),
        httpStatus: 503,
        latencyMs: Date.now() - startedAt,
      };
    }
  }

  // Tier 1: Built-in Spec-Faithful BIR EIS Simulator
  let jwsToken: string;
  try {
    jwsToken = await decryptAes256Envelope(envelope, taxpayer.aesKeyHex);
  } catch (err) {
    return {
      ackCode: 'SEC001',
      accepted: false,
      birAckId: null,
      message: 'SEC001: AES-256 decryption failed at BIR Simulator.',
      errors: [err instanceof Error ? err.message : String(err)],
      gatewayTier: 'MOCK_BIR_SIMULATOR',
      processedAt: nowIso,
      jwsThumbprint: envelope.sha256Digest.slice(0, 16),
    };
  }

  const verified = await verifyBirPayloadJws(jwsToken, taxpayer.publicKeyJson);
  if (!verified.valid || !verified.payload) {
    return {
      ackCode: 'SEC001',
      accepted: false,
      birAckId: null,
      message: 'SEC001: JWS (RS256) signature verification failed.',
      errors: [verified.error ?? 'Signature mismatch'],
      gatewayTier: 'MOCK_BIR_SIMULATOR',
      processedAt: nowIso,
      jwsThumbprint: verified.thumbprint,
    };
  }

  const payload = verified.payload as unknown as BirEisPayloadV201;

  if (allowDuplicateCheck) {
    const { data: existing } = await serviceClient
      .from('invoices')
      .select('id')
      .eq('eis_unique_id', payload.EisUniqueId)
      .eq('status', 'TRANSMITTED')
      .maybeSingle();

    if (existing) {
      return {
        ackCode: 'DUP001',
        accepted: false,
        birAckId: null,
        message: `DUP001: EisUniqueId ${payload.EisUniqueId} was already transmitted to BIR EIS.`,
        errors: [`DUP001: Duplicate EisUniqueId (${payload.EisUniqueId})`],
        gatewayTier: 'MOCK_BIR_SIMULATOR',
        processedAt: nowIso,
        jwsThumbprint: verified.thumbprint,
      };
    }
  }

  const schemaErrors = validateBirSchemaV201(payload);
  const synErrors = schemaErrors.filter(
    (e) => !e.startsWith('ERR002:') && !e.startsWith('VAL001:'),
  );
  const err002Errors = schemaErrors.filter((e) => e.startsWith('ERR002:'));
  const dateValErrors = schemaErrors.filter((e) => e.startsWith('VAL001:'));

  if (synErrors.length > 0) {
    return {
      ackCode: 'SYN004',
      accepted: false,
      birAckId: null,
      message: `SYN004: BIR EIS Schema v2.01 structural validation failed (${synErrors.length} error(s)).`,
      errors: synErrors,
      gatewayTier: 'MOCK_BIR_SIMULATOR',
      processedAt: nowIso,
      jwsThumbprint: verified.thumbprint,
      httpStatus: 400,
      latencyMs: Date.now() - startedAt,
    };
  }

  if (err002Errors.length > 0) {
    return {
      ackCode: 'ERR002',
      accepted: false,
      birAckId: null,
      message: err002Errors[0],
      errors: err002Errors,
      gatewayTier: 'MOCK_BIR_SIMULATOR',
      processedAt: nowIso,
      jwsThumbprint: verified.thumbprint,
      httpStatus: 400,
      latencyMs: Date.now() - startedAt,
    };
  }

  const mathErrors = [...dateValErrors, ...validateBirArithmetic(payload)];
  if (mathErrors.length > 0) {
    return {
      ackCode: 'VAL001',
      accepted: false,
      birAckId: null,
      message: `VAL001: BIR EIS arithmetic check failed (${mathErrors.length} error(s)).`,
      errors: mathErrors,
      gatewayTier: 'MOCK_BIR_SIMULATOR',
      processedAt: nowIso,
      jwsThumbprint: verified.thumbprint,
      httpStatus: 422,
      latencyMs: Date.now() - startedAt,
    };
  }

  return {
    ackCode: 'ACK-200',
    accepted: true,
    birAckId: randomAckId(payload.IssueDtm),
    message: `ACK-200: Accepted by BIR EIS Simulator (${payload.SystemType} v2.01). JWS & AES-256 verified.`,
    errors: [],
    gatewayTier: 'MOCK_BIR_SIMULATOR',
    processedAt: nowIso,
    jwsThumbprint: verified.thumbprint,
    httpStatus: 200,
    latencyMs: Date.now() - startedAt,
  };
}

// Gene - Dec, 25, 2026: query BIR invoice transmission status in simulator or live sandbox/production mode
export async function queryInvoiceStatus(
  serviceClient: SupabaseClient,
  config: BirGatewayConfig,
  invoiceRow: Record<string, unknown>,
  taxpayer: GatewayTaxpayerInfo,
): Promise<Record<string, unknown>> {
  const startedAt = Date.now();
  const checkedAt = new Date().toISOString();
  const eisUniqueId = String(invoiceRow['eis_unique_id'] ?? '');
  const compInvoiceId = String(invoiceRow['comp_invoice_id'] ?? '');
  const localStatus = String(invoiceRow['status'] ?? 'DRAFT');
  const lastReceipt =
    (invoiceRow['last_receipt'] as Record<string, unknown> | null) ?? null;

  if (config.mode === 'MOCK_BIR_SIMULATOR') {
    const { count: attemptCount } = await serviceClient
      .from('transmission_attempts')
      .select('id', { count: 'exact', head: true })
      .eq('invoice_id', String(invoiceRow['id'] ?? ''));

    return {
      eisUniqueId,
      compInvoiceId,
      status: localStatus,
      gatewayTier: config.mode,
      source: 'MOCK_BIR_SIMULATOR',
      ackCode: String(lastReceipt?.['ackCode'] ?? (localStatus === 'TRANSMITTED' ? 'ACK-200' : 'PENDING')),
      birAckId: lastReceipt?.['birAckId'] ?? null,
      message: String(
        lastReceipt?.['message'] ?? `Local BIR simulator status: ${localStatus}`,
      ),
      attemptCount: attemptCount ?? 0,
      retryCount: Number(invoiceRow['retry_count'] ?? 0),
      lastReceipt,
      checkedAt,
      latencyMs: Date.now() - startedAt,
    };
  }

  if (config.simulateOutage) {
    return {
      eisUniqueId,
      compInvoiceId,
      status: localStatus,
      gatewayTier: config.mode,
      source: 'BIR_LIVE',
      ackCode: 'NET503',
      birAckId: lastReceipt?.['birAckId'] ?? null,
      message: 'BIR EIS Gateway unreachable (simulated 503 maintenance window).',
      httpStatus: 503,
      lastReceipt,
      checkedAt,
      latencyMs: Date.now() - startedAt,
    };
  }

  const baseEndpoint = (
    config.mode === 'BIR_CERT_SANDBOX'
      ? config.certEndpoint
      : config.prodEndpoint
  ).replace(/\/+$/, '');
  const targetStatusUrl = `${baseEndpoint}/${encodeURIComponent(eisUniqueId)}/status`;
  const proxyUrl = Deno.env.get('BIR_EGRESS_PROXY_URL')?.trim() ?? '';

  await assertSafeOutboundUrlResolved(targetStatusUrl, { allowBirOnly: true });
  if (proxyUrl.length > 0) {
    await assertSafeOutboundUrlResolved(proxyUrl);
  }
  const fetchUrl = proxyUrl.length > 0 ? proxyUrl : targetStatusUrl;

  try {
    const bearerToken = await getBirOAuthBearerToken(taxpayer);
    const response = await fetch(fetchUrl, {
      method: 'GET',
      redirect: 'error',
      headers: {
        Accept: 'application/json',
        'X-BIR-TIN': taxpayer.tin,
        'X-BIR-CERT-ID': taxpayer.eisCertId,
        'X-BIR-PTT': taxpayer.pttNumber,
        ...(bearerToken ? { Authorization: `Bearer ${bearerToken}` } : {}),
        ...(proxyUrl.length > 0
          ? { 'X-BIR-Target-URL': targetStatusUrl }
          : {}),
      },
      signal: AbortSignal.timeout(5000),
    });

    if (response.status < 200 || response.status >= 300) {
      return {
        eisUniqueId,
        compInvoiceId,
        status: localStatus,
        gatewayTier: config.mode,
        source: 'BIR_LIVE',
        ackCode: `HTTP_${response.status}`,
        birAckId: lastReceipt?.['birAckId'] ?? null,
        message: `BIR status endpoint returned HTTP ${response.status}.`,
        httpStatus: response.status,
        lastReceipt,
        checkedAt,
        latencyMs: Date.now() - startedAt,
      };
    }

    let remoteJson: Record<string, unknown>;
    try {
      remoteJson = (await response.json()) as Record<string, unknown>;
    } catch {
      return {
        eisUniqueId,
        compInvoiceId,
        status: localStatus,
        gatewayTier: config.mode,
        source: 'BIR_LIVE',
        ackCode: 'NET503',
        birAckId: lastReceipt?.['birAckId'] ?? null,
        message: `Invalid JSON response from ${targetStatusUrl}.`,
        httpStatus: response.status,
        lastReceipt,
        checkedAt,
        latencyMs: Date.now() - startedAt,
      };
    }

    return {
      eisUniqueId,
      compInvoiceId,
      status: String(remoteJson['status'] ?? localStatus),
      gatewayTier: config.mode,
      source: 'BIR_LIVE',
      ackCode: String(remoteJson['ackCode'] ?? 'ACK-200'),
      birAckId: remoteJson['birAckId'] ?? lastReceipt?.['birAckId'] ?? null,
      message: String(
        remoteJson['message'] ?? `Status queried from ${targetStatusUrl}`,
      ),
      httpStatus: response.status,
      remoteReceipt: remoteJson,
      lastReceipt,
      checkedAt,
      latencyMs: Date.now() - startedAt,
    };
  } catch (err) {
    if (err instanceof HttpSecurityError) throw err;
    return {
      eisUniqueId,
      compInvoiceId,
      status: localStatus,
      gatewayTier: config.mode,
      source: 'BIR_LIVE',
      ackCode: 'NET503',
      birAckId: lastReceipt?.['birAckId'] ?? null,
      message: `Cannot reach ${targetStatusUrl}: ${err instanceof Error ? err.message : String(err)}`,
      httpStatus: 503,
      lastReceipt,
      checkedAt,
      latencyMs: Date.now() - startedAt,
    };
  }
}
