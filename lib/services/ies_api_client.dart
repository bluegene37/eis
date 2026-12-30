// Gene - Nov, 20, 2026: Dual-mode client supporting embedded local pure-Dart BIR EIS/CAS engine (default standalone) and optional Remote REST API / MockClient HTTP transport.
// Gene - Nov, 20, 2026: Extended to 3-mode client supporting Local Embedded Engine, Serverpod RPC (:8080 via eis_client), and Remote REST API (:4000) / MockClient.
// Gene - Nov, 24, 2026: Migrated Serverpod RPC backend mode to Supabase (Auth + PostgREST + Edge Functions) while preserving Local Embedded Engine and Remote REST.

import 'dart:convert';
import 'dart:typed_data';
// import 'package:eis_client/eis_client.dart' as sp;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import '../core/bir/annual_returns_fx_service.dart';
import '../core/bir/bir_eis_schema.dart';
// Gene - Dec, 25, 2026: import Form 2550Q/1601-EQ and RawLineItemInput for partial memos
import '../core/bir/bir_forms_service.dart';
import '../core/bir/cas_books_service.dart';
import '../core/bir/eis_engine_service.dart';
import '../core/bir/eis_local_runtime.dart';
import '../core/bir/erp_connectors_service.dart';
import '../core/bir/period_close_coa_service.dart';
import '../core/bir/persistence/eis_store_persistence.dart';
import '../core/bir/settlement_aging_service.dart';
import '../core/bir/tax_calculator_service.dart';
import '../models/ies_models.dart';
import '../models/middleware_models.dart';
import '../models/workspace_models.dart';
// Gene - Dec, 30, 2026: wire durable offline POS outbox into IesApiClient
import 'offline_pos_outbox_service.dart';
import 'supabase_eis_transport.dart';

// Gene - Nov, 20, 2026: Explicit backend transport selector for Local Embedded, Serverpod RPC, and Remote REST modes.
// enum EisBackendMode { embedded, serverpod, remoteRest }
// Gene - Nov, 24, 2026: Replaced serverpod backend mode with supabase.
enum EisBackendMode { embedded, supabase, remoteRest }

/// Unified client supporting the embedded local pure-Dart BIR EIS/CAS engine
/// by default (standalone mobile/desktop/web), Supabase (Auth + RLS Postgres +
/// Edge Functions), and REST / MockClient HTTP transport.
class IesApiClient {
  final String baseUrl;
  final bool useRemoteRest;
  // final Future<EisEngineService> Function()? _engineProvider;
  // Gene - Nov, 20, 2026: Use public field & initializing formal `this.engineProvider` to satisfy Dart 3.14+ prefer_initializing_formals lint.
  final Future<EisEngineService> Function()? engineProvider;
  // final sp.Client? serverpodClient;
  // Gene - Nov, 24, 2026: Replaced serverpodClient with pluggable Supabase transport and publishable key metadata.
  final EisSupabaseTransport? supabaseTransport;
  final String? supabasePublishableKey;
  final http.Client? _httpClient;
  // Gene - Dec, 30, 2026: store-and-forward offline POS outbox and feature toggle
  final OfflinePosOutboxService outboxService;
  final bool enableOfflineOutbox;
  EisAuthSessionState _sessionState;

  // IesApiClient({
  //   this.baseUrl = 'http://localhost:4000',
  //   this.useRemoteRest = false,
  //   this.engineProvider,
  //   http.Client? client,
  // }) : _httpClient = client;
  // IesApiClient({
  //   this.baseUrl = 'http://localhost:4000',
  //   this.useRemoteRest = false,
  //   this.engineProvider,
  //   this.serverpodClient,
  //   http.Client? client,
  // }) : _httpClient = client;
  /*
  IesApiClient({
    this.baseUrl = 'http://localhost:4000',
    this.useRemoteRest = false,
    this.engineProvider,
    this.supabaseTransport,
    this.supabasePublishableKey,
    EisAuthSessionState? initialSessionState,
    http.Client? client,
  })  : _httpClient = client,
        _sessionState =
            initialSessionState ?? const EisAuthSessionState.unauthenticated();
  */
  IesApiClient({
    this.baseUrl = 'http://localhost:4000',
    this.useRemoteRest = false,
    this.engineProvider,
    this.supabaseTransport,
    this.supabasePublishableKey,
    EisAuthSessionState? initialSessionState,
    http.Client? client,
    OfflinePosOutboxService? outboxService,
    bool? enableOfflineOutbox,
  })  : _httpClient = client,
        outboxService = outboxService ??
            OfflinePosOutboxService(
              persistence:
                  kIsWeb ? createFilePersistence('web://eis_outbox_v2') : null,
            ),
        enableOfflineOutbox = enableOfflineOutbox ??
            (outboxService != null ||
                supabaseTransport != null ||
                useRemoteRest),
        _sessionState =
            initialSessionState ?? const EisAuthSessionState.unauthenticated();

  // bool get isEmbedded => !useRemoteRest && _httpClient == null;
  // Gene - Nov, 20, 2026: Distinguish Serverpod RPC, Embedded Local Engine, and Remote REST transport.
  // bool get isServerpod => serverpodClient != null && _httpClient == null;
  // bool get isEmbedded => !isServerpod && !useRemoteRest && _httpClient == null;
  // EisBackendMode get backendMode => isServerpod
  //     ? EisBackendMode.serverpod
  //     : (isEmbedded ? EisBackendMode.embedded : EisBackendMode.remoteRest);
  // String get modeChipLabel => switch (backendMode) {
  //       EisBackendMode.embedded => 'Local Engine',
  //       EisBackendMode.serverpod => 'Serverpod RPC',
  //       EisBackendMode.remoteRest => 'REST API',
  //     };
  // Gene - Nov, 24, 2026: Distinguish Supabase, Embedded Local Engine, and Remote REST transport.
  bool get isSupabase => supabaseTransport != null && _httpClient == null;

  bool get isEmbedded => !isSupabase && !useRemoteRest && _httpClient == null;

  EisBackendMode get backendMode => isSupabase
      ? EisBackendMode.supabase
      : (isEmbedded ? EisBackendMode.embedded : EisBackendMode.remoteRest);

  String get modeChipLabel => switch (backendMode) {
        EisBackendMode.embedded => 'Local Engine',
        EisBackendMode.supabase => 'Supabase',
        EisBackendMode.remoteRest => 'REST API',
      };

  String get connectionLabel => isEmbedded
      ? 'Local Embedded Engine'
      : (isSupabase ? supabaseTransport!.projectUrl : baseUrl);

  EisAuthSessionState get sessionState => _sessionState;

  WorkspaceMembershipModel? get activeWorkspace => _sessionState.activeWorkspace;

  EisUserRole? get activeRole => _sessionState.activeRole;

  // bool get isAuthenticatedInSupabase =>
  //     !isSupabase || (_sessionState.isAuthenticated && activeWorkspace != null);
  // Gene - Dec, 5, 2026: block shell entry while AAL2 two-factor challenge is pending
  // Gene - Dec, 25, 2026: also hold on auth screen while password recovery link completion is pending
  bool get isAuthenticatedInSupabase =>
      !isSupabase ||
      (_sessionState.isAuthenticated &&
          !_sessionState.mfaRequired &&
          !_sessionState.passwordRecoveryPending &&
          activeWorkspace != null);

  Future<void> dispose() async {
    await supabaseTransport?.dispose();
  }

  String _requireWorkspaceId() {
    final wsId = _sessionState.activeWorkspace?.workspaceId;
    if (wsId == null || wsId.isEmpty) {
      throw StateError(
        'Sign in and select or create a Supabase workspace before accessing EIS data.',
      );
    }
    return wsId;
  }

  Future<EisAuthSessionState> refreshSession({
    String? preferredWorkspaceId,
  }) async {
    if (!isSupabase) {
      return const EisAuthSessionState.unauthenticated();
    }
    _sessionState = await supabaseTransport!.getSessionState(
      preferredWorkspaceId:
          preferredWorkspaceId ?? _sessionState.activeWorkspace?.workspaceId,
    );
    return _sessionState;
  }

