// Gene - Nov, 20, 2026: Ported from eis pure-Dart BIR EIS/CAS engine.
import 'bir_eis_schema.dart';
// Gene - Dec, 25, 2026: use integer-centavo math to stop float drift across multi-line invoices
import 'centavo_math.dart';

/*
class AtcDefinition {
  final String code;
  final String description;
  final double rate;
  final String nature;

  const AtcDefinition({
    required this.code,
    required this.description,
    required this.rate,
    required this.nature,
  });

  Map<String, dynamic> toJson() => {
        'code': code,
        'description': description,
        'rate': rate,
        'nature': nature,
      };
}
*/
// Gene - Dec, 30, 2026: add taxKind ('EWT' or 'FWT') to AtcDefinition
class AtcDefinition {
  final String code;
  final String description;
  final double rate;
  final String nature;
  final String taxKind;

  const AtcDefinition({
    required this.code,
    required this.description,
    required this.rate,
    required this.nature,
    this.taxKind = 'EWT',
  });

  Map<String, dynamic> toJson() => {
        'code': code,
        'description': description,
        'rate': rate,
        'nature': nature,
        'taxKind': taxKind,
      };
}

// Gene - Dec, 5, 2026: expand BIR ATC catalog to match Postgres bir_atc_catalog reference table
const Map<String, AtcDefinition> birAtcCatalog = {
  'WI010': AtcDefinition(
    code: 'WI010',
    description: 'Professional / Talent Fees (Individual <= 3M gross)',
    rate: 0.05,
    nature: 'PROFESSIONALS',
  ),
  'WI011': AtcDefinition(
    code: 'WI011',
    description: 'Professional / Talent Fees (Individual > 3M gross)',
    rate: 0.10,
    nature: 'PROFESSIONALS',
  ),
  'WC010': AtcDefinition(
    code: 'WC010',
    description: 'Professional / Management / Consultancy Fees (Corporate)',
    rate: 0.10,
    nature: 'PROFESSIONALS',
  ),
  'WC011': AtcDefinition(
    code: 'WC011',
    description: 'Professional / Management Fees (Corporate > 720k)',
    rate: 0.15,
    nature: 'PROFESSIONALS',
  ),
  'WI100': AtcDefinition(
    code: 'WI100',
    description: 'Rentals - Real or Personal Property (Individual)',
    rate: 0.05,
    nature: 'RENTALS',
  ),
  'WC100': AtcDefinition(
    code: 'WC100',
    description: 'Rentals (Real or Personal Property - Corporate)',
    rate: 0.05,
    nature: 'RENTALS',
  ),
  'WI120': AtcDefinition(
    code: 'WI120',
    description: 'Contractors - General / Sub-contractors (Individual)',
    rate: 0.02,
    nature: 'CONTRACTORS',
  ),
  'WC120': AtcDefinition(
    code: 'WC120',
    description: 'Contractors - General / Sub-contractors (Corporate)',
    rate: 0.02,
    nature: 'CONTRACTORS',
  ),
  'WI140': AtcDefinition(
    code: 'WI140',
    description: 'Brokers / Commissions / Agents (Individual)',
    rate: 0.10,
    nature: 'COMMISSIONS',
  ),
  'WC140': AtcDefinition(
    code: 'WC140',
    description: 'Brokers / Commissions / Agents (Corporate)',
    rate: 0.10,
    nature: 'COMMISSIONS',
  ),
  'WI158': AtcDefinition(
    code: 'WI158',
    description: 'Top Withholding Agent - Income Payments for Goods (Individual)',
    rate: 0.01,
    nature: 'GOODS',
  ),
  'WC158': AtcDefinition(
    code: 'WC158',
    description: 'Top Withholding Agent - Income Payments for Goods (Corporate)',
    rate: 0.01,
    nature: 'GOODS',
  ),
  'WI160': AtcDefinition(
    code: 'WI160',
    description: 'Top Withholding Agent - Income Payments for Services (Individual)',
    rate: 0.02,
    nature: 'SERVICES',
  ),
  'WC160': AtcDefinition(
    code: 'WC160',
    description: 'Top Withholding Agent - Income Payments for Services (Corporate)',
    rate: 0.02,
    nature: 'SERVICES',
  ),
  'WC515': AtcDefinition(
    code: 'WC515',
    description: 'Commission / Service Fees - Advertising Agencies (Corporate)',
    rate: 0.02,
    nature: 'SERVICES',
  ),
  'WC640': AtcDefinition(
    code: 'WC640',
    description: 'Tolling / Logistics / Transport Services (Corporate)',
    rate: 0.02,
    nature: 'SERVICES',
  ),
  // Gene - Dec, 30, 2026: add Final Withholding Tax (FWT) ATC codes
  'WI260': AtcDefinition(
    code: 'WI260',
    description:
        'Royalties - Books, Literary Works & Musical Compositions / General (Individual)',
    rate: 0.20,
    nature: 'ROYALTIES',
    taxKind: 'FWT',
  ),
  'WC260': AtcDefinition(
    code: 'WC260',
    description: 'Royalties - Domestic / Resident Foreign Corporation',
    rate: 0.20,
    nature: 'ROYALTIES',
    taxKind: 'FWT',
  ),
  'WI202': AtcDefinition(
    code: 'WI202',
    description: 'Cash or Property Dividends - Individual Citizen / Resident',
    rate: 0.10,
    nature: 'DIVIDENDS',
    taxKind: 'FWT',
  ),
  'WC202': AtcDefinition(
    code: 'WC202',
    description: 'Cash or Property Dividends - Non-Resident / Final Schedule',
    rate: 0.10,
    nature: 'DIVIDENDS',
    taxKind: 'FWT',
  ),
  'WI340': AtcDefinition(
    code: 'WI340',
    description: 'Interest on Currency Bank Deposits / Yield (Individual)',
    rate: 0.20,
    nature: 'INTEREST',
    taxKind: 'FWT',
  ),
  'WC340': AtcDefinition(
    code: 'WC340',
    description: 'Interest / Yield on Deposit Substitutes (Corporate)',
    rate: 0.20,
    nature: 'INTEREST',
    taxKind: 'FWT',
  ),
  'WC410': AtcDefinition(
    code: 'WC410',
    description: 'Gross Income Paid to Non-Resident Foreign Corporation',
    rate: 0.25,
    nature: 'NON_RESIDENT_CORP',
    taxKind: 'FWT',
  ),
};

