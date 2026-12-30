// Gene - Nov, 24, 2026: End-to-end BIR EIS v2.01 invoice ingestion, key vault signing,
// CAS 6-book posting, Annex B audit logging, and 3-day SLA retry pipeline.
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  loadWorkspaceGatewayConfig,
  transmitEnvelope,
} from './bir_gateway.ts';
// Gene - Dec, 30, 2026: support FX calculation, period-lock guard, custom COA posting, and settlement columns
import {
  type BirEisPayloadV201,
  // Gene - Dec, 25, 2026: convert BIR payload back to CanonicalIngestInput on retry rejection
  birPayloadToCanonicalInput,
  buildEisUniqueId,
  type CanonicalIngestInput,
  // computeBirTaxBreakdown,
  computeBirTaxBreakdownWithFx,
  formatBirDateTime,
  normalizeAddress,
  normalizeBranchCd,
  normalizeTin9,
  // Gene - Dec, 23, 2026: use Manila (UTC+8) wall clock when issueDtm is omitted
  nowInManilaDate,
} from './bir_tax.ts';
import { loadWorkspaceCustomAccounts } from './settlement_aging.ts';
// import { createJournalEntriesForInvoice } from './cas_books.ts';
import {
  createJournalEntriesForInvoice,
  createReversalJournalEntriesForRejectedInvoice,
} from './cas_books.ts';
// Gene - Dec, 5, 2026: wire outbound webhooks, reconciliation, and middleware seeding into pipeline
import {
  enqueueOutboundWebhook,
  runWorkspaceReconciliation,
  seedWorkspaceMiddlewareDefaults,
} from './middleware_ops.ts';
import {
  type AesGcmEnvelope,
  decryptVaultSecret,
  encryptJwsWithAes256,
  encryptVaultSecret,
  generateTaxpayerCryptoBundle,
  signBirPayloadJws,
} from './vault.ts';

interface ReservedSequenceRow {
  workspace_id: string;
  taxpayer_id: string;
  tin: string;
  tax_type: string;
  registered_name: string;
  business_name: string;
  email: string;
  eis_cert_id: string;
  ptt_number: string;
  key_id: string;
  public_key_json: string;
  new_eis_sequence: number;
  branch_cd: string;
  branch_name: string;
  branch_address: Record<string, unknown>;
  invoice_prefix: string;
  new_branch_sequence: number;
}

interface TaxpayerSecretRow {
  taxpayer_id: string;
  workspace_id: string;
  key_id: string;
  encrypted_private_key_jwk: string;
  encrypted_aes_key_hex: string;
  key_version: number;
}

export async function appendAuditEntry(
  serviceClient: SupabaseClient,
  params: {
    workspaceId: string;
    actorId: string | null;
    actor: string;
    action: string;
    taxpayerTin: string;
    entityType: string;
    entityId: string;
    details: string;
  },
): Promise<void> {
  const { error } = await serviceClient.rpc('append_audit_entry', {
    p_workspace_id: params.workspaceId,
    p_actor_id: params.actorId,
    p_actor: params.actor,
    p_action: params.action,
    p_taxpayer_tin: params.taxpayerTin,
    p_entity_type: params.entityType,
    p_entity_id: params.entityId,
    p_details: params.details,
  });
  if (error) {
    throw new Error(`Failed to append Annex B audit entry: ${error.message}`);
  }
}

export async function registerTaxpayerWithKeys(
  serviceClient: SupabaseClient,
  params: {
    workspaceId: string;
    actorId: string | null;
    actor: string;
    tin: string;
    taxType?: string;
    registeredName: string;
    businessName: string;
    email: string;
    eisCertId?: string | null;
    pttNumber?: string | null;
    headOfficeAddress?: Record<string, unknown> | null;
  },
): Promise<Record<string, unknown>> {
  const normTin = normalizeTin9(params.tin);
  const rawCert = params.eisCertId?.trim() ?? '';
  const cert =
    rawCert.length > 0
      ? rawCert.toUpperCase().slice(0, 8)
      : `EC${normTin.slice(0, 6)}`;
  const ptt =
    params.pttNumber?.trim() && params.pttNumber.trim().length > 0
      ? params.pttNumber.trim()
      : `PTT-2026-${normTin.slice(-4)}`;
  const address = normalizeAddress(params.headOfficeAddress);

  const bundle = await generateTaxpayerCryptoBundle(normTin, cert);
  const encPrivate = await encryptVaultSecret(bundle.privateKeyJson);
  const encAes = await encryptVaultSecret(bundle.aesKeyHex);

  const { data: tp, error: tpErr } = await serviceClient
    .from('taxpayers')
    .insert({
      workspace_id: params.workspaceId,
      tin: normTin,
      tax_type: params.taxType === 'NON_VAT' ? 'NON_VAT' : 'VAT',
      registered_name: params.registeredName.trim(),
      business_name: params.businessName.trim(),
      email: params.email.trim(),
      eis_cert_id: cert,
      ptt_number: ptt,
      key_id: bundle.keyId,
      public_key_json: bundle.publicKeyJson,
      last_eis_sequence: 0,
    })
    .select('*')
    .single();

  if (tpErr || !tp) {
    throw new Error(`Failed to register taxpayer: ${tpErr?.message}`);
  }

  const { data: branch, error: brErr } = await serviceClient
    .from('taxpayer_branches')
    .insert({
      workspace_id: params.workspaceId,
      taxpayer_id: tp.id,
      branch_cd: '0000',
      branch_name: 'Head Office',
      address,
      last_sequence: 0,
      invoice_prefix: 'SI-0000',
    })
    .select('*')
    .single();

  if (brErr || !branch) {
    throw new Error(`Failed to create Head Office branch: ${brErr?.message}`);
  }

  const { error: secErr } = await serviceClient.rpc('upsert_taxpayer_secret', {
    p_taxpayer_id: tp.id,
    p_workspace_id: params.workspaceId,
    p_key_id: bundle.keyId,
    p_encrypted_private_key_jwk: encPrivate,
    p_encrypted_aes_key_hex: encAes,
    p_increment_version: false,
  });

  if (secErr) {
    throw new Error(`Failed to store taxpayer vault secret: ${secErr.message}`);
  }

  // Gene - Dec, 5, 2026: record initial active public key in history for audit & verification
  await serviceClient.from('taxpayer_key_history').insert({
    workspace_id: params.workspaceId,
    taxpayer_id: tp.id,
    key_id: bundle.keyId,
    key_version: 1,
    public_key_json: bundle.publicKeyJson,
    cert_serial: `ORUS-${normTin}-${cert}`,
    status: 'ACTIVE',
  });

  await appendAuditEntry(serviceClient, {
    workspaceId: params.workspaceId,
    actorId: params.actorId,
    actor: params.actor,
    action: 'REGISTER_TAXPAYER_TIN',
    taxpayerTin: normTin,
    entityType: 'TaxpayerProfile',
    entityId: String(tp.id),
    details: `Registered ${tp.registered_name} (TIN ${normTin}, Cert ${cert}, RSA-2048 + AES-256 keys provisioned in private vault).`,
  });

  return {
    id: tp.id,
    workspaceId: tp.workspace_id,
    tin: tp.tin,
    taxType: tp.tax_type,
    registeredName: tp.registered_name,
    businessName: tp.business_name,
    email: tp.email,
    eisCertId: tp.eis_cert_id,
    pttNumber: tp.ptt_number,
    keyId: tp.key_id,
    publicKeyPem: tp.public_key_json,
    branches: [
      {
        branchCd: branch.branch_cd,
        branchName: branch.branch_name,
        address: branch.address,
        lastSequence: Number(branch.last_sequence),
        invoicePrefix: branch.invoice_prefix,
      },
    ],
  };
}

