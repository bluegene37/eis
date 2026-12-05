// Gene - Nov, 24, 2026: Shared CORS and JSON HTTP response helpers for Supabase Edge Functions.

// export const corsHeaders: Record<string, string> = {
//   'Access-Control-Allow-Origin': '*',
//   'Access-Control-Allow-Headers':
//     'authorization, x-client-info, apikey, content-type, x-eis-api-key',
//   'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
// };
//
// export function handleCors(req: Request): Response | null {
//   if (req.method === 'OPTIONS') {
//     return new Response('ok', { headers: corsHeaders });
//   }
//   return null;
// }
//
// export function jsonResponse(body: unknown, status = 200): Response {
//   return new Response(JSON.stringify(body), {
//     status,
//     headers: {
//       ...corsHeaders,
//       'Content-Type': 'application/json',
//     },
//   });
// }
//
// export function errorResponse(
//   message: string,
//   status = 400,
//   details?: unknown,
// ): Response {
//   return jsonResponse(
//     {
//       error: message,
//       ...(details !== undefined ? { details } : {}),
//     },
//     status,
//   );
// }

// Gene - Dec, 4, 2026: support EIS_ALLOWED_ORIGINS allowlist with Vercel wildcard matching while keeping local dev open
// Gene - Dec, 5, 2026: allow HMAC signature and idempotency headers in CORS preflight
const baseCorsHeaders: Record<string, string> = {
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type, x-eis-api-key, x-eis-signature, x-eis-timestamp, idempotency-key, x-xero-signature, intuit-signature',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
};

function matchesAllowedOrigin(origin: string, rule: string): boolean {
  const cleanRule = rule.trim().replace(/\/+$/, '');
  if (!cleanRule) return false;
  if (cleanRule === '*') return true;
  if (cleanRule === origin) return true;

  const wildcardMatch = /^(https?):\/\/\*\.(.+)$/i.exec(cleanRule);
  if (wildcardMatch) {
    try {
      const parsed = new URL(origin);
      const expectedProto = `${wildcardMatch[1].toLowerCase()}:`;
      const suffix = `.${wildcardMatch[2].toLowerCase()}`;
      return (
        parsed.protocol.toLowerCase() === expectedProto &&
        parsed.hostname.toLowerCase().endsWith(suffix) &&
        parsed.hostname.length > suffix.length
      );
    } catch {
      return false;
    }
  }
  return false;
}

export function resolveCorsHeaders(req?: Request): Record<string, string> {
  const rawAllowlist = Deno.env.get('EIS_ALLOWED_ORIGINS')?.trim() ?? '';
  if (!rawAllowlist) {
    return {
      ...baseCorsHeaders,
      'Access-Control-Allow-Origin': '*',
    };
  }

  const origin = req?.headers.get('origin')?.trim() ?? '';
  if (!origin) {
    return { ...baseCorsHeaders };
  }

  const rules = rawAllowlist.split(',').map((r) => r.trim()).filter(Boolean);
  const allowed = rules.some((rule) => matchesAllowedOrigin(origin, rule));
  if (allowed) {
    return {
      ...baseCorsHeaders,
      'Access-Control-Allow-Origin': origin,
      'Vary': 'Origin',
    };
  }

  return {
    ...baseCorsHeaders,
    'Vary': 'Origin',
  };
}

export const corsHeaders: Record<string, string> = {
  ...baseCorsHeaders,
  'Access-Control-Allow-Origin': '*',
};

export function handleCors(req: Request): Response | null {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: resolveCorsHeaders(req) });
  }
  return null;
}

export function withCors(req: Request, response: Response): Response {
  const headers = new Headers(response.headers);
  const resolved = resolveCorsHeaders(req);
  for (const [k, v] of Object.entries(resolved)) {
    headers.set(k, v);
  }
  if (!resolved['Access-Control-Allow-Origin']) {
    headers.delete('Access-Control-Allow-Origin');
  }
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

export function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      'Content-Type': 'application/json',
    },
  });
}

export function errorResponse(
  message: string,
  status = 400,
  details?: unknown,
): Response {
  return jsonResponse(
    {
      error: message,
      ...(details !== undefined ? { details } : {}),
    },
    status,
  );
}
