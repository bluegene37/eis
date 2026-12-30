// Gene - Nov, 20, 2026: Ported from eis_flutter screens.
// Gene - Nov, 20, 2026: Upgraded ERP Connectors with Soft UI 2.0 responsive grid, sculpted notification card, icon badges, and recessed endpoint pills.
// Gene - Dec, 4, 2026: add Flutter clipboard support, RBAC role model, and desktop bridge sync UI
// Gene - Dec, 5, 2026: upgrade ConnectorsScreen into Middleware Integration Hub (Enterprise + SME ERPs, tax rules, counterparties, callbacks)
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
// Gene - Dec, 30, 2026: import PDF templates and file downloader for 3-way reconciliation exports
import '../core/bir/bir_pdf_templates.dart';
import '../models/ies_models.dart';
import '../models/middleware_models.dart';
import '../models/workspace_models.dart';
import '../services/ies_api_client.dart';
import '../theme/eis_neumorphic_theme.dart';
// Gene - Dec, 25, 2026: import CSV pre-flight validation dialog
import '../utils/file_downloader.dart';
import '../widgets/csv_preflight_dialog.dart';
import '../widgets/neumorphic_widgets.dart';
import '../widgets/shared_components.dart';

class ConnectorsScreen extends StatefulWidget {
  final TaxpayerProfileModel? activeTaxpayer;
  final IesApiClient api;
  final VoidCallback onSynced;

  const ConnectorsScreen({
    super.key,
    required this.activeTaxpayer,
    required this.api,
    required this.onSynced,
  });

  @override
  State<ConnectorsScreen> createState() => _ConnectorsScreenState();
}

class _ConnectorsScreenState extends State<ConnectorsScreen> {
  final _csvCtrl = TextEditingController(
    text: 'CompInvoiceId,BuyerName,BuyerTin,DocType,TransClass,ItemNm,Qty,UnitPrice,TaxClassification,AtcCode\n'
        'CSV-2026-001,Salamat Logistics Corp,007123987,01,B2B,Thermal Printer Rolls,10,450,VATABLE,WC158\n'
        'CSV-2026-002,Visayas Tech Hub Inc,006987321,02,B2B,Cloud Compliance Audit,1,35000,VATABLE,WC160',
  );
  bool _busy = false;
  String? _statusMessage;

  // Gene - Dec, 4, 2026: manage scoped webhook and desktop agent API keys inside ConnectorsScreen
  final _keyLabelCtrl = TextEditingController(text: 'Desktop Sync PC 1');
  final _keyExpiryCtrl = TextEditingController(text: '90');
  final _keyRateCtrl = TextEditingController(text: '120');
  String _keyConnector = 'generic_pos';
  List<Map<String, dynamic>> _webhookKeys = const [];
  String? _newlyCreatedApiKey;
  String? _keyError;
  bool _keysBusy = false;

  // Gene - Dec, 5, 2026: middleware sub-views, ERP connection state, tax rules, counterparties, and callbacks
  String _activeTab = 'integrations';
  List<ErpConnectionModel> _connections = const [];
  List<TaxCodeMappingModel> _taxMappings = const [];
  List<CounterpartyModel> _counterparties = const [];
  List<OutboundWebhookDeliveryModel> _outboundWebhooks = const [];
  // Gene - Dec, 30, 2026: store reconciliation runs, busy flag, and sample invoices for 3-way recon CSV
  List<ReconciliationRunModel> _reconRuns = const [];
  List<StoredInvoiceModel> _knownInvoices = const [];
  bool _reconBusy = false;
  bool _mwLoading = false;

  bool get _canManageWebhookKeys {
    final role = widget.api.activeRole;
    return widget.api.isSupabase &&
        widget.api.isAuthenticatedInSupabase &&
        (role == EisUserRole.admin || role == EisUserRole.securityOfficer);
  }

  // Gene - Dec, 23, 2026: gate connector sync, mapping edits, and config by workspace role in Supabase mode
  bool get _canSyncConnectors =>
      !widget.api.isSupabase ||
      (widget.api.activeRole?.canSyncConnectors ?? false);

  bool get _canConfigureConnections {
    if (!widget.api.isSupabase) return true;
    final role = widget.api.activeRole;
    return role == EisUserRole.admin ||
        role == EisUserRole.accountant ||
        role == EisUserRole.securityOfficer;
  }

  @override
  void initState() {
    super.initState();
    _loadWebhookKeys();
    _loadMiddlewareData();
  }

