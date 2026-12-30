// Gene - Nov, 20, 2026: Ported from eis pure-Dart BIR EIS/CAS engine.
// Gene - Dec, 5, 2026: add SAP B1, NetSuite, Dynamics 365, Zoho Books, QNE mappers,
// tax mapping rules, correctionCd support, and 100-invoice CSV batch limit
import 'bir_eis_schema.dart';
import 'tax_calculator_service.dart';

class TaxMappingRule {
  final String birTaxClassification;
  final String? defaultAtcCode;

  const TaxMappingRule({
    required this.birTaxClassification,
    this.defaultAtcCode,
  });
}

({String taxClassification, String? atcCode}) _resolveTaxAndAtc(
  String? rawCode,
  String fallbackClass,
  String? rawAtc,
  Map<String, TaxMappingRule>? taxMappings,
) {
  final key = (rawCode ?? '').trim().toUpperCase();
  final mapped =
      (key.isNotEmpty && taxMappings != null) ? taxMappings[key] : null;
  final atc = (rawAtc != null && rawAtc.trim().isNotEmpty)
      ? rawAtc.trim().toUpperCase()
      : mapped?.defaultAtcCode;
  return (
    taxClassification: mapped?.birTaxClassification ?? fallbackClass,
    atcCode: atc,
  );
}

/*
class CanonicalIngestInput {
  final String? taxpayerId;
  final String? branchCd;
  final String sourceSystem;
  final String? externalRefId;
  final String? compInvoiceId;
  final String systemType;
  final String docType;
  final String? transClass;
  final String direction; // SALES | PURCHASE
  final bool isPaid;
  final String? issueDtm;
  final String? corrYN;
  final String? correctionCd;
  final String? refEisUniqueId;
  final String buyerName;
  final String? buyerTin;
  final String? buyerBranchCd;
  final String buyerCategory;
  final String? osacaPwdId;
  final BirAddress? buyerAddress;
  final List<RawLineItemInput> items;
  final double otherChargesAmt;

  const CanonicalIngestInput({
    this.taxpayerId,
    this.branchCd,
    this.sourceSystem = 'IES_UI',
    this.externalRefId,
    this.compInvoiceId,
    this.systemType = 'CAS',
    this.docType = '01',
    this.transClass,
    this.direction = 'SALES',
    this.isPaid = false,
    this.issueDtm,
    this.corrYN,
    this.correctionCd,
    this.refEisUniqueId,
    required this.buyerName,
    this.buyerTin,
    this.buyerBranchCd,
    this.buyerCategory = 'REGULAR',
    this.osacaPwdId,
    this.buyerAddress,
    required this.items,
    this.otherChargesAmt = 0.0,
  });

  CanonicalIngestInput copyWith({
    String? taxpayerId,
    String? branchCd,
    String? transClass,
    String? buyerTin,
    String? buyerBranchCd,
    String? buyerCategory,
    BirAddress? buyerAddress,
    List<RawLineItemInput>? items,
  }) {
    return CanonicalIngestInput(
      taxpayerId: taxpayerId ?? this.taxpayerId,
      branchCd: branchCd ?? this.branchCd,
      sourceSystem: sourceSystem,
      externalRefId: externalRefId,
      compInvoiceId: compInvoiceId,
      systemType: systemType,
      docType: docType,
      transClass: transClass ?? this.transClass,
      direction: direction,
      isPaid: isPaid,
      issueDtm: issueDtm,
      corrYN: corrYN,
      correctionCd: correctionCd,
      refEisUniqueId: refEisUniqueId,
      buyerName: buyerName,
      buyerTin: buyerTin ?? this.buyerTin,
      buyerBranchCd: buyerBranchCd ?? this.buyerBranchCd,
      buyerCategory: buyerCategory ?? this.buyerCategory,
      osacaPwdId: osacaPwdId,
      buyerAddress: buyerAddress ?? this.buyerAddress,
      items: items ?? this.items,
      otherChargesAmt: otherChargesAmt,
    );
  }

  Map<String, dynamic> toJson() => {
        'taxpayerId': taxpayerId,
        'branchCd': branchCd,
        'sourceSystem': sourceSystem,
        'externalRefId': externalRefId,
        'compInvoiceId': compInvoiceId,
        'systemType': systemType,
        'docType': docType,
        'transClass': transClass,
        'direction': direction,
        'isPaid': isPaid,
        'issueDtm': issueDtm,
        'corrYN': corrYN,
        'correctionCd': correctionCd,
        'refEisUniqueId': refEisUniqueId,
        'buyerName': buyerName,
        'buyerTin': buyerTin,
        'buyerBranchCd': buyerBranchCd,
        'buyerCategory': buyerCategory,
        'osacaPwdId': osacaPwdId,
        'buyerAddress': buyerAddress?.toJson(),
        'items': items
            .map((e) => {
                  'itemCd': e.itemCd,
                  'itemNm': e.itemNm,
                  'unit': e.unit,
                  'qty': e.qty,
                  'unitPrice': e.unitPrice,
                  'priceIncludesVat': e.priceIncludesVat,
                  'taxClassification': e.taxClassification,
                  'discountType': e.discountType,
                  'regularDiscountAmt': e.regularDiscountAmt,
                  'atcCode': e.atcCode,
                })
            .toList(),
        'otherChargesAmt': otherChargesAmt,
      };

  factory CanonicalIngestInput.fromJson(Map<String, dynamic> json) {
    final rawItems = (json['items'] as List<dynamic>?) ?? const [];
    return CanonicalIngestInput(
      taxpayerId: json['taxpayerId']?.toString(),
      branchCd: json['branchCd']?.toString(),
      sourceSystem: json['sourceSystem']?.toString() ?? 'IES_UI',
      externalRefId: json['externalRefId']?.toString(),
      compInvoiceId: json['compInvoiceId']?.toString(),
      systemType: json['systemType']?.toString() ?? 'CAS',
      docType: json['docType']?.toString() ?? '01',
      transClass: json['transClass']?.toString(),
      direction: json['direction']?.toString() ?? 'SALES',
      isPaid: json['isPaid'] == true,
      issueDtm: json['issueDtm']?.toString(),
      corrYN: json['corrYN']?.toString(),
      correctionCd: json['correctionCd']?.toString(),
      refEisUniqueId: json['refEisUniqueId']?.toString(),
      buyerName: json['buyerName']?.toString() ?? '',
      buyerTin: json['buyerTin']?.toString(),
      buyerBranchCd: json['buyerBranchCd']?.toString(),
      buyerCategory: json['buyerCategory']?.toString() ?? 'REGULAR',
      osacaPwdId: json['osacaPwdId']?.toString(),
      buyerAddress: json['buyerAddress'] is Map<String, dynamic>
          ? BirAddress.fromJson(json['buyerAddress'] as Map<String, dynamic>)
          : null,
      items: rawItems
          .map((e) => RawLineItemInput.fromJson(e as Map<String, dynamic>))
          .toList(),
      otherChargesAmt: (json['otherChargesAmt'] as num?)?.toDouble() ?? 0.0,
    );
  }
}
*/
// Gene - Dec, 30, 2026: add optional curCd, fxRate, and dueDate to CanonicalIngestInput
class CanonicalIngestInput {
  final String? taxpayerId;
  final String? branchCd;
  final String sourceSystem;
  final String? externalRefId;
  final String? compInvoiceId;
  final String systemType;
  final String docType;
  final String? transClass;
  final String direction; // SALES | PURCHASE
  final bool isPaid;
  final String? issueDtm;
  final String? dueDate;
  final String curCd;
  final double fxRate;
  final String? corrYN;
  final String? correctionCd;
  final String? refEisUniqueId;
  final String buyerName;
  final String? buyerTin;
  final String? buyerBranchCd;
  final String buyerCategory;
  final String? osacaPwdId;
  final BirAddress? buyerAddress;
  final List<RawLineItemInput> items;
  final double otherChargesAmt;