export async function addTaxpayerBranch(
  serviceClient: SupabaseClient,
  params: {
    workspaceId: string;
    taxpayerId: string;
    actorId: string | null;
    actor: string;
    branchCd: string;
    branchName: string;
    address?: Record<string, unknown> | null;
    invoicePrefix?: string | null;
  },
): Promise<Record<string, unknown>> {
  const normCd = normalizeBranchCd(params.branchCd);
  const { data: tp, error: tpErr } = await serviceClient
    .from('taxpayers')
    .select('id, tin, workspace_id')
    .eq('id', params.taxpayerId)
    .eq('workspace_id', params.workspaceId)
    .maybeSingle();

  if (tpErr || !tp) {
    throw new Error('Taxpayer not found in workspace.');
  }

  const prefix =
    params.invoicePrefix?.trim() && params.invoicePrefix.trim().length > 0
      ? params.invoicePrefix.trim()
      : `SI-${normCd}`;

  const { data: branch, error: brErr } = await serviceClient
    .from('taxpayer_branches')
    .insert({
      workspace_id: params.workspaceId,
      taxpayer_id: tp.id,
      branch_cd: normCd,
      branch_name: params.branchName.trim(),
      address: normalizeAddress(params.address),
      last_sequence: 0,
      invoice_prefix: prefix,
    })
    .select('*')
    .single();

  if (brErr || !branch) {
    throw new Error(`Failed to add branch: ${brErr?.message}`);
  }

  await appendAuditEntry(serviceClient, {
    workspaceId: params.workspaceId,
    actorId: params.actorId,
    actor: params.actor,
    action: 'ADD_BRANCH',
    taxpayerTin: String(tp.tin),
    entityType: 'TaxpayerBranch',
    entityId: normCd,
    details: `Added Branch ${normCd} (${branch.branch_name}) under TIN ${tp.tin}.`,
  });

  return {
    branchCd: branch.branch_cd,
    branchName: branch.branch_name,
    address: branch.address,
    lastSequence: Number(branch.last_sequence),
    invoicePrefix: branch.invoice_prefix,
  };
}

export async function rotateTaxpayerVaultKeys(
  serviceClient: SupabaseClient,
  params: {
    workspaceId: string;
    taxpayerId: string;
    actorId: string | null;
    actor: string;
  },
): Promise<Record<string, unknown>> {
  const { data: tp, error: tpErr } = await serviceClient
    .from('taxpayers')
    .select('id, tin, eis_cert_id, workspace_id')
    .eq('id', params.taxpayerId)
    .eq('workspace_id', params.workspaceId)
    .maybeSingle();

  if (tpErr || !tp) {
    throw new Error('Taxpayer not found in workspace.');
  }

  const bundle = await generateTaxpayerCryptoBundle(
    String(tp.tin),
    String(tp.eis_cert_id),
  );
  const encPrivate = await encryptVaultSecret(bundle.privateKeyJson);
  const encAes = await encryptVaultSecret(bundle.aesKeyHex);

  const { error: updErr } = await serviceClient
    .from('taxpayers')
    .update({
      key_id: bundle.keyId,
      public_key_json: bundle.publicKeyJson,
    })
    .eq('id', tp.id)
    .eq('workspace_id', params.workspaceId);

  if (updErr) {
    throw new Error(`Failed to update taxpayer public key: ${updErr.message}`);
  }

  const { error: secErr } = await serviceClient.rpc('upsert_taxpayer_secret', {
    p_taxpayer_id: tp.id,
    p_workspace_id: params.workspaceId,
    p_key_id: bundle.keyId,
    p_encrypted_private_key_jwk: encPrivate,
    p_encrypted_aes_key_hex: encAes,
    p_increment_version: true,
  });

  if (secErr) {
    throw new Error(`Failed to rotate taxpayer vault secret: ${secErr.message}`);
  }

  // Gene - Dec, 5, 2026: retire old key in history and record new version instead of losing prior public keys
  await serviceClient
    .from('taxpayer_key_history')
    .update({ status: 'ROTATED', rotated_at: new Date().toISOString() })
    .eq('taxpayer_id', tp.id)
    .eq('status', 'ACTIVE');

  const { data: secRow } = await serviceClient.rpc('get_taxpayer_secret', {
    p_taxpayer_id: tp.id,
  });
  const rowObj = Array.isArray(secRow) ? secRow[0] : secRow;
  const nextVer = Number(rowObj?.key_version ?? 1);

  await serviceClient.from('taxpayer_key_history').insert({
    workspace_id: params.workspaceId,
    taxpayer_id: tp.id,
    key_id: bundle.keyId,
    key_version: nextVer,
    public_key_json: bundle.publicKeyJson,
    cert_serial: `ORUS-${tp.tin}-${tp.eis_cert_id}-V${nextVer}`,
    status: 'ACTIVE',
  });

  await serviceClient
    .from('taxpayers')
    .update({
      cert_expires_at: new Date(Date.now() + 365 * 24 * 60 * 60 * 1000).toISOString(),
    })
    .eq('id', tp.id);

  await appendAuditEntry(serviceClient, {
    workspaceId: params.workspaceId,
    actorId: params.actorId,
    actor: params.actor,
    action: 'ROTATE_JWS_AES_KEYS',
    taxpayerTin: String(tp.tin),
    entityType: 'TaxpayerProfile',
    entityId: String(tp.id),
    details: `Rotated RSA-2048 JWS keypair (${bundle.keyId}) and AES-256 key.`,
  });

  return {
    id: tp.id,
    keyId: bundle.keyId,
    publicKeyPem: bundle.publicKeyJson,
  };
}

async function resolveTaxpayerId(
  serviceClient: SupabaseClient,
  workspaceId: string,
  requestedTaxpayerId?: string | null,
): Promise<string> {
  if (requestedTaxpayerId && requestedTaxpayerId.trim().length > 0) {
    const { data, error } = await serviceClient
      .from('taxpayers')
      .select('id')
      .eq('id', requestedTaxpayerId.trim())
      .eq('workspace_id', workspaceId)
      .maybeSingle();
    if (error || !data) {
      throw new Error('Taxpayer profile not found in workspace.');
    }
    return String(data.id);
  }

  const { data, error } = await serviceClient
    .from('taxpayers')
    .select('id')
    .eq('workspace_id', workspaceId)
    .order('created_at', { ascending: true })
    .limit(1)
    .maybeSingle();
  if (error || !data) {
    throw new Error('No Taxpayer TIN registered in workspace yet.');
  }
  return String(data.id);
}

async function loadDecryptedTaxpayerSecret(
  serviceClient: SupabaseClient,
  taxpayerId: string,
): Promise<{ privateKeyJson: string; aesKeyHex: string }> {
  const { data, error } = await serviceClient.rpc('get_taxpayer_secret', {
    p_taxpayer_id: taxpayerId,
  });
  const row = Array.isArray(data)
    ? (data[0] as TaxpayerSecretRow | undefined)
    : (data as TaxpayerSecretRow | null);
  if (error || !row) {
    throw new Error(
      `Taxpayer secret missing from vault: ${error?.message ?? taxpayerId}`,
    );
  }
  return {
    privateKeyJson: await decryptVaultSecret(row.encrypted_private_key_jwk),
    aesKeyHex: await decryptVaultSecret(row.encrypted_aes_key_hex),
  };
}

