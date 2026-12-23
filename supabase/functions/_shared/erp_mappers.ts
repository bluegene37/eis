// Gene - Nov, 24, 2026: Xero, QuickBooks Online, Odoo (l10n_ph), and CSV batch mappers
// into canonical BIR EIS v2.01 ingest inputs.
// Gene - Dec, 5, 2026: add SAP B1, NetSuite, Dynamics 365, Zoho Books, QNE mappers,
// tax mapping overrides, credit/debit memo refs, and 100-invoice batch limit
import {
  type CanonicalIngestInput,
  normalizeBranchCd,
  normalizeTin9,
  type RawLineItemInput,
} from './bir_tax.ts';

export interface TaxMappingOverride {
  birTaxClassification: string;
  defaultAtcCode?: string | null;
}

export type TaxMappingMap = Record<string, TaxMappingOverride>;

function resolveTaxAndAtc(
  rawCode: string | null | undefined,
  fallbackClass: string,
  rawAtc: string | null | undefined,
  taxMappings?: TaxMappingMap,
): { taxClassification: string; atcCode: string | null } {
  const key = (rawCode ?? '').trim().toUpperCase();
  const mapped = key && taxMappings ? taxMappings[key] : undefined;
  return {
    taxClassification: mapped?.birTaxClassification ?? fallbackClass,
    atcCode:
      rawAtc && rawAtc.trim().length > 0
        ? rawAtc.trim().toUpperCase()
        : (mapped?.defaultAtcCode ?? null),
  };
}

function mapXeroTaxType(taxType?: string | null): string {
  switch ((taxType ?? '').toUpperCase()) {
    case 'EXEMPTOUTPUT':
    case 'EXEMPTINPUT':
    case 'NONE':
      return 'VAT_EXEMPT';
    case 'ZERORATEDOUTPUT':
    case 'ZERORATED':
      return 'ZERO_RATED';
    default:
      return 'VATABLE';
  }
}

export function mapXeroToCanonical(
  xero: Record<string, unknown>,
  taxpayerId?: string | null,
  taxMappings?: TaxMappingMap,
): CanonicalIngestInput {
  const contact = (xero['Contact'] as Record<string, unknown> | undefined) ?? {};
  const rawTin = contact['TaxNumber'] != null ? String(contact['TaxNumber']) : '';
  const tin = rawTin.length > 0 ? normalizeTin9(rawTin) : null;
  const addrs = Array.isArray(contact['Addresses']) ? contact['Addresses'] : [];
  const addr = addrs.length > 0 ? (addrs[0] as Record<string, unknown>) : null;
  const lineItems = Array.isArray(xero['LineItems']) ? xero['LineItems'] : [];
  const xeroType = String(xero['Type'] ?? 'ACCREC').toUpperCase();
  const isCredit = xeroType === 'ACCRECCREDIT' || xeroType === 'ACCPAYCREDIT';
  const isPurchase = xeroType === 'ACCPAY' || xeroType === 'ACCPAYCREDIT';

  return {
    taxpayerId: taxpayerId ?? null,
    sourceSystem: 'XERO',
    externalRefId: xero['InvoiceID'] != null ? String(xero['InvoiceID']) : null,
    compInvoiceId:
      xero['InvoiceNumber'] != null ? String(xero['InvoiceNumber']) : null,
    systemType: 'CAS',
    docType: isCredit ? '03' : '01',
    transClass: tin ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: xero['Status'] === 'PAID',
    issueDtm: xero['DateString'] != null ? String(xero['DateString']) : null,
    corrYN: isCredit ? 'Y' : 'N',
    refEisUniqueId:
      xero['RefEisUniqueId'] != null ? String(xero['RefEisUniqueId']) : null,
    buyerName: String(contact['Name'] ?? 'Xero Contact'),
    buyerTin: tin,
    buyerBranchCd: tin
      ? normalizeBranchCd(
          contact['BranchCd'] != null ? String(contact['BranchCd']) : '0000',
        )
      : null,
    buyerCategory: 'REGULAR',
    buyerAddress: addr
      ? {
          Street: String(addr['AddressLine1'] ?? 'N/A'),
          Barangay: 'N/A',
          City: String(addr['City'] ?? 'Makati City'),
          Province: String(addr['Region'] ?? 'Metro Manila'),
          ZipCode: String(addr['PostalCode'] ?? '1200'),
        }
      : null,
    items: lineItems.map((entry) => {
      const li = (entry ?? {}) as Record<string, unknown>;
      const rawTax = li['TaxType'] != null ? String(li['TaxType']) : null;
      const resolved = resolveTaxAndAtc(
        rawTax,
        mapXeroTaxType(rawTax),
        li['AtcCode'] != null ? String(li['AtcCode']) : null,
        taxMappings,
      );
      return {
        itemCd: li['ItemCode'] != null ? String(li['ItemCode']) : null,
        itemNm: String(li['Description'] ?? 'Item'),
        qty: Number(li['Quantity'] ?? 1),
        unitPrice: Number(li['UnitAmount'] ?? 0),
        taxClassification: resolved.taxClassification,
        regularDiscountAmt: Number(li['DiscountAmount'] ?? 0),
        atcCode: resolved.atcCode,
      };
    }),
    otherChargesAmt: 0,
  };
}

