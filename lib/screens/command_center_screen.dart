// Gene - Nov, 20, 2026: Ported from eis_flutter screens.
// Gene - Nov, 20, 2026: Upgraded Command Center with Soft UI 2.0 neumorphic banner, theme-aware KPIs, recessed ledger table, and copyable payload inspector.
// Gene - Dec, 5, 2026: add middleware health strip, PURCHASE counterparty column, Debit Memo action, DLQ workbench, and 3-way reconciliation card
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ies_models.dart';
import '../models/middleware_models.dart';
import '../services/ies_api_client.dart';
import '../theme/eis_neumorphic_theme.dart';
import '../widgets/neumorphic_widgets.dart';
import '../widgets/shared_components.dart';

/*
class CommandCenterScreen extends StatelessWidget {
  ...
}
*/
class CommandCenterScreen extends StatefulWidget {
  final DashboardSummaryModel? summary;
  final List<StoredInvoiceModel> invoices;
  final IesApiClient api;
  final VoidCallback onRefresh;

  const CommandCenterScreen({
    super.key,
    required this.summary,
    required this.invoices,
    required this.api,
    required this.onRefresh,
  });

  @override
  State<CommandCenterScreen> createState() => _CommandCenterScreenState();
}

class _CommandCenterScreenState extends State<CommandCenterScreen> {
  List<DlqEntryModel> _dlqEntries = const [];
  List<ReconciliationRunModel> _reconRuns = const [];
  bool _mwBusy = false;

  // Gene - Dec, 23, 2026: gate gateway, retry queue, memos, and recon actions by workspace role
  bool get _canManageGateway =>
      !widget.api.isSupabase ||
      (widget.api.activeRole?.canManageGateway ?? false);
  bool get _canManageRetryQueue =>
      !widget.api.isSupabase ||
      (widget.api.activeRole?.canManageRetryQueue ?? false);
  bool get _canIssueCreditMemo =>
      !widget.api.isSupabase ||
      (widget.api.activeRole?.canIssueCreditMemo ?? false);
  bool get _canRunRecon =>
      !widget.api.isSupabase ||
      (widget.api.activeRole?.canExportReports ?? false);

  @override
  void initState() {
    super.initState();
    _loadMiddlewarePanels();
  }

  @override
  void didUpdateWidget(covariant CommandCenterScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.summary != widget.summary ||
        oldWidget.invoices != widget.invoices ||
        oldWidget.api != widget.api) {
      _loadMiddlewarePanels();
    }
  }

  Future<void> _loadMiddlewarePanels() async {
    try {
      final dlq = await widget.api.fetchDlqEntries();
      final runs = await widget.api.fetchReconciliations();
      if (mounted) {
        setState(() {
          _dlqEntries = dlq;
          _reconRuns = runs;
        });
      }
    } catch (_) {
      // Ignore on legacy servers without middleware endpoints.
    }
  }

  Future<void> _runReconciliation() async {
    setState(() => _mwBusy = true);
    try {
      final run = await widget.api.runReconciliation();
      await _loadMiddlewarePanels();
      widget.onRefresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '3-Way Reconciliation (${run.periodLabel}): ${run.status} | Variance ${formatPhp(run.varianceAmt)}',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Reconciliation failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _mwBusy = false);
    }
  }

  Future<void> _showDlqReprocessDialog(DlqEntryModel entry) async {
    final c = entry.canonicalPayload;
    final nameCtrl = TextEditingController(
      text: c['buyerName']?.toString() ?? '',
    );
    final tinCtrl = TextEditingController(
      text: c['buyerTin']?.toString() ?? '',
    );
    final branchCtrl = TextEditingController(
      text: c['buyerBranchCd']?.toString() ?? '0000',
    );
    final noteCtrl = TextEditingController(
      text: 'Fixed buyer details in DLQ workbench',
    );

    final submit = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Inspect & Reprocess DLQ (${entry.externalRefId ?? entry.id})',
        ),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${entry.sourceSystem} | ${entry.errorCode}: ${entry.errorMessages.join('; ')}',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: EisNeumorphicTokens.of(context).danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Counterparty Registered Name',
                    border: OutlineInputBorder(),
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
                  controller: noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Resolution Note',
                    border: OutlineInputBorder(),
                  ),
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
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.replay_rounded, size: 18),
            label: const Text('Patch & Reprocess'),
          ),
        ],
      ),
    );

    if (submit == true) {
      setState(() => _mwBusy = true);
      try {
        final patch = <String, dynamic>{
          'buyerName': nameCtrl.text.trim(),
          'buyerTin': tinCtrl.text.trim().isEmpty ? null : tinCtrl.text.trim(),
          'buyerBranchCd': branchCtrl.text.trim().isEmpty
              ? '0000'
              : branchCtrl.text.trim(),
        };
        final res = await widget.api.reprocessDlq(
          entry.id,
          patch,
          note: noteCtrl.text.trim(),
        );
        await _loadMiddlewarePanels();
        widget.onRefresh();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('DLQ item -> ${res['status']}')),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Reprocess failed: $e')),
          );
        }
      } finally {
        if (mounted) setState(() => _mwBusy = false);
      }
    }

    nameCtrl.dispose();
    tinCtrl.dispose();
    branchCtrl.dispose();
    noteCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.summary;
    final invoices = widget.invoices;
    if (s == null) {
      return const Center(child: CircularProgressIndicator());
    }