  @override
  void didUpdateWidget(covariant ConnectorsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api ||
        oldWidget.api.activeWorkspace?.workspaceId !=
            widget.api.activeWorkspace?.workspaceId) {
      _loadWebhookKeys();
      _loadMiddlewareData();
    }
  }

  @override
  void dispose() {
    _csvCtrl.dispose();
    _keyLabelCtrl.dispose();
    _keyExpiryCtrl.dispose();
    _keyRateCtrl.dispose();
    super.dispose();
  }

  /*
  Future<void> _loadMiddlewareData() async {
    setState(() => _mwLoading = true);
    try {
      final conns = await widget.api.fetchErpConnections();
      final maps = await widget.api.fetchTaxMappings();
      final cps = await widget.api.fetchCounterparties();
      final hooks = await widget.api.fetchOutboundWebhooks();
      if (mounted) {
        setState(() {
          _connections = conns;
          _taxMappings = maps;
          _counterparties = cps;
          _outboundWebhooks = hooks;
        });
      }
    } catch (_) {
      // Ignore cleanly when pointed at legacy servers without middleware endpoints.
    } finally {
      if (mounted) setState(() => _mwLoading = false);
    }
  }
  */
  // Gene - Dec, 30, 2026: also fetch reconciliation runs and invoices for ERP control matching
  Future<void> _loadMiddlewareData() async {
    setState(() => _mwLoading = true);
    try {
      final conns = await widget.api.fetchErpConnections();
      final maps = await widget.api.fetchTaxMappings();
      final cps = await widget.api.fetchCounterparties();
      final hooks = await widget.api.fetchOutboundWebhooks();
      var runs = const <ReconciliationRunModel>[];
      var invoices = const <StoredInvoiceModel>[];
      try {
        runs = await widget.api.fetchReconciliations();
      } catch (_) {}
      try {
        invoices = await widget.api.fetchInvoices(
          taxpayerId: widget.activeTaxpayer?.id,
        );
      } catch (_) {}
      if (mounted) {
        setState(() {
          _connections = conns;
          _taxMappings = maps;
          _counterparties = cps;
          _outboundWebhooks = hooks;
          _reconRuns = runs;
          _knownInvoices = invoices;
        });
      }
    } catch (_) {
      // Ignore when pointed at legacy servers without middleware endpoints.
    } finally {
      if (mounted) setState(() => _mwLoading = false);
    }
  }

  Future<void> _loadWebhookKeys() async {
    if (!_canManageWebhookKeys) {
      if (mounted && _webhookKeys.isNotEmpty) {
        setState(() => _webhookKeys = const []);
      }
      return;
    }
    setState(() {
      _keysBusy = true;
      _keyError = null;
    });
    try {
      final list = await widget.api.listWebhookKeys();
      if (mounted) setState(() => _webhookKeys = list);
    } catch (e) {
      if (mounted) {
        setState(() => _keyError = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _keysBusy = false);
    }
  }

  Future<void> _createWebhookKey() async {
    if (!_canManageWebhookKeys) return;
    final label = _keyLabelCtrl.text.trim().isEmpty
        ? '$_keyConnector integration'
        : _keyLabelCtrl.text.trim();
    setState(() {
      _keysBusy = true;
      _keyError = null;
    });
    try {
      /*
      final res = await widget.api.createWebhookKey(
        connector: _keyConnector,
        label: label,
      );
      */
      // Gene - Dec, 5, 2026: send optional expiry days and per-minute rate limit when creating keys
      final expiry = int.tryParse(_keyExpiryCtrl.text.trim());
      final rateLimit = int.tryParse(_keyRateCtrl.text.trim());
      final matchedConn =
          _connections.where((c) => c.connector == _keyConnector).firstOrNull;
      final res = await widget.api.createWebhookKey(
        connector: _keyConnector,
        label: label,
        expiresInDays: expiry,
        rateLimitPerMin: rateLimit,
        connectionId: matchedConn?.id,
      );
      if (mounted) {
        setState(() {
          _newlyCreatedApiKey = res['apiKey']?.toString();
        });
      }
      await _loadWebhookKeys();
    } catch (e) {
      if (mounted) {
        setState(() => _keyError = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _keysBusy = false);
    }
  }

  Future<void> _revokeWebhookKey(String keyId) async {
    if (!_canManageWebhookKeys || keyId.isEmpty) return;
    setState(() {
      _keysBusy = true;
      _keyError = null;
    });
    try {
      await widget.api.revokeWebhookKey(keyId);
      await _loadWebhookKeys();
    } catch (e) {
      if (mounted) {
        setState(() => _keyError = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _keysBusy = false);
    }
  }

  String _endpointFor(String connector) {
    if (widget.api.isSupabase) {
      return '${widget.api.baseUrl}/functions/v1/eis-connectors?connector=$connector';
    }
    if (widget.api.useRemoteRest) {
      return '${widget.api.baseUrl}/api/connectors/$connector';
    }
    return '/api/connectors/$connector (local engine)';
  }

  Future<void> _copyEndpoint(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Copied $label to clipboard')),
      );
    }
  }

  Future<void> _runSampleSync(String connector) async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final tpId = widget.activeTaxpayer?.id;
      final suffix = DateTime.now().millisecondsSinceEpoch % 10000;
      late final StoredInvoiceModel rec;

      if (connector == 'sap_b1') {
        rec = await widget.api.syncConnector(
          'sap_b1',
          {
            'DocEntry': 91000 + suffix,
            'DocNum': 20260000 + suffix,
            // Gene - Dec, 23, 2026: send canonical SAP B1 DocObjectCode and WTCode fields
            'DocObjectCode': 'oInvoices',
            'CardCode': 'C10001',
            'CardName': 'Bayanihan Retail Holdings Corp.',
            'FederalTaxID': '008445566',
            'DocumentLines': [
              {
                'ItemCode': 'SAP-SRV-01',
                'ItemDescription': 'SAP B1 Service Layer Integration License',
                'Quantity': 1,
                'Price': 65000,
                'TaxCode': 'OVAT',
                'WTaxLiable': 'tYES',
                'WTCode': 'WC160',
              },
            ],
          },
          taxpayerId: tpId,
        );
      } else if (connector == 'netsuite') {
        rec = await widget.api.syncConnector(
          'netsuite',
          {
            'id': 'NS-$suffix',
            'tranId': 'NS-INV-$suffix',
            'type': 'CustInvc',
            'entity': {'refName': 'Ayala Enterprise Solutions Inc.'},
            'custbody_ph_tin': '007443322',
            'item': {
              'items': [
                {
                  'item': {'id': 'NS-ERP-01', 'refName': 'SuiteTalk Cloud Addon'},
                  'description': 'Oracle NetSuite SuiteTalk Subscription',
                  'quantity': 1,
                  'rate': 78000,
                  'taxCode': 'VAT_PH:S-PH',
                  'custcol_ph_atc': 'WC160',
                },
              ],
            },
          },
          taxpayerId: tpId,
        );
      } else if (connector == 'dynamics365') {
        rec = await widget.api.syncConnector(
          'dynamics365',
          {
            'id': 'd365-$suffix',
            'number': 'D365-SI-$suffix',
            // Gene - Dec, 23, 2026: send canonical Dynamics 365 field names
            'documentType': 'Invoice',
            'customerName': 'Ortigas Logistics Network Inc.',
            'taxRegistrationNumber': '006112233',
            'salesInvoiceLines': [
              {
                'lineObjectNumber': 'BC-PH-01',
                'description': 'Microsoft Dynamics 365 BC PH Bridge',
                'quantity': 2,
                'unitPrice': 24000,
                'taxCode': 'VAT12',
                'atcCode': 'WC158',
              },
            ],
          },
          taxpayerId: tpId,
        );
      } else if (connector == 'zoho_books') {
        rec = await widget.api.syncConnector(
          'zoho_books',
          {
            'invoice_id': 'zoho-$suffix',
            'invoice_number': 'ZB-INV-$suffix',
            'customer_name': 'Makati Creative Studio OPC',
            'tax_id': '005998877',
            'line_items': [
              {
                'sku': 'ZB-DESIGN-01',
                'name': 'Brand & Compliance Retainer',
                'quantity': 1,
                'rate': 28000,
                'tax_name': 'VAT 12%',
                'atc_code': 'WC160',
              },
            ],
          },
          taxpayerId: tpId,
        );
      } else if (connector == 'qne') {
        rec = await widget.api.syncConnector(
          'qne',
          {
            'Id': 'qne-$suffix',
            // Gene - Dec, 23, 2026: send canonical QNE InvoiceCode and DebtorTIN fields
            'InvoiceCode': 'QNE-SI-$suffix',
            'DocType': 'SI',
            'DebtorName': 'Manila Metro Distributors Corp.',
            'DebtorTIN': '004223344',
            'BranchCode': '0001',
            'Details': [
              {
                'StockCode': 'QNE-POS-01',
                'Description': 'QNE Optimum Warehouse Dispatch',
                'Qty': 5,
                'UnitPrice': 3600,
                'TaxCode': 'SR',
                'WTaxCode': 'WC158',
              },
            ],
          },
          taxpayerId: tpId,
        );
      } else if (connector == 'xero') {
        rec = await widget.api.syncConnector(
          'xero',
          {
            'InvoiceID': 'xero-sync-$suffix',
            'InvoiceNumber': 'XERO-SYNC-$suffix',
            'Type': 'ACCREC',
            'Status': 'AUTHORISED',
            'Contact': {
              'Name': 'Luzon Manufacturing Corp (via Xero)',
              'TaxNumber': '008765432',
            },
            'LineItems': [
              {
                'ItemCode': 'XERO-SVC',
                'Description': 'Monthly ERP Accounting Bridge',
                'Quantity': 1,
                'UnitAmount': 42000,
                'TaxType': 'OUTPUT',
                'AtcCode': 'WC160',
              },
            ],
          },
          taxpayerId: tpId,
        );
      } else if (connector == 'quickbooks') {
        rec = await widget.api.syncConnector(
          'quickbooks',
          {
            'Id': 'qbo-sync-$suffix',
            'DocNumber': 'QBO-INV-$suffix',
            'TxnType': 'Invoice',
            'CustomerRef': {
              'name': 'Mindanao Agri Exports Inc (via QBO)',
              'tin': '005889900',
              'branchCd': '0000',
            },
            'Line': [
              {
                'Description': 'Agri-Supply Export Automation',
                'SalesItemLineDetail': {
                  'Qty': 2,
                  'UnitPrice': 18500,
                  'TaxCodeRef': {'value': 'VAT12'},
                  'AtcCode': 'WC160',
                },
              },
            ],
          },
          taxpayerId: tpId,
        );
      // } else {
      //   rec = await widget.api.syncConnector(
      //     'odoo',
      //     {
      //       'id': suffix,
      //       'name': 'ODOO/2026/$suffix',
      //       'move_type': 'out_invoice',
      //       'partner_id': {
      //         'name': 'Davao Retail Group Corp (via Odoo)',
      //         'vat': '004667788',
      //         'city': 'Davao City',
      //       },
      //       'invoice_line_ids': [
      //         {
      //           'product_code': 'ODOO-POS',
      //           'name': 'Odoo l10n_ph POS Integration Pack',
      //           'quantity': 3,
      //           'price_unit': 12000,
      //           'tax_ids': ['VAT_12'],
      //           'l10n_ph_atc': 'WC160',
      //         },
      //       ],
      //     },
      //     taxpayerId: tpId,
      //   );
      // }
      // Gene - Dec, 4, 2026: handle generic_pos desktop accounting bridge sample sync alongside Odoo
      } else if (connector == 'odoo') {
        rec = await widget.api.syncConnector(
          'odoo',
          {
            'id': suffix,
            'name': 'ODOO/2026/$suffix',
            'move_type': 'out_invoice',
            'partner_id': {
              'name': 'Davao Retail Group Corp (via Odoo)',
              'vat': '004667788',
              'city': 'Davao City',
            },
            'invoice_line_ids': [
              {
                'product_code': 'ODOO-POS',
                'name': 'Odoo l10n_ph POS Integration Pack',
                'quantity': 3,
                'price_unit': 12000,
                'tax_ids': ['VAT_12'],
                'l10n_ph_atc': 'WC160',
              },
            ],
          },
          taxpayerId: tpId,
        );
      } else {
        rec = await widget.api.syncConnector(
          'generic_pos',
          {
            'externalRefId': 'desktop-sync-$suffix',
            'compInvoiceId': 'QB-DT-$suffix',
            'sourceSystem': 'DESKTOP_BRIDGE',
            'systemType': 'CAS',
            'docType': '01',
            'buyerName': 'Cebu Hardware & Supply Corp (Desktop Sync)',
            'buyerTin': '009445566',
            'buyerBranchCd': '0000',
            'items': [
              {
                'itemCd': 'DT-POS-01',
                'itemNm': 'Desktop Accounting Bridge Sync Test',
                'qty': 2,
                'unitPrice': 8500,
                'taxClassification': 'VATABLE',
                'atcCode': 'WC158',
              },
            ],
          },
          taxpayerId: tpId,
        );
      }

      setState(() {
        _statusMessage =
            'Synced ${rec.compInvoiceId} from ${connector.toUpperCase()} -> ${rec.ackCode} (${rec.eisUniqueId})';
      });
      widget.onSynced();
      await _loadMiddlewareData();
    } catch (e) {
      setState(() => _statusMessage = 'Sync failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importCsv() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final count = await widget.api.importCsvBatch(
        _csvCtrl.text,
        taxpayerId: widget.activeTaxpayer?.id,
      );
      setState(() {
        _statusMessage = 'CSV Batch imported & transmitted $count invoice(s) to BIR EIS.';
      });
      widget.onSynced();
      await _loadMiddlewareData();
    } catch (e) {
      setState(() => _statusMessage = 'CSV Error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // Gene - Dec, 25, 2026: validate CSV rows against existing invoice refs before BIR batch dispatch
  Future<void> _preflightAndImportCsv() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      var existingRefs = <String>{};
      try {
        final invoices = await widget.api.fetchInvoices(
          taxpayerId: widget.activeTaxpayer?.id,
        );
        existingRefs = invoices
            .map((inv) => inv.compInvoiceId.trim())
            .where((id) => id.isNotEmpty)
            .toSet();
      } catch (_) {
        // Keep the pre-flight dialog usable even if existing ref lookup fails.
      }
      if (!mounted) return;
      final cleanCsv = await showCsvPreflightDialog(
        context,
        rawCsv: _csvCtrl.text,
        existingRefs: existingRefs,
      );
      if (cleanCsv == null || cleanCsv.trim().isEmpty || !mounted) return;
      final count = await widget.api.importCsvBatch(
        cleanCsv,
        taxpayerId: widget.activeTaxpayer?.id,
      );
      if (!mounted) return;
      setState(() {
        _statusMessage =
            'Pre-flight validated & transmitted $count invoice(s) to BIR EIS.';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Pre-flight batch imported $count invoice(s) to BIR EIS.',
          ),
        ),
      );
      widget.onSynced();
      await _loadMiddlewareData();
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'CSV Pre-Flight Error: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

//   @override
//   Widget build(BuildContext context) {
//     return ListView(
//       padding: const EdgeInsets.all(20),
//       children: [
//         if (_statusMessage != null)
//           Padding(
//             padding: const EdgeInsets.only(bottom: 14),
//             child: MaterialBanner(
//               content: Text(_statusMessage!),
//               leading: const Icon(Icons.check_circle_outline_rounded),
//               actions: [
//                 TextButton(
//                   onPressed: () => setState(() => _statusMessage = null),
//                   child: const Text('Dismiss'),
//                 ),
//               ],
//             ),
//           ),
//         Wrap(
//           spacing: 12,
//           runSpacing: 12,
//           children: [
//             _connectorCard(
//               context,
//               title: 'Xero Accounting (OAuth2 / Webhook)',
//               subtitle:
//                   'Maps ACCREC/ACCPAY & TaxTypes (OUTPUT, EXEMPTOUTPUT, ZERORATEDOUTPUT) into BIR v2.01 + CAS Books.',
//               icon: Icons.sync_alt_rounded,
//               endpoint: 'POST /api/connectors/xero',
//               onTest: () => _runSampleSync('xero'),
//             ),
//             _connectorCard(
//               context,
//               title: 'QuickBooks Online (QBO)',
//               subtitle:
//                   'Maps QBO Invoice, CreditMemo & Bill payloads with Line TaxCodeRef & Customer TIN into BIR EIS + QAP/2307.',
//               icon: Icons.cloud_sync_rounded,
//               endpoint: 'POST /api/connectors/quickbooks',
//               onTest: () => _runSampleSync('quickbooks'),
//             ),
//             _connectorCard(
//               context,
//               title: 'Odoo ERP (l10n_ph account.move)',
//               subtitle:
//                   'Maps Odoo out_invoice / out_refund / in_invoice + l10n_ph_atc withholding lines directly to BIR EIS & CAS.',
//               icon: Icons.hub_rounded,
//               endpoint: 'POST /api/connectors/odoo',
//               onTest: () => _runSampleSync('odoo'),
//             ),
//           ],
//         ),
//         const SizedBox(height: 16),
//         SectionCard(
//           title: 'CSV / Excel Batch Importer (Up to 100 Invoices / Batch)',
//           subtitle:
//               'Paste CSV lines to validate EOPT tax rules, generate 24-char EisUniqueIds, JWS-sign, AES-encrypt, and transmit.',
//           trailing: FilledButton.icon(
//             onPressed: _busy ? null : _importCsv,
//             icon: const Icon(Icons.upload_file_rounded),
//             label: const Text('Import & Transmit Batch'),
//           ),
//           child: TextField(
//             controller: _csvCtrl,
//             maxLines: 6,
//             style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
//             decoration: const InputDecoration(
//               border: OutlineInputBorder(),
//             ),
//           ),
//         ),
//       ],
//     );
//   }
//
//   Widget _connectorCard(
//     BuildContext context, {
//     required String title,
//     required String subtitle,
//     required IconData icon,
//     required String endpoint,
//     required VoidCallback onTest,
//   }) {
//     return SizedBox(
//       width: 380,
//       child: SectionCard(
//         title: title,
//         subtitle: endpoint,
//         trailing: Icon(icon, color: Theme.of(context).colorScheme.primary),
//         child: Column(
//           crossAxisAlignment: CrossAxisAlignment.start,
//           children: [
//             Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
//             const SizedBox(height: 12),
//             FilledButton.tonalIcon(
//               onPressed: _busy ? null : onTest,
//               icon: const Icon(Icons.play_arrow_rounded),
//               label: const Text('Test Live Sync to BIR EIS'),
//             ),
//           ],
//         ),
//       ),
//     );
//   }
// }
  Future<void> _showConfigureConnectionDialog(
    String connector,
    String defaultTitle,
    ErpConnectionModel? existing,
  ) async {
    final nameCtrl = TextEditingController(
      text: existing?.displayName ?? defaultTitle,
    );
    final urlCtrl = TextEditingController(
      text: existing?.outboundWebhookUrl ?? '',
    );
    final inboundSecretCtrl = TextEditingController();
    final outboundSecretCtrl = TextEditingController();
    // Gene - Dec, 23, 2026: normalize status/authMode to exact DB values so Configure dialog never crashes
    final rawStatus = (existing?.status ?? 'ACTIVE').toUpperCase();
    var status = const ['ACTIVE', 'PAUSED', 'ERROR'].contains(rawStatus)
        ? rawStatus
        : 'ACTIVE';
    final rawAuth = (existing?.authMode ?? 'api_key').toLowerCase();
    var authMode = rawAuth == 'hmac_sha256'
        ? 'hmac_webhook'
        : rawAuth == 'webhook_key'
            ? 'api_key'
            : (const ['api_key', 'hmac_webhook', 'oauth2', 'desktop_agent']
                    .contains(rawAuth)
                ? rawAuth
                : 'api_key');
    var requireHmac = existing?.requireHmac ?? false;
    var autoTransmit = existing?.autoTransmit ?? true;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text('Configure $defaultTitle'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Connection Display Name',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: status,
                          decoration: const InputDecoration(
                            labelText: 'Status',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'ACTIVE', child: Text('ACTIVE')),
                            DropdownMenuItem(value: 'PAUSED', child: Text('PAUSED')),
                            DropdownMenuItem(value: 'ERROR', child: Text('ERROR')),
                          ],
                          onChanged: (v) =>
                              setDlgState(() => status = v ?? 'ACTIVE'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: authMode,
                          decoration: const InputDecoration(
                            labelText: 'Auth Mode',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'api_key', child: Text('API Key')),
                            DropdownMenuItem(value: 'hmac_webhook', child: Text('HMAC-SHA256')),
                            DropdownMenuItem(value: 'oauth2', child: Text('OAuth2')),
                            DropdownMenuItem(value: 'desktop_agent', child: Text('Desktop Agent')),
                          ],
                          onChanged: (v) =>
                              setDlgState(() => authMode = v ?? 'api_key'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Outbound ACK Callback URL (HTTPS)',
                      hintText: 'https://erp.example.ph/hooks/bir-ack',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: inboundSecretCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Inbound Webhook HMAC Secret (optional update)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: outboundSecretCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Outbound Callback Signing Secret (optional update)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Require HMAC Signature (X-EIS-Signature)'),
                    value: requireHmac,
                    onChanged: (v) => setDlgState(() => requireHmac = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-transmit to BIR EIS v2.01'),
                    value: autoTransmit,
                    onChanged: (v) => setDlgState(() => autoTransmit = v),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Save Connection'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      // Gene - Dec, 23, 2026: wrap connection save in try/catch with SnackBar feedback
      try {
        await widget.api.upsertErpConnection({
          if (existing != null) 'id': existing.id,
          'taxpayerId': widget.activeTaxpayer?.id,
          'connector': connector,
          'displayName': nameCtrl.text.trim(),
          'status': status,
          'authMode': authMode,
          'outboundWebhookUrl': urlCtrl.text.trim().isEmpty
              ? null
              : urlCtrl.text.trim(),
          'requireHmac': requireHmac,
          'autoTransmit': autoTransmit,
          if (inboundSecretCtrl.text.trim().isNotEmpty)
            'webhookSecret': inboundSecretCtrl.text.trim(),
          if (outboundSecretCtrl.text.trim().isNotEmpty)
            'outboundSecret': outboundSecretCtrl.text.trim(),
        });
        await _loadMiddlewareData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Saved $defaultTitle connection.')),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to save connection: $e')),
          );
        }
      }
    }

    nameCtrl.dispose();
    urlCtrl.dispose();
    inboundSecretCtrl.dispose();
    outboundSecretCtrl.dispose();
  }

  Future<void> _showAddTaxMappingDialog() async {
    final codeCtrl = TextEditingController();
    final atcCtrl = TextEditingController(text: 'WC160');
    final descCtrl = TextEditingController();
    var connector = 'sap_b1';
    var birClass = 'VATABLE';
    // Gene - Dec, 25, 2026: show inline validation error instead of silently closing when ERP tax code is blank
    String? codeError;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Add ERP Tax Code Mapping'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: connector,
                  decoration: const InputDecoration(
                    labelText: 'ERP Connector',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'sap_b1', child: Text('SAP Business One')),
                    DropdownMenuItem(value: 'netsuite', child: Text('Oracle NetSuite')),
                    DropdownMenuItem(value: 'dynamics365', child: Text('Dynamics 365 BC')),
                    DropdownMenuItem(value: 'zoho_books', child: Text('Zoho Books PH')),
                    DropdownMenuItem(value: 'qne', child: Text('QNE Optimum')),
                    DropdownMenuItem(value: 'xero', child: Text('Xero')),
                    DropdownMenuItem(value: 'quickbooks', child: Text('QuickBooks')),
                    DropdownMenuItem(value: 'odoo', child: Text('Odoo l10n_ph')),
                  ],
                  onChanged: (v) => setDlg(() => connector = v ?? 'sap_b1'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: codeCtrl,
                  decoration: InputDecoration(
                    labelText: 'ERP Tax Code (e.g. OVAT, SR, VAT_PH:S-PH)',
                    errorText: codeError,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: birClass,
                  decoration: const InputDecoration(
                    labelText: 'BIR VAT Classification',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'VATABLE', child: Text('VATABLE (12%)')),
                    DropdownMenuItem(value: 'VAT_EXEMPT', child: Text('VAT_EXEMPT')),
                    DropdownMenuItem(value: 'ZERO_RATED', child: Text('ZERO_RATED')),
                  ],
                  onChanged: (v) => setDlg(() => birClass = v ?? 'VATABLE'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: atcCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Default ATC Code (optional, e.g. WC160)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Description',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (codeCtrl.text.trim().isEmpty) {
                  setDlg(() => codeError = 'ERP Tax Code is required.');
                  return;
                }
                Navigator.of(ctx).pop(true);
              },
              child: const Text('Save Mapping'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && codeCtrl.text.trim().isNotEmpty) {
      final atc = atcCtrl.text.trim().isEmpty ? null : atcCtrl.text.trim();
      try {
        await widget.api.upsertTaxMapping({
          'connector': connector,
          'externalTaxCode': codeCtrl.text.trim(),
          'birTaxClassification': birClass,
          'defaultAtcCode': atc,
          'description': descCtrl.text.trim(),
        });
        await _loadMiddlewareData();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to save tax mapping: $e')),
          );
        }
      }
    }
    codeCtrl.dispose();
    atcCtrl.dispose();
    descCtrl.dispose();
  }

  Future<void> _showAddCounterpartyDialog() async {
    final nameCtrl = TextEditingController();
    final tinCtrl = TextEditingController();
    final branchCtrl = TextEditingController(text: '0000');
    final atcCtrl = TextEditingController(text: 'WC160');
    var kind = 'BOTH';
    // Gene - Dec, 25, 2026: show inline validation error instead of silently closing when Registered Name is blank
    String? nameError;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Add Counterparty (TIN Master)'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: kind,
                  decoration: const InputDecoration(
                    labelText: 'Counterparty Kind',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'BUYER', child: Text('Buyer (AR)')),
                    DropdownMenuItem(value: 'SUPPLIER', child: Text('Supplier (AP)')),
                    DropdownMenuItem(value: 'BOTH', child: Text('Buyer & Supplier')),
                  ],
                  onChanged: (v) => setDlg(() => kind = v ?? 'BOTH'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: 'Registered Name',
                    errorText: nameError,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: tinCtrl,
                        decoration: const InputDecoration(
                          labelText: '9-Digit TIN',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: branchCtrl,
                        decoration: const InputDecoration(
                          labelText: 'BranchCd',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: atcCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Default ATC Code (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) {
                  setDlg(() => nameError = 'Registered Name is required.');
                  return;
                }
                Navigator.of(ctx).pop(true);
              },
              child: const Text('Save Counterparty'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      try {
        await widget.api.upsertCounterparty({
          'kind': kind,
          'registeredName': nameCtrl.text.trim(),
          if (tinCtrl.text.trim().isNotEmpty) 'tin': tinCtrl.text.trim(),
          'branchCd': branchCtrl.text.trim().isEmpty ? '0000' : branchCtrl.text.trim(),
          if (atcCtrl.text.trim().isNotEmpty)
            'defaultAtcCode': atcCtrl.text.trim(),
        });
        await _loadMiddlewareData();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to save counterparty: $e')),
          );
        }
      }
    }
    nameCtrl.dispose();
    tinCtrl.dispose();
    branchCtrl.dispose();
    atcCtrl.dispose();
  }

  // Gene - Dec, 30, 2026: build sample 3-row ERP control CSV with matched invoice, 1-centavo variance, and missing ERP row
  String _buildSampleVarianceCsv(List<StoredInvoiceModel> invoices) {
    final buf = StringBuffer('InvoiceNo,IssueDate,NetSales,VatAmt,TotalDue\n');
    final sales = invoices.where((i) => i.direction == 'SALES').toList();
    final pool = sales.isNotEmpty ? sales : invoices;
    if (pool.length >= 2) {
      final inv1 = pool[0];
      final d1 = inv1.issueDtm.length >= 10 ? inv1.issueDtm.substring(0, 10) : '2026-12-30';
      buf.writeln(
        '${inv1.compInvoiceId},$d1,${inv1.summary.netSales.toStringAsFixed(2)},${inv1.summary.vatAmt.toStringAsFixed(2)},${inv1.summary.totalAmountDue.toStringAsFixed(2)}',
      );
      final inv2 = pool[1];
      final d2 = inv2.issueDtm.length >= 10 ? inv2.issueDtm.substring(0, 10) : '2026-12-30';
      final varianceTotal = (inv2.summary.totalAmountDue + 0.01).toStringAsFixed(2);
      buf.writeln(
        '${inv2.compInvoiceId},$d2,${inv2.summary.netSales.toStringAsFixed(2)},${inv2.summary.vatAmt.toStringAsFixed(2)},$varianceTotal',
      );
    } else if (pool.length == 1) {
      final inv1 = pool[0];
      final d1 = inv1.issueDtm.length >= 10 ? inv1.issueDtm.substring(0, 10) : '2026-12-30';
      final varianceTotal = (inv1.summary.totalAmountDue + 0.01).toStringAsFixed(2);
      buf.writeln(
        '${inv1.compInvoiceId},$d1,${inv1.summary.netSales.toStringAsFixed(2)},${inv1.summary.vatAmt.toStringAsFixed(2)},$varianceTotal',
      );
      buf.writeln('ERP-SAMPLE-1002,2026-12-30,5000.00,600.00,5600.00');
    } else {
      buf.writeln('SI-2026-0001,2026-12-30,10000.00,1200.00,11200.00');
      buf.writeln('SI-2026-0002,2026-12-30,5000.00,600.00,5600.01');
    }
    buf.writeln('ERP-ONLY-9999,2026-12-30,12500.00,1500.00,14000.00');
    return buf.toString().trimRight();
  }

  Future<void> _runThreeWayRecon({String? erpControlRaw}) async {
    setState(() => _reconBusy = true);
    try {
      final run = await widget.api.runReconciliation(
        taxpayerId: widget.activeTaxpayer?.id,
        erpControlRaw: erpControlRaw,
      );
      final runs = await widget.api.fetchReconciliations();
      if (mounted) {
        setState(() {
          _reconRuns = runs.isNotEmpty ? runs : [run];
          _statusMessage =
              '3-Way Reconciliation (${run.periodLabel}): ${run.status} | Exceptions: ${run.discrepancyCount} | Variance: ${formatPhp(run.varianceAmt)}';
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('3-Way Reconciliation failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _reconBusy = false);
    }
  }

  Future<void> _openErpControlReconDialog() async {
    var invoices = _knownInvoices;
    if (invoices.isEmpty) {
      try {
        invoices = await widget.api.fetchInvoices(
          taxpayerId: widget.activeTaxpayer?.id,
        );
      } catch (_) {}
    }
    if (!mounted) return;
    final csvCtrl = TextEditingController();
    String? inputError;

    final rawCsv = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('3-Way Centavo Reconciliation (ERP Control)'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Paste an ERP invoice control register (CSV or JSON) to match against BIR EIS transmissions and CAS Sales Journals down to the centavo.',
                    style: TextStyle(fontSize: 12.5),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('recon_load_sample_csv_btn'),
                        onPressed: () {
                          setDlgState(() {
                            csvCtrl.text = _buildSampleVarianceCsv(invoices);
                            inputError = null;
                          });
                        },
                        icon: const Icon(Icons.science_outlined, size: 16),
                        label: const Text('Load Sample Variance CSV'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('recon_erp_csv_input'),
                    controller: csvCtrl,
                    maxLines: 7,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                    decoration: InputDecoration(
                      labelText: 'ERP Control CSV / JSON',
                      hintText:
                          'InvoiceNo,IssueDate,NetSales,VatAmt,TotalDue\nSI-2026-0001,2026-12-30,10000.00,1200.00,11200.00',
                      errorText: inputError,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () {
                if (csvCtrl.text.trim().isEmpty) {
                  setDlgState(
                    () => inputError = 'Paste ERP control CSV/JSON or load sample.',
                  );
                  return;
                }
                Navigator.of(ctx).pop(csvCtrl.text);
              },
              icon: const Icon(Icons.fact_check_outlined, size: 18),
              label: const Text('Run 3-Way Centavo Recon'),
            ),
          ],
        ),
      ),
    );
    csvCtrl.dispose();

    if (rawCsv != null && rawCsv.trim().isNotEmpty) {
      await _runThreeWayRecon(erpControlRaw: rawCsv);
    }
  }

  Future<void> _downloadReconCsv(ReconciliationRunModel run) async {
    try {
      final safePeriod = run.periodLabel.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final res = await downloadTextFile(
        filename: 'recon_3way_${safePeriod}_${run.id}.csv',
        content: run.toAuditCsv(),
        mimeType: 'text/csv;charset=utf-8',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res ?? 'Downloaded 3-way reconciliation CSV.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Recon CSV download failed: $e')),
        );
      }
    }
  }

  Future<void> _downloadReconPdf(ReconciliationRunModel run) async {
    try {
      final tp = widget.activeTaxpayer;
      final bytes = BirPdfTemplates.renderReconciliationPdf(
        run,
        taxpayerName: tp?.registeredName ?? 'Registered Taxpayer',
        taxpayerTin: tp?.tin ?? '000000000',
      );
      final safePeriod = run.periodLabel.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final saved = await downloadBinaryFile(
        filename: 'recon_3way_${safePeriod}_${run.id}.pdf',
        bytes: bytes,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              saved != null
                  ? 'Saved PDF: $saved'
                  : 'Downloaded recon_3way_${safePeriod}_${run.id}.pdf',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Recon PDF download failed: $e')),
        );
      }
    }
  }

  Future<void> _pullErpConnection(ErpConnectionModel conn) async {
    setState(() => _busy = true);
    try {
      final res = await widget.api.pullErpInvoices(
        connectionId: conn.id,
        taxpayerId: widget.activeTaxpayer?.id,
      );
      widget.onSynced();
      await _loadMiddlewareData();
      if (mounted) {
        final pulled = res['pulledCount'] ?? res['ingestedCount'] ?? 0;
        final ingested = res['ingestedCount'] ?? pulled;
        final msg =
            'Pulled $pulled invoice(s) from ${conn.displayName} ($ingested transmitted).';
        setState(() => _statusMessage = msg);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ERP pull failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // Gene - Dec, 5, 2026: build Middleware Integration Hub with segmented views and Enterprise+SME cards
  @override
  Widget build(BuildContext context) {
    final tokens = EisNeumorphicTokens.of(context);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'integrations',
                    label: Text('ERPs (Big & SME)'),
                    icon: Icon(Icons.hub_rounded),
                  ),
                  ButtonSegment(
                    value: 'rules',
                    label: Text('Tax & TINs'),
                    icon: Icon(Icons.rule_folder_outlined),
                  ),
                  ButtonSegment(
                    value: 'callbacks',
                    label: Text('Callbacks'),
                    icon: Icon(Icons.webhook_rounded),
                  ),
                  ButtonSegment(
                    value: 'batch',
                    label: Text('CSV & Keys'),
                    icon: Icon(Icons.vpn_key_outlined),
                  ),
                ],
                selected: {_activeTab},
                onSelectionChanged: (sel) =>
                    setState(() => _activeTab = sel.first),
              ),
            ),
            if (_mwLoading)
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (_statusMessage != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: NeumorphicSurface(
              depth: NeumorphicDepth.subtle,
              borderRadius: 16,
              tintColor: tokens.accentPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  NeumorphicIconBadge(
                    icon: Icons.check_circle_outline_rounded,
                    color: tokens.success,
                    size: 36,
                    iconSize: 18,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _statusMessage!,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _statusMessage = null),
                    child: const Text('Dismiss'),
                  ),
                ],
              ),
            ),
          ),
        if (_activeTab == 'integrations') ...[
          _buildConnectorGroup(
            context,
            tokens,
            heading: 'Enterprise ERPs (SAP B1, NetSuite, Dynamics 365 BC)',
            specs: const [
              (
                'sap_b1',
                'SAP Business One (Service Layer)',
                'Maps OINV/ORIN/OPCH + DocEntry/ObjType, OVAT tax codes, and WTaxLiable ATC lines to BIR v2.01 & CAS.',
                Icons.apartment_rounded,
              ),
              (
                'netsuite',
                'Oracle NetSuite (SuiteTalk PH)',
                'Maps CustInvc/CustCred/VendBill + custbody_ph_tin & custcol_ph_atc items directly into BIR EIS & SLSP.',
                Icons.business_center_rounded,
              ),
              (
                'dynamics365',
                'Microsoft Dynamics 365 BC',
                'Maps Sales/Purchase Invoices & Credit Memos + VATRegistrationNumber & PH ATC lines to BIR v2.01.',
                Icons.grid_view_rounded,
              ),
            ],
          ),
          const SizedBox(height: 20),
          _buildConnectorGroup(
            context,
            tokens,
            heading: 'SME & Local PH Accounting (Zoho Books, QNE, Xero, QBO, Odoo, POS)',
            specs: const [
              (
                'zoho_books',
                'Zoho Books PH Edition',
                'Maps invoice_id, customer_name, line_items, and BIR tax_name / atc_code tags to BIR v2.01 & CAS.',
                Icons.auto_stories_rounded,
              ),
              (
                'qne',
                'QNE Optimum Accounting PH',
                'Maps PH CAS SI/DN/CN/PI documents (SR, ES, ZR tax codes + WTaxCode) into BIR EIS JSON & .DAT files.',
                Icons.calculate_rounded,
              ),
              (
                'xero',
                'Xero Accounting (OAuth2 / Webhook)',
                'Maps ACCREC/ACCPAY & TaxTypes (OUTPUT, EXEMPTOUTPUT, ZERORATEDOUTPUT) into BIR v2.01 + CAS Books.',
                Icons.sync_alt_rounded,
              ),
              (
                'quickbooks',
                'QuickBooks Online (QBO)',
                'Maps QBO Invoice, CreditMemo & Bill payloads with Line TaxCodeRef & Customer TIN into BIR EIS + QAP/2307.',
                Icons.cloud_sync_rounded,
              ),
              (
                'odoo',
                'Odoo ERP (l10n_ph account.move)',
                'Maps Odoo out_invoice / out_refund / in_invoice + l10n_ph_atc withholding lines directly to BIR EIS & CAS.',
                Icons.hub_rounded,
              ),
              (
                'generic_pos',
                'Desktop Accounting / POS Bridge',
                'For local POS, QuickBooks Desktop, Sage, and Tally via tools/eis_sync_agent + HMAC & Idempotency-Key.',
                Icons.desktop_windows_rounded,
              ),
            ],
          ),
          const SizedBox(height: 20),
          _buildThreeWayReconCard(context, tokens),
        ] else if (_activeTab == 'rules') ...[
          _buildTaxAndCounterpartiesView(context, tokens),
        ] else if (_activeTab == 'callbacks') ...[
          _buildOutboundCallbacksView(context, tokens),
        ] else ...[
          // SectionCard(
          //   icon: Icons.upload_file_rounded,
          //   title: 'CSV / Excel Batch Importer (Up to 100 Invoices / Batch)',
          //   subtitle:
          //       'Paste CSV lines (optional BranchCd & Direction columns) to validate EOPT tax rules, JWS-sign, AES-encrypt, and transmit.',
          //   trailing: FilledButton.icon(
          //     onPressed: (_busy || !_canSyncConnectors) ? null : _importCsv,
          //     icon: const Icon(Icons.upload_file_rounded),
          //     label: const Text('Import & Transmit Batch'),
          //   ),
          //   child: TextField(
          //     controller: _csvCtrl,
          //     maxLines: 6,
          //     style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          //     decoration: const InputDecoration(
          //       border: OutlineInputBorder(),
          //     ),
          //   ),
          // ),
          // Gene - Dec, 25, 2026: add Pre-Flight Validate & Dispatch button in a Wrap next to direct CSV import
          SectionCard(
            icon: Icons.upload_file_rounded,
            title: 'CSV / Excel Batch Importer (Up to 100 Invoices / Batch)',
            subtitle:
                'Paste CSV lines (optional BranchCd & Direction columns) to validate EOPT tax rules, JWS-sign, AES-encrypt, and transmit.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _csvCtrl,
                  maxLines: 6,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: (_busy || !_canSyncConnectors)
                          ? null
                          : _preflightAndImportCsv,
                      icon: const Icon(Icons.fact_check_outlined),
                      label: const Text('Pre-Flight Validate & Dispatch'),
                    ),
                    FilledButton.icon(
                      onPressed:
                          (_busy || !_canSyncConnectors) ? null : _importCsv,
                      icon: const Icon(Icons.upload_file_rounded),
                      label: const Text('Import & Transmit Batch'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          // Gene - Dec, 4, 2026: allow admin and security officers to manage scoped webhook and desktop agent API keys
          if (_canManageWebhookKeys) ...[
            const SizedBox(height: 18),
            _buildWebhookKeysSection(context, tokens),
          ],
        ],
      ],
    );
  }

  Widget _buildThreeWayReconCard(
    BuildContext context,
    EisNeumorphicTokens tokens,
  ) {
    final latestRun = _reconRuns.firstOrNull;
    final showReconDetail = latestRun != null &&
        (latestRun.erpControlCount > 0 || latestRun.exceptions.isNotEmpty);

    return SectionCard(
      icon: Icons.fact_check_rounded,
      title: '3-Way Centavo Reconciliation (ERP Control vs EIS vs CAS)',
      subtitle:
          'Match ERP control CSV/JSON invoice totals against BIR EIS transmissions and CAS Sales Journals.',
      trailing: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            key: const Key('recon_attach_erp_csv_btn'),
            onPressed: (_reconBusy || !_canSyncConnectors)
                ? null
                : _openErpControlReconDialog,
            icon: const Icon(Icons.upload_file_rounded, size: 18),
            label: const Text('ERP Control CSV/JSON'),
          ),
          FilledButton.tonalIcon(
            onPressed: (_reconBusy || !_canSyncConnectors)
                ? null
                : () => _runThreeWayRecon(),
            icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
            label: const Text('Run Quick Recon'),
          ),
        ],
      ),
      child: latestRun == null
          ? Text(
              'Attach an ERP Control CSV/JSON or run a quick check to verify centavo-level 3-way parity.',
              style: TextStyle(color: tokens.textSecondary),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusBadge(
                      label: latestRun.status,
                      color: latestRun.status == 'MATCHED'
                          ? tokens.success
                          : tokens.warning,
                    ),
                    StatusBadge(
                      label:
                          'Period ${latestRun.periodLabel} | BIR OK: ${latestRun.birTransmittedCount}',
                      color: tokens.accentSecondary,
                    ),
                    if (showReconDetail) ...[
                      StatusBadge(
                        label:
                            'ERP Control: ${latestRun.erpControlCount} rows (${formatPhp(latestRun.erpControlTotalDue)})',
                        color: tokens.accentPrimary,
                      ),
                      StatusBadge(
                        label:
                            'Exceptions: ${latestRun.exceptions.length} | Variance: ${formatPhp(latestRun.varianceAmt)}',
                        color: latestRun.exceptions.isEmpty
                            ? tokens.success
                            : tokens.danger,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'ERP Net: ${formatPhp(latestRun.erpNetSales)} | BIR Net: ${formatPhp(latestRun.birNetSales)} | CAS SJ: ${formatPhp(latestRun.casSalesTotal)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: tokens.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (showReconDetail) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _downloadReconCsv(latestRun),
                        icon: const Icon(Icons.table_view_rounded, size: 16),
                        label: const Text('Download Recon CSV'),
                      ),
                      FilledButton.tonalIcon(
                        key: const Key('recon_download_pdf_btn'),
                        onPressed: () => _downloadReconPdf(latestRun),
                        icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                        label: const Text('Download Recon PDF'),
                      ),
                    ],
                  ),
                  if (latestRun.exceptions.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Itemized 3-Way Exceptions (${latestRun.exceptions.length})',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...latestRun.exceptions.take(25).map((ex) {
                      final catColor = ex.category == 'CENTAVO_VARIANCE'
                          ? tokens.warning
                          : tokens.danger;
                      return NeumorphicSurface(
                        depth: NeumorphicDepth.subtle,
                        borderRadius: 12,
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                StatusBadge(
                                  label: ex.category,
                                  color: catColor,
                                ),
                                Text(
                                  ex.invoiceNo,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.5,
                                  ),
                                ),
                                StatusBadge(
                                  label:
                                      'Variance: ${formatPhp(ex.variancePhp)}',
                                  color: ex.variancePhp.abs() > 0
                                      ? tokens.danger
                                      : tokens.textSecondary,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              ex.detail,
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ],
              ],
            ),
    );
  }

  Widget _buildConnectorGroup(
    BuildContext context,
    EisNeumorphicTokens tokens, {
    required String heading,
    required List<(String, String, String, IconData)> specs,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          heading,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w700,
              ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth > 1050
                ? 3
                : constraints.maxWidth > 680
                    ? 2
                    : 1;
            final cardWidth = (constraints.maxWidth - (cols - 1) * 14) / cols;
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: specs.map((spec) {
                final (key, title, subtitle, icon) = spec;
                final conn =
                    _connections.where((c) => c.connector == key).firstOrNull;
                return _connectorCard(
                  context,
                  width: cardWidth,
                  title: title,
                  subtitle: subtitle,
                  icon: icon,
                  endpoint: _endpointFor(key),
                  connection: conn,
                  onTest: () => _runSampleSync(key),
                  onConfigure: () =>
                      _showConfigureConnectionDialog(key, title, conn),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }

  Widget _buildTaxAndCounterpartiesView(
    BuildContext context,
    EisNeumorphicTokens tokens,
  ) {
    return Column(
      children: [
        SectionCard(
          icon: Icons.rule_rounded,
          title: 'ERP Tax Code to BIR Classification Rules',
          subtitle:
              'Maps ERP tax codes (SAP OVAT, QNE SR, NetSuite VAT_PH:S-PH) into EOPT classifications and default ATC codes.',
          trailing: FilledButton.tonalIcon(
            onPressed: _canSyncConnectors ? _showAddTaxMappingDialog : null,
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text('Add Rule'),
          ),
          child: _taxMappings.isEmpty
              ? const Text('No tax mapping rules configured yet.')
              : Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: _taxMappings.map((m) {
                    return NeumorphicSurface(
                      depth: NeumorphicDepth.subtle,
                      borderRadius: 12,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${m.connector.toUpperCase()} : ${m.externalTaxCode}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontFamily: 'monospace',
                              fontSize: 12.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '-> ${m.birTaxClassification}${m.defaultAtcCode != null ? ' | ATC ${m.defaultAtcCode}' : ''}',
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.accentPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (m.description.isNotEmpty)
                            Text(
                              m.description,
                              style: TextStyle(
                                fontSize: 11,
                                color: tokens.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 18),
        SectionCard(
          icon: Icons.contacts_rounded,
          title: 'Counterparty Master TIN Directory',
          subtitle:
              'Enriches incoming ERP payloads missing Buyer/Vendor 9-digit TINs, BranchCds, addresses, or default ATC codes.',
          trailing: FilledButton.tonalIcon(
            onPressed: _canSyncConnectors ? _showAddCounterpartyDialog : null,
            icon: const Icon(Icons.person_add_outlined, size: 16),
            label: const Text('Add Counterparty'),
          ),
          child: _counterparties.isEmpty
              ? const Text('No counterparties registered yet.')
              : Column(
                  children: _counterparties.map((c) {
                    return NeumorphicSurface(
                      depth: NeumorphicDepth.subtle,
                      borderRadius: 12,
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                c.registeredName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                'TIN: ${c.tin ?? 'N/A'}-${c.branchCd} | Kind: ${c.kind}${c.defaultAtcCode != null ? ' | Default ATC: ${c.defaultAtcCode}' : ''}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                          StatusBadge(
                            label: c.buyerCategory,
                            color: tokens.accentSecondary,
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
      ],
    );
  }

  Widget _buildOutboundCallbacksView(
    BuildContext context,
    EisNeumorphicTokens tokens,
  ) {
    return SectionCard(
      icon: Icons.webhook_rounded,
      title: 'Signed Outbound ERP Webhook Deliveries',
      subtitle:
          'Pushes BIR ACK-200 / EisUniqueId / error receipts back to ERP systems with HMAC-SHA256 verification.',
      trailing: FilledButton.icon(
        onPressed: (_mwLoading || !_canSyncConnectors)
            ? null
            : () async {
                try {
                  final res = await widget.api.dispatchOutboundWebhooks();
                  await _loadMiddlewareData();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Outbound dispatch: delivered ${res['delivered']} of ${res['attempted']}',
                        ),
                      ),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Dispatch failed: $e')),
                    );
                  }
                }
              },
        icon: const Icon(Icons.send_and_archive_rounded, size: 18),
        label: const Text('Dispatch Pending'),
      ),
      child: _outboundWebhooks.isEmpty
          ? const Text('No outbound webhook deliveries queued yet.')
          : Column(
              children: _outboundWebhooks.take(20).map((w) {
                final color = w.status == 'DELIVERED'
                    ? tokens.success
                    : w.status == 'FAILED'
                        ? tokens.danger
                        : tokens.warning;
                return NeumorphicSurface(
                  depth: NeumorphicDepth.subtle,
                  borderRadius: 12,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${w.eventType} -> ${w.targetUrl}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5,
                            ),
                          ),
                          Text(
                            'Attempts: ${w.attemptCount} | HTTP: ${w.lastHttpStatus ?? '-'} ${w.lastError != null ? '| ${w.lastError}' : ''}',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      StatusBadge(label: w.status, color: color),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _buildWebhookKeysSection(
    BuildContext context,
    EisNeumorphicTokens tokens,
  ) {
    return SectionCard(
      icon: Icons.vpn_key_rounded,
      title: 'Webhook & Desktop Agent API Keys (X-EIS-API-Key)',
      subtitle:
          'Generate scoped API keys for cloud ERP webhooks or tools/eis_sync_agent on client Windows/macOS machines.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 210,
                child: DropdownButtonFormField<String>(
                  initialValue: _keyConnector,
                  isDense: true,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Connector Scope',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'generic_pos',
                      child: Text('Desktop / POS (All)'),
                    ),
                    DropdownMenuItem(value: 'sap_b1', child: Text('SAP Business One')),
                    DropdownMenuItem(value: 'netsuite', child: Text('Oracle NetSuite')),
                    DropdownMenuItem(value: 'dynamics365', child: Text('Dynamics 365 BC')),
                    DropdownMenuItem(value: 'zoho_books', child: Text('Zoho Books PH')),
                    DropdownMenuItem(value: 'qne', child: Text('QNE Optimum')),
                    DropdownMenuItem(value: 'xero', child: Text('Xero')),
                    DropdownMenuItem(
                      value: 'quickbooks',
                      child: Text('QuickBooks'),
                    ),
                    DropdownMenuItem(value: 'odoo', child: Text('Odoo')),
                    DropdownMenuItem(value: 'desktop', child: Text('Desktop Agent')),
                    DropdownMenuItem(value: 'csv', child: Text('CSV Batch')),
                  ],
                  onChanged: _keysBusy
                      ? null
                      : (v) {
                          if (v != null) setState(() => _keyConnector = v);
                        },
                ),
              ),
              SizedBox(
                width: 240,
                child: TextField(
                  controller: _keyLabelCtrl,
                  enabled: !_keysBusy,
                  decoration: const InputDecoration(
                    labelText: 'Device / Integration Label',
                    hintText: 'Makati POS PC 1',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              // Gene - Dec, 5, 2026: expose optional expiry days and rate limit controls on API key form
              SizedBox(
                width: 130,
                child: TextField(
                  controller: _keyExpiryCtrl,
                  enabled: !_keysBusy,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Expires (Days)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              SizedBox(
                width: 130,
                child: TextField(
                  controller: _keyRateCtrl,
                  enabled: !_keysBusy,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Rate / Min',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              FilledButton.icon(
                onPressed: _keysBusy ? null : _createWebhookKey,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Generate API Key'),
              ),
            ],
          ),
          if (_newlyCreatedApiKey != null) ...[
            const SizedBox(height: 14),
            NeumorphicWell(
              borderRadius: 12,
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      'Copy API key now (shown once): $_newlyCreatedApiKey',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: tokens.success,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy API Key',
                    onPressed: () => _copyEndpoint(
                      _newlyCreatedApiKey!,
                      'X-EIS-API-Key',
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ],
          if (_keyError != null) ...[
            const SizedBox(height: 10),
            Text(
              _keyError!,
              style: TextStyle(color: tokens.danger, fontSize: 12),
            ),
          ],
          const SizedBox(height: 14),
          if (_keysBusy && _webhookKeys.isEmpty)
            const LinearProgressIndicator()
          else if (_webhookKeys.isEmpty)
            Text(
              'No webhook keys generated yet.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
            )
          else
            Column(
              children: _webhookKeys.map((k) {
                final active = k['isActive'] == true;
                final keyId = k['id']?.toString() ?? '';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: NeumorphicWell(
                    borderRadius: 12,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${k['label']} (${k['connector']})',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              Text(
                                'Prefix: ${k['keyPrefix']}',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11.5,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        StatusBadge(
                          label: active ? 'ACTIVE' : 'REVOKED',
                          color: active ? tokens.success : tokens.danger,
                        ),
                        if (active) ...[
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: _keysBusy
                                ? null
                                : () => _revokeWebhookKey(keyId),
                            child: const Text('Revoke'),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  // Gene - Dec, 30, 2026: format ISO heartbeat timestamp compactly for card badges
  String _formatHeartbeatShort(String iso) {
    final trimmed = iso.trim();
    if (trimmed.length >= 16 && trimmed.contains('T')) {
      return '${trimmed.substring(5, 10)} ${trimmed.substring(11, 16)}';
    }
    return trimmed;
  }

  Widget _connectorCard(
    BuildContext context, {
    required double width,
    required String title,
    required String subtitle,
    required IconData icon,
    required String endpoint,
    ErpConnectionModel? connection,
    required VoidCallback onTest,
    required VoidCallback onConfigure,
  }) {
    final tokens = EisNeumorphicTokens.of(context);
    return SizedBox(
      width: width,
      child: NeumorphicSurface(
        depth: NeumorphicDepth.raised,
        borderRadius: 20,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                NeumorphicIconBadge(
                  icon: icon,
                  color: tokens.accentPrimary,
                  size: 40,
                  iconSize: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
              ],
            ),
            if (connection != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  StatusBadge(
                    label: '${connection.tier} | ${connection.status}',
                    color: connection.status == 'ACTIVE' ||
                            connection.status == 'CONNECTED'
                        ? tokens.success
                        : tokens.warning,
                  ),
                  StatusBadge(
                    label:
                        'OK: ${connection.syncedCount} | Fail: ${connection.failedCount}',
                    color: connection.failedCount > 0
                        ? tokens.warning
                        : tokens.accentSecondary,
                  ),
                  if (connection.requireHmac)
                    StatusBadge(
                      label: 'HMAC-256',
                      color: tokens.accentPrimary,
                      icon: Icons.verified_user_outlined,
                    ),
                  // Gene - Dec, 30, 2026: show Sync Agent Online badge with heartbeat and pending file count
                  if (connection.agentLastHeartbeatAt != null &&
                      connection.agentLastHeartbeatAt!.isNotEmpty)
                    StatusBadge(
                      label:
                          'Sync Agent Online (${_formatHeartbeatShort(connection.agentLastHeartbeatAt!)}) | ${connection.agentPendingFiles} pending',
                      color: tokens.success,
                      icon: Icons.sensors_rounded,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            NeumorphicWell(
              borderRadius: 10,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'POST $endpoint',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: tokens.accentSecondary,
                      ),
                    ),
                  ),
                  // IconButton(
                  //   tooltip: 'Copy endpoint URL',
                  //   visualDensity: VisualDensity.compact,
                  //   iconSize: 16,
                  //   onPressed: () => _copyEndpoint(endpoint, 'endpoint URL'),
                  //   icon: const Icon(Icons.copy_rounded),
                  // ),
                  // Gene - Dec, 25, 2026: keep standard 48x48dp touch target on copy endpoint IconButton
                  IconButton(
                    tooltip: 'Copy endpoint URL',
                    iconSize: 18,
                    onPressed: () => _copyEndpoint(endpoint, 'endpoint URL'),
                    icon: const Icon(Icons.copy_rounded),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              subtitle,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
            ),
            const SizedBox(height: 14),
            /*
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: (_busy || !_canSyncConnectors) ? null : onTest,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Test Live Sync'),
                ),
                OutlinedButton.icon(
                  onPressed:
                      (_busy || !_canConfigureConnections) ? null : onConfigure,
                  icon: const Icon(Icons.tune_rounded, size: 16),
                  label: const Text('Configure'),
                ),
              ],
            ),
            */
            // Gene - Dec, 30, 2026: add Pull Now trigger on ERP connection cards
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: (_busy || !_canSyncConnectors) ? null : onTest,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Test Live Sync'),
                ),
                if (connection != null)
                  Tooltip(
                    message: 'Pull pending invoices from ERP',
                    child: OutlinedButton.icon(
                      key: Key('erp_pull_btn_${connection.id}'),
                      onPressed: (_busy || !_canSyncConnectors)
                          ? null
                          : () => _pullErpConnection(connection),
                      icon: const Icon(Icons.cloud_download_outlined, size: 16),
                      label: const Text('Pull Now'),
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed:
                      (_busy || !_canConfigureConnections) ? null : onConfigure,
                  icon: const Icon(Icons.tune_rounded, size: 16),
                  label: const Text('Configure'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