export function mapQuickBooksToCanonical(
  qbo: Record<string, unknown>,
  taxpayerId?: string | null,
  taxMappings?: TaxMappingMap,
): CanonicalIngestInput {
  const txnType = qbo['TxnType'] != null ? String(qbo['TxnType']) : null;
  const isPurchase = txnType === 'Bill' || txnType === 'VendorCredit';
  const party = ((isPurchase ? (qbo['VendorRef'] ?? qbo['CustomerRef']) : qbo['CustomerRef']) as
    | Record<string, unknown>
    | undefined) ?? {};
  const rawTin = party['tin'] != null ? String(party['tin']) : '';
  const tin = rawTin.length > 0 ? normalizeTin9(rawTin) : null;
  const docType =
    txnType === 'CreditMemo' || txnType === 'VendorCredit' ? '03' : '01';
  const lines = Array.isArray(qbo['Line']) ? qbo['Line'] : [];

  return {
    taxpayerId: taxpayerId ?? null,
    sourceSystem: 'QUICKBOOKS',
    externalRefId: qbo['Id'] != null ? String(qbo['Id']) : null,
    compInvoiceId: qbo['DocNumber'] != null ? String(qbo['DocNumber']) : null,
    systemType: 'CAS',
    docType,
    transClass: tin ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: false,
    issueDtm: qbo['TxnDate'] != null ? `${qbo['TxnDate']}T12:00:00` : null,
    corrYN: docType === '03' ? 'Y' : 'N',
    refEisUniqueId:
      qbo['RefEisUniqueId'] != null ? String(qbo['RefEisUniqueId']) : null,
    buyerName: String(party['name'] ?? 'QuickBooks Counterparty'),
    buyerTin: tin,
    buyerBranchCd: tin
      ? normalizeBranchCd(
          party['branchCd'] != null ? String(party['branchCd']) : null,
        )
      : null,
    buyerCategory: 'REGULAR',
    // Gene - Dec, 23, 2026: support QuickBooks expense lines on Purchase Bills as well as sales lines
    items: lines
      .filter((l) => {
        if (!l || typeof l !== 'object') return false;
        const lm = l as Record<string, unknown>;
        return (
          lm['SalesItemLineDetail'] != null ||
          lm['ItemBasedExpenseLineDetail'] != null ||
          lm['AccountBasedExpenseLineDetail'] != null
        );
      })
      .map((l) => {
        const lineMap = l as Record<string, unknown>;
        const salesDetail = lineMap['SalesItemLineDetail'] as
          | Record<string, unknown>
          | undefined;
        const itemExpDetail = lineMap['ItemBasedExpenseLineDetail'] as
          | Record<string, unknown>
          | undefined;
        const acctExpDetail = lineMap['AccountBasedExpenseLineDetail'] as
          | Record<string, unknown>
          | undefined;
        const detail = (salesDetail ?? itemExpDetail ?? acctExpDetail) as Record<
          string,
          unknown
        >;
        const taxCodeRef = detail['TaxCodeRef'] as
          | Record<string, unknown>
          | undefined;
        const taxCode =
          taxCodeRef?.['value'] != null ? String(taxCodeRef['value']) : '';
        const fallbackClass =
          taxCode === 'EXEMPT'
            ? 'VAT_EXEMPT'
            : taxCode === 'ZERO'
            ? 'ZERO_RATED'
            : 'VATABLE';
        const resolved = resolveTaxAndAtc(
          taxCode,
          fallbackClass,
          detail['AtcCode'] != null ? String(detail['AtcCode']) : null,
          taxMappings,
        );
        const itemRef = (detail['ItemRef'] ?? detail['AccountRef']) as
          | Record<string, unknown>
          | undefined;
        const qty = Number(detail['Qty'] ?? 1);
        const unitPrice = Number(
          detail['UnitPrice'] ??
            (lineMap['Amount'] != null && qty > 0
              ? Number(lineMap['Amount']) / qty
              : 0),
        );
        return {
          itemCd:
            itemRef?.['value'] != null ? String(itemRef['value']) : null,
          itemNm: String(
            lineMap['Description'] ?? itemRef?.['name'] ?? 'Service Item',
          ),
          qty,
          unitPrice,
          taxClassification: resolved.taxClassification,
          atcCode: resolved.atcCode,
        };
      }),
    /*
    items: lines
      .filter(
        (l) =>
          l &&
          typeof l === 'object' &&
          (l as Record<string, unknown>)['SalesItemLineDetail'] != null,
      )
      .map((l) => {
        const lineMap = l as Record<string, unknown>;
        const detail = lineMap['SalesItemLineDetail'] as Record<
          string,
          unknown
        >;
        const taxCodeRef = detail['TaxCodeRef'] as
          | Record<string, unknown>
          | undefined;
        const taxCode =
          taxCodeRef?.['value'] != null ? String(taxCodeRef['value']) : '';
        const fallbackClass =
          taxCode === 'EXEMPT'
            ? 'VAT_EXEMPT'
            : taxCode === 'ZERO'
            ? 'ZERO_RATED'
            : 'VATABLE';
        const resolved = resolveTaxAndAtc(
          taxCode,
          fallbackClass,
          detail['AtcCode'] != null ? String(detail['AtcCode']) : null,
          taxMappings,
        );
        const itemRef = detail['ItemRef'] as
          | Record<string, unknown>
          | undefined;
        return {
          itemCd:
            itemRef?.['value'] != null ? String(itemRef['value']) : null,
          itemNm: String(
            lineMap['Description'] ?? itemRef?.['name'] ?? 'Service Item',
          ),
          qty: Number(detail['Qty'] ?? 1),
          unitPrice: Number(detail['UnitPrice'] ?? 0),
          taxClassification: resolved.taxClassification,
          atcCode: resolved.atcCode,
        };
      }),
    */
    otherChargesAmt: 0,
  };
}

