// Gene - Nov, 20, 2026: Standalone Philippine BIR EIS v2.01 & CAS Flutter application with embedded pure-Dart compliance engine and optional Remote REST API mode.
// Gene - Nov, 20, 2026: Added 3-mode backend support (Local Embedded Engine, Serverpod RPC :8080, and Remote REST API :4000).
// Gene - Nov, 24, 2026: Migrated Serverpod RPC mode to Supabase (Auth + RLS Postgres + Edge Functions).
// Gene - Dec, 5, 2026: add idle session timeout, TOTP 2FA enrollment, password change, and global sign-out
// import 'dart:async' show Timer, unawaited;
// Gene - Dec, 25, 2026: idle Timer moved to EisAppController; keep unawaited for workspace auth event logs
import 'dart:async' show unawaited;
// import 'package:eis_client/eis_client.dart' as sp;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
// import 'package:serverpod_flutter/serverpod_flutter.dart';
// Gene - Dec, 30, 2026: import persistence and offline outbox service for live shell wiring
import 'core/bir/persistence/eis_store_persistence.dart';
import 'models/ies_models.dart';
import 'models/workspace_models.dart';
import 'screens/cas_books_screen.dart';
import 'screens/command_center_screen.dart';
import 'screens/connectors_screen.dart';
import 'screens/invoicing_pos_screen.dart';
import 'screens/statutory_reports_screen.dart';
import 'screens/supabase_auth_screen.dart';
import 'screens/vault_audit_screen.dart';
import 'services/ies_api_client.dart';
import 'services/offline_pos_outbox_service.dart';
import 'services/supabase_eis_transport.dart';
// Gene - Dec, 25, 2026: wire ChangeNotifier shell controller and Cmd/Ctrl+K command palette helper
import 'state/eis_app_controller.dart';
// Gene - Nov, 20, 2026: Added modern Soft UI 2.0 neumorphic theme and widgets.
import 'theme/eis_neumorphic_theme.dart';
import 'widgets/neumorphic_widgets.dart';
import 'widgets/shell_dialogs.dart';

const _envRestUrl = String.fromEnvironment('EIS_REST_URL');
// const _envServerpodUrl = String.fromEnvironment('EIS_SERVERPOD_URL');
// Gene - Nov, 24, 2026: Build-time Supabase URL & publishable key via --dart-define (never hardcoded).
const _envSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
const _envSupabasePublishableKey =
    String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
// Gene - Dec, 4, 2026: lock production web builds to Supabase Cloud when EIS_CLOUD_ONLY=true
const _envCloudOnly = bool.fromEnvironment('EIS_CLOUD_ONLY');

// Gene - Nov, 20, 2026: Build a Serverpod RPC IesApiClient with Android Emulator localhost mapping and trailing slash normalization.
// IesApiClient buildServerpodApiClient(String rawUrl) {
//   final trimmed = rawUrl.trim().isEmpty ? 'http://localhost:8080' : rawUrl.trim();
//   final resolved = trimmed.replaceFirst('://localhost', '://$localhost');
//   final normalized = resolved.endsWith('/') ? resolved : '$resolved/';
//   final client = sp.Client(normalized)
//     ..connectivityMonitor = FlutterConnectivityMonitor();
//   return IesApiClient(baseUrl: normalized, serverpodClient: client);
// }

// Gene - Nov, 24, 2026: Build a Supabase-backed IesApiClient with Android Emulator localhost mapping and trailing-slash stripping.
/*
IesApiClient buildSupabaseApiClient(String rawUrl, String publishableKey) {
  final trimmed =
      rawUrl.trim().isEmpty ? 'http://localhost:54321' : rawUrl.trim();
  final resolved = (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
      ? trimmed
          .replaceFirst('://localhost', '://10.0.2.2')
          .replaceFirst('://127.0.0.1', '://10.0.2.2')
      : trimmed;
  final normalized = resolved.replaceAll(RegExp(r'/+$'), '');
  final cleanKey = publishableKey.trim();
  return IesApiClient(
    baseUrl: normalized,
    supabasePublishableKey: cleanKey,
    supabaseTransport: LiveSupabaseEisTransport(
      url: normalized,
      publishableKey: cleanKey,
    ),
  );
}
*/
// Gene - Dec, 30, 2026: accept optional persistent outboxService on Supabase client builder
IesApiClient buildSupabaseApiClient(
  String rawUrl,
  String publishableKey, {
  OfflinePosOutboxService? outboxService,
}) {
  final trimmed =
      rawUrl.trim().isEmpty ? 'http://localhost:54321' : rawUrl.trim();
  final resolved = (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
      ? trimmed
          .replaceFirst('://localhost', '://10.0.2.2')
          .replaceFirst('://127.0.0.1', '://10.0.2.2')
      : trimmed;
  final normalized = resolved.replaceAll(RegExp(r'/+$'), '');
  final cleanKey = publishableKey.trim();
  return IesApiClient(
    baseUrl: normalized,
    supabasePublishableKey: cleanKey,
    supabaseTransport: LiveSupabaseEisTransport(
      url: normalized,
      publishableKey: cleanKey,
    ),
    outboxService: outboxService,
  );
}

Future<OfflinePosOutboxService> _buildLiveOutboxService() async {
  if (kIsWeb) {
    return OfflinePosOutboxService(
      persistence: createFilePersistence('web://eis_outbox_v2'),
    );
  }
  final storePath = await resolveDefaultStorePath();
  final outboxPath = storePath?.replaceFirst(
    RegExp(r'eis_store\.json$'),
    'eis_outbox.json',
  );
  return OfflinePosOutboxService(
    persistence: createFilePersistence(outboxPath),
  );
}

// void main() {
//   WidgetsFlutterBinding.ensureInitialized();
//   final initialClient = _envRestUrl.isNotEmpty
//       ? IesApiClient(baseUrl: _envRestUrl, useRemoteRest: true)
//       : IesApiClient();
//
//   runApp(IesApp(apiClient: initialClient));
// }
// void main() {
//   WidgetsFlutterBinding.ensureInitialized();
//   final IesApiClient initialClient;
//   if (_envServerpodUrl.isNotEmpty) {
//     initialClient = buildServerpodApiClient(_envServerpodUrl);
//   } else if (_envRestUrl.isNotEmpty) {
//     initialClient = IesApiClient(baseUrl: _envRestUrl, useRemoteRest: true);
//   } else {
//     initialClient = IesApiClient();
//   }
//
//   runApp(IesApp(apiClient: initialClient));
// }
// void main() {
//   WidgetsFlutterBinding.ensureInitialized();
//   final IesApiClient initialClient;
//   if (_envSupabaseUrl.isNotEmpty && _envSupabasePublishableKey.isNotEmpty) {
//     initialClient = buildSupabaseApiClient(
//       _envSupabaseUrl,
//       _envSupabasePublishableKey,
//     );
//   } else if (_envRestUrl.isNotEmpty) {
//     initialClient = IesApiClient(baseUrl: _envRestUrl, useRemoteRest: true);
//   } else {
//     initialClient = IesApiClient();
//   }
//
//   runApp(IesApp(apiClient: initialClient));
// }
// Gene - Dec, 4, 2026: propagate EIS_CLOUD_ONLY into IesApp so cloud builds avoid silent local fallback
/*
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final IesApiClient initialClient;
  if (_envSupabaseUrl.isNotEmpty && _envSupabasePublishableKey.isNotEmpty) {
    initialClient = buildSupabaseApiClient(
      _envSupabaseUrl,
      _envSupabasePublishableKey,
    );
  } else if (!_envCloudOnly && _envRestUrl.isNotEmpty) {
    initialClient = IesApiClient(baseUrl: _envRestUrl, useRemoteRest: true);
  } else {
    initialClient = IesApiClient();
  }

  runApp(IesApp(apiClient: initialClient, cloudOnly: _envCloudOnly));
}
*/
// Gene - Dec, 30, 2026: attach persistent offline POS outbox when starting live Supabase or REST client
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final outbox = await _buildLiveOutboxService();
  final IesApiClient initialClient;
  if (_envSupabaseUrl.isNotEmpty && _envSupabasePublishableKey.isNotEmpty) {
    initialClient = buildSupabaseApiClient(
      _envSupabaseUrl,
      _envSupabasePublishableKey,
      outboxService: outbox,
    );
  } else if (!_envCloudOnly && _envRestUrl.isNotEmpty) {
    initialClient = IesApiClient(
      baseUrl: _envRestUrl,
      useRemoteRest: true,
      outboxService: outbox,
    );
  } else {
    initialClient = IesApiClient(outboxService: outbox);
  }

  runApp(IesApp(apiClient: initialClient, cloudOnly: _envCloudOnly));
}

// class IesApp extends StatelessWidget {
//   final IesApiClient? apiClient;
//
//   const IesApp({super.key, this.apiClient});
//
//   @override
//   Widget build(BuildContext context) {
//     return MaterialApp(
//       title: 'IES — Philippine BIR EIS & CAS Compliance Hub',
//       debugShowCheckedModeBanner: false,
//       theme: ThemeData(
//         useMaterial3: true,
//         colorScheme: ColorScheme.fromSeed(
//           seedColor: const Color(0xFF0F766E),
//           brightness: Brightness.light,
//         ),
//       ),
//       darkTheme: ThemeData(
//         useMaterial3: true,
//         colorScheme: ColorScheme.fromSeed(
//           seedColor: const Color(0xFF14B8A6),
//           brightness: Brightness.dark,
//         ),
//       ),
//       themeMode: ThemeMode.system,
//       home: IesHomeShell(api: apiClient ?? IesApiClient()),
//     );
//   }
// }
//
// class IesHomeShell extends StatefulWidget {
//   final IesApiClient api;
//
//   const IesHomeShell({super.key, required this.api});
//
//   @override
//   State<IesHomeShell> createState() => _IesHomeShellState();
// }
// Gene - Nov, 20, 2026: Stateful IesApp with Soft Porcelain Light / Obsidian Slate Dark neumorphic themes and live theme switcher.
class IesApp extends StatefulWidget {
  final IesApiClient? apiClient;
  final ThemeMode initialThemeMode;
  // Gene - Dec, 4, 2026: optional cloud-only flag for locked production Web deployments
  final bool cloudOnly;
  // Gene - Dec, 5, 2026: configurable idle timeout for authenticated Supabase sessions
  final Duration idleTimeout;

