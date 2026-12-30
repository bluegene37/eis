// Gene - Nov, 24, 2026: Supabase PostgREST + Auth + Edge Function transport abstraction
// supporting live Supabase Cloud / Self-Hosted deployments and test fakes.

// Gene - Dec, 4, 2026: add async stream subscription for web auth session persistence
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
// Gene - Dec, 25, 2026: check kIsWeb before parsing browser password-recovery callback URLs
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:supabase_flutter/supabase_flutter.dart';
// Gene - Dec, 25, 2026: import Form 2550Q/1601-EQ models for Supabase report transport
// Gene - Dec, 30, 2026: import accounting, FX, returns, COA, and aging models for transport parity
import '../core/bir/annual_returns_fx_service.dart';
import '../core/bir/bir_forms_service.dart';
import '../core/bir/cas_books_service.dart';
import '../core/bir/period_close_coa_service.dart';
import '../core/bir/settlement_aging_service.dart';
import '../models/ies_models.dart';
import '../models/middleware_models.dart';
import '../models/workspace_models.dart';

abstract class EisSupabaseTransport {
  String get projectUrl;

  Future<void> dispose();

  Future<EisAuthSessionState> getSessionState({String? preferredWorkspaceId});

  Future<EisAuthSessionState> signIn({
    required String email,
    required String password,
  });

  Future<EisAuthSessionState> signUp({
    required String email,
    required String password,
  });

  // Future<void> signOut();
  // Gene - Dec, 5, 2026: support global sign-out, password reset/update, TOTP MFA, and security event logging
  Future<void> signOut({bool globalScope = false});

  Future<void> sendPasswordResetEmail({
    required String email,
    String? redirectTo,
  });

  Future<void> updatePassword({
    required String newPassword,
  });

  Future<MfaEnrollmentResult> enrollTotpMfa({
    String friendlyName = 'BIR EIS Authenticator',
  });

  Future<EisAuthSessionState> verifyTotpMfa({
    required String factorId,
    required String code,
    String? preferredWorkspaceId,
  });

  Future<void> unenrollMfa({
    required String factorId,
  });

  Future<void> logAuthEvent({
    required String workspaceId,
    required String eventType,
    String? details,
  });

  Future<WorkspaceMembershipModel> bootstrapWorkspace({
    required String workspaceName,
    bool seedDemo = true,
  });

  // Gene - Dec, 25, 2026: accept a consent-based workspace invite token
  Future<WorkspaceMembershipModel> acceptWorkspaceInvite({
    required String inviteToken,
  });

  Future<List<WorkspaceMemberRecord>> fetchWorkspaceMembers({
    required String workspaceId,
  });

  Future<WorkspaceMemberRecord> upsertWorkspaceMember({
    required String workspaceId,
    required String email,
    required EisUserRole role,
  });

  /*
  Future<Map<String, dynamic>> createWebhookKey({
    required String workspaceId,
    required String connector,
    required String label,
  });
  */
  // Gene - Dec, 5, 2026: support optional expiry, rate limit, and connection binding on webhook keys
  Future<Map<String, dynamic>> createWebhookKey({
    required String workspaceId,
    required String connector,
    required String label,
    int? expiresInDays,
    int? rateLimitPerMin,
    String? connectionId,
  });

  // Gene - Dec, 4, 2026: add webhook key listing and revocation to transport contract
  Future<List<Map<String, dynamic>>> listWebhookKeys({
    required String workspaceId,
  });

  Future<void> revokeWebhookKey({
    required String workspaceId,
    required String keyId,
  });

  Future<DashboardSummaryModel> fetchDashboard({
    required String workspaceId,
    String? taxpayerId,
  });

  Future<List<TaxpayerProfileModel>> fetchTaxpayers({
    required String workspaceId,
  });

  Future<List<StoredInvoiceModel>> fetchInvoices({
    required String workspaceId,
    String? taxpayerId,
  });

  Future<void> updateGatewayConfig({
    required String workspaceId,
    String? mode,
    bool? simulateOutage,
  });

  Future<Map<String, dynamic>> processRetryQueue({
    required String workspaceId,
  });

  Future<StoredInvoiceModel> createInvoice({
    required String workspaceId,
    required Map<String, dynamic> payload,
    // Gene - Dec, 25, 2026: pass Idempotency-Key header to block duplicate BIR issuance on retries
    String? idempotencyKey,
  });

  /*
  Future<StoredInvoiceModel> issueCreditMemo({
    required String workspaceId,
    required String invoiceId,
    required String reason,
  });
  */
  // Gene - Dec, 25, 2026: accept optional partial items and correctionCd on Credit Memo
  Future<StoredInvoiceModel> issueCreditMemo({
    required String workspaceId,
    required String invoiceId,
    required String reason,
    String correctionCd = '01',
    List<Map<String, dynamic>>? items,
  });

  Future<StoredInvoiceModel> syncConnector({
    required String workspaceId,
    required String connector,
    required Map<String, dynamic> payload,
    String? taxpayerId,
  });

  Future<int> importCsvBatch({
    required String workspaceId,
    required String csv,
    String? taxpayerId,
  });

  Future<CasBooksDataModel> fetchCasBooks({
    required String workspaceId,
    String? taxpayerId,
    String bookType = 'ALL',
  });

  Future<StatutoryReportModel> fetchSlsp({
    required String workspaceId,
    String? taxpayerId,
    required String kind,
    String period = '202611',
    // Gene - Dec, 23, 2026: support optional period filtering for statutory reports
    bool filterByPeriod = false,
    // Gene - Dec, 25, 2026: support archiving exports to private eis-exports bucket
    bool archiveToStorage = false,
  });

  Future<StatutoryReportModel> fetchWithholdingDat({
    required String workspaceId,
    String? taxpayerId,
    required String kind,
    String period = '202612',
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  });

  Future<Map<String, dynamic>> fetchForm2307({
    required String workspaceId,
    required String invoiceId,
    bool archiveToStorage = false,
  });

  Future<AuditTrailResponseModel> fetchAuditTrail({
    required String workspaceId,
  });

  Future<void> registerTaxpayer({
    required String workspaceId,
    required Map<String, dynamic> body,
  });

  // Gene - Dec, 25, 2026: expose add_branch on eis-taxpayers transport contract
  Future<void> addBranch({
    required String workspaceId,
    required String taxpayerId,
    required Map<String, dynamic> body,
  });

  Future<void> rotateTaxpayerKeys({
    required String workspaceId,
    required String taxpayerId,
  });

  // Gene - Dec, 5, 2026: debit memo and middleware endpoint contracts for eis-middleware
  /*
  Future<StoredInvoiceModel> issueDebitMemo({
    required String workspaceId,
    required String invoiceId,
    required String reason,
  });
  */
  // Gene - Dec, 25, 2026: accept optional partial items/correctionCd on Debit Memo plus queryStatus, 2550Q/1601-EQ, and MFA policy
  Future<StoredInvoiceModel> issueDebitMemo({
    required String workspaceId,
    required String invoiceId,
    required String reason,
    String correctionCd = '02',
    List<Map<String, dynamic>>? items,
  });

  Future<Map<String, dynamic>> queryInvoiceStatus({
    required String workspaceId,
    required String invoiceId,
  });

  Future<Form2550qReportModel> fetchForm2550q({
    required String workspaceId,
    String? taxpayerId,
    String period = '2026Q4',
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  });

  Future<Form1601eqReportModel> fetchForm1601eq({
    required String workspaceId,
    String? taxpayerId,
    String period = '2026Q4',
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  });

  Future<bool> updateWorkspaceSecurityPolicy({
    required String workspaceId,
    required bool requireMfa,
  });

  Future<List<ErpConnectionModel>> fetchErpConnections({
    required String workspaceId,
  });

  Future<ErpConnectionModel> upsertErpConnection({
    required String workspaceId,
    required Map<String, dynamic> body,
  });

  Future<List<TaxCodeMappingModel>> fetchTaxMappings({
    required String workspaceId,
  });

  Future<TaxCodeMappingModel> upsertTaxMapping({
    required String workspaceId,
    required Map<String, dynamic> body,
  });

  Future<List<CounterpartyModel>> fetchCounterparties({
    required String workspaceId,
  });

  Future<CounterpartyModel> upsertCounterparty({
    required String workspaceId,
    required Map<String, dynamic> body,
  });

