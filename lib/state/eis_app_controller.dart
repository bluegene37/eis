// Gene - Dec, 25, 2026: ChangeNotifier shell state controller extracted from IesHomeShell
import 'dart:async';
import 'package:material_ui/material_ui.dart';
// Gene - Dec, 30, 2026: wire offline outbox sync timer into EisAppController
import '../models/ies_models.dart';
import '../services/ies_api_client.dart';
import '../services/offline_pos_outbox_service.dart';

class EisAppController extends ChangeNotifier {
  IesApiClient _api;
  final bool cloudOnly;
  final Duration idleTimeout;
  final VoidCallback? onIdleSignedOut;

  int _selectedIndex = 0;
  int _refreshSeq = 0;
  int _refreshNonce = 0;
  DashboardSummaryModel? _summary;
  List<TaxpayerProfileModel> _taxpayers = const [];
  TaxpayerProfileModel? _activeTaxpayer;
  List<StoredInvoiceModel> _invoices = const [];
  String? _error;
  bool _loading = true;
  bool _disposed = false;
  Timer? _idleTimer;
  // Gene - Dec, 30, 2026: track offline outbox sync state and periodic drain timer
  bool _syncingOutbox = false;
  Timer? _outboxTimer;

  EisAppController({
    required IesApiClient api,
    this.cloudOnly = false,
    this.idleTimeout = const Duration(minutes: 30),
    this.onIdleSignedOut,
  }) : _api = _resolveInitialApi(api);

  static IesApiClient _resolveInitialApi(IesApiClient client) => client;

  IesApiClient get api => _api;
  int get selectedIndex => _selectedIndex;
  int get refreshNonce => _refreshNonce;
  DashboardSummaryModel? get summary => _summary;
  List<TaxpayerProfileModel> get taxpayers => _taxpayers;
  TaxpayerProfileModel? get activeTaxpayer => _activeTaxpayer;
  List<StoredInvoiceModel> get invoices => _invoices;
  String? get error => _error;
  bool get loading => _loading;
  // Gene - Dec, 30, 2026: expose offline POS outbox counts and sync state
  int get pendingOutboxCount => _api.pendingOutboxCount;
  int get quarantinedOutboxCount => _api.quarantinedOutboxCount;
  bool get syncingOutbox => _syncingOutbox;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  void setSelectedIndex(int idx) {
    if (_selectedIndex == idx) return;
    _selectedIndex = idx;
    _safeNotify();
  }

  void selectTaxpayerById(String id) {
    final match = _taxpayers.where((t) => t.id == id).firstOrNull;
    if (match == null) return;
    _activeTaxpayer = match;
    _safeNotify();
    refreshAll();
  }

  Future<void> replaceApiClient(
    IesApiClient nextClient, {
    bool disposePrevious = true,
  }) async {
    final prev = _api;
    _api = nextClient;
    _activeTaxpayer = null;
    _summary = null;
    _syncOutboxTimer();
    _safeNotify();
    if (disposePrevious && prev != nextClient) {
      unawaited(prev.dispose());
    }
    await refreshAll();
  }

  void clearWorkspaceSelection() {
    _activeTaxpayer = null;
    _summary = null;
    _safeNotify();
  }

  void resetIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_disposed || !_api.isSupabase || !_api.isAuthenticatedInSupabase) {
      return;
    }
    _idleTimer = Timer(idleTimeout, _handleIdleTimeout);
  }

  Future<void> _handleIdleTimeout() async {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_disposed || !_api.isSupabase || !_api.isAuthenticatedInSupabase) {
      return;
    }
    unawaited(_api.logAuthEvent('SESSION_IDLE_TIMEOUT').catchError((_) {}));
    await _api.signOutSupabase();
    if (_disposed) return;
    _taxpayers = const [];
    _activeTaxpayer = null;
    _summary = null;
    _invoices = const [];
    _error = null;
    _safeNotify();
    onIdleSignedOut?.call();
  }

  // Gene - Dec, 30, 2026: arm 30s drain timer only while pending offline items exist in remote/Supabase mode
  void _syncOutboxTimer() {
    if (_disposed || _api.isEmbedded || _api.pendingOutboxCount <= 0) {
      _outboxTimer?.cancel();
      _outboxTimer = null;
      return;
    }
    if (_outboxTimer != null && _outboxTimer!.isActive) return;
    _outboxTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) {
        if (_disposed || _api.isEmbedded || _api.pendingOutboxCount <= 0) {
          _outboxTimer?.cancel();
          _outboxTimer = null;
          return;
        }
        unawaited(syncOfflineOutbox());
      },
    );
  }

  Future<OfflineOutboxDrainSummary> syncOfflineOutbox() async {
    if (_disposed || _syncingOutbox) {
      return const OfflineOutboxDrainSummary(
        attempted: 0,
        synced: 0,
        transientFailed: 0,
        quarantined: 0,
      );
    }
    _syncingOutbox = true;
    _safeNotify();
    try {
      final summary = await _api.flushOfflineOutbox();
      if (_disposed) return summary;
      if (summary.synced > 0) {
        await refreshAll();
      }
      return summary;
    } finally {
      _syncingOutbox = false;
      _syncOutboxTimer();
      _safeNotify();
    }
  }

  Future<void> refreshAll() async {
    final reqSeq = ++_refreshSeq;
    _loading = true;
    _error = null;
    _safeNotify();

    try {
      if (cloudOnly && !_api.isSupabase) {
        if (!_disposed && reqSeq == _refreshSeq) {
          _taxpayers = const [];
          _activeTaxpayer = null;
          _summary = null;
          _invoices = const [];
          _error =
              'Cloud EIS mode requires SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY environment variables in Vercel.';
        }
        return;
      }

      if (_api.isSupabase) {
        await _api.refreshSession();
        if (reqSeq != _refreshSeq) return;
        if (!_api.isAuthenticatedInSupabase) {
          if (!_disposed) {
            _taxpayers = const [];
            _activeTaxpayer = null;
            _summary = null;
            _invoices = const [];
          }
          return;
        }
      }

      final taxpayers = await _api.fetchTaxpayers();
      if (reqSeq != _refreshSeq) return;
      final selectedTp = _activeTaxpayer != null &&
              taxpayers.any((t) => t.id == _activeTaxpayer!.id)
          ? taxpayers.firstWhere((t) => t.id == _activeTaxpayer!.id)
          : (taxpayers.isNotEmpty ? taxpayers.first : null);

      final summary = await _api.fetchDashboard(taxpayerId: selectedTp?.id);
      if (reqSeq != _refreshSeq) return;
      final invoices = await _api.fetchInvoices(taxpayerId: selectedTp?.id);
      if (reqSeq != _refreshSeq) return;

      if (!_disposed) {
        _taxpayers = taxpayers;
        _activeTaxpayer = selectedTp;
        _summary = summary;
        _invoices = invoices;
        _refreshNonce += 1;
        resetIdleTimer();
      }
    } catch (e) {
      if (!_disposed && reqSeq == _refreshSeq) {
        _error = e.toString();
      }
    } finally {
      if (!_disposed && reqSeq == _refreshSeq) {
        _loading = false;
        _syncOutboxTimer();
        _safeNotify();
        resetIdleTimer();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _idleTimer?.cancel();
    _outboxTimer?.cancel();
    _outboxTimer = null;
    super.dispose();
  }
}