  Future<EisAuthSessionState> signInWithSupabase({
    required String email,
    required String password,
  }) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    _sessionState = await supabaseTransport!.signIn(
      email: email,
      password: password,
    );
    return _sessionState;
  }

  Future<EisAuthSessionState> signUpWithSupabase({
    required String email,
    required String password,
  }) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    _sessionState = await supabaseTransport!.signUp(
      email: email,
      password: password,
    );
    return _sessionState;
  }

  /*
  Future<void> signOutSupabase() async {
    if (!isSupabase) return;
    await supabaseTransport!.signOut();
    _sessionState = const EisAuthSessionState.unauthenticated();
  }
  */
  // Gene - Dec, 5, 2026: support global sign-out across devices
  Future<void> signOutSupabase({bool globalScope = false}) async {
    if (!isSupabase) return;
    await supabaseTransport!.signOut(globalScope: globalScope);
    _sessionState = const EisAuthSessionState.unauthenticated();
  }

  Future<WorkspaceMembershipModel> bootstrapSupabaseWorkspace({
    required String workspaceName,
    bool seedDemo = true,
  }) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    final created = await supabaseTransport!.bootstrapWorkspace(
      workspaceName: workspaceName,
      seedDemo: seedDemo,
    );
    _sessionState = await supabaseTransport!.getSessionState(
      preferredWorkspaceId: created.workspaceId,
    );
    return _sessionState.activeWorkspace ?? created;
  }

  // Gene - Dec, 25, 2026: accept a workspace invitation token and refresh active membership
  Future<WorkspaceMembershipModel> acceptSupabaseWorkspaceInvite({
    required String inviteToken,
  }) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    final joined = await supabaseTransport!.acceptWorkspaceInvite(
      inviteToken: inviteToken,
    );
    _sessionState = await supabaseTransport!.getSessionState(
      preferredWorkspaceId: joined.workspaceId,
    );
    return _sessionState.activeWorkspace ?? joined;
  }

  /*
  void setActiveWorkspace(WorkspaceMembershipModel workspace) {
    _sessionState = EisAuthSessionState(
      isAuthenticated: _sessionState.isAuthenticated,
      userId: _sessionState.userId,
      email: _sessionState.email,
      workspaces: _sessionState.workspaces,
      activeWorkspace: workspace,
    );
  }
  */
  // Gene - Dec, 5, 2026: preserve MFA assurance metadata when switching workspace and expose auth security actions
  void setActiveWorkspace(WorkspaceMembershipModel workspace) {
    _sessionState = EisAuthSessionState(
      isAuthenticated: _sessionState.isAuthenticated,
      userId: _sessionState.userId,
      email: _sessionState.email,
      workspaces: _sessionState.workspaces,
      activeWorkspace: workspace,
      mfaRequired: _sessionState.mfaRequired,
      currentAal: _sessionState.currentAal,
      nextAal: _sessionState.nextAal,
      mfaFactors: _sessionState.mfaFactors,
      passwordRecoveryPending: _sessionState.passwordRecoveryPending,
    );
  }

  Future<void> sendPasswordResetEmail({
    required String email,
    String? redirectTo,
  }) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    await supabaseTransport!.sendPasswordResetEmail(
      email: email,
      redirectTo: redirectTo,
    );
  }

  /*
  Future<void> updatePassword({required String newPassword}) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    await supabaseTransport!.updatePassword(newPassword: newPassword);
  }
  */
  // Gene - Dec, 25, 2026: refresh session state after updating password so recovery mode clears
  Future<void> updatePassword({required String newPassword}) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    await supabaseTransport!.updatePassword(newPassword: newPassword);
    _sessionState = await supabaseTransport!.getSessionState(
      preferredWorkspaceId: _sessionState.activeWorkspace?.workspaceId,
    );
  }

  Future<MfaEnrollmentResult> enrollTotpMfa({
    String friendlyName = 'BIR EIS Authenticator',
  }) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    return supabaseTransport!.enrollTotpMfa(friendlyName: friendlyName);
  }

  Future<EisAuthSessionState> verifyTotpMfa({
    required String factorId,
    required String code,
  }) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    _sessionState = await supabaseTransport!.verifyTotpMfa(
      factorId: factorId,
      code: code,
      preferredWorkspaceId: _sessionState.activeWorkspace?.workspaceId,
    );
    return _sessionState;
  }

  Future<void> unenrollMfa({required String factorId}) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    await supabaseTransport!.unenrollMfa(factorId: factorId);
    _sessionState = await supabaseTransport!.getSessionState(
      preferredWorkspaceId: _sessionState.activeWorkspace?.workspaceId,
    );
  }

  Future<void> logAuthEvent(String eventType, {String? details}) async {
    if (!isSupabase) return;
    final wsId = _sessionState.activeWorkspace?.workspaceId;
    if (wsId == null || wsId.isEmpty) return;
    await supabaseTransport!.logAuthEvent(
      workspaceId: wsId,
      eventType: eventType,
      details: details,
    );
  }

  Future<List<WorkspaceMemberRecord>> fetchWorkspaceMembers() async {
    if (!isSupabase) return const [];
    return supabaseTransport!.fetchWorkspaceMembers(
      workspaceId: _requireWorkspaceId(),
    );
  }

  Future<WorkspaceMemberRecord> upsertWorkspaceMember({
    required String email,
    required EisUserRole role,
  }) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    return supabaseTransport!.upsertWorkspaceMember(
      workspaceId: _requireWorkspaceId(),
      email: email,
      role: role,
    );
  }

  /*
  Future<Map<String, dynamic>> createWebhookKey({
    required String connector,
    required String label,
  }) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    return supabaseTransport!.createWebhookKey(
      workspaceId: _requireWorkspaceId(),
      connector: connector,
      label: label,
    );
  }
  */
  // Gene - Dec, 5, 2026: support optional expiry, rate limit, and connection binding on webhook keys
  Future<Map<String, dynamic>> createWebhookKey({
    required String connector,
    required String label,
    int? expiresInDays,
    int? rateLimitPerMin,
    String? connectionId,
  }) async {
    if (!isSupabase) {
      throw StateError('Supabase transport is not active.');
    }
    return supabaseTransport!.createWebhookKey(
      workspaceId: _requireWorkspaceId(),
      connector: connector,
      label: label,
      expiresInDays: expiresInDays,
      rateLimitPerMin: rateLimitPerMin,
      connectionId: connectionId,
    );
  }

  // Gene - Dec, 4, 2026: list and revoke webhook API keys via active Supabase transport
  Future<List<Map<String, dynamic>>> listWebhookKeys() async {
    if (!isSupabase) return const [];
    return supabaseTransport!.listWebhookKeys(
      workspaceId: _requireWorkspaceId(),
    );
  }

  Future<void> revokeWebhookKey(String keyId) async {
    if (!isSupabase) return;
    await supabaseTransport!.revokeWebhookKey(
      workspaceId: _requireWorkspaceId(),
      keyId: keyId,
    );
  }

  Future<EisEngineService> _getEngine() =>
      (engineProvider ?? EisLocalRuntime.getEngine)();

  http.Client get _http => _httpClient ?? http.Client();

  Future<dynamic> _get(String path) async {
    final restBase = baseUrl.endsWith('/api')
        ? baseUrl
        : '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/api';
    final response = await _http.get(Uri.parse('$restBase$path'));
    if (response.statusCode >= 400) {
      throw Exception(
        'GET $path failed (${response.statusCode}): ${response.body}',
      );
    }
    return jsonDecode(response.body);
  }

  /*
  Future<dynamic> _post(String path, Map<String, dynamic> body) async {
    final restBase = baseUrl.endsWith('/api')
        ? baseUrl
        : '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/api';
    final response = await _http.post(
      Uri.parse('$restBase$path'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    final decoded = jsonDecode(response.body);
    if (response.statusCode >= 400 && response.statusCode != 422) {
      throw Exception(
        (decoded is Map && decoded['error'] != null)
            ? decoded['error'].toString()
            : 'POST $path failed (${response.statusCode})',
      );
    }
    return decoded;
  }
  */
  // Gene - Dec, 30, 2026: surface HTTP status on non-JSON 5xx/422 errors so outbox detects 503 vs 422
  Future<dynamic> _post(String path, Map<String, dynamic> body) async {
    final restBase = baseUrl.endsWith('/api')
        ? baseUrl
        : '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/api';
    final response = await _http.post(
      Uri.parse('$restBase$path'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    dynamic decoded;
    if (response.body.trim().isNotEmpty) {
      try {
        decoded = jsonDecode(response.body);
      } on FormatException {
        decoded = null;
      }
    }
    if (response.statusCode >= 400 && response.statusCode != 422) {
      throw Exception(
        (decoded is Map && decoded['error'] != null)
            ? 'HTTP ${response.statusCode}: ${decoded['error']}'
            : 'POST $path failed (HTTP ${response.statusCode}): ${response.body}',
      );
    }
    if (response.statusCode == 422 &&
        decoded is Map &&
        decoded['error'] != null &&
        !decoded.containsKey('payload')) {
      throw Exception('HTTP 422: ${decoded['error']}');
    }
    return decoded ?? <String, dynamic>{};
  }

  Future<DashboardSummaryModel> fetchDashboard({String? taxpayerId}) async {
    // Gene - Nov, 20, 2026: Route through Serverpod RPC when serverpodClient is active.
    // if (isServerpod) {
    //   final raw =
    //       await serverpodClient!.eis.getDashboardSummary(taxpayerId: taxpayerId);
    //   return DashboardSummaryModel.fromJson(
    //     jsonDecode(raw) as Map<String, dynamic>,
    //   );
    // }
    // Gene - Nov, 24, 2026: Route through Supabase transport when Supabase mode is active.
    if (isSupabase) {
      return supabaseTransport!.fetchDashboard(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return DashboardSummaryModel.fromJson(
        engine.getDashboardSummary(taxpayerId),
      );
    }
    final q = taxpayerId != null ? '?taxpayerId=$taxpayerId' : '';
    final json = await _get('/dashboard/summary$q') as Map<String, dynamic>;
    return DashboardSummaryModel.fromJson(json);
  }

  Future<List<TaxpayerProfileModel>> fetchTaxpayers() async {
    // if (isServerpod) {
    //   final raw = await serverpodClient!.eis.getTaxpayers();
    //   final list = jsonDecode(raw) as List<dynamic>;
    //   return list
    //       .map((e) => TaxpayerProfileModel.fromJson(e as Map<String, dynamic>))
    //       .toList();
    // }
    if (isSupabase) {
      return supabaseTransport!.fetchTaxpayers(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return engine
          .getTaxpayers()
          .map(
            (tp) => TaxpayerProfileModel.fromJson(
              tp.toJson(includePrivate: false),
            ),
          )
          .toList();
    }
    final list = await _get('/taxpayers') as List<dynamic>;
    return list
        .map((e) => TaxpayerProfileModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<StoredInvoiceModel>> fetchInvoices({String? taxpayerId}) async {
    // if (isServerpod) {
    //   final raw =
    //       await serverpodClient!.eis.getInvoices(taxpayerId: taxpayerId);
    //   final list = jsonDecode(raw) as List<dynamic>;
    //   return list
    //       .map((e) => StoredInvoiceModel.fromJson(e as Map<String, dynamic>))
    //       .toList();
    // }
    if (isSupabase) {
      return supabaseTransport!.fetchInvoices(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return engine
          .getInvoices(taxpayerId)
          .map((i) => StoredInvoiceModel.fromJson(i.toJson()))
          .toList();
    }
    final q = taxpayerId != null ? '?taxpayerId=$taxpayerId' : '';
    final list = await _get('/invoices$q') as List<dynamic>;
    return list
        .map((e) => StoredInvoiceModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> updateGatewayConfig({String? mode, bool? simulateOutage}) async {
    // if (isServerpod) {
    //   await serverpodClient!.eis.updateGatewayConfig(
    //     mode: mode,
    //     simulateOutage: simulateOutage,
    //   );
    //   return;
    // }
    if (isSupabase) {
      await supabaseTransport!.updateGatewayConfig(
        workspaceId: _requireWorkspaceId(),
        mode: mode,
        simulateOutage: simulateOutage,
      );
      return;
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      engine.setGatewayConfig(mode: mode, simulateOutage: simulateOutage);
      return;
    }
    await _post('/gateway/config', {
      'mode': ?mode,
      'simulateOutage': ?simulateOutage,
    });
  }

  Future<Map<String, dynamic>> processRetryQueue() async {
    // if (isServerpod) {
    //   final raw = await serverpodClient!.eis.processRetryQueue();
    //   return jsonDecode(raw) as Map<String, dynamic>;
    // }
    if (isSupabase) {
      return supabaseTransport!.processRetryQueue(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return await engine.processRetryQueue();
    }
    return await _post('/invoices/retry-queue', {}) as Map<String, dynamic>;
  }

  /*
  Future<StoredInvoiceModel> createInvoice(Map<String, dynamic> payload) async {
    if (isSupabase) {
      return supabaseTransport!.createInvoice(
        workspaceId: _requireWorkspaceId(),
        payload: payload,
      );
    }
  */
  /*
  // Gene - Dec, 25, 2026: forward optional Idempotency-Key header on Supabase invoice creation
  Future<StoredInvoiceModel> createInvoice(
    Map<String, dynamic> payload, {
    String? idempotencyKey,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.createInvoice(
        workspaceId: _requireWorkspaceId(),
        payload: payload,
        idempotencyKey: idempotencyKey,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      final forceInvalid = payload['forceInvalidPayload'] == true;
      final record = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput.fromJson(payload),
        forceInvalidPayload: forceInvalid,
      );
      return StoredInvoiceModel.fromJson(record.toJson());
    }
    final json = await _post('/invoices', payload) as Map<String, dynamic>;
    return StoredInvoiceModel.fromJson(json);
  }
  */
  // Gene - Dec, 30, 2026: queue transient network failures into durable offline POS outbox
  // Gene - Dec, 30, 2026: pass optional curCd, fxRate, and dueDate through submitInvoice/createInvoice
  Map<String, dynamic> _mergeFxAndDueDate(
    Map<String, dynamic> payload, {
    String? curCd,
    double? fxRate,
    String? dueDate,
  }) {
    if (curCd == null && fxRate == null && dueDate == null) return payload;
    return {
      ...payload,
      if (curCd != null && curCd.trim().isNotEmpty) 'curCd': curCd.trim().toUpperCase(),
      'fxRate': ?fxRate,
      if (dueDate != null && dueDate.trim().isNotEmpty) 'dueDate': dueDate.trim(),
    };
  }

  Future<StoredInvoiceModel> submitInvoice(
    Map<String, dynamic> payload, {
    String? idempotencyKey,
    String? curCd,
    double? fxRate,
    String? dueDate,
  }) =>
      createInvoice(
        payload,
        idempotencyKey: idempotencyKey,
        curCd: curCd,
        fxRate: fxRate,
        dueDate: dueDate,
      );

  Future<StoredInvoiceModel> createInvoice(
    Map<String, dynamic> payload, {
    String? idempotencyKey,
    String? curCd,
    double? fxRate,
    String? dueDate,
  }) async {
    final mergedPayload = _mergeFxAndDueDate(
      payload,
      curCd: curCd,
      fxRate: fxRate,
      dueDate: dueDate,
    );
    if (isEmbedded) {
      final engine = await _getEngine();
      final forceInvalid = mergedPayload['forceInvalidPayload'] == true;
      final record = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput.fromJson(mergedPayload),
        forceInvalidPayload: forceInvalid,
      );
      return StoredInvoiceModel.fromJson(record.toJson());
    }

    final trimmedIdem = idempotencyKey?.trim();
    final existingExtRef = mergedPayload['externalRefId']?.toString().trim();
    final existingCompId = mergedPayload['compInvoiceId']?.toString().trim();
    final primaryRef = (trimmedIdem != null && trimmedIdem.isNotEmpty)
        ? trimmedIdem
        : (existingExtRef != null && existingExtRef.isNotEmpty)
            ? existingExtRef
            : (existingCompId != null && existingCompId.isNotEmpty)
                ? existingCompId
                : 'POS-${DateTime.now().microsecondsSinceEpoch}';

    try {
      if (isSupabase) {
        return await supabaseTransport!.createInvoice(
          workspaceId: _requireWorkspaceId(),
          payload: mergedPayload,
          idempotencyKey: idempotencyKey,
        );
      }
      final json = await _post('/invoices', mergedPayload) as Map<String, dynamic>;
      return StoredInvoiceModel.fromJson(json);
    } catch (e) {
      if (!enableOfflineOutbox ||
          !OfflinePosOutboxService.isTransientTransportError(e)) {
        rethrow;
      }

      final workspaceId = isSupabase
          ? (_sessionState.activeWorkspace?.workspaceId ?? 'REMOTE_WORKSPACE')
          : 'REMOTE_REST';
      final taxpayerId = mergedPayload['taxpayerId']?.toString() ?? '';
      final deterministicKey = OfflinePosOutboxService.computeDeterministicKey(
        workspaceId: workspaceId,
        taxpayerId: taxpayerId,
        actionType: 'SUBMIT_INVOICE',
        primaryRef: primaryRef,
      );

      final queuedPayload = Map<String, dynamic>.from(mergedPayload);
      if ((queuedPayload['externalRefId']?.toString().trim() ?? '').isEmpty) {
        queuedPayload['externalRefId'] = deterministicKey;
      }
      if (trimmedIdem != null && trimmedIdem.isNotEmpty) {
        queuedPayload['idempotencyKey'] = trimmedIdem;
      }

      final outboxItem = outboxService.enqueue(
        workspaceId: workspaceId,
        taxpayerId: taxpayerId,
        actionType: 'SUBMIT_INVOICE',
        primaryRef: primaryRef,
        idempotencyKey: deterministicKey,
        payload: queuedPayload,
      );

      return _buildProvisionalOutboxInvoice(
        outboxItem: outboxItem,
        payload: queuedPayload,
      );
    }
  }

  StoredInvoiceModel _buildProvisionalOutboxInvoice({
    required OutboxMutationItem outboxItem,
    required Map<String, dynamic> payload,
  }) {
    final rawItems = ((payload['items'] as List<dynamic>?) ?? const [])
        .whereType<Map>()
        .map((m) => RawLineItemInput.fromJson(Map<String, dynamic>.from(m)))
        .toList();
    final sellerTaxType = payload['sellerTaxType']?.toString() ?? 'VAT';
    final buyerCategory = payload['buyerCategory']?.toString() ?? 'REGULAR';
    final otherChargesAmt = (payload['otherChargesAmt'] as num?)?.toDouble() ?? 0.0;
    final curCd = payload['curCd']?.toString() ?? 'PHP';
    final fxRate = (payload['fxRate'] as num?)?.toDouble() ?? 1.0;

    final calc = calculateInvoiceLinesAndSummary(
      rawItems,
      sellerTaxType,
      buyerCategory: buyerCategory,
      otherChargesAmt: otherChargesAmt,
      curCd: curCd,
      fxRate: fxRate,
    );

    final rawComp = payload['compInvoiceId']?.toString().trim();
    final compInvoiceId =
        (rawComp != null && rawComp.isNotEmpty) ? rawComp : 'POS-${outboxItem.id}';
    final eisUniqueId = 'OFFLINE-$compInvoiceId';
    final nowUtc = DateTime.now().toUtc();
    final issueDtm = payload['issueDtm']?.toString() ??
        nowUtc.toIso8601String().split('.').first;
    final threeDayDeadlineAt =
        nowUtc.add(const Duration(hours: 72)).toIso8601String();

    final summaryJson = calc.summary.toJson();
    final payloadMap = <String, dynamic>{
      'SchemaVer': 'v2.01',
      'SystemType': payload['systemType']?.toString() ?? 'POS',
      'EisUniqueId': eisUniqueId,
      'CompInvoiceId': compInvoiceId,
      'IssueDtm': issueDtm,
      'DocType': payload['docType']?.toString() ?? '01',
      'TransClass': payload['transClass']?.toString() ?? 'B2C',
      'CorrYN': payload['corrYN']?.toString() ?? 'N',
      if (payload['correctionCd'] != null)
        'CorrectionCd': payload['correctionCd'],
      if (payload['refEisUniqueId'] != null)
        'RefEisUniqueId': payload['refEisUniqueId'],
      'Currency': 'PHP',
      if (calc.curCd != 'PHP') 'CurCd': calc.curCd,
      if (calc.curCd != 'PHP') 'FxRate': calc.fxRate,
      if (calc.curCd != 'PHP' && calc.foreignTotalAmountDue != null)
        'ForeignTotalAmountDue': calc.foreignTotalAmountDue,
      'Buyer': {
        'RegNm': payload['buyerName']?.toString() ?? 'Walk-in Customer',
        'TIN': payload['buyerTin'],
        'BranchCd': payload['buyerBranchCd'],
        'BuyerCategory': buyerCategory,
      },
      'ItemList': calc.itemList.map((e) => e.toJson()).toList(),
      'Summary': summaryJson,
    };

    return StoredInvoiceModel(
      id: outboxItem.id,
      taxpayerId: outboxItem.taxpayerId,
      branchCd: payload['branchCd']?.toString() ?? '0000',
      sourceSystem: payload['sourceSystem']?.toString() ?? 'IES_UI',
      direction: payload['direction']?.toString() ?? 'SALES',
      status: 'OFFLINE_OUTBOX',
      retryCount: 0,
      threeDayDeadlineAt: threeDayDeadlineAt,
      payload: payloadMap,
      jwsToken: '',
      aesEnvelope: const {},
      lastReceipt: {
        'ackCode': 'OFFLINE_OUTBOX',
        'accepted': false,
        'message': 'Queued in offline POS outbox (${outboxItem.id})',
        'outboxId': outboxItem.id,
        'idempotencyKey': outboxItem.idempotencyKey,
      },
      summary: BirSummaryModel.fromJson(summaryJson),
    );
  }

  String? get _activeOutboxWorkspaceFilter =>
      isSupabase ? _sessionState.activeWorkspace?.workspaceId : null;

  int get pendingOutboxCount =>
      outboxService.pendingCount(workspaceId: _activeOutboxWorkspaceFilter);

  int get quarantinedOutboxCount =>
      outboxService.quarantinedCount(workspaceId: _activeOutboxWorkspaceFilter);

  List<OutboxMutationItem> listOutboxItems({String? status}) =>
      outboxService.listItems(
        workspaceId: _activeOutboxWorkspaceFilter,
        status: status,
      );

  Future<OfflineOutboxDrainSummary> flushOfflineOutbox() async {
    return outboxService.drain(
      workspaceId: _activeOutboxWorkspaceFilter,
      executor: (item) async {
        switch (item.actionType) {
          case 'SUBMIT_INVOICE':
            final replayPayload = Map<String, dynamic>.from(item.payload);
            final explicitIdem = replayPayload.remove('idempotencyKey')?.toString();
            final idemKey = (explicitIdem != null && explicitIdem.isNotEmpty)
                ? explicitIdem
                : item.idempotencyKey;
            if (isSupabase) {
              await supabaseTransport!.createInvoice(
                workspaceId: item.workspaceId,
                payload: replayPayload,
                idempotencyKey: idemKey,
              );
            } else if (isEmbedded) {
              final engine = await _getEngine();
              await engine.ingestAndTransmitInvoice(
                CanonicalIngestInput.fromJson(replayPayload),
              );
            } else {
              await _post('/invoices', replayPayload);
            }
          case 'ISSUE_CREDIT_MEMO':
            final invoiceId = item.payload['invoiceId']?.toString() ?? '';
            final reason = item.payload['reason']?.toString() ?? '';
            final correctionCd = item.payload['correctionCd']?.toString() ?? '01';
            final rawItems = (item.payload['items'] as List<dynamic>?)
                ?.map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
            await issueCreditMemo(
              invoiceId,
              reason,
              correctionCd: correctionCd,
              items: rawItems,
            );
          case 'ISSUE_DEBIT_MEMO':
            final invoiceId = item.payload['invoiceId']?.toString() ?? '';
            final reason = item.payload['reason']?.toString() ?? '';
            final correctionCd = item.payload['correctionCd']?.toString() ?? '02';
            final rawItems = (item.payload['items'] as List<dynamic>?)
                ?.map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
            await issueDebitMemo(
              invoiceId,
              reason,
              correctionCd: correctionCd,
              items: rawItems,
            );
          case 'RECORD_SETTLEMENT':
            if (isSupabase) {
              await supabaseTransport!.recordInvoiceSettlement(
                workspaceId: item.workspaceId,
                invoiceId: item.payload['invoiceId']?.toString() ?? '',
                settlementDate: item.payload['settlementDate']?.toString() ?? '',
                amountSettledPhp:
                    (item.payload['amountSettledPhp'] as num?)?.toDouble() ??
                        (item.payload['amountSettled'] as num?)?.toDouble() ??
                        0.0,
                cwt2307Amt:
                    (item.payload['cwt2307Amt'] as num?)?.toDouble() ?? 0.0,
                paymentMethod:
                    item.payload['paymentMethod']?.toString() ?? 'BANK_TRANSFER',
                settlementCurrency:
                    item.payload['settlementCurrency']?.toString() ?? 'PHP',
                settlementFxRate:
                    (item.payload['settlementFxRate'] as num?)?.toDouble() ?? 1.0,
                referenceNo: item.payload['referenceNo']?.toString() ?? '',
              );
            } else if (isEmbedded) {
              final engine = await _getEngine();
              engine.recordInvoiceSettlement(
                invoiceId: item.payload['invoiceId']?.toString() ?? '',
                settlementDate: item.payload['settlementDate']?.toString() ?? '',
                amountSettledPhp:
                    (item.payload['amountSettledPhp'] as num?)?.toDouble() ??
                        (item.payload['amountSettled'] as num?)?.toDouble() ??
                        0.0,
                cwt2307Amt:
                    (item.payload['cwt2307Amt'] as num?)?.toDouble() ?? 0.0,
                paymentMethod:
                    item.payload['paymentMethod']?.toString() ?? 'BANK_TRANSFER',
                settlementCurrency:
                    item.payload['settlementCurrency']?.toString() ?? 'PHP',
                settlementFxRate:
                    (item.payload['settlementFxRate'] as num?)?.toDouble() ?? 1.0,
                referenceNo: item.payload['referenceNo']?.toString() ?? '',
              );
            } else {
              await _post('/invoices/settlements', item.payload);
            }
          default:
            throw ArgumentError('Unsupported outbox actionType: ${item.actionType}');
        }
      },
    );
  }

  /*
  Future<StoredInvoiceModel> issueCreditMemo(
    String invoiceId,
    String reason,
  ) async {
    if (isSupabase) {
      return supabaseTransport!.issueCreditMemo(
        workspaceId: _requireWorkspaceId(),
        invoiceId: invoiceId,
        reason: reason,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      final cm = await engine.issueCreditMemo(invoiceId, reason: reason);
      return StoredInvoiceModel.fromJson(cm.toJson());
    }
    final json =
        await _post('/invoices/$invoiceId/credit-memo', {'reason': reason})
            as Map<String, dynamic>;
    return StoredInvoiceModel.fromJson(json);
  }

  Future<StoredInvoiceModel> issueDebitMemo(
    String invoiceId,
    String reason,
  ) async {
    if (isSupabase) {
      return supabaseTransport!.issueDebitMemo(
        workspaceId: _requireWorkspaceId(),
        invoiceId: invoiceId,
        reason: reason,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      final dm = await engine.issueDebitMemo(invoiceId, reason: reason);
      return StoredInvoiceModel.fromJson(dm.toJson());
    }
    final json =
        await _post('/invoices/$invoiceId/debit-memo', {'reason': reason})
            as Map<String, dynamic>;
    return StoredInvoiceModel.fromJson(json);
  }
  */
  // Gene - Dec, 25, 2026: support partial line-item Credit/Debit Memos and BIR status inquiry across all backend modes
  Future<StoredInvoiceModel> issueCreditMemo(
    String invoiceId,
    String reason, {
    String correctionCd = '01',
    List<Map<String, dynamic>>? items,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.issueCreditMemo(
        workspaceId: _requireWorkspaceId(),
        invoiceId: invoiceId,
        reason: reason,
        correctionCd: correctionCd,
        items: items,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      final rawItems = items
          ?.map((m) => RawLineItemInput.fromJson(m))
          .toList();
      final cm = await engine.issueCreditMemo(
        invoiceId,
        reason: reason,
        correctionCd: correctionCd,
        items: rawItems,
      );
      return StoredInvoiceModel.fromJson(cm.toJson());
    }
    final json = await _post('/invoices/$invoiceId/credit-memo', {
      'reason': reason,
      'correctionCd': correctionCd,
      if (items != null && items.isNotEmpty) 'items': items,
    }) as Map<String, dynamic>;
    return StoredInvoiceModel.fromJson(json);
  }

  Future<StoredInvoiceModel> issueDebitMemo(
    String invoiceId,
    String reason, {
    String correctionCd = '02',
    List<Map<String, dynamic>>? items,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.issueDebitMemo(
        workspaceId: _requireWorkspaceId(),
        invoiceId: invoiceId,
        reason: reason,
        correctionCd: correctionCd,
        items: items,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      final rawItems = items
          ?.map((m) => RawLineItemInput.fromJson(m))
          .toList();
      final dm = await engine.issueDebitMemo(
        invoiceId,
        reason: reason,
        correctionCd: correctionCd,
        items: rawItems,
      );
      return StoredInvoiceModel.fromJson(dm.toJson());
    }
    final json = await _post('/invoices/$invoiceId/debit-memo', {
      'reason': reason,
      'correctionCd': correctionCd,
      if (items != null && items.isNotEmpty) 'items': items,
    }) as Map<String, dynamic>;
    return StoredInvoiceModel.fromJson(json);
  }

  Future<Map<String, dynamic>> queryInvoiceStatus(String invoiceId) async {
    if (isSupabase) {
      return supabaseTransport!.queryInvoiceStatus(
        workspaceId: _requireWorkspaceId(),
        invoiceId: invoiceId,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return engine.queryInvoiceStatus(invoiceId);
    }
    return await _get('/invoices/$invoiceId/status') as Map<String, dynamic>;
  }

  /*
  Future<StoredInvoiceModel> syncConnector(
    String connector,
    Map<String, dynamic> payload, {
    String? taxpayerId,
  }) async {
    // if (isServerpod) {
    //   final raw = await serverpodClient!.eis.syncConnector(
    //     connector,
    //     jsonEncode(payload),
    //     taxpayerId: taxpayerId,
    //   );
    //   return StoredInvoiceModel.fromJson(
    //     jsonDecode(raw) as Map<String, dynamic>,
    //   );
    // }
    if (isSupabase) {
      return supabaseTransport!.syncConnector(
        workspaceId: _requireWorkspaceId(),
        connector: connector,
        payload: payload,
        taxpayerId: taxpayerId,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      // final rec = switch (connector) {
      //   'xero' => await engine.ingestFromXero(payload, taxpayerId: taxpayerId),
      //   'quickbooks' =>
      //     await engine.ingestFromQuickBooks(payload, taxpayerId: taxpayerId),
      //   'odoo' => await engine.ingestFromOdoo(payload, taxpayerId: taxpayerId),
      //   _ => throw ArgumentError('Unsupported connector: $connector'),
      // };
      // Gene - Dec, 4, 2026: support generic_pos / desktop accounting payloads in local embedded mode
      // final rec = switch (connector) {
      //   'xero' => await engine.ingestFromXero(payload, taxpayerId: taxpayerId),
      //   'quickbooks' =>
      //     await engine.ingestFromQuickBooks(payload, taxpayerId: taxpayerId),
      //   'odoo' => await engine.ingestFromOdoo(payload, taxpayerId: taxpayerId),
      //   'generic_pos' || 'desktop' => await engine.ingestAndTransmitInvoice(
      //       CanonicalIngestInput.fromJson({
      //         ...payload,
      //         if (taxpayerId != null && taxpayerId.isNotEmpty)
      //           'taxpayerId': taxpayerId,
      //         'sourceSystem': payload['sourceSystem'] ?? 'DESKTOP_BRIDGE',
      //       }),
      //     ),
      //   _ => throw ArgumentError('Unsupported connector: $connector'),
      // };
      // Gene - Dec, 5, 2026: delegate all 11 connectors uniformly through engine.syncConnector
      final rec = await engine.syncConnector(
        connector,
        payload,
        taxpayerId: taxpayerId,
      );
      return StoredInvoiceModel.fromJson(rec.toJson());
    }
    final q = taxpayerId != null ? '?taxpayerId=$taxpayerId' : '';
    final json =
        await _post('/connectors/$connector$q', payload) as Map<String, dynamic>;
    return StoredInvoiceModel.fromJson(json);
  }
  */
  // Gene - Dec, 30, 2026: support curCd, fxRate, and dueDate on connector ingestion
  Future<StoredInvoiceModel> ingestConnectorPayload({
    required String connector,
    required Map<String, dynamic> payload,
    String? taxpayerId,
    String? curCd,
    double? fxRate,
    String? dueDate,
  }) =>
      syncConnector(
        connector,
        payload,
        taxpayerId: taxpayerId,
        curCd: curCd,
        fxRate: fxRate,
        dueDate: dueDate,
      );

  Future<StoredInvoiceModel> syncConnector(
    String connector,
    Map<String, dynamic> payload, {
    String? taxpayerId,
    String? curCd,
    double? fxRate,
    String? dueDate,
  }) async {
    final mergedPayload = _mergeFxAndDueDate(
      payload,
      curCd: curCd,
      fxRate: fxRate,
      dueDate: dueDate,
    );
    if (isSupabase) {
      return supabaseTransport!.syncConnector(
        workspaceId: _requireWorkspaceId(),
        connector: connector,
        payload: mergedPayload,
        taxpayerId: taxpayerId,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      final rec = await engine.syncConnector(
        connector,
        mergedPayload,
        taxpayerId: taxpayerId,
      );
      return StoredInvoiceModel.fromJson(rec.toJson());
    }
    final q = taxpayerId != null ? '?taxpayerId=$taxpayerId' : '';
    final json =
        await _post('/connectors/$connector$q', mergedPayload)
            as Map<String, dynamic>;
    return StoredInvoiceModel.fromJson(json);
  }

  Future<int> importCsvBatch(String csv, {String? taxpayerId}) async {
    // if (isServerpod) {
    //   return serverpodClient!.eis.importCsvBatch(
    //     csv,
    //     taxpayerId: taxpayerId,
    //   );
    // }
    if (isSupabase) {
      return supabaseTransport!.importCsvBatch(
        workspaceId: _requireWorkspaceId(),
        csv: csv,
        taxpayerId: taxpayerId,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      final list =
          await engine.ingestFromCsvBatch(csv, taxpayerId: taxpayerId);
      return list.length;
    }
    final json = await _post('/connectors/csv', {
      'csv': csv,
      'taxpayerId': ?taxpayerId,
    }) as Map<String, dynamic>;
    return (json['importedCount'] as num?)?.toInt() ?? 0;
  }

  Future<CasBooksDataModel> fetchCasBooks({
    String? taxpayerId,
    String bookType = 'ALL',
  }) async {
    // if (isServerpod) {
    //   final raw = await serverpodClient!.eis.getCasBooks(
    //     taxpayerId: taxpayerId,
    //     bookType: bookType,
    //   );
    //   return CasBooksDataModel.fromJson(
    //     jsonDecode(raw) as Map<String, dynamic>,
    //   );
    // }
    if (isSupabase) {
      return supabaseTransport!.fetchCasBooks(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        bookType: bookType,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return CasBooksDataModel.fromJson(
        engine.getCasBooks(taxpayerId: taxpayerId, bookType: bookType),
      );
    }
    final params = <String>[
      'bookType=$bookType',
      if (taxpayerId != null) 'taxpayerId=$taxpayerId',
    ].join('&');
    final json = await _get('/cas/books?$params') as Map<String, dynamic>;
    return CasBooksDataModel.fromJson(json);
  }

  Future<StatutoryReportModel> fetchSlsp({
    String? taxpayerId,
    required String kind,
    String period = '202611',
    // Gene - Dec, 23, 2026: support optional period filtering across all client modes
    bool filterByPeriod = false,
    // Gene - Dec, 25, 2026: allow archiving exports to Supabase eis-exports bucket
    bool archiveToStorage = false,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.fetchSlsp(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        kind: kind,
        period: period,
        filterByPeriod: filterByPeriod,
        archiveToStorage: archiveToStorage,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return StatutoryReportModel.fromJson(
        engine.generateSlsp(
          taxpayerId,
          kind,
          period: period,
          filterByPeriod: filterByPeriod,
        ),
      );
    }
    final params = <String>[
      'kind=$kind',
      'period=$period',
      if (filterByPeriod) 'filterByPeriod=true',
      if (taxpayerId != null) 'taxpayerId=$taxpayerId',
    ].join('&');
    final json = await _get('/statutory/slsp?$params') as Map<String, dynamic>;
    return StatutoryReportModel.fromJson(json);
  }

  Future<StatutoryReportModel> fetchWithholdingDat({
    String? taxpayerId,
    required String kind,
    String period = '202612',
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.fetchWithholdingDat(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        kind: kind,
        period: period,
        filterByPeriod: filterByPeriod,
        archiveToStorage: archiveToStorage,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return StatutoryReportModel.fromJson(
        engine.generateWithholdingDat(
          taxpayerId,
          kind,
          period: period,
          filterByPeriod: filterByPeriod,
        ),
      );
    }
    final params = <String>[
      'kind=$kind',
      'period=$period',
      if (filterByPeriod) 'filterByPeriod=true',
      if (taxpayerId != null) 'taxpayerId=$taxpayerId',
    ].join('&');
    final json =
        await _get('/statutory/withholding?$params') as Map<String, dynamic>;
    return StatutoryReportModel.fromJson(json);
  }

  /*
  Future<Map<String, dynamic>> fetchForm2307(String invoiceId) async {
    if (isSupabase) {
      return supabaseTransport!.fetchForm2307(
        workspaceId: _requireWorkspaceId(),
        invoiceId: invoiceId,
      );
    }
  */
  // Gene - Dec, 25, 2026: pass archiveToStorage flag through Form 2307 export
  Future<Map<String, dynamic>> fetchForm2307(
    String invoiceId, {
    bool archiveToStorage = false,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.fetchForm2307(
        workspaceId: _requireWorkspaceId(),
        invoiceId: invoiceId,
        archiveToStorage: archiveToStorage,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return engine.generateForm2307ForInvoice(invoiceId);
    }
    return await _get('/statutory/form2307/$invoiceId') as Map<String, dynamic>;
  }

  // Gene - Dec, 25, 2026: expose BIR Form 2550Q, Form 1601-EQ, and workspace MFA enforcement policy
  Future<Form2550qReportModel> fetchForm2550q({
    String? taxpayerId,
    String period = '2026Q4',
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.fetchForm2550q(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        period: period,
        filterByPeriod: filterByPeriod,
        archiveToStorage: archiveToStorage,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return engine.generateForm2550qReport(
        taxpayerId,
        period: period,
        filterByPeriod: filterByPeriod,
      );
    }
    final params = <String>[
      'period=$period',
      if (filterByPeriod) 'filterByPeriod=true',
      if (taxpayerId != null) 'taxpayerId=$taxpayerId',
    ].join('&');
    final json = await _get('/statutory/form2550q?$params') as Map<String, dynamic>;
    return Form2550qReportModel.fromJson(json);
  }

  Future<Form1601eqReportModel> fetchForm1601eq({
    String? taxpayerId,
    String period = '2026Q4',
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.fetchForm1601eq(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        period: period,
        filterByPeriod: filterByPeriod,
        archiveToStorage: archiveToStorage,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return engine.generateForm1601eqReport(
        taxpayerId,
        period: period,
        filterByPeriod: filterByPeriod,
      );
    }
    final params = <String>[
      'period=$period',
      if (filterByPeriod) 'filterByPeriod=true',
      if (taxpayerId != null) 'taxpayerId=$taxpayerId',
    ].join('&');
    final json =
        await _get('/statutory/form1601eq?$params') as Map<String, dynamic>;
    return Form1601eqReportModel.fromJson(json);
  }

  Future<bool> updateWorkspaceSecurityPolicy({required bool requireMfa}) async {
    if (!isSupabase) return requireMfa;
    final updated = await supabaseTransport!.updateWorkspaceSecurityPolicy(
      workspaceId: _requireWorkspaceId(),
      requireMfa: requireMfa,
    );
    await refreshSession(preferredWorkspaceId: _sessionState.activeWorkspace?.workspaceId);
    return updated;
  }

  Future<AuditTrailResponseModel> fetchAuditTrail() async {
    // if (isServerpod) {
    //   final raw = await serverpodClient!.eis.getAuditTrail();
    //   return AuditTrailResponseModel.fromJson(
    //     jsonDecode(raw) as Map<String, dynamic>,
    //   );
    // }
    if (isSupabase) {
      return supabaseTransport!.fetchAuditTrail(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return AuditTrailResponseModel.fromJson({
        'verification': engine.auditTrail.verifyIntegrity(),
        'entries': engine.auditTrail
            .getEntries()
            .reversed
            .map((e) => e.toJson())
            .toList(),
      });
    }
    final json = await _get('/audit-trail') as Map<String, dynamic>;
    return AuditTrailResponseModel.fromJson(json);
  }

  Future<void> registerTaxpayer(Map<String, dynamic> body) async {
    // if (isServerpod) {
    //   await serverpodClient!.eis.registerTaxpayer(jsonEncode(body));
    //   return;
    // }
    if (isSupabase) {
      await supabaseTransport!.registerTaxpayer(
        workspaceId: _requireWorkspaceId(),
        body: body,
      );
      return;
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      engine.registerTaxpayer(
        workspaceId: body['workspaceId']?.toString() ?? 'WS-PH-DEFAULT',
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
      return;
    }
    await _post('/taxpayers', body);
  }

  // Gene - Dec, 25, 2026: expose addBranch across Supabase, Local Embedded, and REST modes
  Future<void> addBranch(String taxpayerId, Map<String, dynamic> body) async {
    if (isSupabase) {
      await supabaseTransport!.addBranch(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        body: body,
      );
      return;
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      engine.addBranch(
        taxpayerId,
        branchCd: body['branchCd']?.toString() ?? '0001',
        branchName: body['branchName']?.toString() ?? 'Branch',
        address: BirAddress.fromJson(
          (body['address'] as Map<String, dynamic>?) ?? const {},
        ),
        invoicePrefix: body['invoicePrefix']?.toString(),
      );
      return;
    }
    await _post('/taxpayers/$taxpayerId/branches', body);
  }

  Future<void> rotateTaxpayerKeys(String taxpayerId) async {
    // if (isServerpod) {
    //   await serverpodClient!.eis.rotateTaxpayerKeys(taxpayerId);
    //   return;
    // }
    if (isSupabase) {
      await supabaseTransport!.rotateTaxpayerKeys(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
      );
      return;
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      engine.rotateTaxpayerKeys(taxpayerId);
      return;
    }
    await _post('/taxpayers/$taxpayerId/rotate-keys', {});
  }

  // Gene - Dec, 5, 2026: middleware operations across supabase, embedded, and REST modes
  Future<List<ErpConnectionModel>> fetchErpConnections() async {
    if (isSupabase) {
      return supabaseTransport!.fetchErpConnections(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).getErpConnections();
    }
    final list = await _get('/middleware/connections') as List<dynamic>;
    return list
        .map((e) => ErpConnectionModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<ErpConnectionModel> upsertErpConnection(
    Map<String, dynamic> body,
  ) async {
    if (isSupabase) {
      return supabaseTransport!.upsertErpConnection(
        workspaceId: _requireWorkspaceId(),
        body: body,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).upsertErpConnection(body);
    }
    final json =
        await _post('/middleware/connections', body) as Map<String, dynamic>;
    return ErpConnectionModel.fromJson(json);
  }

  Future<List<TaxCodeMappingModel>> fetchTaxMappings() async {
    if (isSupabase) {
      return supabaseTransport!.fetchTaxMappings(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).getTaxMappings();
    }
    final list = await _get('/middleware/tax-mappings') as List<dynamic>;
    return list
        .map((e) => TaxCodeMappingModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<TaxCodeMappingModel> upsertTaxMapping(
    Map<String, dynamic> body,
  ) async {
    if (isSupabase) {
      return supabaseTransport!.upsertTaxMapping(
        workspaceId: _requireWorkspaceId(),
        body: body,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).upsertTaxMapping(body);
    }
    final json =
        await _post('/middleware/tax-mappings', body) as Map<String, dynamic>;
    return TaxCodeMappingModel.fromJson(json);
  }

  Future<List<CounterpartyModel>> fetchCounterparties() async {
    if (isSupabase) {
      return supabaseTransport!.fetchCounterparties(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).getCounterparties();
    }
    final list = await _get('/middleware/counterparties') as List<dynamic>;
    return list
        .map((e) => CounterpartyModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<CounterpartyModel> upsertCounterparty(
    Map<String, dynamic> body,
  ) async {
    if (isSupabase) {
      return supabaseTransport!.upsertCounterparty(
        workspaceId: _requireWorkspaceId(),
        body: body,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).upsertCounterparty(body);
    }
    final json =
        await _post('/middleware/counterparties', body) as Map<String, dynamic>;
    return CounterpartyModel.fromJson(json);
  }

  Future<List<DlqEntryModel>> fetchDlqEntries() async {
    if (isSupabase) {
      return supabaseTransport!.fetchDlqEntries(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).getDlqEntries();
    }
    final list = await _get('/middleware/dlq') as List<dynamic>;
    return list
        .map((e) => DlqEntryModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Map<String, dynamic>> reprocessDlq(
    String dlqId,
    Map<String, dynamic> patch, {
    String? note,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.reprocessDlq(
        workspaceId: _requireWorkspaceId(),
        dlqId: dlqId,
        patch: patch,
        note: note,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).reprocessDlq(dlqId, patch, note: note);
    }
    return await _post('/middleware/dlq/$dlqId/reprocess', {
      'patch': patch,
      'note': ?note,
    }) as Map<String, dynamic>;
  }

  Future<void> dismissDlq(String dlqId, {String? note}) async {
    if (isSupabase) {
      await supabaseTransport!.dismissDlq(
        workspaceId: _requireWorkspaceId(),
        dlqId: dlqId,
        note: note,
      );
      return;
    }
    if (isEmbedded) {
      (await _getEngine()).dismissDlq(dlqId, note: note);
      return;
    }
    await _post('/middleware/dlq/$dlqId/dismiss', {'note': ?note});
  }

  Future<List<OutboundWebhookDeliveryModel>> fetchOutboundWebhooks() async {
    if (isSupabase) {
      return supabaseTransport!.fetchOutboundWebhooks(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).getOutboundWebhooks();
    }
    final list = await _get('/middleware/outbound-webhooks') as List<dynamic>;
    return list
        .map((e) => OutboundWebhookDeliveryModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Map<String, dynamic>> dispatchOutboundWebhooks() async {
    if (isSupabase) {
      return supabaseTransport!.dispatchOutboundWebhooks(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).dispatchOutboundWebhooks();
    }
    return await _post('/middleware/outbound-webhooks/dispatch', {})
        as Map<String, dynamic>;
  }

  /*
  Future<ReconciliationRunModel> runReconciliation({
    String? taxpayerId,
    String? periodLabel,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.runReconciliation(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        periodLabel: periodLabel,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).runReconciliation(
        taxpayerId: taxpayerId,
        periodLabel: periodLabel,
      );
    }
    final json = await _post('/middleware/reconciliations/run', {
      'taxpayerId': ?taxpayerId,
      'periodLabel': ?periodLabel,
    }) as Map<String, dynamic>;
    return ReconciliationRunModel.fromJson(json);
  }
  */
  // Gene - Dec, 30, 2026: pass optional erpControlRaw for 3-way reconciliation
  Future<ReconciliationRunModel> runReconciliation({
    String? taxpayerId,
    String? periodLabel,
    String? erpControlRaw,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.runReconciliation(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        periodLabel: periodLabel,
        erpControlRaw: erpControlRaw,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).runReconciliation(
        taxpayerId: taxpayerId,
        periodLabel: periodLabel,
        erpControlRaw: erpControlRaw,
      );
    }
    final json = await _post('/middleware/reconciliations/run', {
      'taxpayerId': ?taxpayerId,
      'periodLabel': ?periodLabel,
      if (erpControlRaw != null && erpControlRaw.trim().isNotEmpty)
        'erpControlRaw': erpControlRaw,
    }) as Map<String, dynamic>;
    return ReconciliationRunModel.fromJson(json);
  }

  Future<List<ReconciliationRunModel>> fetchReconciliations() async {
    if (isSupabase) {
      return supabaseTransport!.fetchReconciliations(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).getReconciliationRuns();
    }
    final list = await _get('/middleware/reconciliations') as List<dynamic>;
    return list
        .map((e) => ReconciliationRunModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<CompliancePermitModel>> fetchPermits() async {
    if (isSupabase) {
      return supabaseTransport!.fetchPermits(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).getPermits();
    }
    final list = await _get('/middleware/permits') as List<dynamic>;
    return list
        .map((e) => CompliancePermitModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<CompliancePermitModel> upsertPermit(Map<String, dynamic> body) async {
    if (isSupabase) {
      return supabaseTransport!.upsertPermit(
        workspaceId: _requireWorkspaceId(),
        body: body,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).upsertPermit(body);
    }
    final json = await _post('/middleware/permits', body) as Map<String, dynamic>;
    return CompliancePermitModel.fromJson(json);
  }

  Future<List<KeyHistoryEntryModel>> fetchKeyHistory() async {
    if (isSupabase) {
      return supabaseTransport!.fetchKeyHistory(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).getKeyHistory();
    }
    final list = await _get('/middleware/key-history') as List<dynamic>;
    return list
        .map((e) => KeyHistoryEntryModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<ComplianceAlertModel>> fetchAlerts() async {
    if (isSupabase) {
      return supabaseTransport!.fetchAlerts(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).getAlerts();
    }
    final list = await _get('/middleware/alerts') as List<dynamic>;
    return list
        .map((e) => ComplianceAlertModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> resolveAlert(String alertId) async {
    if (isSupabase) {
      await supabaseTransport!.resolveAlert(
        workspaceId: _requireWorkspaceId(),
        alertId: alertId,
      );
      return;
    }
    if (isEmbedded) {
      (await _getEngine()).resolveAlert(alertId);
      return;
    }
    await _post('/middleware/alerts/$alertId/resolve', {});
  }

  // Gene - Dec, 30, 2026: unified client methods for settlements, aging, COA, period locks, 2306/1604/Annex, PDF archive, SKU catalog, and ERP pull
  Future<InvoiceSettlementRecord> recordInvoiceSettlement({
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
    if (isSupabase) {
      return supabaseTransport!.recordInvoiceSettlement(
        workspaceId: _requireWorkspaceId(),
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
    if (isEmbedded) {
      final engine = await _getEngine();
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
    final json = await _post('/invoices/settlements', {
      'invoiceId': invoiceId,
      'settlementDate': settlementDate,
      'amountSettledPhp': amountSettledPhp,
      'cwt2307Amt': cwt2307Amt,
      'settlementCurrency': settlementCurrency,
      'settlementFxRate': settlementFxRate,
      'arClearedPhp': ?arClearedPhp,
      'paymentMethod': paymentMethod,
      'referenceNo': referenceNo,
    }) as Map<String, dynamic>;
    return InvoiceSettlementRecord.fromJson(json);
  }

  Future<List<InvoiceSettlementRecord>> listSettlements({
    String? taxpayerId,
    String? invoiceId,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.listSettlements(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        invoiceId: invoiceId,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return engine.listSettlements(
        taxpayerId: taxpayerId,
        invoiceId: invoiceId,
      );
    }
    final params = <String>[
      if (taxpayerId != null) 'taxpayerId=$taxpayerId',
      if (invoiceId != null) 'invoiceId=$invoiceId',
    ].join('&');
    final q = params.isNotEmpty ? '?$params' : '';
    final list = await _get('/invoices/settlements$q') as List<dynamic>;
    return list
        .map((e) => InvoiceSettlementRecord.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<CasJournalEntry> postManualJournalEntry({
    required String taxpayerId,
    String branchCd = '0000',
    required String entryDate,
    required String referenceNo,
    required String particulars,
    String counterpartyName = 'Internal Adjustment',
    String? counterpartyTin,
    required List<ManualJournalLineInput> lines,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.postManualJournalEntry(
        workspaceId: _requireWorkspaceId(),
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
    if (isEmbedded) {
      final engine = await _getEngine();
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
    final json = await _post('/cas/manual-journal', {
      'taxpayerId': taxpayerId,
      'branchCd': branchCd,
      'entryDate': entryDate,
      'referenceNo': referenceNo,
      'particulars': particulars,
      'counterpartyName': counterpartyName,
      'counterpartyTin': ?counterpartyTin,
      'lines': lines.map((l) => l.toJson()).toList(),
    }) as Map<String, dynamic>;
    return CasJournalEntry.fromJson(json);
  }

  Future<AgingReportResult> fetchAgingReport({
    required String taxpayerId,
    String direction = 'SALES',
    String? asOfDate,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.fetchAgingReport(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        direction: direction,
        asOfDate: asOfDate,
      );
    }
    if (isEmbedded) {
      final engine = await _getEngine();
      return engine.generateAgingReport(
        taxpayerId: taxpayerId,
        direction: direction,
        asOfDate: asOfDate,
      );
    }
    final params = <String>[
      'taxpayerId=$taxpayerId',
      'direction=$direction',
      if (asOfDate != null) 'asOfDate=$asOfDate',
    ].join('&');
    final json = await _get('/invoices/aging?$params') as Map<String, dynamic>;
    return AgingReportResult.fromJson(json);
  }

  Future<List<ChartOfAccountItem>> fetchChartOfAccounts() async {
    if (isSupabase) {
      return supabaseTransport!.fetchChartOfAccounts(
        workspaceId: _requireWorkspaceId(),
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).listChartOfAccounts();
    }
    final list = await _get('/workspace/coa') as List<dynamic>;
    return list
        .map((e) => ChartOfAccountItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<ChartOfAccountItem> upsertCustomAccount({
    required String code,
    required String name,
    required String category,
    String? normalBalance,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.upsertCustomAccount(
        workspaceId: _requireWorkspaceId(),
        code: code,
        name: name,
        category: category,
        normalBalance: normalBalance,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).upsertCustomAccount(
        code: code,
        name: name,
        category: category,
        normalBalance: normalBalance,
      );
    }
    final json = await _post('/workspace/coa', {
      'code': code,
      'name': name,
      'category': category,
      'normalBalance': ?normalBalance,
    }) as Map<String, dynamic>;
    return ChartOfAccountItem.fromJson(json);
  }

  Future<List<FiscalPeriodLockRecord>> fetchFiscalPeriodLocks({
    String? taxpayerId,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.fetchFiscalPeriodLocks(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).listFiscalPeriodLocks(taxpayerId: taxpayerId);
    }
    final q = taxpayerId != null ? '?taxpayerId=$taxpayerId' : '';
    final list = await _get('/workspace/period-locks$q') as List<dynamic>;
    return list
        .map((e) => FiscalPeriodLockRecord.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<FiscalPeriodLockRecord> closeFiscalPeriod({
    required String taxpayerId,
    required String periodYm,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.closeFiscalPeriod(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        periodYm: periodYm,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).closeFiscalPeriod(
        taxpayerId: taxpayerId,
        periodYm: periodYm,
      );
    }
    final json = await _post('/workspace/period-locks/close', {
      'taxpayerId': taxpayerId,
      'periodYm': periodYm,
    }) as Map<String, dynamic>;
    return FiscalPeriodLockRecord.fromJson(json);
  }

  Future<FiscalPeriodLockRecord> unlockFiscalPeriod({
    required String taxpayerId,
    required String periodYm,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.unlockFiscalPeriod(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        periodYm: periodYm,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).unlockFiscalPeriod(
        taxpayerId: taxpayerId,
        periodYm: periodYm,
      );
    }
    final json = await _post('/workspace/period-locks/unlock', {
      'taxpayerId': taxpayerId,
      'periodYm': periodYm,
    }) as Map<String, dynamic>;
    return FiscalPeriodLockRecord.fromJson(json);
  }

  Future<Form2306CertificateResult> generateForm2306({
    required String taxpayerId,
    required String period,
    String? supplierTin,
    bool archiveToStorage = false,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.generateForm2306(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        period: period,
        supplierTin: supplierTin,
        archiveToStorage: archiveToStorage,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).generateForm2306(
        taxpayerId: taxpayerId,
        period: period,
        supplierTin: supplierTin,
      );
    }
    final params = <String>[
      'taxpayerId=$taxpayerId',
      'period=$period',
      if (supplierTin != null) 'supplierTin=$supplierTin',
    ].join('&');
    final json = await _get('/statutory/form2306?$params') as Map<String, dynamic>;
    return Form2306CertificateResult.fromJson(json);
  }

  Future<Annual1604ReturnResult> generateAnnual1604Return({
    required String taxpayerId,
    required String formCode,
    required int taxYear,
    bool archiveToStorage = false,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.generateAnnual1604Return(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
        formCode: formCode,
        taxYear: taxYear,
        archiveToStorage: archiveToStorage,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).generateAnnual1604Return(
        taxpayerId: taxpayerId,
        formCode: formCode,
        taxYear: taxYear,
      );
    }
    final json = await _get(
      '/statutory/form1604?taxpayerId=$taxpayerId&formCode=$formCode&taxYear=$taxYear',
    ) as Map<String, dynamic>;
    return Annual1604ReturnResult.fromJson(json);
  }

  Future<CasAnnexReadinessReport> evaluateCasAnnexReadiness({
    required String taxpayerId,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.evaluateCasAnnexReadiness(
        workspaceId: _requireWorkspaceId(),
        taxpayerId: taxpayerId,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).evaluateCasAnnexReadiness(
        taxpayerId: taxpayerId,
      );
    }
    final json = await _get('/statutory/cas-annex?taxpayerId=$taxpayerId')
        as Map<String, dynamic>;
    return CasAnnexReadinessReport.fromJson(json);
  }

  Future<Map<String, dynamic>> archiveBinaryPdfToStorage({
    required String filename,
    required Uint8List pdfBytes,
    String? taxpayerId,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.archiveBinaryPdfToStorage(
        workspaceId: _requireWorkspaceId(),
        filename: filename,
        pdfBytes: pdfBytes,
        taxpayerId: taxpayerId,
      );
    }
    if (isEmbedded) {
      return {
        'archived': false,
        'localOnly': true,
        'filename': filename,
        'bytes': pdfBytes.length,
      };
    }
    return await _post('/statutory/archive-pdf', {
      'filename': filename,
      'pdfBase64': base64Encode(pdfBytes),
      'taxpayerId': ?taxpayerId,
    }) as Map<String, dynamic>;
  }

  Future<List<ProductCatalogItemModel>> fetchProductCatalog({
    bool activeOnly = false,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.fetchProductCatalog(
        workspaceId: _requireWorkspaceId(),
        activeOnly: activeOnly,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).listProductCatalog(activeOnly: activeOnly);
    }
    final q = activeOnly ? '?activeOnly=true' : '';
    final list = await _get('/middleware/catalog$q') as List<dynamic>;
    return list
        .map((e) => ProductCatalogItemModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<ProductCatalogItemModel> upsertProductCatalogItem({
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
    if (isSupabase) {
      return supabaseTransport!.upsertProductCatalogItem(
        workspaceId: _requireWorkspaceId(),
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
    if (isEmbedded) {
      return (await _getEngine()).upsertProductCatalogItem(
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
    final json = await _post('/middleware/catalog', {
      'id': ?id,
      'itemCode': itemCode,
      'itemName': itemName,
      'unit': unit,
      'unitPrice': unitPrice,
      'currencyCode': currencyCode,
      'priceIncludesVat': priceIncludesVat,
      'taxClassification': taxClassification,
      'defaultAtcCode': ?defaultAtcCode,
      'category': category,
      'isActive': isActive,
    }) as Map<String, dynamic>;
    return ProductCatalogItemModel.fromJson(json);
  }

  Future<bool> deleteProductCatalogItem(String id) async {
    if (isSupabase) {
      return supabaseTransport!.deleteProductCatalogItem(
        workspaceId: _requireWorkspaceId(),
        id: id,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).deleteProductCatalogItem(id);
    }
    final json = await _post('/middleware/catalog/$id/delete', {})
        as Map<String, dynamic>;
    return json['deleted'] == true;
  }

  Future<Map<String, dynamic>> pullErpInvoices({
    required String connectionId,
    String? taxpayerId,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.pullErpInvoices(
        workspaceId: _requireWorkspaceId(),
        connectionId: connectionId,
        taxpayerId: taxpayerId,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).pullErpInvoices(
        connectionId: connectionId,
        taxpayerId: taxpayerId,
      );
    }
    return await _post('/middleware/connections/$connectionId/pull', {
      'taxpayerId': ?taxpayerId,
    }) as Map<String, dynamic>;
  }

  Future<ErpConnectionModel> recordAgentHeartbeat({
    String? connectionId,
    int pendingFiles = 0,
    String? agentVersion,
  }) async {
    if (isSupabase) {
      return supabaseTransport!.recordAgentHeartbeat(
        workspaceId: _requireWorkspaceId(),
        connectionId: connectionId,
        pendingFiles: pendingFiles,
        agentVersion: agentVersion,
      );
    }
    if (isEmbedded) {
      return (await _getEngine()).recordAgentHeartbeat(
        connectionId: connectionId,
        pendingFiles: pendingFiles,
        agentVersion: agentVersion,
      );
    }
    final json = await _post('/middleware/agent/heartbeat', {
      'connectionId': ?connectionId,
      'pendingFiles': pendingFiles,
      'agentVersion': ?agentVersion,
    }) as Map<String, dynamic>;
    return ErpConnectionModel.fromJson(json);
  }
}