export function mapOdooToCanonical(
  odoo: Record<string, unknown>,
  taxpayerId?: string | null,
  taxMappings?: TaxMappingMap,
): CanonicalIngestInput {
  const partner =
    (odoo['partner_id'] as Record<string, unknown> | undefined) ?? {};
  const rawTin = partner['vat'] != null ? String(partner['vat']) : '';
  const tin = rawTin.length > 0 ? normalizeTin9(rawTin) : null;
  const moveType = String(odoo['move_type'] ?? 'out_invoice');
  const isDebitNote = odoo['debit_origin_id'] != null;
  const isRefund = moveType === 'out_refund' || moveType === 'in_refund';
  const docType = isDebitNote ? '04' : isRefund ? '03' : '02';
  const isPurchase = moveType === 'in_invoice' || moveType === 'in_refund';
  const lines = Array.isArray(odoo['invoice_line_ids'])
    ? odoo['invoice_line_ids']
    : [];

  return {
    taxpayerId: taxpayerId ?? null,
    sourceSystem: 'ODOO',
    externalRefId: odoo['id'] != null ? String(odoo['id']) : null,
    compInvoiceId: odoo['name'] != null ? String(odoo['name']) : null,
    systemType: 'CAS',
    docType,
    transClass: tin ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: false,
    issueDtm:
      odoo['invoice_date'] != null
        ? `${odoo['invoice_date']}T12:00:00`
        : null,
    corrYN: docType === '03' || docType === '04' ? 'Y' : 'N',
    refEisUniqueId:
      odoo['ref_eis_unique_id'] != null
        ? String(odoo['ref_eis_unique_id'])
        : null,
    buyerName: String(partner['name'] ?? 'Odoo Partner'),
    buyerTin: tin,
    buyerBranchCd: tin
      ? normalizeBranchCd(
          partner['branch_cd'] != null ? String(partner['branch_cd']) : '0000',
        )
      : null,
    buyerCategory: 'REGULAR',
    buyerAddress:
      partner['street'] != null
        ? {
            Street: String(partner['street']),
            Barangay: 'N/A',
            City: String(partner['city'] ?? 'Taguig City'),
            Province: 'Metro Manila',
            ZipCode: String(partner['zip'] ?? '1634'),
          }
        : null,
    items: lines.map((l) => {
      const line = (l ?? {}) as Record<string, unknown>;
      const taxIds = Array.isArray(line['tax_ids'])
        ? line['tax_ids']
        : ['VAT_12'];
      const tag = taxIds.length > 0 ? String(taxIds[0]) : 'VAT_12';
      const fallbackClass =
        tag === 'VAT_EXEMPT'
          ? 'VAT_EXEMPT'
          : tag === 'VAT_ZERO'
          ? 'ZERO_RATED'
          : 'VATABLE';
      const resolved = resolveTaxAndAtc(
        tag,
        fallbackClass,
        line['l10n_ph_atc'] != null ? String(line['l10n_ph_atc']) : null,
        taxMappings,
      );
      return {
        itemCd:
          line['product_code'] != null ? String(line['product_code']) : null,
        itemNm: String(line['name'] ?? 'Odoo Line'),
        qty: Number(line['quantity'] ?? 1),
        unitPrice: Number(line['price_unit'] ?? 0),
        taxClassification: resolved.taxClassification,
        atcCode: resolved.atcCode,
      };
    }),
    otherChargesAmt: 0,
  };
}