export function serializeInvoiceRow(
  row: Record<string, unknown>,
): Record<string, unknown> {
  /*
  return {
    id: row['id'],
    taxpayerId: row['taxpayer_id'],
    branchCd: row['branch_cd'],
    sourceSystem: row['source_system'],
    externalRefId: row['external_ref_id'],
    direction: row['direction'],
    isPaid: row['is_paid'],
    payload: row['payload'],
    jwsToken: row['jws_token'],
    aesEnvelope: row['aes_envelope'],
    status: row['status'],
    retryCount: Number(row['retry_count'] ?? 0),
    nextRetryAt: row['next_retry_at'],
    threeDayDeadlineAt: row['three_day_deadline_at'],
    lastReceipt: row['last_receipt'],
    createdAt: row['created_at'],
  };
  */
  // Gene - Dec, 30, 2026: include amountPaid, paymentStatus, and dueDate in serialized invoice row
  const payload = (row['payload'] as Record<string, unknown> | undefined) ?? {};
  const summary = (payload['Summary'] as Record<string, unknown> | undefined) ?? {};
  const totalDue = Number(row['total_amount_due'] ?? summary['TotalAmountDue'] ?? 0);
  const isPaid = row['is_paid'] === true;
  const issueDtm = String(row['issue_dtm'] ?? payload['IssueDtm'] ?? '');
  return {
    id: row['id'],
    taxpayerId: row['taxpayer_id'],
    branchCd: row['branch_cd'],
    sourceSystem: row['source_system'],
    externalRefId: row['external_ref_id'],
    direction: row['direction'],
    isPaid,
    amountPaid: row['amount_paid'] != null ? Number(row['amount_paid']) : (isPaid ? totalDue : 0),
    paymentStatus: String(row['payment_status'] ?? (isPaid ? 'PAID' : 'UNPAID')),
    dueDate: row['due_date'] != null ? String(row['due_date']).slice(0, 10) : issueDtm.slice(0, 10),
    payload: row['payload'],
    jwsToken: row['jws_token'],
    aesEnvelope: row['aes_envelope'],
    status: row['status'],
    retryCount: Number(row['retry_count'] ?? 0),
    nextRetryAt: row['next_retry_at'],
    threeDayDeadlineAt: row['three_day_deadline_at'],
    lastReceipt: row['last_receipt'],
    createdAt: row['created_at'],
  };
}

// Gene - Dec, 5, 2026: enrich buyer/vendor TIN and tax codes from workspace directory, fix PURCHASE Seller/Buyer direction, and log DLQ/webhooks/attempts
async function enrichInputWithMiddlewareRules(
  serviceClient: SupabaseClient,
  workspaceId: string,
  input: CanonicalIngestInput,
): Promise<CanonicalIngestInput> {
  const connectorKey = input.sourceSystem.toLowerCase();
  const [{ data: mappings }, { data: cps }] = await Promise.all([
    serviceClient
      .from('tax_code_mappings')
      .select('external_tax_code, bir_tax_classification, default_atc_code')
      .eq('workspace_id', workspaceId)
      .eq('is_active', true)
      .in('connector', [connectorKey, input.sourceSystem]),
    serviceClient
      .from('counterparties')
      .select('tin, branch_cd, registered_name, buyer_category, default_atc_code, address')
      .eq('workspace_id', workspaceId),
  ]);

  const mapByCode = new Map<
    string,
    { birClass: string; defaultAtc: string | null }
  >();
  for (const m of mappings ?? []) {
    mapByCode.set(String(m.external_tax_code).toUpperCase(), {
      birClass: String(m.bir_tax_classification),
      defaultAtc: m.default_atc_code ? String(m.default_atc_code) : null,
    });
  }

  let buyerTin = input.buyerTin ?? null;
  let buyerBranchCd = input.buyerBranchCd ?? null;
  let buyerAddress = input.buyerAddress ?? null;
  let buyerCategory = input.buyerCategory;
  let cpDefaultAtc: string | null = null;

  const normInputTin =
    buyerTin && buyerTin.trim().length > 0 ? normalizeTin9(buyerTin) : null;
  const targetName = input.buyerName.trim().toLowerCase();

  const matchedCp = (cps ?? []).find((c) => {
    if (normInputTin && c.tin && String(c.tin) === normInputTin) return true;
    return String(c.registered_name ?? '').trim().toLowerCase() === targetName;
  });

  if (matchedCp) {
    if (!normInputTin && matchedCp.tin) {
      buyerTin = String(matchedCp.tin);
    }
    if ((!buyerBranchCd || buyerBranchCd.trim().length === 0) && matchedCp.branch_cd) {
      buyerBranchCd = String(matchedCp.branch_cd);
    }
    if (!buyerAddress && matchedCp.address && Object.keys(matchedCp.address).length > 0) {
      buyerAddress = normalizeAddress(matchedCp.address as Record<string, unknown>);
    }
    if (buyerCategory === 'REGULAR' && matchedCp.buyer_category) {
      buyerCategory = String(matchedCp.buyer_category);
    }
    if (matchedCp.default_atc_code) {
      cpDefaultAtc = String(matchedCp.default_atc_code);
    }
  }

  const enrichedItems = input.items.map((item) => {
    const rawClass = item.taxClassification?.trim() ?? '';
    const mapped = rawClass ? mapByCode.get(rawClass.toUpperCase()) : undefined;
    return {
      ...item,
      taxClassification: mapped ? mapped.birClass : item.taxClassification,
      atcCode: item.atcCode ?? mapped?.defaultAtc ?? cpDefaultAtc ?? null,
    };
  });

  return {
    ...input,
    buyerTin,
    buyerBranchCd,
    buyerAddress,
    buyerCategory,
    transClass: input.transClass ?? (buyerTin && buyerTin.trim().length > 0 ? 'B2B' : 'B2C'),
    items: enrichedItems,
  };
}