  Future<List<DlqEntryModel>> fetchDlqEntries({
    required String workspaceId,
  });

  Future<Map<String, dynamic>> reprocessDlq({
    required String workspaceId,
    required String dlqId,
    required Map<String, dynamic> patch,
    String? note,
  });

  Future<void> dismissDlq({
    required String workspaceId,
    required String dlqId,
    String? note,
  });

  Future<List<OutboundWebhookDeliveryModel>> fetchOutboundWebhooks({
    required String workspaceId,
  });

  Future<Map<String, dynamic>> dispatchOutboundWebhooks({
    required String workspaceId,
  });

  /*
  Future<ReconciliationRunModel> runReconciliation({
    required String workspaceId,
    String? taxpayerId,
    String? periodLabel,
  });
  */
  // Gene - Dec, 30, 2026: accept optional erpControlRaw for 3-way reconciliation
  Future<ReconciliationRunModel> runReconciliation({
    required String workspaceId,
    String? taxpayerId,
    String? periodLabel,
    String? erpControlRaw,
  });

  // Gene - Dec, 30, 2026: settlements, aging, COA, period close, 2306/1604/Annex, catalog, and ERP pull contracts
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
  });

  Future<List<InvoiceSettlementRecord>> listSettlements({
    required String workspaceId,
    String? taxpayerId,
    String? invoiceId,
  });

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
  });

  Future<AgingReportResult> fetchAgingReport({
    required String workspaceId,
    required String taxpayerId,
    String direction = 'SALES',
    String? asOfDate,
  });

  Future<List<ChartOfAccountItem>> fetchChartOfAccounts({
    required String workspaceId,
  });

  Future<ChartOfAccountItem> upsertCustomAccount({
    required String workspaceId,
    required String code,
    required String name,
    required String category,
    String? normalBalance,
  });

  Future<List<FiscalPeriodLockRecord>> fetchFiscalPeriodLocks({
    required String workspaceId,
    String? taxpayerId,
  });

  Future<FiscalPeriodLockRecord> closeFiscalPeriod({
    required String workspaceId,
    required String taxpayerId,
    required String periodYm,
  });

  Future<FiscalPeriodLockRecord> unlockFiscalPeriod({
    required String workspaceId,
    required String taxpayerId,
    required String periodYm,
  });

  Future<Form2306CertificateResult> generateForm2306({
    required String workspaceId,
    required String taxpayerId,
    required String period,
    String? supplierTin,
    bool archiveToStorage = false,
  });

  Future<Annual1604ReturnResult> generateAnnual1604Return({
    required String workspaceId,
    required String taxpayerId,
    required String formCode,
    required int taxYear,
    bool archiveToStorage = false,
  });

  Future<CasAnnexReadinessReport> evaluateCasAnnexReadiness({
    required String workspaceId,
    required String taxpayerId,
  });

  Future<Map<String, dynamic>> archiveBinaryPdfToStorage({
    required String workspaceId,
    required String filename,
    required Uint8List pdfBytes,
    String? taxpayerId,
  });

  Future<List<ProductCatalogItemModel>> fetchProductCatalog({
    required String workspaceId,
    bool activeOnly = false,
  });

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
  });

  Future<bool> deleteProductCatalogItem({
    required String workspaceId,
    required String id,
  });

  Future<Map<String, dynamic>> pullErpInvoices({
    required String workspaceId,
    required String connectionId,
    String? taxpayerId,
  });

  Future<ErpConnectionModel> recordAgentHeartbeat({
    required String workspaceId,
    String? connectionId,
    int pendingFiles = 0,
    String? agentVersion,
  });

  Future<List<ReconciliationRunModel>> fetchReconciliations({
    required String workspaceId,
  });

  Future<List<CompliancePermitModel>> fetchPermits({
    required String workspaceId,
  });

  Future<CompliancePermitModel> upsertPermit({
    required String workspaceId,
    required Map<String, dynamic> body,
  });

  Future<List<KeyHistoryEntryModel>> fetchKeyHistory({
    required String workspaceId,
  });

  Future<List<ComplianceAlertModel>> fetchAlerts({
    required String workspaceId,
  });

  Future<void> resolveAlert({
    required String workspaceId,
    required String alertId,
  });
}

class LiveSupabaseEisTransport implements EisSupabaseTransport {
  @override
  final String projectUrl;
  // final SupabaseClient _client;
  //
  // LiveSupabaseEisTransport({
  //   required String url,
  //   required String publishableKey,
  //   SupabaseClient? client,
  // })  : projectUrl = url.replaceAll(RegExp(r'/+$'), ''),
  //       _client =
  //           client ??
  //           SupabaseClient(
  //             url.replaceAll(RegExp(r'/+$'), ''),
  //             publishableKey,
  //           );
  //
  // @override
  // Future<void> dispose() => _client.dispose();
  // Gene - Nov, 24, 2026: Lazily initialize SupabaseClient so constructing transport does not spawn background isolates or refresh timers until used.
  // final String publishableKey;
  // SupabaseClient? _clientInstance;
  //
  // LiveSupabaseEisTransport({
  //   required String url,
  //   required this.publishableKey,
  //   SupabaseClient? client,
  // })  : projectUrl = url.replaceAll(RegExp(r'/+$'), ''),
  //       _clientInstance = client;
  //
  // SupabaseClient get _client =>
  //     _clientInstance ??= SupabaseClient(projectUrl, publishableKey);
  //
  // @override
  // Future<void> dispose() async {
  //   final client = _clientInstance;
  //   _clientInstance = null;
  //   if (client != null) {
  //     await client.dispose();
  //   }
  // }
  // Gene - Dec, 4, 2026: persist and recover Supabase auth sessions across browser reloads
  final String publishableKey;
  final LocalStorage _localStorage;
  SupabaseClient? _clientInstance;
  StreamSubscription<AuthState>? _authSub;
  bool _sessionRestored = false;
  // Gene - Dec, 25, 2026: track active password-recovery link callback so auth screen prompts for new password
  bool _passwordRecoveryPending = false;

  LiveSupabaseEisTransport({
    required String url,
    required this.publishableKey,
    SupabaseClient? client,
    LocalStorage? localStorage,
  })  : projectUrl = url.replaceAll(RegExp(r'/+$'), ''),
        _clientInstance = client,
        _localStorage =
            localStorage ??
            SharedPreferencesLocalStorage(
              persistSessionKey:
                  'sb-${Uri.tryParse(url)?.host ?? 'eis'}-auth-token',
            ) {
    validateClientConfig(url: projectUrl, publishableKey: publishableKey);
  }

  // Gene - Dec, 24, 2026: reject plaintext remote URLs and server-side secret keys in client config
  static void validateClientConfig({
    required String url,
    required String publishableKey,
  }) {
    final trimmedUrl = url.trim();
    final uri = Uri.tryParse(trimmedUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw ArgumentError('Supabase URL must be a valid http(s) URL.');
    }
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final isLocalHost =
        host == 'localhost' || host == '127.0.0.1' || host == '10.0.2.2';
    if (scheme != 'https' && !(scheme == 'http' && isLocalHost)) {
      throw ArgumentError(
        'Supabase URL must use HTTPS unless pointing at localhost, 127.0.0.1, or 10.0.2.2.',
      );
    }

    final cleanKey = publishableKey.trim();
    if (cleanKey.isEmpty) {
      throw ArgumentError('Supabase publishable/anon key is required.');
    }
    if (cleanKey.startsWith('sb_secret_')) {
      throw ArgumentError(
        'Refusing to use a Supabase secret key (sb_secret_*) in the client app.',
      );
    }
    final parts = cleanKey.split('.');
    if (parts.length == 3) {
      try {
        final payloadJson = utf8.decode(
          base64Url.decode(base64Url.normalize(parts[1])),
        );
        final decoded = jsonDecode(payloadJson);
        if (decoded is Map && decoded['role'] == 'service_role') {
          throw ArgumentError(
            'Refusing to use a service_role JWT in the client app.',
          );
        }
      } on ArgumentError {
        rethrow;
      } catch (_) {
        // Non-JWT or opaque key format; leave verification to Supabase.
      }
    }
  }