//     return ListView(
//       padding: const EdgeInsets.all(20),
//       children: [
//         // KPI Grid
//         LayoutBuilder(
//           builder: (context, constraints) {
//             final cols = constraints.maxWidth > 950
//                 ? 4
//                 : constraints.maxWidth > 600
//                     ? 2
//                     : 1;
//             final cardWidth = (constraints.maxWidth - (cols - 1) * 12) / cols;
//             return Wrap(
//               spacing: 12,
//               runSpacing: 12,
//               children: [
//                 SizedBox(
//                   width: cardWidth,
//                   child: KpiCard(
//                     label: 'EIS TRANSMITTED (ACK-200)',
//                     value: '${s.transmittedCount} / ${s.totalInvoices}',
//                     subtitle: 'Schema v2.01 JWS + AES-256',
//                     icon: Icons.verified_rounded,
//                     accentColor: const Color(0xFF0F766E),
//                   ),
//                 ),
//                 SizedBox(
//                   width: cardWidth,
//                   child: KpiCard(
//                     label: '3-DAY RETRY QUEUE',
//                     value: '${s.queuedRetryCount}',
//                     subtitle: s.rejectedCount > 0
//                         ? '${s.rejectedCount} rejected (SYN004/VAL001)'
//                         : '0 schema rejections',
//                     icon: Icons.schedule_send_rounded,
//                     accentColor: s.queuedRetryCount > 0
//                         ? const Color(0xFFB45309)
//                         : const Color(0xFF1D4ED8),
//                   ),
//                 ),
//                 SizedBox(
//                   width: cardWidth,
//                   child: KpiCard(
//                     label: 'OUTPUT VAT (12%)',
//                     value: formatPhp(s.totalOutputVatPhp),
//                     subtitle: 'Net Sales: ${formatPhp(s.totalSalesPhp)}',
//                     icon: Icons.account_balance_rounded,
//                     accentColor: const Color(0xFF1E3A8A),
//                   ),
//                 ),
//                 SizedBox(
//                   width: cardWidth,
//                   child: KpiCard(
//                     label: 'CWT / EWT (RR 6-2026)',
//                     value: formatPhp(s.totalCwtPhp),
//                     subtitle: s.auditChainValid
//                         ? 'Annex B Chain: VALID (${s.auditTotalEntries})'
//                         : 'Annex B Chain: ALERT',
//                     icon: Icons.security_rounded,
//                     accentColor: s.auditChainValid
//                         ? const Color(0xFF0F766E)
//                         : Theme.of(context).colorScheme.error,
//                   ),
//                 ),
//               ],
//             );
//           },
//         ),
//         const SizedBox(height: 16),
//
//         // 3-Tier BIR EIS Gateway & Simulator Controls
//         SectionCard(
//           title: '3-Tier BIR EIS Gateway Router & 3-Day SLA Queue Tester',
//           subtitle:
//               'Switch between Built-in Spec-Faithful Simulator, Certification Sandbox (eis-cert.bir.gov.ph), and Production (eis.bir.gov.ph)',
//           trailing: FilledButton.icon(
//             onPressed: () async {
//               final res = await api.processRetryQueue();
//               if (context.mounted) {
//                 ScaffoldMessenger.of(context).showSnackBar(
//                   SnackBar(
//                     content: Text(
//                       'Retry Queue: processed ${res['processed']}, succeeded ${res['succeeded']}',
//                     ),
//                   ),
//                 );
//               }
//               onRefresh();
//             },
//             icon: const Icon(Icons.replay_circle_filled_rounded),
//             label: const Text('Flush 3-Day Retry Queue'),
//           ),
//           child: Wrap(
//             spacing: 12,
//             runSpacing: 12,
//             crossAxisAlignment: WrapCrossAlignment.center,
//             children: [
//               SegmentedButton<String>(
//                 segments: const [
//                   ButtonSegment(
//                     value: 'MOCK_BIR_SIMULATOR',
//                     label: Text('1. Built-in BIR Simulator'),
//                     icon: Icon(Icons.science_outlined),
//                   ),
//                   ButtonSegment(
//                     value: 'BIR_CERT_SANDBOX',
//                     label: Text('2. eis-cert.bir.gov.ph'),
//                     icon: Icon(Icons.verified_user_outlined),
//                   ),
//                   ButtonSegment(
//                     value: 'BIR_PRODUCTION',
//                     label: Text('3. eis.bir.gov.ph'),
//                     icon: Icon(Icons.public_rounded),
//                   ),
//                 ],
//                 selected: {s.gatewayMode},
//                 onSelectionChanged: (sel) async {
//                   await api.updateGatewayConfig(mode: sel.first);
//                   onRefresh();
//                 },
//               ),
//               FilterChip(
//                 selected: s.simulateOutage,
//                 label: Text(
//                   s.simulateOutage
//                       ? 'BIR Outage Simulated (NET503 Active)'
//                       : 'Simulate BIR Outage (Test 3-Day Queue)',
//                 ),
//                 avatar: Icon(
//                   s.simulateOutage ? Icons.cloud_off_rounded : Icons.cloud_done_rounded,
//                   size: 18,
//                 ),
//                 onSelected: (val) async {
//                   await api.updateGatewayConfig(simulateOutage: val);
//                   onRefresh();
//                 },
//               ),
//             ],
//           ),
//         ),
//         const SizedBox(height: 16),
//
//         // Recent EIS Transmissions & Payload Inspector
//         SectionCard(
//           title: 'BIR EIS v2.01 Transmission Ledger',
//           subtitle:
//               'Every synced or native invoice is signed with RS256 JWS, encrypted with AES-256-GCM, and validated before BIR submission.',
//           child: SingleChildScrollView(
//             scrollDirection: Axis.horizontal,
//             child: DataTable(
//               headingRowHeight: 40,
//               dataRowMinHeight: 48,
//               dataRowMaxHeight: 56,
//               columns: const [
//                 DataColumn(label: Text('Source')),
//                 DataColumn(label: Text('Invoice #')),
//                 DataColumn(label: Text('24-Char EisUniqueId')),
//                 DataColumn(label: Text('Counterparty')),
//                 DataColumn(label: Text('Net Sales'), numeric: true),
//                 DataColumn(label: Text('12% VAT'), numeric: true),
//                 DataColumn(label: Text('CWT'), numeric: true),
//                 DataColumn(label: Text('BIR Status')),
//                 DataColumn(label: Text('Inspect')),
//               ],
//               rows: invoices.map((inv) {
//                 return DataRow(
//                   cells: [
//                     DataCell(Chip(
//                       label: Text(inv.sourceSystem, style: const TextStyle(fontSize: 11)),
//                       visualDensity: VisualDensity.compact,
//                     )),
//                     DataCell(Text(
//                       inv.compInvoiceId,
//                       style: const TextStyle(fontWeight: FontWeight.w600),
//                     )),
//                     DataCell(Text(
//                       inv.eisUniqueId,
//                       style: const TextStyle(
//                         fontFamily: 'monospace',
//                         fontSize: 12,
//                       ),
//                     )),
//                     DataCell(Text(inv.buyerName)),
//                     DataCell(Text(formatPhp(inv.summary.netSales))),
//                     DataCell(Text(formatPhp(inv.summary.vatAmt))),
//                     DataCell(Text(formatPhp(inv.summary.withholdingTaxAmt))),
//                     DataCell(StatusBadge(
//                       label: inv.ackCode,
//                       color: statusColor(context, inv.status),
//                     )),
//                     DataCell(
//                       IconButton(
//                         tooltip: 'Inspect BIR v2.01 JSON + JWS + AES-256',
//                         icon: const Icon(Icons.code_rounded),
//                         onPressed: () => _showPayloadDialog(context, inv),
//                       ),
//                     ),
//                   ],
//                 );
//               }).toList(),
//             ),
//           ),
//         ),
//       ],
//     );
    // Gene - Nov, 20, 2026: Added Compliance Overview Banner, theme-aware KPI accents, SectionCard icons, and recessed DataTable well.
    final tokens = EisNeumorphicTokens.of(context);
    const tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

    // Gene - Nov, 20, 2026: Use SingleChildScrollView + Column and responsive LayoutBuilder banner so narrow mobile widths never overflow and ledger rows remain mounted.
    // return ListView(
    //   padding: const EdgeInsets.all(20),
    //   children: [
    //     // Compliance Overview Banner
    //     NeumorphicSurface(
    //       depth: NeumorphicDepth.raised,
    //       borderRadius: 20,
    //       tintColor: tokens.accentPrimary,
    //       padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
    //       child: Wrap(
    //         spacing: 12,
    //         runSpacing: 10,
    //         alignment: WrapAlignment.spaceBetween,
    //         crossAxisAlignment: WrapCrossAlignment.center,
    //         children: [
    //           Row(
    //             mainAxisSize: MainAxisSize.min,
    //             children: [
    //               NeumorphicIconBadge(
    //                 icon: Icons.verified_user_rounded,
    //                 color: tokens.accentPrimary,
    //                 size: 40,
    //                 iconSize: 20,
    //               ),
    //               const SizedBox(width: 12),
    //               Column(
    //                 crossAxisAlignment: CrossAxisAlignment.start,
    //                 children: [
    //                   Text(
    //                     'BIR EIS Compliance Command Center',
    //                     style: Theme.of(context).textTheme.titleMedium?.copyWith(
    //                           color: tokens.textPrimary,
    //                           fontWeight: FontWeight.w700,
    //                         ),
    //                   ),
    //                   Text(
    //                     'Active Schema: BIR EIS v2.01 • JWS RS256 + AES-256-GCM • EOPT & CAS',
    //                     style: Theme.of(context).textTheme.bodySmall?.copyWith(
    //                           color: tokens.textSecondary,
    //                         ),
    //                   ),
    //                 ],
    //               ),
    //             ],
    //           ),
    //           Wrap(
    //             spacing: 8,
    //             runSpacing: 8,
    //             children: [
    //               StatusBadge(
    //                 label: s.gatewayMode,
    //                 color: s.simulateOutage ? tokens.warning : tokens.success,
    //               ),
    //               StatusBadge(
    //                 label: 'EIS v2.01',
    //                 color: tokens.accentSecondary,
    //                 icon: Icons.shield_outlined,
    //               ),
    //             ],
    //           ),
    //         ],
    //       ),
    //     ),
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Compliance Overview Banner
          NeumorphicSurface(
            depth: NeumorphicDepth.raised,
            borderRadius: 20,
            tintColor: tokens.accentPrimary,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final titleRow = Row(
                  children: [
                    NeumorphicIconBadge(
                      icon: Icons.verified_user_rounded,
                      color: tokens.accentPrimary,
                      size: 40,
                      iconSize: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'BIR EIS Compliance Command Center',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  color: tokens.textPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          Text(
                            'Active Schema: BIR EIS v2.01 • JWS RS256 + AES-256-GCM • EOPT & CAS',
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: tokens.textSecondary,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
                final badges = Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    StatusBadge(
                      label: s.gatewayMode,
                      color: s.simulateOutage ? tokens.warning : tokens.success,
                    ),
                    StatusBadge(
                      label: 'EIS v2.01',
                      color: tokens.accentSecondary,
                      icon: Icons.shield_outlined,
                    ),
                  ],
                );
                if (constraints.maxWidth >= 680) {
                  return Row(
                    children: [
                      Expanded(child: titleRow),
                      const SizedBox(width: 12),
                      badges,
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleRow,
                    const SizedBox(height: 10),
                    badges,
                  ],
                );
              },
            ),
          ),
        const SizedBox(height: 18),

        // KPI Grid
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth > 950
                ? 4
                : constraints.maxWidth > 600
                    ? 2
                    : 1;
            final cardWidth = (constraints.maxWidth - (cols - 1) * 14) / cols;
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                SizedBox(
                  width: cardWidth,
                  child: KpiCard(
                    label: 'EIS TRANSMITTED (ACK-200)',
                    value: '${s.transmittedCount} / ${s.totalInvoices}',
                    subtitle: 'Schema v2.01 JWS + AES-256',
                    icon: Icons.verified_rounded,
                    accentColor: tokens.success,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: KpiCard(
                    label: '3-DAY RETRY QUEUE',
                    value: '${s.queuedRetryCount}',
                    subtitle: s.rejectedCount > 0
                        ? '${s.rejectedCount} rejected (SYN004/VAL001)'
                        : '0 schema rejections',
                    icon: Icons.schedule_send_rounded,
                    accentColor: s.queuedRetryCount > 0
                        ? tokens.warning
                        : tokens.accentSecondary,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: KpiCard(
                    label: 'OUTPUT VAT (12%)',
                    value: formatPhp(s.totalOutputVatPhp),
                    subtitle: 'Net Sales: ${formatPhp(s.totalSalesPhp)}',
                    icon: Icons.account_balance_rounded,
                    accentColor: tokens.accentSecondary,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: KpiCard(
                    label: 'CWT / EWT (RR 6-2026)',
                    value: formatPhp(s.totalCwtPhp),
                    subtitle: s.auditChainValid
                        ? 'Annex B Chain: VALID (${s.auditTotalEntries})'
                        : 'Annex B Chain: ALERT',
                    icon: Icons.security_rounded,
                    accentColor: s.auditChainValid ? tokens.success : tokens.danger,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 14),

        // Gene - Dec, 5, 2026: Middleware Health Strip showing connectors, DLQ, SLA, and recon state
        NeumorphicWell(
          borderRadius: 14,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusBadge(
                label: 'Active ERPs: ${s.activeConnectionsCount}',
                color: tokens.accentPrimary,
                icon: Icons.hub_outlined,
              ),
              StatusBadge(
                label: 'Open DLQ: ${s.dlqOpenCount}',
                color: s.dlqOpenCount > 0 ? tokens.danger : tokens.success,
                icon: Icons.error_outline_rounded,
              ),
              StatusBadge(
                label: 'SLA At Risk: ${s.slaAtRiskCount}',
                color: s.slaAtRiskCount > 0 ? tokens.warning : tokens.success,
                icon: Icons.timer_outlined,
              ),
              StatusBadge(
                label: 'Open Alerts: ${s.openAlertsCount}',
                color: s.openAlertsCount > 0 ? tokens.warning : tokens.success,
                icon: Icons.notifications_none_rounded,
              ),
              StatusBadge(
                label: 'Recon: ${s.lastReconStatus}',
                color: s.lastReconStatus == 'MATCHED'
                    ? tokens.success
                    : s.lastReconStatus == 'NONE'
                        ? tokens.textSecondary
                        : tokens.warning,
                icon: Icons.compare_arrows_rounded,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // 3-Tier BIR EIS Gateway & Simulator Controls
        SectionCard(
          icon: Icons.router_rounded,
          title: '3-Tier BIR EIS Gateway Router & 3-Day SLA Queue Tester',
          subtitle:
              'Switch between Built-in Spec-Faithful Simulator, Certification Sandbox (eis-cert.bir.gov.ph), and Production (eis.bir.gov.ph)',
          trailing: FilledButton.icon(
            onPressed: _canManageRetryQueue
                ? () async {
                    try {
                      final res = await widget.api.processRetryQueue();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Retry Queue: processed ${res['processed']}, succeeded ${res['succeeded']}',
                            ),
                          ),
                        );
                      }
                      widget.onRefresh();
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Retry queue failed: $e')),
                        );
                      }
                    }
                  }
                : null,
            icon: const Icon(Icons.replay_circle_filled_rounded),
            label: const Text('Flush 3-Day Retry Queue'),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'MOCK_BIR_SIMULATOR',
                      label: Text('1. Built-in BIR Simulator'),
                      icon: Icon(Icons.science_outlined),
                    ),
                    ButtonSegment(
                      value: 'BIR_CERT_SANDBOX',
                      label: Text('2. eis-cert.bir.gov.ph'),
                      icon: Icon(Icons.verified_user_outlined),
                    ),
                    ButtonSegment(
                      value: 'BIR_PRODUCTION',
                      label: Text('3. eis.bir.gov.ph'),
                      icon: Icon(Icons.public_rounded),
                    ),
                  ],
                  selected: {s.gatewayMode},
                  onSelectionChanged: _canManageGateway
                      ? (sel) async {
                          try {
                            await widget.api.updateGatewayConfig(mode: sel.first);
                            widget.onRefresh();
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Gateway update failed: $e')),
                              );
                            }
                          }
                        }
                      : null,
                ),
              ),
              FilterChip(
                selected: s.simulateOutage,
                label: Text(
                  s.simulateOutage
                      ? 'BIR Outage Simulated (NET503 Active)'
                      : 'Simulate BIR Outage (Test 3-Day Queue)',
                ),
                avatar: Icon(
                  s.simulateOutage ? Icons.cloud_off_rounded : Icons.cloud_done_rounded,
                  size: 18,
                ),
                onSelected: _canManageGateway
                    ? (val) async {
                        try {
                          await widget.api.updateGatewayConfig(simulateOutage: val);
                          widget.onRefresh();
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Outage toggle failed: $e')),
                            );
                          }
                        }
                      }
                    : null,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Recent EIS Transmissions & Payload Inspector
        SectionCard(
          icon: Icons.receipt_long_rounded,
          title: 'BIR EIS v2.01 Transmission Ledger',
          subtitle:
              'Every synced or native invoice is signed with RS256 JWS, encrypted with AES-256-GCM, and validated before BIR submission.',
          child: NeumorphicWell(
            borderRadius: 14,
            padding: EdgeInsets.zero,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowHeight: 42,
                  dataRowMinHeight: 48,
                  dataRowMaxHeight: 56,
                  columns: const [
                    DataColumn(label: Text('Source')),
                    DataColumn(label: Text('Invoice #')),
                    DataColumn(label: Text('24-Char EisUniqueId')),
                    DataColumn(label: Text('Counterparty')),
                    DataColumn(label: Text('Net Sales'), numeric: true),
                    DataColumn(label: Text('12% VAT'), numeric: true),
                    DataColumn(label: Text('CWT'), numeric: true),
                    DataColumn(label: Text('BIR Status')),
                    DataColumn(label: Text('Inspect')),
                  ],
                  rows: invoices.map((inv) {
                    return DataRow(
                      cells: [
                        DataCell(Chip(
                          label: Text(inv.sourceSystem, style: const TextStyle(fontSize: 11)),
                          visualDensity: VisualDensity.compact,
                        )),
                        DataCell(Text(
                          inv.compInvoiceId,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        )),
                        DataCell(Text(
                          inv.eisUniqueId,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                          ),
                        )),
                        // DataCell(Text(inv.buyerName)),
                        // Gene - Dec, 5, 2026: show counterpartyName so PURCHASE bills display vendor instead of own taxpayer
                        DataCell(
                          Text(
                            inv.direction == 'PURCHASE'
                                ? '${inv.counterpartyName} (AP)'
                                : inv.counterpartyName,
                          ),
                        ),
                        DataCell(Text(formatPhp(inv.summary.netSales), style: tabular)),
                        DataCell(Text(formatPhp(inv.summary.vatAmt), style: tabular)),
                        DataCell(Text(formatPhp(inv.summary.withholdingTaxAmt), style: tabular)),
                        DataCell(StatusBadge(
                          label: inv.ackCode,
                          color: statusColor(context, inv.status),
                        )),
                        DataCell(
                          IconButton(
                            tooltip: 'Inspect BIR v2.01 JSON + JWS + AES-256',
                            icon: const Icon(Icons.code_rounded),
                            onPressed: () => _showPayloadDialog(context, inv),
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
        ),
        // Gene - Dec, 5, 2026: Dead-Letter Queue workbench and 3-Way Reconciliation summary card
        const SizedBox(height: 18),
        SectionCard(
          icon: Icons.build_circle_outlined,
          title: 'Dead-Letter Queue (DLQ) Error Workbench',
          subtitle:
              'Fix validation errors (e.g. missing 9-digit B2B TIN or ATC code) and reprocess payloads without touching the source ERP.',
          child: _dlqEntries.isEmpty
              ? const Text('No Dead-Letter Queue items recorded.')
              : Column(
                  children: _dlqEntries.take(8).map((entry) {
                    final color = entry.status == 'OPEN'
                        ? tokens.danger
                        : entry.status == 'REPROCESSED'
                            ? tokens.success
                            : tokens.textSecondary;
                    return NeumorphicSurface(
                      depth: NeumorphicDepth.subtle,
                      borderRadius: 12,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${entry.sourceSystem} | ${entry.externalRefId ?? entry.id} (${entry.errorCode})',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  entry.errorMessages.join(' '),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              StatusBadge(label: entry.status, color: color),
                              if (entry.status == 'OPEN') ...[
                                FilledButton.tonalIcon(
                                  onPressed: (_mwBusy || !_canManageRetryQueue)
                                      ? null
                                      : () => _showDlqReprocessDialog(entry),
                                  icon: const Icon(Icons.edit_note_rounded, size: 18),
                                  label: const Text('Inspect & Reprocess'),
                                ),
                                OutlinedButton(
                                  onPressed: (_mwBusy || !_canManageRetryQueue)
                                      ? null
                                      : () async {
                                          try {
                                            await widget.api.dismissDlq(entry.id);
                                            await _loadMiddlewarePanels();
                                            widget.onRefresh();
                                          } catch (e) {
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                  content: Text(
                                                    'Dismiss failed: $e',
                                                  ),
                                                ),
                                              );
                                            }
                                          }
                                        },
                                  child: const Text('Dismiss'),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 18),
        SectionCard(
          icon: Icons.fact_check_rounded,
          title: '3-Way Reconciliation (ERP vs Middleware vs BIR vs CAS)',
          subtitle:
              'Verifies invoice counts and net sales totals across source ERPs, BIR EIS ACK-200 transmissions, and CAS Sales Journals.',
          trailing: FilledButton.icon(
            onPressed: (_mwBusy || !_canRunRecon) ? null : _runReconciliation,
            icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
            label: const Text('Run Reconciliation'),
          ),
          child: _reconRuns.isEmpty
              ? const Text('Click "Run Reconciliation" to verify ledger parity.')
              : Column(
                  children: _reconRuns.take(4).map((run) {
                    final matched = run.status == 'MATCHED';
                    return NeumorphicSurface(
                      depth: NeumorphicDepth.subtle,
                      borderRadius: 12,
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(14),
                      child: Wrap(
                        spacing: 16,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Period ${run.periodLabel}  |  ERP: ${run.erpCount}  |  BIR OK: ${run.birTransmittedCount}  |  DLQ Open: ${run.dlqOpenCount}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'ERP Net: ${formatPhp(run.erpNetSales)} | BIR Net: ${formatPhp(run.birNetSales)} | CAS SJ: ${formatPhp(run.casSalesTotal)} | Variance: ${formatPhp(run.varianceAmt)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          StatusBadge(
                            label: run.status,
                            color: matched ? tokens.success : tokens.warning,
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
      ],
      ),
    );
  }

  void _showPayloadDialog(BuildContext context, StoredInvoiceModel inv) {
    final prettyPayload = const JsonEncoder.withIndent('  ').convert(inv.payload);
    final prettyAes = const JsonEncoder.withIndent('  ').convert(inv.aesEnvelope);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('BIR EIS v2.01 Cryptographic Envelope — ${inv.compInvoiceId}'),
        content: SizedBox(
          width: 720,
          height: 520,
          child: DefaultTabController(
            length: 3,
            child: Column(
              children: [
                const TabBar(
                  tabs: [
                    Tab(text: 'BIR v2.01 JSON'),
                    Tab(text: 'JWS (RS256) Token'),
                    Tab(text: 'AES-256-GCM Envelope'),
                  ],
                ),
//                 Expanded(
//                   child: TabBarView(
//                     children: [
//                       SingleChildScrollView(
//                         padding: const EdgeInsets.all(12),
//                         child: SelectableText(
//                           prettyPayload,
//                           style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
//                         ),
//                       ),
//                       SingleChildScrollView(
//                         padding: const EdgeInsets.all(12),
//                         child: SelectableText(
//                           inv.jwsToken,
//                           style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
//                         ),
//                       ),
//                       SingleChildScrollView(
//                         padding: const EdgeInsets.all(12),
//                         child: SelectableText(
//                           prettyAes,
//                           style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
//                         ),
//                       ),
//                     ],
//                   ),
//                 ),
                // Gene - Nov, 20, 2026: Recessed NeumorphicWell console boxes with Copy button per payload envelope tab.
                const SizedBox(height: 12),
                Expanded(
                  child: TabBarView(
                    children: [
                      _buildConsoleTab(ctx, prettyPayload, 'BIR v2.01 JSON'),
                      _buildConsoleTab(ctx, inv.jwsToken, 'JWS (RS256) Token'),
                      _buildConsoleTab(ctx, prettyAes, 'AES-256-GCM Envelope'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        /*
        actions: [
          if (inv.docType != '03' && inv.status == 'TRANSMITTED')
            TextButton.icon(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await api.issueCreditMemo(inv.id, 'Customer Adjustment');
                onRefresh();
              },
              icon: const Icon(Icons.undo_rounded),
              label: const Text('Issue Credit Memo (DocType 03)'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
        */
        // Gene - Dec, 5, 2026: add Debit Memo (04) button alongside Credit Memo (03)
        actions: [
          if (inv.docType != '03' &&
              inv.docType != '04' &&
              inv.status == 'TRANSMITTED' &&
              _canIssueCreditMemo) ...[
            TextButton.icon(
              onPressed: () async {
                Navigator.of(ctx).pop();
                try {
                  await widget.api.issueCreditMemo(inv.id, 'Customer Adjustment');
                  widget.onRefresh();
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(content: Text('Credit Memo failed: $e')),
                    );
                  }
                }
              },
              icon: const Icon(Icons.undo_rounded),
              label: const Text('Issue Credit Memo (DocType 03)'),
            ),
            TextButton.icon(
              onPressed: () async {
                Navigator.of(ctx).pop();
                try {
                  await widget.api.issueDebitMemo(
                    inv.id,
                    'Additional Billing / Price Adjustment',
                  );
                  widget.onRefresh();
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(content: Text('Debit Memo failed: $e')),
                    );
                  }
                }
              },
              icon: const Icon(Icons.trending_up_rounded),
              label: const Text('Issue Debit Memo (DocType 04)'),
            ),
          ],
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  // Gene - Nov, 20, 2026: Shared recessed console helper for payload inspector tabs.
  Widget _buildConsoleTab(BuildContext context, String text, String label) {
    return NeumorphicWell(
      borderRadius: 14,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: text));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Copied $label to clipboard')),
                  );
                }
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: const Text('Copy'),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              child: SelectableText(
                text,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