class RawLineItemInput {
  final String? itemCd;
  final String itemNm;
  final String unit;
  final double qty;
  final double unitPrice;
  final bool priceIncludesVat;
  final String? taxClassification;
  final String? discountType;
  final double regularDiscountAmt;
  final String? atcCode;

  const RawLineItemInput({
    this.itemCd,
    required this.itemNm,
    this.unit = 'PCS',
    required this.qty,
    required this.unitPrice,
    this.priceIncludesVat = false,
    this.taxClassification,
    this.discountType,
    this.regularDiscountAmt = 0.0,
    this.atcCode,
  });

  factory RawLineItemInput.fromJson(Map<String, dynamic> json) =>
      RawLineItemInput(
        itemCd: json['itemCd']?.toString(),
        itemNm: json['itemNm']?.toString() ?? '',
        unit: json['unit']?.toString() ?? 'PCS',
        qty: (json['qty'] as num?)?.toDouble() ?? 1.0,
        unitPrice: (json['unitPrice'] as num?)?.toDouble() ?? 0.0,
        priceIncludesVat: json['priceIncludesVat'] == true,
        taxClassification: json['taxClassification']?.toString(),
        discountType: json['discountType']?.toString(),
        regularDiscountAmt:
            (json['regularDiscountAmt'] as num?)?.toDouble() ?? 0.0,
        atcCode: json['atcCode']?.toString(),
      );
}

// double round2(double value) => (value * 100).roundToDouble() / 100.0;
// Gene - Dec, 25, 2026: route round2 and BIR tax breakdown through integer centavos
double round2(double value) => fromCentavos(toCentavos(value));