export function mapSapB1ToCanonical(
  sap: Record<string, unknown>,
  taxpayerId?: string | null,
  taxMappings?: TaxMappingMap,
): CanonicalIngestInput {
  // const objCode = String(sap['DocObjectCode'] ?? sap['ObjectType'] ?? 'oInvoices');
  // Gene - Dec, 23, 2026: support ObjType alias from SAP B1 Service Layer / UI samples
  const objCode = String(
    sap['DocObjectCode'] ?? sap['ObjectType'] ?? sap['ObjType'] ?? 'oInvoices',
  );
  const isCredit = objCode === 'oCreditNotes' || objCode === '14';
  const isPurchase = objCode === 'oPurchaseInvoices' || objCode === '18';
  const rawTin = sap['FederalTaxID'] != null ? String(sap['FederalTaxID']) : '';
  const tin = rawTin.trim().length > 0 ? normalizeTin9(rawTin) : null;
  const docDate = sap['DocDate'] != null ? String(sap['DocDate']) : null;
  const addr = (sap['Address'] as Record<string, unknown> | undefined) ?? null;
  const lines = Array.isArray(sap['DocumentLines']) ? sap['DocumentLines'] : [];
  const headerWt = sap['WTCode'] != null ? String(sap['WTCode']) : null;

  return {
    taxpayerId: taxpayerId ?? null,
    sourceSystem: 'SAP_B1',
    externalRefId:
      sap['DocEntry'] != null
        ? String(sap['DocEntry'])
        : (sap['DocNum'] != null ? String(sap['DocNum']) : null),
    compInvoiceId: sap['DocNum'] != null ? String(sap['DocNum']) : null,
    systemType: 'CAS',
    docType: isCredit ? '03' : (sap['DocType'] === 'dDocument_Service' ? '02' : '01'),
    transClass: tin ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: sap['DocumentStatus'] === 'bost_Close',
    issueDtm: docDate ? `${docDate.slice(0, 10)}T12:00:00` : null,
    corrYN: isCredit ? 'Y' : 'N',
    refEisUniqueId:
      sap['RefEisUniqueId'] != null ? String(sap['RefEisUniqueId']) : null,
    buyerName: String(sap['CardName'] ?? 'SAP Business Partner'),
    buyerTin: tin,
    buyerBranchCd: tin
      ? normalizeBranchCd(
          sap['BranchCd'] != null ? String(sap['BranchCd']) : '0000',
        )
      : null,
    buyerCategory: 'REGULAR',
    buyerAddress: addr
      ? {
          Street: String(addr['Street'] ?? addr['Address'] ?? 'N/A'),
          Barangay: String(addr['Block'] ?? 'N/A'),
          City: String(addr['City'] ?? 'Makati City'),
          Province: String(addr['State'] ?? addr['Province'] ?? 'Metro Manila'),
          ZipCode: String(addr['ZipCode'] ?? '1200'),
        }
      : null,
    items: lines.map((l) => {
      const line = (l ?? {}) as Record<string, unknown>;
      const qty = Number(line['Quantity'] ?? 1);
      const unitPrice = Number(line['UnitPrice'] ?? line['Price'] ?? 0);
      const discPct = Number(line['DiscountPercent'] ?? 0);
      const regularDiscountAmt =
        discPct > 0 ? Number(((qty * unitPrice * discPct) / 100).toFixed(2)) : 0;
      const vatGroup = String(line['VatGroup'] ?? line['TaxCode'] ?? 'OVAT').toUpperCase();
      const fallbackClass =
        vatGroup.includes('EXEMPT') || vatGroup === 'OVAT-E'
          ? 'VAT_EXEMPT'
          : vatGroup.includes('ZERO') || vatGroup === 'OVAT-Z'
          ? 'ZERO_RATED'
          : 'VATABLE';
      const resolved = resolveTaxAndAtc(
        vatGroup,
        fallbackClass,
        // line['WTCode'] != null ? String(line['WTCode']) : headerWt,
        // Gene - Dec, 23, 2026: accept AtcCode alias on SAP B1 lines
        line['WTCode'] != null
          ? String(line['WTCode'])
          : (line['AtcCode'] != null ? String(line['AtcCode']) : headerWt),
        taxMappings,
      );
      return {
        itemCd: line['ItemCode'] != null ? String(line['ItemCode']) : null,
        itemNm: String(line['ItemDescription'] ?? line['Dscription'] ?? 'SAP Line'),
        qty,
        unitPrice,
        taxClassification: resolved.taxClassification,
        regularDiscountAmt,
        atcCode: resolved.atcCode,
      };
    }),
    otherChargesAmt: 0,
  };
}

