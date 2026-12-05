-- Gene - Dec, 5, 2026: Idempotent reference seed for supabase db reset (ATC catalog and BIR EIS error codes).

insert into public.bir_atc_catalog (code, description, rate, nature, entity_type, bir_form)
values
  ('WI010', 'Professional / Talent Fees (Individual <= 3M gross)', 0.0500, 'PROFESSIONALS', 'INDIVIDUAL', '1601-EQ'),
  ('WI011', 'Professional / Talent Fees (Individual > 3M gross)', 0.1000, 'PROFESSIONALS', 'INDIVIDUAL', '1601-EQ'),
  ('WC010', 'Professional / Management / Consultancy Fees (Corporate)', 0.1000, 'PROFESSIONALS', 'CORPORATE', '1601-EQ'),
  ('WC011', 'Professional / Management Fees (Corporate > 720k)', 0.1500, 'PROFESSIONALS', 'CORPORATE', '1601-EQ'),
  ('WI100', 'Rentals - Real or Personal Property (Individual)', 0.0500, 'RENTALS', 'INDIVIDUAL', '1601-EQ'),
  ('WC100', 'Rentals - Real or Personal Property (Corporate)', 0.0500, 'RENTALS', 'CORPORATE', '1601-EQ'),
  ('WI120', 'Contractors - General / Sub-contractors (Individual)', 0.0200, 'CONTRACTORS', 'INDIVIDUAL', '1601-EQ'),
  ('WC120', 'Contractors - General / Sub-contractors (Corporate)', 0.0200, 'CONTRACTORS', 'CORPORATE', '1601-EQ'),
  ('WI140', 'Brokers / Commissions / Agents (Individual)', 0.1000, 'COMMISSIONS', 'INDIVIDUAL', '1601-EQ'),
  ('WC140', 'Brokers / Commissions / Agents (Corporate)', 0.1000, 'COMMISSIONS', 'CORPORATE', '1601-EQ'),
  ('WI158', 'Top Withholding Agent - Goods (Individual)', 0.0100, 'GOODS', 'INDIVIDUAL', '1601-EQ'),
  ('WC158', 'Top Withholding Agent - Goods (Corporate)', 0.0100, 'GOODS', 'CORPORATE', '1601-EQ'),
  ('WI160', 'Top Withholding Agent - Services (Individual)', 0.0200, 'SERVICES', 'INDIVIDUAL', '1601-EQ'),
  ('WC160', 'Top Withholding Agent - Services (Corporate)', 0.0200, 'SERVICES', 'CORPORATE', '1601-EQ'),
  ('WC515', 'Commission / Service Fees - Advertising Agencies (Corporate)', 0.0200, 'SERVICES', 'CORPORATE', '1601-EQ'),
  ('WC640', 'Tolling / Logistics / Transport Services (Corporate)', 0.0200, 'SERVICES', 'CORPORATE', '1601-EQ')
on conflict (code) do update
  set description = excluded.description,
      rate = excluded.rate,
      nature = excluded.nature,
      entity_type = excluded.entity_type,
      bir_form = excluded.bir_form,
      is_active = true;

insert into public.bir_error_codes (code, category, retryable, http_status, description, remediation_hint)
values
  ('SUC001', 'SUCCESS', false, 200, 'Accepted by BIR EIS portal.', 'No action needed.'),
  ('ACK-200', 'SUCCESS', false, 200, 'Accepted and verified by BIR EIS gateway.', 'No action needed.'),
  ('SYN001', 'SYNTAX', false, 400, 'Malformed JSON or invalid field types.', 'Verify JSON v2.01 structure, string nulls, and numeric 2-decimal precision.'),
  ('SYN002', 'SECURITY', false, 401, 'Invalid or expired JWS certificate/signature.', 'Check active RSA key pair and ORUS certificate expiry in Vault.'),
  ('SYN004', 'SYNTAX', false, 400, 'Missing mandatory BIR EIS v2.01 field (e.g., B2B Buyer TIN or RefEisUniqueId).', 'Populate missing Buyer TIN (9 digits), BranchCd (4 digits), or RefEisUniqueId and reprocess from DLQ.'),
  ('VAL001', 'VALIDATION', false, 422, 'Arithmetic or tax classification mismatch.', 'Recalculate line item VAT, CWT, and Summary.TotalAmountDue.'),
  ('ERR001', 'VALIDATION', false, 400, 'TIN formatting error (dashes or wrong length).', 'Normalize TIN to 9 plain digits and pass branch code separately.'),
  ('ERR002', 'VALIDATION', false, 400, 'EisUniqueId date prefix does not match IssueDtm.', 'Ensure YYYYMMDD prefix of EisUniqueId matches IssueDtm date.'),
  ('DUP001', 'DUPLICATE', false, 409, 'EisUniqueId was already transmitted to BIR EIS.', 'Verify existing BIR receipt; do not reuse sequence numbers.'),
  ('SEC001', 'SECURITY', false, 401, 'AES-256-GCM decryption or RS256 JWS signature check failed.', 'Rotate taxpayer keys or verify EIS_VAULT_MASTER_KEY configuration.'),
  ('NET503', 'NETWORK', true, 503, 'BIR EIS gateway unreachable or timed out.', 'Retained in 3-day SLA retry queue for automatic backoff flush.')
on conflict (code) do update
  set category = excluded.category,
      retryable = excluded.retryable,
      http_status = excluded.http_status,
      description = excluded.description,
      remediation_hint = excluded.remediation_hint;
