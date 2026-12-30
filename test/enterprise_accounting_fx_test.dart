import 'package:eis/core/bir/annual_returns_fx_service.dart';
import 'package:eis/core/bir/bir_eis_schema.dart';
import 'package:eis/core/bir/cas_books_service.dart';
import 'package:eis/core/bir/centavo_math.dart';
import 'package:eis/core/bir/eis_engine_service.dart';
import 'package:eis/core/bir/erp_connectors_service.dart';
import 'package:eis/core/bir/financial_statements_service.dart';
import 'package:eis/core/bir/period_close_coa_service.dart';
import 'package:eis/core/bir/persistence/eis_store_persistence.dart';
import 'package:eis/core/bir/settlement_aging_service.dart';
import 'package:eis/core/bir/tax_calculator_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryPersistence implements EisStorePersistence {
  String? _data;

  @override
  String? readSync() => _data;

  @override
  void writeSync(String jsonContent) {
    _data = jsonContent;
  }
}

EisEngineService _makeEngine() {
  final engine = EisEngineService(persistPath: null);
  engine.registerTaxpayer(
    tin: '009123456',
    taxType: 'VAT',
    registeredName: 'Enterprise Test Corp.',
    businessName: 'Enterprise Test',
    email: 'accounting@example.com',
    eisCertId: 'ENT20260',
    headOfficeAddress: const BirAddress(
      street: '100 Ayala Ave',
      barangay: 'Bel-Air',
      city: 'Makati',
      province: 'Metro Manila',
      zipCode: '1226',
    ),
  );
  return engine;
}

StoredInvoiceRecord _buildPurchaseRecord({
  required String id,
  required List<RawLineItemInput> items,
  String docType = '02',
  bool isPaid = false,
  String issueDtm = '2026-10-15T10:00:00',
}) {
  final calc = computeBirTaxBreakdown(items, 'VAT');
  return StoredInvoiceRecord(
    id: id,
    taxpayerId: 'TP-1',
    branchCd: '0000',
    sourceSystem: 'IES_UI',
    direction: 'PURCHASE',
    isPaid: isPaid,
    status: 'TRANSMITTED',
    retryCount: 0,
    threeDayDeadlineAt: '2026-10-18T10:00:00Z',
    payload: BirEisPayloadV201(
      systemType: 'CAS',
      eisUniqueId: '20261015ENT2026000000001',
      compInvoiceId: 'AP-0001',
      issueDtm: issueDtm,
      docType: docType,
      transClass: 'B2B',
      corrYN: docType == '03' ? 'Y' : 'N',
      refEisUniqueId: docType == '03' ? '20261015ENT2026000000000' : null,
      seller: const SellerInfo(
        tin: '987654321',
        branchCd: '0000',
        type: 'VAT',
        regNm: 'Global Licensor Inc.',
        businessNm: 'Global Licensor',
        address: BirAddress(
          street: '10 Global Way',
          barangay: 'BGC',
          city: 'Taguig',
          province: 'Metro Manila',
          zipCode: '1634',
        ),
        email: 'vendor@example.com',
      ),
      buyer: const BuyerInfo(
        tin: '009123456',
        branchCd: '0000',
        regNm: 'Enterprise Test Corp.',
        address: null,
        buyerCategory: 'REGULAR',
      ),
      itemList: calc.itemList,
      summary: calc.summary,
    ),
    jwsToken: 'h.b.s',
    aesEnvelope: const AesGcmEnvelope(
      ivHex: '00',
      authTagHex: '00',
      ciphertextBase64: 'AA==',
      sha256Digest: '0123456789abcdef',
    ),
    createdAt: '2026-10-15T10:00:00Z',
  );
}