/*
({List<BirEisItem> itemList, BirEisSummary summary}) computeBirTaxBreakdown(
  List<RawLineItemInput> items,
  String sellerTaxType, {
  String buyerCategory = 'REGULAR',
  double otherChargesAmt = 0.0,
}) {
  var grossSalesAmt = 0.0;
  var totalDiscountAmt = 0.0;
  var scPwdDiscountAmt = 0.0;
  var netSalesTotal = 0.0;
  var vatableSales = 0.0;
  var vatExemptSales = 0.0;
  var zeroRatedSales = 0.0;
  var vatAmtTotal = 0.0;
  var withholdingTaxAmt = 0.0;

  final isStatutoryScPwd =
      buyerCategory == 'SENIOR_CITIZEN' || buyerCategory == 'PWD';

  final itemList = <BirEisItem>[];
  for (var index = 0; index < items.length; index++) {
    final raw = items[index];
    final qty = round2(raw.qty);
    final inputUnitPrice = round2(raw.unitPrice);

    var effectiveClassification = raw.taxClassification ??
        (sellerTaxType == 'NON_VAT' ? 'VAT_EXEMPT' : 'VATABLE');

    var effectiveDiscountType = raw.discountType ?? 'NONE';
    if (isStatutoryScPwd && effectiveClassification == 'VATABLE') {
      effectiveClassification = 'VAT_EXEMPT';
      effectiveDiscountType =
          buyerCategory == 'SENIOR_CITIZEN' ? 'SENIOR_CITIZEN' : 'PWD';
    }

    final baseUnitCost = raw.priceIncludesVat &&
            (raw.taxClassification ?? 'VATABLE') == 'VATABLE'
        ? round2(inputUnitPrice / 1.12)
        : inputUnitPrice;

    final grossAmt = round2(qty * baseUnitCost);
    final isItemScPwd = effectiveDiscountType == 'SENIOR_CITIZEN' ||
        effectiveDiscountType == 'PWD';
    if (isItemScPwd && effectiveClassification == 'VATABLE') {
      effectiveClassification = 'VAT_EXEMPT';
    }
    var discountAmt = round2(raw.regularDiscountAmt).clamp(0.0, grossAmt);
    final isStatutoryDisc = isItemScPwd ||
        effectiveDiscountType == 'NAAC' ||
        effectiveDiscountType == 'SOLO_PARENT';
    if (isStatutoryDisc && discountAmt == 0) {
      discountAmt = round2(grossAmt * 0.2);
    }
    if (isStatutoryDisc) {
      scPwdDiscountAmt = round2(scPwdDiscountAmt + discountAmt);
    }

    final netSales = round2((grossAmt - discountAmt).clamp(0.0, double.infinity));

    var vatAmt = 0.0;
    if (sellerTaxType == 'VAT' && effectiveClassification == 'VATABLE') {
      vatAmt = round2(netSales * 0.12);
      vatableSales = round2(vatableSales + netSales);
    } else if (effectiveClassification == 'ZERO_RATED') {
      zeroRatedSales = round2(zeroRatedSales + netSales);
    } else {
      vatExemptSales = round2(vatExemptSales + netSales);
    }

    final atcDef =
        raw.atcCode != null ? birAtcCatalog[raw.atcCode!.toUpperCase()] : null;
    final cwtRate = atcDef?.rate ?? 0.0;
    final cwtAmt = cwtRate > 0 ? round2(netSales * cwtRate) : 0.0;

    grossSalesAmt = round2(grossSalesAmt + grossAmt);
    totalDiscountAmt = round2(totalDiscountAmt + discountAmt);
    netSalesTotal = round2(netSalesTotal + netSales);
    vatAmtTotal = round2(vatAmtTotal + vatAmt);
    withholdingTaxAmt = round2(withholdingTaxAmt + cwtAmt);

    itemList.add(
      BirEisItem(
        lineNo: index + 1,
        itemCd: (raw.itemCd != null && raw.itemCd!.trim().isNotEmpty)
            ? raw.itemCd!.trim()
            : 'SKU-${(index + 1).toString().padLeft(3, '0')}',
        itemNm: raw.itemNm.trim(),
        unit: raw.unit.trim().isEmpty ? 'PCS' : raw.unit.trim(),
        qty: qty,
        unitCost: baseUnitCost,
        grossAmt: grossAmt,
        discountType: effectiveDiscountType,
        discountAmt: discountAmt,
        netSales: netSales,
        taxClassification: effectiveClassification,
        vatAmt: vatAmt,
        atcCode: atcDef?.code,
        cwtRate: cwtRate,
        cwtAmt: cwtAmt,
      ),
    );
  }

  final charges = round2(otherChargesAmt).clamp(0.0, double.infinity);
  final totalAmountDue =
      round2(netSalesTotal + vatAmtTotal + charges - withholdingTaxAmt);

  return (
    itemList: itemList,
    summary: BirEisSummary(
      grossSalesAmt: grossSalesAmt,
      totalDiscountAmt: totalDiscountAmt,
      scPwdDiscountAmt: scPwdDiscountAmt,
      netSales: netSalesTotal,
      vatableSales: vatableSales,
      vatExemptSales: vatExemptSales,
      zeroRatedSales: zeroRatedSales,
      vatAmt: vatAmtTotal,
      withholdingTaxAmt: withholdingTaxAmt,
      otherChargesAmt: charges,
      totalAmountDue: totalAmountDue,
    ),
  );
}
*/
/*
({List<BirEisItem> itemList, BirEisSummary summary}) computeBirTaxBreakdown(
  List<RawLineItemInput> items,
  String sellerTaxType, {
  String buyerCategory = 'REGULAR',
  double otherChargesAmt = 0.0,
}) {
  var grossSalesCents = 0;
  var totalDiscountCents = 0;
  var scPwdDiscountCents = 0;
  var netSalesCentsTotal = 0;
  var vatableSalesCents = 0;
  var vatExemptSalesCents = 0;
  var zeroRatedSalesCents = 0;
  var vatCentsTotal = 0;
  var withholdingTaxCents = 0;

  final isStatutoryScPwd =
      buyerCategory == 'SENIOR_CITIZEN' || buyerCategory == 'PWD';

  final itemList = <BirEisItem>[];
  for (var index = 0; index < items.length; index++) {
    final raw = items[index];
    final qty = round2(raw.qty);
    final inputUnitCents = toCentavos(raw.unitPrice);

    final rawClass = raw.taxClassification ??
        (sellerTaxType == 'NON_VAT' ? 'VAT_EXEMPT' : 'VATABLE');
    var effectiveClassification = rawClass;
    var effectiveDiscountType = raw.discountType ?? 'NONE';
    if (isStatutoryScPwd && effectiveClassification == 'VATABLE') {
      effectiveClassification = 'VAT_EXEMPT';
      effectiveDiscountType =
          buyerCategory == 'SENIOR_CITIZEN' ? 'SENIOR_CITIZEN' : 'PWD';
    }

    final isItemScPwd = effectiveDiscountType == 'SENIOR_CITIZEN' ||
        effectiveDiscountType == 'PWD';
    if (isItemScPwd && effectiveClassification == 'VATABLE') {
      effectiveClassification = 'VAT_EXEMPT';
    }

    // RA 10754 / RA 9994: strip 12% VAT before applying statutory discount on VAT-inclusive prices.
    final stripVat = raw.priceIncludesVat && rawClass == 'VATABLE';
    final baseUnitCents =
        stripVat ? removeVatInclusiveCents(inputUnitCents) : inputUnitCents;

    final grossCents = multiplyCentsByQty(baseUnitCents, qty);
    final rawRegDiscCents =
        toCentavos(raw.regularDiscountAmt).clamp(0, grossCents);
    final isStatutoryDisc = isItemScPwd ||
        effectiveDiscountType == 'NAAC' ||
        effectiveDiscountType == 'SOLO_PARENT';

    var discountCents = rawRegDiscCents;
    if (isStatutoryDisc && discountCents == 0) {
      discountCents = applyBasisPointsCents(grossCents, 2000);
    }
    discountCents = discountCents.clamp(0, grossCents);
    if (isStatutoryDisc) {
      scPwdDiscountCents += discountCents;
    }

    final netSalesCents = (grossCents - discountCents).clamp(0, grossCents);

    var vatCents = 0;
    if (sellerTaxType == 'VAT' && effectiveClassification == 'VATABLE') {
      vatCents = applyBasisPointsCents(netSalesCents, 1200);
      vatableSalesCents += netSalesCents;
    } else if (effectiveClassification == 'ZERO_RATED') {
      zeroRatedSalesCents += netSalesCents;
    } else {
      vatExemptSalesCents += netSalesCents;
    }

    final atcDef =
        raw.atcCode != null ? birAtcCatalog[raw.atcCode!.toUpperCase()] : null;
    final cwtRate = atcDef?.rate ?? 0.0;
    final cwtCents = cwtRate > 0
        ? applyBasisPointsCents(netSalesCents, rateToBasisPoints(cwtRate))
        : 0;

    grossSalesCents += grossCents;
    totalDiscountCents += discountCents;
    netSalesCentsTotal += netSalesCents;
    vatCentsTotal += vatCents;
    withholdingTaxCents += cwtCents;

    itemList.add(
      BirEisItem(
        lineNo: index + 1,
        itemCd: (raw.itemCd != null && raw.itemCd!.trim().isNotEmpty)
            ? raw.itemCd!.trim()
            : 'SKU-${(index + 1).toString().padLeft(3, '0')}',
        itemNm: raw.itemNm.trim(),
        unit: raw.unit.trim().isEmpty ? 'PCS' : raw.unit.trim(),
        qty: qty,
        unitCost: fromCentavos(baseUnitCents),
        grossAmt: fromCentavos(grossCents),
        discountType: effectiveDiscountType,
        discountAmt: fromCentavos(discountCents),
        netSales: fromCentavos(netSalesCents),
        taxClassification: effectiveClassification,
        vatAmt: fromCentavos(vatCents),
        atcCode: atcDef?.code,
        cwtRate: cwtRate,
        cwtAmt: fromCentavos(cwtCents),
      ),
    );
  }

  final rawChargesCents = toCentavos(otherChargesAmt);
  final chargesCents = rawChargesCents < 0 ? 0 : rawChargesCents;
  final totalAmountDueCents =
      netSalesCentsTotal + vatCentsTotal + chargesCents - withholdingTaxCents;

  return (
    itemList: itemList,
    summary: BirEisSummary(
      grossSalesAmt: fromCentavos(grossSalesCents),
      totalDiscountAmt: fromCentavos(totalDiscountCents),
      scPwdDiscountAmt: fromCentavos(scPwdDiscountCents),
      netSales: fromCentavos(netSalesCentsTotal),
      vatableSales: fromCentavos(vatableSalesCents),
      vatExemptSales: fromCentavos(vatExemptSalesCents),
      zeroRatedSales: fromCentavos(zeroRatedSalesCents),
      vatAmt: fromCentavos(vatCentsTotal),
      withholdingTaxAmt: fromCentavos(withholdingTaxCents),
      otherChargesAmt: fromCentavos(chargesCents),
      totalAmountDue: fromCentavos(totalAmountDueCents),
    ),
  );
}
*/
// Gene - Dec, 30, 2026: add InvoiceCalculationResult and foreign currency FX conversion
class InvoiceCalculationResult {
  final List<BirEisItem> itemList;
  final BirEisSummary summary;
  final String curCd;
  final double fxRate;
  final double? foreignTotalAmountDue;