  SupabaseClient get _client {
    final existing = _clientInstance;
    if (existing != null) {
      _ensureAuthListenerAttached(existing);
      return existing;
    }
    final created = SupabaseClient(projectUrl, publishableKey);
    _clientInstance = created;
    _ensureAuthListenerAttached(created);
    return created;
  }

  void _ensureAuthListenerAttached(SupabaseClient client) {
    if (_authSub != null) return;
    _authSub = client.auth.onAuthStateChange.listen(
      (authState) async {
        // Gene - Dec, 25, 2026: flag password recovery event so user completes new-password form before entering shell
        if (authState.event == AuthChangeEvent.passwordRecovery) {
          _passwordRecoveryPending = true;
        }
        final session = authState.session;
        if (session != null) {
          await _localStorage.initialize();
          await _localStorage.persistSession(jsonEncode(session.toJson()));
        } else if (authState.event == AuthChangeEvent.signedOut) {
          _passwordRecoveryPending = false;
          await _localStorage.initialize();
          await _localStorage.removePersistedSession();
        }
      },
      // Ignore auth stream errors emitted during failed background token recovery.
      onError: (Object _, StackTrace _) {},
    );
  }

  Future<void> _ensureSessionRestored() async {
    if (_sessionRestored) return;
    _sessionRestored = true;
    await _localStorage.initialize();
    final client = _client;
    // Gene - Dec, 25, 2026: recover password-reset / auth callback tokens from browser URL on web startup
    if (kIsWeb) {
      final baseUri = Uri.base;
      final hasRecoveryFragment = baseUri.fragment.contains('type=recovery');
      final hasAuthCallback =
          baseUri.fragment.contains('access_token=') ||
          baseUri.queryParameters.containsKey('code') ||
          hasRecoveryFragment;
      if (hasAuthCallback) {
        try {
          await client.auth.getSessionFromUrl(baseUri);
          if (hasRecoveryFragment ||
              baseUri.queryParameters['type'] == 'recovery') {
            _passwordRecoveryPending = true;
          }
        } catch (_) {
          // Ignore malformed or expired callback params and continue normal restoration.
        }
      }
    }
    if (client.auth.currentSession != null) return;
    if (!await _localStorage.hasAccessToken()) return;
    final saved = await _localStorage.accessToken();
    if (saved == null || saved.trim().isEmpty) return;
    try {
      final decoded = jsonDecode(saved);
      if (decoded is! Map<String, dynamic>) {
        await _localStorage.removePersistedSession();
        return;
      }
      await client.auth.recoverSession(saved);
    } catch (_) {
      await _localStorage.removePersistedSession();
    }
  }

  @override
  Future<void> dispose() async {
    await _authSub?.cancel();
    _authSub = null;
    final client = _clientInstance;
    _clientInstance = null;
    if (client != null) {
      await client.dispose();
    }
  }

  /*
  Future<Map<String, dynamic>> _invokeJson(
    String functionName,
    Map<String, dynamic> body,
  ) async {
    try {
      final res = await _client.functions.invoke(functionName, body: body);
  */
  // Gene - Dec, 25, 2026: support optional HTTP headers (such as Idempotency-Key) on Edge Function calls
  Future<Map<String, dynamic>> _invokeJson(
    String functionName,
    Map<String, dynamic> body, {
    Map<String, String>? headers,
  }) async {
    try {
      final res = await _client.functions.invoke(
        functionName,
        body: body,
        headers: headers,
      );
      final data = res.data;
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return Map<String, dynamic>.from(data);
      if (data is String && data.trim().isNotEmpty) {
        final decoded = jsonDecode(data);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      }
      return const {};
    } on FunctionException catch (e) {
      final details = e.details;
      final message = (details is Map && details['error'] != null)
          ? details['error'].toString()
          : (e.reasonPhrase ?? 'Edge Function $functionName failed (${e.status})');
      throw Exception(message);
    }
  }

  // Gene - Dec, 5, 2026: map GoTrue MFA factors cleanly from User
  List<MfaFactorInfo> _extractFactors(User user) {
    return (user.factors ?? const <Factor>[])
        .map(
          (f) => MfaFactorInfo(
            id: f.id,
            friendlyName: (f.friendlyName?.trim().isNotEmpty ?? false)
                ? f.friendlyName!.trim()
                : 'Authenticator App',
            factorType: f.factorType.name,
            status: f.status.name,
            createdAt: f.createdAt.toIso8601String(),
          ),
        )
        .toList();
  }

  /*
  @override
  Future<EisAuthSessionState> getSessionState({
    String? preferredWorkspaceId,
  }) async {
    // Gene - Dec, 4, 2026: restore persisted browser session before checking currentUser
    await _ensureSessionRestored();
    final user = _client.auth.currentUser;
    if (user == null) {
      return const EisAuthSessionState.unauthenticated();
    }
    final res = await _invokeJson('eis-workspace', {
      'action': 'me',
      'workspaceId': ?preferredWorkspaceId,
    });
    ...
    return EisAuthSessionState(
      isAuthenticated: true,
      userId: res['userId']?.toString() ?? user.id,
      email: res['email']?.toString() ?? user.email,
      workspaces: workspaces,
      activeWorkspace: active,
    );
  }
  */
  // Gene - Dec, 5, 2026: gate workspace loading behind AAL2 when user has verified MFA factors
  @override
  Future<EisAuthSessionState> getSessionState({
    String? preferredWorkspaceId,
  }) async {
    await _ensureSessionRestored();
    final user = _client.auth.currentUser;
    if (user == null) {
      return const EisAuthSessionState.unauthenticated();
    }

    final factors = _extractFactors(user);
    final hasVerified = factors.any((f) => f.status == 'verified');
    var currentAal = 'aal1';
    var nextAal = hasVerified ? 'aal2' : 'aal1';
    try {
      final aalInfo = _client.auth.mfa.getAuthenticatorAssuranceLevel();
      currentAal = aalInfo.currentLevel?.name ?? 'aal1';
      nextAal = aalInfo.nextLevel?.name ?? nextAal;
    } catch (_) {
      // Ignore malformed JWT payloads in mocked unit test sessions.
    }

    if (_passwordRecoveryPending) {
      return EisAuthSessionState(
        isAuthenticated: true,
        userId: user.id,
        email: user.email,
        currentAal: currentAal,
        nextAal: nextAal,
        mfaFactors: factors,
        passwordRecoveryPending: true,
      );
    }

    if (currentAal != 'aal2' && nextAal == 'aal2' && hasVerified) {
      return EisAuthSessionState(
        isAuthenticated: true,
        userId: user.id,
        email: user.email,
        mfaRequired: true,
        currentAal: currentAal,
        nextAal: nextAal,
        mfaFactors: factors,
      );
    }

    final res = await _invokeJson('eis-workspace', {
      'action': 'me',
      'workspaceId': ?preferredWorkspaceId,
    });
    final rawList = (res['workspaces'] as List<dynamic>?) ?? const [];
    final workspaces = rawList
        .map(
          (e) => WorkspaceMembershipModel.fromJson(
            Map<String, dynamic>.from(e as Map),
          ),
        )
        .toList();

    WorkspaceMembershipModel? active;
    if (workspaces.isNotEmpty) {
      if (preferredWorkspaceId != null) {
        active = workspaces
            .where((w) => w.workspaceId == preferredWorkspaceId)
            .firstOrNull;
      }
      active ??= workspaces.first;
    }

    return EisAuthSessionState(
      isAuthenticated: true,
      userId: res['userId']?.toString() ?? user.id,
      email: res['email']?.toString() ?? user.email,
      workspaces: workspaces,
      activeWorkspace: active,
      mfaRequired: false,
      currentAal: currentAal,
      nextAal: nextAal,
      mfaFactors: factors,
    );
  }

