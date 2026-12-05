// Gene - Nov, 20, 2026: Ported pure-Dart BIR EIS v2.01 & CAS engine test suite from eis and added local JSON persistence roundtrip verification.
import 'dart:convert';
import 'dart:io';
// import 'package:eis_v2/core/bir/bir_eis_schema.dart';
// import 'package:eis_v2/core/bir/crypto_jws_aes_service.dart';
// import 'package:eis_v2/core/bir/eis_engine_service.dart';
// import 'package:eis_v2/core/bir/erp_connectors_service.dart';
// import 'package:eis_v2/core/bir/tax_calculator_service.dart';
// Gene - Nov, 20, 2026: Updated package imports from eis_v2 to eis.
import 'package:eis/core/bir/bir_eis_schema.dart';
import 'package:eis/core/bir/crypto_jws_aes_service.dart';
import 'package:eis/core/bir/eis_engine_service.dart';
import 'package:eis/core/bir/erp_connectors_service.dart';
import 'package:eis/core/bir/tax_calculator_service.dart';
import 'package:flutter_test/flutter_test.dart';

EisEngineService _createTestEngine({String? persistPath}) {
  final engine = EisEngineService(persistPath: persistPath);
  engine.registerTaxpayer(
    tin: '009123456',
    taxType: 'VAT',
    registeredName: 'Test Manila Corp.',
    businessName: 'Test Manila',
    email: 'tax@testmanila.ph',
    eisCertId: 'EISC2026',
    headOfficeAddress: const BirAddress(
      street: '123 Ayala Ave',
      barangay: 'Bel-Air',
      city: 'Makati City',
      province: 'Metro Manila',
      zipCode: '1226',
    ),
  );
  return engine;
}