void main() {
  group('Multi-currency FX & BirEisPayloadV201 / StoredInvoiceRecord', () {
    test('preserves PHP JSON identically and serializes CurCd/FxRate/ForeignTotalAmountDue when foreign', () {
      final phpCalc = computeBirTaxBreakdown(
        const [
          RawLineItemInput(
            itemNm: 'Cloud License',
            qty: 1,
            unitPrice: 1000.00,
            taxClassification: 'VATABLE',
          ),
        ],
        'VAT',
        curCd: 'PHP',
      );
      expect(phpCalc.curCd, 'PHP');
      expect(phpCalc.fxRate, 1.0);
      expect(phpCalc.foreignTotalAmountDue, isNull);

      final phpPayload = BirEisPayloadV201(
        systemType: 'CAS',
        eisUniqueId: '20261230ENT2026000000001',
        compInvoiceId: 'SI-0000-000001',
        issueDtm: '2026-12-30T09:00:00',
        docType: '01',
        transClass: 'B2B',
        corrYN: 'N',
        seller: const SellerInfo(
          tin: '009123456',
          branchCd: '0000',
          type: 'VAT',
          regNm: 'Enterprise Test Corp.',
          businessNm: 'Enterprise Test',
          address: BirAddress(
            street: '100 Ayala',
            barangay: 'Bel-Air',
            city: 'Makati',
            province: 'Metro Manila',
            zipCode: '1226',
          ),
          email: 'a@example.com',
        ),
        buyer: const BuyerInfo(
          tin: '111222333',
          branchCd: '0000',
          regNm: 'Buyer Corp.',
          address: null,
          buyerCategory: 'REGULAR',
        ),
        itemList: phpCalc.itemList,
        summary: phpCalc.summary,
        curCd: phpCalc.curCd,
        fxRate: phpCalc.fxRate,
        foreignTotalAmountDue: phpCalc.foreignTotalAmountDue,
      );
      final phpJson = phpPayload.toJson();
      expect(phpJson.containsKey('CurCd'), isFalse);
      expect(phpJson.containsKey('FxRate'), isFalse);
      expect(phpJson.containsKey('ForeignTotalAmountDue'), isFalse);

      // USD invoice at 58.50 PHP/USD
      final usdCalc = computeBirTaxBreakdown(
        const [
          RawLineItemInput(
            itemNm: 'USD SaaS Plan',
            qty: 2,
            unitPrice: 100.00,
            taxClassification: 'VATABLE',
            atcCode: 'WC160',
          ),
        ],
        'VAT',
        curCd: 'usd',
        fxRate: 58.50,
      );
      expect(usdCalc.curCd, 'USD');
      expect(usdCalc.fxRate, 58.50);
      // Foreign: net 200.00 + VAT 24.00 - CWT 4.00 = 220.00 USD
      expect(usdCalc.foreignTotalAmountDue, 220.00);
      // PHP: 2 * 5850.00 = 11700.00 + 1404.00 VAT - 234.00 CWT = 12870.00 PHP
      expect(usdCalc.summary.netSales, 11700.00);
      expect(usdCalc.summary.vatAmt, 1404.00);
      expect(usdCalc.summary.withholdingTaxAmt, 234.00);
      expect(usdCalc.summary.totalAmountDue, 12870.00);

      final usdPayload = BirEisPayloadV201(
        systemType: 'CAS',
        eisUniqueId: '20261230ENT2026000000002',
        compInvoiceId: 'SI-0000-000002',
        issueDtm: '2026-12-30T09:05:00',
        docType: '02',
        transClass: 'B2B',
        corrYN: 'N',
        seller: phpPayload.seller,
        buyer: phpPayload.buyer,
        itemList: usdCalc.itemList,
        summary: usdCalc.summary,
        curCd: usdCalc.curCd,
        fxRate: usdCalc.fxRate,
        foreignTotalAmountDue: usdCalc.foreignTotalAmountDue,
      );
      expect(validateBirSchemaV201(usdPayload), isEmpty);
      expect(validateBirArithmetic(usdPayload), isEmpty);

      final usdJson = usdPayload.toJson();
      expect(usdJson['Currency'], 'PHP');
      expect(usdJson['CurCd'], 'USD');
      expect(usdJson['FxRate'], 58.50);
      expect(usdJson['ForeignTotalAmountDue'], 220.00);

      final roundTripped = BirEisPayloadV201.fromJson(usdJson);
      expect(roundTripped.curCd, 'USD');
      expect(roundTripped.fxRate, 58.50);
      expect(roundTripped.foreignTotalAmountDue, 220.00);
    });

    test('computes EUR and JPY FX conversions accurately and rejects invalid fxRate', () {
      final eurCalc = computeBirTaxBreakdown(
        const [
          RawLineItemInput(
            itemNm: 'EU Advisory',
            qty: 1,
            unitPrice: 500.00,
            taxClassification: 'ZERO_RATED',
          ),
        ],
        'VAT',
        otherChargesAmt: 25.00,
        curCd: 'EUR',
        fxRate: 63.25,
      );
      expect(eurCalc.curCd, 'EUR');
      expect(eurCalc.foreignTotalAmountDue, 525.00);
      expect(eurCalc.summary.zeroRatedSales, 31625.00);
      expect(eurCalc.summary.otherChargesAmt, 1581.25);
      expect(eurCalc.summary.totalAmountDue, 33206.25);

      final jpyCalc = computeBirTaxBreakdown(
        const [
          RawLineItemInput(
            itemNm: 'Tokyo Hosting',
            qty: 3,
            unitPrice: 10000.00,
            taxClassification: 'VATABLE',
          ),
        ],
        'VAT',
        curCd: 'JPY',
        fxRate: 0.385,
      );
      expect(jpyCalc.curCd, 'JPY');
      expect(jpyCalc.foreignTotalAmountDue, 33600.00);
      expect(jpyCalc.summary.netSales, 11550.00);
      expect(jpyCalc.summary.vatAmt, 1386.00);
      expect(jpyCalc.summary.totalAmountDue, 12936.00);

      for (final badRate in [0.0, -1.5, double.nan, double.infinity]) {
        expect(
          () => computeBirTaxBreakdown(
            const [RawLineItemInput(itemNm: 'Bad FX', qty: 1, unitPrice: 100)],
            'VAT',
            curCd: 'USD',
            fxRate: badRate,
          ),
          throwsArgumentError,
        );
      }
    });

    test('ingests foreign currency invoice via EisEngineService and tracks payment status / dueDate', () async {
      final engine = _makeEngine();
      final tp = engine.getTaxpayers().first;
      final inv = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          sourceSystem: 'IES_UI',
          docType: '02',
          transClass: 'B2B',
          direction: 'SALES',
          isPaid: false,
          issueDtm: '2026-12-10T12:00:00',
          dueDate: '2027-01-09',
          curCd: 'USD',
          fxRate: 56.00,
          buyerName: 'Pacific Client LLC',
          buyerTin: '444555666',
          items: const [
            RawLineItemInput(
              itemNm: 'Engineering Retainer',
              qty: 1,
              unitPrice: 1000.00,
              taxClassification: 'ZERO_RATED',
            ),
          ],
        ),
      );
      expect(inv.status, 'TRANSMITTED');
      expect(inv.payload.curCd, 'USD');
      expect(inv.payload.fxRate, 56.00);
      expect(inv.payload.foreignTotalAmountDue, 1000.00);
      expect(inv.payload.summary.totalAmountDue, 56000.00);
      expect(inv.dueDate, '2027-01-09');
      expect(inv.amountPaid, 0.0);
      expect(inv.paymentStatus, 'UNPAID');

      final partial = inv.copyWithPayment(
        amountPaid: 28000.00,
        paymentStatus: 'PARTIAL',
      );
      expect(partial.isPaid, isFalse);
      expect(partial.amountPaid, 28000.00);
      expect(partial.paymentStatus, 'PARTIAL');
      expect(partial.dueDate, '2027-01-09');

      final paid = partial.copyWithPayment(
        amountPaid: 56000.00,
        paymentStatus: 'PAID',
        dueDate: '2027-01-15',
      );
      expect(paid.isPaid, isTrue);
      expect(paid.paymentStatus, 'PAID');
      expect(paid.dueDate, '2027-01-15');

      // Legacy snapshot without amountPaid/paymentStatus/dueDate loads defaults
      final legacyMap = paid.toJson()
        ..remove('amountPaid')
        ..remove('paymentStatus')
        ..remove('dueDate');
      final legacy = StoredInvoiceRecord.fromJson(legacyMap);
      expect(legacy.amountPaid, 56000.00);
      expect(legacy.paymentStatus, 'PAID');
      expect(legacy.dueDate, '2026-12-10');
    });
  });

  group('FWT ATC Catalog & Mixed EWT/FWT Journal Routing', () {
    test('birAtcCatalog includes FWT entries with taxKind == FWT and keeps EWT default', () {
      expect(birAtcCatalog['WC160']?.taxKind, 'EWT');
      expect(birAtcCatalog['WC160']?.toJson()['taxKind'], 'EWT');

      const expectedFwt = {
        'WI260': 0.20,
        'WC260': 0.20,
        'WI202': 0.10,
        'WC202': 0.10,
        'WI340': 0.20,
        'WC340': 0.20,
        'WC410': 0.25,
      };
      for (final entry in expectedFwt.entries) {
        final def = birAtcCatalog[entry.key];
        expect(def, isNotNull, reason: '${entry.key} missing');
        expect(def!.taxKind, 'FWT');
        expect(def.rate, entry.value);
        expect(def.toJson()['taxKind'], 'FWT');
      }
    });

    test('routes pure FWT purchase withholding to 2130 and splits mixed EWT + FWT into 2120 and 2130', () {
      final fwtOnly = _buildPurchaseRecord(
        id: 'INV-FWT-1',
        items: const [
          RawLineItemInput(
            itemNm: 'Software Royalty',
            qty: 1,
            unitPrice: 10000.00,
            taxClassification: 'VAT_EXEMPT',
            atcCode: 'WC260',
          ),
        ],
      );
      final fwtEntries = createJournalEntriesForInvoice(fwtOnly);
      expect(fwtEntries, hasLength(1));
      final fwtLines = fwtEntries.first.lines;
      expect(fwtLines.any((l) => l.accountCode == '2120'), isFalse);
      final fwtLine = fwtLines.firstWhere((l) => l.accountCode == '2130');
      expect(fwtLine.credit, 2000.00);
      expect(toCentavos(fwtEntries.first.totalDebit), toCentavos(fwtEntries.first.totalCredit));

      final mixed = _buildPurchaseRecord(
        id: 'INV-MIX-1',
        items: const [
          RawLineItemInput(
            itemNm: 'Consulting Fee (EWT 2%)',
            qty: 1,
            unitPrice: 10000.00,
            taxClassification: 'VATABLE',
            atcCode: 'WC160',
          ),
          RawLineItemInput(
            itemNm: 'NRFC Licensing (FWT 25%)',
            qty: 1,
            unitPrice: 20000.00,
            taxClassification: 'VAT_EXEMPT',
            atcCode: 'WC410',
          ),
        ],
      );
      final mixedEntries = createJournalEntriesForInvoice(mixed);
      expect(mixedEntries, hasLength(1));
      final mLines = mixedEntries.first.lines;
      final ewtLine = mLines.firstWhere((l) => l.accountCode == '2120');
      final fwtMixLine = mLines.firstWhere((l) => l.accountCode == '2130');
      expect(ewtLine.credit, 200.00);
      expect(fwtMixLine.credit, 5000.00);
      expect(
        toCentavos(mixedEntries.first.totalDebit),
        toCentavos(mixedEntries.first.totalCredit),
      );

      final mixedCm = _buildPurchaseRecord(
        id: 'INV-MIX-CM',
        docType: '03',
        items: const [
          RawLineItemInput(
            itemNm: 'Consulting Reversal',
            qty: 1,
            unitPrice: 5000.00,
            taxClassification: 'VATABLE',
            atcCode: 'WC160',
          ),
          RawLineItemInput(
            itemNm: 'Dividend Return',
            qty: 1,
            unitPrice: 10000.00,
            taxClassification: 'VAT_EXEMPT',
            atcCode: 'WI202',
          ),
        ],
      );
      final cmEntries = createJournalEntriesForInvoice(mixedCm);
      expect(cmEntries.first.lines.firstWhere((l) => l.accountCode == '2120').debit, 100.00);
      expect(cmEntries.first.lines.firstWhere((l) => l.accountCode == '2130').debit, 1000.00);
      expect(toCentavos(cmEntries.first.totalDebit), toCentavos(cmEntries.first.totalCredit));
    });
  });

  group('Expanded PFRS COA, Custom Accounts & Period-Close Financial Statements', () {
    test('expanded COA includes 2130/3010/3020/4090/6090 and ChartOfAccountItem serializes isSystem', () {
      final codes = {for (final a in pfrsChartOfAccounts) a.code: a};
      expect(codes['2130']?.category, 'LIABILITY');
      expect(codes['3010']?.category, 'EQUITY');
      expect(codes['3020']?.category, 'EQUITY');
      expect(codes['4090']?.category, 'REVENUE');
      expect(codes['6090']?.category, 'EXPENSE');

      const custom = ChartOfAccountItem(
        code: '4030',
        name: 'SaaS Subscription Revenue',
        category: 'REVENUE',
        normalBalance: 'CREDIT',
        isSystem: false,
      );
      final decoded = ChartOfAccountItem.fromJson(custom.toJson());
      expect(decoded.code, '4030');
      expect(decoded.name, 'SaaS Subscription Revenue');
      expect(decoded.isSystem, isFalse);
    });

    test('resolves custom COA accounts in Trial Balance, P&L, and Balance Sheet before and after period close', () {
      const customAccounts = [
        ChartOfAccountItem(
          code: '1020',
          name: 'BDO Corporate Checking',
          category: 'ASSET',
          normalBalance: 'DEBIT',
          isSystem: false,
        ),
        ChartOfAccountItem(
          code: '4030',
          name: 'SaaS Subscription Revenue',
          category: 'REVENUE',
          normalBalance: 'CREDIT',
          isSystem: false,
        ),
        ChartOfAccountItem(
          code: '6020',
          name: 'Cloud Infrastructure Expense',
          category: 'EXPENSE',
          normalBalance: 'DEBIT',
          isSystem: false,
        ),
      ];

      final entries = <CasJournalEntry>[
        const CasJournalEntry(
          id: 'JE-1',
          taxpayerId: 'TP-1',
          branchCd: '0000',
          bookType: 'GJ',
          entryDate: '2026-10-01',
          referenceNo: 'CAP-2026-01',
          eisUniqueId: '',
          counterpartyName: 'Founders',
          particulars: 'Initial share capital',
          lines: [
            JournalLine(accountCode: '1020', accountName: 'BDO Corporate Checking', debit: 100000.00, credit: 0),
            JournalLine(accountCode: '3010', accountName: 'Owner / Share Capital', debit: 0, credit: 100000.00),
          ],
          totalDebit: 100000.00,
          totalCredit: 100000.00,
          createdAt: '2026-10-01T00:00:00Z',
        ),
        const CasJournalEntry(
          id: 'JE-2',
          taxpayerId: 'TP-1',
          branchCd: '0000',
          bookType: 'SJ',
          entryDate: '2026-10-10',
          referenceNo: 'SI-0001',
          eisUniqueId: '20261010ENT00001',
          counterpartyName: 'Client A',
          particulars: 'SaaS + FX gain',
          lines: [
            JournalLine(accountCode: '1020', accountName: 'BDO Corporate Checking', debit: 50500.00, credit: 0),
            JournalLine(accountCode: '4030', accountName: 'SaaS Subscription Revenue', debit: 0, credit: 50000.00),
            JournalLine(accountCode: '4090', accountName: 'Realized Foreign Exchange Gain', debit: 0, credit: 500.00),
          ],
          totalDebit: 50500.00,
          totalCredit: 50500.00,
          createdAt: '2026-10-10T00:00:00Z',
        ),
        const CasJournalEntry(
          id: 'JE-3',
          taxpayerId: 'TP-1',
          branchCd: '0000',
          bookType: 'CDJ',
          entryDate: '2026-10-20',
          referenceNo: 'PV-0001',
          eisUniqueId: '',
          counterpartyName: 'Cloud & FX',
          particulars: 'Hosting + FX loss',
          lines: [
            JournalLine(accountCode: '6020', accountName: 'Cloud Infrastructure Expense', debit: 12000.00, credit: 0),
            JournalLine(accountCode: '6090', accountName: 'Realized Foreign Exchange Loss', debit: 200.00, credit: 0),
            JournalLine(accountCode: '1020', accountName: 'BDO Corporate Checking', debit: 0, credit: 12200.00),
          ],
          totalDebit: 12200.00,
          totalCredit: 12200.00,
          createdAt: '2026-10-20T00:00:00Z',
        ),
      ];

      // Before period close
      final tbOpen = computeTrialBalance(entries, customAccounts: customAccounts);
      expect(tbOpen.isBalanced, isTrue);
      expect(
        tbOpen.rows.firstWhere((r) => r.accountCode == '4030').accountName,
        'SaaS Subscription Revenue',
      );
      expect(
        tbOpen.rows.firstWhere((r) => r.accountCode == '1020').category,
        'ASSET',
      );

      final isOpen = FinancialStatementsService.buildIncomeStatement(
        entries,
        taxpayerName: 'Enterprise Test Corp.',
        customAccounts: customAccounts,
      );
      expect(isOpen.grossRevenue, 50500.00);
      expect(isOpen.totalExpenses, 12200.00);
      expect(isOpen.netIncome, 38300.00);

      final bsOpen = FinancialStatementsService.buildBalanceSheet(
        entries,
        taxpayerName: 'Enterprise Test Corp.',
        customAccounts: customAccounts,
      );
      expect(bsOpen.isBalanced, isTrue);
      expect(bsOpen.totalAssets, 138300.00);
      expect(bsOpen.totalEquity, 138300.00);

      // Post period closing entry CLOSE-2026-10 moving net income 38,300 into 3020 Retained Earnings
      final closedEntries = [
        ...entries,
        const CasJournalEntry(
          id: 'JE-CLOSE-1',
          taxpayerId: 'TP-1',
          branchCd: '0000',
          bookType: 'GJ',
          entryDate: '2026-10-31',
          referenceNo: 'CLOSE-2026-10',
          eisUniqueId: '',
          counterpartyName: 'Period Close',
          particulars: 'Close Oct 2026 nominal accounts to Retained Earnings',
          lines: [
            JournalLine(accountCode: '4030', accountName: 'SaaS Subscription Revenue', debit: 50000.00, credit: 0),
            JournalLine(accountCode: '4090', accountName: 'Realized Foreign Exchange Gain', debit: 500.00, credit: 0),
            JournalLine(accountCode: '6020', accountName: 'Cloud Infrastructure Expense', debit: 0, credit: 12000.00),
            JournalLine(accountCode: '6090', accountName: 'Realized Foreign Exchange Loss', debit: 0, credit: 200.00),
            JournalLine(accountCode: '3020', accountName: 'Retained Earnings', debit: 0, credit: 38300.00),
          ],
          totalDebit: 50500.00,
          totalCredit: 50500.00,
          createdAt: '2026-10-31T23:59:59Z',
        ),
      ];

      // P&L with default excludeClosingEntries = true still displays earned revenues & expenses
      final isClosedDefault = FinancialStatementsService.buildIncomeStatement(
        closedEntries,
        taxpayerName: 'Enterprise Test Corp.',
        customAccounts: customAccounts,
      );
      expect(isClosedDefault.grossRevenue, 50500.00);
      expect(isClosedDefault.totalExpenses, 12200.00);
      expect(isClosedDefault.netIncome, 38300.00);

      // P&L with excludeClosingEntries = false shows zeroed nominal balances
      final isClosedIncluded = FinancialStatementsService.buildIncomeStatement(
        closedEntries,
        taxpayerName: 'Enterprise Test Corp.',
        customAccounts: customAccounts,
        excludeClosingEntries: false,
      );
      expect(isClosedIncluded.netIncome, 0.00);

      // Balance sheet includes closing entries: 3020 holds 38,300 and Assets == Liabilities + Equity
      final bsClosed = FinancialStatementsService.buildBalanceSheet(
        closedEntries,
        taxpayerName: 'Enterprise Test Corp.',
        customAccounts: customAccounts,
      );
      expect(bsClosed.isBalanced, isTrue);
      expect(bsClosed.totalAssets, 138300.00);
      expect(bsClosed.totalEquity, 138300.00);
      expect(
        bsClosed.equityLines.firstWhere((l) => l.accountCode == '3020').amount,
        38300.00,
      );
      expect(
        bsClosed.equityLines.firstWhere((l) => l.accountCode == '3900').amount,
        0.00,
      );
    });
  });

  group('Task 2: Settlements (CRJ/CDJ), PAS 21 FX, Manual GJ & AR/AP Aging', () {
    test('records partial and full SALES collection (CRJ) with late BIR Form 2307 CWT', () async {
      final engine = _makeEngine();
      final tp = engine.getTaxpayers().first;

      // Unpaid B2B sales invoice: net 10,000 + VAT 1,200 = 11,200.00 PHP
      final inv = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          sourceSystem: 'IES_UI',
          docType: '01',
          direction: 'SALES',
          isPaid: false,
          issueDtm: '2026-10-05T09:00:00',
          dueDate: '2026-10-20',
          buyerName: 'Acme Buyer Corp.',
          buyerTin: '123456789',
          items: const [
            RawLineItemInput(
              itemNm: 'Enterprise License',
              qty: 1,
              unitPrice: 10000.00,
              taxClassification: 'VATABLE',
            ),
          ],
        ),
      );
      expect(inv.paymentStatus, 'UNPAID');
      expect(inv.amountPaid, 0.0);

      // Partial collection: PHP 5,000.00 cash
      final stl1 = engine.recordInvoiceSettlement(
        invoiceId: inv.id,
        settlementDate: '2026-10-12',
        amountSettledPhp: 5000.00,
        paymentMethod: 'BANK_TRANSFER',
        referenceNo: 'OR-1001',
      );
      expect(stl1.id, startsWith('STL-'));
      expect(stl1.direction, 'SALES');
      expect(stl1.amountSettledPhp, 5000.00);
      expect(stl1.realizedFxVariancePhp, 0.0);

      final after1 = engine.getInvoiceById(inv.id)!;
      expect(after1.paymentStatus, 'PARTIAL');
      expect(after1.amountPaid, 5000.00);

      // Full remaining collection with late BIR 2307: PHP 6,000 cash + PHP 200 CWT
      final stl2 = engine.recordInvoiceSettlement(
        invoiceId: inv.id,
        settlementDate: '2026-10-18',
        amountSettledPhp: 6000.00,
        cwt2307Amt: 200.00,
        paymentMethod: 'CHECK',
        referenceNo: 'OR-1002',
      );
      expect(stl2.cwt2307Amt, 200.00);

      final after2 = engine.getInvoiceById(inv.id)!;
      expect(after2.paymentStatus, 'PAID');
      expect(after2.isPaid, isTrue);
      expect(after2.amountPaid, 11200.00);

      final crjEntries =
          engine.getCasBooks(taxpayerId: tp.id, bookType: 'CRJ')['entries']
              as List<dynamic>;
      expect(crjEntries.length, 2);
      final stl2Entry = crjEntries
          .map((e) => CasJournalEntry.fromJson(e as Map<String, dynamic>))
          .firstWhere((e) => e.id == stl2.casEntryId);
      expect(stl2Entry.totalDebit, 6200.00);
      expect(stl2Entry.totalCredit, 6200.00);
      expect(
        stl2Entry.lines.firstWhere((l) => l.accountCode == '1010').debit,
        6000.00,
      );
      expect(
        stl2Entry.lines.firstWhere((l) => l.accountCode == '1150').debit,
        200.00,
      );
      expect(
        stl2Entry.lines.firstWhere((l) => l.accountCode == '1110').credit,
        6200.00,
      );

      // Over-settlement on PAID invoice must fail
      expect(
        () => engine.recordInvoiceSettlement(
          invoiceId: inv.id,
          settlementDate: '2026-10-19',
          amountSettledPhp: 1.00,
        ),
        throwsArgumentError,
      );
    });

    test('records PURCHASE disbursement (CDJ) and PAS 21 realized FX gain 4090 / loss 6090', () async {
      final engine = _makeEngine();
      final tp = engine.getTaxpayers().first;

      // USD Sales invoice: $100 @ 58.00 = PHP 5,800.00 (Zero-rated export)
      final usdSale = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          sourceSystem: 'IES_UI',
          docType: '02',
          transClass: 'EXPORT',
          direction: 'SALES',
          isPaid: false,
          issueDtm: '2026-10-02T10:00:00',
          curCd: 'USD',
          fxRate: 58.00,
          buyerName: 'US Client LLC',
          buyerTin: '555666777',
          items: const [
            RawLineItemInput(
              itemNm: 'Export Consulting',
              qty: 1,
              unitPrice: 100.00,
              taxClassification: 'ZERO_RATED',
            ),
          ],
        ),
      );

      // Collect $100 at stronger USD spot rate 59.50 -> PHP 5,950.00 (FX Gain 150.00)
      final gainStl = engine.recordInvoiceSettlement(
        invoiceId: usdSale.id,
        settlementDate: '2026-10-10',
        amountSettledPhp: 5950.00,
        settlementCurrency: 'USD',
        settlementFxRate: 59.50,
        referenceNo: 'OR-FX-GAIN',
      );
      expect(gainStl.realizedFxVariancePhp, 150.00);
      expect(engine.getInvoiceById(usdSale.id)!.paymentStatus, 'PAID');

      // USD Sales invoice 2: $100 @ 58.00 collected at 56.50 -> PHP 5,650.00 (FX Loss -150.00)
      final usdSale2 = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          sourceSystem: 'IES_UI',
          docType: '02',
          transClass: 'EXPORT',
          direction: 'SALES',
          isPaid: false,
          issueDtm: '2026-10-03T10:00:00',
          curCd: 'USD',
          fxRate: 58.00,
          buyerName: 'US Client LLC',
          buyerTin: '555666777',
          items: const [
            RawLineItemInput(
              itemNm: 'Export Support',
              qty: 1,
              unitPrice: 100.00,
              taxClassification: 'ZERO_RATED',
            ),
          ],
        ),
      );
      final lossStl = engine.recordInvoiceSettlement(
        invoiceId: usdSale2.id,
        settlementDate: '2026-10-11',
        amountSettledPhp: 5650.00,
        settlementCurrency: 'USD',
        settlementFxRate: 56.50,
        referenceNo: 'OR-FX-LOSS',
      );
      expect(lossStl.realizedFxVariancePhp, -150.00);

      // USD Purchase invoice: $100 @ 58.00 = PHP 5,800.00 AP
      final usdBill = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          sourceSystem: 'IES_UI',
          docType: '02',
          transClass: 'B2B',
          direction: 'PURCHASE',
          isPaid: false,
          issueDtm: '2026-10-04T10:00:00',
          curCd: 'USD',
          fxRate: 58.00,
          buyerName: 'Cloud Vendor Inc.',
          buyerTin: '888999000',
          items: const [
            RawLineItemInput(
              itemNm: 'Foreign SaaS',
              qty: 1,
              unitPrice: 100.00,
              taxClassification: 'VAT_EXEMPT',
            ),
          ],
        ),
      );
      // Pay AP when USD weakens to 57.00 -> pay PHP 5,700.00 to clear 5,800.00 AP -> FX Gain 100.00
      final apGainStl = engine.recordInvoiceSettlement(
        invoiceId: usdBill.id,
        settlementDate: '2026-10-14',
        amountSettledPhp: 5700.00,
        settlementCurrency: 'USD',
        settlementFxRate: 57.00,
        referenceNo: 'PV-FX-GAIN',
      );
      expect(apGainStl.direction, 'PURCHASE');
      expect(apGainStl.realizedFxVariancePhp, 100.00);
      expect(engine.getInvoiceById(usdBill.id)!.paymentStatus, 'PAID');

      // USD Purchase invoice 2 paid when USD strengthens to 59.00 -> pay 5,900.00 -> FX Loss -100.00
      final usdBill2 = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          sourceSystem: 'IES_UI',
          docType: '02',
          transClass: 'B2B',
          direction: 'PURCHASE',
          isPaid: false,
          issueDtm: '2026-10-05T10:00:00',
          curCd: 'USD',
          fxRate: 58.00,
          buyerName: 'Cloud Vendor Inc.',
          buyerTin: '888999000',
          items: const [
            RawLineItemInput(
              itemNm: 'Foreign Compute',
              qty: 1,
              unitPrice: 100.00,
              taxClassification: 'VAT_EXEMPT',
            ),
          ],
        ),
      );
      final apLossStl = engine.recordInvoiceSettlement(
        invoiceId: usdBill2.id,
        settlementDate: '2026-10-15',
        amountSettledPhp: 5900.00,
        settlementCurrency: 'USD',
        settlementFxRate: 59.00,
        referenceNo: 'PV-FX-LOSS',
      );
      expect(apLossStl.realizedFxVariancePhp, -100.00);

      final tb = engine.getTrialBalance(taxpayerId: tp.id);
      expect(tb.isBalanced, isTrue);
      // 4090 FX Gain = 150 + 100 = 250.00
      expect(tb.rows.firstWhere((r) => r.accountCode == '4090').netBalance, 250.00);
      // 6090 FX Loss = 150 + 100 = 250.00
      expect(tb.rows.firstWhere((r) => r.accountCode == '6090').netBalance, 250.00);
    });

    test('validates and posts manual GJ journal entries', () {
      final engine = _makeEngine();
      final tp = engine.getTaxpayers().first;

      // Reject unbalanced
      expect(
        () => engine.postManualJournalEntry(
          taxpayerId: tp.id,
          entryDate: '2026-10-20',
          referenceNo: 'JV-001',
          particulars: 'Unbalanced test',
          lines: const [
            ManualJournalLineInput(accountCode: '1010', debit: 1000.00),
            ManualJournalLineInput(accountCode: '3010', credit: 900.00),
          ],
        ),
        throwsArgumentError,
      );

      // Reject unknown account
      expect(
        () => engine.postManualJournalEntry(
          taxpayerId: tp.id,
          entryDate: '2026-10-20',
          referenceNo: 'JV-002',
          particulars: 'Unknown account test',
          lines: const [
            ManualJournalLineInput(accountCode: '9999', debit: 500.00),
            ManualJournalLineInput(accountCode: '3010', credit: 500.00),
          ],
        ),
        throwsArgumentError,
      );

      // Reject line with both debit and credit
      expect(
        () => engine.postManualJournalEntry(
          taxpayerId: tp.id,
          entryDate: '2026-10-20',
          referenceNo: 'JV-003',
          particulars: 'Both debit and credit test',
          lines: const [
            ManualJournalLineInput(accountCode: '1010', debit: 500.00, credit: 500.00),
            ManualJournalLineInput(accountCode: '3010', credit: 500.00),
          ],
        ),
        throwsArgumentError,
      );

      // Reject reserved CLOSE- prefix on manual GJ entries
      expect(
        () => engine.postManualJournalEntry(
          taxpayerId: tp.id,
          entryDate: '2026-10-31',
          referenceNo: 'CLOSE-2026-10',
          particulars: 'Attempted manual close',
          lines: const [
            ManualJournalLineInput(accountCode: '4010', debit: 500.00),
            ManualJournalLineInput(accountCode: '3020', credit: 500.00),
          ],
        ),
        throwsArgumentError,
      );

      // Post valid GJ capital infusion
      final gj = engine.postManualJournalEntry(
        taxpayerId: tp.id,
        entryDate: '2026-10-01',
        referenceNo: 'JV-CAP-01',
        particulars: 'Paid-in share capital',
        lines: const [
          ManualJournalLineInput(accountCode: '1010', debit: 250000.00),
          ManualJournalLineInput(accountCode: '3010', credit: 250000.00),
        ],
      );
      expect(gj.bookType, 'GJ');
      expect(gj.totalDebit, 250000.00);
      expect(gj.totalCredit, 250000.00);
      expect(engine.getTrialBalance(taxpayerId: tp.id).isBalanced, isTrue);
    });

    test('builds 5-bucket AR/AP aging report with Credit Memo adjustments and CSV export', () async {
      final engine = _makeEngine();
      final tp = engine.getTaxpayers().first;

      Future<StoredInvoiceRecord> addSale({
        required String issueDtm,
        required String dueDate,
        required String buyer,
        required String tin,
        required double amount,
      }) {
        return engine.ingestAndTransmitInvoice(
          CanonicalIngestInput(
            taxpayerId: tp.id,
            sourceSystem: 'IES_UI',
            docType: '01',
            direction: 'SALES',
            isPaid: false,
            issueDtm: issueDtm,
            dueDate: dueDate,
            buyerName: buyer,
            buyerTin: tin,
            items: [
              RawLineItemInput(
                itemNm: 'Item',
                qty: 1,
                unitPrice: amount,
                taxClassification: 'VAT_EXEMPT',
              ),
            ],
          ),
        );
      }

      // As of 2026-12-30:
      // 1) Current: due 2027-01-10 -> -11 days -> CURRENT (PHP 1,000)
      await addSale(
        issueDtm: '2026-12-20T09:00:00',
        dueDate: '2027-01-10',
        buyer: 'Alpha Corp',
        tin: '111111111',
        amount: 1000.00,
      );
      // 2) 1-30 days: due 2026-12-15 -> 15 days -> DAYS_1_30 (PHP 2,000, partial paid 500 -> 1,500)
      final inv30 = await addSale(
        issueDtm: '2026-11-15T09:00:00',
        dueDate: '2026-12-15',
        buyer: 'Alpha Corp',
        tin: '111111111',
        amount: 2000.00,
      );
      engine.recordInvoiceSettlement(
        invoiceId: inv30.id,
        settlementDate: '2026-12-20',
        amountSettledPhp: 500.00,
      );
      // 3) 31-60 days: due 2026-11-15 -> 45 days -> DAYS_31_60 (PHP 3,000 - CM 1,000 = 2,000)
      final inv60 = await addSale(
        issueDtm: '2026-10-15T09:00:00',
        dueDate: '2026-11-15',
        buyer: 'Beta Trading',
        tin: '222222222',
        amount: 3000.00,
      );
      await engine.issueCreditMemo(
        inv60.id,
        items: const [
          RawLineItemInput(
            itemNm: 'Partial Return',
            qty: 1,
            unitPrice: 1000.00,
            taxClassification: 'VAT_EXEMPT',
          ),
        ],
      );
      // 4) 61-90 days: due 2026-10-15 -> 76 days -> DAYS_61_90 (PHP 4,000)
      await addSale(
        issueDtm: '2026-09-15T09:00:00',
        dueDate: '2026-10-15',
        buyer: 'Gamma Corp',
        tin: '333333333',
        amount: 4000.00,
      );
      // 5) 90+ days: due 2026-08-01 -> 151 days -> DAYS_90_PLUS (PHP 5,000)
      await addSale(
        issueDtm: '2026-07-01T09:00:00',
        dueDate: '2026-08-01',
        buyer: 'Delta Holdings',
        tin: '444444444',
        amount: 5000.00,
      );

      final aging = engine.generateAgingReport(
        taxpayerId: tp.id,
        direction: 'SALES',
        asOfDate: '2026-12-30',
      );

      expect(aging.currentAmt, 1000.00);
      expect(aging.days1To30Amt, 1500.00);
      expect(aging.days31To60Amt, 2000.00);
      expect(aging.days61To90Amt, 4000.00);
      expect(aging.days90PlusAmt, 5000.00);
      expect(aging.totalOpenAmt, 13500.00);
      expect(aging.counterpartyRows.first.counterpartyName, 'Delta Holdings');
      expect(aging.counterpartyRows.first.totalOpenAmt, 5000.00);
      expect(aging.toCsv(), contains('Delta Holdings'));
      expect(aging.toCsv(), contains('DAYS_90_PLUS'));
    });
  });

  group('Task 3A: Custom COA, Period Close (3020) & Fiscal Period Locks', () {
    test('blocks overriding system accounts, supports custom COA, closes period to 3020, and locks without sequence gaps', () async {
      final engine = _makeEngine();
      final tp = engine.getTaxpayers().first;

      // Cannot override built-in control account
      expect(
        () => engine.upsertCustomAccount(
          code: '1010',
          name: 'Hacked Cash',
          category: 'ASSET',
        ),
        throwsArgumentError,
      );

      final customBank = engine.upsertCustomAccount(
        code: '1025',
        name: 'UnionBank Operating',
        category: 'ASSET',
      );
      final customSaasExp = engine.upsertCustomAccount(
        code: '6050',
        name: 'DevOps Cloud Hosting',
        category: 'EXPENSE',
      );
      expect(customBank.isSystem, isFalse);
      expect(customSaasExp.isSystem, isFalse);
      expect(
        engine.listChartOfAccounts().any((a) => a.code == '6050'),
        isTrue,
      );

      // Post Oct 2026 sale (PHP 50,000 VAT-exempt) and Oct 2026 manual GJ expense (PHP 15,000)
      await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          sourceSystem: 'IES_UI',
          docType: '02',
          direction: 'SALES',
          isPaid: false,
          issueDtm: '2026-10-10T09:00:00',
          buyerName: 'Client Oct',
          buyerTin: '123456789',
          items: const [
            RawLineItemInput(
              itemNm: 'Retainer',
              qty: 1,
              unitPrice: 50000.00,
              taxClassification: 'VAT_EXEMPT',
            ),
          ],
        ),
      );
      engine.postManualJournalEntry(
        taxpayerId: tp.id,
        entryDate: '2026-10-15',
        referenceNo: 'JV-OCT-EXP',
        particulars: 'Cloud hosting paid from UnionBank',
        lines: const [
          ManualJournalLineInput(accountCode: '6050', debit: 15000.00),
          ManualJournalLineInput(accountCode: '1025', credit: 15000.00),
        ],
      );

      // Close 2026-10 -> Net Income = 50,000 - 15,000 = 35,000 transferred to 3020
      final lock = engine.closeFiscalPeriod(
        taxpayerId: tp.id,
        periodYm: '2026-10',
        actor: 'controller',
      );
      expect(lock.isLocked, isTrue);
      expect(lock.periodYm, '2026-10');
      expect(lock.netIncomeTransferred, 35000.00);
      expect(lock.closingEntryId, isNotNull);

      final bsAfterClose = engine.generateBalanceSheet(taxpayerId: tp.id);
      expect(bsAfterClose.isBalanced, isTrue);
      expect(
        bsAfterClose.equityLines.firstWhere((l) => l.accountCode == '3020').amount,
        35000.00,
      );

      // P&L still reports earned figures by excluding CLOSE- entries
      final isAfterClose = engine.generateIncomeStatement(taxpayerId: tp.id);
      expect(isAfterClose.netIncome, 35000.00);

      // Attempt to post invoice, settlement, and manual GJ into locked 2026-10
      final seqBefore = tp.lastEisSequence;
      await expectLater(
        () => engine.ingestAndTransmitInvoice(
          CanonicalIngestInput(
            taxpayerId: tp.id,
            sourceSystem: 'IES_UI',
            docType: '01',
            direction: 'SALES',
            issueDtm: '2026-10-25T09:00:00',
            buyerName: 'Blocked Buyer',
            buyerTin: '123456789',
            items: const [
              RawLineItemInput(
                itemNm: 'Late Invoice',
                qty: 1,
                unitPrice: 1000.00,
                taxClassification: 'VAT_EXEMPT',
              ),
            ],
          ),
        ),
        throwsA(isA<StateError>()),
      );
      // Critical: blocked locked-period attempt must NOT increment sequence counters!
      expect(tp.lastEisSequence, seqBefore);

      final octSale = engine.getInvoices(tp.id).first;
      expect(
        () => engine.recordInvoiceSettlement(
          invoiceId: octSale.id,
          settlementDate: '2026-10-28',
          amountSettledPhp: 1000.00,
        ),
        throwsStateError,
      );
      expect(
        () => engine.postManualJournalEntry(
          taxpayerId: tp.id,
          entryDate: '2026-10-28',
          referenceNo: 'JV-BLOCKED',
          particulars: 'Should fail',
          lines: const [
            ManualJournalLineInput(accountCode: '1010', debit: 100.00),
            ManualJournalLineInput(accountCode: '3010', credit: 100.00),
          ],
        ),
        throwsStateError,
      );

      // Next valid invoice in unlocked 2026-11 gets exact gapless sequence seqBefore + 1
      final novSale = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          sourceSystem: 'IES_UI',
          docType: '01',
          direction: 'SALES',
          issueDtm: '2026-11-02T09:00:00',
          buyerName: 'Client Nov',
          buyerTin: '123456789',
          items: const [
            RawLineItemInput(
              itemNm: 'Nov Item',
              qty: 1,
              unitPrice: 1000.00,
              taxClassification: 'VAT_EXEMPT',
            ),
          ],
        ),
      );
      expect(
        novSale.payload.eisUniqueId.substring(16, 24),
        (seqBefore + 1).toString().padLeft(8, '0'),
      );

      // Admin unlocks 2026-10, posts an extra expense, and re-closes
      final unlocked = engine.unlockFiscalPeriod(
        taxpayerId: tp.id,
        periodYm: '2026-10',
        actor: 'admin',
      );
      expect(unlocked.isLocked, isFalse);

      engine.postManualJournalEntry(
        taxpayerId: tp.id,
        entryDate: '2026-10-30',
        referenceNo: 'JV-OCT-ADJ',
        particulars: 'Late October expense adjustment',
        lines: const [
          ManualJournalLineInput(accountCode: '6050', debit: 5000.00),
          ManualJournalLineInput(accountCode: '1025', credit: 5000.00),
        ],
      );
      final relock = engine.closeFiscalPeriod(
        taxpayerId: tp.id,
        periodYm: '2026-10',
        actor: 'controller',
      );
      expect(relock.isLocked, isTrue);
      expect(relock.netIncomeTransferred, 30000.00);
    });
  });

  group('Task 3B: Form 2306, Annual 1604-E / 1604-F, CAS Annex A-F & Persistence', () {
    test('generates BIR Form 2306 (FWT) and Annual 1604-E / 1604-F (.DAT/.CSV/.HTML)', () async {
      final engine = _makeEngine();
      final tp = engine.getTaxpayers().first;

      // Purchase 1: Royalty FWT (WC260 20%) + Service EWT (WC160 2%)
      final bill1 = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          sourceSystem: 'IES_UI',
          docType: '02',
          direction: 'PURCHASE',
          issueDtm: '2026-06-15T10:00:00',
          buyerName: 'Global Licensor Inc.',
          buyerTin: '987654321',
          items: const [
            RawLineItemInput(
              itemNm: 'Software Royalty',
              qty: 1,
              unitPrice: 10000.00,
              taxClassification: 'VAT_EXEMPT',
              atcCode: 'WC260',
            ),
            RawLineItemInput(
              itemNm: 'Implementation Fee',
              qty: 1,
              unitPrice: 5000.00,
              taxClassification: 'VAT_EXEMPT',
              atcCode: 'WC160',
            ),
          ],
        ),
      );

      // Partial Credit Memo on bill1 reducing Royalty by 2,000 (FWT -400)
      await engine.issueCreditMemo(
        bill1.id,
        issueDtm: '2026-06-20T10:00:00',
        items: const [
          RawLineItemInput(
            itemNm: 'Royalty Rebate',
            qty: 1,
            unitPrice: 2000.00,
            taxClassification: 'VAT_EXEMPT',
            atcCode: 'WC260',
          ),
        ],
      );

      // Form 2306 for Q2 2026 -> only FWT (WC260): net base 8,000, FWT 1,600
      final form2306 = engine.generateForm2306(
        taxpayerId: tp.id,
        period: '2026Q2',
        supplierTin: '987654321',
      );
      expect(form2306.payeeTin, '987654321');
      expect(form2306.lines.length, 1);
      expect(form2306.lines.first.atcCode, 'WC260');
      expect(form2306.totalTaxBase, 8000.00);
      expect(form2306.totalFinalTaxWithheld, 1600.00);
      expect(form2306.htmlContent, contains('2306'));
      expect(form2306.csvContent, contains('WC260'));

      // Annual 1604-E -> only EWT (WC160): base 5,000, EWT 100
      final r1604e = engine.generateAnnual1604Return(
        taxpayerId: tp.id,
        formCode: '1604-E',
        taxYear: 2026,
      );
      expect(r1604e.rows.length, 1);
      expect(r1604e.rows.first.atcCode, 'WC160');
      expect(r1604e.totalIncomePayment, 5000.00);
      expect(r1604e.totalTaxWithheld, 100.00);
      expect(r1604e.datContent, contains('H1604E,009123456,0000,12/31/2026'));
      expect(r1604e.datContent, contains('D3,1604E,1,987654321'));
      expect(r1604e.datContent, contains('C3,1604E,009123456'));

      // Annual 1604-F -> only FWT (WC260): base 8,000, FWT 1,600
      final r1604f = engine.generateAnnual1604Return(
        taxpayerId: tp.id,
        formCode: '1604-F',
        taxYear: 2026,
      );
      expect(r1604f.rows.length, 1);
      expect(r1604f.rows.first.atcCode, 'WC260');
      expect(r1604f.totalIncomePayment, 8000.00);
      expect(r1604f.totalTaxWithheld, 1600.00);
      expect(r1604f.datContent, contains('H1604F,009123456,0000,12/31/2026'));
      expect(r1604f.datContent, contains('D1,1604F,1,987654321'));
      expect(r1604f.datContent, contains('C1,1604F,009123456'));
    });

    test('evaluates 7-check CAS Annex A-F readiness and persists new collections across reloads', () async {
      final store = _InMemoryPersistence();
      final engine1 = EisEngineService(persistence: store);
      final tp = engine1.registerTaxpayer(
        tin: '009123456',
        taxType: 'VAT',
        registeredName: 'Annex Ready Corp.',
        businessName: 'Annex Ready',
        email: 'compliance@example.com',
        eisCertId: 'ANX20260',
        headOfficeAddress: const BirAddress(
          street: '1 Ayala Ave',
          barangay: 'Bel-Air',
          city: 'Makati',
          province: 'Metro Manila',
          zipCode: '1226',
        ),
      );

      // Without permits, CAS Annex E fails
      final beforePermit = engine1.evaluateCasAnnexReadiness(taxpayerId: tp.id);
      expect(beforePermit.maxScore, 7);
      expect(beforePermit.isEafsReady, isFalse);
      expect(
        beforePermit.checks
            .firstWhere((c) => c.code == 'ANNEX_E_ACTIVE_PERMITS')
            .passed,
        isFalse,
      );

      // Register active CAS_AC + PTT permit
      engine1.upsertPermit({
        'taxpayerId': tp.id,
        'permitType': 'CAS_AC',
        'permitNumber': 'AC-044-CAS-2026-0001',
        'status': 'ACTIVE',
        'expiresAt': '2027-12-31T23:59:59Z',
      });

      final inv = await engine1.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          sourceSystem: 'IES_UI',
          docType: '01',
          direction: 'SALES',
          isPaid: false,
          issueDtm: '2026-10-10T10:00:00',
          buyerName: 'Buyer Corp',
          buyerTin: '111222333',
          items: const [
            RawLineItemInput(
              itemNm: 'Product',
              qty: 1,
              unitPrice: 1000.00,
              taxClassification: 'VATABLE',
            ),
          ],
        ),
      );
      engine1.upsertCustomAccount(
        code: '1025',
        name: 'BPI Payroll',
        category: 'ASSET',
      );
      engine1.recordInvoiceSettlement(
        invoiceId: inv.id,
        settlementDate: '2026-10-15',
        amountSettledPhp: 1120.00,
      );
      engine1.closeFiscalPeriod(
        taxpayerId: tp.id,
        periodYm: '2026-10',
      );

      final ready = engine1.evaluateCasAnnexReadiness(taxpayerId: tp.id);
      expect(ready.overallScore, 7);
      expect(ready.isEafsReady, isTrue);
      expect(
        formatEafsFilename(
          tin: tp.tin,
          formCode: '1604E',
          period: '2026',
        ),
        'BIR-1604E-009123456-2026.pdf',
      );

      // Reload into fresh EisEngineService from persisted JSON snapshot
      final engine2 = EisEngineService(persistence: store);
      expect(engine2.listSettlements(taxpayerId: tp.id).length, 1);
      expect(engine2.listChartOfAccounts().any((a) => a.code == '1025'), isTrue);
      expect(engine2.listFiscalPeriodLocks(taxpayerId: tp.id).length, 1);
      expect(
        engine2.listFiscalPeriodLocks(taxpayerId: tp.id).first.isLocked,
        isTrue,
      );
      expect(
        engine2.evaluateCasAnnexReadiness(taxpayerId: tp.id).isEafsReady,
        isTrue,
      );
      expect(defaultBspFxRates['USD'], 58.25);
      expect(
        PeriodCloseCoaService.mergeAccounts([
          const ChartOfAccountItem(
            code: '1010',
            name: 'Ignored Override',
            category: 'ASSET',
            normalBalance: 'DEBIT',
            isSystem: false,
          ),
          const ChartOfAccountItem(
            code: '6055',
            name: 'Custom Travel',
            category: 'EXPENSE',
            normalBalance: 'DEBIT',
            isSystem: false,
          ),
        ]).first.code,
        '1010',
      );
    });
  });
}