export function mapNetSuiteToCanonical(
  ns: Record<string, unknown>,
  taxpayerId?: string | null,
  taxMappings?: TaxMappingMap,
): CanonicalIngestInput {
  const nsType = String(ns['type'] ?? 'CustInvc');
  const isCredit = nsType === 'CustCred' || nsType === 'VendCred';
  const isPurchase = nsType === 'VendBill' || nsType === 'VendCred';
  const entityRaw = ns['entity'];
  const entityName =
    entityRaw && typeof entityRaw === 'object'
      ? String((entityRaw as Record<string, unknown>)['refName'] ?? 'NetSuite Entity')
      : String(entityRaw ?? 'NetSuite Entity');
  const rawTin = ns['custbody_ph_tin'] != null ? String(ns['custbody_ph_tin']) : '';
  const tin = rawTin.trim().length > 0 ? normalizeTin9(rawTin) : null;
  const itemContainer = ns['item'] as Record<string, unknown> | undefined;
  const lines = Array.isArray(itemContainer?.['items'])
    ? (itemContainer!['items'] as unknown[])
    : Array.isArray(ns['items'])
    ? (ns['items'] as unknown[])
    : [];
  const addr = (ns['billingAddress'] as Record<string, unknown> | undefined) ?? null;
  const tranDate = ns['tranDate'] != null ? String(ns['tranDate']) : null;

  return {
    taxpayerId: taxpayerId ?? null,
    sourceSystem: 'NETSUITE',
    externalRefId: ns['id'] != null ? String(ns['id']) : null,
    compInvoiceId: ns['tranId'] != null ? String(ns['tranId']) : null,
    systemType: 'CAS',
    docType: isCredit ? '03' : '02',
    transClass: tin ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: ns['status'] === 'Paid In Full',
    issueDtm: tranDate ? `${tranDate.slice(0, 10)}T12:00:00` : null,
    corrYN: isCredit ? 'Y' : 'N',
    refEisUniqueId:
      ns['RefEisUniqueId'] != null ? String(ns['RefEisUniqueId']) : null,
    buyerName: entityName,
    buyerTin: tin,
    buyerBranchCd: tin
      ? normalizeBranchCd(
          ns['custbody_ph_branch_cd'] != null
            ? String(ns['custbody_ph_branch_cd'])
            : '0000',
        )
      : null,
    buyerCategory: 'REGULAR',
    buyerAddress: addr
      ? {
          Street: String(addr['addr1'] ?? 'N/A'),
          Barangay: String(addr['addr2'] ?? 'N/A'),
          City: String(addr['city'] ?? 'Taguig City'),
          Province: String(addr['state'] ?? 'Metro Manila'),
          ZipCode: String(addr['zip'] ?? '1634'),
        }
      : null,
    items: lines.map((l) => {
      const line = (l ?? {}) as Record<string, unknown>;
      const itemObj = line['item'] as Record<string, unknown> | undefined;
      const taxCode = String(line['taxCode'] ?? 'VAT_PH:S-PH');
      const fallbackClass = taxCode.includes(':E')
        ? 'VAT_EXEMPT'
        : taxCode.includes(':Z')
        ? 'ZERO_RATED'
        : 'VATABLE';
      const resolved = resolveTaxAndAtc(
        taxCode,
        fallbackClass,
        line['custcol_ph_atc'] != null ? String(line['custcol_ph_atc']) : null,
        taxMappings,
      );
      return {
        itemCd: itemObj?.['id'] != null ? String(itemObj['id']) : null,
        itemNm: String(
          line['description'] ?? itemObj?.['refName'] ?? 'NetSuite Line',
        ),
        qty: Number(line['quantity'] ?? 1),
        unitPrice: Number(line['rate'] ?? 0),
        taxClassification: resolved.taxClassification,
        atcCode: resolved.atcCode,
      };
    }),
    otherChargesAmt: 0,
  };
}