  const IesApp({
    super.key,
    this.apiClient,
    this.initialThemeMode = ThemeMode.system,
    this.cloudOnly = _envCloudOnly,
    this.idleTimeout = const Duration(minutes: 30),
  });

  @override
  State<IesApp> createState() => _IesAppState();
}

class _IesAppState extends State<IesApp> {
  late ThemeMode _themeMode;

  @override
  void initState() {
    super.initState();
    _themeMode = widget.initialThemeMode;
  }

  @override
  void didUpdateWidget(covariant IesApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialThemeMode != widget.initialThemeMode) {
      _themeMode = widget.initialThemeMode;
    }
  }

  void _toggleTheme(Brightness effectiveBrightness) {
    setState(() {
      _themeMode = effectiveBrightness == Brightness.dark
          ? ThemeMode.light
          : ThemeMode.dark;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'IES — Philippine BIR EIS & CAS Compliance Hub',
      debugShowCheckedModeBanner: false,
      theme: EisTheme.light(),
      darkTheme: EisTheme.dark(),
      themeMode: _themeMode,
      home: IesHomeShell(
        api: widget.apiClient ?? IesApiClient(),
        themeMode: _themeMode,
        onToggleTheme: _toggleTheme,
        cloudOnly: widget.cloudOnly,
        idleTimeout: widget.idleTimeout,
      ),
    );
  }
}

class IesHomeShell extends StatefulWidget {
  final IesApiClient api;
  final ThemeMode themeMode;
  final ValueChanged<Brightness>? onToggleTheme;
  // Gene - Dec, 4, 2026: pass cloudOnly lock flag into shell
  final bool cloudOnly;
  // Gene - Dec, 5, 2026: configurable idle timeout duration
  final Duration idleTimeout;

  const IesHomeShell({
    super.key,
    required this.api,
    this.themeMode = ThemeMode.system,
    this.onToggleTheme,
    this.cloudOnly = false,
    this.idleTimeout = const Duration(minutes: 30),
  });

  @override
  State<IesHomeShell> createState() => _IesHomeShellState();
}

/*
class _IesHomeShellState extends State<IesHomeShell> {
  late IesApiClient _api;
  int _selectedIndex = 0;
  // Gene - Dec, 23, 2026: guard stale async responses with a refresh sequence counter
  int _refreshSeq = 0;
  int _refreshNonce = 0;
  DashboardSummaryModel? _summary;
  List<TaxpayerProfileModel> _taxpayers = const [];
  TaxpayerProfileModel? _activeTaxpayer;
  List<StoredInvoiceModel> _invoices = const [];
  String? _error;
  bool _loading = true;
  Timer? _idleTimer;
*/
// Gene - Dec, 25, 2026: delegate shell state and idle-timeout tracking to EisAppController (ChangeNotifier)
class _IesHomeShellState extends State<IesHomeShell> {
  late final EisAppController _ctrl;

  IesApiClient get _api => _ctrl.api;
  int get _selectedIndex => _ctrl.selectedIndex;
  int get _refreshNonce => _ctrl.refreshNonce;
  DashboardSummaryModel? get _summary => _ctrl.summary;
  List<TaxpayerProfileModel> get _taxpayers => _ctrl.taxpayers;
  TaxpayerProfileModel? get _activeTaxpayer => _ctrl.activeTaxpayer;
  List<StoredInvoiceModel> get _invoices => _ctrl.invoices;
  String? get _error => _ctrl.error;
  bool get _loading => _ctrl.loading;

  /*
  static const _destinations = [
    (
      label: 'EIS Command',
      icon: Icons.dashboard_outlined,
      activeIcon: Icons.dashboard,
    ),
    (
      label: 'Invoicing / POS',
      icon: Icons.point_of_sale_outlined,
      activeIcon: Icons.point_of_sale,
    ),
    (
      label: 'ERP Connectors',
      icon: Icons.hub_outlined,
      activeIcon: Icons.hub,
    ),
    (
      label: 'CAS 6 Books',
      icon: Icons.menu_book_outlined,
      activeIcon: Icons.menu_book,
    ),
    (
      label: '.DAT & 2307',
      icon: Icons.file_download_outlined,
      activeIcon: Icons.file_download,
    ),
    (
      label: 'Vault & Audit',
      icon: Icons.verified_user_outlined,
      activeIcon: Icons.verified_user,
    ),
  ];
  */
  // Gene - Dec, 25, 2026: add concise mobileLabel for 375px NavigationBar so 6 tabs never wrap mid-word
  static const _destinations = [
    (
      label: 'EIS Command',
      mobileLabel: 'Command',
      icon: Icons.dashboard_outlined,
      activeIcon: Icons.dashboard,
    ),
    (
      label: 'Invoicing / POS',
      mobileLabel: 'POS',
      icon: Icons.point_of_sale_outlined,
      activeIcon: Icons.point_of_sale,
    ),
    (
      label: 'ERP Connectors',
      mobileLabel: 'ERPs',
      icon: Icons.hub_outlined,
      activeIcon: Icons.hub,
    ),
    (
      label: 'CAS 6 Books',
      mobileLabel: 'Books',
      icon: Icons.menu_book_outlined,
      activeIcon: Icons.menu_book,
    ),
    (
      label: '.DAT & 2307',
      mobileLabel: 'Reports',
      icon: Icons.file_download_outlined,
      activeIcon: Icons.file_download,
    ),
    (
      label: 'Vault & Audit',
      mobileLabel: 'Vault',
      icon: Icons.verified_user_outlined,
      activeIcon: Icons.verified_user,
    ),
  ];

  /*
  @override
  void initState() {
    super.initState();
    _api = widget.api;
    _refreshAll();
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    super.dispose();
  }

  void _resetIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (!mounted || !_api.isSupabase || !_api.isAuthenticatedInSupabase) {
      return;
    }
    _idleTimer = Timer(widget.idleTimeout, _handleIdleTimeout);
  }

  Future<void> _handleIdleTimeout() async {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (!mounted || !_api.isSupabase || !_api.isAuthenticatedInSupabase) {
      return;
    }
    unawaited(_api.logAuthEvent('SESSION_IDLE_TIMEOUT').catchError((_) {}));
    await _api.signOutSupabase();
    if (!mounted) return;
    setState(() {
      _taxpayers = const [];
      _activeTaxpayer = null;
      _summary = null;
      _invoices = const [];
      _error = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Signed out due to inactivity.')),
    );
  }

  @override
  void didUpdateWidget(covariant IesHomeShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api) {
      _api = widget.api;
      _activeTaxpayer = null;
      _refreshAll();
    }
  }

  Future<void> _refreshAll() async {
    final reqSeq = ++_refreshSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (widget.cloudOnly && !_api.isSupabase) {
        if (mounted && reqSeq == _refreshSeq) {
          setState(() {
            _taxpayers = const [];
            _activeTaxpayer = null;
            _summary = null;
            _invoices = const [];
            _error =
                'Cloud EIS mode requires SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY environment variables in Vercel.';
          });
        }
        return;
      }
      if (_api.isSupabase) {
        await _api.refreshSession();
        if (reqSeq != _refreshSeq) return;
        if (!_api.isAuthenticatedInSupabase) {
          if (mounted) {
            setState(() {
              _taxpayers = const [];
              _activeTaxpayer = null;
              _summary = null;
              _invoices = const [];
            });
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

      if (mounted) {
        setState(() {
          _taxpayers = taxpayers;
          _activeTaxpayer = selectedTp;
          _summary = summary;
          _invoices = invoices;
          _refreshNonce += 1;
        });
        _resetIdleTimer();
      }
    } catch (e) {
      if (mounted && reqSeq == _refreshSeq) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted && reqSeq == _refreshSeq) {
        setState(() => _loading = false);
        _resetIdleTimer();
      }
    }
  }

  Future<void> _openWorkspaceDialog() async {
    if (!_api.isSupabase || !_api.isAuthenticatedInSupabase) return;
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _WorkspaceRbacDialog(api: _api),
    );
    if (changed == true && mounted) {
      setState(() {
        _activeTaxpayer = null;
        _summary = null;
      });
      await _refreshAll();
    }
  }

  Future<void> _openBackendModeDialog() async {
    final nextClient = await showDialog<IesApiClient>(
      context: context,
      builder: (_) => _BackendModeDialog(currentClient: _api),
    );
    if (nextClient != null && mounted) {
      final previous = _api;
      setState(() {
        _api = nextClient;
        _activeTaxpayer = null;
        _summary = null;
      });
      unawaited(previous.dispose());
      await _refreshAll();
    }
  }
  */
  // Gene - Dec, 25, 2026: initialize and listen to EisAppController plus expose Command Palette launcher
  @override
  void initState() {
    super.initState();
    _ctrl = EisAppController(
      api: widget.api,
      cloudOnly: widget.cloudOnly,
      idleTimeout: widget.idleTimeout,
      onIdleSignedOut: () {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Signed out due to inactivity.')),
        );
      },
    )..addListener(_onControllerChanged);
    _ctrl.refreshAll();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onControllerChanged);
    _ctrl.dispose();
    super.dispose();
  }

  void _resetIdleTimer() => _ctrl.resetIdleTimer();

  @override
  void didUpdateWidget(covariant IesHomeShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api) {
      _ctrl.replaceApiClient(widget.api, disposePrevious: false);
    }
  }

  Future<void> _refreshAll() => _ctrl.refreshAll();

  Future<void> _openWorkspaceDialog() async {
    if (!_api.isSupabase || !_api.isAuthenticatedInSupabase) return;
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _WorkspaceRbacDialog(api: _api),
    );
    if (changed == true && mounted) {
      _ctrl.clearWorkspaceSelection();
      await _refreshAll();
    }
  }

  Future<void> _openBackendModeDialog() async {
    final nextClient = await showDialog<IesApiClient>(
      context: context,
      builder: (_) => _BackendModeDialog(currentClient: _api),
    );
    if (nextClient != null && mounted) {
      await _ctrl.replaceApiClient(nextClient);
    }
  }

  /*
  Future<void> _openCommandPalette() async {
    if (_api.isSupabase && !_api.isAuthenticatedInSupabase) return;
    await openShellCommandPalette(
      context,
      api: _api,
      invoices: _invoices,
      onSelectTab: _ctrl.setSelectedIndex,
      onRefresh: _refreshAll,
      onToggleTheme: widget.onToggleTheme == null
          ? null
          : () => widget.onToggleTheme!(Theme.of(context).brightness),
    );
  }
  */
  // Gene - Dec, 30, 2026: pass outbox sync callback to Command Palette and expose outbox dialog
  Future<void> _openCommandPalette() async {
    if (_api.isSupabase && !_api.isAuthenticatedInSupabase) return;
    await openShellCommandPalette(
      context,
      api: _api,
      invoices: _invoices,
      onSelectTab: _ctrl.setSelectedIndex,
      onRefresh: _refreshAll,
      onSyncOutbox: () async {
        await _ctrl.syncOfflineOutbox();
      },
      onToggleTheme: widget.onToggleTheme == null
          ? null
          : () => widget.onToggleTheme!(Theme.of(context).brightness),
    );
  }

  Future<void> _openOfflineOutboxDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _OfflineOutboxDialog(controller: _ctrl),
    );
  }