  const InvoiceCalculationResult({
    required this.itemList,
    required this.summary,
    this.curCd = 'PHP',
    this.fxRate = 1.0,
    this.foreignTotalAmountDue,
  });
}

({List<BirEisItem> itemList, BirEisSummary summary}) _computeCentavoBreakdown(
  List<RawLineItemInput> items,
  String sellerTaxType, {
  required String buyerCategory,
  required double otherChargesAmt,
  required double fxRate,
}) {
  var grossSalesCents = 0;
  var totalDiscountCents = 0;
  var scPwdDiscountCents = 0;
  var netSalesCentsTotal = 0;
  var vatableSalesCents = 0;
  var vatExemptSalesCents = 0;
  var zeroRatedSalesCents = 0;
  var vatCentsTotal = 0;
  var withholdingTaxCents = 0;

  final isStatutoryScPwd =
      buyerCategory == 'SENIOR_CITIZEN' || buyerCategory == 'PWD';

  int scaleToCents(double val) => fxRate == 1.0
      ? toCentavos(val)
      : roundHalfAwayFromZero(val * fxRate * 100.0);

  final itemList = <BirEisItem>[];
  for (var index = 0; index < items.length; index++) {
    final raw = items[index];
    final qty = round2(raw.qty);
    final inputUnitCents = scaleToCents(raw.unitPrice);

    final rawClass = raw.taxClassification ??
        (sellerTaxType == 'NON_VAT' ? 'VAT_EXEMPT' : 'VATABLE');
    var effectiveClassification = rawClass;
    var effectiveDiscountType = raw.discountType ?? 'NONE';
    if (isStatutoryScPwd && effectiveClassification == 'VATABLE') {
      effectiveClassification = 'VAT_EXEMPT';
      effectiveDiscountType =
          buyerCategory == 'SENIOR_CITIZEN' ? 'SENIOR_CITIZEN' : 'PWD';
    }

    final isItemScPwd = effectiveDiscountType == 'SENIOR_CITIZEN' ||
        effectiveDiscountType == 'PWD';
    if (isItemScPwd && effectiveClassification == 'VATABLE') {
      effectiveClassification = 'VAT_EXEMPT';
    }

    // RA 10754 / RA 9994: strip 12% VAT before applying statutory discount on VAT-inclusive prices.
    final stripVat = raw.priceIncludesVat && rawClass == 'VATABLE';
    final baseUnitCents =
        stripVat ? removeVatInclusiveCents(inputUnitCents) : inputUnitCents;

    final grossCents = multiplyCentsByQty(baseUnitCents, qty);
    final rawRegDiscCents =
        scaleToCents(raw.regularDiscountAmt).clamp(0, grossCents);
    final isStatutoryDisc = isItemScPwd ||
        effectiveDiscountType == 'NAAC' ||
        effectiveDiscountType == 'SOLO_PARENT';

    var discountCents = rawRegDiscCents;
    if (isStatutoryDisc && discountCents == 0) {
      discountCents = applyBasisPointsCents(grossCents, 2000);
    }
    discountCents = discountCents.clamp(0, grossCents);
    if (isStatutoryDisc) {
      scPwdDiscountCents += discountCents;
    }

    final netSalesCents = (grossCents - discountCents).clamp(0, grossCents);

    var vatCents = 0;
    if (sellerTaxType == 'VAT' && effectiveClassification == 'VATABLE') {
      vatCents = applyBasisPointsCents(netSalesCents, 1200);
      vatableSalesCents += netSalesCents;
    } else if (effectiveClassification == 'ZERO_RATED') {
      zeroRatedSalesCents += netSalesCents;
    } else {
      vatExemptSalesCents += netSalesCents;
    }

    final atcDef =
        raw.atcCode != null ? birAtcCatalog[raw.atcCode!.toUpperCase()] : null;
    final cwtRate = atcDef?.rate ?? 0.0;
    final cwtCents = cwtRate > 0
        ? applyBasisPointsCents(netSalesCents, rateToBasisPoints(cwtRate))
        : 0;

    grossSalesCents += grossCents;
    totalDiscountCents += discountCents;
    netSalesCentsTotal += netSalesCents;
    vatCentsTotal += vatCents;
    withholdingTaxCents += cwtCents;

    itemList.add(
      BirEisItem(
        lineNo: index + 1,
        itemCd: (raw.itemCd != null && raw.itemCd!.trim().isNotEmpty)
            ? raw.itemCd!.trim()
            : 'SKU-${(index + 1).toString().padLeft(3, '0')}',
        itemNm: raw.itemNm.trim(),
        unit: raw.unit.trim().isEmpty ? 'PCS' : raw.unit.trim(),
        qty: qty,
        unitCost: fromCentavos(baseUnitCents),
        grossAmt: fromCentavos(grossCents),
        discountType: effectiveDiscountType,
        discountAmt: fromCentavos(discountCents),
        netSales: fromCentavos(netSalesCents),
        taxClassification: effectiveClassification,
        vatAmt: fromCentavos(vatCents),
        atcCode: atcDef?.code,
        cwtRate: cwtRate,
        cwtAmt: fromCentavos(cwtCents),
      ),
    );
  }

  final rawChargesCents = scaleToCents(otherChargesAmt);
  final chargesCents = rawChargesCents < 0 ? 0 : rawChargesCents;
  final totalAmountDueCents =
      netSalesCentsTotal + vatCentsTotal + chargesCents - withholdingTaxCents;

  return (
    itemList: itemList,
    summary: BirEisSummary(
      grossSalesAmt: fromCentavos(grossSalesCents),
      totalDiscountAmt: fromCentavos(totalDiscountCents),
      scPwdDiscountAmt: fromCentavos(scPwdDiscountCents),
      netSales: fromCentavos(netSalesCentsTotal),
      vatableSales: fromCentavos(vatableSalesCents),
      vatExemptSales: fromCentavos(vatExemptSalesCents),
      zeroRatedSales: fromCentavos(zeroRatedSalesCents),
      vatAmt: fromCentavos(vatCentsTotal),
      withholdingTaxAmt: fromCentavos(withholdingTaxCents),
      otherChargesAmt: fromCentavos(chargesCents),
      totalAmountDue: fromCentavos(totalAmountDueCents),
    ),
  );
}