export function mapDynamics365ToCanonical(
  d365: Record<string, unknown>,
  taxpayerId?: string | null,
  taxMappings?: TaxMappingMap,
): CanonicalIngestInput {
  // const docKind = String(d365['documentType'] ?? 'Invoice');
  // const isCredit = docKind === 'CreditMemo';
  // const isPurchase = docKind === 'PurchaseInvoice';
  // const rawTin =
  //   d365['taxRegistrationNumber'] != null
  //     ? String(d365['taxRegistrationNumber'])
  //     : '';
  // Gene - Dec, 23, 2026: match Dynamics 365 docType case-insensitively and accept vatRegistrationNumber
  const docKind = String(d365['documentType'] ?? 'Invoice').toLowerCase();
  const isCredit = docKind === 'creditmemo' || docKind === 'salescreditmemo';
  const isPurchase = docKind === 'purchaseinvoice';
  const rawTin = String(
    d365['taxRegistrationNumber'] ?? d365['vatRegistrationNumber'] ?? '',
  );
  const tin = rawTin.trim().length > 0 ? normalizeTin9(rawTin) : null;
  const invDate = d365['invoiceDate'] != null ? String(d365['invoiceDate']) : null;
  const addr =
    (d365['billingPostalAddress'] as Record<string, unknown> | undefined) ?? null;
  const lines = Array.isArray(d365['salesInvoiceLines'])
    ? d365['salesInvoiceLines']
    : Array.isArray(d365['purchaseInvoiceLines'])
    ? d365['purchaseInvoiceLines']
    : [];

  return {
    taxpayerId: taxpayerId ?? null,
    sourceSystem: 'DYNAMICS365',
    externalRefId: d365['id'] != null ? String(d365['id']) : null,
    compInvoiceId: d365['number'] != null ? String(d365['number']) : null,
    systemType: 'CAS',
    docType: isCredit ? '03' : '01',
    transClass: tin ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: d365['status'] === 'Paid',
    issueDtm: invDate ? `${invDate.slice(0, 10)}T12:00:00` : null,
    corrYN: isCredit ? 'Y' : 'N',
    refEisUniqueId:
      d365['RefEisUniqueId'] != null ? String(d365['RefEisUniqueId']) : null,
    buyerName: String(
      isPurchase
        ? (d365['vendorName'] ?? d365['customerName'] ?? 'D365 Vendor')
        : (d365['customerName'] ?? 'D365 Customer'),
    ),
    buyerTin: tin,
    buyerBranchCd: tin
      ? normalizeBranchCd(
          d365['branchCd'] != null ? String(d365['branchCd']) : '0000',
        )
      : null,
    buyerCategory: 'REGULAR',
    buyerAddress: addr
      ? {
          Street: String(addr['street'] ?? 'N/A'),
          Barangay: 'N/A',
          City: String(addr['city'] ?? 'Makati City'),
          Province: String(addr['state'] ?? 'Metro Manila'),
          ZipCode: String(addr['postalCode'] ?? '1226'),
        }
      : null,
    items: lines.map((l) => {
      const line = (l ?? {}) as Record<string, unknown>;
      const taxCode = String(line['taxCode'] ?? 'VAT12').toUpperCase();
      const fallbackClass = taxCode.includes('EXEMPT')
        ? 'VAT_EXEMPT'
        : taxCode.includes('ZERO')
        ? 'ZERO_RATED'
        : 'VATABLE';
      const resolved = resolveTaxAndAtc(
        taxCode,
        fallbackClass,
        line['atcCode'] != null ? String(line['atcCode']) : null,
        taxMappings,
      );
      return {
        // itemCd:
        //   line['lineObjectNumber'] != null
        //     ? String(line['lineObjectNumber'])
        //     : null,
        // Gene - Dec, 23, 2026: accept itemNumber alias on Dynamics 365 lines
        itemCd:
          line['lineObjectNumber'] != null
            ? String(line['lineObjectNumber'])
            : (line['itemNumber'] != null ? String(line['itemNumber']) : null),
        itemNm: String(line['description'] ?? 'Dynamics 365 Item'),
        qty: Number(line['quantity'] ?? 1),
        unitPrice: Number(line['unitPrice'] ?? 0),
        regularDiscountAmt: Number(line['discountAmount'] ?? 0),
        taxClassification: resolved.taxClassification,
        atcCode: resolved.atcCode,
      };
    }),
    otherChargesAmt: 0,
  };
}

export function mapZohoBooksToCanonical(
  zoho: Record<string, unknown>,
  taxpayerId?: string | null,
  taxMappings?: TaxMappingMap,
): CanonicalIngestInput {
  const txType = String(zoho['transaction_type'] ?? 'invoice').toLowerCase();
  const isCredit = txType === 'creditnote';
  const isPurchase = txType === 'bill';
  const rawTin = String(zoho['tax_id'] ?? zoho['vat_reg_no'] ?? '');
  const tin = rawTin.trim().length > 0 ? normalizeTin9(rawTin) : null;
  const dateStr = zoho['date'] != null ? String(zoho['date']) : null;
  const addr =
    (zoho['billing_address'] as Record<string, unknown> | undefined) ?? null;
  const lines = Array.isArray(zoho['line_items']) ? zoho['line_items'] : [];

  return {
    taxpayerId: taxpayerId ?? null,
    sourceSystem: 'ZOHO_BOOKS',
    externalRefId:
      zoho['invoice_id'] != null
        ? String(zoho['invoice_id'])
        : (zoho['bill_id'] != null ? String(zoho['bill_id']) : null),
    compInvoiceId:
      zoho['invoice_number'] != null
        ? String(zoho['invoice_number'])
        : (zoho['bill_number'] != null ? String(zoho['bill_number']) : null),
    systemType: 'CAS',
    docType: isCredit ? '03' : '01',
    transClass: tin ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: zoho['status'] === 'paid',
    issueDtm: dateStr ? `${dateStr.slice(0, 10)}T12:00:00` : null,
    corrYN: isCredit ? 'Y' : 'N',
    refEisUniqueId:
      zoho['ref_eis_unique_id'] != null
        ? String(zoho['ref_eis_unique_id'])
        : null,
    buyerName: String(
      isPurchase
        ? (zoho['vendor_name'] ?? zoho['customer_name'] ?? 'Zoho Vendor')
        : (zoho['customer_name'] ?? 'Zoho Customer'),
    ),
    buyerTin: tin,
    buyerBranchCd: tin
      ? normalizeBranchCd(
          zoho['branch_cd'] != null ? String(zoho['branch_cd']) : '0000',
        )
      : null,
    buyerCategory: 'REGULAR',
    buyerAddress: addr
      ? {
          Street: String(addr['address'] ?? 'N/A'),
          Barangay: 'N/A',
          City: String(addr['city'] ?? 'Makati City'),
          Province: String(addr['state'] ?? 'Metro Manila'),
          ZipCode: String(addr['zip'] ?? '1200'),
        }
      : null,
    items: lines.map((l) => {
      const line = (l ?? {}) as Record<string, unknown>;
      const taxName = String(line['tax_name'] ?? 'VAT 12%').toUpperCase();
      const fallbackClass = taxName.includes('EXEMPT')
        ? 'VAT_EXEMPT'
        : taxName.includes('ZERO')
        ? 'ZERO_RATED'
        : 'VATABLE';
      const resolved = resolveTaxAndAtc(
        taxName,
        fallbackClass,
        line['atc_code'] != null ? String(line['atc_code']) : null,
        taxMappings,
      );
      return {
        itemCd: line['item_id'] != null ? String(line['item_id']) : null,
        itemNm: String(line['name'] ?? line['description'] ?? 'Zoho Item'),
        qty: Number(line['quantity'] ?? 1),
        unitPrice: Number(line['rate'] ?? 0),
        regularDiscountAmt: Number(line['discount_amount'] ?? 0),
        taxClassification: resolved.taxClassification,
        atcCode: resolved.atcCode,
      };
    }),
    otherChargesAmt: 0,
  };
}

