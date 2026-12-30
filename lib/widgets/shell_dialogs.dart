// Gene - Dec, 25, 2026: extracted shell Command Palette & Onboarding Wizard launcher helpers
import 'package:material_ui/material_ui.dart';
import '../models/ies_models.dart';
import '../services/ies_api_client.dart';
import 'command_palette_dialog.dart';
import 'invoice_inspector_sheet.dart';
import 'onboarding_wizard_dialog.dart';

/// Opens the Cmd/Ctrl+K command palette preloaded with EIS navigation tabs,
/// quick compliance actions, and live invoice inspection shortcuts.
/*
Future<void> openShellCommandPalette(
  BuildContext context, {
  required IesApiClient api,
  required List<StoredInvoiceModel> invoices,
  required ValueChanged<int> onSelectTab,
  required VoidCallback onRefresh,
  VoidCallback? onToggleTheme,
}) {
*/
// Gene - Dec, 30, 2026: wire offline outbox sync callback and enterprise quick launchers into Command Palette
Future<void> openShellCommandPalette(
  BuildContext context, {
  required IesApiClient api,
  required List<StoredInvoiceModel> invoices,
  required ValueChanged<int> onSelectTab,
  required VoidCallback onRefresh,
  Future<void> Function()? onSyncOutbox,
  VoidCallback? onToggleTheme,
}) {
  final canManageTaxpayers =
      !api.isSupabase || (api.activeRole?.canManageTaxpayers ?? false);
  final canManageRetry =
      !api.isSupabase || (api.activeRole?.canManageRetryQueue ?? false);
  final canRunRecon =
      !api.isSupabase || (api.activeRole?.canExportReports ?? false);

  final actions = <CommandPaletteAction>[
    CommandPaletteAction(
      id: 'tab-0',
      title: 'EIS Command Center',
      subtitle: 'Dashboard KPIs, VAT telemetry, 3-day SLA radar & ledger (Ctrl/Cmd+1)',
      icon: Icons.dashboard_outlined,
      category: 'Tab',
      onExecute: () => onSelectTab(0),
    ),
    CommandPaletteAction(
      id: 'tab-1',
      title: 'Invoicing / POS Builder',
      subtitle: 'Issue EOPT Sales/Service Invoices & Credit/Debit Memos (Ctrl/Cmd+2)',
      icon: Icons.point_of_sale_outlined,
      category: 'Tab',
      onExecute: () => onSelectTab(1),
    ),
    CommandPaletteAction(
      id: 'tab-2',
      title: 'ERP Connectors & CSV Pre-Flight',
      subtitle: 'SAP B1, NetSuite, D365, Xero, QBO, Odoo, QNE & CSV (Ctrl/Cmd+3)',
      icon: Icons.hub_outlined,
      category: 'Tab',
      onExecute: () => onSelectTab(2),
    ),
    CommandPaletteAction(
      id: 'tab-3',
      title: 'CAS 6 Books & PFRS Financial Statements',
      subtitle: 'Trial Balance, Income Statement (P&L) & Balance Sheet (Ctrl/Cmd+4)',
      icon: Icons.menu_book_outlined,
      category: 'Tab',
      onExecute: () => onSelectTab(3),
    ),
    CommandPaletteAction(
      id: 'tab-4',
      title: 'Statutory Reports (.DAT, 2307, 2550Q, 1601-EQ)',
      subtitle: 'BIR RELIEF SLSP, SAWT, QAP, Form 2307, 2550Q & 1601-EQ (Ctrl/Cmd+5)',
      icon: Icons.file_download_outlined,
      category: 'Tab',
      onExecute: () => onSelectTab(4),
    ),
    CommandPaletteAction(
      id: 'tab-5',
      title: 'Vault, Readiness & Annex B Audit',
      subtitle: 'RSA-2048/AES-256 keys, BIR readiness score & hash chain (Ctrl/Cmd+6)',
      icon: Icons.verified_user_outlined,
      category: 'Tab',
      onExecute: () => onSelectTab(5),
    ),
    if (canManageTaxpayers)
      CommandPaletteAction(
        id: 'act-onboarding',
        title: 'Guided Taxpayer & BIR Onboarding Wizard',
        subtitle: 'Register TIN, branches, PTT/CAS permits, keys & sandbox smoke test',
        icon: Icons.rocket_launch_outlined,
        category: 'Action',
        onExecute: () async {
          final created = await showTaxpayerOnboardingWizard(context, api: api);
          if (created == true) onRefresh();
        },
      ),
    if (canManageRetry)
      CommandPaletteAction(
        id: 'act-retry',
        title: 'Flush 3-Day BIR SLA Retry Queue',
        subtitle: 'Re-transmit all queued offline invoices to BIR EIS gateway',
        icon: Icons.sync_rounded,
        category: 'Action',
        onExecute: () async {
          await api.processRetryQueue();
          onRefresh();
        },
      ),
    if (canRunRecon)
      CommandPaletteAction(
        id: 'act-recon',
        title: 'Run 3-Way ERP / BIR / CAS Reconciliation',
        subtitle: 'Verify zero variance across ERP, BIR EIS, and CAS 6 Books',
        icon: Icons.fact_check_outlined,
        category: 'Action',
        onExecute: () async {
          await api.runReconciliation();
          onRefresh();
        },
      ),
    if (onToggleTheme != null)
      CommandPaletteAction(
        id: 'act-theme',
        title: 'Toggle Light / Dark Theme',
        subtitle: 'Switch between Soft Porcelain Light and Obsidian Slate Dark',
        icon: Icons.brightness_6_outlined,
        category: 'Action',
        onExecute: onToggleTheme,
      ),
    // Gene - Dec, 30, 2026: include enterprise quick launchers from command_palette_dialog.dart
    ...buildEnterpriseQuickActions(
      onSelectTab: onSelectTab,
      onSyncOutbox: onSyncOutbox ??
          () async {
            await api.flushOfflineOutbox();
            onRefresh();
          },
    ),
  ];

  return showCommandPaletteDialog(
    context,
    actions: actions,
    invoices: invoices,
    onInspectInvoice: (inv) => showInvoiceInspectorDialog(
      context,
      invoice: inv,
      api: api,
      allInvoices: invoices,
    ),
  );
}