export async function ingestAndTransmitInvoice(
  serviceClient: SupabaseClient,
  params: {
    workspaceId: string;
    actorId: string | null;
    actor: string;
    input: CanonicalIngestInput;
    forceInvalidPayload?: boolean;
    connectionId?: string | null;
    batchId?: string | null;
    rawSourcePayload?: Record<string, unknown> | null;
    skipEnrichment?: boolean;
  },
): Promise<Record<string, unknown>> {
  const { workspaceId, actorId, actor } = params;
  const input = params.skipEnrichment
    ? params.input
    : await enrichInputWithMiddlewareRules(
        serviceClient,
        workspaceId,
        params.input,
      );
  const targetTaxpayerId = await resolveTaxpayerId(
    serviceClient,
    workspaceId,
    input.taxpayerId,
  );

  // Gene - Dec, 4, 2026: return existing invoice before burning sequences when externalRefId was already synced
  const externalRef = input.externalRefId?.trim();
  if (externalRef && externalRef.length > 0) {
    const { data: existing } = await serviceClient
      .from('invoices')
      .select('*')
      .eq('workspace_id', workspaceId)
      .eq('taxpayer_id', targetTaxpayerId)
      .eq('source_system', input.sourceSystem)
      .eq('external_ref_id', externalRef)
      .neq('status', 'REJECTED')
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();

    if (existing) {
      return {
        ...serializeInvoiceRow(existing as Record<string, unknown>),
        duplicateSkipped: true,
      };
    }
  }

  const parsedIssue = input.issueDtm ? new Date(input.issueDtm) : null;
  const issueDate =
    parsedIssue && !Number.isNaN(parsedIssue.getTime())
      ? parsedIssue
      : nowInManilaDate();

  // Gene - Dec, 30, 2026: block locked fiscal periods before reserving gapless invoice sequence numbers
  const issueYm = formatBirDateTime(issueDate).slice(0, 7);
  const { data: lockedPeriod } = await serviceClient
    .from('fiscal_period_locks')
    .select('id')
    .eq('taxpayer_id', targetTaxpayerId)
    .eq('period_ym', issueYm)
    .eq('is_locked', true)
    .maybeSingle();
  if (lockedPeriod) {
    throw new Error(
      `PERIOD_LOCKED: Fiscal period ${issueYm} is closed and locked for taxpayer ${targetTaxpayerId}.`,
    );
  }

  const normBranch = normalizeBranchCd(input.branchCd);
  const { data: seqData, error: seqErr } = await serviceClient.rpc(
    'reserve_invoice_sequences',
    {
      p_taxpayer_id: targetTaxpayerId,
      p_branch_cd: normBranch,
    },
  );
  const seqRow = Array.isArray(seqData)
    ? (seqData[0] as ReservedSequenceRow | undefined)
    : (seqData as ReservedSequenceRow | null);
  if (seqErr || !seqRow) {
    throw new Error(
      `Failed to reserve gapless BIR invoice sequence: ${seqErr?.message ?? 'unknown'}`,
    );
  }

  // Gene - Dec, 30, 2026: moved issueDate resolution before reserve_invoice_sequences for period lock guard
  // const parsedIssue = input.issueDtm ? new Date(input.issueDtm) : null;
  // // const issueDate =
  // //   parsedIssue && !Number.isNaN(parsedIssue.getTime())
  // //     ? parsedIssue
  // //     : new Date();
  // const issueDate =
  //   parsedIssue && !Number.isNaN(parsedIssue.getTime())
  //     ? parsedIssue
  //     : nowInManilaDate();

  const eisUniqueId = buildEisUniqueId(
    issueDate,
    seqRow.eis_cert_id,
    Number(seqRow.new_eis_sequence),
  );
  const compInvoiceId =
    input.compInvoiceId && input.compInvoiceId.trim().length > 0
      ? input.compInvoiceId.trim()
      : `${seqRow.invoice_prefix}-${Number(seqRow.new_branch_sequence).toString().padStart(6, '0')}`;

  // const computed = computeBirTaxBreakdown(input.items, seqRow.tax_type, {
  //   buyerCategory: input.buyerCategory,
  //   otherChargesAmt: input.otherChargesAmt,
  // });
  // Gene - Dec, 30, 2026: apply optional foreign currency conversion alongside PHP BIR breakdown
  const computed = computeBirTaxBreakdownWithFx(input.items, seqRow.tax_type, {
    buyerCategory: input.buyerCategory,
    otherChargesAmt: input.otherChargesAmt,
    curCd: input.curCd,
    fxRate: input.fxRate,
  });

  const normCounterpartyTin =
    input.buyerTin && input.buyerTin.trim().length > 0
      ? normalizeTin9(input.buyerTin)
      : null;

  const isPurchase = input.direction === 'PURCHASE';
  const taxpayerPartyAddr = normalizeAddress(seqRow.branch_address);

  const sellerBlock = isPurchase
    ? {
        TIN: params.forceInvalidPayload ? '' : (normCounterpartyTin ?? '000000000'),
        BranchCd: normCounterpartyTin
          ? normalizeBranchCd(input.buyerBranchCd)
          : '0000',
        Type: 'VAT',
        RegNm: input.buyerName.trim(),
        BusinessNm: input.buyerName.trim(),
        Address: normalizeAddress(
          (input.buyerAddress as Record<string, unknown> | null) ?? null,
        ),
        Email: 'vendor@example.ph',
      }
    : {
        TIN: seqRow.tin,
        BranchCd: seqRow.branch_cd,
        Type: seqRow.tax_type,
        RegNm: seqRow.registered_name,
        BusinessNm: seqRow.business_name,
        Address: taxpayerPartyAddr,
        Email: seqRow.email,
      };

  const buyerBlock = isPurchase
    ? {
        TIN: seqRow.tin,
        BranchCd: seqRow.branch_cd,
        RegNm: seqRow.registered_name,
        Address: taxpayerPartyAddr,
        BuyerCategory: 'REGULAR',
        OsacaPwdId: null,
      }
    : {
        TIN: params.forceInvalidPayload ? null : normCounterpartyTin,
        BranchCd: normCounterpartyTin
          ? normalizeBranchCd(input.buyerBranchCd)
          : null,
        RegNm: input.buyerName.trim(),
        Address: input.buyerAddress ?? null,
        BuyerCategory: input.buyerCategory,
        OsacaPwdId: input.osacaPwdId ?? null,
      };

  const payload: BirEisPayloadV201 = {
    SchemaVer: 'v2.01',
    SystemType: input.systemType,
    EisUniqueId: eisUniqueId,
    CompInvoiceId: compInvoiceId,
    IssueDtm: formatBirDateTime(issueDate),
    DocType: input.docType,
    TransClass: input.transClass ?? (normCounterpartyTin ? 'B2B' : 'B2C'),
    CorrYN:
      input.corrYN ??
      (input.docType === '03' || input.docType === '04' ? 'Y' : 'N'),
    CorrectionCd: input.correctionCd ?? null,
    RefEisUniqueId: input.refEisUniqueId ?? null,
    Currency: 'PHP',
    ...(computed.curCd !== 'PHP'
      ? {
          CurCd: computed.curCd,
          FxRate: computed.fxRate,
          ForeignTotalAmountDue: computed.foreignTotalAmountDue ?? undefined,
        }
      : {}),
    Seller: sellerBlock,
    Buyer: buyerBlock,
    ItemList: computed.itemList,
    Summary: computed.summary,
  };

  const secrets = await loadDecryptedTaxpayerSecret(
    serviceClient,
    seqRow.taxpayer_id,
  );
  const jwsToken = await signBirPayloadJws(
    payload,
    secrets.privateKeyJson,
    seqRow.key_id,
  );
  const aesEnvelope = await encryptJwsWithAes256(jwsToken, secrets.aesKeyHex);

  const gwConfig = await loadWorkspaceGatewayConfig(serviceClient, workspaceId);
  const receipt = await transmitEnvelope(serviceClient, gwConfig, aesEnvelope, {
    tin: seqRow.tin,
    eisCertId: seqRow.eis_cert_id,
    pttNumber: seqRow.ptt_number,
    publicKeyJson: seqRow.public_key_json,
    aesKeyHex: secrets.aesKeyHex,
    // Gene - Dec, 25, 2026: pass signing key for BIR ORUS OAuth2 client-assertion
    privateKeyJson: secrets.privateKeyJson,
    keyId: seqRow.key_id,
  });

  const deadline = new Date(issueDate.getTime() + 3 * 24 * 60 * 60 * 1000);
  const status = receipt.accepted
    ? 'TRANSMITTED'
    : receipt.ackCode === 'NET503'
    ? 'QUEUED_RETRY'
    : 'REJECTED';
  const nextRetryAt =
    status === 'QUEUED_RETRY'
      ? new Date(Date.now() + 5 * 60 * 1000).toISOString()
      : null;

  const resolvedDueDate =
    input.dueDate && /^\d{4}-\d{2}-\d{2}$/.test(input.dueDate.trim())
      ? input.dueDate.trim()
      : payload.IssueDtm.slice(0, 10);
  const initialAmountPaid = input.isPaid ? computed.summary.TotalAmountDue : 0;
  const initialPaymentStatus = input.isPaid ? 'PAID' : 'UNPAID';

  const { data: insertedInv, error: invErr } = await serviceClient
    .from('invoices')
    .insert({
      workspace_id: workspaceId,
      taxpayer_id: seqRow.taxpayer_id,
      branch_cd: seqRow.branch_cd,
      connection_id: params.connectionId ?? null,
      batch_id: params.batchId ?? null,
      eis_unique_id: eisUniqueId,
      comp_invoice_id: compInvoiceId,
      issue_dtm: payload.IssueDtm,
      doc_type: payload.DocType,
      trans_class: payload.TransClass,
      system_type: payload.SystemType,
      source_system: input.sourceSystem,
      external_ref_id: input.externalRefId ?? null,
      direction: input.direction,
      is_paid: input.isPaid,
      currency_code: computed.curCd,
      fx_rate: computed.fxRate,
      foreign_total_due: computed.foreignTotalAmountDue,
      amount_paid: initialAmountPaid,
      payment_status: initialPaymentStatus,
      due_date: resolvedDueDate,
      correction_cd: payload.CorrectionCd ?? null,
      ref_eis_unique_id: payload.RefEisUniqueId,
      gross_sales_amt: computed.summary.GrossSalesAmt,
      total_discount_amt: computed.summary.TotalDiscountAmt,
      sc_pwd_discount_amt: computed.summary.ScPwdDiscountAmt,
      net_sales: computed.summary.NetSales,
      vatable_sales: computed.summary.VATableSales,
      vat_exempt_sales: computed.summary.VATExemptSales,
      zero_rated_sales: computed.summary.ZeroRatedSales,
      vat_amt: computed.summary.VATAmt,
      withholding_tax_amt: computed.summary.WithholdingTaxAmt,
      other_charges_amt: computed.summary.OtherChargesAmt,
      total_amount_due: computed.summary.TotalAmountDue,
      payload,
      jws_token: jwsToken,
      aes_envelope: aesEnvelope,
      status,
      retry_count: status === 'QUEUED_RETRY' ? 1 : 0,
      next_retry_at: nextRetryAt,
      three_day_deadline_at: deadline.toISOString(),
      last_receipt: receipt,
      created_by: actorId,
    })
    .select('*')
    .single();

  if (invErr || !insertedInv) {
    if (invErr?.code === '23505' && externalRef) {
      const { data: dup } = await serviceClient
        .from('invoices')
        .select('*')
        .eq('workspace_id', workspaceId)
        .eq('taxpayer_id', targetTaxpayerId)
        .eq('source_system', input.sourceSystem)
        .eq('external_ref_id', externalRef)
        .neq('status', 'REJECTED')
        .order('created_at', { ascending: false })
        .limit(1)
        .maybeSingle();
      if (dup) {
        return {
          ...serializeInvoiceRow(dup as Record<string, unknown>),
          duplicateSkipped: true,
        };
      }
    }
    throw new Error(`Failed to persist invoice: ${invErr?.message}`);
  }

  await serviceClient.from('transmission_attempts').insert({
    workspace_id: workspaceId,
    invoice_id: insertedInv.id,
    eis_unique_id: eisUniqueId,
    attempt_no: 1,
    gateway_tier: receipt.gatewayTier,
    http_status: receipt.httpStatus ?? (receipt.accepted ? 200 : 400),
    ack_code: receipt.ackCode,
    bir_ack_id: receipt.birAckId,
    latency_ms: receipt.latencyMs ?? 0,
    errors: receipt.errors ?? [],
  });

  if (status === 'REJECTED') {
    await serviceClient.from('dead_letter_queue').insert({
      workspace_id: workspaceId,
      taxpayer_id: seqRow.taxpayer_id,
      invoice_id: insertedInv.id,
      connection_id: params.connectionId ?? null,
      source_system: input.sourceSystem,
      external_ref_id: input.externalRefId ?? null,
      error_code: receipt.ackCode,
      error_messages: receipt.errors ?? [receipt.message],
      raw_source_payload: params.rawSourcePayload ?? {},
      canonical_payload: input as unknown as Record<string, unknown>,
      status: 'OPEN',
    });

    await serviceClient.from('compliance_alerts').insert({
      workspace_id: workspaceId,
      taxpayer_id: seqRow.taxpayer_id,
      severity: 'WARNING',
      alert_type: 'DLQ_OPEN',
      entity_id: eisUniqueId,
      message: `${compInvoiceId} rejected by BIR (${receipt.ackCode}); queued in Dead-Letter Workbench.`,
    });
  }

  // Update ERP connection counters when applicable
  const connId = params.connectionId ?? null;
  if (connId) {
    const { data: conn } = await serviceClient
      .from('erp_connections')
      .select('synced_count, failed_count')
      .eq('id', connId)
      .maybeSingle();
    if (conn) {
      await serviceClient
        .from('erp_connections')
        .update({
          synced_count: Number(conn.synced_count ?? 0) + (status === 'REJECTED' ? 0 : 1),
          failed_count: Number(conn.failed_count ?? 0) + (status === 'REJECTED' ? 1 : 0),
          last_synced_at: new Date().toISOString(),
        })
        .eq('id', connId);
    }
  }

  await enqueueOutboundWebhook(serviceClient, {
    workspaceId,
    connectionId: connId,
    invoiceId: String(insertedInv.id),
    sourceSystem: input.sourceSystem,
    docType: payload.DocType,
    status,
    payload: payload as unknown as Record<string, unknown>,
    receipt: receipt as unknown as Record<string, unknown>,
  });

  if (status !== 'REJECTED') {
    /*
    const journalDrafts = createJournalEntriesForInvoice({
      direction: input.direction,
      isPaid: input.isPaid,
      sourceSystem: input.sourceSystem,
      payload,
    });
    */
    // Gene - Dec, 30, 2026: pass workspace custom COA accounts into journal generator
    const customAccounts = await loadWorkspaceCustomAccounts(
      serviceClient,
      workspaceId,
    );
    const journalDrafts = createJournalEntriesForInvoice({
      direction: input.direction,
      isPaid: input.isPaid,
      sourceSystem: input.sourceSystem,
      payload,
      customAccounts,
    });

    for (const draft of journalDrafts) {
      const { data: jeRow, error: jeErr } = await serviceClient
        .from('cas_journal_entries')
        .insert({
          workspace_id: workspaceId,
          taxpayer_id: seqRow.taxpayer_id,
          invoice_id: insertedInv.id,
          branch_cd: seqRow.branch_cd,
          book_type: draft.bookType,
          entry_date: draft.entryDate,
          reference_no: draft.referenceNo,
          eis_unique_id: draft.eisUniqueId,
          counterparty_name: draft.counterpartyName,
          counterparty_tin: draft.counterpartyTin,
          particulars: draft.particulars,
          total_debit: draft.totalDebit,
          total_credit: draft.totalCredit,
          created_by: actorId,
        })
        .select('id')
        .single();

      if (jeErr || !jeRow) {
        throw new Error(`Failed to post CAS journal entry: ${jeErr?.message}`);
      }

      if (draft.lines.length > 0) {
        const lineRows = draft.lines.map((ln, idx) => ({
          workspace_id: workspaceId,
          journal_entry_id: jeRow.id,
          line_no: idx + 1,
          account_code: ln.accountCode,
          account_name: ln.accountName,
          debit: ln.debit,
          credit: ln.credit,
        }));
        const { error: lineErr } = await serviceClient
          .from('cas_journal_lines')
          .insert(lineRows);
        if (lineErr) {
          throw new Error(`Failed to post CAS journal lines: ${lineErr.message}`);
        }
      }
    }
  }

  await appendAuditEntry(serviceClient, {
    workspaceId,
    actorId,
    actor,
    action: `EIS_INGEST_${status}`,
    taxpayerTin: seqRow.tin,
    entityType: 'Invoice',
    entityId: eisUniqueId,
    details: `${compInvoiceId} | ${receipt.ackCode} | NetSales PHP ${computed.summary.NetSales.toFixed(2)} | VAT PHP ${computed.summary.VATAmt.toFixed(2)} | CWT PHP ${computed.summary.WithholdingTaxAmt.toFixed(2)}`,
  });

  return serializeInvoiceRow(insertedInv as Record<string, unknown>);
}