export function mapQneToCanonical(
  qne: Record<string, unknown>,
  taxpayerId?: string | null,
  taxMappings?: TaxMappingMap,
): CanonicalIngestInput {
  const qneDoc = String(qne['DocType'] ?? qne['DocumentType'] ?? 'SI').toUpperCase();
  const isCredit = qneDoc === 'CN';
  const isDebit = qneDoc === 'DN';
  const isPurchase = qneDoc === 'PI' || qneDoc === 'BILL';
  const docType = isCredit
    ? '03'
    : isDebit
    ? '04'
    : qneDoc === 'SV'
    ? '02'
    : '01';
  // const rawTin = String(
  //   isPurchase
  //     ? (qne['CreditorTIN'] ?? qne['DebtorTIN'] ?? '')
  //     : (qne['DebtorTIN'] ?? ''),
  // );
  // Gene - Dec, 23, 2026: accept TaxRegNo and DocCode aliases from QNE payloads
  const rawTin = String(
    isPurchase
      ? (qne['CreditorTIN'] ?? qne['TaxRegNo'] ?? qne['DebtorTIN'] ?? '')
      : (qne['DebtorTIN'] ?? qne['TaxRegNo'] ?? ''),
  );
  const tin = rawTin.trim().length > 0 ? normalizeTin9(rawTin) : null;
  const invDate = qne['InvoiceDate'] != null ? String(qne['InvoiceDate']) : null;
  const addr = (qne['Address'] as Record<string, unknown> | undefined) ?? null;
  const details = Array.isArray(qne['Details']) ? qne['Details'] : [];

  return {
    taxpayerId: taxpayerId ?? null,
    sourceSystem: 'QNE',
    externalRefId:
      qne['Id'] != null
        ? String(qne['Id'])
        : (qne['InvoiceCode'] != null
            ? String(qne['InvoiceCode'])
            : (qne['DocCode'] != null ? String(qne['DocCode']) : null)),
    compInvoiceId:
      qne['InvoiceCode'] != null
        ? String(qne['InvoiceCode'])
        : (qne['DocCode'] != null
            ? String(qne['DocCode'])
            : (qne['BillCode'] != null ? String(qne['BillCode']) : null)),
    systemType: 'CAS',
    docType,
    transClass: tin ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: qne['IsPaid'] === true,
    issueDtm: invDate ? `${invDate.slice(0, 10)}T12:00:00` : null,
    corrYN: isCredit || isDebit ? 'Y' : 'N',
    refEisUniqueId:
      qne['RefEisUniqueId'] != null ? String(qne['RefEisUniqueId']) : null,
    buyerName: String(
      isPurchase
        ? (qne['CreditorName'] ?? qne['DebtorName'] ?? 'QNE Supplier')
        : (qne['DebtorName'] ?? 'QNE Customer'),
    ),
    buyerTin: tin,
    buyerBranchCd: tin
      ? normalizeBranchCd(
          qne['BranchCode'] != null ? String(qne['BranchCode']) : '0000',
        )
      : null,
    buyerCategory: 'REGULAR',
    buyerAddress: addr
      ? {
          Street: String(addr['Street'] ?? 'N/A'),
          Barangay: String(addr['Barangay'] ?? 'N/A'),
          City: String(addr['City'] ?? 'Quezon City'),
          Province: String(addr['Province'] ?? 'Metro Manila'),
          ZipCode: String(addr['ZipCode'] ?? '1100'),
        }
      : null,
    items: details.map((d) => {
      const line = (d ?? {}) as Record<string, unknown>;
      const taxCode = String(line['TaxCode'] ?? 'SR').toUpperCase();
      const fallbackClass =
        taxCode === 'ES' || taxCode === 'EXEMPT' || taxCode === 'OS'
          ? 'VAT_EXEMPT'
          : taxCode === 'ZR' || taxCode === 'ZERO'
          ? 'ZERO_RATED'
          : 'VATABLE';
      const resolved = resolveTaxAndAtc(
        taxCode,
        fallbackClass,
        line['WTaxCode'] != null ? String(line['WTaxCode']) : null,
        taxMappings,
      );
      return {
        itemCd: line['StockCode'] != null ? String(line['StockCode']) : null,
        itemNm: String(line['Description'] ?? 'QNE Line Item'),
        qty: Number(line['Qty'] ?? 1),
        unitPrice: Number(line['UnitPrice'] ?? 0),
        regularDiscountAmt: Number(line['Discount'] ?? 0),
        taxClassification: resolved.taxClassification,
        atcCode: resolved.atcCode,
      };
    }),
    otherChargesAmt: 0,
  };
}