//   @override
//   Widget build(BuildContext context) {
//     final isWide = MediaQuery.sizeOf(context).width >= 820;
//
//     return Scaffold(
//       appBar: AppBar(
//         titleSpacing: 16,
//         title: Row(
//           children: [
//             Icon(
//               Icons.account_balance_wallet_rounded,
//               color: Theme.of(context).colorScheme.primary,
//             ),
//             const SizedBox(width: 10),
//             const Flexible(
//               child: Text(
//                 'IES • BIR EIS v2.01 & CAS Hub',
//                 overflow: TextOverflow.ellipsis,
//                 style: TextStyle(fontWeight: FontWeight.w700),
//               ),
//             ),
//           ],
//         ),
//         actions: [
//           Padding(
//             padding: const EdgeInsets.only(right: 8),
//             // Gene - Nov, 20, 2026: Display 3-mode icon and label (Local Engine / Serverpod RPC / REST API).
//             child: ActionChip(
//               avatar: Icon(
//                 switch (_api.backendMode) {
//                   EisBackendMode.embedded => Icons.memory_rounded,
//                   EisBackendMode.serverpod => Icons.dns_rounded,
//                   EisBackendMode.remoteRest => Icons.cloud_outlined,
//                 },
//                 size: 16,
//               ),
//               label: Text(
//                 _api.modeChipLabel,
//                 style: const TextStyle(fontSize: 12),
//               ),
//               tooltip: 'Backend Mode (${_api.connectionLabel})',
//               onPressed: _openBackendModeDialog,
//             ),
//           ),
//           if (_taxpayers.isNotEmpty)
//             Padding(
//               padding: const EdgeInsets.only(right: 8),
//               child: DropdownButtonHideUnderline(
//                 child: DropdownButton<String>(
//                   value: _activeTaxpayer?.id,
//                   items: _taxpayers
//                       .map(
//                         (tp) => DropdownMenuItem(
//                           value: tp.id,
//                           child: ConstrainedBox(
//                             constraints: const BoxConstraints(maxWidth: 260),
//                             child: Text(
//                               '${tp.businessName} (TIN ${tp.tin})',
//                               overflow: TextOverflow.ellipsis,
//                             ),
//                           ),
//                         ),
//                       )
//                       .toList(),
//                   onChanged: (id) {
//                     if (id == null) return;
//                     setState(() {
//                       _activeTaxpayer =
//                           _taxpayers.firstWhere((t) => t.id == id);
//                     });
//                     _refreshAll();
//                   },
//                 ),
//               ),
//             ),
//           IconButton(
//             tooltip: 'Refresh Data',
//             onPressed: _refreshAll,
//             icon: const Icon(Icons.refresh_rounded),
//           ),
//           const SizedBox(width: 8),
//         ],
//       ),
//       body: Row(
//         children: [
//           if (isWide)
//             NavigationRail(
//               extended: MediaQuery.sizeOf(context).width >= 1150,
//               selectedIndex: _selectedIndex,
//               onDestinationSelected: (idx) =>
//                   setState(() => _selectedIndex = idx),
//               destinations: _destinations
//                   .map(
//                     (d) => NavigationRailDestination(
//                       icon: Icon(d.icon),
//                       selectedIcon: Icon(d.activeIcon),
//                       label: Text(d.label),
//                     ),
//                   )
//                   .toList(),
//             ),
//           Expanded(
//             child: _error != null
//                 ? Center(
//                     child: Padding(
//                       padding: const EdgeInsets.all(24),
//                       child: Column(
//                         mainAxisSize: MainAxisSize.min,
//                         children: [
//                           Icon(
//                             Icons.cloud_off_rounded,
//                             size: 48,
//                             color: Theme.of(context).colorScheme.error,
//                           ),
//                           const SizedBox(height: 12),
//                           Text(
//                             'Cannot load IES Data (${_api.connectionLabel})',
//                             style: Theme.of(context).textTheme.titleMedium,
//                             textAlign: TextAlign.center,
//                           ),
//                           const SizedBox(height: 6),
//                           Text(
//                             _error!,
//                             textAlign: TextAlign.center,
//                             style: const TextStyle(
//                               fontFamily: 'monospace',
//                               fontSize: 12,
//                             ),
//                           ),
//                           const SizedBox(height: 16),
//                           Wrap(
//                             spacing: 12,
//                             runSpacing: 8,
//                             alignment: WrapAlignment.center,
//                             children: [
//                               FilledButton.icon(
//                                 onPressed: _refreshAll,
//                                 icon: const Icon(Icons.refresh_rounded),
//                                 label: const Text('Retry'),
//                               ),
//                               OutlinedButton.icon(
//                                 onPressed: _openBackendModeDialog,
//                                 icon: const Icon(Icons.tune_rounded),
//                                 label: const Text('Backend Mode'),
//                               ),
//                             ],
//                           ),
//                         ],
//                       ),
//                     ),
//                   )
//                 : _loading && _summary == null
//                     ? const Center(child: CircularProgressIndicator())
//                     : IndexedStack(
//                         index: _selectedIndex,
//                         children: [
//                           CommandCenterScreen(
//                             summary: _summary,
//                             invoices: _invoices,
//                             api: _api,
//                             onRefresh: _refreshAll,
//                           ),
//                           InvoicingPosScreen(
//                             activeTaxpayer: _activeTaxpayer,
//                             api: _api,
//                             onInvoiceCreated: _refreshAll,
//                           ),
//                           ConnectorsScreen(
//                             activeTaxpayer: _activeTaxpayer,
//                             api: _api,
//                             onSynced: _refreshAll,
//                           ),
//                           CasBooksScreen(
//                             activeTaxpayer: _activeTaxpayer,
//                             api: _api,
//                             refreshNonce: _refreshNonce,
//                           ),
//                           StatutoryReportsScreen(
//                             activeTaxpayer: _activeTaxpayer,
//                             invoices: _invoices,
//                             api: _api,
//                           ),
//                           VaultAuditScreen(
//                             taxpayers: _taxpayers,
//                             api: _api,
//                             onRefresh: _refreshAll,
//                             refreshNonce: _refreshNonce,
//                           ),
//                         ],
//                       ),
//           ),
//         ],
//       ),
//       bottomNavigationBar: isWide
//           ? null
//           : NavigationBar(
//               selectedIndex: _selectedIndex,
//               onDestinationSelected: (idx) =>
//                   setState(() => _selectedIndex = idx),
//               destinations: _destinations
//                   .map(
//                     (d) => NavigationDestination(
//                       icon: Icon(d.icon),
//                       selectedIcon: Icon(d.activeIcon),
//                       label: d.label,
//                     ),
//                   )
//                   .toList(),
//             ),
//     );
//   }
// Gene - Nov, 20, 2026: Modern neumorphic shell with sculpted header pills, floating rail/bottom dock, responsive taxpayer bar, and theme switcher.
  Widget _buildTaxpayerDropdown(EisNeumorphicTokens tokens, {bool isExpanded = false}) {
    // Gene - Dec, 25, 2026: wrap taxpayer switcher with an accessible label for screen readers
    return Semantics(
      label: 'Active Taxpayer Profile',
      container: true,
      child: NeumorphicWell(
        borderRadius: 12,
        // padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        // Gene - Dec, 23, 2026: give the taxpayer picker a full 48px touch height instead of 24px
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            // isDense: true,
            isDense: false,
            itemHeight: kMinInteractiveDimension,
            isExpanded: isExpanded,
            value: _activeTaxpayer?.id,
            dropdownColor: tokens.surfaceElevated,
            style: TextStyle(
              color: tokens.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
            icon: Icon(
              Icons.expand_more_rounded,
              size: 18,
              color: tokens.textSecondary,
            ),
            items: _taxpayers
                .map(
                  (tp) => DropdownMenuItem(
                    value: tp.id,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: isExpanded ? 400 : 230),
                      child: Text(
                        '${tp.businessName} (TIN ${tp.tin})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                )
                .toList(),
            onChanged: (id) {
              if (id == null) return;
              // setState(() {
              //   _activeTaxpayer = _taxpayers.firstWhere((t) => t.id == id);
              // });
              // _refreshAll();
              // Gene - Dec, 25, 2026: update active taxpayer through EisAppController
              _ctrl.selectTaxpayerById(id);
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isWide = screenWidth >= 820;
    final showInlineTaxpayer = screenWidth >= 780;
    // Gene - Dec, 23, 2026: collapse header pill labels to icon-only on narrow phones or large text scale so AppBar actions fit
    // Gene - Dec, 25, 2026: widen compactHeader threshold so 680-819px at 1.5x-2.0x text scale leaves space for the title
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    // final compactHeader = screenWidth < 500 || (screenWidth < 680 && textScale > 1.25);
    final compactHeader = screenWidth < 540 || (screenWidth < 820 && textScale > 1.25);
    // Gene - Dec, 30, 2026: tighten mobile AppBar spacing so offline outbox chip fits at 390px
    // final actionGap = compactHeader ? 6.0 : 8.0;
    final actionGap = compactHeader ? 4.0 : 8.0;
    final tokens = EisNeumorphicTokens.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // final modeIcon = switch (_api.backendMode) {
    //   EisBackendMode.embedded => Icons.memory_rounded,
    //   EisBackendMode.serverpod => Icons.dns_rounded,
    //   EisBackendMode.remoteRest => Icons.cloud_outlined,
    // };
    // Gene - Nov, 24, 2026: Display Supabase icon and gate Workspace shell on Auth/Workspace state.
    final modeIcon = switch (_api.backendMode) {
      EisBackendMode.embedded => Icons.memory_rounded,
      EisBackendMode.supabase => Icons.bolt_rounded,
      EisBackendMode.remoteRest => Icons.cloud_outlined,
    };
    final showAuthGate = _api.isSupabase && !_api.isAuthenticatedInSupabase;

    // Gene - Dec, 23, 2026: reset idle timer on keyboard events as well as pointer taps
    // Gene - Dec, 25, 2026: wire Cmd/Ctrl+K command palette and Cmd/Ctrl+1..6 tab shortcuts
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
            _openCommandPalette,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _openCommandPalette,
        const SingleActivator(LogicalKeyboardKey.digit1, meta: true): () =>
            _ctrl.setSelectedIndex(0),
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
            _ctrl.setSelectedIndex(0),
        const SingleActivator(LogicalKeyboardKey.digit2, meta: true): () =>
            _ctrl.setSelectedIndex(1),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
            _ctrl.setSelectedIndex(1),
        const SingleActivator(LogicalKeyboardKey.digit3, meta: true): () =>
            _ctrl.setSelectedIndex(2),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
            _ctrl.setSelectedIndex(2),
        const SingleActivator(LogicalKeyboardKey.digit4, meta: true): () =>
            _ctrl.setSelectedIndex(3),
        const SingleActivator(LogicalKeyboardKey.digit4, control: true): () =>
            _ctrl.setSelectedIndex(3),
        const SingleActivator(LogicalKeyboardKey.digit5, meta: true): () =>
            _ctrl.setSelectedIndex(4),
        const SingleActivator(LogicalKeyboardKey.digit5, control: true): () =>
            _ctrl.setSelectedIndex(4),
        const SingleActivator(LogicalKeyboardKey.digit6, meta: true): () =>
            _ctrl.setSelectedIndex(5),
        const SingleActivator(LogicalKeyboardKey.digit6, control: true): () =>
            _ctrl.setSelectedIndex(5),
      },
      child: Focus(
      canRequestFocus: false,
      onKeyEvent: (_, _) {
        _resetIdleTimer();
        return KeyEventResult.ignored;
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _resetIdleTimer(),
        child: Scaffold(
      appBar: AppBar(
        /*
        titleSpacing: 16,
        toolbarHeight: 68,
        title: Row(
          children: [
            // NeumorphicIconBadge(
            //   icon: Icons.account_balance_wallet_rounded,
            //   color: tokens.accentPrimary,
            //   size: 36,
            //   iconSize: 18,
            // ),
            // Gene - Dec, 4, 2026: show EIS app logo in top bar
            const EisBrandLogo(size: 36),
            const SizedBox(width: 10),
        */
        // Gene - Dec, 30, 2026: compact AppBar logo and spacing on mobile so header pills never overflow
        titleSpacing: compactHeader ? 6 : 16,
        toolbarHeight: 68,
        title: Row(
          children: [
            EisBrandLogo(size: compactHeader ? 26 : 36),
            SizedBox(width: compactHeader ? 4 : 10),
            Flexible(
              child: Text(
                'IES • BIR EIS v2.01 & CAS Hub',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
            ),
          ],
        ),
        actions: [
          // Padding(
          //   padding: const EdgeInsets.only(right: 8),
          //   child: NeumorphicTapPill(
          //     tooltip: 'Backend Mode (${_api.connectionLabel})',
          //     onTap: _openBackendModeDialog,
          //     padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          //     borderRadius: 12,
          //     child: Row(
          //       mainAxisSize: MainAxisSize.min,
          //       children: [
          //         Icon(modeIcon, size: 15, color: tokens.accentPrimary),
          //         const SizedBox(width: 6),
          //         Text(
          //           _api.modeChipLabel,
          //           style: TextStyle(
          //             fontSize: 12,
          //             fontWeight: FontWeight.w600,
          //             color: tokens.textPrimary,
          //           ),
          //         ),
          //       ],
          //     ),
          //   ),
          // ),
          // Gene - Dec, 30, 2026: show offline POS outbox chip in AppBar on >=540px (and in mobile sub-header below 540px)
          if (!showAuthGate &&
              !compactHeader &&
              (_ctrl.pendingOutboxCount > 0 ||
                  _ctrl.quarantinedOutboxCount > 0))
            Padding(
              padding: EdgeInsets.only(right: actionGap),
              child: Tooltip(
                message: 'View & Sync Offline POS Outbox',
                child: ActionChip(
                  key: const Key('shell_offline_outbox_chip'),
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(
                    Icons.outbox_rounded,
                    size: 16,
                    color: _ctrl.quarantinedOutboxCount > 0
                        ? tokens.danger
                        : tokens.warning,
                  ),
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 280),
                    child: Text(
                      'Outbox: ${_ctrl.pendingOutboxCount} pending'
                      '${_ctrl.quarantinedOutboxCount > 0 ? ' (${_ctrl.quarantinedOutboxCount} quarantined)' : ''}',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  onPressed: _openOfflineOutboxDialog,
                ),
              ),
            ),
          // Gene - Dec, 4, 2026: lock backend pill to Cloud EIS when EIS_CLOUD_ONLY is enabled
          Padding(
            padding: EdgeInsets.only(right: actionGap),
            child: NeumorphicTapPill(
              tooltip: widget.cloudOnly
                  ? 'Cloud EIS (${_api.connectionLabel})'
                  : 'Backend Mode (${_api.connectionLabel})',
              // onTap: widget.cloudOnly ? () {} : _openBackendModeDialog,
              // Gene - Dec, 23, 2026: keep locked Cloud EIS badge non-interactive
              onTap: widget.cloudOnly ? null : _openBackendModeDialog,
              // padding: compactHeader
              //     ? const EdgeInsets.all(8)
              //     : const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              padding: compactHeader
                  ? const EdgeInsets.all(6)
                  : const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              borderRadius: 12,
              child: compactHeader
                  ? Icon(
                      widget.cloudOnly ? Icons.cloud_done_rounded : modeIcon,
                      size: 18,
                      color: tokens.accentPrimary,
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          widget.cloudOnly ? Icons.cloud_done_rounded : modeIcon,
                          size: 15,
                          color: tokens.accentPrimary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          widget.cloudOnly ? 'Cloud EIS' : _api.modeChipLabel,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          if (_api.isSupabase && _api.isAuthenticatedInSupabase)
            Padding(
              padding: EdgeInsets.only(right: actionGap),
              child: NeumorphicTapPill(
                tooltip:
                    'Workspace (${_api.activeWorkspace!.workspaceCode}) • Role: ${_api.activeRole!.label}',
                onTap: _openWorkspaceDialog,
                // padding: compactHeader
                //     ? const EdgeInsets.all(8)
                //     : const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                padding: compactHeader
                    ? const EdgeInsets.all(6)
                    : const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                borderRadius: 12,
                child: compactHeader
                    ? Icon(
                        Icons.shield_outlined,
                        size: 18,
                        color: tokens.accentSecondary,
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.shield_outlined,
                            size: 15,
                            color: tokens.accentSecondary,
                          ),
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 160),
                            child: Text(
                              _api.activeRole!.label,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          if (showInlineTaxpayer && _taxpayers.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _buildTaxpayerDropdown(tokens),
            ),
          // Gene - Dec, 25, 2026: expose quick Command Palette pill on wider viewports
          if (!showAuthGate && screenWidth >= 900)
            Padding(
              padding: EdgeInsets.only(right: actionGap),
              child: NeumorphicTapPill(
                tooltip: 'Quick Command Palette (Ctrl/Cmd+K)',
                onTap: _openCommandPalette,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                borderRadius: 12,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.search_rounded,
                      size: 16,
                      color: tokens.textPrimary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Cmd+K',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (widget.onToggleTheme != null)
            Padding(
              padding: EdgeInsets.only(right: actionGap),
              child: NeumorphicTapPill(
                tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
                onTap: () => widget.onToggleTheme!(Theme.of(context).brightness),
                // padding: const EdgeInsets.all(8),
                padding: EdgeInsets.all(compactHeader ? 6 : 8),
                borderRadius: 12,
                child: Icon(
                  isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                  size: 18,
                  color: tokens.textPrimary,
                ),
              ),
            ),
          Padding(
            // padding: EdgeInsets.only(right: compactHeader ? 8 : 12),
            padding: EdgeInsets.only(right: compactHeader ? 6 : 12),
            child: NeumorphicTapPill(
              tooltip: 'Refresh Data',
              onTap: _refreshAll,
              // padding: const EdgeInsets.all(8),
              padding: EdgeInsets.all(compactHeader ? 6 : 8),
              borderRadius: 12,
              child: Icon(
                Icons.refresh_rounded,
                size: 18,
                color: tokens.textPrimary,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (!showAuthGate &&
              compactHeader &&
              (_ctrl.pendingOutboxCount > 0 ||
                  _ctrl.quarantinedOutboxCount > 0))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Tooltip(
                  message: 'View & Sync Offline POS Outbox',
                  child: ActionChip(
                    key: const Key('shell_offline_outbox_chip'),
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(
                      Icons.outbox_rounded,
                      size: 16,
                      color: _ctrl.quarantinedOutboxCount > 0
                          ? tokens.danger
                          : tokens.warning,
                    ),
                    label: Text(
                      'Outbox: ${_ctrl.pendingOutboxCount} pending'
                      '${_ctrl.quarantinedOutboxCount > 0 ? ' (${_ctrl.quarantinedOutboxCount} quarantined)' : ''}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    onPressed: _openOfflineOutboxDialog,
                  ),
                ),
              ),
            ),
          if (!showInlineTaxpayer && _taxpayers.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: _buildTaxpayerDropdown(tokens, isExpanded: true),
            ),
          Expanded(
            child: showAuthGate
                ? (_loading
                    ? const Center(child: CircularProgressIndicator())
                    : SupabaseAuthScreen(
                        api: _api,
                        onAuthenticated: _refreshAll,
                        onOpenBackendDialog: _openBackendModeDialog,
                        // Gene - Dec, 4, 2026: pass cloudOnly flag into auth gate
                        cloudOnly: widget.cloudOnly,
                        onSwitchToLocalEngine: () {
                          // setState(() {
                          //   _api = IesApiClient();
                          //   _activeTaxpayer = null;
                          //   _summary = null;
                          //   _invoices = const [];
                          // });
                          // _refreshAll();
                          // Gene - Dec, 25, 2026: switch back to Local Engine through EisAppController
                          _ctrl.replaceApiClient(IesApiClient());
                        },
                      ))
                : Row(
              children: [
                if (isWide)
                  NeumorphicSurface(
                    depth: NeumorphicDepth.raised,
                    borderRadius: 22,
                    margin: const EdgeInsets.fromLTRB(16, 8, 4, 16),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: NavigationRail(
                      extended: screenWidth >= 1150,
                      selectedIndex: _selectedIndex,
                      // onDestinationSelected: (idx) =>
                      //     setState(() => _selectedIndex = idx),
                      // Gene - Dec, 25, 2026: switch rail tab via EisAppController
                      onDestinationSelected: _ctrl.setSelectedIndex,
                      destinations: _destinations
                          .map(
                            (d) => NavigationRailDestination(
                              // Gene - Dec, 25, 2026: add vertical padding so each rail destination meets 48dp touch height
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              icon: Icon(d.icon),
                              selectedIcon: Icon(d.activeIcon),
                              label: Text(d.label),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                Expanded(
                  child: _error != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 520),
                              child: NeumorphicSurface(
                                depth: NeumorphicDepth.raised,
                                borderRadius: 22,
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    NeumorphicIconBadge(
                                      icon: Icons.cloud_off_rounded,
                                      color: tokens.danger,
                                      size: 54,
                                      iconSize: 28,
                                    ),
                                    const SizedBox(height: 14),
                                    Text(
                                      'Cannot load IES Data (${_api.connectionLabel})',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(fontWeight: FontWeight.w700),
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 10),
                                    NeumorphicWell(
                                      padding: const EdgeInsets.all(12),
                                      child: Text(
                                        _error!,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    Wrap(
                                      spacing: 12,
                                      runSpacing: 8,
                                      alignment: WrapAlignment.center,
                                      children: [
                                        FilledButton.icon(
                                          onPressed: _refreshAll,
                                          icon: const Icon(Icons.refresh_rounded),
                                          label: const Text('Retry'),
                                        ),
                                        // OutlinedButton.icon(
                                        //   onPressed: _openBackendModeDialog,
                                        //   icon: const Icon(Icons.tune_rounded),
                                        //   label: const Text('Backend Mode'),
                                        // ),
                                        // Gene - Dec, 4, 2026: hide backend switcher in error card when locked to cloudOnly
                                        if (!widget.cloudOnly)
                                          OutlinedButton.icon(
                                            onPressed: _openBackendModeDialog,
                                            icon: const Icon(Icons.tune_rounded),
                                            label: const Text('Backend Mode'),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        )
                      : _loading && _summary == null
                          ? const Center(child: CircularProgressIndicator())
                          : IndexedStack(
                              index: _selectedIndex,
                              children: [
                                CommandCenterScreen(
                                  summary: _summary,
                                  invoices: _invoices,
                                  api: _api,
                                  onRefresh: _refreshAll,
                                ),
                                InvoicingPosScreen(
                                  activeTaxpayer: _activeTaxpayer,
                                  api: _api,
                                  onInvoiceCreated: _refreshAll,
                                ),
                                ConnectorsScreen(
                                  activeTaxpayer: _activeTaxpayer,
                                  api: _api,
                                  onSynced: _refreshAll,
                                ),
                                CasBooksScreen(
                                  activeTaxpayer: _activeTaxpayer,
                                  api: _api,
                                  refreshNonce: _refreshNonce,
                                ),
                                StatutoryReportsScreen(
                                  activeTaxpayer: _activeTaxpayer,
                                  invoices: _invoices,
                                  api: _api,
                                ),
                                VaultAuditScreen(
                                  taxpayers: _taxpayers,
                                  api: _api,
                                  onRefresh: _refreshAll,
                                  refreshNonce: _refreshNonce,
                                ),
                              ],
                            ),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: (isWide || showAuthGate)
          ? null
          : SafeArea(
              top: false,
              child: NeumorphicSurface(
                depth: NeumorphicDepth.raised,
                borderRadius: 22,
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: NavigationBar(
                    selectedIndex: _selectedIndex,
                    // onDestinationSelected: (idx) =>
                    //     setState(() => _selectedIndex = idx),
                    // Gene - Dec, 25, 2026: switch mobile tab via EisAppController
                    onDestinationSelected: _ctrl.setSelectedIndex,
                    destinations: _destinations
                        .map(
                          (d) => NavigationDestination(
                            icon: Icon(d.icon),
                            selectedIcon: Icon(d.activeIcon),
                            // label: d.label,
                            // Gene - Dec, 25, 2026: use concise single-word labels in mobile NavigationBar
                            label: d.mobileLabel,
                            tooltip: d.label,
                          ),
                        )
                        .toList(),
                  ),
                ),
              ),
            ),
        ),
      ),
    ),
    );
  }
}

class _BackendModeDialog extends StatefulWidget {
  final IesApiClient currentClient;

  const _BackendModeDialog({required this.currentClient});

  @override
  State<_BackendModeDialog> createState() => _BackendModeDialogState();
}

// class _BackendModeDialogState extends State<_BackendModeDialog> {
//   late bool _useRemoteRest;
//   late final TextEditingController _urlCtrl;
//
//   @override
//   void initState() {
//     super.initState();
//     _useRemoteRest = widget.currentClient.useRemoteRest;
//     _urlCtrl = TextEditingController(
//       text: widget.currentClient.baseUrl.isNotEmpty
//           ? widget.currentClient.baseUrl
//           : 'http://localhost:4000',
//     );
//   }
//
//   @override
//   void dispose() {
//     _urlCtrl.dispose();
//     super.dispose();
//   }
//
//   @override
//   Widget build(BuildContext context) {
//     return AlertDialog(
//       title: const Text('Backend Execution Mode'),
//       content: SizedBox(
//         width: 440,
//         child: Column(
//           mainAxisSize: MainAxisSize.min,
//           crossAxisAlignment: CrossAxisAlignment.start,
//           children: [
//             SegmentedButton<bool>(
//               segments: const [
//                 ButtonSegment(
//                   value: false,
//                   label: Text('Embedded Local Engine'),
//                   icon: Icon(Icons.memory_rounded),
//                 ),
//                 ButtonSegment(
//                   value: true,
//                   label: Text('Remote REST API'),
//                   icon: Icon(Icons.cloud_outlined),
//                 ),
//               ],
//               selected: {_useRemoteRest},
//               onSelectionChanged: (sel) {
//                 setState(() => _useRemoteRest = sel.first);
//               },
//             ),
//             const SizedBox(height: 14),
//             if (!_useRemoteRest)
//               Text(
//                 'Runs the full pure-Dart BIR EIS v2.01 (RSA-2048 JWS, AES-256-GCM, EOPT, 6 CAS Books, .DAT/2307 & Annex B Hash Chain) directly inside this Flutter app.',
//                 style: Theme.of(context).textTheme.bodySmall,
//               )
//             else ...[
//               TextField(
//                 controller: _urlCtrl,
//                 decoration: const InputDecoration(
//                   labelText: 'REST Bridge Base URL',
//                   hintText: 'http://localhost:4000',
//                   border: OutlineInputBorder(),
//                 ),
//               ),
//               const SizedBox(height: 8),
//               Text(
//                 'Tip: On Android Emulator use http://10.0.2.2:4000 to reach a local eis_server REST bridge.',
//                 style: Theme.of(context).textTheme.bodySmall,
//               ),
//             ],
//           ],
//         ),
//       ),
//       actions: [
//         TextButton(
//           onPressed: () => Navigator.of(context).pop(),
//           child: const Text('Cancel'),
//         ),
//         FilledButton(
//           onPressed: () {
//             final url = _urlCtrl.text.trim().isEmpty
//                 ? 'http://localhost:4000'
//                 : _urlCtrl.text.trim();
//             Navigator.of(context).pop(
//               IesApiClient(baseUrl: url, useRemoteRest: _useRemoteRest),
//             );
//           },
//           child: const Text('Apply'),
//         ),
//       ],
//     );
//   }
// }
// Gene - Nov, 20, 2026: 3-mode backend switcher dialog supporting Local Embedded Engine, Serverpod RPC (:8080), and Remote REST (:4000).
// class _BackendModeDialogState extends State<_BackendModeDialog> {
//   late EisBackendMode _mode;
//   late final TextEditingController _urlCtrl;
//
//   @override
//   void initState() {
//     super.initState();
//     _mode = widget.currentClient.backendMode;
//     final currentUrl = widget.currentClient.baseUrl.trim();
//     _urlCtrl = TextEditingController(
//       text: currentUrl.isNotEmpty
//           ? currentUrl
//           : (_mode == EisBackendMode.serverpod
//               ? 'http://localhost:8080/'
//               : 'http://localhost:4000'),
//     );
//   }
//
//   @override
//   void dispose() {
//     _urlCtrl.dispose();
//     super.dispose();
//   }
//
//   void _onModeChanged(EisBackendMode nextMode) {
//     setState(() {
//       _mode = nextMode;
//       final current = _urlCtrl.text.trim();
//       if (nextMode == EisBackendMode.serverpod &&
//           (current.isEmpty || current.contains(':4000'))) {
//         _urlCtrl.text = 'http://localhost:8080/';
//       } else if (nextMode == EisBackendMode.remoteRest &&
//           (current.isEmpty || current.contains(':8080'))) {
//         _urlCtrl.text = 'http://localhost:4000';
//       }
//     });
//   }
//
//   @override
//   Widget build(BuildContext context) {
//     return AlertDialog(
//       title: const Text('Backend Execution Mode'),
//       content: SizedBox(
//         width: 480,
//         child: SingleChildScrollView(
//           child: Column(
//             mainAxisSize: MainAxisSize.min,
//             crossAxisAlignment: CrossAxisAlignment.start,
//             children: [
//             SegmentedButton<EisBackendMode>(
//               segments: const [
//                 ButtonSegment(
//                   value: EisBackendMode.embedded,
//                   label: Text('Local'),
//                   icon: Icon(Icons.memory_rounded),
//                 ),
//                 ButtonSegment(
//                   value: EisBackendMode.serverpod,
//                   label: Text('Serverpod'),
//                   icon: Icon(Icons.dns_rounded),
//                 ),
//                 ButtonSegment(
//                   value: EisBackendMode.remoteRest,
//                   label: Text('REST'),
//                   icon: Icon(Icons.cloud_outlined),
//                 ),
//               ],
//               selected: {_mode},
//               onSelectionChanged: (sel) => _onModeChanged(sel.first),
//             ),
//             const SizedBox(height: 14),
//             if (_mode == EisBackendMode.embedded)
//               NeumorphicWell(
//                 padding: const EdgeInsets.all(14),
//                 child: Text(
//                   'Runs the full pure-Dart BIR EIS v2.01 (RSA-2048 JWS, AES-256-GCM, EOPT, 6 CAS Books, .DAT/2307 & Annex B Hash Chain) directly inside this Flutter app.',
//                   style: Theme.of(context).textTheme.bodySmall,
//                 ),
//               )
//             else if (_mode == EisBackendMode.serverpod) ...[
//               TextField(
//                 controller: _urlCtrl,
//                 decoration: const InputDecoration(
//                   labelText: 'Serverpod RPC URL',
//                   hintText: 'http://localhost:8080/',
//                   border: OutlineInputBorder(),
//                 ),
//               ),
//               const SizedBox(height: 10),
//               NeumorphicWell(
//                 padding: const EdgeInsets.all(12),
//                 child: Text(
//                   'Start backend: cd server/eis_server && dart bin/main.dart (localhost auto-maps to 10.0.2.2 on Android Emulator).',
//                   style: Theme.of(context).textTheme.bodySmall,
//                 ),
//               ),
//             ] else ...[
//               TextField(
//                 controller: _urlCtrl,
//                 decoration: const InputDecoration(
//                   labelText: 'REST Bridge Base URL',
//                   hintText: 'http://localhost:4000',
//                   border: OutlineInputBorder(),
//                 ),
//               ),
//               const SizedBox(height: 10),
//               NeumorphicWell(
//                 padding: const EdgeInsets.all(12),
//                 child: Text(
//                   'Tip: On Android Emulator use http://10.0.2.2:4000 to reach a local eis_server REST bridge.',
//                   style: Theme.of(context).textTheme.bodySmall,
//                 ),
//               ),
//             ],
//           ],
//           ),
//         ),
//       ),
//       actions: [
//         TextButton(
//           onPressed: () => Navigator.of(context).pop(),
//           child: const Text('Cancel'),
//         ),
//         FilledButton(
//           onPressed: () {
//             if (_mode == EisBackendMode.embedded) {
//               Navigator.of(context).pop(IesApiClient());
//               return;
//             }
//             if (_mode == EisBackendMode.serverpod) {
//               Navigator.of(context).pop(buildServerpodApiClient(_urlCtrl.text));
//               return;
//             }
//             final url = _urlCtrl.text.trim().isEmpty
//                 ? 'http://localhost:4000'
//                 : _urlCtrl.text.trim();
//             Navigator.of(context).pop(
//               IesApiClient(baseUrl: url, useRemoteRest: true),
//             );
//           },
//           child: const Text('Apply'),
//         ),
//       ],
//     );
//   }
// }

// Gene - Nov, 24, 2026: Updated 3-mode backend switcher dialog for Local Engine, Supabase, and REST API.
class _BackendModeDialogState extends State<_BackendModeDialog> {
  late EisBackendMode _mode;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _anonKeyCtrl;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _mode = widget.currentClient.backendMode;
    final currentUrl = widget.currentClient.baseUrl.trim();
    _urlCtrl = TextEditingController(
      text: currentUrl.isNotEmpty
          ? currentUrl
          : (_mode == EisBackendMode.supabase
              ? 'http://127.0.0.1:54321'
              : 'http://localhost:4000'),
    );
    _anonKeyCtrl = TextEditingController(
      text: widget.currentClient.supabasePublishableKey ??
          _envSupabasePublishableKey,
    );
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _anonKeyCtrl.dispose();
    super.dispose();
  }

  void _onModeChanged(EisBackendMode nextMode) {
    setState(() {
      _mode = nextMode;
      _validationError = null;
      final current = _urlCtrl.text.trim();
      if (nextMode == EisBackendMode.supabase &&
          (current.isEmpty || current.contains(':4000'))) {
        _urlCtrl.text = _envSupabaseUrl.isNotEmpty
            ? _envSupabaseUrl
            : 'http://127.0.0.1:54321';
      } else if (nextMode == EisBackendMode.remoteRest &&
          (current.isEmpty || current.contains(':54321'))) {
        _urlCtrl.text = 'http://localhost:4000';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = EisNeumorphicTokens.of(context);
    return AlertDialog(
      title: const Text('Backend Execution Mode'),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SegmentedButton<EisBackendMode>(
                segments: const [
                  ButtonSegment(
                    value: EisBackendMode.embedded,
                    label: Text('Local'),
                    icon: Icon(Icons.memory_rounded),
                  ),
                  ButtonSegment(
                    value: EisBackendMode.supabase,
                    label: Text('Supabase'),
                    icon: Icon(Icons.bolt_rounded),
                  ),
                  ButtonSegment(
                    value: EisBackendMode.remoteRest,
                    label: Text('REST'),
                    icon: Icon(Icons.cloud_outlined),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (sel) => _onModeChanged(sel.first),
              ),
              const SizedBox(height: 14),
              if (_mode == EisBackendMode.embedded)
                NeumorphicWell(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    'Single-device offline demo running the pure-Dart BIR EIS v2.01 & CAS engine locally (no login required). Switch to Supabase mode for multi-user login, 2FA, and workspace RBAC.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              else if (_mode == EisBackendMode.supabase) ...[
                TextField(
                  controller: _urlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Supabase Project URL',
                    hintText: 'https://<project-ref>.supabase.co or http://127.0.0.1:54321',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _anonKeyCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Supabase Publishable / Anon Key',
                    hintText: 'sb_publishable_... (from Supabase Dashboard or supabase status)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                NeumorphicWell(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'Connects to Supabase Auth, RLS-protected PostgreSQL, private RSA/AES key vault, and BIR Edge Functions (or pass --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_PUBLISHABLE_KEY=...).',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ] else ...[
                TextField(
                  controller: _urlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'REST Bridge Base URL',
                    hintText: 'http://localhost:4000',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                NeumorphicWell(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'Connects to an external /api REST server (on Android Emulator use http://10.0.2.2:4000).',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
              if (_validationError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _validationError!,
                  style: TextStyle(color: tokens.danger, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (_mode == EisBackendMode.embedded) {
              /*
              Navigator.of(context).pop(IesApiClient());
              */
              // Gene - Dec, 30, 2026: preserve persistent outbox instance when switching back to embedded mode
              Navigator.of(context).pop(
                IesApiClient(
                  outboxService: widget.currentClient.outboxService,
                ),
              );
              return;
            }
            if (_mode == EisBackendMode.supabase) {
              final url = _urlCtrl.text.trim();
              final key = _anonKeyCtrl.text.trim();
              if (url.isEmpty || key.isEmpty) {
                setState(() {
                  _validationError =
                      'Both Supabase Project URL and Publishable/Anon Key are required.';
                });
                return;
              }
              // Gene - Dec, 24, 2026: surface URL/key safety errors in dialog instead of crashing
              try {
                LiveSupabaseEisTransport.validateClientConfig(
                  url: url,
                  publishableKey: key,
                );
              } on ArgumentError catch (e) {
                setState(() {
                  _validationError = e.message?.toString() ?? e.toString();
                });
                return;
              }
              /*
              Navigator.of(context).pop(buildSupabaseApiClient(url, key));
              return;
            }
            final url = _urlCtrl.text.trim().isEmpty
                ? 'http://localhost:4000'
                : _urlCtrl.text.trim();
            Navigator.of(context).pop(
              IesApiClient(baseUrl: url, useRemoteRest: true),
            );
            */
              // Gene - Dec, 30, 2026: keep persistent outbox instance when switching to Supabase or REST mode
              Navigator.of(context).pop(
                buildSupabaseApiClient(
                  url,
                  key,
                  outboxService: widget.currentClient.outboxService,
                ),
              );
              return;
            }
            final url = _urlCtrl.text.trim().isEmpty
                ? 'http://localhost:4000'
                : _urlCtrl.text.trim();
            Navigator.of(context).pop(
              IesApiClient(
                baseUrl: url,
                useRemoteRest: true,
                outboxService: widget.currentClient.outboxService,
              ),
            );
          },
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

// Gene - Nov, 24, 2026: Workspace switcher, RBAC team member roster, webhook API key generator, and sign-out dialog.
class _WorkspaceRbacDialog extends StatefulWidget {
  final IesApiClient api;

  const _WorkspaceRbacDialog({required this.api});

  @override
  State<_WorkspaceRbacDialog> createState() => _WorkspaceRbacDialogState();
}

class _WorkspaceRbacDialogState extends State<_WorkspaceRbacDialog> {
  List<WorkspaceMemberRecord> _members = const [];
  bool _loading = false;
  String? _status;
  String? _error;

  final _memberEmailCtrl = TextEditingController();
  EisUserRole _memberRole = EisUserRole.accountant;
  final _newWorkspaceCtrl = TextEditingController();

  // Gene - Dec, 5, 2026: TOTP 2FA enrollment and password rotation controls in Workspace dialog
  MfaEnrollmentResult? _pendingMfa;
  final _mfaVerifyCtrl = TextEditingController();
  bool _showPasswordForm = false;
  final _newPasswordCtrl = TextEditingController();
  final _confirmNewPasswordCtrl = TextEditingController();
  bool _didMutate = false;

  @override
  void initState() {
    super.initState();
    _loadMembers();
  }

  @override
  void dispose() {
    _memberEmailCtrl.dispose();
    _newWorkspaceCtrl.dispose();
    _mfaVerifyCtrl.dispose();
    _newPasswordCtrl.dispose();
    _confirmNewPasswordCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadMembers() async {
    setState(() => _loading = true);
    try {
      final list = await widget.api.fetchWorkspaceMembers();
      if (mounted) setState(() => _members = list);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /*
  Future<void> _assignMember() async {
    final email = _memberEmailCtrl.text.trim();
    if (email.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
      _status = null;
    });
    try {
      final added = await widget.api.upsertWorkspaceMember(
        email: email,
        role: _memberRole,
      );
      _memberEmailCtrl.clear();
      await _loadMembers();
      if (mounted) {
        setState(() {
          _status = 'Assigned ${added.role.label} to ${added.email}.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }
  */
  // Gene - Dec, 25, 2026: show validation error on empty email and display consent invite token when inviting new users
  Future<void> _assignMember() async {
    final email = _memberEmailCtrl.text.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      setState(() {
        _error = 'Enter a valid team member email address.';
        _status = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _status = null;
    });
    try {
      final added = await widget.api.upsertWorkspaceMember(
        email: email,
        role: _memberRole,
      );
      _memberEmailCtrl.clear();
      await _loadMembers();
      if (mounted) {
        setState(() {
          if (added.invited && (added.inviteToken?.isNotEmpty ?? false)) {
            _status =
                'Created ${added.role.label} invite for ${added.email}. Share token: ${added.inviteToken}';
          } else {
            _status = 'Assigned ${added.role.label} to ${added.email}.';
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createWebhookKey() async {
    setState(() {
      _loading = true;
      _error = null;
      _status = null;
    });
    try {
      final res = await widget.api.createWebhookKey(
        connector: 'generic_pos',
        label: 'POS / ERP Webhook',
      );
      if (mounted) {
        setState(() {
          _status = 'Webhook API Key (copy now): ${res['apiKey']}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // Gene - Dec, 5, 2026: TOTP 2FA enrollment, verification, disable, and password change handlers
  Future<void> _startMfaEnrollment() async {
    setState(() {
      _loading = true;
      _error = null;
      _status = null;
    });
    try {
      final res = await widget.api.enrollTotpMfa();
      if (mounted) {
        setState(() {
          _pendingMfa = res;
          _mfaVerifyCtrl.clear();
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _confirmMfaEnrollment() async {
    final pending = _pendingMfa;
    if (pending == null) return;
    final code = _mfaVerifyCtrl.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _error = 'Enter the 6-digit authenticator code.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _status = null;
    });
    try {
      await widget.api.verifyTotpMfa(factorId: pending.factorId, code: code);
      unawaited(widget.api.logAuthEvent('MFA_ENROLLED').catchError((_) {}));
      if (mounted) {
        setState(() {
          _pendingMfa = null;
          _mfaVerifyCtrl.clear();
          _didMutate = true;
          _status = 'Two-factor authentication (TOTP) enabled.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _disableMfa(String factorId) async {
    setState(() {
      _loading = true;
      _error = null;
      _status = null;
    });
    try {
      await widget.api.unenrollMfa(factorId: factorId);
      unawaited(widget.api.logAuthEvent('MFA_UNENROLLED').catchError((_) {}));
      if (mounted) {
        setState(() {
          _didMutate = true;
          _status = 'Two-factor authentication disabled.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submitChangePassword() async {
    final next = _newPasswordCtrl.text;
    final hasUpper = RegExp(r'[A-Z]').hasMatch(next);
    final hasLower = RegExp(r'[a-z]').hasMatch(next);
    final hasDigit = RegExp(r'[0-9]').hasMatch(next);
    if (next.length < 10 || !hasUpper || !hasLower || !hasDigit) {
      setState(() {
        _error =
            'New password must be 10+ chars with uppercase, lowercase, and a digit.';
      });
      return;
    }
    if (next != _confirmNewPasswordCtrl.text) {
      setState(() => _error = 'New passwords do not match.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _status = null;
    });
    try {
      await widget.api.updatePassword(newPassword: next);
      unawaited(widget.api.logAuthEvent('PASSWORD_CHANGED').catchError((_) {}));
      if (mounted) {
        setState(() {
          _showPasswordForm = false;
          _newPasswordCtrl.clear();
          _confirmNewPasswordCtrl.clear();
          _status = 'Account password updated.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.api.sessionState;
    final active = widget.api.activeWorkspace!;
    final role = active.role;
    final tokens = EisNeumorphicTokens.of(context);

    return AlertDialog(
      title: Text('Workspace • ${active.workspaceName}'),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NeumorphicWell(
                borderRadius: 12,
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Signed in as: ${session.email ?? 'Unknown'}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Code: ${active.workspaceCode}  •  Your Role: ${role.label}',
                      style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Chip(
                          avatar: Icon(
                            session.currentAal == 'aal2'
                                ? Icons.verified_user_rounded
                                : Icons.lock_outline_rounded,
                            size: 15,
                            color: session.currentAal == 'aal2'
                                ? tokens.success
                                : tokens.warning,
                          ),
                          label: Text(
                            session.currentAal == 'aal2'
                                ? 'AAL2 - 2FA Verified'
                                : 'AAL1 - Password Only',
                            style: const TextStyle(fontSize: 11),
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              NeumorphicWell(
                borderRadius: 12,
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Account Security & 2FA',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    if (_pendingMfa != null) ...[
                      Text(
                        'Add this TOTP key to your authenticator app, then enter the 6-digit code:',
                        style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: SelectableText(
                              'Secret: ${_pendingMfa!.secret}',
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Copy TOTP Secret',
                            iconSize: 16,
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: _pendingMfa!.secret),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _mfaVerifyCtrl,
                              keyboardType: TextInputType.number,
                              maxLength: 6,
                              decoration: const InputDecoration(
                                labelText: '6-Digit TOTP Code',
                                isDense: true,
                                counterText: '',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: _loading ? null : _confirmMfaEnrollment,
                            child: const Text('Confirm 2FA'),
                          ),
                        ],
                      ),
                    ] else ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (session.hasVerifiedMfa)
                            OutlinedButton.icon(
                              onPressed: _loading
                                  ? null
                                  : () => _disableMfa(
                                        session.primaryTotpFactor!.id,
                                      ),
                              icon: const Icon(Icons.phonelink_erase_rounded, size: 16),
                              label: const Text('Disable 2FA'),
                            )
                          else
                            OutlinedButton.icon(
                              onPressed: _loading ? null : _startMfaEnrollment,
                              icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                              label: const Text('Enable 2FA (TOTP)'),
                            ),
                          OutlinedButton.icon(
                            onPressed: _loading
                                ? null
                                : () => setState(
                                      () => _showPasswordForm = !_showPasswordForm,
                                    ),
                            icon: const Icon(Icons.password_rounded, size: 16),
                            label: Text(
                              _showPasswordForm ? 'Hide Password Form' : 'Change Password',
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (_showPasswordForm) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: _newPasswordCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'New Password (10+ chars)',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _confirmNewPasswordCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Confirm New Password',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.tonal(
                        onPressed: _loading ? null : _submitChangePassword,
                        child: const Text('Update Password'),
                      ),
                    ],
                  ],
                ),
              ),
              if (session.workspaces.length > 1) ...[
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  initialValue: active.workspaceId,
                  decoration: const InputDecoration(
                    labelText: 'Switch Active Workspace',
                    border: OutlineInputBorder(),
                  ),
                  items: session.workspaces
                      .map(
                        (w) => DropdownMenuItem(
                          value: w.workspaceId,
                          child: Text('${w.workspaceName} (${w.role.label})'),
                        ),
                      )
                      .toList(),
                  onChanged: (id) {
                    if (id == null) return;
                    final next = session.workspaces
                        .firstWhere((w) => w.workspaceId == id);
                    widget.api.setActiveWorkspace(next);
                    Navigator.of(context).pop(true);
                  },
                ),
              ],
              const SizedBox(height: 14),
              Text(
                'Workspace Members (${_members.length})',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              if (_loading && _members.isEmpty)
                const LinearProgressIndicator()
              else
                ..._members.map(
                  (m) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            m.email,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        Chip(
                          label: Text(
                            m.role.label,
                            style: const TextStyle(fontSize: 11),
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                  ),
                ),
              if (role.canManageMembers) ...[
                const Divider(height: 24),
                const Text(
                  'Assign Team Member Role',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _memberEmailCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Existing User Email',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<EisUserRole>(
                        initialValue: _memberRole,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'Role',
                          border: OutlineInputBorder(),
                        ),
                        items: EisUserRole.values
                            .map(
                              (r) => DropdownMenuItem(
                                value: r,
                                child: Text(r.label),
                              ),
                            )
                            .toList(),
                        onChanged: (r) {
                          if (r != null) setState(() => _memberRole = r);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: _loading ? null : _assignMember,
                      icon: const Icon(Icons.person_add_rounded, size: 16),
                      label: const Text('Assign Role'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _loading ? null : _createWebhookKey,
                      icon: const Icon(Icons.key_rounded, size: 16),
                      label: const Text('Generate ERP Webhook Key'),
                    ),
                  ],
                ),
              ],
              const Divider(height: 24),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _newWorkspaceCtrl,
                      decoration: const InputDecoration(
                        labelText: 'New Company Workspace Name',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _loading
                        ? null
                        : () async {
                            final name = _newWorkspaceCtrl.text.trim();
                            if (name.isEmpty) return;
                            setState(() => _loading = true);
                            try {
                              await widget.api.bootstrapSupabaseWorkspace(
                                workspaceName: name,
                                seedDemo: true,
                              );
                              if (context.mounted) {
                                Navigator.of(context).pop(true);
                              }
                            } catch (e) {
                              if (mounted) {
                                setState(() {
                                  _error = e
                                      .toString()
                                      .replaceFirst('Exception: ', '');
                                  _loading = false;
                                });
                              }
                            }
                          },
                    child: const Text('Create'),
                  ),
                ],
              ),
              if (_status != null) ...[
                const SizedBox(height: 10),
                SelectableText(
                  _status!,
                  style: TextStyle(color: tokens.success, fontSize: 12),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: TextStyle(color: tokens.danger, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: _loading
              ? null
              : () async {
                  await widget.api.signOutSupabase();
                  if (context.mounted) Navigator.of(context).pop(true);
                },
          icon: const Icon(Icons.logout_rounded, size: 16),
          label: const Text('Sign Out'),
        ),
        TextButton.icon(
          onPressed: _loading
              ? null
              : () async {
                  unawaited(
                    widget.api.logAuthEvent('SIGN_OUT_ALL').catchError((_) {}),
                  );
                  await widget.api.signOutSupabase(globalScope: true);
                  if (context.mounted) Navigator.of(context).pop(true);
                },
          icon: const Icon(Icons.devices_other_rounded, size: 16),
          label: const Text('Sign Out All Devices'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_didMutate),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

// Gene - Dec, 30, 2026: Offline POS Outbox dialog with sync, quarantined retry, and clear actions
class _OfflineOutboxDialog extends StatefulWidget {
  final EisAppController controller;

  const _OfflineOutboxDialog({required this.controller});

  @override
  State<_OfflineOutboxDialog> createState() => _OfflineOutboxDialogState();
}

class _OfflineOutboxDialogState extends State<_OfflineOutboxDialog> {
  String? _statusMsg;

  String? get _workspaceFilter => widget.controller.api.isSupabase
      ? widget.controller.api.activeWorkspace?.workspaceId
      : null;

  Future<void> _syncNow() async {
    final summary = await widget.controller.syncOfflineOutbox();
    if (!mounted) return;
    setState(() {
      _statusMsg =
          'Attempted ${summary.attempted}: ${summary.synced} synced, '
          '${summary.transientFailed} deferred, ${summary.quarantined} quarantined.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = EisNeumorphicTokens.of(context);
    final items = widget.controller.api.listOutboxItems();
    final syncing = widget.controller.syncingOutbox;
    final hasQuarantined = widget.controller.quarantinedOutboxCount > 0;

    return AlertDialog(
      title: const Text('Offline POS Outbox'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Queued offline invoices, memos, and settlements wait here until connectivity returns.',
                style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
              ),
              if (_statusMsg != null) ...[
                const SizedBox(height: 10),
                NeumorphicWell(
                  padding: const EdgeInsets.all(10),
                  child: Text(
                    _statusMsg!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: tokens.accentPrimary,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (items.isEmpty)
                NeumorphicWell(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    'Outbox is empty. All offline mutations are synced.',
                    style: TextStyle(color: tokens.textSecondary),
                  ),
                )
              else
                ...items.map((item) {
                  final isQuarantined = item.status == 'QUARANTINED';
                  return NeumorphicWell(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${item.actionType} (${item.id})',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                            Text(
                              item.status,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: isQuarantined
                                    ? tokens.danger
                                    : tokens.warning,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Attempts: ${item.attempts} · Created: ${item.createdAt}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                        if (item.lastError != null &&
                            item.lastError!.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            item.lastError!,
                            style: TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                              color: tokens.danger,
                            ),
                          ),
                        ],
                        if (isQuarantined) ...[
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerRight,
                            child: OutlinedButton.icon(
                              onPressed: syncing
                                  ? null
                                  : () {
                                      widget.controller.api.outboxService
                                          .retryQuarantinedItem(item.id);
                                      unawaited(widget.controller.refreshAll());
                                      setState(() {
                                        _statusMsg =
                                            'Re-queued ${item.id} for sync.';
                                      });
                                    },
                              icon: const Icon(Icons.replay_rounded, size: 15),
                              label: const Text('Retry'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
      actions: [
        if (hasQuarantined)
          TextButton(
            onPressed: syncing
                ? null
                : () {
                    widget.controller.api.outboxService.clearQuarantined(
                      workspaceId: _workspaceFilter,
                    );
                    unawaited(widget.controller.refreshAll());
                    setState(() {
                      _statusMsg = 'Cleared quarantined items.';
                    });
                  },
            child: const Text('Clear Quarantined'),
          ),
        FilledButton.icon(
          onPressed: syncing || items.isEmpty ? null : _syncNow,
          icon: syncing
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync_rounded, size: 16),
          label: const Text('Sync Outbox Now'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/*
// Original Flutter starter template preserved per Code Modification & Deprecation Policy:
import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter Demo',
      theme: ThemeData(
        // This is the theme of your application.
        //
        // TRY THIS: Try running your application with "flutter run". You'll see
        // the application has a purple toolbar. Then, without quitting the app,
        // try changing the seedColor in the colorScheme below to Colors.green
        // and then invoke "hot reload" (save your changes or press the "hot
        // reload" button in a Flutter-supported IDE, or press "r" if you used
        // the command line to start the app).
        //
        // Notice that the counter didn't reset back to zero; the application
        // state is not lost during the reload. To reset the state, use hot
        // restart instead.
        //
        // This works for code too, not just values: Most code changes can be
        // tested with just a hot reload.
        colorScheme: .fromSeed(seedColor: Colors.deepPurple),
      ),
      home: const MyHomePage(title: 'Flutter Demo Home Page'),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  // This widget is the home page of your application. It is stateful, meaning
  // that it has a State object (defined below) that contains fields that affect
  // how it looks.

  // This class is the configuration for the state. It holds the values (in this
  // case the title) provided by the parent (in this case the App widget) and
  // used by the build method of the State. Fields in a Widget subclass are
  // always marked "final".

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  int _counter = 0;

  void _incrementCounter() {
    setState(() {
      // This call to setState tells the Flutter framework that something has
      // changed in this State, which causes it to rerun the build method below
      // so that the display can reflect the updated values. If we changed
      // _counter without calling setState(), then the build method would not be
      // called again, and so nothing would appear to happen.
      _counter++;
    });
  }

  @override
  Widget build(BuildContext context) {
    // This method is rerun every time setState is called, for instance as done
    // by the _incrementCounter method above.
    //
    // The Flutter framework has been optimized to make rerunning build methods
    // fast, so that you can just rebuild anything that needs updating rather
    // than having to individually change instances of widgets.
    // Gene - Dec, 23, 2026: reset idle timer on keyboard events as well as pointer taps
    // Gene - Dec, 25, 2026: wire Cmd/Ctrl+K command palette and Cmd/Ctrl+1..6 tab shortcuts
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
            _openCommandPalette,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _openCommandPalette,
        const SingleActivator(LogicalKeyboardKey.digit1, meta: true): () =>
            _ctrl.setSelectedIndex(0),
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
            _ctrl.setSelectedIndex(0),
        const SingleActivator(LogicalKeyboardKey.digit2, meta: true): () =>
            _ctrl.setSelectedIndex(1),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
            _ctrl.setSelectedIndex(1),
        const SingleActivator(LogicalKeyboardKey.digit3, meta: true): () =>
            _ctrl.setSelectedIndex(2),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
            _ctrl.setSelectedIndex(2),
        const SingleActivator(LogicalKeyboardKey.digit4, meta: true): () =>
            _ctrl.setSelectedIndex(3),
        const SingleActivator(LogicalKeyboardKey.digit4, control: true): () =>
            _ctrl.setSelectedIndex(3),
        const SingleActivator(LogicalKeyboardKey.digit5, meta: true): () =>
            _ctrl.setSelectedIndex(4),
        const SingleActivator(LogicalKeyboardKey.digit5, control: true): () =>
            _ctrl.setSelectedIndex(4),
        const SingleActivator(LogicalKeyboardKey.digit6, meta: true): () =>
            _ctrl.setSelectedIndex(5),
        const SingleActivator(LogicalKeyboardKey.digit6, control: true): () =>
            _ctrl.setSelectedIndex(5),
      },
      child: Focus(
      canRequestFocus: false,
      onKeyEvent: (_, _) {
        _resetIdleTimer();
        return KeyEventResult.ignored;
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _resetIdleTimer(),
        child: Scaffold(
      appBar: AppBar(
        // TRY THIS: Try changing the color here to a specific color (to
        // Colors.amber, perhaps?) and trigger a hot reload to see the AppBar
        // change color while the other colors stay the same.
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        // Here we take the value from the MyHomePage object that was created by
        // the App.build method, and use it to set our appbar title.
        title: Text(widget.title),
      ),
      body: Center(
        // Center is a layout widget. It takes a single child and positions it
        // in the middle of the parent.
        child: Column(
          // Column is also a layout widget. It takes a list of children and
          // arranges them vertically. By default, it sizes itself to fit its
          // children horizontally, and tries to be as tall as its parent.
          //
          // Column has various properties to control how it sizes itself and
          // how it positions its children. Here we use mainAxisAlignment to
          // center the children vertically; the main axis here is the vertical
          // axis because Columns are vertical (the cross axis would be
          // horizontal).
          //
          // TRY THIS: Invoke "debug painting" (choose the "Toggle Debug Paint"
          // action in the IDE, or press "p" in the console), to see the
          // wireframe for each widget.
          mainAxisAlignment: .center,
          children: [
            const Text('You have pushed the button this many times:'),
            Text(
              '$_counter',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _incrementCounter,
        tooltip: 'Increment',
        child: const Icon(Icons.add),
      ),
    );
  }
}
*/
