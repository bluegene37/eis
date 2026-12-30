// Gene - Nov, 24, 2026: Unit & widget verification suite for Supabase backend mode,
// Workspace RBAC permissions, Auth gate transitions, and full IesApiClient delegation.

// Gene - Dec, 4, 2026: add JSON, MockClient, and supabase_flutter imports for session persistence tests
import 'dart:convert';
import 'dart:typed_data';
import 'package:eis/core/bir/annual_returns_fx_service.dart';
import 'package:eis/core/bir/bir_eis_schema.dart';
// Gene - Dec, 25, 2026: import Form 2550Q/1601-EQ and RawLineItemInput for fake transport
import 'package:eis/core/bir/bir_forms_service.dart';
import 'package:eis/core/bir/cas_books_service.dart';
import 'package:eis/core/bir/eis_engine_service.dart';
import 'package:eis/core/bir/erp_connectors_service.dart';
import 'package:eis/core/bir/period_close_coa_service.dart';
import 'package:eis/core/bir/settlement_aging_service.dart';
import 'package:eis/core/bir/tax_calculator_service.dart';
import 'package:eis/main.dart';
import 'package:eis/models/ies_models.dart';
import 'package:eis/models/middleware_models.dart';
import 'package:eis/models/workspace_models.dart';
import 'package:eis/screens/supabase_auth_screen.dart';
import 'package:eis/services/ies_api_client.dart';
import 'package:eis/services/supabase_eis_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class FakeSupabaseEisTransport implements EisSupabaseTransport {
  @override
  final String projectUrl;

  final EisEngineService engine = EisEngineService(persistPath: null);
  final List<WorkspaceMembershipModel> _workspaces = [];
  final List<WorkspaceMemberRecord> _members = [];
  // Gene - Dec, 4, 2026: track generated webhook keys in fake transport for list/revoke assertions
  final List<Map<String, dynamic>> _webhookKeys = [];

  bool _authenticated = false;
  String? _userId;
  String? _email;
  String? lastRotatedTaxpayerId;
  String? lastWorkspaceIdSeen;
  // Gene - Dec, 5, 2026: simulated MFA, password reset, global sign-out, and auth audit state for tests
  final List<MfaFactorInfo> _mfaFactors = [];
  String _currentAal = 'aal1';
  bool lastSignOutGlobalScope = false;
  String? lastResetEmailSent;
  String? lastUpdatedPassword;
  final List<String> loggedAuthEvents = [];
  // Gene - Dec, 25, 2026: track password recovery pending flag, Idempotency-Key, and archiveToStorage in fake transport
  bool passwordRecoveryPending = false;
  String? lastIdempotencyKey;
  bool lastArchiveToStorage = false;
  String? lastAcceptedInviteToken;

  FakeSupabaseEisTransport({
    this.projectUrl = 'https://example.supabase.co',
  });

  @override
  Future<void> dispose() async {}

  Future<void> _ensureSeededWorkspace({
    String workspaceName = 'Mabuhay PH Demo Workspace',
    bool seedDemo = true,
  }) async {
    if (_workspaces.isEmpty) {
      const ws = WorkspaceMembershipModel(
        workspaceId: '11111111-1111-1111-1111-111111111111',
        workspaceCode: 'WS-MABUHAY-01',
        workspaceName: 'Mabuhay PH Demo Workspace',
        role: EisUserRole.admin,
        email: 'admin@example.com',
      );
      _workspaces.add(
        WorkspaceMembershipModel(
          workspaceId: ws.workspaceId,
          workspaceCode: ws.workspaceCode,
          workspaceName: workspaceName,
          role: EisUserRole.admin,
          email: _email ?? ws.email,
        ),
      );
      _members.add(
        WorkspaceMemberRecord(
          id: 'mem-1',
          userId: _userId ?? 'user-1',
          email: _email ?? 'admin@example.com',
          role: EisUserRole.admin,
          createdAt: '2026-11-24T00:00:00Z',
        ),
      );
    }
    if (seedDemo) {
      await engine.seedDefaultDemoDataIfEmpty();
    }
  }

  @override
  Future<EisAuthSessionState> getSessionState({
    String? preferredWorkspaceId,
  }) async {
    if (!_authenticated) {
      return const EisAuthSessionState.unauthenticated();
    }
    if (passwordRecoveryPending) {
      return EisAuthSessionState(
        isAuthenticated: true,
        userId: _userId,
        email: _email,
        currentAal: _currentAal,
        nextAal: _currentAal,
        mfaFactors: List.unmodifiable(_mfaFactors),
        passwordRecoveryPending: true,
      );
    }
    final hasVerified = _mfaFactors.any((f) => f.status == 'verified');
    final nextAal = hasVerified ? 'aal2' : 'aal1';
    if (hasVerified && _currentAal != 'aal2') {
      return EisAuthSessionState(
        isAuthenticated: true,
        userId: _userId,
        email: _email,
        mfaRequired: true,
        currentAal: _currentAal,
        nextAal: nextAal,
        mfaFactors: List.unmodifiable(_mfaFactors),
      );
    }

    WorkspaceMembershipModel? active;
    if (_workspaces.isNotEmpty) {
      if (preferredWorkspaceId != null) {
        active = _workspaces
            .where((w) => w.workspaceId == preferredWorkspaceId)
            .firstOrNull;
      }
      active ??= _workspaces.first;
    }
    return EisAuthSessionState(
      isAuthenticated: true,
      userId: _userId,
      email: _email,
      workspaces: List.unmodifiable(_workspaces),
      activeWorkspace: active,
      mfaRequired: false,
      currentAal: _currentAal,
      nextAal: nextAal,
      mfaFactors: List.unmodifiable(_mfaFactors),
    );
  }

  @override
  Future<EisAuthSessionState> signIn({
    required String email,
    required String password,
  }) async {
    if (password == 'WrongPass999') {
      throw Exception('Invalid email or password.');
    }
    _authenticated = true;
    _userId = 'user-1';
    _email = email;
    _currentAal = 'aal1';
    await _ensureSeededWorkspace();
    return getSessionState();
  }

  @override
  Future<EisAuthSessionState> signUp({
    required String email,
    required String password,
  }) async {
    _authenticated = true;
    _userId = 'user-1';
    _email = email;
    _currentAal = 'aal1';
    return getSessionState();
  }

  @override
  Future<void> signOut({bool globalScope = false}) async {
    lastSignOutGlobalScope = globalScope;
    _authenticated = false;
    _userId = null;
    _email = null;
    _currentAal = 'aal1';
  }

  @override
  Future<void> sendPasswordResetEmail({
    required String email,
    String? redirectTo,
  }) async {
    lastResetEmailSent = email;
  }

  @override
  Future<void> updatePassword({required String newPassword}) async {
    lastUpdatedPassword = newPassword;
    passwordRecoveryPending = false;
  }

  @override
  Future<MfaEnrollmentResult> enrollTotpMfa({
    String friendlyName = 'BIR EIS Authenticator',
  }) async {
    _mfaFactors.removeWhere((f) => f.status != 'verified');
    _mfaFactors.add(
      MfaFactorInfo(
        id: 'totp-1',
        friendlyName: friendlyName,
        factorType: 'totp',
        status: 'unverified',
        createdAt: DateTime.now().toUtc().toIso8601String(),
      ),
    );
    return MfaEnrollmentResult(
      factorId: 'totp-1',
      secret: 'JBSWY3DPEHPK3PXP',
      uri: 'otpauth://totp/BIR%20EIS:admin@example.com?secret=JBSWY3DPEHPK3PXP',
      qrCodeSvg: '',
      friendlyName: friendlyName,
    );
  }

  @override
  Future<EisAuthSessionState> verifyTotpMfa({
    required String factorId,
    required String code,
    String? preferredWorkspaceId,
  }) async {
    if (code.trim() != '123456') {
      throw Exception('Invalid authenticator code.');
    }
    for (var i = 0; i < _mfaFactors.length; i++) {
      if (_mfaFactors[i].id == factorId) {
        final f = _mfaFactors[i];
        _mfaFactors[i] = MfaFactorInfo(
          id: f.id,
          friendlyName: f.friendlyName,
          factorType: f.factorType,
          status: 'verified',
          createdAt: f.createdAt,
        );
      }
    }
    _currentAal = 'aal2';
    return getSessionState(preferredWorkspaceId: preferredWorkspaceId);
  }

  @override
  Future<void> unenrollMfa({required String factorId}) async {
    _mfaFactors.removeWhere((f) => f.id == factorId);
    _currentAal = 'aal1';
  }

  @override
  Future<void> logAuthEvent({
    required String workspaceId,
    required String eventType,
    String? details,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    loggedAuthEvents.add('$eventType:${details ?? ''}');
  }

  @override
  Future<WorkspaceMembershipModel> bootstrapWorkspace({
    required String workspaceName,
    bool seedDemo = true,
  }) async {
    await _ensureSeededWorkspace(
      workspaceName: workspaceName,
      seedDemo: seedDemo,
    );
    return _workspaces.last;
  }

  @override
  Future<WorkspaceMembershipModel> acceptWorkspaceInvite({
    required String inviteToken,
  }) async {
    lastAcceptedInviteToken = inviteToken;
    await _ensureSeededWorkspace(workspaceName: 'Invited Workspace');
    return _workspaces.last;
  }

  @override
  Future<List<WorkspaceMemberRecord>> fetchWorkspaceMembers({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return List.unmodifiable(_members);
  }

  @override
  Future<WorkspaceMemberRecord> upsertWorkspaceMember({
    required String workspaceId,
    required String email,
    required EisUserRole role,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    final rec = WorkspaceMemberRecord(
      id: 'mem-${_members.length + 1}',
      userId: 'user-${_members.length + 1}',
      email: email,
      role: role,
      createdAt: '2026-11-24T00:00:00Z',
    );
    _members.removeWhere((m) => m.email == email);
    _members.add(rec);
    return rec;
  }

  /*
  @override
  Future<Map<String, dynamic>> createWebhookKey({
    required String workspaceId,
    required String connector,
    required String label,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    ...
  }
  */
  // Gene - Dec, 5, 2026: support optional expiry, rate limit, and connectionId in fake transport
  @override
  Future<Map<String, dynamic>> createWebhookKey({
    required String workspaceId,
    required String connector,
    required String label,
    int? expiresInDays,
    int? rateLimitPerMin,
    String? connectionId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    final id = 'key-${_webhookKeys.length + 1}';
    final prefix = 'eis_wh_test_${_webhookKeys.length + 1}';
    _webhookKeys.insert(0, {
      'id': id,
      'connector': connector,
      'label': label,
      'keyPrefix': prefix,
      'isActive': true,
      'expiresInDays': ?expiresInDays,
      'rateLimitPerMin': ?rateLimitPerMin,
      'connectionId': ?connectionId,
      'createdAt': '2026-12-04T00:00:00Z',
    });
    return {
      'id': id,
      'apiKey': 'eis_wh_test_placeholder_only',
      'keyPrefix': prefix,
      'connector': connector,
      'label': label,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> listWebhookKeys({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return _webhookKeys.map((k) => Map<String, dynamic>.from(k)).toList();
  }

  @override
  Future<void> revokeWebhookKey({
    required String workspaceId,
    required String keyId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    for (final k in _webhookKeys) {
      if (k['id'] == keyId) {
        k['isActive'] = false;
      }
    }
  }

  @override
  Future<DashboardSummaryModel> fetchDashboard({
    required String workspaceId,
    String? taxpayerId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return DashboardSummaryModel.fromJson(
      engine.getDashboardSummary(taxpayerId),
    );
  }

  @override
  Future<List<TaxpayerProfileModel>> fetchTaxpayers({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine
        .getTaxpayers()
        .map((tp) => TaxpayerProfileModel.fromJson(tp.toJson(includePrivate: false)))
        .toList();
  }

  @override
  Future<List<StoredInvoiceModel>> fetchInvoices({
    required String workspaceId,
    String? taxpayerId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine
        .getInvoices(taxpayerId)
        .map((inv) => StoredInvoiceModel.fromJson(inv.toJson()))
        .toList();
  }

  @override
  Future<void> updateGatewayConfig({
    required String workspaceId,
    String? mode,
    bool? simulateOutage,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    engine.setGatewayConfig(mode: mode, simulateOutage: simulateOutage);
  }

  @override
  Future<Map<String, dynamic>> processRetryQueue({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.processRetryQueue();
  }

  @override
  Future<StoredInvoiceModel> createInvoice({
    required String workspaceId,
    required Map<String, dynamic> payload,
    String? idempotencyKey,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    lastIdempotencyKey = idempotencyKey;
    final record = await engine.ingestAndTransmitInvoice(
      CanonicalIngestInput.fromJson(payload),
      forceInvalidPayload: payload['forceInvalidPayload'] == true,
    );
    return StoredInvoiceModel.fromJson(record.toJson());
  }

  /*
  @override
  Future<StoredInvoiceModel> issueCreditMemo({
    required String workspaceId,
    required String invoiceId,
    required String reason,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    final cm = await engine.issueCreditMemo(invoiceId, reason: reason);
    return StoredInvoiceModel.fromJson(cm.toJson());
  }
  */
  // Gene - Dec, 25, 2026: forward optional partial items and correctionCd in fake transport
  @override
  Future<StoredInvoiceModel> issueCreditMemo({
    required String workspaceId,
    required String invoiceId,
    required String reason,
    String correctionCd = '01',
    List<Map<String, dynamic>>? items,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    final cm = await engine.issueCreditMemo(
      invoiceId,
      reason: reason,
      correctionCd: correctionCd,
      items: items?.map((m) => RawLineItemInput.fromJson(m)).toList(),
    );
    return StoredInvoiceModel.fromJson(cm.toJson());
  }

  @override
  Future<StoredInvoiceModel> syncConnector({
    required String workspaceId,
    required String connector,
    required Map<String, dynamic> payload,
    String? taxpayerId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    // final rec = switch (connector) {
    //   'xero' => await engine.ingestFromXero(payload, taxpayerId: taxpayerId),
    //   'quickbooks' =>
    //     await engine.ingestFromQuickBooks(payload, taxpayerId: taxpayerId),
    //   'odoo' => await engine.ingestFromOdoo(payload, taxpayerId: taxpayerId),
    //   _ => throw ArgumentError('Unsupported connector: $connector'),
    // };
    // Gene - Dec, 4, 2026: support generic_pos / desktop payloads in FakeSupabaseEisTransport
    // final rec = switch (connector) {
    //   'xero' => await engine.ingestFromXero(payload, taxpayerId: taxpayerId),
    //   'quickbooks' =>
    //     await engine.ingestFromQuickBooks(payload, taxpayerId: taxpayerId),
    //   'odoo' => await engine.ingestFromOdoo(payload, taxpayerId: taxpayerId),
    //   'generic_pos' || 'desktop' => await engine.ingestAndTransmitInvoice(
    //       CanonicalIngestInput.fromJson({
    //         ...payload,
    //         'taxpayerId': ?taxpayerId,
    //         'sourceSystem': payload['sourceSystem'] ?? 'DESKTOP_BRIDGE',
    //       }),
    //     ),
    //   _ => throw ArgumentError('Unsupported connector: $connector'),
    // };
    // Gene - Dec, 5, 2026: route all 11 connectors via engine.syncConnector
    final rec = await engine.syncConnector(
      connector,
      payload,
      taxpayerId: taxpayerId,
    );
    return StoredInvoiceModel.fromJson(rec.toJson());
  }

  @override
  Future<int> importCsvBatch({
    required String workspaceId,
    required String csv,
    String? taxpayerId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    final list = await engine.ingestFromCsvBatch(csv, taxpayerId: taxpayerId);
    return list.length;
  }

  @override
  Future<CasBooksDataModel> fetchCasBooks({
    required String workspaceId,
    String? taxpayerId,
    String bookType = 'ALL',
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return CasBooksDataModel.fromJson(
      engine.getCasBooks(taxpayerId: taxpayerId, bookType: bookType),
    );
  }

  @override
  Future<StatutoryReportModel> fetchSlsp({
    required String workspaceId,
    String? taxpayerId,
    required String kind,
    String period = '202611',
    // Gene - Dec, 23, 2026: support optional period filtering flag in fake transport
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    lastArchiveToStorage = archiveToStorage;
    return StatutoryReportModel.fromJson(
      engine.generateSlsp(
        taxpayerId,
        kind,
        period: period,
        filterByPeriod: filterByPeriod,
      ),
    );
  }

  @override
  Future<StatutoryReportModel> fetchWithholdingDat({
    required String workspaceId,
    String? taxpayerId,
    required String kind,
    String period = '202612',
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    lastArchiveToStorage = archiveToStorage;
    return StatutoryReportModel.fromJson(
      engine.generateWithholdingDat(
        taxpayerId,
        kind,
        period: period,
        filterByPeriod: filterByPeriod,
      ),
    );
  }

  @override
  Future<Map<String, dynamic>> fetchForm2307({
    required String workspaceId,
    required String invoiceId,
    bool archiveToStorage = false,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    lastArchiveToStorage = archiveToStorage;
    return engine.generateForm2307ForInvoice(invoiceId);
  }

  @override
  Future<AuditTrailResponseModel> fetchAuditTrail({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return AuditTrailResponseModel.fromJson({
      'verification': engine.auditTrail.verifyIntegrity(),
      'entries': engine.auditTrail
          .getEntries()
          .reversed
          .map((e) => e.toJson())
          .toList(),
    });
  }

  @override
  Future<void> registerTaxpayer({
    required String workspaceId,
    required Map<String, dynamic> body,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    engine.registerTaxpayer(
      workspaceId: workspaceId,
      tin: body['tin']?.toString() ?? '',
      taxType: body['taxType']?.toString() ?? 'VAT',
      registeredName: body['registeredName']?.toString() ?? '',
      businessName: body['businessName']?.toString() ?? '',
      email: body['email']?.toString() ?? '',
      eisCertId: body['eisCertId']?.toString(),
      pttNumber: body['pttNumber']?.toString(),
      headOfficeAddress: BirAddress.fromJson(
        (body['headOfficeAddress'] as Map<String, dynamic>?) ?? const {},
      ),
    );
  }

  // Gene - Dec, 25, 2026: wire addBranch in FakeSupabaseEisTransport
  @override
  Future<void> addBranch({
    required String workspaceId,
    required String taxpayerId,
    required Map<String, dynamic> body,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    engine.addBranch(
      taxpayerId,
      branchCd: body['branchCd']?.toString() ?? '0001',
      branchName: body['branchName']?.toString() ?? 'Branch',
      address: BirAddress.fromJson(
        (body['address'] as Map<String, dynamic>?) ?? const {},
      ),
      invoicePrefix: body['invoicePrefix']?.toString(),
    );
  }

  @override
  Future<void> rotateTaxpayerKeys({
    required String workspaceId,
    required String taxpayerId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    lastRotatedTaxpayerId = taxpayerId;
    engine.rotateTaxpayerKeys(taxpayerId);
  }

  // Gene - Dec, 5, 2026: fake implementations for debit memo and middleware operations
  /*
  @override
  Future<StoredInvoiceModel> issueDebitMemo({
    required String workspaceId,
    required String invoiceId,
    required String reason,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    final dm = await engine.issueDebitMemo(invoiceId, reason: reason);
    return StoredInvoiceModel.fromJson(dm.toJson());
  }
  */
  // Gene - Dec, 25, 2026: support partial debit memos, status query, Form 2550Q/1601-EQ, and MFA policy in fake transport
  @override
  Future<StoredInvoiceModel> issueDebitMemo({
    required String workspaceId,
    required String invoiceId,
    required String reason,
    String correctionCd = '02',
    List<Map<String, dynamic>>? items,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    final dm = await engine.issueDebitMemo(
      invoiceId,
      reason: reason,
      correctionCd: correctionCd,
      items: items?.map((m) => RawLineItemInput.fromJson(m)).toList(),
    );
    return StoredInvoiceModel.fromJson(dm.toJson());
  }

  @override
  Future<Map<String, dynamic>> queryInvoiceStatus({
    required String workspaceId,
    required String invoiceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.queryInvoiceStatus(invoiceId);
  }

  @override
  Future<Form2550qReportModel> fetchForm2550q({
    required String workspaceId,
    String? taxpayerId,
    String period = '2026Q4',
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    lastArchiveToStorage = archiveToStorage;
    return engine.generateForm2550qReport(
      taxpayerId,
      period: period,
      filterByPeriod: filterByPeriod,
    );
  }

  @override
  Future<Form1601eqReportModel> fetchForm1601eq({
    required String workspaceId,
    String? taxpayerId,
    String period = '2026Q4',
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    lastArchiveToStorage = archiveToStorage;
    return engine.generateForm1601eqReport(
      taxpayerId,
      period: period,
      filterByPeriod: filterByPeriod,
    );
  }

  @override
  Future<bool> updateWorkspaceSecurityPolicy({
    required String workspaceId,
    required bool requireMfa,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    for (var i = 0; i < _workspaces.length; i++) {
      final w = _workspaces[i];
      if (w.workspaceId == workspaceId) {
        _workspaces[i] = WorkspaceMembershipModel(
          workspaceId: w.workspaceId,
          workspaceCode: w.workspaceCode,
          workspaceName: w.workspaceName,
          role: w.role,
          email: w.email,
          requireMfa: requireMfa,
        );
      }
    }
    return requireMfa;
  }

  @override
  Future<List<ErpConnectionModel>> fetchErpConnections({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.getErpConnections();
  }

  @override
  Future<ErpConnectionModel> upsertErpConnection({
    required String workspaceId,
    required Map<String, dynamic> body,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.upsertErpConnection(body);
  }

  @override
  Future<List<TaxCodeMappingModel>> fetchTaxMappings({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.getTaxMappings();
  }

  @override
  Future<TaxCodeMappingModel> upsertTaxMapping({
    required String workspaceId,
    required Map<String, dynamic> body,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.upsertTaxMapping(body);
  }

  @override
  Future<List<CounterpartyModel>> fetchCounterparties({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.getCounterparties();
  }

  @override
  Future<CounterpartyModel> upsertCounterparty({
    required String workspaceId,
    required Map<String, dynamic> body,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.upsertCounterparty(body);
  }

  @override
  Future<List<DlqEntryModel>> fetchDlqEntries({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.getDlqEntries();
  }

  @override
  Future<Map<String, dynamic>> reprocessDlq({
    required String workspaceId,
    required String dlqId,
    required Map<String, dynamic> patch,
    String? note,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.reprocessDlq(dlqId, patch, note: note);
  }

  @override
  Future<void> dismissDlq({
    required String workspaceId,
    required String dlqId,
    String? note,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    engine.dismissDlq(dlqId, note: note);
  }

  @override
  Future<List<OutboundWebhookDeliveryModel>> fetchOutboundWebhooks({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.getOutboundWebhooks();
  }

  @override
  Future<Map<String, dynamic>> dispatchOutboundWebhooks({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.dispatchOutboundWebhooks();
  }

  @override
  Future<ReconciliationRunModel> runReconciliation({
    required String workspaceId,
    String? taxpayerId,
    String? periodLabel,
    String? erpControlRaw,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.runReconciliation(
      taxpayerId: taxpayerId,
      periodLabel: periodLabel,
      erpControlRaw: erpControlRaw,
    );
  }

  @override
  Future<List<ReconciliationRunModel>> fetchReconciliations({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.getReconciliationRuns();
  }

  @override
  Future<List<CompliancePermitModel>> fetchPermits({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.getPermits();
  }

  @override
  Future<CompliancePermitModel> upsertPermit({
    required String workspaceId,
    required Map<String, dynamic> body,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.upsertPermit(body);
  }

  @override
  Future<List<KeyHistoryEntryModel>> fetchKeyHistory({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.getKeyHistory();
  }

  @override
  Future<List<ComplianceAlertModel>> fetchAlerts({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.getAlerts();
  }

  @override
  Future<void> resolveAlert({
    required String workspaceId,
    required String alertId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    engine.resolveAlert(alertId);
  }

  // Gene - Dec, 30, 2026: fake Supabase transport implementations for Task 7A parity
  @override
  Future<InvoiceSettlementRecord> recordInvoiceSettlement({
    required String workspaceId,
    required String invoiceId,
    required String settlementDate,
    required double amountSettledPhp,
    double cwt2307Amt = 0.0,
    String settlementCurrency = 'PHP',
    double settlementFxRate = 1.0,
    double? arClearedPhp,
    String paymentMethod = 'BANK_TRANSFER',
    String referenceNo = '',
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.recordInvoiceSettlement(
      invoiceId: invoiceId,
      settlementDate: settlementDate,
      amountSettledPhp: amountSettledPhp,
      cwt2307Amt: cwt2307Amt,
      settlementCurrency: settlementCurrency,
      settlementFxRate: settlementFxRate,
      arClearedPhp: arClearedPhp,
      paymentMethod: paymentMethod,
      referenceNo: referenceNo,
    );
  }

  @override
  Future<List<InvoiceSettlementRecord>> listSettlements({
    required String workspaceId,
    String? taxpayerId,
    String? invoiceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.listSettlements(taxpayerId: taxpayerId, invoiceId: invoiceId);
  }

  @override
  Future<CasJournalEntry> postManualJournalEntry({
    required String workspaceId,
    required String taxpayerId,
    String branchCd = '0000',
    required String entryDate,
    required String referenceNo,
    required String particulars,
    String counterpartyName = 'Internal Adjustment',
    String? counterpartyTin,
    required List<ManualJournalLineInput> lines,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.postManualJournalEntry(
      taxpayerId: taxpayerId,
      branchCd: branchCd,
      entryDate: entryDate,
      referenceNo: referenceNo,
      particulars: particulars,
      counterpartyName: counterpartyName,
      counterpartyTin: counterpartyTin,
      lines: lines,
    );
  }

  @override
  Future<AgingReportResult> fetchAgingReport({
    required String workspaceId,
    required String taxpayerId,
    String direction = 'SALES',
    String? asOfDate,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.generateAgingReport(
      taxpayerId: taxpayerId,
      direction: direction,
      asOfDate: asOfDate,
    );
  }

  @override
  Future<List<ChartOfAccountItem>> fetchChartOfAccounts({
    required String workspaceId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.listChartOfAccounts();
  }

  @override
  Future<ChartOfAccountItem> upsertCustomAccount({
    required String workspaceId,
    required String code,
    required String name,
    required String category,
    String? normalBalance,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.upsertCustomAccount(
      code: code,
      name: name,
      category: category,
      normalBalance: normalBalance,
    );
  }

  @override
  Future<List<FiscalPeriodLockRecord>> fetchFiscalPeriodLocks({
    required String workspaceId,
    String? taxpayerId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.listFiscalPeriodLocks(taxpayerId: taxpayerId);
  }

  @override
  Future<FiscalPeriodLockRecord> closeFiscalPeriod({
    required String workspaceId,
    required String taxpayerId,
    required String periodYm,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.closeFiscalPeriod(taxpayerId: taxpayerId, periodYm: periodYm);
  }

  @override
  Future<FiscalPeriodLockRecord> unlockFiscalPeriod({
    required String workspaceId,
    required String taxpayerId,
    required String periodYm,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.unlockFiscalPeriod(
      taxpayerId: taxpayerId,
      periodYm: periodYm,
    );
  }

  @override
  Future<Form2306CertificateResult> generateForm2306({
    required String workspaceId,
    required String taxpayerId,
    required String period,
    String? supplierTin,
    bool archiveToStorage = false,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    lastArchiveToStorage = archiveToStorage;
    return engine.generateForm2306(
      taxpayerId: taxpayerId,
      period: period,
      supplierTin: supplierTin,
    );
  }

  @override
  Future<Annual1604ReturnResult> generateAnnual1604Return({
    required String workspaceId,
    required String taxpayerId,
    required String formCode,
    required int taxYear,
    bool archiveToStorage = false,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    lastArchiveToStorage = archiveToStorage;
    return engine.generateAnnual1604Return(
      taxpayerId: taxpayerId,
      formCode: formCode,
      taxYear: taxYear,
    );
  }

  @override
  Future<CasAnnexReadinessReport> evaluateCasAnnexReadiness({
    required String workspaceId,
    required String taxpayerId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.evaluateCasAnnexReadiness(taxpayerId: taxpayerId);
  }

  @override
  Future<Map<String, dynamic>> archiveBinaryPdfToStorage({
    required String workspaceId,
    required String filename,
    required Uint8List pdfBytes,
    String? taxpayerId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    lastArchiveToStorage = true;
    return {
      'archived': true,
      'path': '$workspaceId/${taxpayerId ?? 'tp'}/$filename',
      'bytes': pdfBytes.length,
    };
  }

  @override
  Future<List<ProductCatalogItemModel>> fetchProductCatalog({
    required String workspaceId,
    bool activeOnly = false,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.listProductCatalog(activeOnly: activeOnly);
  }

  @override
  Future<ProductCatalogItemModel> upsertProductCatalogItem({
    required String workspaceId,
    String? id,
    required String itemCode,
    required String itemName,
    String unit = 'UNIT',
    required double unitPrice,
    String currencyCode = 'PHP',
    bool priceIncludesVat = false,
    String taxClassification = 'VATABLE',
    String? defaultAtcCode,
    String category = 'GOODS',
    bool isActive = true,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.upsertProductCatalogItem(
      id: id,
      itemCode: itemCode,
      itemName: itemName,
      unit: unit,
      unitPrice: unitPrice,
      currencyCode: currencyCode,
      priceIncludesVat: priceIncludesVat,
      taxClassification: taxClassification,
      defaultAtcCode: defaultAtcCode,
      category: category,
      isActive: isActive,
    );
  }

  @override
  Future<bool> deleteProductCatalogItem({
    required String workspaceId,
    required String id,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.deleteProductCatalogItem(id);
  }

  @override
  Future<Map<String, dynamic>> pullErpInvoices({
    required String workspaceId,
    required String connectionId,
    String? taxpayerId,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.pullErpInvoices(
      connectionId: connectionId,
      taxpayerId: taxpayerId,
    );
  }

  @override
  Future<ErpConnectionModel> recordAgentHeartbeat({
    required String workspaceId,
    String? connectionId,
    int pendingFiles = 0,
    String? agentVersion,
  }) async {
    lastWorkspaceIdSeen = workspaceId;
    return engine.recordAgentHeartbeat(
      connectionId: connectionId,
      pendingFiles: pendingFiles,
      agentVersion: agentVersion,
    );
  }
}

void main() {
  test('EisUserRole enforces least-privilege RBAC matrix for all 5 roles', () {
    expect(EisUserRole.admin.canManageMembers, isTrue);
    expect(EisUserRole.admin.canRotateKeys, isTrue);
    expect(EisUserRole.admin.canIssueInvoice, isTrue);

    expect(EisUserRole.accountant.canIssueInvoice, isTrue);
    expect(EisUserRole.accountant.canManageTaxpayers, isTrue);
    expect(EisUserRole.accountant.canExportReports, isTrue);
    expect(EisUserRole.accountant.canRotateKeys, isFalse);
    expect(EisUserRole.accountant.canManageMembers, isFalse);

    expect(EisUserRole.cashier.canIssueInvoice, isTrue);
    expect(EisUserRole.cashier.canManageTaxpayers, isFalse);
    expect(EisUserRole.cashier.canExportReports, isFalse);
    expect(EisUserRole.cashier.canRotateKeys, isFalse);

    expect(EisUserRole.auditor.canExportReports, isTrue);
    expect(EisUserRole.auditor.canIssueInvoice, isFalse);
    expect(EisUserRole.auditor.canManageTaxpayers, isFalse);

    expect(EisUserRole.securityOfficer.canRotateKeys, isTrue);
    expect(EisUserRole.securityOfficer.canManageGateway, isTrue);
    expect(EisUserRole.securityOfficer.canIssueInvoice, isFalse);
    expect(EisUserRole.securityOfficer.canManageMembers, isFalse);
  });

  test(
      'IesApiClient delegates all BIR EIS, CAS, RBAC, and Auth calls in Supabase mode',
      () async {
    final transport = FakeSupabaseEisTransport();
    final api = IesApiClient(
      baseUrl: transport.projectUrl,
      supabaseTransport: transport,
    );

    expect(api.isSupabase, isTrue);
    expect(api.isEmbedded, isFalse);
    expect(api.backendMode, EisBackendMode.supabase);
    expect(api.modeChipLabel, 'Supabase');

    final unauth = await api.refreshSession();
    expect(unauth.isAuthenticated, isFalse);

    await api.signUpWithSupabase(
      email: 'admin@example.com',
      password: 'Password123!',
    );
    final ws = await api.bootstrapSupabaseWorkspace(
      workspaceName: 'Test PH Workspace',
      seedDemo: true,
    );
    expect(ws.workspaceName, 'Test PH Workspace');
    expect(api.activeRole, EisUserRole.admin);

    final taxpayers = await api.fetchTaxpayers();
    expect(taxpayers, isNotEmpty);
    final tpId = taxpayers.first.id;

    final summary = await api.fetchDashboard(taxpayerId: tpId);
    expect(summary.totalInvoices, 5);
    expect(summary.auditChainValid, isTrue);

    final created = await api.createInvoice({
      'taxpayerId': tpId,
      'branchCd': '0000',
      'sourceSystem': 'IES_UI',
      'systemType': 'CAS',
      'docType': '01',
      'transClass': 'B2B',
      'buyerName': 'Sample PH Buyer Corp.',
      'buyerTin': '008999111',
      'items': [
        {
          'itemNm': 'Enterprise Consulting',
          'qty': 1,
          'unitPrice': 10000,
          'taxClassification': 'VATABLE',
          'atcCode': 'WC160',
        },
      ],
    });
    expect(created.status, 'TRANSMITTED');

    final cm = await api.issueCreditMemo(created.id, 'Price Adjustment');
    expect(cm.docType, '03');

    await api.updateGatewayConfig(simulateOutage: true);
    final queued = await api.createInvoice({
      'taxpayerId': tpId,
      'branchCd': '0000',
      'sourceSystem': 'IES_UI',
      'systemType': 'POS',
      'docType': '01',
      'transClass': 'B2C',
      'buyerName': 'Walk-in Customer',
      'items': [
        {'itemNm': 'POS Hardware', 'qty': 1, 'unitPrice': 2000},
      ],
    });
    expect(queued.status, 'QUEUED_RETRY');

    await api.updateGatewayConfig(simulateOutage: false);
    final retryRes = await api.processRetryQueue();
    expect(retryRes['succeeded'], 1);

    final synced = await api.syncConnector(
      'xero',
      {
        'InvoiceID': 'xero-sb-1',
        'InvoiceNumber': 'XERO-SB-1',
        'Type': 'ACCREC',
        'Status': 'AUTHORISED',
        'Contact': {'Name': 'Xero Buyer', 'TaxNumber': '007111222'},
        'LineItems': [
          {'Description': 'Service', 'Quantity': 1, 'UnitAmount': 5000},
        ],
      },
      taxpayerId: tpId,
    );
    expect(synced.sourceSystem, 'XERO');

    final csvCount = await api.importCsvBatch(
      'CompInvoiceId,BuyerName,BuyerTin,DocType,TransClass,ItemNm,Qty,UnitPrice,TaxClassification,AtcCode\n'
      'CSV-SB-1,Manila Client,006111222,01,B2B,Paper Roll,2,500,VATABLE,WC158',
      taxpayerId: tpId,
    );
    expect(csvCount, 1);

    final invoices = await api.fetchInvoices(taxpayerId: tpId);
    expect(invoices.length, 10);

    final cas = await api.fetchCasBooks(taxpayerId: tpId);
    expect(cas.isBalanced, isTrue);

    final slsp = await api.fetchSlsp(taxpayerId: tpId, kind: 'SALES');
    expect(slsp.datContent, contains('H,S'));

    final sawt = await api.fetchWithholdingDat(taxpayerId: tpId, kind: 'SAWT');
    expect(sawt.datContent, contains('HSAWT'));

    final f2307 = await api.fetchForm2307(created.id);
    expect(f2307['referenceInvoice'], created.compInvoiceId);

    final audit = await api.fetchAuditTrail();
    expect(audit.valid, isTrue);

    await api.registerTaxpayer({
      'tin': '009888777',
      'taxType': 'VAT',
      'registeredName': 'Second PH Corp',
      'businessName': 'Second PH',
      'email': 'tax@secondph.example',
    });
    expect((await api.fetchTaxpayers()).length, 2);

    await api.rotateTaxpayerKeys(tpId);
    expect(transport.lastRotatedTaxpayerId, tpId);

    final addedMember = await api.upsertWorkspaceMember(
      email: 'cashier@example.com',
      role: EisUserRole.cashier,
    );
    expect(addedMember.role, EisUserRole.cashier);
    expect((await api.fetchWorkspaceMembers()).length, 2);

    final whKey = await api.createWebhookKey(
      connector: 'xero',
      label: 'Xero Live Webhook',
    );
    expect(whKey['connector'], 'xero');

    // Gene - Dec, 4, 2026: verify desktop bridge sync, webhook listing, and key revocation
    final desktopSynced = await api.syncConnector(
      'generic_pos',
      {
        'externalRefId': 'qb-dt-901',
        'compInvoiceId': 'QB-DT-901',
        'buyerName': 'Makati Desktop Client',
        'buyerTin': '007555444',
        'items': [
          {
            'itemNm': 'POS Sync Test',
            'qty': 1,
            'unitPrice': 3000,
            'taxClassification': 'VATABLE',
          },
        ],
      },
      taxpayerId: tpId,
    );
    expect(desktopSynced.sourceSystem, 'DESKTOP_BRIDGE');

    final keysBefore = await api.listWebhookKeys();
    expect(keysBefore, hasLength(1));
    expect(keysBefore.first['isActive'], isTrue);

    await api.revokeWebhookKey(keysBefore.first['id'].toString());
    final keysAfter = await api.listWebhookKeys();
    expect(keysAfter.first['isActive'], isFalse);

    await api.signOutSupabase();
    expect(api.sessionState.isAuthenticated, isFalse);
  });

  // Gene - Dec, 4, 2026: verify generic_pos desktop bridge payload in local embedded mode
  test('IesApiClient supports generic_pos desktop payloads in embedded mode', () async {
    final api = IesApiClient();
    final tps = await api.fetchTaxpayers();
    final rec = await api.syncConnector(
      'generic_pos',
      {
        'compInvoiceId': 'LOCAL-DT-1',
        'buyerName': 'Local Desktop Buyer',
        'buyerTin': '006111222',
        'items': [
          {
            'itemNm': 'Accounting Bridge Fee',
            'qty': 1,
            'unitPrice': 2500,
            'taxClassification': 'VATABLE',
          },
        ],
      },
      taxpayerId: tps.first.id,
    );
    expect(rec.sourceSystem, 'DESKTOP_BRIDGE');
    expect(rec.status, 'TRANSMITTED');
  });

  testWidgets(
      'Supabase mode shows Auth screen when unauthenticated, signs into workspace, and signs out cleanly',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final transport = FakeSupabaseEisTransport();
    final api = IesApiClient(
      baseUrl: transport.projectUrl,
      supabaseTransport: transport,
    );

    await tester.pumpWidget(IesApp(apiClient: api));
    await tester.pumpAndSettle();

    expect(find.byType(SupabaseAuthScreen), findsOneWidget);
    expect(find.text('Sign In to Workspace'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Work Email'),
      'admin@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'Password123!',
    );
    await tester.tap(find.text('Sign In to Workspace'));
    await tester.pumpAndSettle();

    expect(find.byType(SupabaseAuthScreen), findsNothing);
    expect(find.text('Supabase'), findsOneWidget);
    expect(find.text('Admin'), findsOneWidget);
    expect(find.text('5 / 5'), findsOneWidget);

    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Workspace •'), findsOneWidget);

    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();
    expect(find.byType(SupabaseAuthScreen), findsOneWidget);
  });

  // Gene - Dec, 4, 2026: verify cloudOnly lock hides local/backend switchers and fails fast if unconfigured
  testWidgets(
      'cloudOnly mode locks UI to Cloud EIS and shows config error when Supabase env is missing',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final transport = FakeSupabaseEisTransport();
    final api = IesApiClient(
      baseUrl: transport.projectUrl,
      supabaseTransport: transport,
    );

    await tester.pumpWidget(IesApp(apiClient: api, cloudOnly: true));
    await tester.pumpAndSettle();

    expect(find.byType(SupabaseAuthScreen), findsOneWidget);
    expect(find.text('Use Local Engine'), findsNothing);
    expect(find.text('Backend Settings'), findsNothing);
    expect(find.text('Cloud EIS'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Work Email'),
      'admin@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'Password123!',
    );
    await tester.tap(find.text('Sign In to Workspace'));
    await tester.pumpAndSettle();

    expect(find.text('Cloud EIS'), findsOneWidget);
    expect(find.text('Supabase'), findsNothing);

    await tester.pumpWidget(IesApp(apiClient: IesApiClient(), cloudOnly: true));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY'),
      findsOneWidget,
    );
    expect(find.text('Backend Mode'), findsNothing);
  });

  // Gene - Dec, 4, 2026: verify LiveSupabaseEisTransport recovers valid sessions and clears bad or signed-out state
  test(
      'LiveSupabaseEisTransport restores valid persisted session and clears corrupt/signed-out storage',
      () async {
    final storage = _MemoryLocalStorage();
    final futureEpoch =
        DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/
            1000;
    storage.stored = jsonEncode({
      'access_token': 'header.payload.signature',
      'token_type': 'bearer',
      'expires_in': 7200,
      'expires_at': futureEpoch,
      'refresh_token': 'test-refresh-token',
      'user': {
        'id': 'user-cloud-1',
        'aud': 'authenticated',
        'role': 'authenticated',
        'email': 'accountant@example.com',
        'app_metadata': {},
        'user_metadata': {},
        'created_at': '2026-12-04T00:00:00Z',
      },
    });

    final mockClient = SupabaseClient(
      'https://example.supabase.co',
      'sb_publishable_test',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/functions/v1/eis-workspace')) {
          return http.Response(
            jsonEncode({
              'userId': 'user-cloud-1',
              'email': 'accountant@example.com',
              'workspaces': [
                {
                  'workspaceId': '11111111-1111-1111-1111-111111111111',
                  'workspaceCode': 'WS-CLOUD-01',
                  'workspaceName': 'Sample Cloud Hub',
                  'role': 'admin',
                  'email': 'accountant@example.com',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('/auth/v1/logout')) {
          return http.Response('', 204);
        }
        return http.Response('{}', 200);
      }),
    );

    final transport = LiveSupabaseEisTransport(
      url: 'https://example.supabase.co',
      publishableKey: 'sb_publishable_test',
      client: mockClient,
      localStorage: storage,
    );

    final restored = await transport.getSessionState();
    expect(restored.isAuthenticated, isTrue);
    expect(restored.email, 'accountant@example.com');
    expect(restored.workspaces.single.workspaceName, 'Sample Cloud Hub');

    await transport.signOut();
    expect(storage.stored, isNull);
    await transport.dispose();

    final corruptStorage = _MemoryLocalStorage()..stored = '{not-valid-json';
    final client2 = SupabaseClient(
      'https://example.supabase.co',
      'sb_publishable_test',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((_) async => http.Response('{}', 200)),
    );
    final transport2 = LiveSupabaseEisTransport(
      url: 'https://example.supabase.co',
      publishableKey: 'sb_publishable_test',
      client: client2,
      localStorage: corruptStorage,
    );
    final unauth = await transport2.getSessionState();
    expect(unauth.isAuthenticated, isFalse);
    expect(corruptStorage.stored, isNull);
    await transport2.dispose();
  });

  // Gene - Dec, 5, 2026: verify IesApiClient middleware ops and Debit Memo in Supabase mode
  test(
      'IesApiClient executes middleware connections, DLQ, reconciliation, permits, key history, and debit memo in Supabase mode',
      () async {
    final transport = FakeSupabaseEisTransport();
    final api = IesApiClient(
      baseUrl: transport.projectUrl,
      supabaseTransport: transport,
    );
    await api.signInWithSupabase(
      email: 'ops@example.ph',
      password: 'Password123',
    );
    await api.bootstrapSupabaseWorkspace(
      workspaceName: 'PH Middleware Demo',
      seedDemo: true,
    );

    final conns = await api.fetchErpConnections();
    expect(conns.any((c) => c.connector == 'sap_b1'), isTrue);
    expect(conns.any((c) => c.connector == 'qne'), isTrue);

    final updatedConn = await api.upsertErpConnection({
      'id': conns.first.id,
      'connector': conns.first.connector,
      'displayName': 'SAP B1 Service Layer Prod',
      'outboundWebhookUrl': 'https://erp.example.ph/hooks/sap',
      'requireHmac': true,
    });
    expect(updatedConn.requireHmac, isTrue);

    final sapInv = await api.syncConnector('sap_b1', {
      'DocEntry': 8801,
      'DocNum': 20268801,
      'ObjType': '13',
      'CardName': 'Cebu Industrial Corp',
      'FederalTaxID': '007445566',
      'DocumentLines': [
        {
          'ItemDescription': 'ERP License',
          'Quantity': 1,
          'Price': 20000,
          'TaxCode': 'OVAT',
        },
      ],
    });
    expect(sapInv.status, 'TRANSMITTED');

    final dm = await api.issueDebitMemo(sapInv.id, 'Freight surcharge');
    expect(dm.docType, '04');
    expect(dm.correctionCd, '02');

    final dlqBefore = await api.fetchDlqEntries();
    final openItem = dlqBefore.where((d) => d.status == 'OPEN').first;
    final repRes = await api.reprocessDlq(
      openItem.id,
      {'buyerTin': '004223344'},
      note: 'Updated buyer TIN',
    );
    expect(repRes['status'], 'REPROCESSED');

    final hookRes = await api.dispatchOutboundWebhooks();
    expect((hookRes['attempted'] as num) >= 0, isTrue);

    final recon = await api.runReconciliation();
    expect(recon.birTransmittedCount >= 5, isTrue);

    final permit = await api.upsertPermit({
      'permitType': 'ESP_RMC110',
      'permitNumber': 'ESP-2026-9999',
      'rdoCode': '044',
    });
    expect(permit.permitNumber, 'ESP-2026-9999');

    final keys = await api.fetchKeyHistory();
    expect(keys, isNotEmpty);
  });

  // Gene - Dec, 5, 2026: verify signup password rules, reset flow, lockout, TOTP 2FA lifecycle, global sign-out, and idle lock
  testWidgets(
      'Auth screen enforces signup password rules, confirm match, reset flow, and failed-login lockout',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final transport = FakeSupabaseEisTransport();
    final api = IesApiClient(
      baseUrl: transport.projectUrl,
      supabaseTransport: transport,
    );

    await tester.pumpWidget(IesApp(apiClient: api));
    await tester.pumpAndSettle();

    // 1. Signup validation: weak password & mismatch check
    await tester.tap(find.text('Create Account'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Work Email'),
      'newuser@example.ph',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'weak',
    );
    await tester.tap(find.text('Sign Up & Initialize Workspace'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('at least 10 characters with uppercase, lowercase, and a digit'),
      findsOneWidget,
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'StrongPass123!',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Confirm Password'),
      'DifferentPass123!',
    );
    await tester.tap(find.text('Sign Up & Initialize Workspace'));
    await tester.pumpAndSettle();
    expect(find.text('Passwords do not match.'), findsOneWidget);

    // 2. Non-enumerating Forgot Password flow
    await tester.tap(find.text('Sign In'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send Reset Link'));
    await tester.pumpAndSettle();
    expect(transport.lastResetEmailSent, 'newuser@example.ph');
    expect(
      find.textContaining('If an account exists for newuser@example.ph'),
      findsOneWidget,
    );

    // 3. Consecutive failed sign-ins trigger client cooldown lockout
    await tester.tap(find.text('Back to Sign In'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'WrongPass999',
    );
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.text('Sign In to Workspace'));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('Locked ('), findsOneWidget);

    // Unmount tree so periodic cooldown timer cancels cleanly on dispose.
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'Enforces TOTP 2FA AAL2 enrollment, challenge on re-login, and global sign-out',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final transport = FakeSupabaseEisTransport();
    final api = IesApiClient(
      baseUrl: transport.projectUrl,
      supabaseTransport: transport,
    );

    await tester.pumpWidget(IesApp(apiClient: api));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Work Email'),
      'admin@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'Password123!',
    );
    await tester.tap(find.text('Sign In to Workspace'));
    await tester.pumpAndSettle();

    // Open Workspace & Security dialog -> enroll TOTP 2FA
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(find.text('AAL1 - Password Only'), findsOneWidget);

    await tester.tap(find.text('Enable 2FA (TOTP)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('JBSWY3DPEHPK3PXP'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, '6-Digit TOTP Code'),
      '123456',
    );
    await tester.tap(find.text('Confirm 2FA'));
    await tester.pumpAndSettle();
    expect(find.text('AAL2 - 2FA Verified'), findsOneWidget);
    expect(
      transport.loggedAuthEvents.any((e) => e.startsWith('MFA_ENROLLED')),
      isTrue,
    );

    // Sign out locally then sign back in -> blocked on 2FA Challenge
    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();
    expect(find.byType(SupabaseAuthScreen), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Work Email'),
      'admin@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'Password123!',
    );
    await tester.tap(find.text('Sign In to Workspace'));
    await tester.pumpAndSettle();

    expect(find.text('Two-Factor Authentication'), findsOneWidget);
    expect(find.text('Verify & Continue'), findsOneWidget);

    // Wrong 2FA code stays on challenge screen
    await tester.enterText(
      find.widgetWithText(TextField, '6-Digit Authenticator Code'),
      '000000',
    );
    await tester.tap(find.text('Verify & Continue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Invalid authenticator code.'), findsOneWidget);
    expect(find.text('Verify & Continue'), findsOneWidget);

    // Valid TOTP code unlocks workspace
    await tester.enterText(
      find.widgetWithText(TextField, '6-Digit Authenticator Code'),
      '123456',
    );
    await tester.tap(find.text('Verify & Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(SupabaseAuthScreen), findsNothing);
    expect(find.text('5 / 5'), findsOneWidget);

    // Sign Out All Devices triggers global scope sign-out
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign Out All Devices'));
    await tester.pumpAndSettle();
    expect(transport.lastSignOutGlobalScope, isTrue);
    expect(find.byType(SupabaseAuthScreen), findsOneWidget);
  });

  testWidgets('Auto-locks authenticated Supabase session on idle timeout',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final transport = FakeSupabaseEisTransport();
    final api = IesApiClient(
      baseUrl: transport.projectUrl,
      supabaseTransport: transport,
    );

    await tester.pumpWidget(
      IesApp(
        apiClient: api,
        idleTimeout: const Duration(seconds: 2),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Work Email'),
      'admin@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'Password123!',
    );
    await tester.tap(find.text('Sign In to Workspace'));
    await tester.pumpAndSettle();
    expect(find.text('5 / 5'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(find.byType(SupabaseAuthScreen), findsOneWidget);
    expect(find.text('Signed out due to inactivity.'), findsOneWidget);
  });

  // Gene - Dec, 24, 2026: reject plaintext remote URLs and server-side keys in client config
  test('LiveSupabaseEisTransport.validateClientConfig enforces HTTPS and blocks secret keys', () {
    expect(
      () => LiveSupabaseEisTransport.validateClientConfig(
        url: 'https://example.supabase.co',
        publishableKey: 'sb_publishable_test',
      ),
      returnsNormally,
    );
    expect(
      () => LiveSupabaseEisTransport.validateClientConfig(
        url: 'http://127.0.0.1:54321',
        publishableKey: 'sb_publishable_test',
      ),
      returnsNormally,
    );
    expect(
      () => buildSupabaseApiClient(
        'http://example.supabase.co',
        'sb_publishable_test',
      ),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => buildSupabaseApiClient(
        'https://example.supabase.co',
        'sb_secret_example_key',
      ),
      throwsA(isA<ArgumentError>()),
    );

    final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}')).replaceAll('=', '');
    final payload = base64Url.encode(utf8.encode('{"role":"service_role"}')).replaceAll('=', '');
    final syntheticServiceJwt = '$header.$payload.sig';
    expect(
      () => buildSupabaseApiClient(
        'https://example.supabase.co',
        syntheticServiceJwt,
      ),
      throwsA(isA<ArgumentError>()),
    );
  });

  // Gene - Dec, 30, 2026: verify enterprise accounting, FX, returns, catalog, 3-way recon, and ERP pull parity across Supabase and Embedded modes
  test(
      'IesApiClient routes settlements, aging, COA, period close, 2306/1604/Annex, catalog, 3-way recon, and ERP pull in Supabase and Embedded modes',
      () async {
    Future<void> runParityScenario(IesApiClient api, {required bool isSupabaseMode}) async {
      if (isSupabaseMode) {
        await api.signInWithSupabase(
          email: 'admin@example.com',
          password: 'Password123!',
        );
        await api.bootstrapSupabaseWorkspace(
          workspaceName: 'Enterprise Parity Workspace',
          seedDemo: true,
        );
      }

      final taxpayers = await api.fetchTaxpayers();
      expect(taxpayers, isNotEmpty);
      final tpId = taxpayers.first.id;

      // 1. Custom COA + Manual GJ
      final customAcct = await api.upsertCustomAccount(
        code: '6200',
        name: 'Cloud Hosting Fee',
        category: 'EXPENSE',
      );
      expect(customAcct.code, '6200');
      final coa = await api.fetchChartOfAccounts();
      expect(coa.any((a) => a.code == '6200'), isTrue);
      expect(coa.any((a) => a.code == '2130'), isTrue);

      final gj = await api.postManualJournalEntry(
        taxpayerId: tpId,
        entryDate: '2026-10-20',
        referenceNo: 'GJ-PARITY-01',
        particulars: 'Cloud hosting accrual',
        lines: const [
          ManualJournalLineInput(accountCode: '6200', debit: 1500),
          ManualJournalLineInput(accountCode: '1010', credit: 1500),
        ],
      );
      expect(gj.bookType, 'GJ');
      expect(gj.totalDebit, 1500);

      // 2. FX invoice + Settlement + Aging
      final fxSale = await api.submitInvoice(
        {
          'taxpayerId': tpId,
          'branchCd': '0000',
          'sourceSystem': 'IES_UI',
          'systemType': 'CAS',
          'docType': '01',
          'transClass': 'B2B',
          'issueDtm': '2026-10-10T10:00:00',
          'buyerName': 'USD Export Client',
          'buyerTin': '008555444',
          'items': const [
            {
              'itemNm': 'BPO Engineering',
              'qty': 1,
              'unitPrice': 100,
              'taxClassification': 'ZERO_RATED',
            },
          ],
        },
        curCd: 'USD',
        fxRate: 58.0,
        dueDate: '2026-10-20',
      );
      expect(fxSale.summary.totalAmountDue, closeTo(5800.0, 0.01));

      final agingBefore = await api.fetchAgingReport(
        taxpayerId: tpId,
        direction: 'SALES',
        asOfDate: '2026-11-10',
      );
      expect(
        agingBefore.items.any((i) => i.invoiceId == fxSale.id),
        isTrue,
      );

      final stl = await api.recordInvoiceSettlement(
        invoiceId: fxSale.id,
        settlementDate: '2026-10-25',
        amountSettledPhp: 5900.0,
        settlementCurrency: 'USD',
        settlementFxRate: 59.0,
        paymentMethod: 'BANK_TRANSFER',
        referenceNo: 'OR-FX-1',
      );
      expect(stl.realizedFxVariancePhp, closeTo(100.0, 0.01));
      final settledList = await api.listSettlements(invoiceId: fxSale.id);
      expect(settledList, hasLength(1));

      // 3. Period close & unlock
      final closed = await api.closeFiscalPeriod(
        taxpayerId: tpId,
        periodYm: '2026-10',
      );
      expect(closed.isLocked, isTrue);
      final locks = await api.fetchFiscalPeriodLocks(taxpayerId: tpId);
      expect(locks.any((l) => l.periodYm == '2026-10' && l.isLocked), isTrue);

      final unlocked = await api.unlockFiscalPeriod(
        taxpayerId: tpId,
        periodYm: '2026-10',
      );
      expect(unlocked.isLocked, isFalse);

      // 4. Form 2306 (FWT), Annual 1604-E / 1604-F, CAS Annex A-F, Archive PDF
      await api.submitInvoice({
        'taxpayerId': tpId,
        'branchCd': '0000',
        'sourceSystem': 'IES_UI',
        'systemType': 'CAS',
        'docType': '02',
        'transClass': 'B2B',
        'direction': 'PURCHASE',
        'issueDtm': '2026-11-05T10:00:00',
        'buyerName': 'Global Royalty Licensor',
        'buyerTin': '008222333',
        'items': const [
          {
            'itemNm': 'Software Royalty',
            'qty': 1,
            'unitPrice': 10000,
            'taxClassification': 'VAT_EXEMPT',
            'atcCode': 'WC260',
          },
        ],
      });

      final f2306 = await api.generateForm2306(
        taxpayerId: tpId,
        period: '2026Q4',
        archiveToStorage: true,
      );
      expect(f2306.totalFinalTaxWithheld, closeTo(2000.0, 0.01));

      final r1604e = await api.generateAnnual1604Return(
        taxpayerId: tpId,
        formCode: '1604-E',
        taxYear: 2026,
      );
      expect(r1604e.datContent, contains('H1604E'));

      final r1604f = await api.generateAnnual1604Return(
        taxpayerId: tpId,
        formCode: '1604-F',
        taxYear: 2026,
      );
      expect(r1604f.datContent, contains('H1604F'));
      expect(r1604f.totalTaxWithheld, closeTo(2000.0, 0.01));

      final annex = await api.evaluateCasAnnexReadiness(taxpayerId: tpId);
      expect(annex.maxScore, 7);

      final archived = await api.archiveBinaryPdfToStorage(
        filename: 'BIR-1604F-009123456-2026.pdf',
        pdfBytes: Uint8List.fromList(utf8.encode('%PDF-1.4\n%%EOF\n')),
        taxpayerId: tpId,
      );
      expect(archived['bytes'], greaterThan(8));

      // 5. SKU Catalog CRUD
      final seededCatalog = await api.fetchProductCatalog();
      expect(seededCatalog.length, greaterThanOrEqualTo(5));
      final addedSku = await api.upsertProductCatalogItem(
        itemCode: 'SKU-PARITY-99',
        itemName: 'Parity Test SKU',
        unitPrice: 2500.0,
        category: 'SERVICES',
      );
      expect(addedSku.itemCode, 'SKU-PARITY-99');
      expect(await api.deleteProductCatalogItem(addedSku.id), isTrue);

      // 6. 3-way ERP CSV Recon + ERP Pull
      final recon = await api.runReconciliation(
        taxpayerId: tpId,
        periodLabel: '202611',
        erpControlRaw:
            'comp_invoice_id,issuedtm,net,vat,total,curcd\n'
            'SI-ERP-ONLY,2026-11-05,1000.00,120.00,1120.00,PHP',
      );
      expect(recon.erpControlCount, 1);
      expect(
        recon.exceptions.any((e) => e.category == 'MISSING_IN_EIS'),
        isTrue,
      );

      final conns = await api.fetchErpConnections();
      final pullRes = await api.pullErpInvoices(
        connectionId: conns.first.id,
        taxpayerId: tpId,
      );
      expect((pullRes['pulledCount'] as num) >= 1, isTrue);
    }

    // Embedded mode
    await runParityScenario(IesApiClient(), isSupabaseMode: false);

    // Supabase mode via FakeSupabaseEisTransport
    final transport = FakeSupabaseEisTransport();
    final sbApi = IesApiClient(
      baseUrl: transport.projectUrl,
      supabaseTransport: transport,
    );
    await runParityScenario(sbApi, isSupabaseMode: true);
    expect(transport.lastArchiveToStorage, isTrue);
  });

  // Gene - Dec, 30, 2026: verify LiveSupabaseEisTransport sends expected Edge Function actions and payloads
  test('LiveSupabaseEisTransport invokes Task 7A Edge Function actions cleanly', () async {
    final recordedCalls = <(String fn, Map<String, dynamic> body)>[];
    final mockClient = SupabaseClient(
      'https://example.supabase.co',
      'sb_publishable_test',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        final fnName = request.url.path.split('/functions/v1/').last;
        final body = request.body.isNotEmpty
            ? Map<String, dynamic>.from(jsonDecode(request.body) as Map)
            : <String, dynamic>{};
        recordedCalls.add((fnName, body));
        final action = body['action']?.toString() ?? '';
        if (fnName == 'eis-invoices' && action == 'record_settlement') {
          return http.Response(
            jsonEncode({
              'settlement': {
                'id': 'stl-1',
                'taxpayerId': 'tp-1',
                'invoiceId': 'inv-1',
                'eisUniqueId': '20261015EISC202600000001',
                'compInvoiceId': 'SI-0001',
                'direction': 'SALES',
                'settlementDate': '2026-10-20',
                'amountSettledPhp': 1000.0,
                'referenceNo': 'OR-1',
                'casEntryId': 'je-1',
                'createdAt': '2026-10-20T00:00:00Z',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (fnName == 'eis-workspace' && action == 'list_coa') {
          return http.Response(
            jsonEncode({
              'accounts': [
                {
                  'code': '1010',
                  'name': 'Cash on Hand and in Banks',
                  'category': 'ASSET',
                  'normalBalance': 'DEBIT',
                  'isSystem': true,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (fnName == 'eis-reports' && action == 'archive_pdf') {
          return http.Response(
            jsonEncode({'archived': true, 'path': 'ws/tp/doc.pdf', 'bytes': 14}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (fnName == 'eis-middleware' && action == 'pull_erp_invoices') {
          return http.Response(
            jsonEncode({'connectionId': 'con-1', 'pulledCount': 2, 'ingestedCount': 2}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          '{}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );

    final live = LiveSupabaseEisTransport(
      url: 'https://example.supabase.co',
      publishableKey: 'sb_publishable_test',
      client: mockClient,
      localStorage: _MemoryLocalStorage(),
    );

    final stl = await live.recordInvoiceSettlement(
      workspaceId: 'ws-1',
      invoiceId: 'inv-1',
      settlementDate: '2026-10-20',
      amountSettledPhp: 1000.0,
    );
    expect(stl.id, 'stl-1');

    final coa = await live.fetchChartOfAccounts(workspaceId: 'ws-1');
    expect(coa.single.code, '1010');

    final pdfRes = await live.archiveBinaryPdfToStorage(
      workspaceId: 'ws-1',
      filename: 'doc.pdf',
      pdfBytes: Uint8List.fromList(utf8.encode('%PDF-1.4\n%%EOF')),
      taxpayerId: 'tp-1',
    );
    expect(pdfRes['archived'], isTrue);

    final pullRes = await live.pullErpInvoices(
      workspaceId: 'ws-1',
      connectionId: 'con-1',
    );
    expect(pullRes['pulledCount'], 2);

    expect(recordedCalls.map((c) => '${c.$1}:${c.$2['action']}'), [
      'eis-invoices:record_settlement',
      'eis-workspace:list_coa',
      'eis-reports:archive_pdf',
      'eis-middleware:pull_erp_invoices',
    ]);
    await live.dispose();
  });
}

class _MemoryLocalStorage extends LocalStorage {
  String? stored;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => stored != null;

  @override
  Future<String?> accessToken() async => stored;

  @override
  Future<void> removePersistedSession() async => stored = null;

  @override
  Future<void> persistSession(String persistSessionString) async =>
      stored = persistSessionString;
}
