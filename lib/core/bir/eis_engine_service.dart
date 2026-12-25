// Gene - Nov, 20, 2026: Ported from eis pure-Dart BIR EIS/CAS engine (adapted with web-safe EisStorePersistence).
// Gene - Dec, 5, 2026: add middleware state, PURCHASE party fix, 11-connector ingest, DLQ, webhooks, recon, permits, alerts
import 'dart:convert';
// import 'dart:io';
// Gene - Nov, 20, 2026: Replaced direct dart:io File calls with conditional EisStorePersistence so Web and native builds both work cleanly.
import 'dart:math';
import '../../models/middleware_models.dart';
import 'bir_eis_schema.dart';
// Gene - Dec, 25, 2026: wire Form 2550Q/1601-EQ and centavo math into EisEngineService
import 'bir_forms_service.dart';
import 'bir_simulator_gateway_service.dart';
import 'cas_books_service.dart';
import 'centavo_math.dart';
import 'crypto_jws_aes_service.dart';
import 'erp_connectors_service.dart';
import 'persistence/eis_store_persistence.dart';
import 'statutory_reports_service.dart';
import 'tax_calculator_service.dart';

class EisEngineService {
  final List<TaxpayerProfile> _taxpayers = [];
  final List<StoredInvoiceRecord> _invoices = [];
  final List<CasJournalEntry> _journalEntries = [];
  final List<ErpConnectionModel> _erpConnections = [];
  final List<TaxCodeMappingModel> _taxMappings = [];
  final List<CounterpartyModel> _counterparties = [];
  final List<DlqEntryModel> _dlqEntries = [];
  final List<OutboundWebhookDeliveryModel> _outboundWebhooks = [];
  final List<ReconciliationRunModel> _reconciliationRuns = [];
  final List<CompliancePermitModel> _permits = [];
  final List<KeyHistoryEntryModel> _keyHistory = [];
  final List<ComplianceAlertModel> _alerts = [];
  final BirSimulatorGatewayService gateway = BirSimulatorGatewayService();
  final AuditTrailService auditTrail = AuditTrailService();
  final String? persistPath;
  final EisStorePersistence? _persistence;

  // EisEngineService({this.persistPath}) {
  //   if (persistPath != null && File(persistPath!).existsSync()) {
  //     _loadFromDisk();
  //   }
  // }
  // Gene - Nov, 20, 2026: Load initial snapshot through web-safe EisStorePersistence.
  EisEngineService({this.persistPath, EisStorePersistence? persistence})
      : _persistence = persistence ?? createFilePersistence(persistPath) {
    final raw = _persistence?.readSync();
    if (raw != null && raw.trim().isNotEmpty) {
      _loadFromRaw(raw);
    }
  }