InvoiceCalculationResult computeBirTaxBreakdown(
  List<RawLineItemInput> items,
  String sellerTaxType, {
  String buyerCategory = 'REGULAR',
  double otherChargesAmt = 0.0,
  String curCd = 'PHP',
  double fxRate = 1.0,
}) {
  final normCur = curCd.trim().isEmpty ? 'PHP' : curCd.trim().toUpperCase();
  if (normCur != 'PHP' && (fxRate.isNaN || fxRate.isInfinite || fxRate <= 0)) {
    throw ArgumentError('fxRate must be positive for foreign currency $normCur');
  }
  if (normCur == 'PHP') {
    final php = _computeCentavoBreakdown(
      items,
      sellerTaxType,
      buyerCategory: buyerCategory,
      otherChargesAmt: otherChargesAmt,
      fxRate: 1.0,
    );
    return InvoiceCalculationResult(
      itemList: php.itemList,
      summary: php.summary,
      curCd: 'PHP',
      fxRate: 1.0,
      foreignTotalAmountDue: null,
    );
  }

  final foreign = _computeCentavoBreakdown(
    items,
    sellerTaxType,
    buyerCategory: buyerCategory,
    otherChargesAmt: otherChargesAmt,
    fxRate: 1.0,
  );
  final php = _computeCentavoBreakdown(
    items,
    sellerTaxType,
    buyerCategory: buyerCategory,
    otherChargesAmt: otherChargesAmt,
    fxRate: fxRate,
  );
  return InvoiceCalculationResult(
    itemList: php.itemList,
    summary: php.summary,
    curCd: normCur,
    fxRate: fxRate,
    foreignTotalAmountDue: foreign.summary.totalAmountDue,
  );
}