void main() {
  group('Pure-Dart BIR EIS v2.01 & CAS Compliance Engine', () {
    test('generates valid 24-character EisUniqueId and normalizes TIN', () {
      final id1 = buildEisUniqueId(
        DateTime.parse('2026-11-17T10:00:00'),
        'EISC2026',
        1,
      );
      final id2 = buildEisUniqueId(
        DateTime.parse('2026-11-17T10:05:00'),
        'EISC2026',
        2,
      );
      expect(id1, '20261117EISC202600000001');
      expect(id1.length, 24);
      expect(id2, '20261117EISC202600000002');
      expect(normalizeTin9('009-123-456-0000'), '009123456');
    });

    test(
        'computes EOPT RR 7-2024 VATable, SC VAT-Exempt + 20% Discount, Zero-Rated, and CWT ATC math',
        () {
      final b2b = computeBirTaxBreakdown(
        const [
          RawLineItemInput(
            itemNm: 'IT Consultancy',
            qty: 1,
            unitPrice: 100000,
            taxClassification: 'VATABLE',
            atcCode: 'WC160',
          ),
        ],
        'VAT',
      );
      expect(b2b.summary.vatableSales, 100000);
      expect(b2b.summary.vatAmt, 12000);
      expect(b2b.summary.withholdingTaxAmt, 2000);
      expect(b2b.summary.totalAmountDue, 110000);

      final sc = computeBirTaxBreakdown(
        const [
          RawLineItemInput(
            itemNm: 'Essential Medical Device',
            qty: 1,
            unitPrice: 1120,
            priceIncludesVat: true,
          ),
        ],
        'VAT',
        buyerCategory: 'SENIOR_CITIZEN',
      );
      expect(sc.summary.grossSalesAmt, 1000);
      expect(sc.summary.scPwdDiscountAmt, 200);
      expect(sc.summary.vatExemptSales, 800);
      expect(sc.summary.vatAmt, 0);
      expect(sc.summary.totalAmountDue, 800);

      final zr = computeBirTaxBreakdown(
        const [
          RawLineItemInput(
            itemNm: 'Export Software',
            qty: 2,
            unitPrice: 25000,
            taxClassification: 'ZERO_RATED',
          ),
        ],
        'VAT',
      );
      expect(zr.summary.zeroRatedSales, 50000);
      expect(zr.summary.vatAmt, 0);
      expect(zr.summary.totalAmountDue, 50000);
    });

    test(
        'signs JWS (RS256), detects tampering, and completes AES-256-GCM roundtrip via PointyCastle',
        () {
      final bundle = generateTaxpayerCryptoBundle('009123456', 'EISC2026');
      final sample = {
        'EisUniqueId': '20261117EISC202600000001',
        'NetSales': 1000,
      };

      final jws = signBirPayloadJws(sample, bundle.privateKeyJson, bundle.keyId);
      final envelope = encryptJwsWithAes256(jws, bundle.aesKeyHex);
      final decrypted = decryptAes256Envelope(envelope, bundle.aesKeyHex);
      expect(decrypted, jws);

      final verified = verifyBirPayloadJws(decrypted, bundle.publicKeyJson);
      expect(verified.valid, isTrue);
      expect(verified.payload?['NetSales'], 1000);

      final parts = decrypted.split('.');
      parts[1] = base64Url
          .encode(
            utf8.encode(
              jsonEncode({
                'EisUniqueId': '20261117EISC202600000001',
                'NetSales': 999999,
              }),
            ),
          )
          .replaceAll('=', '');
      final tampered = verifyBirPayloadJws(parts.join('.'), bundle.publicKeyJson);
      expect(tampered.valid, isFalse);
    });

    test(
        'simulates BIR EIS ACK-200, SYN004, VAL001, DUP001, and 3-day retry queue outage recovery',
        () async {
      final engine = _createTestEngine();

      final ok = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'IES_UI',
          transClass: 'B2B',
          buyerName: 'Ayala Buyer Corp',
          buyerTin: '008111222',
          items: [
            RawLineItemInput(itemNm: 'Cloud Platform', qty: 1, unitPrice: 10000),
          ],
        ),
      );
      expect(ok.status, 'TRANSMITTED');
      expect(ok.lastReceipt?.ackCode, 'ACK-200');
      expect(ok.payload.eisUniqueId.length, 24);

      // Verify multi-branch issuance under the same TIN generates distinct EisUniqueIds (no DUP001 collision).
      final tpForBranch = engine.getTaxpayerById();
      engine.addBranch(
        tpForBranch.id,
        branchCd: '0001',
        branchName: 'BGC POS Branch',
        address: const BirAddress(
          street: '9th Ave',
          barangay: 'Fort Bonifacio',
          city: 'Taguig City',
          province: 'Metro Manila',
          zipCode: '1634',
        ),
      );
      final branchSale = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          branchCd: '0001',
          sourceSystem: 'IES_UI',
          systemType: 'POS',
          transClass: 'B2C',
          buyerName: 'Branch Walk-in',
          items: [
            RawLineItemInput(itemNm: 'Branch Item', qty: 1, unitPrice: 1200),
          ],
        ),
      );
      expect(branchSale.status, 'TRANSMITTED');
      expect(branchSale.lastReceipt?.ackCode, 'ACK-200');
      expect(branchSale.payload.eisUniqueId, isNot(ok.payload.eisUniqueId));

      final synErr = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'IES_UI',
          transClass: 'B2B',
          buyerName: 'Missing TIN Corp',
          buyerTin: '008111222',
          items: [
            RawLineItemInput(itemNm: 'Consulting', qty: 1, unitPrice: 5000),
          ],
        ),
        forceInvalidPayload: true,
      );
      expect(synErr.status, 'REJECTED');
      expect(synErr.lastReceipt?.ackCode, 'SYN004');

      final tp = engine.getTaxpayerById();
      final badMap = ok.payload.toJson();
      // badMap['EisUniqueId'] = '20261117EISC202600000099';
      // Gene - Dec, 5, 2026: match current issue date prefix so this case isolates VAL001 VAT math check
      badMap['EisUniqueId'] = '${ok.payload.eisUniqueId.substring(0, 16)}00000099';
      (badMap['Summary'] as Map<String, dynamic>)['VATAmt'] = 99999;
      final badJws = signBirPayloadJws(badMap, tp.privateKeyJson, tp.keyId);
      final badEnv = encryptJwsWithAes256(badJws, tp.aesKeyHex);
      final valResp = await engine.gateway.transmitEnvelope(badEnv, tp);
      expect(valResp.ackCode, 'VAL001');

      final dupResp =
          await engine.gateway.transmitEnvelope(ok.aesEnvelope, tp);
      expect(dupResp.ackCode, 'DUP001');

      engine.setGatewayConfig(simulateOutage: true);
      final queued = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'IES_UI',
          transClass: 'B2C',
          buyerName: 'Walk-in Customer',
          items: [
            RawLineItemInput(itemNm: 'POS Retail Item', qty: 2, unitPrice: 500),
          ],
        ),
      );
      expect(queued.status, 'QUEUED_RETRY');
      expect(queued.lastReceipt?.ackCode, 'NET503');

      engine.setGatewayConfig(simulateOutage: false);
      final retryResult = await engine.processRetryQueue();
      expect(retryResult['processed'], 1);
      expect(retryResult['succeeded'], 1);

      final updated =
          engine.getInvoices().where((i) => i.id == queued.id).first;
      expect(updated.status, 'TRANSMITTED');
      expect(updated.lastReceipt?.ackCode, 'ACK-200');
    });

    test(
        'ingests Xero, QuickBooks, Odoo, and CSV into BIR v2.01, balanced CAS books, .DAT exports, and Annex B audit trail',
        () async {
      final engine = _createTestEngine();

      final xeroInv = await engine.ingestFromXero({
        'InvoiceID': 'xero-1',
        'InvoiceNumber': 'X-001',
        'Type': 'ACCREC',
        'Contact': {'Name': 'Xero PH Client', 'TaxNumber': '007111222'},
        'LineItems': [
          {
            'Description': 'SaaS Subscription',
            'Quantity': 1,
            'UnitAmount': 10000,
            'TaxType': 'OUTPUT',
            'AtcCode': 'WC160',
          },
        ],
      });
      expect(xeroInv.status, 'TRANSMITTED');
      expect(validateBirSchemaV201(xeroInv.payload), isEmpty);

      final qboBill = await engine.ingestFromQuickBooks({
        'Id': 'qbo-1',
        'DocNumber': 'Q-BILL-1',
        'TxnType': 'Bill',
        'CustomerRef': {'name': 'QBO PH Vendor', 'tin': '006222333'},
        'Line': [
          {
            'Description': 'Cloud Hosting',
            'SalesItemLineDetail': {
              'Qty': 1,
              'UnitPrice': 5000,
              'TaxCodeRef': {'value': 'VAT12'},
              'AtcCode': 'WC160',
            },
          },
        ],
      });
      expect(qboBill.direction, 'PURCHASE');
      expect(qboBill.status, 'TRANSMITTED');

      final odooInv = await engine.ingestFromOdoo({
        'id': 42,
        'name': 'ODOO/2026/01',
        'move_type': 'out_invoice',
        'partner_id': {'name': 'Odoo Buyer Inc', 'vat': '005444555'},
        'invoice_line_ids': [
          {
            'name': 'ERP Implementation',
            'quantity': 1,
            'price_unit': 20000,
            'tax_ids': ['VAT_12'],
          },
        ],
      });
      expect(odooInv.status, 'TRANSMITTED');

      final csvBatch = await engine.ingestFromCsvBatch(
        [
          'CompInvoiceId,BuyerName,BuyerTin,DocType,TransClass,ItemNm,Qty,UnitPrice,TaxClassification,AtcCode',
          'CSV-001,Batch Client One,004111222,01,B2B,Printer Ink,3,1000,VATABLE,',
        ].join('\n'),
      );
      expect(csvBatch.length, 1);
      expect(csvBatch.first.status, 'TRANSMITTED');

      final cm = await engine.issueCreditMemo(
        odooInv.id,
        reason: 'Service adjustment',
      );
      expect(cm.payload.docType, '03');
      expect(cm.payload.corrYN, 'Y');
      expect(cm.payload.refEisUniqueId, odooInv.payload.eisUniqueId);

      final books = engine.getCasBooks();
      final tb = books['trialBalance'] as Map<String, dynamic>;
      expect(tb['isBalanced'], isTrue);
      expect((tb['totalDebits'] as num) > 0, isTrue);
      expect(tb['totalDebits'], tb['totalCredits']);

      final entries = books['entries'] as List<dynamic>;
      expect(entries.any((e) => (e as Map)['bookType'] == 'SJ'), isTrue);
      expect(entries.any((e) => (e as Map)['bookType'] == 'PJ'), isTrue);
      expect(entries.any((e) => (e as Map)['bookType'] == 'GJ'), isTrue);

      final slspSales = engine.generateSlsp(null, 'SALES', period: '202611');
      expect(slspSales['datContent'].toString(), contains('H,S,'));
      expect(slspSales['datContent'].toString(), contains('D,S,'));

      final sawt =
          engine.generateWithholdingDat(null, 'SAWT', period: '202612');
      expect(sawt['datContent'].toString(), contains('HSAWT,H1702Q'));
      expect(sawt['rowCount'], 1);

      final qap = engine.generateWithholdingDat(null, 'QAP', period: '202612');
      expect(qap['datContent'].toString(), contains('HQAP,H1601EQ'));
      expect(qap['rowCount'], 1);

      final f2307 = engine.generateForm2307ForInvoice(xeroInv.id);
      expect(f2307['totalTaxWithheld'], 200);
      expect(f2307['printableHtml'].toString(), contains('BIR Form No. 2307'));

      final audit = engine.auditTrail.verifyIntegrity();
      expect(audit['valid'], isTrue);
      expect((audit['totalEntries'] as num) >= 8, isTrue);
    });

    test(
        'persists taxpayers, sequence counters, invoices, CAS books, and Annex B audit trail to JSON and reloads cleanly',
        () async {
      // final tempDir = Directory.systemTemp.createTempSync('eis_v2_store_test_');
      // Gene - Nov, 20, 2026: Renamed temp test prefix from eis_v2_store_test_ to eis_store_test_.
      final tempDir = Directory.systemTemp.createTempSync('eis_store_test_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      final storePath = '${tempDir.path}${Platform.pathSeparator}eis_store.json';

      final engine1 = EisEngineService(persistPath: storePath);
      await engine1.seedDefaultDemoDataIfEmpty();
      expect(engine1.getInvoices().length, 5);
      final firstTp = engine1.getTaxpayerById();
      expect(firstTp.lastEisSequence, 5);

      // Reload from disk in a fresh EisEngineService instance.
      final engine2 = EisEngineService(persistPath: storePath);
      await engine2.seedDefaultDemoDataIfEmpty();

      expect(engine2.getTaxpayers().length, 1);
      final reloadedTp = engine2.getTaxpayerById();
      expect(reloadedTp.keyId, firstTp.keyId);
      expect(reloadedTp.lastEisSequence, 5);
      expect(engine2.getInvoices().length, 5);

      // Verify previously transmitted EisUniqueIds remain protected against DUP001 after reload.
      final existingInv = engine2.getInvoices().first;
      final dupReceipt = await engine2.gateway.transmitEnvelope(
        existingInv.aesEnvelope,
        reloadedTp,
      );
      expect(dupReceipt.ackCode, 'DUP001');

      // Verify CAS Trial Balance and Annex B SHA-256 chain integrity survive reload.
      final books = engine2.getCasBooks();
      final tb = books['trialBalance'] as Map<String, dynamic>;
      expect(tb['isBalanced'], isTrue);

      final audit = engine2.auditTrail.verifyIntegrity();
      expect(audit['valid'], isTrue);
      expect(audit['totalEntries'], engine1.auditTrail.getEntries().length);

      // New invoice after reload continues monotonic sequence (#6).
      final nextInv = await engine2.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'IES_UI',
          transClass: 'B2C',
          buyerName: 'Reload Walk-in',
          items: [
            RawLineItemInput(itemNm: 'Reload Item', qty: 1, unitPrice: 1000),
          ],
        ),
      );
      expect(nextInv.status, 'TRANSMITTED');
      expect(nextInv.payload.eisUniqueId, endsWith('00000006'));
    });

    // Gene - Dec, 5, 2026: verify ERR002, future date, DocType, CRJ fix, PURCHASE parties, 5 ERPs, CSV safety, and middleware flows
    test('enforces ERR002 date prefix, future IssueDtm limit, and valid DocType',
        () async {
      final engine = _createTestEngine();
      final tp = engine.getTaxpayerById();
      final ok = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'IES_UI',
          transClass: 'B2C',
          buyerName: 'Baseline Customer',
          items: [
            RawLineItemInput(itemNm: 'License', qty: 1, unitPrice: 1000),
          ],
        ),
      );

      final mismatchMap = ok.payload.toJson();
      mismatchMap['EisUniqueId'] = '20250101EISC202600000091';
      final err002Resp = await engine.gateway.transmitEnvelope(
        encryptJwsWithAes256(
          signBirPayloadJws(mismatchMap, tp.privateKeyJson, tp.keyId),
          tp.aesKeyHex,
        ),
        tp,
      );
      expect(err002Resp.ackCode, 'ERR002');

      final futureDt = DateTime.now().add(const Duration(days: 5));
      final futureMap = ok.payload.toJson();
      futureMap['IssueDtm'] = formatBirDateTime(futureDt);
      futureMap['EisUniqueId'] = buildEisUniqueId(futureDt, tp.eisCertId, 92);
      final futureResp = await engine.gateway.transmitEnvelope(
        encryptJwsWithAes256(
          signBirPayloadJws(futureMap, tp.privateKeyJson, tp.keyId),
          tp.aesKeyHex,
        ),
        tp,
      );
      // expect(futureResp.ackCode, 'SYN004');
      // Gene - Dec, 5, 2026: future IssueDtm validation errors map to VAL001 in gateway
      expect(futureResp.ackCode, 'VAL001');

      final badDocMap = ok.payload.toJson();
      badDocMap['DocType'] = '99';
      badDocMap['EisUniqueId'] =
          '${ok.payload.eisUniqueId.substring(0, 16)}00000093';
      final badDocResp = await engine.gateway.transmitEnvelope(
        encryptJwsWithAes256(
          signBirPayloadJws(badDocMap, tp.privateKeyJson, tp.keyId),
          tp.aesKeyHex,
        ),
        tp,
      );
      expect(badDocResp.ackCode, 'SYN004');
    });

    test(
        'ingests SAP B1, NetSuite, Dynamics 365, Zoho Books, and QNE and supports Debit Memo & CRJ clearing fix',
        () async {
      final engine = _createTestEngine();

      final sap = await engine.ingestFromSapB1({
        'DocEntry': 1001,
        'DocNum': 20261001,
        'ObjType': '13',
        'CardName': 'Bayanihan Retail Corp',
        'FederalTaxID': '008445566',
        'DocumentLines': [
          {
            'ItemCode': 'SAP-01',
            'ItemDescription': 'SAP Service License',
            'Quantity': 1,
            'Price': 10000,
            'TaxCode': 'OVAT',
            'AtcCode': 'WC160',
          },
        ],
      });
      final ns = await engine.ingestFromNetSuite({
        'id': 'NS-2',
        'tranId': 'NS-INV-2',
        'type': 'CustInvc',
        'entity': {'refName': 'Ayala Holdings Corp'},
        'custbody_ph_tin': '007443322',
        'item': {
          'items': [
            {
              'item': {'id': 'NS-1', 'refName': 'SuiteTalk'},
              'description': 'NetSuite Annual Fee',
              'quantity': 1,
              'rate': 15000,
              'taxCode': 'VAT_PH:S-PH',
            },
          ],
        },
      });
      final d365 = await engine.ingestFromDynamics365({
        'id': 'D365-1',
        'number': 'D365-SI-1',
        'documentType': 'salesInvoice',
        'customerName': 'Ortigas Distribution Inc',
        'vatRegistrationNumber': '006112233',
        'salesInvoiceLines': [
          {
            'itemNumber': 'BC-1',
            'description': 'D365 Subscription',
            'quantity': 1,
            'unitPrice': 12000,
            'taxCode': 'VAT12',
          },
        ],
      });
      final zoho = await engine.ingestFromZohoBooks({
        'invoice_id': 'ZB-1',
        'invoice_number': 'ZB-INV-1',
        'customer_name': 'Makati Designs OPC',
        'tax_id': '005998877',
        'line_items': [
          {
            'sku': 'ZB-01',
            'name': 'Design Package',
            'quantity': 1,
            'rate': 8000,
            'tax_name': 'VAT 12%',
          },
        ],
      });
      final qne = await engine.ingestFromQne({
        'Id': 'QNE-1',
        'DocCode': 'QNE-SI-1',
        'DocType': 'SI',
        'DebtorName': 'Cebu Traders Corp',
        'TaxRegNo': '004223344',
        'Details': [
          {
            'StockCode': 'QNE-1',
            'Description': 'Inventory Supply',
            'Qty': 1,
            'UnitPrice': 9000,
            'TaxCode': 'SR',
            'WTaxCode': 'WC158',
          },
        ],
      });

      expect(sap.sourceSystem, 'SAP_B1');
      expect(ns.sourceSystem, 'NETSUITE');
      expect(d365.sourceSystem, 'DYNAMICS365');
      expect(zoho.sourceSystem, 'ZOHO_BOOKS');
      expect(qne.sourceSystem, 'QNE');
      expect(
        [sap, ns, d365, zoho, qne].every((i) => i.status == 'TRANSMITTED'),
        isTrue,
      );

      // Verify CRJ clearing posts 1010 DR / 1110 CR instead of 1010/1010 self-entry
      final paidSale = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'IES_UI',
          systemType: 'POS',
          direction: 'SALES',
          isPaid: true,
          transClass: 'B2B',
          buyerName: 'Cash B2B Buyer',
          buyerTin: '003112233',
          items: [
            RawLineItemInput(itemNm: 'POS Unit', qty: 1, unitPrice: 10000),
          ],
        ),
      );
      final books = engine.getCasBooks();
      final crjEntries = (books['entries'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .where((e) =>
              e['bookType'] == 'CRJ' &&
              e['eisUniqueId'] == paidSale.payload.eisUniqueId)
          .toList();
      expect(crjEntries, hasLength(1));
      final crjLines =
          (crjEntries.single['lines'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(crjLines.any((l) => l['accountCode'] == '1010' && l['debit'] > 0), isTrue);
      expect(crjLines.any((l) => l['accountCode'] == '1110' && l['credit'] > 0), isTrue);
      expect((books['trialBalance'] as Map)['isBalanced'], isTrue);

      // Verify Debit Memo (DocType 04)
      final dm = await engine.issueDebitMemo(sap.id);
      expect(dm.payload.docType, '04');
      expect(dm.payload.correctionCd, '02');
      expect(dm.payload.refEisUniqueId, sap.payload.eisUniqueId);
      expect(dm.status, 'TRANSMITTED');
    });

    test(
        'fixes PURCHASE Seller/Buyer direction, neutralizes CSV formula injection, and runs DLQ, tax mapping, enrichment, recon, and key history',
        () async {
      final engine = _createTestEngine();
      final tp = engine.getTaxpayerById();

      // Custom tax mapping rule override (SAP XTAX -> ZERO_RATED)
      engine.upsertTaxMapping({
        'connector': 'sap_b1',
        'externalTaxCode': 'XTAX',
        'birTaxClassification': 'ZERO_RATED',
        'defaultAtcCode': 'WC158',
        'description': 'Custom SAP PEZA Zero-Rated',
      });

      // Counterparty enrichment fills missing TIN & default ATC
      engine.upsertCounterparty({
        'kind': 'SUPPLIER',
        'registeredName': 'Luzon Cloud Vendor Corp.',
        'tin': '007998811',
        'branchCd': '0002',
        'defaultAtcCode': 'WC160',
      });

      final purchaseBill = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'QNE',
          direction: 'PURCHASE',
          transClass: 'B2B',
          buyerName: 'Luzon Cloud Vendor Corp.',
          items: [
            RawLineItemInput(
              itemNm: 'Vendor Hosting',
              qty: 1,
              unitPrice: 10000,
              taxClassification: 'VATABLE',
            ),
          ],
        ),
      );
      expect(purchaseBill.status, 'TRANSMITTED');
      expect(purchaseBill.payload.seller.tin, '007998811');
      expect(purchaseBill.payload.seller.regNm, 'Luzon Cloud Vendor Corp.');
      expect(purchaseBill.payload.buyer.tin, tp.tin);
      expect(purchaseBill.payload.buyer.regNm, tp.registeredName);
      expect(purchaseBill.payload.summary.withholdingTaxAmt, closeTo(200.0, 0.01));

      // Verify CSV formula neutralization on SALES SLSP CSV export
      await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'IES_UI',
          transClass: 'B2B',
          buyerName: '=SUM(A1:A2)',
          buyerTin: '002334455',
          items: [
            RawLineItemInput(itemNm: 'Formula Test', qty: 1, unitPrice: 1000),
          ],
        ),
      );
      final now = DateTime.now();
      final period = '${now.year}${now.month.toString().padLeft(2, '0')}';
      final slsp = engine.generateSlsp(tp.id, 'SALES', period: period);
      expect(slsp['csvContent'].toString(), contains("'=SUM(A1:A2)"));

      // Verify SAP custom tax mapping override
      final sapZero = await engine.ingestFromSapB1({
        'DocEntry': 500,
        'DocNum': 500,
        'ObjType': '13',
        'CardName': 'PEZA Locator Inc.',
        'FederalTaxID': '005443322',
        'DocumentLines': [
          {
            'ItemDescription': 'Zero-Rated Supply',
            'Quantity': 1,
            'Price': 5000,
            'TaxCode': 'XTAX',
          },
        ],
      });
      expect(sapZero.payload.summary.zeroRatedSales, closeTo(5000.0, 0.01));
      expect(sapZero.payload.summary.vatAmt, 0.0);

      // Verify rejection pushes to DLQ and reprocessDlq recovers it
      final rejected = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'SAP_B1',
          externalRefId: 'SAP-BAD-1',
          compInvoiceId: 'SAP-BAD-1',
          transClass: 'B2B',
          buyerName: 'Unregistered Mystery Buyer',
          items: [
            RawLineItemInput(itemNm: 'Item', qty: 1, unitPrice: 2000),
          ],
        ),
      );
      expect(rejected.status, 'REJECTED');
      final openDlq =
          engine.getDlqEntries().where((d) => d.status == 'OPEN').first;
      final reprocessed = await engine.reprocessDlq(
        openDlq.id,
        {'buyerTin': '008556677'},
        note: 'Supplied TIN',
      );
      expect(reprocessed['status'], 'REPROCESSED');
      expect(
        engine.getDlqEntries().where((d) => d.id == openDlq.id).single.status,
        'REPROCESSED',
      );

      // Verify key rotation history & 3-way reconciliation
      engine.rotateTaxpayerKeys(tp.id);
      final keyHistory = engine.getKeyHistory();
      expect(keyHistory.length, 2);
      expect(keyHistory.first.keyVersion, 2);
      expect(keyHistory.first.status, 'ACTIVE');
      expect(keyHistory.last.status, 'ROTATED');

      final recon = engine.runReconciliation(taxpayerId: tp.id);
      expect(recon.erpCount, engine.getInvoices(tp.id).length);
      expect(recon.birTransmittedCount >= 3, isTrue);
    });
  });
}