export function mapConnectorPayloadToCanonical(
  connector: string,
  payload: Record<string, unknown>,
  taxpayerId?: string | null,
  taxMappings?: TaxMappingMap,
): CanonicalIngestInput {
  switch (connector.toLowerCase()) {
    case 'sap_b1':
      return mapSapB1ToCanonical(payload, taxpayerId, taxMappings);
    case 'netsuite':
      return mapNetSuiteToCanonical(payload, taxpayerId, taxMappings);
    case 'dynamics365':
      return mapDynamics365ToCanonical(payload, taxpayerId, taxMappings);
    case 'xero':
      return mapXeroToCanonical(payload, taxpayerId, taxMappings);
    case 'quickbooks':
      return mapQuickBooksToCanonical(payload, taxpayerId, taxMappings);
    case 'odoo':
      return mapOdooToCanonical(payload, taxpayerId, taxMappings);
    case 'zoho_books':
      return mapZohoBooksToCanonical(payload, taxpayerId, taxMappings);
    case 'qne':
      return mapQneToCanonical(payload, taxpayerId, taxMappings);
    default:
      throw new Error(`Unsupported ERP connector: ${connector}`);
  }
}

// Gene - Dec, 23, 2026: RFC 4180 CSV row parser handling quoted commas and escaped quotes
function parseCsvRow(line: string): string[] {
  const cols: string[] = [];
  let buf = '';
  let inQuotes = false;
  for (let i = 0; i < line.length; i++) {
    const ch = line[i];
    if (ch === '"') {
      if (inQuotes && i + 1 < line.length && line[i + 1] === '"') {
        buf += '"';
        i += 1;
      } else {
        inQuotes = !inQuotes;
      }
    } else if (ch === ',' && !inQuotes) {
      cols.push(buf.trim());
      buf = '';
    } else {
      buf += ch;
    }
  }
  cols.push(buf.trim());
  return cols;
}

export function parseCsvBatchToCanonical(
  csvText: string,
  taxpayerId?: string | null,
): CanonicalIngestInput[] {
  const lines = csvText
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l.length > 0);
  if (lines.length < 2) return [];

  const grouped = new Map<string, RawLineItemInput[]>();
  const headers = new Map<string, CanonicalIngestInput>();

  for (const row of lines.slice(1)) {
    // const cols = row
    //   .split(',')
    //   .map((c) => c.trim().replace(/^"|"$/g, ''));
    const cols = parseCsvRow(row);
    if (cols.length < 8) continue;

    const compInvoiceId = cols[0];
    const buyerName = cols[1];
    const buyerTinRaw = cols[2];
    const docType = cols[3].length > 0 ? cols[3] : '01';
    const transClass = cols[4];
    const itemNm = cols[5];
    const qty = Number.parseFloat(cols[6]) || 1.0;
    const unitPrice = Number.parseFloat(cols[7]) || 0.0;
    const taxClass =
      cols.length > 8 && cols[8].length > 0 ? cols[8] : 'VATABLE';
    const atcCode = cols.length > 9 && cols[9].length > 0 ? cols[9] : null;
    const branchCd = cols.length > 10 && cols[10].length > 0 ? cols[10] : null;
    const direction =
      cols.length > 11 && cols[11].toUpperCase() === 'PURCHASE'
        ? 'PURCHASE'
        : 'SALES';

    if (!compInvoiceId || !buyerName || !itemNm) continue;

    const tin = buyerTinRaw.length > 0 ? normalizeTin9(buyerTinRaw) : null;
    const item: RawLineItemInput = {
      itemNm,
      qty,
      unitPrice,
      taxClassification: taxClass,
      atcCode,
    };

    if (!grouped.has(compInvoiceId)) {
      if (grouped.size >= 100) {
        throw new Error('CSV batch exceeds maximum 100 invoices per upload.');
      }
      grouped.set(compInvoiceId, []);
    }
    grouped.get(compInvoiceId)!.push(item);

    if (!headers.has(compInvoiceId)) {
      headers.set(compInvoiceId, {
        taxpayerId: taxpayerId ?? null,
        branchCd,
        sourceSystem: 'CSV_BATCH',
        compInvoiceId,
        systemType: 'CAS',
        docType,
        transClass:
          transClass.length > 0 ? transClass : tin ? 'B2B' : 'B2C',
        direction,
        isPaid: false,
        buyerName,
        buyerTin: tin,
        buyerBranchCd: tin ? '0000' : null,
        buyerCategory: 'REGULAR',
        items: grouped.get(compInvoiceId)!,
        otherChargesAmt: 0,
      });
    }
  }

  return Array.from(headers.values());
}