  const CanonicalIngestInput({
    this.taxpayerId,
    this.branchCd,
    this.sourceSystem = 'IES_UI',
    this.externalRefId,
    this.compInvoiceId,
    this.systemType = 'CAS',
    this.docType = '01',
    this.transClass,
    this.direction = 'SALES',
    this.isPaid = false,
    this.issueDtm,
    this.dueDate,
    this.curCd = 'PHP',
    this.fxRate = 1.0,
    this.corrYN,
    this.correctionCd,
    this.refEisUniqueId,
    required this.buyerName,
    this.buyerTin,
    this.buyerBranchCd,
    this.buyerCategory = 'REGULAR',
    this.osacaPwdId,
    this.buyerAddress,
    required this.items,
    this.otherChargesAmt = 0.0,
  });

  CanonicalIngestInput copyWith({
    String? taxpayerId,
    String? branchCd,
    String? transClass,
    String? dueDate,
    String? curCd,
    double? fxRate,
    String? buyerTin,
    String? buyerBranchCd,
    String? buyerCategory,
    BirAddress? buyerAddress,
    List<RawLineItemInput>? items,
  }) {
    return CanonicalIngestInput(
      taxpayerId: taxpayerId ?? this.taxpayerId,
      branchCd: branchCd ?? this.branchCd,
      sourceSystem: sourceSystem,
      externalRefId: externalRefId,
      compInvoiceId: compInvoiceId,
      systemType: systemType,
      docType: docType,
      transClass: transClass ?? this.transClass,
      direction: direction,
      isPaid: isPaid,
      issueDtm: issueDtm,
      dueDate: dueDate ?? this.dueDate,
      curCd: curCd ?? this.curCd,
      fxRate: fxRate ?? this.fxRate,
      corrYN: corrYN,
      correctionCd: correctionCd,
      refEisUniqueId: refEisUniqueId,
      buyerName: buyerName,
      buyerTin: buyerTin ?? this.buyerTin,
      buyerBranchCd: buyerBranchCd ?? this.buyerBranchCd,
      buyerCategory: buyerCategory ?? this.buyerCategory,
      osacaPwdId: osacaPwdId,
      buyerAddress: buyerAddress ?? this.buyerAddress,
      items: items ?? this.items,
      otherChargesAmt: otherChargesAmt,
    );
  }

  Map<String, dynamic> toJson() => {
        'taxpayerId': taxpayerId,
        'branchCd': branchCd,
        'sourceSystem': sourceSystem,
        'externalRefId': externalRefId,
        'compInvoiceId': compInvoiceId,
        'systemType': systemType,
        'docType': docType,
        'transClass': transClass,
        'direction': direction,
        'isPaid': isPaid,
        'issueDtm': issueDtm,
        'dueDate': dueDate,
        'curCd': curCd,
        'fxRate': fxRate,
        'corrYN': corrYN,
        'correctionCd': correctionCd,
        'refEisUniqueId': refEisUniqueId,
        'buyerName': buyerName,
        'buyerTin': buyerTin,
        'buyerBranchCd': buyerBranchCd,
        'buyerCategory': buyerCategory,
        'osacaPwdId': osacaPwdId,
        'buyerAddress': buyerAddress?.toJson(),
        'items': items
            .map((e) => {
                  'itemCd': e.itemCd,
                  'itemNm': e.itemNm,
                  'unit': e.unit,
                  'qty': e.qty,
                  'unitPrice': e.unitPrice,
                  'priceIncludesVat': e.priceIncludesVat,
                  'taxClassification': e.taxClassification,
                  'discountType': e.discountType,
                  'regularDiscountAmt': e.regularDiscountAmt,
                  'atcCode': e.atcCode,
                })
            .toList(),
        'otherChargesAmt': otherChargesAmt,
      };

