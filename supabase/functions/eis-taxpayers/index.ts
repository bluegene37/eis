// Gene - Nov, 24, 2026: Edge Function for Multi-TIN taxpayer registration, branch setup,
// and private-vault RSA-2048 JWS / AES-256-GCM key rotation.
// Gene - Dec, 24, 2026: require POST, per-user rate limits, branchName validation, and auth before unknown action error
import {
  HttpAuthError,
  requireAuthenticatedUser,
  requireWorkspaceAuth,
} from '../_shared/auth.ts';
// Gene - Dec, 4, 2026: apply origin-aware CORS headers via withCors
// Gene - Dec, 5, 2026: enforce bounded JSON parsing and sanitized error responses
import { errorResponse, handleCors, jsonResponse, withCors } from '../_shared/cors.ts';
import {
  addTaxpayerBranch,
  registerTaxpayerWithKeys,
  rotateTaxpayerVaultKeys,
} from '../_shared/invoice_pipeline.ts';
import {
  HttpSecurityError,
  readBoundedJsonBody,
  safeInternalError,
} from '../_shared/security.ts';

// Deno.serve(async (req: Request) => {
// Gene - Dec, 4, 2026: wrap taxpayer handler with origin-aware CORS
Deno.serve(async (req: Request) => {
  const response = await (async (): Promise<Response> => {
  const cors = handleCors(req);
  if (cors) return cors;

  try {
    if (req.method !== 'POST') {
      return errorResponse('Method not allowed. Use POST.', 405);
    }
    const { body } = await readBoundedJsonBody(req);
    const action = String(body['action'] ?? 'register');
    const workspaceId =
      body['workspaceId'] != null ? String(body['workspaceId']) : null;

    if (action === 'register') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId,
        allowedRoles: ['admin', 'accountant'],
        rateLimit: {
          bucketSuffix: 'taxpayer_register',
          limitPerMin: 10,
          failClosed: true,
        },
      });
      // Gene - Dec, 23, 2026: validate TIN, registered name, and email before DB insert
      const rawTin = String(body['tin'] ?? '').replace(/\D/g, '');
      const registeredName = String(body['registeredName'] ?? '').trim();
      const email = String(body['email'] ?? '').trim();
      if (rawTin.length < 9) {
        return errorResponse('tin must contain at least 9 numeric digits.', 400);
      }
      if (!registeredName) {
        return errorResponse('registeredName is required.', 400);
      }
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
        return errorResponse('A valid taxpayer email address is required.', 400);
      }
      const created = await registerTaxpayerWithKeys(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        tin: rawTin.slice(0, 9),
        taxType: String(body['taxType'] ?? 'VAT'),
        registeredName,
        businessName: String(body['businessName'] ?? registeredName).trim() || registeredName,
        email,
        eisCertId:
          body['eisCertId'] != null ? String(body['eisCertId']) : null,
        pttNumber:
          body['pttNumber'] != null ? String(body['pttNumber']) : null,
        headOfficeAddress:
          (body['headOfficeAddress'] as Record<string, unknown> | undefined) ??
          null,
      });
      return jsonResponse(created, 201);
    }

    if (action === 'add_branch') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId,
        allowedRoles: ['admin', 'accountant'],
        rateLimit: { bucketSuffix: 'taxpayer_branch', limitPerMin: 20 },
      });
      const taxpayerId = String(body['taxpayerId'] ?? '').trim();
      const branchName = String(body['branchName'] ?? 'Branch').trim();
      if (!taxpayerId) {
        return errorResponse('taxpayerId is required.', 400);
      }
      if (!branchName) {
        return errorResponse('branchName is required.', 400);
      }
      const branch = await addTaxpayerBranch(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        taxpayerId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        branchCd: String(body['branchCd'] ?? '0001'),
        branchName,
        address:
          (body['address'] as Record<string, unknown> | undefined) ?? null,
        invoicePrefix:
          body['invoicePrefix'] != null ? String(body['invoicePrefix']) : null,
      });
      return jsonResponse(branch, 201);
    }

    if (action === 'rotate_keys') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId,
        allowedRoles: ['admin', 'security_officer'],
        rateLimit: {
          bucketSuffix: 'rotate_keys',
          limitPerMin: 10,
          failClosed: true,
        },
      });
      const taxpayerId = String(body['taxpayerId'] ?? '').trim();
      if (!taxpayerId) {
        return errorResponse('taxpayerId is required.', 400);
      }
      const rotated = await rotateTaxpayerVaultKeys(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        taxpayerId,
        actorId: ctx.user.id,
        actor: ctx.actor,
      });
      return jsonResponse(rotated);
    }

    await requireAuthenticatedUser(req);
    return errorResponse(`Unsupported taxpayer action: ${action}`, 400);
  } catch (err) {
    if (err instanceof HttpAuthError || err instanceof HttpSecurityError) {
      return errorResponse(err.message, err.status);
    }
    return safeInternalError(err, 'eis-taxpayers');
  }
  })();
  return withCors(req, response);
});