InvoiceCalculationResult calculateInvoiceLinesAndSummary(
  List<RawLineItemInput> items,
  String sellerTaxType, {
  String buyerCategory = 'REGULAR',
  double otherChargesAmt = 0.0,
  String curCd = 'PHP',
  double fxRate = 1.0,
}) =>
    computeBirTaxBreakdown(
      items,
      sellerTaxType,
      buyerCategory: buyerCategory,
      otherChargesAmt: otherChargesAmt,
      curCd: curCd,
      fxRate: fxRate,
    );

List<String> validateBirArithmetic(BirEisPayloadV201 payload) {
  final errors = <String>[];
  final s = payload.summary;

  final lineNetSum =
      round2(payload.itemList.fold(0.0, (acc, i) => acc + i.netSales));
  final lineVatSum =
      round2(payload.itemList.fold(0.0, (acc, i) => acc + i.vatAmt));
  final lineCwtSum =
      round2(payload.itemList.fold(0.0, (acc, i) => acc + i.cwtAmt));

  if ((lineNetSum - s.netSales).abs() > 0.02) {
    errors.add(
      'VAL001: Summary.NetSales (${s.netSales}) does not match sum of ItemList.NetSales ($lineNetSum).',
    );
  }
  if ((lineVatSum - s.vatAmt).abs() > 0.02) {
    errors.add(
      'VAL001: Summary.VATAmt (${s.vatAmt}) does not match sum of ItemList.VATAmt ($lineVatSum).',
    );
  }
  if (payload.seller.type == 'VAT') {
    final expectedVat = round2(s.vatableSales * 0.12);
    if ((expectedVat - s.vatAmt).abs() > 0.05) {
      errors.add(
        'VAL001: Summary.VATAmt (${s.vatAmt}) deviates from 12% of VATableSales ($expectedVat).',
      );
    }
  }
  if ((lineCwtSum - s.withholdingTaxAmt).abs() > 0.02) {
    errors.add(
      'VAL001: Summary.WithholdingTaxAmt (${s.withholdingTaxAmt}) does not match line CWT sum ($lineCwtSum).',
    );
  }
  final bucketSum =
      round2(s.vatableSales + s.vatExemptSales + s.zeroRatedSales);
  if ((bucketSum - s.netSales).abs() > 0.02) {
    errors.add(
      'VAL001: VATableSales + VATExemptSales + ZeroRatedSales ($bucketSum) must equal NetSales (${s.netSales}).',
    );
  }
  final expectedTotalDue = round2(
    s.netSales + s.vatAmt + s.otherChargesAmt - s.withholdingTaxAmt,
  );
  if ((expectedTotalDue - s.totalAmountDue).abs() > 0.02) {
    errors.add(
      'VAL001: Summary.TotalAmountDue (${s.totalAmountDue}) does not equal NetSales + VATAmt + OtherChargesAmt - WithholdingTaxAmt ($expectedTotalDue).',
    );
  }

  return errors;
}