  // @override
  // Future<EisAuthSessionState> signIn({
  //   required String email,
  //   required String password,
  // }) async {
  //   await _client.auth.signInWithPassword(
  //     email: email.trim(),
  //     password: password,
  //   );
  //   return getSessionState();
  // }
  //
  // @override
  // Future<EisAuthSessionState> signUp({
  //   required String email,
  //   required String password,
  // }) async {
  //   final res = await _client.auth.signUp(
  //     email: email.trim(),
  //     password: password,
  //   );
  //   if (res.session == null) {
  //     throw Exception(
  //       'Check your email inbox to confirm your account before signing in.',
  //     );
  //   }
  //   return getSessionState();
  // }
  //
  // @override
  // Future<void> signOut() async {
  //   await _client.auth.signOut();
  // }
  // Gene - Dec, 4, 2026: save and clear persisted auth sessions on sign-in, sign-up, and sign-out
  /*
  @override
  Future<EisAuthSessionState> signIn({
    required String email,
    required String password,
  }) async {
    await _localStorage.initialize();
    _sessionRestored = true;
    final res = await _client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
    if (res.session != null) {
      await _localStorage.persistSession(jsonEncode(res.session!.toJson()));
    }
    return getSessionState();
  }
  */
  // Gene - Dec, 5, 2026: normalize invalid credential errors on sign-in
  @override
  Future<EisAuthSessionState> signIn({
    required String email,
    required String password,
  }) async {
    await _localStorage.initialize();
    _sessionRestored = true;
    try {
      final res = await _client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      if (res.session != null) {
        await _localStorage.persistSession(jsonEncode(res.session!.toJson()));
      }
      return await getSessionState();
    } on AuthException catch (e) {
      final msg = e.message.toLowerCase();
      if (msg.contains('invalid login credentials') ||
          e.code == 'invalid_credentials') {
        throw Exception('Invalid email or password.');
      }
      rethrow;
    }
  }

  @override
  Future<EisAuthSessionState> signUp({
    required String email,
    required String password,
  }) async {
    await _localStorage.initialize();
    _sessionRestored = true;
    final res = await _client.auth.signUp(
      email: email.trim(),
      password: password,
    );
    if (res.session == null) {
      throw Exception(
        'Check your email inbox to confirm your account before signing in.',
      );
    }
    await _localStorage.persistSession(jsonEncode(res.session!.toJson()));
    return getSessionState();
  }

  /*
  @override
  Future<void> signOut() async {
    await _localStorage.initialize();
    try {
      await _client.auth.signOut();
    } finally {
      await _localStorage.removePersistedSession();
    }
  }
  */
  // Gene - Dec, 5, 2026: add global sign-out scope, password reset/update, and TOTP MFA methods
  @override
  Future<void> signOut({bool globalScope = false}) async {
    await _localStorage.initialize();
    _passwordRecoveryPending = false;
    try {
      await _client.auth.signOut(
        scope: globalScope ? SignOutScope.global : SignOutScope.local,
      );
    } finally {
      await _localStorage.removePersistedSession();
    }
  }

  @override
  Future<void> sendPasswordResetEmail({
    required String email,
    String? redirectTo,
  }) async {
    await _client.auth.resetPasswordForEmail(
      email.trim(),
      redirectTo: redirectTo,
    );
  }

  /*
  @override
  Future<void> updatePassword({required String newPassword}) async {
    await _client.auth.updateUser(UserAttributes(password: newPassword));
  }
  */
  // Gene - Dec, 25, 2026: clear passwordRecoveryPending after password update and persist refreshed session
  @override
  Future<void> updatePassword({required String newPassword}) async {
    await _client.auth.updateUser(UserAttributes(password: newPassword));
    _passwordRecoveryPending = false;
    final session = _client.auth.currentSession;
    if (session != null) {
      await _localStorage.initialize();
      await _localStorage.persistSession(jsonEncode(session.toJson()));
    }
  }

  @override
  Future<MfaEnrollmentResult> enrollTotpMfa({
    String friendlyName = 'BIR EIS Authenticator',
  }) async {
    final res = await _client.auth.mfa.enroll(
      factorType: FactorType.totp,
      issuer: 'BIR EIS Compliance Hub',
      friendlyName: friendlyName,
    );
    final totp = res.totp;
    if (totp == null) {
      throw Exception('Failed to generate TOTP authenticator secret.');
    }
    return MfaEnrollmentResult(
      factorId: res.id,
      secret: totp.secret,
      uri: totp.uri,
      qrCodeSvg: totp.qrCode,
      friendlyName: friendlyName,
    );
  }

  @override
  Future<EisAuthSessionState> verifyTotpMfa({
    required String factorId,
    required String code,
    String? preferredWorkspaceId,
  }) async {
    await _client.auth.mfa.challengeAndVerify(
      factorId: factorId,
      code: code.trim(),
    );
    final session = _client.auth.currentSession;
    if (session != null) {
      await _localStorage.initialize();
      await _localStorage.persistSession(jsonEncode(session.toJson()));
    }
    return getSessionState(preferredWorkspaceId: preferredWorkspaceId);
  }

  @override
  Future<void> unenrollMfa({required String factorId}) async {
    await _client.auth.mfa.unenroll(factorId);
    await _client.auth.refreshSession();
  }

  @override
  Future<void> logAuthEvent({
    required String workspaceId,
    required String eventType,
    String? details,
  }) async {
    await _invokeJson('eis-workspace', {
      'action': 'log_auth_event',
      'workspaceId': workspaceId,
      'eventType': eventType,
      'details': ?details,
    });
  }

  @override
  Future<WorkspaceMembershipModel> bootstrapWorkspace({
    required String workspaceName,
    bool seedDemo = true,
  }) async {
    final res = await _invokeJson('eis-workspace', {
      'action': 'bootstrap',
      'workspaceName': workspaceName,
      'seedDemo': seedDemo,
    });
    final membership =
        (res['membership'] as Map?)?.cast<String, dynamic>() ?? const {};
    return WorkspaceMembershipModel.fromJson(membership);
  }

  // Gene - Dec, 25, 2026: accept workspace invitation token via eis-workspace
  @override
  Future<WorkspaceMembershipModel> acceptWorkspaceInvite({
    required String inviteToken,
  }) async {
    final res = await _invokeJson('eis-workspace', {
      'action': 'accept_invite',
      'inviteToken': inviteToken.trim(),
    });
    final membership =
        (res['membership'] as Map?)?.cast<String, dynamic>() ?? const {};
    return WorkspaceMembershipModel.fromJson(membership);
  }

  @override
  Future<List<WorkspaceMemberRecord>> fetchWorkspaceMembers({
    required String workspaceId,
  }) async {
    final res = await _invokeJson('eis-workspace', {
      'action': 'me',
      'workspaceId': workspaceId,
    });
    final raw = (res['members'] as List<dynamic>?) ?? const [];
    return raw
        .map(
          (e) => WorkspaceMemberRecord.fromJson(
            Map<String, dynamic>.from(e as Map),
          ),
        )
        .toList();
  }

  @override
  Future<WorkspaceMemberRecord> upsertWorkspaceMember({
    required String workspaceId,
    required String email,
    required EisUserRole role,
  }) async {
    final res = await _invokeJson('eis-workspace', {
      'action': 'upsert_member',
      'workspaceId': workspaceId,
      'email': email,
      'role': role.apiValue,
    });
    return WorkspaceMemberRecord.fromJson(res);
  }

  /*
  @override
  Future<Map<String, dynamic>> createWebhookKey({
    required String workspaceId,
    required String connector,
    required String label,
  }) async {
    return _invokeJson('eis-workspace', {
      'action': 'create_webhook_key',
      'workspaceId': workspaceId,
      'connector': connector,
      'label': label,
    });
  }
  */
  // Gene - Dec, 5, 2026: pass optional webhook key expiry, rate limit, and connectionId
  @override
  Future<Map<String, dynamic>> createWebhookKey({
    required String workspaceId,
    required String connector,
    required String label,
    int? expiresInDays,
    int? rateLimitPerMin,
    String? connectionId,
  }) async {
    return _invokeJson('eis-workspace', {
      'action': 'create_webhook_key',
      'workspaceId': workspaceId,
      'connector': connector,
      'label': label,
      'expiresInDays': ?expiresInDays,
      'rateLimitPerMin': ?rateLimitPerMin,
      'connectionId': ?connectionId,
    });
  }