// Gene - Dec, 25, 2026: exponential backoff with jitter (5m, 15m, 45m, 2h, 6h) clamped before 3-day SLA deadline
export function computeRetryNextAt(
  retryCount: number,
  deadlineIso: string,
  nowMs: number = Date.now(),
): string {
  const scheduleMinutes = [5, 15, 45, 120, 360];
  const idx = Math.max(
    0,
    Math.min(scheduleMinutes.length - 1, Math.trunc(retryCount) - 1),
  );
  const baseMs = scheduleMinutes[idx] * 60 * 1000;
  const jitterFactor = 0.9 + Math.random() * 0.2;
  const delayMs = Math.round(baseMs * jitterFactor);

  let targetMs = nowMs + delayMs;
  const deadlineMs = new Date(deadlineIso).getTime();
  if (Number.isFinite(deadlineMs)) {
    const capMs = deadlineMs > nowMs + 1000 ? deadlineMs - 1000 : deadlineMs;
    targetMs = Math.min(targetMs, capMs);
  }
  return new Date(targetMs).toISOString();
}

export async function processWorkspaceRetryQueue(
  serviceClient: SupabaseClient,
  params: {
    workspaceId?: string | null;
    actorId?: string | null;
    actor?: string;
    dueOnly?: boolean;
  },
): Promise<{ processed: number; succeeded: number; stillQueued: number }> {
  let query = serviceClient
    .from('invoices')
    .select(
      // 'id, workspace_id, taxpayer_id, eis_unique_id, aes_envelope, retry_count, next_retry_at',
      // Gene - Dec, 25, 2026: include three_day_deadline_at to clamp retry backoff
      'id, workspace_id, taxpayer_id, eis_unique_id, aes_envelope, retry_count, next_retry_at, three_day_deadline_at',
    )
    .eq('status', 'QUEUED_RETRY')
    .order('created_at', { ascending: true });

  if (params.workspaceId) {
    query = query.eq('workspace_id', params.workspaceId);
  }
  if (params.dueOnly) {
    // query = query.lte('next_retry_at', new Date().toISOString());
    // Gene - Dec, 23, 2026: pick up queued invoices whose next_retry_at is null as well as past due
    query = query.or(
      `next_retry_at.is.null,next_retry_at.lte.${new Date().toISOString()}`,
    );
  }

    const { data: queued, error } = await query.limit(100);
  if (error) {
    throw new Error(`Failed to query retry queue: ${error.message}`);
  }

  const rows = queued ?? [];
  let succeeded = 0;
  let stillQueued = 0;

  for (const inv of rows) {
    const wsId = String(inv.workspace_id);
    const tpId = String(inv.taxpayer_id);

    // const { data: fullInv } = await serviceClient
    //   .from('invoices')
    //   .select('source_system, external_ref_id, comp_invoice_id, connection_id, payload')
    //   .eq('id', inv.id)
    //   .single();
    // Gene - Dec, 25, 2026: fetch direction, branch_cd, and is_paid so retry rejections can reverse CAS entries and rebuild DLQ input
    const { data: fullInv } = await serviceClient
      .from('invoices')
      .select(
        'source_system, external_ref_id, comp_invoice_id, connection_id, branch_cd, direction, is_paid, payload',
      )
      .eq('id', inv.id)
      .single();

    const { data: tp } = await serviceClient
      .from('taxpayers')
      // .select('tin, eis_cert_id, ptt_number, public_key_json')
      .select('tin, eis_cert_id, ptt_number, public_key_json, key_id')
      .eq('id', tpId)
      .single();

    if (!tp) continue;
    const secrets = await loadDecryptedTaxpayerSecret(serviceClient, tpId);
    const gwConfig = await loadWorkspaceGatewayConfig(serviceClient, wsId);

    const receipt = await transmitEnvelope(
      serviceClient,
      gwConfig,
      inv.aes_envelope as AesGcmEnvelope,
      {
        tin: String(tp.tin),
        eisCertId: String(tp.eis_cert_id),
        pttNumber: String(tp.ptt_number),
        publicKeyJson: String(tp.public_key_json),
        aesKeyHex: secrets.aesKeyHex,
        privateKeyJson: secrets.privateKeyJson,
        keyId: String(tp.key_id ?? ''),
      },
      { allowDuplicateCheck: false },
    );

    const nextCount = Number(inv.retry_count ?? 0) + 1;
    let nextStatus = 'REJECTED';
    let nextRetryAt: string | null = null;

    if (receipt.accepted) {
      nextStatus = 'TRANSMITTED';
      succeeded += 1;
    } else if (receipt.ackCode === 'NET503') {
      nextStatus = 'QUEUED_RETRY';
      // const backoffMin = Math.min(60, 5 * Math.pow(2, Math.min(4, nextCount - 1)));
      // nextRetryAt = new Date(Date.now() + backoffMin * 60 * 1000).toISOString();
      // Gene - Dec, 25, 2026: schedule exponential backoff with jitter before 3-day SLA deadline
      nextRetryAt = computeRetryNextAt(
        nextCount,
        String(inv.three_day_deadline_at ?? ''),
      );
      stillQueued += 1;
    }

    await serviceClient.from('transmission_attempts').insert({
      workspace_id: wsId,
      invoice_id: inv.id,
      eis_unique_id: String(inv.eis_unique_id),
      attempt_no: nextCount,
      gateway_tier: receipt.gatewayTier,
      http_status: receipt.httpStatus ?? (receipt.accepted ? 200 : 503),
      ack_code: receipt.ackCode,
      bir_ack_id: receipt.birAckId,
      latency_ms: receipt.latencyMs ?? 0,
      errors: receipt.errors ?? [],
    });

    await serviceClient
      .from('invoices')
      .update({
        status: nextStatus,
        retry_count: nextCount,
        next_retry_at: nextRetryAt,
        last_receipt: receipt,
        updated_at: new Date().toISOString(),
      })
      .eq('id', inv.id);

    if (nextStatus === 'TRANSMITTED') {
      await enqueueOutboundWebhook(serviceClient, {
        workspaceId: wsId,
        connectionId: (fullInv?.connection_id as string | null) ?? null,
        invoiceId: String(inv.id),
        sourceSystem: String(fullInv?.source_system ?? 'IES_UI'),
        docType: String((fullInv?.payload as Record<string, unknown> | undefined)?.['DocType'] ?? '01'),
        status: nextStatus,
        payload: (fullInv?.payload as Record<string, unknown>) ?? {},
        receipt: receipt as unknown as Record<string, unknown>,
      });
      await appendAuditEntry(serviceClient, {
        workspaceId: wsId,
        actorId: params.actorId ?? null,
        actor: params.actor ?? 'worker.retry_queue',
        action: 'EIS_RETRY_TRANSMITTED',
        taxpayerTin: String(tp.tin),
        entityType: 'Invoice',
        entityId: String(inv.eis_unique_id),
        details: `Recovered via 3-day SLA queue on attempt #${nextCount}: ${receipt.birAckId}`,
      });
    // Gene - Dec, 23, 2026: push retry rejections into DLQ, raise alert, send webhook, and log audit entry
    // Gene - Dec, 25, 2026: post balanced GJ reversal for queued CAS entries and store CanonicalIngestInput in DLQ
    } else if (nextStatus === 'REJECTED') {
      const rejectedPayload = fullInv?.payload as BirEisPayloadV201 | undefined;
      const rejectedDir = String(fullInv?.direction ?? 'SALES');
      const rejectedIsPaid = fullInv?.is_paid === true;
      const rejectedSrc = String(fullInv?.source_system ?? 'IES_UI');

      if (rejectedPayload) {
        const reversalDrafts = createReversalJournalEntriesForRejectedInvoice({
          direction: rejectedDir,
          isPaid: rejectedIsPaid,
          sourceSystem: rejectedSrc,
          payload: rejectedPayload,
          ackCode: receipt.ackCode,
        });
        for (const draft of reversalDrafts) {
          const { data: jeRow } = await serviceClient
            .from('cas_journal_entries')
            .insert({
              workspace_id: wsId,
              taxpayer_id: tpId,
              invoice_id: inv.id,
              branch_cd: String(fullInv?.branch_cd ?? '0000'),
              book_type: draft.bookType,
              entry_date: draft.entryDate,
              reference_no: draft.referenceNo,
              eis_unique_id: draft.eisUniqueId,
              counterparty_name: draft.counterpartyName,
              counterparty_tin: draft.counterpartyTin,
              particulars: draft.particulars,
              total_debit: draft.totalDebit,
              total_credit: draft.totalCredit,
              created_by: params.actorId ?? null,
            })
            .select('id')
            .maybeSingle();
          if (jeRow && draft.lines.length > 0) {
            await serviceClient.from('cas_journal_lines').insert(
              draft.lines.map((ln, idx) => ({
                workspace_id: wsId,
                journal_entry_id: jeRow.id,
                line_no: idx + 1,
                account_code: ln.accountCode,
                account_name: ln.accountName,
                debit: ln.debit,
                credit: ln.credit,
              })),
            );
          }
        }
      }

      const canonicalForDlq = rejectedPayload
        ? (birPayloadToCanonicalInput(rejectedPayload, {
            taxpayerId: tpId,
            branchCd: String(fullInv?.branch_cd ?? '0000'),
            sourceSystem: rejectedSrc,
            externalRefId: (fullInv?.external_ref_id as string | null) ?? null,
            direction: rejectedDir,
            isPaid: rejectedIsPaid,
          }) as unknown as Record<string, unknown>)
        : {};

      /*
      await serviceClient.from('dead_letter_queue').insert({
        workspace_id: wsId,
        taxpayer_id: tpId,
        invoice_id: inv.id,
        connection_id: (fullInv?.connection_id as string | null) ?? null,
        source_system: String(fullInv?.source_system ?? 'IES_UI'),
        external_ref_id: (fullInv?.external_ref_id as string | null) ?? null,
        error_code: receipt.ackCode,
        error_messages: receipt.errors ?? [receipt.message],
        raw_source_payload: (fullInv?.payload as Record<string, unknown>) ?? {},
        canonical_payload: (fullInv?.payload as Record<string, unknown>) ?? {},
        status: 'OPEN',
      });
      */
      await serviceClient.from('dead_letter_queue').insert({
        workspace_id: wsId,
        taxpayer_id: tpId,
        invoice_id: inv.id,
        connection_id: (fullInv?.connection_id as string | null) ?? null,
        source_system: rejectedSrc,
        external_ref_id: (fullInv?.external_ref_id as string | null) ?? null,
        error_code: receipt.ackCode,
        error_messages: receipt.errors ?? [receipt.message],
        raw_source_payload: (fullInv?.payload as Record<string, unknown>) ?? {},
        canonical_payload: canonicalForDlq,
        status: 'OPEN',
      });
      await serviceClient.from('compliance_alerts').insert({
        workspace_id: wsId,
        taxpayer_id: tpId,
        severity: 'WARNING',
        alert_type: 'DLQ_OPEN',
        entity_id: String(inv.eis_unique_id),
        message: `${fullInv?.comp_invoice_id ?? inv.eis_unique_id} rejected on retry #${nextCount} (${receipt.ackCode}); queued in Dead-Letter Workbench.`,
      });
      await enqueueOutboundWebhook(serviceClient, {
        workspaceId: wsId,
        connectionId: (fullInv?.connection_id as string | null) ?? null,
        invoiceId: String(inv.id),
        sourceSystem: String(fullInv?.source_system ?? 'IES_UI'),
        docType: String((fullInv?.payload as Record<string, unknown> | undefined)?.['DocType'] ?? '01'),
        status: nextStatus,
        payload: (fullInv?.payload as Record<string, unknown>) ?? {},
        receipt: receipt as unknown as Record<string, unknown>,
      });
      await appendAuditEntry(serviceClient, {
        workspaceId: wsId,
        actorId: params.actorId ?? null,
        actor: params.actor ?? 'worker.retry_queue',
        action: 'EIS_RETRY_REJECTED',
        taxpayerTin: String(tp.tin),
        entityType: 'Invoice',
        entityId: String(inv.eis_unique_id),
        details: `Rejected on retry attempt #${nextCount}: ${receipt.ackCode}`,
      });
    }
  }

  return {
    processed: rows.length,
    succeeded,
    stillQueued,
  };
}