  factory CanonicalIngestInput.fromJson(Map<String, dynamic> json) {
    final rawItems = (json['items'] as List<dynamic>?) ?? const [];
    return CanonicalIngestInput(
      taxpayerId: json['taxpayerId']?.toString(),
      branchCd: json['branchCd']?.toString(),
      sourceSystem: json['sourceSystem']?.toString() ?? 'IES_UI',
      externalRefId: json['externalRefId']?.toString(),
      compInvoiceId: json['compInvoiceId']?.toString(),
      systemType: json['systemType']?.toString() ?? 'CAS',
      docType: json['docType']?.toString() ?? '01',
      transClass: json['transClass']?.toString(),
      direction: json['direction']?.toString() ?? 'SALES',
      isPaid: json['isPaid'] == true,
      issueDtm: json['issueDtm']?.toString(),
      dueDate: json['dueDate']?.toString(),
      curCd: json['curCd']?.toString() ?? 'PHP',
      fxRate: (json['fxRate'] as num?)?.toDouble() ?? 1.0,
      corrYN: json['corrYN']?.toString(),
      correctionCd: json['correctionCd']?.toString(),
      refEisUniqueId: json['refEisUniqueId']?.toString(),
      buyerName: json['buyerName']?.toString() ?? '',
      buyerTin: json['buyerTin']?.toString(),
      buyerBranchCd: json['buyerBranchCd']?.toString(),
      buyerCategory: json['buyerCategory']?.toString() ?? 'REGULAR',
      osacaPwdId: json['osacaPwdId']?.toString(),
      buyerAddress: json['buyerAddress'] is Map<String, dynamic>
          ? BirAddress.fromJson(json['buyerAddress'] as Map<String, dynamic>)
          : null,
      items: rawItems
          .map((e) => RawLineItemInput.fromJson(e as Map<String, dynamic>))
          .toList(),
      otherChargesAmt: (json['otherChargesAmt'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

String _mapXeroTaxType(String? taxType) {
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

CanonicalIngestInput mapXeroToCanonical(
  Map<String, dynamic> xero, {
  String? taxpayerId,
  Map<String, TaxMappingRule>? taxMappings,
}) {
  final contact = (xero['Contact'] as Map<String, dynamic>?) ?? const {};
  final rawTin = contact['TaxNumber']?.toString();
  final tin = (rawTin != null && rawTin.isNotEmpty) ? normalizeTin9(rawTin) : null;
  final addrs = (contact['Addresses'] as List<dynamic>?) ?? const [];
  final addr =
      addrs.isNotEmpty ? (addrs.first as Map<String, dynamic>) : null;
  final lineItems = (xero['LineItems'] as List<dynamic>?) ?? const [];
  final xeroType = (xero['Type']?.toString() ?? 'ACCREC').toUpperCase();
  final isCredit = xeroType == 'ACCRECCREDIT' || xeroType == 'ACCPAYCREDIT';
  final isPurchase = xeroType == 'ACCPAY' || xeroType == 'ACCPAYCREDIT';

  return CanonicalIngestInput(
    taxpayerId: taxpayerId,
    sourceSystem: 'XERO',
    externalRefId: xero['InvoiceID']?.toString(),
    compInvoiceId: xero['InvoiceNumber']?.toString(),
    systemType: 'CAS',
    docType: isCredit ? '03' : '01',
    transClass: tin != null ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: xero['Status'] == 'PAID',
    issueDtm: xero['DateString']?.toString(),
    corrYN: isCredit ? 'Y' : 'N',
    refEisUniqueId: xero['RefEisUniqueId']?.toString(),
    buyerName: contact['Name']?.toString() ?? 'Xero Contact',
    buyerTin: tin,
    buyerBranchCd:
        tin != null ? normalizeBranchCd(contact['BranchCd']?.toString()) : null,
    buyerAddress: addr != null
        ? BirAddress(
            street: addr['AddressLine1']?.toString() ?? 'N/A',
            barangay: 'N/A',
            city: addr['City']?.toString() ?? 'Makati City',
            province: addr['Region']?.toString() ?? 'Metro Manila',
            zipCode: addr['PostalCode']?.toString() ?? '1200',
          )
        : null,
    items: lineItems.map((e) {
      final li = e as Map<String, dynamic>;
      final rawTax = li['TaxType']?.toString();
      final resolved = _resolveTaxAndAtc(
        rawTax,
        _mapXeroTaxType(rawTax),
        li['AtcCode']?.toString(),
        taxMappings,
      );
      return RawLineItemInput(
        itemCd: li['ItemCode']?.toString(),
        itemNm: li['Description']?.toString() ?? 'Item',
        qty: (li['Quantity'] as num?)?.toDouble() ?? 1.0,
        unitPrice: (li['UnitAmount'] as num?)?.toDouble() ?? 0.0,
        taxClassification: resolved.taxClassification,
        regularDiscountAmt:
            (li['DiscountAmount'] as num?)?.toDouble() ?? 0.0,
        atcCode: resolved.atcCode,
      );
    }).toList(),
  );
}

CanonicalIngestInput mapQuickBooksToCanonical(
  Map<String, dynamic> qbo, {
  String? taxpayerId,
  Map<String, TaxMappingRule>? taxMappings,
}) {
  final txnType = qbo['TxnType']?.toString();
  final isPurchase = txnType == 'Bill' || txnType == 'VendorCredit';
  final party = (isPurchase
          ? ((qbo['VendorRef'] as Map<String, dynamic>?) ??
              (qbo['CustomerRef'] as Map<String, dynamic>?))
          : (qbo['CustomerRef'] as Map<String, dynamic>?)) ??
      const {};
  final rawTin = party['tin']?.toString();
  final tin = (rawTin != null && rawTin.isNotEmpty) ? normalizeTin9(rawTin) : null;
  final docType =
      (txnType == 'CreditMemo' || txnType == 'VendorCredit') ? '03' : '01';
  final lines = (qbo['Line'] as List<dynamic>?) ?? const [];

  return CanonicalIngestInput(
    taxpayerId: taxpayerId,
    sourceSystem: 'QUICKBOOKS',
    externalRefId: qbo['Id']?.toString(),
    compInvoiceId: qbo['DocNumber']?.toString(),
    systemType: 'CAS',
    docType: docType,
    transClass: tin != null ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: false,
    issueDtm: qbo['TxnDate'] != null ? '${qbo['TxnDate']}T12:00:00' : null,
    corrYN: docType == '03' ? 'Y' : 'N',
    refEisUniqueId: qbo['RefEisUniqueId']?.toString(),
    buyerName: party['name']?.toString() ?? 'QuickBooks Counterparty',
    buyerTin: tin,
    buyerBranchCd:
        tin != null ? normalizeBranchCd(party['branchCd']?.toString()) : null,
    // Gene - Dec, 23, 2026: support QuickBooks expense lines on Purchase Bills as well as sales lines
    items: lines
        .where((l) {
          if (l is! Map<String, dynamic>) return false;
          return l['SalesItemLineDetail'] != null ||
              l['ItemBasedExpenseLineDetail'] != null ||
              l['AccountBasedExpenseLineDetail'] != null;
        })
        .map((l) {
      final lineMap = l as Map<String, dynamic>;
      final detail = ((lineMap['SalesItemLineDetail'] ??
              lineMap['ItemBasedExpenseLineDetail'] ??
              lineMap['AccountBasedExpenseLineDetail']) as Map<String, dynamic>);
      final taxCode =
          (detail['TaxCodeRef'] as Map<String, dynamic>?)?['value']?.toString();
      final fallbackClass = taxCode == 'EXEMPT'
          ? 'VAT_EXEMPT'
          : taxCode == 'ZERO'
              ? 'ZERO_RATED'
              : 'VATABLE';
      final resolved = _resolveTaxAndAtc(
        taxCode,
        fallbackClass,
        detail['AtcCode']?.toString(),
        taxMappings,
      );
      final itemRef =
          (detail['ItemRef'] ?? detail['AccountRef']) as Map<String, dynamic>?;
      final qty = (detail['Qty'] as num?)?.toDouble() ?? 1.0;
      final unitPrice = (detail['UnitPrice'] as num?)?.toDouble() ??
          ((lineMap['Amount'] is num && qty > 0)
              ? (lineMap['Amount'] as num).toDouble() / qty
              : 0.0);
      return RawLineItemInput(
        itemCd: itemRef?['value']?.toString(),
        itemNm: lineMap['Description']?.toString() ??
            itemRef?['name']?.toString() ??
            'Service Item',
        qty: qty,
        unitPrice: unitPrice,
        taxClassification: resolved.taxClassification,
        atcCode: resolved.atcCode,
      );
    }).toList(),
    /*
    items: lines
        .where(
          (l) => (l as Map<String, dynamic>)['SalesItemLineDetail'] != null,
        )
        .map((l) {
      final lineMap = l as Map<String, dynamic>;
      final detail = lineMap['SalesItemLineDetail'] as Map<String, dynamic>;
      final taxCode =
          (detail['TaxCodeRef'] as Map<String, dynamic>?)?['value']?.toString();
      final fallbackClass = taxCode == 'EXEMPT'
          ? 'VAT_EXEMPT'
          : taxCode == 'ZERO'
              ? 'ZERO_RATED'
              : 'VATABLE';
      final resolved = _resolveTaxAndAtc(
        taxCode,
        fallbackClass,
        detail['AtcCode']?.toString(),
        taxMappings,
      );
      final itemRef = detail['ItemRef'] as Map<String, dynamic>?;
      return RawLineItemInput(
        itemCd: itemRef?['value']?.toString(),
        itemNm: lineMap['Description']?.toString() ??
            itemRef?['name']?.toString() ??
            'Service Item',
        qty: (detail['Qty'] as num?)?.toDouble() ?? 1.0,
        unitPrice: (detail['UnitPrice'] as num?)?.toDouble() ?? 0.0,
        taxClassification: resolved.taxClassification,
        atcCode: resolved.atcCode,
      );
    }).toList(),
    */
  );
}

CanonicalIngestInput mapOdooToCanonical(
  Map<String, dynamic> odoo, {
  String? taxpayerId,
  Map<String, TaxMappingRule>? taxMappings,
}) {
  final partner = (odoo['partner_id'] as Map<String, dynamic>?) ?? const {};
  final rawTin = partner['vat']?.toString();
  final tin = (rawTin != null && rawTin.isNotEmpty) ? normalizeTin9(rawTin) : null;
  final moveType = odoo['move_type']?.toString() ?? 'out_invoice';
  final isDebitNote = odoo['debit_origin_id'] != null;
  final isRefund = moveType == 'out_refund' || moveType == 'in_refund';
  final docType = isDebitNote ? '04' : (isRefund ? '03' : '02');
  final isPurchase = moveType == 'in_invoice' || moveType == 'in_refund';
  final lines = (odoo['invoice_line_ids'] as List<dynamic>?) ?? const [];

  return CanonicalIngestInput(
    taxpayerId: taxpayerId,
    sourceSystem: 'ODOO',
    externalRefId: odoo['id']?.toString(),
    compInvoiceId: odoo['name']?.toString(),
    systemType: 'CAS',
    docType: docType,
    transClass: tin != null ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: false,
    issueDtm:
        odoo['invoice_date'] != null ? '${odoo['invoice_date']}T12:00:00' : null,
    corrYN: (docType == '03' || docType == '04') ? 'Y' : 'N',
    refEisUniqueId: odoo['ref_eis_unique_id']?.toString(),
    buyerName: partner['name']?.toString() ?? 'Odoo Partner',
    buyerTin: tin,
    buyerBranchCd: tin != null
        ? normalizeBranchCd(partner['branch_cd']?.toString())
        : null,
    buyerAddress: partner['street'] != null
        ? BirAddress(
            street: partner['street'].toString(),
            barangay: 'N/A',
            city: partner['city']?.toString() ?? 'Taguig City',
            province: 'Metro Manila',
            zipCode: partner['zip']?.toString() ?? '1634',
          )
        : null,
    items: lines.map((l) {
      final line = l as Map<String, dynamic>;
      final taxIds = (line['tax_ids'] as List<dynamic>?) ?? const ['VAT_12'];
      final tag = taxIds.isNotEmpty ? taxIds.first.toString() : 'VAT_12';
      final fallbackClass = tag == 'VAT_EXEMPT'
          ? 'VAT_EXEMPT'
          : tag == 'VAT_ZERO'
              ? 'ZERO_RATED'
              : 'VATABLE';
      final resolved = _resolveTaxAndAtc(
        tag,
        fallbackClass,
        line['l10n_ph_atc']?.toString(),
        taxMappings,
      );
      return RawLineItemInput(
        itemCd: line['product_code']?.toString(),
        itemNm: line['name']?.toString() ?? 'Odoo Line',
        qty: (line['quantity'] as num?)?.toDouble() ?? 1.0,
        unitPrice: (line['price_unit'] as num?)?.toDouble() ?? 0.0,
        taxClassification: resolved.taxClassification,
        atcCode: resolved.atcCode,
      );
    }).toList(),
  );
}

CanonicalIngestInput mapSapB1ToCanonical(
  Map<String, dynamic> sap, {
  String? taxpayerId,
  Map<String, TaxMappingRule>? taxMappings,
}) {
  // Gene - Dec, 23, 2026: support ObjType alias from SAP B1 Service Layer / UI samples
  final objCode =
      (sap['DocObjectCode'] ?? sap['ObjectType'] ?? sap['ObjType'] ?? 'oInvoices')
          .toString();
  final isCredit = objCode == 'oCreditNotes' || objCode == '14';
  final isPurchase = objCode == 'oPurchaseInvoices' || objCode == '18';
  final rawTin = sap['FederalTaxID']?.toString() ?? '';
  final tin = rawTin.trim().isNotEmpty ? normalizeTin9(rawTin) : null;
  final docDate = sap['DocDate']?.toString();
  final addr = sap['Address'] as Map<String, dynamic>?;
  final lines = (sap['DocumentLines'] as List<dynamic>?) ?? const [];
  final headerWt = sap['WTCode']?.toString();

  return CanonicalIngestInput(
    taxpayerId: taxpayerId,
    sourceSystem: 'SAP_B1',
    externalRefId: (sap['DocEntry'] ?? sap['DocNum'])?.toString(),
    compInvoiceId: sap['DocNum']?.toString(),
    systemType: 'CAS',
    docType:
        isCredit ? '03' : (sap['DocType'] == 'dDocument_Service' ? '02' : '01'),
    transClass: tin != null ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: sap['DocumentStatus'] == 'bost_Close',
    issueDtm: docDate != null && docDate.length >= 10
        ? '${docDate.substring(0, 10)}T12:00:00'
        : null,
    corrYN: isCredit ? 'Y' : 'N',
    refEisUniqueId: sap['RefEisUniqueId']?.toString(),
    buyerName: sap['CardName']?.toString() ?? 'SAP Business Partner',
    buyerTin: tin,
    buyerBranchCd:
        tin != null ? normalizeBranchCd(sap['BranchCd']?.toString()) : null,
    buyerAddress: addr != null
        ? BirAddress(
            street: (addr['Street'] ?? addr['Address'])?.toString() ?? 'N/A',
            barangay: addr['Block']?.toString() ?? 'N/A',
            city: addr['City']?.toString() ?? 'Makati City',
            province:
                (addr['State'] ?? addr['Province'])?.toString() ?? 'Metro Manila',
            zipCode: addr['ZipCode']?.toString() ?? '1200',
          )
        : null,
    items: lines.map((l) {
      final line = l as Map<String, dynamic>;
      final qty = (line['Quantity'] as num?)?.toDouble() ?? 1.0;
      final unitPrice =
          ((line['UnitPrice'] ?? line['Price']) as num?)?.toDouble() ?? 0.0;
      final discPct = (line['DiscountPercent'] as num?)?.toDouble() ?? 0.0;
      final regularDiscountAmt =
          discPct > 0 ? round2((qty * unitPrice * discPct) / 100.0) : 0.0;
      final vatGroup =
          (line['VatGroup'] ?? line['TaxCode'] ?? 'OVAT').toString().toUpperCase();
      final fallbackClass =
          (vatGroup.contains('EXEMPT') || vatGroup == 'OVAT-E')
              ? 'VAT_EXEMPT'
              : (vatGroup.contains('ZERO') || vatGroup == 'OVAT-Z')
                  ? 'ZERO_RATED'
                  : 'VATABLE';
      final resolved = _resolveTaxAndAtc(
        vatGroup,
        fallbackClass,
        // line['WTCode']?.toString() ?? headerWt,
        // Gene - Dec, 23, 2026: accept AtcCode alias on SAP B1 lines
        (line['WTCode'] ?? line['AtcCode'])?.toString() ?? headerWt,
        taxMappings,
      );
      return RawLineItemInput(
        itemCd: line['ItemCode']?.toString(),
        itemNm: (line['ItemDescription'] ?? line['Dscription'])?.toString() ??
            'SAP Line',
        qty: qty,
        unitPrice: unitPrice,
        taxClassification: resolved.taxClassification,
        regularDiscountAmt: regularDiscountAmt,
        atcCode: resolved.atcCode,
      );
    }).toList(),
  );
}

CanonicalIngestInput mapNetSuiteToCanonical(
  Map<String, dynamic> ns, {
  String? taxpayerId,
  Map<String, TaxMappingRule>? taxMappings,
}) {
  final nsType = ns['type']?.toString() ?? 'CustInvc';
  final isCredit = nsType == 'CustCred' || nsType == 'VendCred';
  final isPurchase = nsType == 'VendBill' || nsType == 'VendCred';
  final entityRaw = ns['entity'];
  final entityName = entityRaw is Map<String, dynamic>
      ? (entityRaw['refName']?.toString() ?? 'NetSuite Entity')
      : (entityRaw?.toString() ?? 'NetSuite Entity');
  final rawTin = ns['custbody_ph_tin']?.toString() ?? '';
  final tin = rawTin.trim().isNotEmpty ? normalizeTin9(rawTin) : null;
  final itemContainer = ns['item'] as Map<String, dynamic>?;
  final lines = (itemContainer?['items'] as List<dynamic>?) ??
      (ns['items'] as List<dynamic>?) ??
      const [];
  final addr = ns['billingAddress'] as Map<String, dynamic>?;
  final tranDate = ns['tranDate']?.toString();

  return CanonicalIngestInput(
    taxpayerId: taxpayerId,
    sourceSystem: 'NETSUITE',
    externalRefId: ns['id']?.toString(),
    compInvoiceId: ns['tranId']?.toString(),
    systemType: 'CAS',
    docType: isCredit ? '03' : '02',
    transClass: tin != null ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: ns['status'] == 'Paid In Full',
    issueDtm: tranDate != null && tranDate.length >= 10
        ? '${tranDate.substring(0, 10)}T12:00:00'
        : null,
    corrYN: isCredit ? 'Y' : 'N',
    refEisUniqueId: ns['RefEisUniqueId']?.toString(),
    buyerName: entityName,
    buyerTin: tin,
    buyerBranchCd: tin != null
        ? normalizeBranchCd(ns['custbody_ph_branch_cd']?.toString())
        : null,
    buyerAddress: addr != null
        ? BirAddress(
            street: addr['addr1']?.toString() ?? 'N/A',
            barangay: addr['addr2']?.toString() ?? 'N/A',
            city: addr['city']?.toString() ?? 'Taguig City',
            province: addr['state']?.toString() ?? 'Metro Manila',
            zipCode: addr['zip']?.toString() ?? '1634',
          )
        : null,
    items: lines.map((l) {
      final line = l as Map<String, dynamic>;
      final itemObj = line['item'] as Map<String, dynamic>?;
      final taxCode = line['taxCode']?.toString() ?? 'VAT_PH:S-PH';
      final fallbackClass = taxCode.contains(':E')
          ? 'VAT_EXEMPT'
          : taxCode.contains(':Z')
              ? 'ZERO_RATED'
              : 'VATABLE';
      final resolved = _resolveTaxAndAtc(
        taxCode,
        fallbackClass,
        line['custcol_ph_atc']?.toString(),
        taxMappings,
      );
      return RawLineItemInput(
        itemCd: itemObj?['id']?.toString(),
        itemNm: line['description']?.toString() ??
            itemObj?['refName']?.toString() ??
            'NetSuite Line',
        qty: (line['quantity'] as num?)?.toDouble() ?? 1.0,
        unitPrice: (line['rate'] as num?)?.toDouble() ?? 0.0,
        taxClassification: resolved.taxClassification,
        atcCode: resolved.atcCode,
      );
    }).toList(),
  );
}

CanonicalIngestInput mapDynamics365ToCanonical(
  Map<String, dynamic> d365, {
  String? taxpayerId,
  Map<String, TaxMappingRule>? taxMappings,
}) {
  // final docKind = d365['documentType']?.toString() ?? 'Invoice';
  // final isCredit = docKind == 'CreditMemo';
  // final isPurchase = docKind == 'PurchaseInvoice';
  // final rawTin = d365['taxRegistrationNumber']?.toString() ?? '';
  // Gene - Dec, 23, 2026: match Dynamics 365 docType case-insensitively and accept vatRegistrationNumber
  final docKind = (d365['documentType']?.toString() ?? 'Invoice').toLowerCase();
  final isCredit = docKind == 'creditmemo' || docKind == 'salescreditmemo';
  final isPurchase = docKind == 'purchaseinvoice';
  final rawTin =
      (d365['taxRegistrationNumber'] ?? d365['vatRegistrationNumber'] ?? '')
          .toString();
  final tin = rawTin.trim().isNotEmpty ? normalizeTin9(rawTin) : null;
  final invDate = d365['invoiceDate']?.toString();
  final addr = d365['billingPostalAddress'] as Map<String, dynamic>?;
  final lines = (d365['salesInvoiceLines'] as List<dynamic>?) ??
      (d365['purchaseInvoiceLines'] as List<dynamic>?) ??
      const [];

  return CanonicalIngestInput(
    taxpayerId: taxpayerId,
    sourceSystem: 'DYNAMICS365',
    externalRefId: d365['id']?.toString(),
    compInvoiceId: d365['number']?.toString(),
    systemType: 'CAS',
    docType: isCredit ? '03' : '01',
    transClass: tin != null ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: d365['status'] == 'Paid',
    issueDtm: invDate != null && invDate.length >= 10
        ? '${invDate.substring(0, 10)}T12:00:00'
        : null,
    corrYN: isCredit ? 'Y' : 'N',
    refEisUniqueId: d365['RefEisUniqueId']?.toString(),
    buyerName: (isPurchase
                ? (d365['vendorName'] ?? d365['customerName'])
                : d365['customerName'])
            ?.toString() ??
        'Dynamics 365 Counterparty',
    buyerTin: tin,
    buyerBranchCd:
        tin != null ? normalizeBranchCd(d365['branchCd']?.toString()) : null,
    buyerAddress: addr != null
        ? BirAddress(
            street: addr['street']?.toString() ?? 'N/A',
            barangay: 'N/A',
            city: addr['city']?.toString() ?? 'Makati City',
            province: addr['state']?.toString() ?? 'Metro Manila',
            zipCode: addr['postalCode']?.toString() ?? '1226',
          )
        : null,
    items: lines.map((l) {
      final line = l as Map<String, dynamic>;
      final taxCode = (line['taxCode']?.toString() ?? 'VAT12').toUpperCase();
      final fallbackClass = taxCode.contains('EXEMPT')
          ? 'VAT_EXEMPT'
          : taxCode.contains('ZERO')
              ? 'ZERO_RATED'
              : 'VATABLE';
      final resolved = _resolveTaxAndAtc(
        taxCode,
        fallbackClass,
        line['atcCode']?.toString(),
        taxMappings,
      );
      return RawLineItemInput(
        // itemCd: line['lineObjectNumber']?.toString(),
        // Gene - Dec, 23, 2026: accept itemNumber alias on Dynamics 365 lines
        itemCd: (line['lineObjectNumber'] ?? line['itemNumber'])?.toString(),
        itemNm: line['description']?.toString() ?? 'Dynamics 365 Item',
        qty: (line['quantity'] as num?)?.toDouble() ?? 1.0,
        unitPrice: (line['unitPrice'] as num?)?.toDouble() ?? 0.0,
        regularDiscountAmt: (line['discountAmount'] as num?)?.toDouble() ?? 0.0,
        taxClassification: resolved.taxClassification,
        atcCode: resolved.atcCode,
      );
    }).toList(),
  );
}

CanonicalIngestInput mapZohoBooksToCanonical(
  Map<String, dynamic> zoho, {
  String? taxpayerId,
  Map<String, TaxMappingRule>? taxMappings,
}) {
  final txType =
      (zoho['transaction_type']?.toString() ?? 'invoice').toLowerCase();
  final isCredit = txType == 'creditnote';
  final isPurchase = txType == 'bill';
  final rawTin = (zoho['tax_id'] ?? zoho['vat_reg_no'] ?? '').toString();
  final tin = rawTin.trim().isNotEmpty ? normalizeTin9(rawTin) : null;
  final dateStr = zoho['date']?.toString();
  final addr = zoho['billing_address'] as Map<String, dynamic>?;
  final lines = (zoho['line_items'] as List<dynamic>?) ?? const [];

  return CanonicalIngestInput(
    taxpayerId: taxpayerId,
    sourceSystem: 'ZOHO_BOOKS',
    externalRefId: (zoho['invoice_id'] ?? zoho['bill_id'])?.toString(),
    compInvoiceId: (zoho['invoice_number'] ?? zoho['bill_number'])?.toString(),
    systemType: 'CAS',
    docType: isCredit ? '03' : '01',
    transClass: tin != null ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: zoho['status'] == 'paid',
    issueDtm: dateStr != null && dateStr.length >= 10
        ? '${dateStr.substring(0, 10)}T12:00:00'
        : null,
    corrYN: isCredit ? 'Y' : 'N',
    refEisUniqueId: zoho['ref_eis_unique_id']?.toString(),
    buyerName: (isPurchase
                ? (zoho['vendor_name'] ?? zoho['customer_name'])
                : zoho['customer_name'])
            ?.toString() ??
        'Zoho Customer',
    buyerTin: tin,
    buyerBranchCd:
        tin != null ? normalizeBranchCd(zoho['branch_cd']?.toString()) : null,
    buyerAddress: addr != null
        ? BirAddress(
            street: addr['address']?.toString() ?? 'N/A',
            barangay: 'N/A',
            city: addr['city']?.toString() ?? 'Makati City',
            province: addr['state']?.toString() ?? 'Metro Manila',
            zipCode: addr['zip']?.toString() ?? '1200',
          )
        : null,
    items: lines.map((l) {
      final line = l as Map<String, dynamic>;
      final taxName =
          (line['tax_name']?.toString() ?? 'VAT 12%').toUpperCase();
      final fallbackClass = taxName.contains('EXEMPT')
          ? 'VAT_EXEMPT'
          : taxName.contains('ZERO')
              ? 'ZERO_RATED'
              : 'VATABLE';
      final resolved = _resolveTaxAndAtc(
        taxName,
        fallbackClass,
        line['atc_code']?.toString(),
        taxMappings,
      );
      return RawLineItemInput(
        itemCd: line['item_id']?.toString(),
        itemNm:
            (line['name'] ?? line['description'])?.toString() ?? 'Zoho Item',
        qty: (line['quantity'] as num?)?.toDouble() ?? 1.0,
        unitPrice: (line['rate'] as num?)?.toDouble() ?? 0.0,
        regularDiscountAmt:
            (line['discount_amount'] as num?)?.toDouble() ?? 0.0,
        taxClassification: resolved.taxClassification,
        atcCode: resolved.atcCode,
      );
    }).toList(),
  );
}

CanonicalIngestInput mapQneToCanonical(
  Map<String, dynamic> qne, {
  String? taxpayerId,
  Map<String, TaxMappingRule>? taxMappings,
}) {
  final qneDoc =
      (qne['DocType'] ?? qne['DocumentType'] ?? 'SI').toString().toUpperCase();
  final isCredit = qneDoc == 'CN';
  final isDebit = qneDoc == 'DN';
  final isPurchase = qneDoc == 'PI' || qneDoc == 'BILL';
  final docType = isCredit
      ? '03'
      : isDebit
          ? '04'
          : qneDoc == 'SV'
              ? '02'
              : '01';
  // final rawTin = (isPurchase
  //         ? (qne['CreditorTIN'] ?? qne['DebtorTIN'] ?? '')
  //         : (qne['DebtorTIN'] ?? ''))
  //     .toString();
  // Gene - Dec, 23, 2026: accept TaxRegNo and DocCode aliases from QNE payloads
  final rawTin = (isPurchase
          ? (qne['CreditorTIN'] ?? qne['TaxRegNo'] ?? qne['DebtorTIN'] ?? '')
          : (qne['DebtorTIN'] ?? qne['TaxRegNo'] ?? ''))
      .toString();
  final tin = rawTin.trim().isNotEmpty ? normalizeTin9(rawTin) : null;
  final invDate = qne['InvoiceDate']?.toString();
  final addr = qne['Address'] as Map<String, dynamic>?;
  final details = (qne['Details'] as List<dynamic>?) ?? const [];

  return CanonicalIngestInput(
    taxpayerId: taxpayerId,
    sourceSystem: 'QNE',
    externalRefId: (qne['Id'] ?? qne['InvoiceCode'] ?? qne['DocCode'])?.toString(),
    compInvoiceId:
        (qne['InvoiceCode'] ?? qne['DocCode'] ?? qne['BillCode'])?.toString(),
    systemType: 'CAS',
    docType: docType,
    transClass: tin != null ? 'B2B' : 'B2C',
    direction: isPurchase ? 'PURCHASE' : 'SALES',
    isPaid: qne['IsPaid'] == true,
    issueDtm: invDate != null && invDate.length >= 10
        ? '${invDate.substring(0, 10)}T12:00:00'
        : null,
    corrYN: (isCredit || isDebit) ? 'Y' : 'N',
    refEisUniqueId: qne['RefEisUniqueId']?.toString(),
    buyerName: (isPurchase
                ? (qne['CreditorName'] ?? qne['DebtorName'])
                : qne['DebtorName'])
            ?.toString() ??
        'QNE Counterparty',
    buyerTin: tin,
    buyerBranchCd:
        tin != null ? normalizeBranchCd(qne['BranchCode']?.toString()) : null,
    buyerAddress: addr != null
        ? BirAddress(
            street: addr['Street']?.toString() ?? 'N/A',
            barangay: addr['Barangay']?.toString() ?? 'N/A',
            city: addr['City']?.toString() ?? 'Quezon City',
            province: addr['Province']?.toString() ?? 'Metro Manila',
            zipCode: addr['ZipCode']?.toString() ?? '1100',
          )
        : null,
    items: details.map((d) {
      final line = d as Map<String, dynamic>;
      final taxCode = (line['TaxCode']?.toString() ?? 'SR').toUpperCase();
      final fallbackClass =
          (taxCode == 'ES' || taxCode == 'EXEMPT' || taxCode == 'OS')
              ? 'VAT_EXEMPT'
              : (taxCode == 'ZR' || taxCode == 'ZERO')
                  ? 'ZERO_RATED'
                  : 'VATABLE';
      final resolved = _resolveTaxAndAtc(
        taxCode,
        fallbackClass,
        line['WTaxCode']?.toString(),
        taxMappings,
      );
      return RawLineItemInput(
        itemCd: line['StockCode']?.toString(),
        itemNm: line['Description']?.toString() ?? 'QNE Line Item',
        qty: (line['Qty'] as num?)?.toDouble() ?? 1.0,
        unitPrice: (line['UnitPrice'] as num?)?.toDouble() ?? 0.0,
        regularDiscountAmt: (line['Discount'] as num?)?.toDouble() ?? 0.0,
        taxClassification: resolved.taxClassification,
        atcCode: resolved.atcCode,
      );
    }).toList(),
  );
}

CanonicalIngestInput mapConnectorPayloadToCanonical(
  String connector,
  Map<String, dynamic> payload, {
  String? taxpayerId,
  Map<String, TaxMappingRule>? taxMappings,
}) {
  switch (connector.toLowerCase()) {
    case 'sap_b1':
      return mapSapB1ToCanonical(
        payload,
        taxpayerId: taxpayerId,
        taxMappings: taxMappings,
      );
    case 'netsuite':
      return mapNetSuiteToCanonical(
        payload,
        taxpayerId: taxpayerId,
        taxMappings: taxMappings,
      );
    case 'dynamics365':
      return mapDynamics365ToCanonical(
        payload,
        taxpayerId: taxpayerId,
        taxMappings: taxMappings,
      );
    case 'xero':
      return mapXeroToCanonical(
        payload,
        taxpayerId: taxpayerId,
        taxMappings: taxMappings,
      );
    case 'quickbooks':
      return mapQuickBooksToCanonical(
        payload,
        taxpayerId: taxpayerId,
        taxMappings: taxMappings,
      );
    case 'odoo':
      return mapOdooToCanonical(
        payload,
        taxpayerId: taxpayerId,
        taxMappings: taxMappings,
      );
    case 'zoho_books':
      return mapZohoBooksToCanonical(
        payload,
        taxpayerId: taxpayerId,
        taxMappings: taxMappings,
      );
    case 'qne':
      return mapQneToCanonical(
        payload,
        taxpayerId: taxpayerId,
        taxMappings: taxMappings,
      );
    /*
    case 'generic_pos':
    case 'desktop':
      final parsed = CanonicalIngestInput.fromJson(payload);
      return parsed.copyWith(taxpayerId: parsed.taxpayerId ?? taxpayerId);
    */
    // Gene - Dec, 5, 2026: default sourceSystem to DESKTOP_BRIDGE for desktop/generic_pos bridge payloads
    case 'generic_pos':
    case 'desktop':
      final parsed = CanonicalIngestInput.fromJson({
        ...payload,
        'sourceSystem': payload['sourceSystem'] ?? 'DESKTOP_BRIDGE',
      });
      return parsed.copyWith(taxpayerId: parsed.taxpayerId ?? taxpayerId);
    default:
      throw ArgumentError('Unsupported ERP connector: $connector');
  }
}

// Gene - Dec, 23, 2026: RFC 4180 CSV row parser handling quoted commas and escaped quotes
List<String> _parseCsvRow(String line) {
  final cols = <String>[];
  final buf = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (ch == '"') {
      if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
        buf.write('"');
        i += 1;
      } else {
        inQuotes = !inQuotes;
      }
    } else if (ch == ',' && !inQuotes) {
      cols.add(buf.toString().trim());
      buf.clear();
    } else {
      buf.write(ch);
    }
  }
  cols.add(buf.toString().trim());
  return cols;
}

List<CanonicalIngestInput> parseCsvBatchToCanonical(
  String csvText, {
  String? taxpayerId,
}) {
  final lines = csvText
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.length < 2) return const [];

  final grouped = <String, List<RawLineItemInput>>{};
  final headers = <String, CanonicalIngestInput>{};

  for (final row in lines.skip(1)) {
    // final cols = row
    //     .split(',')
    //     .map((c) => c.trim().replaceAll(RegExp(r'^"|"$'), ''))
    //     .toList();
    final cols = _parseCsvRow(row);
    if (cols.length < 8) continue;

    final compInvoiceId = cols[0];
    final buyerName = cols[1];
    final buyerTinRaw = cols[2];
    final docType = cols[3].isNotEmpty ? cols[3] : '01';
    final transClass = cols[4];
    final itemNm = cols[5];
    final qty = double.tryParse(cols[6]) ?? 1.0;
    final unitPrice = double.tryParse(cols[7]) ?? 0.0;
    final taxClass = cols.length > 8 && cols[8].isNotEmpty ? cols[8] : 'VATABLE';
    final atcCode = cols.length > 9 && cols[9].isNotEmpty ? cols[9] : null;
    final branchCd = cols.length > 10 && cols[10].isNotEmpty ? cols[10] : null;
    final direction =
        (cols.length > 11 && cols[11].toUpperCase() == 'PURCHASE')
            ? 'PURCHASE'
            : 'SALES';

    if (compInvoiceId.isEmpty || buyerName.isEmpty || itemNm.isEmpty) continue;

    final tin = buyerTinRaw.isNotEmpty ? normalizeTin9(buyerTinRaw) : null;
    final item = RawLineItemInput(
      itemNm: itemNm,
      qty: qty,
      unitPrice: unitPrice,
      taxClassification: taxClass,
      atcCode: atcCode,
    );

    if (!grouped.containsKey(compInvoiceId) && grouped.length >= 100) {
      throw ArgumentError('CSV batch exceeds maximum 100 invoices per upload.');
    }
    grouped.putIfAbsent(compInvoiceId, () => []).add(item);
    headers.putIfAbsent(
      compInvoiceId,
      () => CanonicalIngestInput(
        taxpayerId: taxpayerId,
        branchCd: branchCd,
        sourceSystem: 'CSV_BATCH',
        compInvoiceId: compInvoiceId,
        systemType: 'CAS',
        docType: docType,
        transClass: transClass.isNotEmpty
            ? transClass
            : (tin != null ? 'B2B' : 'B2C'),
        direction: direction,
        buyerName: buyerName,
        buyerTin: tin,
        buyerBranchCd: tin != null ? '0000' : null,
        items: grouped[compInvoiceId]!,
      ),
    );
  }

  return headers.values.toList();
}

// Gene - Dec, 25, 2026: convert a BIR v2.01 invoice record back to CanonicalIngestInput for lossless DLQ reprocessing
CanonicalIngestInput birPayloadToCanonicalInput(StoredInvoiceRecord record) {
  final p = record.payload;
  final isPurchase = record.direction == 'PURCHASE';
  return CanonicalIngestInput(
    taxpayerId: record.taxpayerId,
    branchCd: record.branchCd,
    sourceSystem: record.sourceSystem,
    externalRefId: record.externalRefId,
    compInvoiceId: p.compInvoiceId,
    systemType: p.systemType,
    docType: p.docType,
    transClass: p.transClass,
    direction: record.direction,
    isPaid: record.isPaid,
    issueDtm: p.issueDtm,
    // Gene - Dec, 30, 2026: carry dueDate back onto CanonicalIngestInput
    dueDate: record.dueDate,
    corrYN: p.corrYN,
    correctionCd: p.correctionCd,
    refEisUniqueId: p.refEisUniqueId,
    buyerName: isPurchase ? p.seller.regNm : p.buyer.regNm,
    buyerTin: isPurchase ? p.seller.tin : p.buyer.tin,
    buyerBranchCd: isPurchase ? p.seller.branchCd : p.buyer.branchCd,
    buyerCategory: isPurchase ? 'REGULAR' : p.buyer.buyerCategory,
    osacaPwdId: isPurchase ? null : p.buyer.osacaPwdId,
    buyerAddress: isPurchase ? p.seller.address : p.buyer.address,
    items: p.itemList
        .map(
          (i) => RawLineItemInput(
            itemCd: i.itemCd,
            itemNm: i.itemNm,
            unit: i.unit,
            qty: i.qty,
            unitPrice: i.unitCost,
            priceIncludesVat: false,
            taxClassification: i.taxClassification,
            discountType: i.discountType,
            regularDiscountAmt: i.discountAmt,
            atcCode: i.atcCode,
          ),
        )
        .toList(),
    otherChargesAmt: p.summary.otherChargesAmt,
  );
}