  static String _randomId(String prefix) {
    final rng = Random.secure();
    final hex = List.generate(
      4,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join().toUpperCase();
    return '$prefix-$hex';
  }

  void _saveToDisk() {
    // if (persistPath == null) return;
    // final file = File(persistPath!);
    // if (!file.parent.existsSync()) {
    //   file.parent.createSync(recursive: true);
    // }
    // final snapshot = { ... };
    // file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(snapshot));
    if (_persistence == null) return;
    /*
    final snapshot = {
      'taxpayers': _taxpayers.map((t) => t.toJson()).toList(),
      'invoices': _invoices.map((i) => i.toJson()).toList(),
      'journalEntries': _journalEntries.map((j) => j.toJson()).toList(),
      'auditEntries': auditTrail.getEntries().map((a) => a.toJson()).toList(),
    };
    */
    // Gene - Dec, 5, 2026: persist middleware collections alongside core compliance records
    final snapshot = {
      'taxpayers': _taxpayers.map((t) => t.toJson()).toList(),
      'invoices': _invoices.map((i) => i.toJson()).toList(),
      'journalEntries': _journalEntries.map((j) => j.toJson()).toList(),
      'auditEntries': auditTrail.getEntries().map((a) => a.toJson()).toList(),
      'erpConnections': _erpConnections.map((e) => e.toJson()).toList(),
      'taxMappings': _taxMappings.map((e) => e.toJson()).toList(),
      'counterparties': _counterparties.map((e) => e.toJson()).toList(),
      'dlqEntries': _dlqEntries.map((e) => e.toJson()).toList(),
      'outboundWebhooks': _outboundWebhooks.map((e) => e.toJson()).toList(),
      'reconciliationRuns': _reconciliationRuns.map((e) => e.toJson()).toList(),
      'permits': _permits.map((e) => e.toJson()).toList(),
      'keyHistory': _keyHistory.map((e) => e.toJson()).toList(),
      'alerts': _alerts.map((e) => e.toJson()).toList(),
    };
    _persistence.writeSync(const JsonEncoder.withIndent('  ').convert(snapshot));
  }

  // void _loadFromDisk() {
  //   final raw = File(persistPath!).readAsStringSync();
  void _loadFromRaw(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    _taxpayers
      ..clear()
      ..addAll(
        ((map['taxpayers'] as List<dynamic>?) ?? const [])
            .map((e) => TaxpayerProfile.fromJson(e as Map<String, dynamic>)),
      );
    _invoices
      ..clear()
      ..addAll(
        ((map['invoices'] as List<dynamic>?) ?? const [])
            .map((e) => StoredInvoiceRecord.fromJson(e as Map<String, dynamic>)),
      );
    _journalEntries
      ..clear()
      ..addAll(
        ((map['journalEntries'] as List<dynamic>?) ?? const [])
            .map((e) => CasJournalEntry.fromJson(e as Map<String, dynamic>)),
      );
    auditTrail.loadEntries(
      ((map['auditEntries'] as List<dynamic>?) ?? const [])
          .map((e) => AuditTrailEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
    _erpConnections
      ..clear()
      ..addAll(
        ((map['erpConnections'] as List<dynamic>?) ?? const [])
            .map((e) => ErpConnectionModel.fromJson(e as Map<String, dynamic>)),
      );
    _taxMappings
      ..clear()
      ..addAll(
        ((map['taxMappings'] as List<dynamic>?) ?? const [])
            .map((e) => TaxCodeMappingModel.fromJson(e as Map<String, dynamic>)),
      );
    _counterparties
      ..clear()
      ..addAll(
        ((map['counterparties'] as List<dynamic>?) ?? const [])
            .map((e) => CounterpartyModel.fromJson(e as Map<String, dynamic>)),
      );
    _dlqEntries
      ..clear()
      ..addAll(
        ((map['dlqEntries'] as List<dynamic>?) ?? const [])
            .map((e) => DlqEntryModel.fromJson(e as Map<String, dynamic>)),
      );
    _outboundWebhooks
      ..clear()
      ..addAll(
        ((map['outboundWebhooks'] as List<dynamic>?) ?? const []).map(
          (e) => OutboundWebhookDeliveryModel.fromJson(e as Map<String, dynamic>),
        ),
      );
    _reconciliationRuns
      ..clear()
      ..addAll(
        ((map['reconciliationRuns'] as List<dynamic>?) ?? const [])
            .map((e) => ReconciliationRunModel.fromJson(e as Map<String, dynamic>)),
      );
    _permits
      ..clear()
      ..addAll(
        ((map['permits'] as List<dynamic>?) ?? const [])
            .map((e) => CompliancePermitModel.fromJson(e as Map<String, dynamic>)),
      );
    _keyHistory
      ..clear()
      ..addAll(
        ((map['keyHistory'] as List<dynamic>?) ?? const [])
            .map((e) => KeyHistoryEntryModel.fromJson(e as Map<String, dynamic>)),
      );
    _alerts
      ..clear()
      ..addAll(
        ((map['alerts'] as List<dynamic>?) ?? const [])
            .map((e) => ComplianceAlertModel.fromJson(e as Map<String, dynamic>)),
      );
    for (final inv in _invoices) {
      if (inv.status == 'TRANSMITTED') {
        gateway.registerKnownEisId(inv.payload.eisUniqueId);
      }
    }
  }

  List<TaxpayerProfile> getTaxpayers() => List.unmodifiable(_taxpayers);

  TaxpayerProfile getTaxpayerById([String? id]) {
    if (id != null && id.isNotEmpty) {
      final found = _taxpayers.where((t) => t.id == id).firstOrNull;
      if (found != null) return found;
    }
    if (_taxpayers.isEmpty) {
      throw StateError('No Taxpayer TIN registered yet.');
    }
    return _taxpayers.first;
  }

  TaxpayerProfile registerTaxpayer({
    String workspaceId = 'WS-PH-DEFAULT',
    required String tin,
    required String taxType,
    required String registeredName,
    required String businessName,
    required String email,
    String? eisCertId,
    String? pttNumber,
    required BirAddress headOfficeAddress,
  }) {
    final normTin = normalizeTin9(tin);
    final cert = (eisCertId != null && eisCertId.isNotEmpty)
        ? eisCertId.toUpperCase().substring(0, min(8, eisCertId.length))
        : 'EC${normTin.substring(0, 6)}';
    final cryptoBundle = generateTaxpayerCryptoBundle(normTin, cert);

    final profile = TaxpayerProfile(
      id: _randomId('TP'),
      workspaceId: workspaceId,
      tin: normTin,
      taxType: taxType,
      registeredName: registeredName.trim(),
      businessName: businessName.trim(),
      email: email.trim(),
      eisCertId: cert,
      pttNumber: pttNumber ?? 'PTT-2026-${normTin.substring(normTin.length - 4)}',
      publicKeyJson: cryptoBundle.publicKeyJson,
      privateKeyJson: cryptoBundle.privateKeyJson,
      aesKeyHex: cryptoBundle.aesKeyHex,
      keyId: cryptoBundle.keyId,
      branches: [
        TaxpayerBranch(
          branchCd: '0000',
          branchName: 'Head Office',
          address: headOfficeAddress,
          lastSequence: 0,
          invoicePrefix: 'SI-0000',
        ),
      ],
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );

    _taxpayers.add(profile);
    // Gene - Dec, 5, 2026: track initial signing key version in key history
    final nowUtc = DateTime.now().toUtc();
    _keyHistory.insert(
      0,
      KeyHistoryEntryModel(
        id: _randomId('KH'),
        taxpayerId: profile.id,
        keyId: profile.keyId,
        keyVersion: 1,
        certSerial: 'BIR-PKI-${profile.eisCertId}-001',
        certIssuer: 'BIR PKI Mock CA (v2.01)',
        validFrom: nowUtc.toIso8601String(),
        validUntil: nowUtc.add(const Duration(days: 365)).toIso8601String(),
        status: 'ACTIVE',
      ),
    );
    auditTrail.append(
      actor: 'system.admin',
      action: 'REGISTER_TAXPAYER_TIN',
      taxpayerTin: profile.tin,
      entityType: 'TaxpayerProfile',
      entityId: profile.id,
      details:
          'Registered ${profile.registeredName} (TIN ${profile.tin}, Cert ${profile.eisCertId}, RSA-2048 + AES-256 keys provisioned).',
    );
    _saveToDisk();
    return profile;
  }

  TaxpayerBranch addBranch(
    String taxpayerId, {
    required String branchCd,
    required String branchName,
    required BirAddress address,
    String? invoicePrefix,
  }) {
    final tp = getTaxpayerById(taxpayerId);
    final normCd = normalizeBranchCd(branchCd);
    if (tp.branches.any((b) => b.branchCd == normCd)) {
      throw ArgumentError('BranchCd $normCd already exists for TIN ${tp.tin}.');
    }
    final branch = TaxpayerBranch(
      branchCd: normCd,
      branchName: branchName.trim(),
      address: address,
      lastSequence: 0,
      invoicePrefix: invoicePrefix ?? 'SI-$normCd',
    );
    tp.branches.add(branch);
    auditTrail.append(
      actor: 'system.admin',
      action: 'ADD_BRANCH',
      taxpayerTin: tp.tin,
      entityType: 'TaxpayerBranch',
      entityId: normCd,
      details: 'Added Branch $normCd (${branch.branchName}) under TIN ${tp.tin}.',
    );
    _saveToDisk();
    return branch;
  }

  TaxpayerProfile rotateTaxpayerKeys(String taxpayerId) {
    final tp = getTaxpayerById(taxpayerId);
    final bundle = generateTaxpayerCryptoBundle(tp.tin, tp.eisCertId);
    tp.keyId = bundle.keyId;
    tp.publicKeyJson = bundle.publicKeyJson;
    tp.privateKeyJson = bundle.privateKeyJson;
    tp.aesKeyHex = bundle.aesKeyHex;
    // Gene - Dec, 5, 2026: mark prior active keys rotated and record the new version
    final nowUtc = DateTime.now().toUtc();
    var maxVersion = 0;
    for (var i = 0; i < _keyHistory.length; i++) {
      final k = _keyHistory[i];
      if (k.taxpayerId != tp.id) continue;
      if (k.keyVersion > maxVersion) maxVersion = k.keyVersion;
      if (k.status == 'ACTIVE') {
        _keyHistory[i] = KeyHistoryEntryModel(
          id: k.id,
          taxpayerId: k.taxpayerId,
          keyId: k.keyId,
          keyVersion: k.keyVersion,
          certSerial: k.certSerial,
          certIssuer: k.certIssuer,
          validFrom: k.validFrom,
          validUntil: k.validUntil,
          status: 'ROTATED',
          rotatedAt: nowUtc.toIso8601String(),
        );
      }
    }
    final nextVersion = maxVersion + 1;
    _keyHistory.insert(
      0,
      KeyHistoryEntryModel(
        id: _randomId('KH'),
        taxpayerId: tp.id,
        keyId: tp.keyId,
        keyVersion: nextVersion,
        certSerial:
            'BIR-PKI-${tp.eisCertId}-${nextVersion.toString().padLeft(3, '0')}',
        certIssuer: 'BIR PKI Mock CA (v2.01)',
        validFrom: nowUtc.toIso8601String(),
        validUntil: nowUtc.add(const Duration(days: 365)).toIso8601String(),
        status: 'ACTIVE',
      ),
    );
    auditTrail.append(
      actor: 'security.officer',
      action: 'ROTATE_JWS_AES_KEYS',
      taxpayerTin: tp.tin,
      entityType: 'TaxpayerProfile',
      entityId: tp.id,
      details: 'Rotated RSA-2048 JWS keypair (${tp.keyId}) and AES-256 key.',
    );
    _saveToDisk();
    return tp;
  }

  // Gene - Dec, 5, 2026: enrich buyer/vendor TIN, address, and default ATC from counterparty master
  CanonicalIngestInput _enrichInputWithMiddleware(CanonicalIngestInput input) {
    if (_counterparties.isEmpty) return input;
    final cleanTin =
        (input.buyerTin != null && input.buyerTin!.trim().isNotEmpty)
            ? normalizeTin9(input.buyerTin!)
            : null;
    final cleanName = input.buyerName.trim().toLowerCase();

    CounterpartyModel? match;
    if (cleanTin != null) {
      match = _counterparties.where((c) => c.tin == cleanTin).firstOrNull;
    }
    match ??= _counterparties
        .where((c) => c.registeredName.trim().toLowerCase() == cleanName)
        .firstOrNull;
    if (match == null) return input;

    final resolvedTin = (input.buyerTin != null && input.buyerTin!.isNotEmpty)
        ? input.buyerTin
        : match.tin;
    final resolvedBranch =
        (input.buyerBranchCd != null && input.buyerBranchCd!.isNotEmpty)
            ? input.buyerBranchCd
            : match.branchCd;
    final resolvedAddress = input.buyerAddress ??
        (match.address.isNotEmpty ? BirAddress.fromJson(match.address) : null);
    final resolvedCategory =
        (input.buyerCategory == 'REGULAR' && match.buyerCategory.isNotEmpty)
            ? match.buyerCategory
            : input.buyerCategory;
    final defaultAtc = match.defaultAtcCode;
    final enrichedItems = (defaultAtc != null && defaultAtc.isNotEmpty)
        ? input.items
            .map(
              (item) => (item.atcCode != null && item.atcCode!.isNotEmpty)
                  ? item
                  : RawLineItemInput(
                      itemCd: item.itemCd,
                      itemNm: item.itemNm,
                      unit: item.unit,
                      qty: item.qty,
                      unitPrice: item.unitPrice,
                      priceIncludesVat: item.priceIncludesVat,
                      taxClassification: item.taxClassification,
                      discountType: item.discountType,
                      regularDiscountAmt: item.regularDiscountAmt,
                      atcCode: defaultAtc,
                    ),
            )
            .toList()
        : input.items;

    return input.copyWith(
      buyerTin: resolvedTin,
      buyerBranchCd: resolvedBranch,
      buyerCategory: resolvedCategory,
      buyerAddress: resolvedAddress,
      items: enrichedItems,
    );
  }

  Map<String, TaxMappingRule> _taxMappingRulesFor(String connector) {
    final key = connector.toLowerCase();
    final map = <String, TaxMappingRule>{};
    for (final m in _taxMappings) {
      if (!m.isActive || m.connector.toLowerCase() != key) continue;
      map[m.externalTaxCode.trim().toUpperCase()] = TaxMappingRule(
        birTaxClassification: m.birTaxClassification,
        defaultAtcCode: m.defaultAtcCode,
      );
    }
    return map;
  }

  static String _sourceSystemForConnector(String connector) {
    switch (connector.toLowerCase()) {
      case 'sap_b1':
        return 'SAP_B1';
      case 'netsuite':
        return 'NETSUITE';
      case 'dynamics365':
        return 'DYNAMICS365';
      case 'zoho_books':
        return 'ZOHO_BOOKS';
      case 'qne':
        return 'QNE';
      case 'xero':
        return 'XERO';
      case 'quickbooks':
        return 'QUICKBOOKS';
      case 'odoo':
        return 'ODOO';
      case 'csv':
        return 'CSV_BATCH';
      case 'desktop':
        return 'DESKTOP_AGENT';
      case 'generic_pos':
        return 'GENERIC_POS';
      default:
        return connector.toUpperCase();
    }
  }

  Future<StoredInvoiceRecord> ingestAndTransmitInvoice(
    CanonicalIngestInput rawInput, {
    bool forceInvalidPayload = false,
  }) async {
    final input = _enrichInputWithMiddleware(rawInput);
    final tp = getTaxpayerById(input.taxpayerId);
    // Gene - Dec, 23, 2026: skip duplicate externalRefId before advancing sequence counters
    final extRef = input.externalRefId?.trim();
    if (!forceInvalidPayload && extRef != null && extRef.isNotEmpty) {
      final existing = _invoices
          .where(
            (i) =>
                i.taxpayerId == tp.id &&
                i.sourceSystem == input.sourceSystem &&
                i.externalRefId == extRef &&
                i.status != 'REJECTED',
          )
          .firstOrNull;
      if (existing != null) return existing;
    }
    final normBranch = normalizeBranchCd(input.branchCd);
    final branch = tp.branches.where((b) => b.branchCd == normBranch).firstOrNull ??
        tp.branches.first;

    final issueDate =
        (input.issueDtm != null ? DateTime.tryParse(input.issueDtm!) : null) ??
            DateTime.now();

    // branch.lastSequence += 1;
    // final seqNum = branch.lastSequence;
    // final eisUniqueId = buildEisUniqueId(issueDate, tp.eisCertId, seqNum);
    // Gene - Nov, 20, 2026: Use taxpayer-wide monotonic lastEisSequence for EisUniqueId (shared EisCertId) while preserving per-branch sequence for CompInvoiceId.
    branch.lastSequence += 1;
    tp.lastEisSequence += 1;
    final seqNum = branch.lastSequence;
    final eisUniqueId =
        buildEisUniqueId(issueDate, tp.eisCertId, tp.lastEisSequence);
    final compInvoiceId = (input.compInvoiceId != null &&
            input.compInvoiceId!.trim().isNotEmpty)
        ? input.compInvoiceId!.trim()
        : '${branch.invoicePrefix}-${seqNum.toString().padLeft(6, '0')}';

    final computed = computeBirTaxBreakdown(
      input.items,
      tp.taxType,
      buyerCategory: input.buyerCategory,
      otherChargesAmt: input.otherChargesAmt,
    );

    final normCounterpartyTin =
        (input.buyerTin != null && input.buyerTin!.isNotEmpty)
            ? normalizeTin9(input.buyerTin!)
            : null;
    final isPurchase = input.direction == 'PURCHASE';

    /*
    final payload = BirEisPayloadV201(
      systemType: input.systemType,
      eisUniqueId: eisUniqueId,
      compInvoiceId: compInvoiceId,
      issueDtm: formatBirDateTime(issueDate),
      docType: input.docType,
      transClass: input.transClass ?? (normBuyerTin != null ? 'B2B' : 'B2C'),
      corrYN: input.corrYN ??
          ((input.docType == '03' || input.docType == '04') ? 'Y' : 'N'),
      refEisUniqueId: input.refEisUniqueId,
      seller: SellerInfo(
        tin: tp.tin,
        branchCd: branch.branchCd,
        type: tp.taxType,
        regNm: tp.registeredName,
        businessNm: tp.businessName,
        address: branch.address,
        email: tp.email,
      ),
      buyer: BuyerInfo(
        tin: forceInvalidPayload ? null : normBuyerTin,
        branchCd:
            normBuyerTin != null ? normalizeBranchCd(input.buyerBranchCd) : null,
        regNm: input.buyerName.trim(),
        address: input.buyerAddress,
        buyerCategory: input.buyerCategory,
        osacaPwdId: input.osacaPwdId,
      ),
      itemList: computed.itemList,
      summary: computed.summary,
    );
    */
    // Gene - Dec, 5, 2026: flip Seller/Buyer on PURCHASE docs and wire CorrectionCd
    final seller = isPurchase
        ? SellerInfo(
            tin: normCounterpartyTin ?? '000000000',
            branchCd: normCounterpartyTin != null
                ? normalizeBranchCd(input.buyerBranchCd)
                : '0000',
            type: 'VAT',
            regNm: input.buyerName.trim(),
            businessNm: input.buyerName.trim(),
            address: input.buyerAddress ??
                const BirAddress(
                  street: 'External Supplier',
                  barangay: 'N/A',
                  city: 'Makati City',
                  province: 'Metro Manila',
                  zipCode: '1200',
                ),
            email: '',
          )
        : SellerInfo(
            tin: tp.tin,
            branchCd: branch.branchCd,
            type: tp.taxType,
            regNm: tp.registeredName,
            businessNm: tp.businessName,
            address: branch.address,
            email: tp.email,
          );

    final buyer = isPurchase
        ? BuyerInfo(
            tin: forceInvalidPayload ? null : tp.tin,
            branchCd: branch.branchCd,
            regNm: tp.registeredName,
            address: branch.address,
            buyerCategory: input.buyerCategory,
            osacaPwdId: input.osacaPwdId,
          )
        : BuyerInfo(
            tin: forceInvalidPayload ? null : normCounterpartyTin,
            branchCd: normCounterpartyTin != null
                ? normalizeBranchCd(input.buyerBranchCd)
                : null,
            regNm: input.buyerName.trim(),
            address: input.buyerAddress,
            buyerCategory: input.buyerCategory,
            osacaPwdId: input.osacaPwdId,
          );

    final payload = BirEisPayloadV201(
      systemType: input.systemType,
      eisUniqueId: eisUniqueId,
      compInvoiceId: compInvoiceId,
      issueDtm: formatBirDateTime(issueDate),
      docType: input.docType,
      transClass:
          input.transClass ?? (normCounterpartyTin != null ? 'B2B' : 'B2C'),
      corrYN: input.corrYN ??
          ((input.docType == '03' || input.docType == '04') ? 'Y' : 'N'),
      correctionCd: input.correctionCd,
      refEisUniqueId: input.refEisUniqueId,
      seller: seller,
      buyer: buyer,
      itemList: computed.itemList,
      summary: computed.summary,
    );

    final jwsToken =
        signBirPayloadJws(payload.toJson(), tp.privateKeyJson, tp.keyId);
    final aesEnvelope = encryptJwsWithAes256(jwsToken, tp.aesKeyHex);
    final receipt = await gateway.transmitEnvelope(aesEnvelope, tp);
    final deadline = issueDate.add(const Duration(days: 3));

    final status = receipt.accepted
        ? 'TRANSMITTED'
        : receipt.ackCode == 'NET503'
            ? 'QUEUED_RETRY'
            : 'REJECTED';

    final record = StoredInvoiceRecord(
      id: _randomId('INV'),
      taxpayerId: tp.id,
      branchCd: branch.branchCd,
      sourceSystem: input.sourceSystem,
      externalRefId: input.externalRefId,
      direction: input.direction,
      isPaid: input.isPaid,
      payload: payload,
      jwsToken: jwsToken,
      aesEnvelope: aesEnvelope,
      status: status,
      retryCount: status == 'QUEUED_RETRY' ? 1 : 0,
      nextRetryAt: status == 'QUEUED_RETRY'
          ? DateTime.now()
              .add(const Duration(minutes: 5))
              .toUtc()
              .toIso8601String()
          : null,
      threeDayDeadlineAt: deadline.toUtc().toIso8601String(),
      lastReceipt: receipt,
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );

    _invoices.insert(0, record);

    if (status != 'REJECTED') {
      final newEntries = createJournalEntriesForInvoice(record);
      _journalEntries.insertAll(0, newEntries);
    }

    // Gene - Dec, 5, 2026: update ERP stats, push rejected docs to DLQ/alerts, and queue outbound webhooks
    final nowIso = DateTime.now().toUtc().toIso8601String();
    ErpConnectionModel? matchedConn;
    for (var i = 0; i < _erpConnections.length; i++) {
      final conn = _erpConnections[i];
      if (_sourceSystemForConnector(conn.connector) == input.sourceSystem) {
        matchedConn = ErpConnectionModel(
          id: conn.id,
          workspaceId: conn.workspaceId,
          taxpayerId: conn.taxpayerId,
          connector: conn.connector,
          tier: conn.tier,
          displayName: conn.displayName,
          authMode: conn.authMode,
          status: conn.status,
          config: conn.config,
          outboundWebhookUrl: conn.outboundWebhookUrl,
          autoTransmit: conn.autoTransmit,
          requireHmac: conn.requireHmac,
          lastSyncedAt: nowIso,
          syncedCount: conn.syncedCount + (status == 'REJECTED' ? 0 : 1),
          failedCount: conn.failedCount + (status == 'REJECTED' ? 1 : 0),
        );
        _erpConnections[i] = matchedConn;
        break;
      }
    }

    if (status == 'REJECTED') {
      _dlqEntries.insert(
        0,
        DlqEntryModel(
          id: _randomId('DLQ'),
          workspaceId: tp.workspaceId,
          taxpayerId: tp.id,
          invoiceId: record.id,
          sourceSystem: input.sourceSystem,
          externalRefId: input.externalRefId ?? compInvoiceId,
          errorCode: receipt.ackCode,
          errorMessages: receipt.errors,
          rawSourcePayload: const {},
          canonicalPayload: input.toJson(),
          status: 'OPEN',
          createdAt: nowIso,
        ),
      );
      _alerts.insert(
        0,
        ComplianceAlertModel(
          id: _randomId('ALT'),
          taxpayerId: tp.id,
          severity: 'WARNING',
          alertType: 'DLQ_OPEN',
          entityId: payload.eisUniqueId,
          message:
              'Rejected ${payload.compInvoiceId} (${receipt.ackCode}) queued in Dead-Letter Queue.',
          isResolved: false,
          createdAt: nowIso,
        ),
      );
    }

    if (matchedConn != null &&
        (matchedConn.outboundWebhookUrl?.trim().isNotEmpty ?? false)) {
      _outboundWebhooks.insert(
        0,
        OutboundWebhookDeliveryModel(
          id: _randomId('WH'),
          connectionId: matchedConn.id,
          invoiceId: record.id,
          eventType: status == 'TRANSMITTED'
              ? 'invoice.transmitted'
              : status == 'QUEUED_RETRY'
                  ? 'invoice.queued_retry'
                  : 'invoice.rejected',
          targetUrl: matchedConn.outboundWebhookUrl!,
          status: 'PENDING',
          attemptCount: 0,
          createdAt: nowIso,
        ),
      );
    }

    auditTrail.append(
      actor: 'connector.${input.sourceSystem.toLowerCase()}',
      action: 'EIS_INGEST_$status',
      taxpayerTin: tp.tin,
      entityType: 'Invoice',
      entityId: payload.eisUniqueId,
      details:
          '$compInvoiceId | ${receipt.ackCode} | NetSales PHP ${computed.summary.netSales.toStringAsFixed(2)} | VAT PHP ${computed.summary.vatAmt.toStringAsFixed(2)} | CWT PHP ${computed.summary.withholdingTaxAmt.toStringAsFixed(2)}',
    );

    _saveToDisk();
    return record;
  }

  Future<Map<String, int>> processRetryQueue() async {
    final queued =
        _invoices.where((i) => i.status == 'QUEUED_RETRY').toList();
    var succeeded = 0;
    var stillQueued = 0;

    for (final inv in queued) {
      final tp = getTaxpayerById(inv.taxpayerId);
      final receipt = await gateway.transmitEnvelope(inv.aesEnvelope, tp);
      inv.lastReceipt = receipt;
      inv.retryCount += 1;

      if (receipt.accepted) {
        inv.status = 'TRANSMITTED';
        inv.nextRetryAt = null;
        succeeded += 1;
        auditTrail.append(
          actor: 'worker.retry_queue',
          action: 'EIS_RETRY_TRANSMITTED',
          taxpayerTin: tp.tin,
          entityType: 'Invoice',
          entityId: inv.payload.eisUniqueId,
          details:
              'Recovered via 3-day SLA queue on attempt #${inv.retryCount}: ${receipt.birAckId}',
        );
      } else if (receipt.ackCode == 'NET503') {
        inv.nextRetryAt = DateTime.now()
            .add(const Duration(minutes: 10))
            .toUtc()
            .toIso8601String();
        stillQueued += 1;
      } else {
        inv.status = 'REJECTED';
        inv.nextRetryAt = null;
        // Gene - Dec, 23, 2026: mirror retry rejection into DLQ, alert, and Annex B audit trail
        // Gene - Dec, 25, 2026: post balanced GJ reversal for queued CAS entries and store CanonicalIngestInput in DLQ
        final reversals = createReversalJournalEntriesForRejectedInvoice(
          inv,
          ackCode: receipt.ackCode,
        );
        _journalEntries.insertAll(0, reversals);

        final nowIso = DateTime.now().toUtc().toIso8601String();
        /*
        _dlqEntries.insert(
          0,
          DlqEntryModel(
            id: _randomId('DLQ'),
            workspaceId: tp.workspaceId,
            taxpayerId: tp.id,
            invoiceId: inv.id,
            sourceSystem: inv.sourceSystem,
            externalRefId: inv.externalRefId ?? inv.payload.compInvoiceId,
            errorCode: receipt.ackCode,
            errorMessages: receipt.errors,
            rawSourcePayload: inv.payload.toJson(),
            canonicalPayload: inv.payload.toJson(),
            status: 'OPEN',
            createdAt: nowIso,
          ),
        );
        */
        _dlqEntries.insert(
          0,
          DlqEntryModel(
            id: _randomId('DLQ'),
            workspaceId: tp.workspaceId,
            taxpayerId: tp.id,
            invoiceId: inv.id,
            sourceSystem: inv.sourceSystem,
            externalRefId: inv.externalRefId ?? inv.payload.compInvoiceId,
            errorCode: receipt.ackCode,
            errorMessages: receipt.errors,
            rawSourcePayload: inv.payload.toJson(),
            canonicalPayload: birPayloadToCanonicalInput(inv).toJson(),
            status: 'OPEN',
            createdAt: nowIso,
          ),
        );
        _alerts.insert(
          0,
          ComplianceAlertModel(
            id: _randomId('ALT'),
            taxpayerId: tp.id,
            severity: 'WARNING',
            alertType: 'DLQ_OPEN',
            entityId: inv.payload.eisUniqueId,
            message:
                '${inv.payload.compInvoiceId} rejected on retry #${inv.retryCount} (${receipt.ackCode}); queued in Dead-Letter Queue.',
            isResolved: false,
            createdAt: nowIso,
          ),
        );
        auditTrail.append(
          actor: 'worker.retry_queue',
          action: 'EIS_RETRY_REJECTED',
          taxpayerTin: tp.tin,
          entityType: 'Invoice',
          entityId: inv.payload.eisUniqueId,
          details: 'Rejected on retry attempt #${inv.retryCount}: ${receipt.ackCode}',
        );
      }
    }

    _saveToDisk();
    return {
      'processed': queued.length,
      'succeeded': succeeded,
      'stillQueued': stillQueued,
    };
  }

  /*
  Future<StoredInvoiceRecord> issueCreditMemo(
    String invoiceId, {
    String reason = 'Sales Return / Price Adjustment',
  }) async {
    final orig = _invoices.where((i) => i.id == invoiceId).firstOrNull;
    if (orig == null) {
      throw ArgumentError('Invoice $invoiceId not found.');
    }
    // Gene - Dec, 23, 2026: block issuing Credit/Debit Memos on rejected invoices or other memos
    if (orig.status == 'REJECTED') {
      throw ArgumentError(
        'Cannot issue Credit/Debit Memo against a rejected invoice.',
      );
    }
    if (orig.payload.docType == '03' || orig.payload.docType == '04') {
      throw ArgumentError(
        'Cannot issue adjustment memo against another adjustment memo.',
      );
    }
    final p = orig.payload;
    return ingestAndTransmitInvoice(
      CanonicalIngestInput(
        taxpayerId: orig.taxpayerId,
        branchCd: orig.branchCd,
        sourceSystem: 'IES_UI',
        systemType: p.systemType,
        docType: '03',
        transClass: p.transClass,
        direction: orig.direction,
        isPaid: orig.isPaid,
        corrYN: 'Y',
        refEisUniqueId: p.eisUniqueId,
        buyerName: p.buyer.regNm,
        buyerTin: p.buyer.tin,
        buyerBranchCd: p.buyer.branchCd,
        buyerCategory: p.buyer.buyerCategory,
        buyerAddress: p.buyer.address,
        items: p.itemList
            .map(
              (i) => RawLineItemInput(
                itemCd: i.itemCd,
                itemNm: '${i.itemNm} ($reason)',
                unit: i.unit,
                qty: i.qty,
                unitPrice: i.unitCost,
                taxClassification: i.taxClassification,
                regularDiscountAmt: i.discountAmt,
                atcCode: i.atcCode,
              ),
            )
            .toList(),
      ),
    );
  }

  Future<StoredInvoiceRecord> ingestFromXero(
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) =>
      ingestAndTransmitInvoice(mapXeroToCanonical(payload, taxpayerId: taxpayerId));

  Future<StoredInvoiceRecord> ingestFromQuickBooks(
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) =>
      ingestAndTransmitInvoice(
        mapQuickBooksToCanonical(payload, taxpayerId: taxpayerId),
      );

  Future<StoredInvoiceRecord> ingestFromOdoo(
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) =>
      ingestAndTransmitInvoice(mapOdooToCanonical(payload, taxpayerId: taxpayerId));
  */
  // Gene - Dec, 5, 2026: support PURCHASE counterparty lookup, Debit Memo (04), and all 11 ERP connectors
  /*
  Future<StoredInvoiceRecord> _issueAdjustmentMemo(
    String invoiceId, {
    required String docType,
    required String correctionCd,
    required String reason,
  }) async {
    final orig = _invoices.where((i) => i.id == invoiceId).firstOrNull;
    if (orig == null) {
      throw ArgumentError('Invoice $invoiceId not found.');
    }
    if (orig.status == 'REJECTED') {
      throw ArgumentError(
        'Cannot issue Credit/Debit Memo against a rejected invoice.',
      );
    }
    if (orig.payload.docType == '03' || orig.payload.docType == '04') {
      throw ArgumentError(
        'Cannot issue adjustment memo against another adjustment memo.',
      );
    }
    final p = orig.payload;
    final isPurchase = orig.direction == 'PURCHASE';
    return ingestAndTransmitInvoice(
      CanonicalIngestInput(
        taxpayerId: orig.taxpayerId,
        branchCd: orig.branchCd,
        sourceSystem: 'IES_UI',
        systemType: p.systemType,
        docType: docType,
        transClass: p.transClass,
        direction: orig.direction,
        isPaid: orig.isPaid,
        corrYN: 'Y',
        correctionCd: correctionCd,
        refEisUniqueId: p.eisUniqueId,
        buyerName: isPurchase ? p.seller.regNm : p.buyer.regNm,
        buyerTin: isPurchase ? p.seller.tin : p.buyer.tin,
        buyerBranchCd: isPurchase ? p.seller.branchCd : p.buyer.branchCd,
        buyerCategory: p.buyer.buyerCategory,
        buyerAddress: isPurchase ? p.seller.address : p.buyer.address,
        items: p.itemList
            .map(
              (i) => RawLineItemInput(
                itemCd: i.itemCd,
                itemNm: '${i.itemNm} ($reason)',
                unit: i.unit,
                qty: i.qty,
                unitPrice: i.unitCost,
                taxClassification: i.taxClassification,
                regularDiscountAmt: i.discountAmt,
                atcCode: i.atcCode,
              ),
            )
            .toList(),
      ),
    );
  }

  Future<StoredInvoiceRecord> issueCreditMemo(
    String invoiceId, {
    String reason = 'Sales Return / Price Adjustment',
  }) =>
      _issueAdjustmentMemo(
        invoiceId,
        docType: '03',
        correctionCd: '01',
        reason: reason,
      );

  Future<StoredInvoiceRecord> issueDebitMemo(
    String invoiceId, {
    String reason = 'Additional Billing / Price Increase',
  }) =>
      _issueAdjustmentMemo(
        invoiceId,
        docType: '04',
        correctionCd: '02',
        reason: reason,
      );
  */
  // Gene - Dec, 25, 2026: support partial line-item Credit/Debit Memos and block over-crediting past original net sales
  Future<StoredInvoiceRecord> _issueAdjustmentMemo(
    String invoiceId, {
    required String docType,
    required String correctionCd,
    required String reason,
    List<RawLineItemInput>? items,
  }) async {
    final orig = _invoices.where((i) => i.id == invoiceId).firstOrNull;
    if (orig == null) {
      throw ArgumentError('Invoice $invoiceId not found.');
    }
    if (orig.status == 'REJECTED') {
      throw ArgumentError(
        'Cannot issue Credit/Debit Memo against a rejected invoice.',
      );
    }
    if (orig.payload.docType == '03' || orig.payload.docType == '04') {
      throw ArgumentError(
        'Cannot issue adjustment memo against another adjustment memo.',
      );
    }
    final p = orig.payload;
    final isPurchase = orig.direction == 'PURCHASE';
    final effectiveItems = (items != null && items.isNotEmpty)
        ? items
        : p.itemList
            .map(
              (i) => RawLineItemInput(
                itemCd: i.itemCd,
                itemNm: '${i.itemNm} ($reason)',
                unit: i.unit,
                qty: i.qty,
                unitPrice: i.unitCost,
                taxClassification: i.taxClassification,
                regularDiscountAmt: i.discountAmt,
                atcCode: i.atcCode,
              ),
            )
            .toList();

    if (docType == '03') {
      final tp = getTaxpayerById(orig.taxpayerId);
      final preview = computeBirTaxBreakdown(
        effectiveItems,
        tp.taxType,
        buyerCategory: isPurchase ? 'REGULAR' : p.buyer.buyerCategory,
      );
      final alreadyCreditedCents = _invoices
          .where(
            (i) =>
                i.status != 'REJECTED' &&
                i.payload.docType == '03' &&
                i.payload.refEisUniqueId == p.eisUniqueId,
          )
          .fold<int>(
            0,
            (acc, i) => acc + toCentavos(i.payload.summary.netSales),
          );
      final origNetCents = toCentavos(p.summary.netSales);
      final newNetCents = toCentavos(preview.summary.netSales);
      if (alreadyCreditedCents + newNetCents > origNetCents + 1) {
        final remaining = fromCentavos(
          (origNetCents - alreadyCreditedCents).clamp(0, origNetCents),
        );
        throw ArgumentError(
          'Credit Memo net sales (PHP ${preview.summary.netSales.toStringAsFixed(2)}) exceeds remaining uncredited balance (PHP ${remaining.toStringAsFixed(2)}).',
        );
      }
    }

    return ingestAndTransmitInvoice(
      CanonicalIngestInput(
        taxpayerId: orig.taxpayerId,
        branchCd: orig.branchCd,
        sourceSystem: 'IES_UI',
        systemType: p.systemType,
        docType: docType,
        transClass: p.transClass,
        direction: orig.direction,
        isPaid: orig.isPaid,
        corrYN: 'Y',
        correctionCd: correctionCd,
        refEisUniqueId: p.eisUniqueId,
        buyerName: isPurchase ? p.seller.regNm : p.buyer.regNm,
        buyerTin: isPurchase ? p.seller.tin : p.buyer.tin,
        buyerBranchCd: isPurchase ? p.seller.branchCd : p.buyer.branchCd,
        buyerCategory: isPurchase ? 'REGULAR' : p.buyer.buyerCategory,
        osacaPwdId: isPurchase ? null : p.buyer.osacaPwdId,
        buyerAddress: isPurchase ? p.seller.address : p.buyer.address,
        items: effectiveItems,
      ),
    );
  }

  Future<StoredInvoiceRecord> issueCreditMemo(
    String invoiceId, {
    String reason = 'Sales Return / Price Adjustment',
    String correctionCd = '01',
    List<RawLineItemInput>? items,
  }) =>
      _issueAdjustmentMemo(
        invoiceId,
        docType: '03',
        correctionCd: correctionCd,
        reason: reason,
        items: items,
      );

  Future<StoredInvoiceRecord> issueDebitMemo(
    String invoiceId, {
    String reason = 'Additional Billing / Price Increase',
    String correctionCd = '02',
    List<RawLineItemInput>? items,
  }) =>
      _issueAdjustmentMemo(
        invoiceId,
        docType: '04',
        correctionCd: correctionCd,
        reason: reason,
        items: items,
      );

  // Gene - Dec, 25, 2026: query BIR transmission status and linked adjustment memos for an invoice
  Map<String, dynamic> queryInvoiceStatus(String invoiceId) {
    final inv = _invoices.where((i) => i.id == invoiceId).firstOrNull;
    if (inv == null) {
      throw ArgumentError('Invoice $invoiceId not found.');
    }
    final linkedMemos = _invoices
        .where(
          (i) =>
              i.payload.refEisUniqueId == inv.payload.eisUniqueId &&
              (i.payload.docType == '03' || i.payload.docType == '04'),
        )
        .toList();
    final creditedCents = linkedMemos
        .where((m) => m.status != 'REJECTED' && m.payload.docType == '03')
        .fold<int>(0, (acc, m) => acc + toCentavos(m.payload.summary.netSales));
    final remainingCents = (toCentavos(inv.payload.summary.netSales) - creditedCents)
        .clamp(0, toCentavos(inv.payload.summary.netSales));
    return {
      'invoiceId': inv.id,
      'eisUniqueId': inv.payload.eisUniqueId,
      'status': inv.status,
      'gatewayTier': gateway.config.mode,
      'ackCode': inv.lastReceipt?.ackCode ?? inv.status,
      'birAckId': inv.lastReceipt?.birAckId,
      'retryCount': inv.retryCount,
      'threeDayDeadlineAt': inv.threeDayDeadlineAt,
      'remainingCreditableNetSales': fromCentavos(remainingCents),
      'linkedMemoCount': linkedMemos.length,
      'checkedAt': DateTime.now().toUtc().toIso8601String(),
    };
  }

  Future<StoredInvoiceRecord> syncConnector(
    String connector,
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) =>
      ingestAndTransmitInvoice(
        mapConnectorPayloadToCanonical(
          connector,
          payload,
          taxpayerId: taxpayerId,
          taxMappings: _taxMappingRulesFor(connector),
        ),
      );

  Future<StoredInvoiceRecord> ingestFromSapB1(
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) =>
      syncConnector('sap_b1', payload, taxpayerId: taxpayerId);

  Future<StoredInvoiceRecord> ingestFromNetSuite(
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) =>
      syncConnector('netsuite', payload, taxpayerId: taxpayerId);

  Future<StoredInvoiceRecord> ingestFromDynamics365(
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) =>
      syncConnector('dynamics365', payload, taxpayerId: taxpayerId);

  Future<StoredInvoiceRecord> ingestFromZohoBooks(
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) =>
      syncConnector('zoho_books', payload, taxpayerId: taxpayerId);

  Future<StoredInvoiceRecord> ingestFromQne(
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) =>
      syncConnector('qne', payload, taxpayerId: taxpayerId);

  Future<StoredInvoiceRecord> ingestFromXero(
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) =>
      syncConnector('xero', payload, taxpayerId: taxpayerId);

  Future<StoredInvoiceRecord> ingestFromQuickBooks(
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) =>
      syncConnector('quickbooks', payload, taxpayerId: taxpayerId);

  Future<StoredInvoiceRecord> ingestFromOdoo(
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) =>
      syncConnector('odoo', payload, taxpayerId: taxpayerId);

  Future<List<StoredInvoiceRecord>> ingestFromCsvBatch(
    String csvText, {
    String? taxpayerId,
  }) async {
    final items = parseCsvBatchToCanonical(csvText, taxpayerId: taxpayerId);
    final results = <StoredInvoiceRecord>[];
    for (final item in items) {
      results.add(await ingestAndTransmitInvoice(item));
    }
    return results;
  }

  List<StoredInvoiceRecord> getInvoices([String? taxpayerId]) {
    if (taxpayerId == null || taxpayerId.isEmpty) {
      return List.unmodifiable(_invoices);
    }
    return _invoices.where((i) => i.taxpayerId == taxpayerId).toList();
  }

  Map<String, dynamic> getCasBooks({
    String? taxpayerId,
    String bookType = 'ALL',
  }) {
    var entries = _journalEntries.toList();
    if (taxpayerId != null && taxpayerId.isNotEmpty) {
      entries = entries.where((e) => e.taxpayerId == taxpayerId).toList();
    }
    if (bookType != 'ALL' && bookType != 'GL') {
      entries = entries.where((e) => e.bookType == bookType).toList();
    }
    final tb = computeTrialBalance(
      (taxpayerId != null && taxpayerId.isNotEmpty)
          ? _journalEntries.where((e) => e.taxpayerId == taxpayerId).toList()
          : _journalEntries,
    );

    return {
      'chartOfAccounts': pfrsChartOfAccounts.map((a) => a.toJson()).toList(),
      'entries': entries.map((e) => e.toJson()).toList(),
      'trialBalance': {
        'rows': tb.rows.map((r) => r.toJson()).toList(),
        'totalDebits': tb.totalDebits,
        'totalCredits': tb.totalCredits,
        'isBalanced': tb.isBalanced,
      },
    };
  }

  Map<String, dynamic> getDashboardSummary([String? taxpayerId]) {
    final invs = getInvoices(taxpayerId);
    final transmitted = invs.where((i) => i.status == 'TRANSMITTED').length;
    final queuedRetry = invs.where((i) => i.status == 'QUEUED_RETRY').length;
    final rejected = invs.where((i) => i.status == 'REJECTED').length;

    // final salesInvs =
    //     invs.where((i) => i.direction == 'SALES' && i.payload.docType != '03');
    // final totalSales = round2(
    //   salesInvs.fold(0.0, (s, i) => s + i.payload.summary.netSales),
    // );
    // final totalOutputVat = round2(
    //   salesInvs.fold(0.0, (s, i) => s + i.payload.summary.vatAmt),
    // );
    // final totalCwt = round2(
    //   invs.fold(0.0, (s, i) => s + i.payload.summary.withholdingTaxAmt),
    // );
    // Gene - Dec, 23, 2026: exclude REJECTED docs and net Credit Memos in dashboard totals
    final validInvs = invs.where((i) => i.status != 'REJECTED');
    final salesInvs = validInvs.where((i) => i.direction == 'SALES');
    double signFor(StoredInvoiceRecord i) => i.payload.docType == '03' ? -1.0 : 1.0;
    final totalSales = round2(
      salesInvs.fold(0.0, (s, i) => s + signFor(i) * i.payload.summary.netSales),
    );
    final totalOutputVat = round2(
      salesInvs.fold(0.0, (s, i) => s + signFor(i) * i.payload.summary.vatAmt),
    );
    final totalCwt = round2(
      validInvs.fold(
        0.0,
        (s, i) => s + signFor(i) * i.payload.summary.withholdingTaxAmt,
      ),
    );

    final bySource = <String, int>{};
    for (final inv in invs) {
      bySource[inv.sourceSystem] = (bySource[inv.sourceSystem] ?? 0) + 1;
    }

    // Gene - Dec, 5, 2026: include middleware health counts in local dashboard summary
    final slaAtRisk = invs.where((i) {
      if (i.status != 'QUEUED_RETRY') return false;
      final dl = DateTime.tryParse(i.threeDayDeadlineAt);
      if (dl == null) return false;
      return dl.difference(DateTime.now().toUtc()).inHours <= 24;
    }).length;
    final dlqOpen = _dlqEntries.where((d) => d.status == 'OPEN').length;
    final activeConns = _erpConnections
        .where((c) => c.status == 'ACTIVE' || c.status == 'CONNECTED')
        .length;
    final openAlerts = _alerts.where((a) => !a.isResolved).length;
    final lastRecon =
        _reconciliationRuns.isNotEmpty ? _reconciliationRuns.first : null;

    return {
      'gatewayConfig': gateway.config.toJson(),
      'taxpayerCount': _taxpayers.length,
      'invoiceCounts': {
        'total': invs.length,
        'transmitted': transmitted,
        'queuedRetry': queuedRetry,
        'rejected': rejected,
      },
      'financialsPhp': {
        'totalSales': totalSales,
        'totalOutputVat': totalOutputVat,
        'totalCwt': totalCwt,
      },
      'bySource': bySource,
      'auditChain': auditTrail.verifyIntegrity(),
      'atcCatalog': birAtcCatalog.values.map((a) => a.toJson()).toList(),
      'middlewareStats': {
        'dlqOpenCount': dlqOpen,
        'activeConnectionsCount': activeConns,
        'slaAtRiskCount': slaAtRisk,
        'openAlertsCount': openAlerts,
        'lastReconStatus': lastRecon?.status ?? 'NONE',
        'lastReconVariance': lastRecon?.varianceAmt ?? 0.0,
      },
    };
  }

  // Gene - Dec, 5, 2026: middleware CRUD, DLQ recovery, outbound webhook, recon, permits, and alerts
  List<ErpConnectionModel> getErpConnections() =>
      List.unmodifiable(_erpConnections);

  ErpConnectionModel upsertErpConnection(Map<String, dynamic> body) {
    final connector =
        (body['connector']?.toString() ?? 'generic_pos').toLowerCase();
    final id = (body['id']?.toString().trim().isNotEmpty ?? false)
        ? body['id'].toString().trim()
        : _randomId('CON');
    final idx = _erpConnections.indexWhere((c) => c.id == id);
    final prev = idx >= 0 ? _erpConnections[idx] : null;
    final tier = body['tier']?.toString() ??
        (['sap_b1', 'netsuite', 'dynamics365'].contains(connector)
            ? 'ENTERPRISE'
            : 'SME');
    // Gene - Dec, 23, 2026: normalize authMode and status to canonical DB enum values
    final rawAuthMode =
        (body['authMode']?.toString() ?? prev?.authMode ?? 'api_key')
            .toLowerCase();
    final normAuthMode = rawAuthMode == 'hmac_sha256'
        ? 'hmac_webhook'
        : rawAuthMode == 'webhook_key'
            ? 'api_key'
            : rawAuthMode;
    final rawStatus =
        (body['status']?.toString() ?? prev?.status ?? 'ACTIVE').toUpperCase();
    final normStatus = rawStatus == 'CONNECTED' ? 'ACTIVE' : rawStatus;
    final saved = ErpConnectionModel(
      id: id,
      workspaceId: _taxpayers.firstOrNull?.workspaceId ?? 'WS-PH-DEFAULT',
      taxpayerId: body['taxpayerId']?.toString() ??
          prev?.taxpayerId ??
          _taxpayers.firstOrNull?.id,
      connector: connector,
      tier: tier,
      displayName: body['displayName']?.toString().trim().isNotEmpty == true
          ? body['displayName'].toString().trim()
          : (prev?.displayName ?? connector.toUpperCase()),
      authMode: normAuthMode,
      status: normStatus,
      config: body['config'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(body['config'] as Map)
          : (prev?.config ?? const {}),
      outboundWebhookUrl: body.containsKey('outboundWebhookUrl')
          ? (body['outboundWebhookUrl']?.toString().trim().isEmpty == true
              ? null
              : body['outboundWebhookUrl']?.toString().trim())
          : prev?.outboundWebhookUrl,
      autoTransmit:
          body.containsKey('autoTransmit') ? body['autoTransmit'] != false : (prev?.autoTransmit ?? true),
      requireHmac:
          body.containsKey('requireHmac') ? body['requireHmac'] == true : (prev?.requireHmac ?? false),
      lastSyncedAt: prev?.lastSyncedAt,
      syncedCount: prev?.syncedCount ?? 0,
      failedCount: prev?.failedCount ?? 0,
    );
    if (idx >= 0) {
      _erpConnections[idx] = saved;
    } else {
      _erpConnections.add(saved);
    }
    _saveToDisk();
    return saved;
  }

  List<TaxCodeMappingModel> getTaxMappings() => List.unmodifiable(_taxMappings);

  TaxCodeMappingModel upsertTaxMapping(Map<String, dynamic> body) {
    final connector = (body['connector']?.toString() ?? 'sap_b1').toLowerCase();
    final extCode = body['externalTaxCode']?.toString().trim() ?? '';
    if (extCode.isEmpty) {
      throw ArgumentError('externalTaxCode is required.');
    }
    final idx = _taxMappings.indexWhere(
      (m) =>
          m.connector.toLowerCase() == connector &&
          m.externalTaxCode.toUpperCase() == extCode.toUpperCase(),
    );
    final saved = TaxCodeMappingModel(
      id: idx >= 0 ? _taxMappings[idx].id : _randomId('TAX'),
      connector: connector,
      externalTaxCode: extCode,
      birTaxClassification:
          body['birTaxClassification']?.toString() ?? 'VATABLE',
      defaultAtcCode: body['defaultAtcCode']?.toString().trim().isNotEmpty == true
          ? body['defaultAtcCode'].toString().trim().toUpperCase()
          : null,
      description: body['description']?.toString() ?? '',
      isActive: body['isActive'] != false,
    );
    if (idx >= 0) {
      _taxMappings[idx] = saved;
    } else {
      _taxMappings.add(saved);
    }
    _saveToDisk();
    return saved;
  }

  List<CounterpartyModel> getCounterparties() =>
      List.unmodifiable(_counterparties);

  CounterpartyModel upsertCounterparty(Map<String, dynamic> body) {
    final regNm = body['registeredName']?.toString().trim() ?? '';
    if (regNm.isEmpty) {
      throw ArgumentError('registeredName is required.');
    }
    final id = (body['id']?.toString().trim().isNotEmpty ?? false)
        ? body['id'].toString().trim()
        : _randomId('CP');
    final rawTin = body['tin']?.toString().trim() ?? '';
    final normTin = rawTin.isNotEmpty ? normalizeTin9(rawTin) : null;
    final saved = CounterpartyModel(
      id: id,
      kind: body['kind']?.toString() ?? 'BOTH',
      tin: normTin,
      branchCd: normalizeBranchCd(body['branchCd']?.toString()),
      registeredName: regNm,
      businessName: body['businessName']?.toString().trim().isNotEmpty == true
          ? body['businessName'].toString().trim()
          : regNm,
      buyerCategory: body['buyerCategory']?.toString() ?? 'REGULAR',
      defaultAtcCode: body['defaultAtcCode']?.toString().trim().isNotEmpty == true
          ? body['defaultAtcCode'].toString().trim().toUpperCase()
          : null,
      address: body['address'] is Map
          ? Map<String, dynamic>.from(body['address'] as Map)
          : const {},
    );
    final idx = _counterparties.indexWhere((c) => c.id == id);
    if (idx >= 0) {
      _counterparties[idx] = saved;
    } else {
      _counterparties.add(saved);
    }
    _saveToDisk();
    return saved;
  }

  List<DlqEntryModel> getDlqEntries() => List.unmodifiable(_dlqEntries);

  Future<Map<String, dynamic>> reprocessDlq(
    String dlqId,
    Map<String, dynamic> patch, {
    String? note,
  }) async {
    final idx = _dlqEntries.indexWhere((d) => d.id == dlqId);
    if (idx < 0) {
      throw ArgumentError('DLQ entry $dlqId not found.');
    }
    final entry = _dlqEntries[idx];
    // Gene - Dec, 23, 2026: block reprocessing an entry that is no longer OPEN
    if (entry.status != 'OPEN') {
      throw StateError(
        'DLQ entry $dlqId is already ${entry.status} and cannot be reprocessed again.',
      );
    }
    final mergedJson = <String, dynamic>{
      ...entry.canonicalPayload,
      ...patch,
      'taxpayerId':
          patch['taxpayerId'] ?? entry.canonicalPayload['taxpayerId'] ?? entry.taxpayerId,
    };
    final merged = CanonicalIngestInput.fromJson(mergedJson);
    final record = await ingestAndTransmitInvoice(merged);
    final newStatus =
        (record.status == 'TRANSMITTED' || record.status == 'QUEUED_RETRY')
            ? 'REPROCESSED'
            : 'OPEN';

    _dlqEntries[idx] = DlqEntryModel(
      id: entry.id,
      workspaceId: entry.workspaceId,
      taxpayerId: entry.taxpayerId,
      invoiceId: entry.invoiceId,
      sourceSystem: entry.sourceSystem,
      externalRefId: entry.externalRefId,
      errorCode: entry.errorCode,
      errorMessages: entry.errorMessages,
      rawSourcePayload: entry.rawSourcePayload,
      canonicalPayload: merged.toJson(),
      status: newStatus,
      resolutionNote: note ?? 'Patched and reprocessed (${record.status})',
      reprocessedInvoiceId: record.id,
      createdAt: entry.createdAt,
    );
    _saveToDisk();
    return {
      'dlqId': dlqId,
      'status': newStatus,
      'invoice': record.toJson(),
    };
  }

  void dismissDlq(String dlqId, {String? note}) {
    final idx = _dlqEntries.indexWhere((d) => d.id == dlqId);
    if (idx < 0) {
      throw ArgumentError('DLQ entry $dlqId not found.');
    }
    final entry = _dlqEntries[idx];
    // Gene - Dec, 23, 2026: block reprocessing an entry that is no longer OPEN
    if (entry.status != 'OPEN') {
      throw StateError(
        'DLQ entry $dlqId is already ${entry.status} and cannot be reprocessed again.',
      );
    }
    _dlqEntries[idx] = DlqEntryModel(
      id: entry.id,
      workspaceId: entry.workspaceId,
      taxpayerId: entry.taxpayerId,
      invoiceId: entry.invoiceId,
      sourceSystem: entry.sourceSystem,
      externalRefId: entry.externalRefId,
      errorCode: entry.errorCode,
      errorMessages: entry.errorMessages,
      rawSourcePayload: entry.rawSourcePayload,
      canonicalPayload: entry.canonicalPayload,
      status: 'DISMISSED',
      resolutionNote: note ?? 'Dismissed by operator',
      reprocessedInvoiceId: entry.reprocessedInvoiceId,
      createdAt: entry.createdAt,
    );
    _saveToDisk();
  }

  List<OutboundWebhookDeliveryModel> getOutboundWebhooks() =>
      List.unmodifiable(_outboundWebhooks);

  Map<String, int> dispatchOutboundWebhooks() {
    var attempted = 0;
    var delivered = 0;
    final nowIso = DateTime.now().toUtc().toIso8601String();
    for (var i = 0; i < _outboundWebhooks.length; i++) {
      final w = _outboundWebhooks[i];
      if (w.status != 'PENDING' && w.status != 'FAILED') continue;
      attempted += 1;
      delivered += 1;
      _outboundWebhooks[i] = OutboundWebhookDeliveryModel(
        id: w.id,
        connectionId: w.connectionId,
        invoiceId: w.invoiceId,
        eventType: w.eventType,
        targetUrl: w.targetUrl,
        status: 'DELIVERED',
        attemptCount: w.attemptCount + 1,
        lastHttpStatus: 200,
        lastError: null,
        deliveredAt: nowIso,
        createdAt: w.createdAt,
      );
    }
    _saveToDisk();
    return {'attempted': attempted, 'delivered': delivered, 'failed': 0};
  }

  List<ReconciliationRunModel> getReconciliationRuns() =>
      List.unmodifiable(_reconciliationRuns);

  ReconciliationRunModel runReconciliation({
    String? taxpayerId,
    String? periodLabel,
  }) {
    final nowUtc = DateTime.now().toUtc();
    final period = (periodLabel != null && periodLabel.trim().isNotEmpty)
        ? periodLabel.trim()
        : '${nowUtc.year}${nowUtc.month.toString().padLeft(2, '0')}';
    final invs = getInvoices(taxpayerId);
    final transmitted = invs.where((i) => i.status == 'TRANSMITTED').length;
    final queued = invs.where((i) => i.status == 'QUEUED_RETRY').length;
    final rejected = invs.where((i) => i.status == 'REJECTED').length;
    final dlqOpen = _dlqEntries
        .where((d) =>
            d.status == 'OPEN' &&
            (taxpayerId == null || d.taxpayerId == taxpayerId))
        .length;
    final slaAtRisk = invs.where((i) {
      if (i.status != 'QUEUED_RETRY') return false;
      final dl = DateTime.tryParse(i.threeDayDeadlineAt);
      return dl != null && dl.difference(nowUtc).inHours <= 24;
    }).length;

    final salesInvs = invs
        .where((i) => i.direction == 'SALES' && i.payload.docType != '03')
        .toList();
    final erpNet = round2(
      salesInvs.fold(0.0, (s, i) => s + i.payload.summary.netSales),
    );
    final birNet = round2(
      salesInvs
          .where((i) => i.status == 'TRANSMITTED')
          .fold(0.0, (s, i) => s + i.payload.summary.netSales),
    );
    final casSalesEntries = _journalEntries.where((e) =>
        e.bookType == 'SJ' &&
        (taxpayerId == null || e.taxpayerId == taxpayerId));
    final casTotal = round2(
      casSalesEntries.fold(0.0, (s, e) => s + e.totalDebit),
    );
    final variance = round2((erpNet - birNet).abs());
    final status =
        variance == 0.0 && dlqOpen == 0 && queued == 0 ? 'MATCHED' : 'VARIANCE_DETECTED';

    final run = ReconciliationRunModel(
      id: _randomId('REC'),
      workspaceId: _taxpayers.firstOrNull?.workspaceId ?? 'WS-PH-DEFAULT',
      taxpayerId: taxpayerId,
      periodLabel: period,
      erpCount: invs.length,
      middlewareCount: invs.length,
      birTransmittedCount: transmitted,
      queuedCount: queued,
      rejectedCount: rejected,
      dlqOpenCount: dlqOpen,
      slaAtRiskCount: slaAtRisk,
      erpNetSales: erpNet,
      birNetSales: birNet,
      casSalesTotal: casTotal,
      varianceAmt: variance,
      status: status,
      summary: {
        'untransmittedCount': queued + rejected,
        'casSalesJournalEntries': casSalesEntries.length,
      },
      createdAt: nowUtc.toIso8601String(),
    );
    _reconciliationRuns.insert(0, run);
    _saveToDisk();
    return run;
  }

  List<CompliancePermitModel> getPermits() => List.unmodifiable(_permits);

  CompliancePermitModel upsertPermit(Map<String, dynamic> body) {
    final permitNumber = body['permitNumber']?.toString().trim() ?? '';
    if (permitNumber.isEmpty) {
      throw ArgumentError('permitNumber is required.');
    }
    final id = (body['id']?.toString().trim().isNotEmpty ?? false)
        ? body['id'].toString().trim()
        : _randomId('PRM');
    final idx = _permits.indexWhere((p) => p.id == id);
    // Gene - Dec, 23, 2026: normalize permitType and status to canonical DB enum values
    final rawPermitType =
        (body['permitType']?.toString() ?? 'PTI').toUpperCase();
    final normPermitType =
        rawPermitType == 'ESP_RMC110' ? 'ESP_ACCREDITATION' : rawPermitType;
    final rawPermitStatus =
        (body['status']?.toString() ?? 'ACTIVE').toUpperCase();
    final normPermitStatus = rawPermitStatus == 'PENDING_RENEWAL'
        ? 'EXPIRING_SOON'
        : rawPermitStatus;
    final saved = CompliancePermitModel(
      id: id,
      taxpayerId: body['taxpayerId']?.toString() ?? _taxpayers.firstOrNull?.id,
      permitType: normPermitType,
      permitNumber: permitNumber,
      rdoCode: body['rdoCode']?.toString() ?? '044',
      status: normPermitStatus,
      issuedAt: body['issuedAt']?.toString(),
      expiresAt: body['expiresAt']?.toString(),
      officerName: body['officerName']?.toString(),
      officerEmail: body['officerEmail']?.toString(),
      notes: body['notes']?.toString() ?? '',
    );
    if (idx >= 0) {
      _permits[idx] = saved;
    } else {
      _permits.add(saved);
    }
    _saveToDisk();
    return saved;
  }

  List<KeyHistoryEntryModel> getKeyHistory() => List.unmodifiable(_keyHistory);

  List<ComplianceAlertModel> getAlerts() => List.unmodifiable(_alerts);

  void resolveAlert(String alertId) {
    final idx = _alerts.indexWhere((a) => a.id == alertId);
    if (idx >= 0) {
      final a = _alerts[idx];
      _alerts[idx] = ComplianceAlertModel(
        id: a.id,
        taxpayerId: a.taxpayerId,
        severity: a.severity,
        alertType: a.alertType,
        entityId: a.entityId,
        message: a.message,
        isResolved: true,
        createdAt: a.createdAt,
      );
      _saveToDisk();
    }
  }

  Map<String, dynamic> generateSlsp(
    String? taxpayerId,
    String kind, {
    String period = '202611',
    bool filterByPeriod = false,
  }) {
    final tp = getTaxpayerById(taxpayerId);
    final records = getInvoices(tp.id);
    final report = generateSlspReport(
      tp,
      records,
      kind,
      period,
      filterByPeriod: filterByPeriod,
    );
    auditTrail.append(
      actor: 'tax.accountant',
      action: 'EXPORT_SLSP_$kind',
      taxpayerTin: tp.tin,
      entityType: 'StatutoryReport',
      entityId: report['filename'].toString(),
      details:
          'Generated BIR RELIEF SLSP ($kind) ${report['filename']} with ${report['rowCount']} record(s).',
    );
    _saveToDisk();
    return report;
  }

  Map<String, dynamic> generateWithholdingDat(
    String? taxpayerId,
    String kind, {
    String period = '202612',
    bool filterByPeriod = false,
  }) {
    final tp = getTaxpayerById(taxpayerId);
    final records = getInvoices(tp.id);
    final report = generateWithholdingDatReport(
      tp,
      records,
      kind,
      period,
      filterByPeriod: filterByPeriod,
    );
    auditTrail.append(
      actor: 'tax.accountant',
      action: 'EXPORT_${kind}_DAT',
      taxpayerTin: tp.tin,
      entityType: 'StatutoryReport',
      entityId: report['filename'].toString(),
      details:
          'Generated BIR $kind ${report['filename']} with ${report['rowCount']} record(s).',
    );
    _saveToDisk();
    return report;
  }

  Map<String, dynamic> generateForm2307ForInvoice(String invoiceId) {
    final inv = _invoices.where((i) => i.id == invoiceId).firstOrNull;
    if (inv == null) {
      throw ArgumentError('Invoice $invoiceId not found.');
    }
    return generateBirForm2307(inv);
  }

  // Gene - Dec, 25, 2026: add BIR Form 2550Q and Form 1601-EQ generation in local embedded engine
  Form2550qReportModel generateForm2550qReport(
    String? taxpayerId, {
    String period = '2026Q4',
    bool filterByPeriod = false,
  }) {
    final tp = getTaxpayerById(taxpayerId);
    final records = getInvoices(tp.id);
    final rdo = _permits
            .where((p) => p.taxpayerId == tp.id && p.rdoCode.trim().isNotEmpty)
            .firstOrNull
            ?.rdoCode ??
        '044';
    final report = generateForm2550q(
      tp,
      records,
      period,
      filterByPeriod: filterByPeriod,
      rdoCode: rdo,
    );
    auditTrail.append(
      actor: 'tax.accountant',
      action: 'EXPORT_FORM_2550Q',
      taxpayerTin: tp.tin,
      entityType: 'StatutoryReport',
      entityId: report.filename,
      details:
          'Generated BIR Form 2550Q ($period): Output VAT PHP ${report.totalOutputVat.toStringAsFixed(2)}, Input VAT PHP ${report.totalInputVat.toStringAsFixed(2)}, Net PHP ${report.netVatPayable.toStringAsFixed(2)}.',
    );
    _saveToDisk();
    return report;
  }

  Form1601eqReportModel generateForm1601eqReport(
    String? taxpayerId, {
    String period = '2026Q4',
    bool filterByPeriod = false,
  }) {
    final tp = getTaxpayerById(taxpayerId);
    final records = getInvoices(tp.id);
    final rdo = _permits
            .where((p) => p.taxpayerId == tp.id && p.rdoCode.trim().isNotEmpty)
            .firstOrNull
            ?.rdoCode ??
        '044';
    final report = generateForm1601eq(
      tp,
      records,
      period,
      filterByPeriod: filterByPeriod,
      rdoCode: rdo,
    );
    auditTrail.append(
      actor: 'tax.accountant',
      action: 'EXPORT_FORM_1601EQ',
      taxpayerTin: tp.tin,
      entityType: 'StatutoryReport',
      entityId: report.filename,
      details:
          'Generated BIR Form 1601-EQ ($period): ${report.rows.length} ATC row(s), Total EWT PHP ${report.totalTaxWithheld.toStringAsFixed(2)}.',
    );
    _saveToDisk();
    return report;
  }

  BirGatewayConfig setGatewayConfig({String? mode, bool? simulateOutage}) {
    if (mode != null) gateway.config.mode = mode;
    if (simulateOutage != null) gateway.config.simulateOutage = simulateOutage;

    final tp = _taxpayers.firstOrNull;
    if (tp != null) {
      auditTrail.append(
        actor: 'system.admin',
        action: 'UPDATE_BIR_GATEWAY',
        taxpayerTin: tp.tin,
        entityType: 'GatewayConfig',
        entityId: gateway.config.mode,
        details:
            'Gateway Mode=${gateway.config.mode}, SimulateOutage=${gateway.config.simulateOutage}',
      );
    }
    _saveToDisk();
    return gateway.config;
  }

  Future<void> seedDefaultDemoDataIfEmpty() async {
    if (_taxpayers.isNotEmpty) return;

    final tp = registerTaxpayer(
      tin: '009123456',
      taxType: 'VAT',
      registeredName: 'Mabuhay Tech & Solutions Inc.',
      businessName: 'Mabuhay Tech PH',
      email: 'compliance@mabuhaytech.ph',
      eisCertId: 'EISC2026',
      pttNumber: 'PTT-RDO044-2026-0881',
      headOfficeAddress: const BirAddress(
        street: '24F Ayala Tower One, Ayala Ave',
        barangay: 'Bel-Air',
        city: 'Makati City',
        province: 'Metro Manila',
        zipCode: '1226',
      ),
    );

    addBranch(
      tp.id,
      branchCd: '0001',
      branchName: 'BGC Bonifacio High Street POS Branch',
      address: const BirAddress(
        street: '9th Ave cor High Street',
        barangay: 'Fort Bonifacio',
        city: 'Taguig City',
        province: 'Metro Manila',
        zipCode: '1634',
      ),
    );

    await ingestAndTransmitInvoice(
      CanonicalIngestInput(
        taxpayerId: tp.id,
        branchCd: '0000',
        sourceSystem: 'IES_UI',
        systemType: 'CAS',
        docType: '02',
        transClass: 'B2B',
        buyerName: 'Bayanihan Retail Holdings Corp.',
        buyerTin: '008445566',
        buyerBranchCd: '0000',
        buyerAddress: const BirAddress(
          street: 'Ortigas Center, Emerald Ave',
          barangay: 'San Antonio',
          city: 'Pasig City',
          province: 'Metro Manila',
          zipCode: '1605',
        ),
        items: const [
          RawLineItemInput(
            itemCd: 'SRV-ERP-01',
            itemNm: 'Annual BIR CAS & EIS Integration Retainer',
            unit: 'LOT',
            qty: 1,
            unitPrice: 120000,
            taxClassification: 'VATABLE',
            atcCode: 'WC160',
          ),
        ],
      ),
    );

    await ingestAndTransmitInvoice(
      const CanonicalIngestInput(
        branchCd: '0001',
        sourceSystem: 'IES_UI',
        systemType: 'POS',
        docType: '01',
        transClass: 'B2C',
        isPaid: true,
        buyerName: 'Juanita Dela Cruz',
        buyerCategory: 'SENIOR_CITIZEN',
        osacaPwdId: 'OSCA-MAKATI-88412',
        items: [
          RawLineItemInput(
            itemCd: 'MED-DEV-02',
            itemNm: 'Ergonomic Wellness & Assistive Terminal',
            unit: 'PCS',
            qty: 1,
            unitPrice: 5600,
            priceIncludesVat: true,
            taxClassification: 'VATABLE',
          ),
        ],
      ),
    );

    await ingestFromXero(
      {
        'InvoiceID': 'xero-inv-9001',
        'InvoiceNumber': 'XERO-2026-104',
        'Type': 'ACCREC',
        'Status': 'AUTHORISED',
        'Contact': {
          'Name': 'Pacific Rim Logistics Pte Ltd (PEZA Zero-Rated)',
          'TaxNumber': '007778899',
          'Addresses': [
            {
              'AddressLine1': 'Laguna Technopark',
              'City': 'Biñan',
              'Region': 'Laguna',
              'PostalCode': '4024',
            },
          ],
        },
        'LineItems': [
          {
            'ItemCode': 'CLOUD-EXPORT',
            'Description': 'Cross-border Cloud Data Engineering',
            'Quantity': 1,
            'UnitAmount': 85000,
            'TaxType': 'ZERORATEDOUTPUT',
          },
        ],
      },
      taxpayerId: tp.id,
    );

    await ingestFromQuickBooks(
      {
        'Id': 'qbo-bill-442',
        'DocNumber': 'QBO-BILL-2026-77',
        'TxnType': 'Bill',
        'CustomerRef': {
          'name': 'Rizal Cloud Infrastructure Inc.',
          'tin': '006554433',
          'branchCd': '0000',
        },
        'Line': [
          {
            'Description': 'Dedicated PH Server Hosting (BIR Static IP Egress)',
            'SalesItemLineDetail': {
              'ItemRef': {'value': 'HOST-PH', 'name': 'Dedicated Server'},
              'Qty': 1,
              'UnitPrice': 25000,
              'TaxCodeRef': {'value': 'VAT12'},
              'AtcCode': 'WC160',
            },
          },
        ],
      },
      taxpayerId: tp.id,
    );

    await ingestFromOdoo(
      {
        'id': 7021,
        'name': 'INV/2026/0019',
        'move_type': 'out_invoice',
        'partner_id': {
          'name': 'Cebu Harbor Trading Corp.',
          'vat': '005332211',
          'street': 'SRP Coastal Road',
          'city': 'Cebu City',
          'zip': '6000',
        },
        'invoice_line_ids': [
          {
            'product_code': 'ODOO-LIC',
            'name': 'Enterprise POS Terminal Subscription',
            'quantity': 5,
            'price_unit': 4500,
            'tax_ids': ['VAT_12'],
            'l10n_ph_atc': 'WC160',
          },
        ],
      },
      taxpayerId: tp.id,
    );

    // Gene - Dec, 5, 2026: seed middleware connectors, tax rules, counterparties, permits, and sample DLQ without adding extra invoices
    _seedMiddlewareDemoState(tp);
  }

  void _seedMiddlewareDemoState(TaxpayerProfile tp) {
    final nowUtc = DateTime.now().toUtc();
    final nowIso = nowUtc.toIso8601String();

    if (_taxMappings.isEmpty) {
      final defaults = [
        ('sap_b1', 'OVAT', 'VATABLE', 'WC160', 'SAP B1 Output VAT 12%'),
        ('sap_b1', 'OVAT-E', 'VAT_EXEMPT', null, 'SAP B1 Exempt Sales'),
        ('sap_b1', 'OVAT-Z', 'ZERO_RATED', null, 'SAP B1 Zero-Rated Export'),
        ('netsuite', 'VAT_PH:S-PH', 'VATABLE', 'WC160', 'NetSuite PH Standard VAT'),
        ('netsuite', 'VAT_PH:E-PH', 'VAT_EXEMPT', null, 'NetSuite PH Exempt'),
        ('netsuite', 'VAT_PH:Z-PH', 'ZERO_RATED', null, 'NetSuite PH Zero-Rated'),
        ('dynamics365', 'VAT12', 'VATABLE', 'WC158', 'Dynamics 365 BC PH 12% VAT'),
        ('zoho_books', 'VAT 12%', 'VATABLE', 'WC160', 'Zoho Books PH 12% VAT'),
        ('qne', 'SR', 'VATABLE', 'WC160', 'QNE Standard-Rated 12% VAT'),
        ('qne', 'ES', 'VAT_EXEMPT', null, 'QNE Exempt Supply'),
        ('qne', 'ZR', 'ZERO_RATED', null, 'QNE Zero-Rated Supply'),
        ('xero', 'OUTPUT', 'VATABLE', 'WC160', 'Xero PH Standard Output VAT'),
        ('quickbooks', 'VAT12', 'VATABLE', 'WC160', 'QuickBooks PH VAT 12%'),
        ('odoo', 'VAT_12', 'VATABLE', 'WC160', 'Odoo l10n_ph 12% VAT'),
      ];
      for (final d in defaults) {
        _taxMappings.add(
          TaxCodeMappingModel(
            id: _randomId('TAX'),
            connector: d.$1,
            externalTaxCode: d.$2,
            birTaxClassification: d.$3,
            defaultAtcCode: d.$4,
            description: d.$5,
            isActive: true,
          ),
        );
      }
    }

    if (_counterparties.isEmpty) {
      _counterparties.addAll([
        CounterpartyModel(
          id: _randomId('CP'),
          kind: 'BUYER',
          tin: '008445566',
          branchCd: '0000',
          registeredName: 'Bayanihan Retail Holdings Corp.',
          businessName: 'Bayanihan Retail',
          buyerCategory: 'REGULAR',
          defaultAtcCode: 'WC160',
          address: const {
            'Street': 'Ortigas Center, Emerald Ave',
            'Barangay': 'San Antonio',
            'City': 'Pasig City',
            'Province': 'Metro Manila',
            'ZipCode': '1605',
          },
        ),
        CounterpartyModel(
          id: _randomId('CP'),
          kind: 'SUPPLIER',
          tin: '006554433',
          branchCd: '0000',
          registeredName: 'Rizal Cloud Infrastructure Inc.',
          businessName: 'Rizal Cloud PH',
          buyerCategory: 'REGULAR',
          defaultAtcCode: 'WC160',
          address: const {
            'Street': 'Rockwell Business Center',
            'Barangay': 'Ugong',
            'City': 'Pasig City',
            'Province': 'Metro Manila',
            'ZipCode': '1604',
          },
        ),
        CounterpartyModel(
          id: _randomId('CP'),
          kind: 'BOTH',
          tin: '004223344',
          branchCd: '0001',
          registeredName: 'Manila Metro Distributors Corp.',
          businessName: 'Metro Distributors',
          buyerCategory: 'REGULAR',
          defaultAtcCode: 'WC158',
          address: const {
            'Street': '188 Shaw Blvd',
            'Barangay': 'Highway Hills',
            'City': 'Mandaluyong City',
            'Province': 'Metro Manila',
            'ZipCode': '1550',
          },
        ),
      ]);
    }

    if (_erpConnections.isEmpty) {
      // Gene - Dec, 23, 2026: use canonical DB auth_mode values (hmac_webhook, api_key, oauth2, desktop_agent)
      _erpConnections.addAll([
        ErpConnectionModel(
          id: 'con-sap-b1',
          workspaceId: tp.workspaceId,
          taxpayerId: tp.id,
          connector: 'sap_b1',
          tier: 'ENTERPRISE',
          displayName: 'SAP Business One (Service Layer)',
          authMode: 'hmac_webhook',
          status: 'ACTIVE',
          config: const {'companyDb': 'SBODEMOPH'},
          outboundWebhookUrl: 'https://erp.example.ph/hooks/sap-b1/bir-ack',
          autoTransmit: true,
          requireHmac: true,
          lastSyncedAt: nowIso,
          syncedCount: 0,
          failedCount: 1,
        ),
        ErpConnectionModel(
          id: 'con-netsuite',
          workspaceId: tp.workspaceId,
          taxpayerId: tp.id,
          connector: 'netsuite',
          tier: 'ENTERPRISE',
          displayName: 'Oracle NetSuite (SuiteTalk PH)',
          authMode: 'oauth2',
          status: 'ACTIVE',
          config: const {'subsidiary': 'Mabuhay Tech PH'},
          outboundWebhookUrl: 'https://erp.example.ph/hooks/netsuite/bir-ack',
          autoTransmit: true,
          requireHmac: false,
          lastSyncedAt: null,
          syncedCount: 0,
          failedCount: 0,
        ),
        ErpConnectionModel(
          id: 'con-d365',
          workspaceId: tp.workspaceId,
          taxpayerId: tp.id,
          connector: 'dynamics365',
          tier: 'ENTERPRISE',
          displayName: 'Microsoft Dynamics 365 BC',
          authMode: 'oauth2',
          status: 'ACTIVE',
          config: const {'company': 'CRONUS_PH'},
          autoTransmit: true,
          requireHmac: false,
          syncedCount: 0,
          failedCount: 0,
        ),
        ErpConnectionModel(
          id: 'con-zoho',
          workspaceId: tp.workspaceId,
          taxpayerId: tp.id,
          connector: 'zoho_books',
          tier: 'SME',
          displayName: 'Zoho Books PH Edition',
          authMode: 'api_key',
          status: 'ACTIVE',
          config: const {},
          autoTransmit: true,
          requireHmac: false,
          syncedCount: 0,
          failedCount: 0,
        ),
        ErpConnectionModel(
          id: 'con-qne',
          workspaceId: tp.workspaceId,
          taxpayerId: tp.id,
          connector: 'qne',
          tier: 'SME',
          displayName: 'QNE Optimum Accounting PH',
          authMode: 'api_key',
          status: 'ACTIVE',
          config: const {'localAgent': true},
          autoTransmit: true,
          requireHmac: false,
          syncedCount: 0,
          failedCount: 0,
        ),
        ErpConnectionModel(
          id: 'con-xero',
          workspaceId: tp.workspaceId,
          taxpayerId: tp.id,
          connector: 'xero',
          tier: 'SME',
          displayName: 'Xero Accounting Webhook',
          authMode: 'hmac_webhook',
          status: 'ACTIVE',
          config: const {},
          lastSyncedAt: nowIso,
          syncedCount: 1,
          failedCount: 0,
          autoTransmit: true,
          requireHmac: true,
        ),
        ErpConnectionModel(
          id: 'con-qbo',
          workspaceId: tp.workspaceId,
          taxpayerId: tp.id,
          connector: 'quickbooks',
          tier: 'SME',
          displayName: 'QuickBooks Online PH',
          authMode: 'oauth2',
          status: 'ACTIVE',
          config: const {},
          lastSyncedAt: nowIso,
          syncedCount: 1,
          failedCount: 0,
          autoTransmit: true,
          requireHmac: false,
        ),
        ErpConnectionModel(
          id: 'con-odoo',
          workspaceId: tp.workspaceId,
          taxpayerId: tp.id,
          connector: 'odoo',
          tier: 'SME',
          displayName: 'Odoo l10n_ph Connector',
          authMode: 'api_key',
          status: 'ACTIVE',
          config: const {},
          lastSyncedAt: nowIso,
          syncedCount: 1,
          failedCount: 0,
          autoTransmit: true,
          requireHmac: false,
        ),
        ErpConnectionModel(
          id: 'con-pos-agent',
          workspaceId: tp.workspaceId,
          taxpayerId: tp.id,
          connector: 'generic_pos',
          tier: 'SME',
          displayName: 'BGC Local Desktop / POS Agent',
          authMode: 'desktop_agent',
          status: 'ACTIVE',
          config: const {'branchCd': '0001'},
          autoTransmit: true,
          requireHmac: false,
          syncedCount: 1,
          failedCount: 0,
        ),
      ]);
    }

    if (_permits.isEmpty) {
      // Gene - Dec, 23, 2026: use canonical DB permit_type ESP_ACCREDITATION
      _permits.addAll([
        CompliancePermitModel(
          id: _randomId('PRM'),
          taxpayerId: tp.id,
          permitType: 'PTI',
          permitNumber: tp.pttNumber.isNotEmpty
              ? tp.pttNumber
              : 'PTT-RDO044-2026-0881',
          rdoCode: '044',
          status: 'ACTIVE',
          issuedAt: nowIso,
          expiresAt: nowUtc.add(const Duration(days: 330)).toIso8601String(),
          officerName: 'Compliance Officer',
          officerEmail: 'compliance@example.ph',
          notes: 'BIR Permit to Transmit JSON v2.01.',
        ),
        CompliancePermitModel(
          id: _randomId('PRM'),
          taxpayerId: tp.id,
          permitType: 'CAS_AC',
          permitNumber: 'AC-044-CAS-2026-0192',
          rdoCode: '044',
          status: 'ACTIVE',
          issuedAt: nowIso,
          expiresAt: nowUtc.add(const Duration(days: 365)).toIso8601String(),
          officerName: 'Tax Controller',
          officerEmail: 'tax@example.ph',
          notes: 'BIR CAS Acknowledgement Certificate (RR 9-2009 / RMC 5-2021).',
        ),
        CompliancePermitModel(
          id: _randomId('PRM'),
          taxpayerId: tp.id,
          permitType: 'ESP_ACCREDITATION',
          permitNumber: 'ESP-RMC110-2026-0041',
          rdoCode: '044',
          status: 'ACTIVE',
          issuedAt: nowIso,
          expiresAt: nowUtc.add(const Duration(days: 365)).toIso8601String(),
          officerName: 'Data Protection Officer',
          officerEmail: 'dpo@example.ph',
          notes: 'RMC 110-2026 Electronic Invoicing Service Provider middleware profile.',
        ),
      ]);
    }

    if (_dlqEntries.isEmpty) {
      _dlqEntries.add(
        DlqEntryModel(
          id: 'DLQ-DEMO-01',
          workspaceId: tp.workspaceId,
          taxpayerId: tp.id,
          invoiceId: null,
          sourceSystem: 'SAP_B1',
          externalRefId: 'SAP-OINV-99102',
          errorCode: 'SYN004',
          errorMessages: const [
            'B2B transaction missing valid 9-digit Buyer TIN (004223344 for Manila Metro Distributors Corp.).',
          ],
          rawSourcePayload: const {
            'DocEntry': 99102,
            'DocNum': 20260991,
            'CardName': 'Manila Metro Distributors Corp.',
          },
          canonicalPayload: CanonicalIngestInput(
            taxpayerId: tp.id,
            branchCd: '0000',
            sourceSystem: 'SAP_B1',
            externalRefId: 'SAP-OINV-99102',
            compInvoiceId: 'SAP-SI-2026-0991',
            systemType: 'CAS',
            docType: '01',
            transClass: 'B2B',
            direction: 'SALES',
            buyerName: 'Manila Metro Distributors Corp.',
            buyerTin: null,
            buyerBranchCd: '0001',
            items: const [
              RawLineItemInput(
                itemCd: 'SAP-HW-01',
                itemNm: 'Middleware Gateway Rack Appliance',
                unit: 'SET',
                qty: 1,
                unitPrice: 32000,
                taxClassification: 'VATABLE',
                atcCode: 'WC158',
              ),
            ],
          ).toJson(),
          status: 'OPEN',
          createdAt: nowIso,
        ),
      );
      _alerts.add(
        ComplianceAlertModel(
          id: 'ALT-DEMO-01',
          taxpayerId: tp.id,
          severity: 'WARNING',
          alertType: 'DLQ_OPEN',
          entityId: 'SAP-SI-2026-0991',
          message:
              'SAP-SI-2026-0991 missing B2B Buyer TIN (SYN004) in Dead-Letter Queue.',
          isResolved: false,
          createdAt: nowIso,
        ),
      );
    }

    if (_outboundWebhooks.isEmpty) {
      _outboundWebhooks.add(
        OutboundWebhookDeliveryModel(
          id: 'WH-DEMO-01',
          connectionId: 'con-xero',
          invoiceId: _invoices.isNotEmpty ? _invoices.first.id : null,
          eventType: 'invoice.transmitted',
          targetUrl: 'https://erp.example.ph/hooks/xero/bir-ack',
          status: 'DELIVERED',
          attemptCount: 1,
          lastHttpStatus: 200,
          deliveredAt: nowIso,
          createdAt: nowIso,
        ),
      );
    }

    if (_reconciliationRuns.isEmpty) {
      runReconciliation(taxpayerId: tp.id);
    } else {
      _saveToDisk();
    }
  }
}
