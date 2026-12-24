// Gene - Nov, 24, 2026: Scheduled Edge Function invoked by pg_cron / external scheduler
// to flush due QUEUED_RETRY invoices within the BIR 3-calendar-day SLA window.
import { createServiceClient } from '../_shared/auth.ts';
// Gene - Dec, 4, 2026: apply origin-aware CORS headers via withCors
// Gene - Dec, 5, 2026: add SLA deadline alert checks and pending outbound webhook dispatch to retry worker
// Gene - Dec, 24, 2026: drop browser CORS headers and reject non-POST calls on cron-only worker
// import { errorResponse, handleCors, jsonResponse, withCors } from '../_shared/cors.ts';
import { errorResponse, jsonResponse } from '../_shared/cors.ts';
import { processWorkspaceRetryQueue } from '../_shared/invoice_pipeline.ts';
import {
  checkExpiringCertificatesAndPermits,
  checkSlaAlertsForQueuedInvoices,
  dispatchPendingOutboundWebhooks,
} from '../_shared/middleware_ops.ts';
// Gene - Dec, 23, 2026: reuse shared timingSafeEqualStr helper
import { safeInternalError, timingSafeEqualStr } from '../_shared/security.ts';

/*
function timingSafeEquals(a: string, b: string): boolean {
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
*/

// Deno.serve(async (req: Request) => {
// Gene - Dec, 4, 2026: wrap retry worker handler with origin-aware CORS
/*
Deno.serve(async (req: Request) => {
  const response = await (async (): Promise<Response> => {
  const cors = handleCors(req);
  if (cors) return cors;

  try {
*/
Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') {
    return errorResponse('Method not allowed. Use POST.', 405);
  }

  try {
    const expectedSecret = Deno.env.get('EIS_CRON_SECRET')?.trim() ?? '';
    if (!expectedSecret) {
      return errorResponse(
        'EIS_CRON_SECRET is not configured on eis-retry-worker.',
        500,
      );
    }

    const authHeader = req.headers.get('Authorization') ?? '';
    const token = authHeader.startsWith('Bearer ')
      ? authHeader.slice('Bearer '.length).trim()
      : '';
    // if (!token || !timingSafeEquals(token, expectedSecret)) {
    if (!token || !timingSafeEqualStr(token, expectedSecret)) {
      return errorResponse('Unauthorized cron invocation.', 401);
    }

    const serviceClient = createServiceClient();
    const result = await processWorkspaceRetryQueue(serviceClient, {
      dueOnly: true,
      actor: 'worker.pg_cron',
    });
    const slaResult = await checkSlaAlertsForQueuedInvoices(serviceClient);
    const certAlerts = await checkExpiringCertificatesAndPermits(serviceClient);
    const webhookResult = await dispatchPendingOutboundWebhooks(serviceClient);

    return jsonResponse({
      status: 'ok',
      ...result,
      slaAlerts: slaResult,
      certAlerts,
      outboundWebhooks: webhookResult,
    });
/*
  } catch (err) {
    return safeInternalError(err, 'eis-retry-worker');
  }
  })();
  return withCors(req, response);
});
*/
  } catch (err) {
    return safeInternalError(err, 'eis-retry-worker');
  }
});