export async function seedDemoDataForWorkspace(
  serviceClient: SupabaseClient,
  params: {
    workspaceId: string;
    actorId: string | null;
    actor: string;
  },
): Promise<void> {
  const { count } = await serviceClient
    .from('taxpayers')
    .select('id', { count: 'exact', head: true })
    .eq('workspace_id', params.workspaceId);
  if ((count ?? 0) > 0) return;

  const tp = await registerTaxpayerWithKeys(serviceClient, {
    workspaceId: params.workspaceId,
    actorId: params.actorId,
    actor: params.actor,
    tin: '009123456',
    taxType: 'VAT',
    registeredName: 'Mabuhay Tech & Solutions Inc.',
    businessName: 'Mabuhay Tech PH',
    email: 'compliance@mabuhaytech.ph',
    eisCertId: 'EISC2026',
    pttNumber: 'PTT-RDO044-2026-0881',
    headOfficeAddress: {
      Street: '24F Ayala Tower One, Ayala Ave',
      Barangay: 'Bel-Air',
      City: 'Makati City',
      Province: 'Metro Manila',
      ZipCode: '1226',
    },
  });

  const taxpayerId = String(tp['id']);

  await addTaxpayerBranch(serviceClient, {
    workspaceId: params.workspaceId,
    taxpayerId,
    actorId: params.actorId,
    actor: params.actor,
    branchCd: '0001',
    branchName: 'BGC Bonifacio High Street POS Branch',
    address: {
      Street: '9th Ave cor High Street',
      Barangay: 'Fort Bonifacio',
      City: 'Taguig City',
      Province: 'Metro Manila',
      ZipCode: '1634',
    },
  });

  const demoInputs: CanonicalIngestInput[] = [
    {
      taxpayerId,
      branchCd: '0000',
      sourceSystem: 'IES_UI',
      systemType: 'CAS',
      docType: '02',
      transClass: 'B2B',
      direction: 'SALES',
      isPaid: false,
      buyerName: 'Bayanihan Retail Holdings Corp.',
      buyerTin: '008445566',
      buyerBranchCd: '0000',
      buyerCategory: 'REGULAR',
      buyerAddress: {
        Street: 'Ortigas Center, Emerald Ave',
        Barangay: 'San Antonio',
        City: 'Pasig City',
        Province: 'Metro Manila',
        ZipCode: '1605',
      },
      items: [
        {
          itemCd: 'SRV-ERP-01',
          itemNm: 'Annual BIR CAS & EIS Integration Retainer',
          unit: 'LOT',
          qty: 1,
          unitPrice: 120000,
          taxClassification: 'VATABLE',
          atcCode: 'WC160',
        },
      ],
      otherChargesAmt: 0,
    },
    {
      taxpayerId,
      branchCd: '0001',
      sourceSystem: 'IES_UI',
      systemType: 'POS',
      docType: '01',
      transClass: 'B2C',
      direction: 'SALES',
      isPaid: true,
      buyerName: 'Juanita Dela Cruz',
      buyerCategory: 'SENIOR_CITIZEN',
      osacaPwdId: 'OSCA-MAKATI-88412',
      items: [
        {
          itemCd: 'MED-DEV-02',
          itemNm: 'Ergonomic Wellness & Assistive Terminal',
          unit: 'PCS',
          qty: 1,
          unitPrice: 5600,
          priceIncludesVat: true,
          taxClassification: 'VATABLE',
        },
      ],
      otherChargesAmt: 0,
    },
    {
      taxpayerId,
      branchCd: '0000',
      sourceSystem: 'XERO',
      externalRefId: 'xero-inv-9001',
      compInvoiceId: 'XERO-2026-104',
      systemType: 'CAS',
      docType: '01',
      transClass: 'B2B',
      direction: 'SALES',
      isPaid: false,
      buyerName: 'Pacific Rim Logistics Pte Ltd (PEZA Zero-Rated)',
      buyerTin: '007778899',
      buyerBranchCd: '0000',
      buyerCategory: 'REGULAR',
      buyerAddress: {
        Street: 'Laguna Technopark',
        Barangay: 'N/A',
        City: 'Biñan',
        Province: 'Laguna',
        ZipCode: '4024',
      },
      items: [
        {
          itemCd: 'CLOUD-EXPORT',
          itemNm: 'Cross-border Cloud Data Engineering',
          unit: 'PCS',
          qty: 1,
          unitPrice: 85000,
          taxClassification: 'ZERO_RATED',
        },
      ],
      otherChargesAmt: 0,
    },
    {
      taxpayerId,
      branchCd: '0000',
      sourceSystem: 'QUICKBOOKS',
      externalRefId: 'qbo-bill-442',
      compInvoiceId: 'QBO-BILL-2026-77',
      systemType: 'CAS',
      docType: '01',
      transClass: 'B2B',
      direction: 'PURCHASE',
      isPaid: false,
      buyerName: 'Rizal Cloud Infrastructure Inc.',
      buyerTin: '006554433',
      buyerBranchCd: '0000',
      buyerCategory: 'REGULAR',
      items: [
        {
          itemCd: 'HOST-PH',
          itemNm: 'Dedicated PH Server Hosting (BIR Static IP Egress)',
          unit: 'PCS',
          qty: 1,
          unitPrice: 25000,
          taxClassification: 'VATABLE',
          atcCode: 'WC160',
        },
      ],
      otherChargesAmt: 0,
    },
    {
      taxpayerId,
      branchCd: '0000',
      sourceSystem: 'ODOO',
      externalRefId: '7021',
      compInvoiceId: 'INV/2026/0019',
      systemType: 'CAS',
      docType: '02',
      transClass: 'B2B',
      direction: 'SALES',
      isPaid: false,
      buyerName: 'Cebu Harbor Trading Corp.',
      buyerTin: '005332211',
      buyerBranchCd: '0000',
      buyerCategory: 'REGULAR',
      buyerAddress: {
        Street: 'SRP Coastal Road',
        Barangay: 'N/A',
        City: 'Cebu City',
        Province: 'Metro Manila',
        ZipCode: '6000',
      },
      items: [
        {
          itemCd: 'ODOO-LIC',
          itemNm: 'Enterprise POS Terminal Subscription',
          unit: 'PCS',
          qty: 5,
          unitPrice: 4500,
          taxClassification: 'VATABLE',
          atcCode: 'WC160',
        },
      ],
      otherChargesAmt: 0,
    },
  ];

  for (const item of demoInputs) {
    await ingestAndTransmitInvoice(serviceClient, {
      workspaceId: params.workspaceId,
      actorId: params.actorId,
      actor: params.actor,
      input: item,
      skipEnrichment: true,
    });
  }

  // Gene - Dec, 5, 2026: seed middleware connections, tax rules, counterparties, permits,
  // 2nd SME Non-VAT taxpayer, a sample DLQ validation case, and initial 3-way reconciliation.
  await seedWorkspaceMiddlewareDefaults(serviceClient, {
    workspaceId: params.workspaceId,
    taxpayerId,
    actorId: params.actorId,
  });

  await registerTaxpayerWithKeys(serviceClient, {
    workspaceId: params.workspaceId,
    actorId: params.actorId,
    actor: params.actor,
    tin: '003889911',
    taxType: 'NON_VAT',
    registeredName: 'Luzon Footwear & Craft Co.',
    businessName: 'Luzon Footwear PH',
    email: 'books@luzonfootwear.example.ph',
    eisCertId: 'LFWC2026',
    pttNumber: 'PTT-RDO038-2026-0312',
    headOfficeAddress: {
      Street: '45 Shoe Ave, San Roque',
      Barangay: 'San Roque',
      City: 'Marikina City',
      Province: 'Metro Manila',
      ZipCode: '1801',
    },
  });

  // Seed one rejected invoice in DLQ so the Error Workbench demonstrates live inspection & repair.
  await ingestAndTransmitInvoice(serviceClient, {
    workspaceId: params.workspaceId,
    actorId: params.actorId,
    actor: params.actor,
    forceInvalidPayload: true,
    skipEnrichment: true,
    rawSourcePayload: {
      DocNum: 'SAP-90041',
      CardName: 'Davao Logistics Partner Inc.',
      FederalTaxID: '',
      DocTotal: 16800,
    },
    input: {
      taxpayerId,
      branchCd: '0000',
      sourceSystem: 'SAP_B1',
      compInvoiceId: 'SAP-90041',
      systemType: 'CAS',
      docType: '01',
      transClass: 'B2B',
      direction: 'SALES',
      isPaid: false,
      buyerName: 'Davao Logistics Partner Inc.',
      buyerTin: null,
      buyerBranchCd: '0000',
      buyerCategory: 'REGULAR',
      items: [
        {
          itemCd: 'SAP-SKU-09',
          itemNm: 'Enterprise Warehouse Scanner Bundle',
          unit: 'SET',
          qty: 1,
          unitPrice: 15000,
          taxClassification: 'VATABLE',
        },
      ],
      otherChargesAmt: 0,
    },
  });

  await runWorkspaceReconciliation(serviceClient, {
    workspaceId: params.workspaceId,
    taxpayerId,
    actorId: params.actorId,
  });
}