  // Gene - Dec, 4, 2026: list and revoke ERP/desktop bridge webhook keys in Supabase
  @override
  Future<List<Map<String, dynamic>>> listWebhookKeys({
    required String workspaceId,
  }) async {
    final res = await _invokeJson('eis-workspace', {
      'action': 'list_webhook_keys',
      'workspaceId': workspaceId,
    });
    final raw = (res['keys'] as List<dynamic>?) ?? const [];
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  @override
  Future<void> revokeWebhookKey({
    required String workspaceId,
    required String keyId,
  }) async {
    await _invokeJson('eis-workspace', {
      'action': 'revoke_webhook_key',
      'workspaceId': workspaceId,
      'keyId': keyId,
    });
  }

  @override
  Future<DashboardSummaryModel> fetchDashboard({
    required String workspaceId,
    String? taxpayerId,
  }) async {
    final json = await _invokeJson('eis-workspace', {
      'action': 'dashboard',
      'workspaceId': workspaceId,
      'taxpayerId': ?taxpayerId,
    });
    return DashboardSummaryModel.fromJson(json);
  }

  @override
  Future<List<TaxpayerProfileModel>> fetchTaxpayers({
    required String workspaceId,
  }) async {
    final rows = await _client
        .from('taxpayers')
        .select('*, taxpayer_branches(*)')
        .eq('workspace_id', workspaceId)
        .order('created_at', ascending: true);

    return rows.map((row) {
      final r = Map<String, dynamic>.from(row);
      final rawBranches = (r['taxpayer_branches'] as List<dynamic>?) ?? const [];
      final branches = rawBranches
          .map((b) {
            final bm = Map<String, dynamic>.from(b as Map);
            return {
              'branchCd': bm['branch_cd'],
              'branchName': bm['branch_name'],
              'address': bm['address'],
              'lastSequence': bm['last_sequence'],
              'invoicePrefix': bm['invoice_prefix'],
            };
          })
          .toList()
        ..sort(
          (a, b) => (a['branchCd']?.toString() ?? '').compareTo(
            b['branchCd']?.toString() ?? '',
          ),
        );

      return TaxpayerProfileModel.fromJson({
        'id': r['id'],
        'workspaceId': r['workspace_id'],
        'tin': r['tin'],
        'taxType': r['tax_type'],
        'registeredName': r['registered_name'],
        'businessName': r['business_name'],
        'email': r['email'],
        'eisCertId': r['eis_cert_id'],
        'pttNumber': r['ptt_number'],
        'keyId': r['key_id'],
        'publicKeyPem': r['public_key_json'],
        'branches': branches,
      });
    }).toList();
  }

  // Gene - Dec, 25, 2026: paginate PostgREST selects past 1000-row cap for invoices and CAS Trial Balance
  Future<List<Map<String, dynamic>>> _fetchAllRows(
    Future<List<dynamic>> Function(int from, int to) fetchPage, {
    int pageSize = 1000,
    int maxRows = 50000,
  }) async {
    final out = <Map<String, dynamic>>[];
    for (var from = 0; from < maxRows; from += pageSize) {
      final to = (from + pageSize - 1) < maxRows ? from + pageSize - 1 : maxRows - 1;
      final page = await fetchPage(from, to);
      for (final row in page) {
        out.add(Map<String, dynamic>.from(row as Map));
      }
      if (page.length < pageSize) break;
    }
    return out;
  }

  @override
  Future<List<StoredInvoiceModel>> fetchInvoices({
    required String workspaceId,
    String? taxpayerId,
  }) async {
    /*
    var query = _client
        .from('invoices')
        .select('*')
        .eq('workspace_id', workspaceId);
    if (taxpayerId != null && taxpayerId.isNotEmpty) {
      query = query.eq('taxpayer_id', taxpayerId);
    }
    final rows = await query.order('created_at', ascending: false);
    */
    final rows = await _fetchAllRows((from, to) {
      var query = _client
          .from('invoices')
          .select('*')
          .eq('workspace_id', workspaceId);
      if (taxpayerId != null && taxpayerId.isNotEmpty) {
        query = query.eq('taxpayer_id', taxpayerId);
      }
      return query.order('created_at', ascending: false).range(from, to);
    });

    return rows.map((r) {
      return StoredInvoiceModel.fromJson({
        'id': r['id'],
        'taxpayerId': r['taxpayer_id'],
        'branchCd': r['branch_cd'],
        'sourceSystem': r['source_system'],
        'direction': r['direction'],
        'isPaid': r['is_paid'],
        'amountPaid': r['amount_paid'],
        'paymentStatus': r['payment_status'],
        'dueDate': r['due_date'],
        'status': r['status'],
        'retryCount': r['retry_count'],
        'threeDayDeadlineAt': r['three_day_deadline_at'],
        'payload': r['payload'],
        'jwsToken': r['jws_token'],
        'aesEnvelope': r['aes_envelope'],
        'lastReceipt': r['last_receipt'],
      });
    }).toList();
  }

  @override
  Future<void> updateGatewayConfig({
    required String workspaceId,
    String? mode,
    bool? simulateOutage,
  }) async {
    await _invokeJson('eis-workspace', {
      'action': 'update_gateway_config',
      'workspaceId': workspaceId,
      'mode': ?mode,
      'simulateOutage': ?simulateOutage,
    });
  }

  @override
  Future<Map<String, dynamic>> processRetryQueue({
    required String workspaceId,
  }) async {
    return _invokeJson('eis-invoices', {
      'action': 'retry_queue',
      'workspaceId': workspaceId,
    });
  }

  /*
  @override
  Future<StoredInvoiceModel> createInvoice({
    required String workspaceId,
    required Map<String, dynamic> payload,
  }) async {
    final json = await _invokeJson('eis-invoices', {
      'action': 'create',
      'workspaceId': workspaceId,
      'payload': payload,
    });
    return StoredInvoiceModel.fromJson(json);
  }
  */
  // Gene - Dec, 25, 2026: attach Idempotency-Key header when creating Supabase invoices
  @override
  Future<StoredInvoiceModel> createInvoice({
    required String workspaceId,
    required Map<String, dynamic> payload,
    String? idempotencyKey,
  }) async {
    final cleanKey = idempotencyKey?.trim();
    final json = await _invokeJson(
      'eis-invoices',
      {
        'action': 'create',
        'workspaceId': workspaceId,
        'payload': payload,
      },
      headers: (cleanKey != null && cleanKey.isNotEmpty)
          ? {'Idempotency-Key': cleanKey}
          : null,
    );
    return StoredInvoiceModel.fromJson(json);
  }

  /*
  @override
  Future<StoredInvoiceModel> issueCreditMemo({
    required String workspaceId,
    required String invoiceId,
    required String reason,
  }) async {
    final json = await _invokeJson('eis-invoices', {
      'action': 'credit_memo',
      'workspaceId': workspaceId,
      'invoiceId': invoiceId,
      'reason': reason,
    });
    return StoredInvoiceModel.fromJson(json);
  }
  */
  // Gene - Dec, 25, 2026: pass optional partial items and correctionCd to eis-invoices
  @override
  Future<StoredInvoiceModel> issueCreditMemo({
    required String workspaceId,
    required String invoiceId,
    required String reason,
    String correctionCd = '01',
    List<Map<String, dynamic>>? items,
  }) async {
    final json = await _invokeJson('eis-invoices', {
      'action': 'credit_memo',
      'workspaceId': workspaceId,
      'invoiceId': invoiceId,
      'reason': reason,
      'correctionCd': correctionCd,
      if (items != null && items.isNotEmpty) 'items': items,
    });
    return StoredInvoiceModel.fromJson(json);
  }

  @override
  Future<StoredInvoiceModel> syncConnector({
    required String workspaceId,
    required String connector,
    required Map<String, dynamic> payload,
    String? taxpayerId,
  }) async {
    final json = await _invokeJson('eis-connectors', {
      'action': connector,
      'workspaceId': workspaceId,
      'taxpayerId': ?taxpayerId,
      'payload': payload,
    });
    return StoredInvoiceModel.fromJson(json);
  }

  @override
  Future<int> importCsvBatch({
    required String workspaceId,
    required String csv,
    String? taxpayerId,
  }) async {
    final json = await _invokeJson('eis-connectors', {
      'action': 'csv',
      'workspaceId': workspaceId,
      'taxpayerId': ?taxpayerId,
      'csv': csv,
    });
    return (json['importedCount'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<CasBooksDataModel> fetchCasBooks({
    required String workspaceId,
    String? taxpayerId,
    String bookType = 'ALL',
  }) async {
    /*
    var query = _client
        .from('cas_journal_entries')
        .select('*, cas_journal_lines(*)')
        .eq('workspace_id', workspaceId);
    if (taxpayerId != null && taxpayerId.isNotEmpty) {
      query = query.eq('taxpayer_id', taxpayerId);
    }
    final rows = await query.order('created_at', ascending: false);
    */
    // Gene - Dec, 25, 2026: paginate CAS journal entries so client Trial Balance never drops rows past 1000
    final rows = await _fetchAllRows((from, to) {
      var query = _client
          .from('cas_journal_entries')
          .select('*, cas_journal_lines(*)')
          .eq('workspace_id', workspaceId);
      if (taxpayerId != null && taxpayerId.isNotEmpty) {
        query = query.eq('taxpayer_id', taxpayerId);
      }
      return query.order('created_at', ascending: false).range(from, to);
    });

    final allEntries = rows.map((r) {
      final rawLines = (r['cas_journal_lines'] as List<dynamic>?) ?? const [];
      final sortedLines = rawLines
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList()
        ..sort(
          (a, b) => ((a['line_no'] as num?)?.toInt() ?? 0).compareTo(
            (b['line_no'] as num?)?.toInt() ?? 0,
          ),
        );

      return CasJournalEntryModel.fromJson({
        'id': r['id'],
        'bookType': r['book_type'],
        'entryDate': r['entry_date'],
        'referenceNo': r['reference_no'],
        'eisUniqueId': r['eis_unique_id'],
        'counterpartyName': r['counterparty_name'],
        'particulars': r['particulars'],
        'totalDebit': r['total_debit'],
        'totalCredit': r['total_credit'],
        'lines': sortedLines
            .map(
              (ln) => {
                'accountCode': ln['account_code'],
                'accountName': ln['account_name'],
                'debit': ln['debit'],
                'credit': ln['credit'],
              },
            )
            .toList(),
      });
    }).toList();

    final aggCents = <String, ({int debit, int credit})>{};
    for (final entry in allEntries) {
      for (final ln in entry.lines) {
        final cur = aggCents[ln.accountCode] ?? (debit: 0, credit: 0);
        aggCents[ln.accountCode] = (
          debit: cur.debit + (ln.debit * 100).round(),
          credit: cur.credit + (ln.credit * 100).round(),
        );
      }
    }

    var totalDebitsCents = 0;
    var totalCreditsCents = 0;
    final tbRows = <TrialBalanceRowModel>[];
    // Gene - Dec, 30, 2026: include workspace custom COA accounts in Trial Balance when present
    List<ChartOfAccountItem> mergedCoa = pfrsChartOfAccounts;
    try {
      mergedCoa = await fetchChartOfAccounts(workspaceId: workspaceId);
    } catch (_) {
      mergedCoa = pfrsChartOfAccounts;
    }
    // for (final acct in pfrsChartOfAccounts) {
    for (final acct in mergedCoa) {
      final val = aggCents[acct.code];
      if (val == null) continue;
      totalDebitsCents += val.debit;
      totalCreditsCents += val.credit;
      final netCents = acct.normalBalance == 'DEBIT'
          ? val.debit - val.credit
          : val.credit - val.debit;
      tbRows.add(
        TrialBalanceRowModel(
          accountCode: acct.code,
          accountName: acct.name,
          category: acct.category,
          debitTotal: val.debit / 100.0,
          creditTotal: val.credit / 100.0,
          netBalance: netCents / 100.0,
        ),
      );
    }

    final filteredEntries = (bookType != 'ALL' && bookType != 'GL')
        ? allEntries.where((e) => e.bookType == bookType).toList()
        : allEntries;

    return CasBooksDataModel(
      entries: filteredEntries,
      trialBalanceRows: tbRows,
      totalDebits: totalDebitsCents / 100.0,
      totalCredits: totalCreditsCents / 100.0,
      isBalanced: (totalDebitsCents - totalCreditsCents).abs() <= 1,
    );
  }

  @override
  Future<StatutoryReportModel> fetchSlsp({
    required String workspaceId,
    String? taxpayerId,
    required String kind,
    String period = '202611',
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  }) async {
    final json = await _invokeJson('eis-reports', {
      'action': 'slsp',
      'workspaceId': workspaceId,
      'taxpayerId': ?taxpayerId,
      'kind': kind,
      'period': period,
      'filterByPeriod': filterByPeriod,
      'archiveToStorage': archiveToStorage,
    });
    return StatutoryReportModel.fromJson(json);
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
    final json = await _invokeJson('eis-reports', {
      'action': 'withholding',
      'workspaceId': workspaceId,
      'taxpayerId': ?taxpayerId,
      'kind': kind,
      'period': period,
      'filterByPeriod': filterByPeriod,
      'archiveToStorage': archiveToStorage,
    });
    return StatutoryReportModel.fromJson(json);
  }

  @override
  Future<Map<String, dynamic>> fetchForm2307({
    required String workspaceId,
    required String invoiceId,
    bool archiveToStorage = false,
  }) async {
    return _invokeJson('eis-reports', {
      'action': 'form2307',
      'workspaceId': workspaceId,
      'invoiceId': invoiceId,
      'archiveToStorage': archiveToStorage,
    });
  }

  @override
  Future<AuditTrailResponseModel> fetchAuditTrail({
    required String workspaceId,
  }) async {
    final verificationRaw = await _client.rpc(
      'verify_workspace_audit_trail',
      params: {'p_workspace_id': workspaceId},
    );
    final rows = await _client
        .from('audit_trail_entries')
        .select('*')
        .eq('workspace_id', workspaceId)
        .order('seq', ascending: false)
        .limit(100);

    final verification = verificationRaw is Map
        ? Map<String, dynamic>.from(verificationRaw)
        : <String, dynamic>{'valid': true, 'totalEntries': rows.length};

    final entries = rows.map((row) {
      final r = Map<String, dynamic>.from(row);
      return {
        'seq': r['seq'],
        'id': r['audit_code'],
        'timestamp': r['recorded_at'],
        'actor': r['actor'],
        'action': r['action'],
        'taxpayerTin': r['taxpayer_tin'],
        'entityId': r['entity_id'],
        'details': r['details'],
        'prevHash': r['prev_hash'],
        'entryHash': r['entry_hash'],
      };
    }).toList();

    return AuditTrailResponseModel.fromJson({
      'verification': verification,
      'entries': entries,
    });
  }

  @override
  Future<void> registerTaxpayer({
    required String workspaceId,
    required Map<String, dynamic> body,
  }) async {
    await _invokeJson('eis-taxpayers', {
      'action': 'register',
      'workspaceId': workspaceId,
      ...body,
    });
  }

  // Gene - Dec, 25, 2026: call add_branch action on eis-taxpayers
  @override
  Future<void> addBranch({
    required String workspaceId,
    required String taxpayerId,
    required Map<String, dynamic> body,
  }) async {
    await _invokeJson('eis-taxpayers', {
      'action': 'add_branch',
      'workspaceId': workspaceId,
      'taxpayerId': taxpayerId,
      ...body,
    });
  }

  @override
  Future<void> rotateTaxpayerKeys({
    required String workspaceId,
    required String taxpayerId,
  }) async {
    await _invokeJson('eis-taxpayers', {
      'action': 'rotate_keys',
      'workspaceId': workspaceId,
      'taxpayerId': taxpayerId,
    });
  }

  // Gene - Dec, 5, 2026: wire debit memo and eis-middleware operations in LiveSupabaseEisTransport
  /*
  @override
  Future<StoredInvoiceModel> issueDebitMemo({
    required String workspaceId,
    required String invoiceId,
    required String reason,
  }) async {
    final json = await _invokeJson('eis-invoices', {
      'action': 'debit_memo',
      'workspaceId': workspaceId,
      'invoiceId': invoiceId,
      'reason': reason,
    });
    return StoredInvoiceModel.fromJson(json);
  }
  */
  // Gene - Dec, 25, 2026: wire partial debit memos, BIR status query, Form 2550Q/1601-EQ, and workspace MFA toggle
  @override
  Future<StoredInvoiceModel> issueDebitMemo({
    required String workspaceId,
    required String invoiceId,
    required String reason,
    String correctionCd = '02',
    List<Map<String, dynamic>>? items,
  }) async {
    final json = await _invokeJson('eis-invoices', {
      'action': 'debit_memo',
      'workspaceId': workspaceId,
      'invoiceId': invoiceId,
      'reason': reason,
      'correctionCd': correctionCd,
      if (items != null && items.isNotEmpty) 'items': items,
    });
    return StoredInvoiceModel.fromJson(json);
  }

  @override
  Future<Map<String, dynamic>> queryInvoiceStatus({
    required String workspaceId,
    required String invoiceId,
  }) async {
    return _invokeJson('eis-invoices', {
      'action': 'query_status',
      'workspaceId': workspaceId,
      'invoiceId': invoiceId,
    });
  }

  @override
  Future<Form2550qReportModel> fetchForm2550q({
    required String workspaceId,
    String? taxpayerId,
    String period = '2026Q4',
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  }) async {
    final json = await _invokeJson('eis-reports', {
      'action': 'form_2550q',
      'workspaceId': workspaceId,
      'taxpayerId': ?taxpayerId,
      'period': period,
      'filterByPeriod': filterByPeriod,
      'archiveToStorage': archiveToStorage,
    });
    return Form2550qReportModel.fromJson(json);
  }

  @override
  Future<Form1601eqReportModel> fetchForm1601eq({
    required String workspaceId,
    String? taxpayerId,
    String period = '2026Q4',
    bool filterByPeriod = false,
    bool archiveToStorage = false,
  }) async {
    final json = await _invokeJson('eis-reports', {
      'action': 'form_1601eq',
      'workspaceId': workspaceId,
      'taxpayerId': ?taxpayerId,
      'period': period,
      'filterByPeriod': filterByPeriod,
      'archiveToStorage': archiveToStorage,
    });
    return Form1601eqReportModel.fromJson(json);
  }

  @override
  Future<bool> updateWorkspaceSecurityPolicy({
    required String workspaceId,
    required bool requireMfa,
  }) async {
    final json = await _invokeJson('eis-workspace', {
      'action': 'update_security_policy',
      'workspaceId': workspaceId,
      'requireMfa': requireMfa,
    });
    return json['requireMfa'] == true;
  }

  @override
  Future<List<ErpConnectionModel>> fetchErpConnections({
    required String workspaceId,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'list_connections',
      'workspaceId': workspaceId,
    });
    final raw = (res['connections'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => ErpConnectionModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  @override
  Future<ErpConnectionModel> upsertErpConnection({
    required String workspaceId,
    required Map<String, dynamic> body,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'upsert_connection',
      'workspaceId': workspaceId,
      ...body,
    });
    final map = (res['connection'] as Map?)?.cast<String, dynamic>() ?? res;
    return ErpConnectionModel.fromJson(map);
  }

  @override
  Future<List<TaxCodeMappingModel>> fetchTaxMappings({
    required String workspaceId,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'list_tax_mappings',
      'workspaceId': workspaceId,
    });
    final raw = (res['mappings'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => TaxCodeMappingModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  @override
  Future<TaxCodeMappingModel> upsertTaxMapping({
    required String workspaceId,
    required Map<String, dynamic> body,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'upsert_tax_mapping',
      'workspaceId': workspaceId,
      ...body,
    });
    final map = (res['mapping'] as Map?)?.cast<String, dynamic>() ?? res;
    return TaxCodeMappingModel.fromJson(map);
  }

  @override
  Future<List<CounterpartyModel>> fetchCounterparties({
    required String workspaceId,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'list_counterparties',
      'workspaceId': workspaceId,
    });
    final raw = (res['counterparties'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => CounterpartyModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  @override
  Future<CounterpartyModel> upsertCounterparty({
    required String workspaceId,
    required Map<String, dynamic> body,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'upsert_counterparty',
      'workspaceId': workspaceId,
      ...body,
    });
    final map = (res['counterparty'] as Map?)?.cast<String, dynamic>() ?? res;
    return CounterpartyModel.fromJson(map);
  }

  @override
  Future<List<DlqEntryModel>> fetchDlqEntries({
    required String workspaceId,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'list_dlq',
      'workspaceId': workspaceId,
    });
    final raw = (res['entries'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => DlqEntryModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> reprocessDlq({
    required String workspaceId,
    required String dlqId,
    required Map<String, dynamic> patch,
    String? note,
  }) async {
    return _invokeJson('eis-middleware', {
      'action': 'reprocess_dlq',
      'workspaceId': workspaceId,
      'dlqId': dlqId,
      'patch': patch,
      'note': ?note,
    });
  }

  @override
  Future<void> dismissDlq({
    required String workspaceId,
    required String dlqId,
    String? note,
  }) async {
    await _invokeJson('eis-middleware', {
      'action': 'dismiss_dlq',
      'workspaceId': workspaceId,
      'dlqId': dlqId,
      'note': ?note,
    });
  }

  @override
  Future<List<OutboundWebhookDeliveryModel>> fetchOutboundWebhooks({
    required String workspaceId,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'list_outbound_webhooks',
      'workspaceId': workspaceId,
    });
    final raw = (res['deliveries'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => OutboundWebhookDeliveryModel.fromJson(
              Map<String, dynamic>.from(e as Map),
            ))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> dispatchOutboundWebhooks({
    required String workspaceId,
  }) async {
    return _invokeJson('eis-middleware', {
      'action': 'dispatch_outbound_webhooks',
      'workspaceId': workspaceId,
    });
  }

  /*
  @override
  Future<ReconciliationRunModel> runReconciliation({
    required String workspaceId,
    String? taxpayerId,
    String? periodLabel,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'run_reconciliation',
      'workspaceId': workspaceId,
      'taxpayerId': ?taxpayerId,
      'periodLabel': ?periodLabel,
    });
    final map = (res['run'] as Map?)?.cast<String, dynamic>() ?? res;
    return ReconciliationRunModel.fromJson(map);
  }
  */
  // Gene - Dec, 30, 2026: forward optional erpControlRaw for 3-way reconciliation
  @override
  Future<ReconciliationRunModel> runReconciliation({
    required String workspaceId,
    String? taxpayerId,
    String? periodLabel,
    String? erpControlRaw,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'run_reconciliation',
      'workspaceId': workspaceId,
      'taxpayerId': ?taxpayerId,
      'periodLabel': ?periodLabel,
      if (erpControlRaw != null && erpControlRaw.trim().isNotEmpty)
        'erpControlRaw': erpControlRaw,
    });
    final map = (res['run'] as Map?)?.cast<String, dynamic>() ?? res;
    return ReconciliationRunModel.fromJson(map);
  }

  @override
  Future<List<ReconciliationRunModel>> fetchReconciliations({
    required String workspaceId,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'list_reconciliations',
      'workspaceId': workspaceId,
    });
    final raw = (res['runs'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => ReconciliationRunModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  @override
  Future<List<CompliancePermitModel>> fetchPermits({
    required String workspaceId,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'list_permits',
      'workspaceId': workspaceId,
    });
    final raw = (res['permits'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => CompliancePermitModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  @override
  Future<CompliancePermitModel> upsertPermit({
    required String workspaceId,
    required Map<String, dynamic> body,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'upsert_permit',
      'workspaceId': workspaceId,
      ...body,
    });
    final map = (res['permit'] as Map?)?.cast<String, dynamic>() ?? res;
    return CompliancePermitModel.fromJson(map);
  }

  @override
  Future<List<KeyHistoryEntryModel>> fetchKeyHistory({
    required String workspaceId,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'list_key_history',
      'workspaceId': workspaceId,
    });
    final raw = (res['keys'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => KeyHistoryEntryModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  @override
  Future<List<ComplianceAlertModel>> fetchAlerts({
    required String workspaceId,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'list_alerts',
      'workspaceId': workspaceId,
    });
    final raw = (res['alerts'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => ComplianceAlertModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  @override
  Future<void> resolveAlert({
    required String workspaceId,
    required String alertId,
  }) async {
    await _invokeJson('eis-middleware', {
      'action': 'resolve_alert',
      'workspaceId': workspaceId,
      'alertId': alertId,
    });
  }

  // Gene - Dec, 30, 2026: wire settlements, aging, COA, period locks, 2306/1604/Annex, PDF archive, SKU catalog, and ERP pull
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
    final res = await _invokeJson('eis-invoices', {
      'action': 'record_settlement',
      'workspaceId': workspaceId,
      'invoiceId': invoiceId,
      'settlementDate': settlementDate,
      'amountSettledPhp': amountSettledPhp,
      'cwt2307Amt': cwt2307Amt,
      'settlementCurrency': settlementCurrency,
      'settlementFxRate': settlementFxRate,
      'arClearedPhp': ?arClearedPhp,
      'paymentMethod': paymentMethod,
      'referenceNo': referenceNo,
    });
    final map = (res['settlement'] as Map?)?.cast<String, dynamic>() ?? res;
    return InvoiceSettlementRecord.fromJson(map);
  }

  @override
  Future<List<InvoiceSettlementRecord>> listSettlements({
    required String workspaceId,
    String? taxpayerId,
    String? invoiceId,
  }) async {
    final res = await _invokeJson('eis-invoices', {
      'action': 'list_settlements',
      'workspaceId': workspaceId,
      'taxpayerId': ?taxpayerId,
      'invoiceId': ?invoiceId,
    });
    final raw = (res['settlements'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => InvoiceSettlementRecord.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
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
    final res = await _invokeJson('eis-invoices', {
      'action': 'post_manual_journal',
      'workspaceId': workspaceId,
      'taxpayerId': taxpayerId,
      'branchCd': branchCd,
      'entryDate': entryDate,
      'referenceNo': referenceNo,
      'particulars': particulars,
      'counterpartyName': counterpartyName,
      'counterpartyTin': ?counterpartyTin,
      'lines': lines.map((l) => l.toJson()).toList(),
    });
    final map = (res['entry'] as Map?)?.cast<String, dynamic>() ?? res;
    return CasJournalEntry.fromJson(map);
  }

  @override
  Future<AgingReportResult> fetchAgingReport({
    required String workspaceId,
    required String taxpayerId,
    String direction = 'SALES',
    String? asOfDate,
  }) async {
    final res = await _invokeJson('eis-invoices', {
      'action': 'aging_report',
      'workspaceId': workspaceId,
      'taxpayerId': taxpayerId,
      'direction': direction,
      'asOfDate': ?asOfDate,
    });
    return AgingReportResult.fromJson(res);
  }

  @override
  Future<List<ChartOfAccountItem>> fetchChartOfAccounts({
    required String workspaceId,
  }) async {
    final res = await _invokeJson('eis-workspace', {
      'action': 'list_coa',
      'workspaceId': workspaceId,
    });
    final raw = (res['accounts'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => ChartOfAccountItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  @override
  Future<ChartOfAccountItem> upsertCustomAccount({
    required String workspaceId,
    required String code,
    required String name,
    required String category,
    String? normalBalance,
  }) async {
    final res = await _invokeJson('eis-workspace', {
      'action': 'upsert_coa',
      'workspaceId': workspaceId,
      'code': code,
      'name': name,
      'category': category,
      'normalBalance': ?normalBalance,
    });
    final map = (res['account'] as Map?)?.cast<String, dynamic>() ?? res;
    return ChartOfAccountItem.fromJson(map);
  }

  @override
  Future<List<FiscalPeriodLockRecord>> fetchFiscalPeriodLocks({
    required String workspaceId,
    String? taxpayerId,
  }) async {
    final res = await _invokeJson('eis-workspace', {
      'action': 'list_period_locks',
      'workspaceId': workspaceId,
      'taxpayerId': ?taxpayerId,
    });
    final raw = (res['locks'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => FiscalPeriodLockRecord.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  @override
  Future<FiscalPeriodLockRecord> closeFiscalPeriod({
    required String workspaceId,
    required String taxpayerId,
    required String periodYm,
  }) async {
    final res = await _invokeJson('eis-workspace', {
      'action': 'close_period',
      'workspaceId': workspaceId,
      'taxpayerId': taxpayerId,
      'periodYm': periodYm,
    });
    final map = (res['lock'] as Map?)?.cast<String, dynamic>() ?? res;
    return FiscalPeriodLockRecord.fromJson(map);
  }

  @override
  Future<FiscalPeriodLockRecord> unlockFiscalPeriod({
    required String workspaceId,
    required String taxpayerId,
    required String periodYm,
  }) async {
    final res = await _invokeJson('eis-workspace', {
      'action': 'unlock_period',
      'workspaceId': workspaceId,
      'taxpayerId': taxpayerId,
      'periodYm': periodYm,
    });
    final map = (res['lock'] as Map?)?.cast<String, dynamic>() ?? res;
    return FiscalPeriodLockRecord.fromJson(map);
  }

  @override
  Future<Form2306CertificateResult> generateForm2306({
    required String workspaceId,
    required String taxpayerId,
    required String period,
    String? supplierTin,
    bool archiveToStorage = false,
  }) async {
    final res = await _invokeJson('eis-reports', {
      'action': 'form_2306',
      'workspaceId': workspaceId,
      'taxpayerId': taxpayerId,
      'period': period,
      'supplierTin': ?supplierTin,
      'archiveToStorage': archiveToStorage,
    });
    return Form2306CertificateResult.fromJson(res);
  }

  @override
  Future<Annual1604ReturnResult> generateAnnual1604Return({
    required String workspaceId,
    required String taxpayerId,
    required String formCode,
    required int taxYear,
    bool archiveToStorage = false,
  }) async {
    final action = formCode.trim().toUpperCase() == '1604-F'
        ? 'form_1604f'
        : 'form_1604e';
    final res = await _invokeJson('eis-reports', {
      'action': action,
      'workspaceId': workspaceId,
      'taxpayerId': taxpayerId,
      'taxYear': taxYear,
      'archiveToStorage': archiveToStorage,
    });
    return Annual1604ReturnResult.fromJson(res);
  }

  @override
  Future<CasAnnexReadinessReport> evaluateCasAnnexReadiness({
    required String workspaceId,
    required String taxpayerId,
  }) async {
    final res = await _invokeJson('eis-reports', {
      'action': 'cas_annex_readiness',
      'workspaceId': workspaceId,
      'taxpayerId': taxpayerId,
    });
    return CasAnnexReadinessReport.fromJson(res);
  }

  @override
  Future<Map<String, dynamic>> archiveBinaryPdfToStorage({
    required String workspaceId,
    required String filename,
    required Uint8List pdfBytes,
    String? taxpayerId,
  }) async {
    return _invokeJson('eis-reports', {
      'action': 'archive_pdf',
      'workspaceId': workspaceId,
      'taxpayerId': ?taxpayerId,
      'filename': filename,
      'pdfBase64': base64Encode(pdfBytes),
    });
  }

  @override
  Future<List<ProductCatalogItemModel>> fetchProductCatalog({
    required String workspaceId,
    bool activeOnly = false,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'list_catalog',
      'workspaceId': workspaceId,
      'activeOnly': activeOnly,
    });
    final raw = (res['items'] as List<dynamic>?) ?? const [];
    return raw
        .map((e) => ProductCatalogItemModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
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
    final res = await _invokeJson('eis-middleware', {
      'action': 'upsert_catalog',
      'workspaceId': workspaceId,
      if (id != null && id.trim().isNotEmpty) 'id': id,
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
    });
    final map = (res['item'] as Map?)?.cast<String, dynamic>() ?? res;
    return ProductCatalogItemModel.fromJson(map);
  }

  @override
  Future<bool> deleteProductCatalogItem({
    required String workspaceId,
    required String id,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'delete_catalog',
      'workspaceId': workspaceId,
      'id': id,
    });
    return res['deleted'] == true;
  }

  @override
  Future<Map<String, dynamic>> pullErpInvoices({
    required String workspaceId,
    required String connectionId,
    String? taxpayerId,
  }) async {
    return _invokeJson('eis-middleware', {
      'action': 'pull_erp_invoices',
      'workspaceId': workspaceId,
      'connectionId': connectionId,
      'taxpayerId': ?taxpayerId,
    });
  }

  @override
  Future<ErpConnectionModel> recordAgentHeartbeat({
    required String workspaceId,
    String? connectionId,
    int pendingFiles = 0,
    String? agentVersion,
  }) async {
    final res = await _invokeJson('eis-middleware', {
      'action': 'record_agent_heartbeat',
      'workspaceId': workspaceId,
      'connectionId': ?connectionId,
      'pendingFiles': pendingFiles,
      'agentVersion': ?agentVersion,
    });
    final map = (res['connection'] as Map?)?.cast<String, dynamic>() ?? res;
    return ErpConnectionModel.fromJson(map);
  }
}
