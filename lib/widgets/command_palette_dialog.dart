// Gene - Dec, 25, 2026: Cmd/Ctrl+K quick command palette for tabs, compliance actions, and invoice lookup
import 'package:material_ui/material_ui.dart';
import '../models/ies_models.dart';
import '../theme/eis_neumorphic_theme.dart';
import 'shared_components.dart';

class CommandPaletteAction {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final String category;
  final VoidCallback onExecute;

  const CommandPaletteAction({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.category,
    required this.onExecute,
  });
}

// Gene - Dec, 30, 2026: add enterprise quick launchers for offline outbox sync, aging, statutory forms, and CAS annex audit
List<CommandPaletteAction> buildEnterpriseQuickActions({
  required ValueChanged<int> onSelectTab,
  required Future<void> Function() onSyncOutbox,
}) {
  return [
    CommandPaletteAction(
      id: 'act-sync-outbox',
      title: 'Sync Offline POS Outbox',
      subtitle: 'Drain queued offline invoices and settlements to BIR EIS',
      icon: Icons.cloud_upload_outlined,
      category: 'Action',
      onExecute: () {
        onSyncOutbox();
      },
    ),
    CommandPaletteAction(
      id: 'act-cas-aging',
      title: 'Open CAS Books & AR/AP Aging',
      subtitle: 'Jump to CAS 6 Books, AR/AP Aging, COA & Period Close',
      icon: Icons.account_balance_outlined,
      category: 'Tab',
      onExecute: () => onSelectTab(3),
    ),
    CommandPaletteAction(
      id: 'act-statutory-forms',
      title: 'Open Statutory Forms (2306, 2550Q, 1604-E/F)',
      subtitle: 'Generate BIR 2306, 2307, 2550Q, 1601-EQ, 1604-E/F and .DAT',
      icon: Icons.description_outlined,
      category: 'Tab',
      onExecute: () => onSelectTab(4),
    ),
    CommandPaletteAction(
      id: 'act-vault-annex',
      title: 'Open CAS Annex A-F & Vault Audit',
      subtitle: 'Review CAS Annex A-F readiness, keys, and hash chain',
      icon: Icons.fact_check_rounded,
      category: 'Tab',
      onExecute: () => onSelectTab(5),
    ),
  ];
}

Future<void> showCommandPaletteDialog(
  BuildContext context, {
  required List<CommandPaletteAction> actions,
  required List<StoredInvoiceModel> invoices,
  required ValueChanged<StoredInvoiceModel> onInspectInvoice,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _CommandPaletteDialog(
      actions: actions,
      invoices: invoices,
      onInspectInvoice: onInspectInvoice,
    ),
  );
}

class _CommandPaletteDialog extends StatefulWidget {
  final List<CommandPaletteAction> actions;
  final List<StoredInvoiceModel> invoices;
  final ValueChanged<StoredInvoiceModel> onInspectInvoice;

  const _CommandPaletteDialog({
    required this.actions,
    required this.invoices,
    required this.onInspectInvoice,
  });

  @override
  State<_CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<_CommandPaletteDialog> {
  final _queryCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = EisNeumorphicTokens.of(context);
    final q = _query.trim().toLowerCase();

    final matchingActions = widget.actions.where((a) {
      if (q.isEmpty) return true;
      return a.title.toLowerCase().contains(q) ||
          a.subtitle.toLowerCase().contains(q) ||
          a.category.toLowerCase().contains(q);
    }).toList();

    final matchingInvoices = widget.invoices.where((inv) {
      if (q.isEmpty) return true;
      return inv.compInvoiceId.toLowerCase().contains(q) ||
          inv.eisUniqueId.toLowerCase().contains(q) ||
          inv.counterpartyName.toLowerCase().contains(q) ||
          (inv.counterpartyTin ?? '').toLowerCase().contains(q) ||
          inv.status.toLowerCase().contains(q);
    }).take(6).toList();

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      title: TextField(
        controller: _queryCtrl,
        autofocus: true,
        decoration: InputDecoration(
          hintText: 'Jump to tab, action, invoice #, EisUniqueId, or TIN...',
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: _query.isNotEmpty
              ? IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () {
                    _queryCtrl.clear();
                    setState(() => _query = '');
                  },
                )
              : null,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        onChanged: (v) => setState(() => _query = v),
      ),
      content: SizedBox(
        width: 560,
        height: 400,
        child: ListView(
          children: [
            if (matchingActions.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  'Navigation & Quick Actions',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: t.textSecondary,
                  ),
                ),
              ),
              ...matchingActions.map((act) {
                return ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  leading: Icon(act.icon, color: t.accentPrimary, size: 20),
                  title: Text(
                    act.title,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    act.subtitle,
                    style: const TextStyle(fontSize: 11.5),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(
                    act.category,
                    style: TextStyle(
                      fontSize: 11,
                      color: t.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    act.onExecute();
                  },
                );
              }),
            ],
            if (matchingInvoices.isNotEmpty) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  'Invoices & Receipts (${matchingInvoices.length})',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: t.textSecondary,
                  ),
                ),
              ),
              ...matchingInvoices.map((inv) {
                return ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  leading: Icon(
                    Icons.receipt_long_rounded,
                    color: statusColor(context, inv.status),
                    size: 20,
                  ),
                  title: Text(
                    '${inv.compInvoiceId} · ${inv.counterpartyName}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${inv.eisUniqueId} · ${formatPhp(inv.summary.totalAmountDue)}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: StatusBadge(
                    label: inv.ackCode,
                    color: statusColor(context, inv.status),
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    widget.onInspectInvoice(inv);
                  },
                );
              }),
            ],
            if (matchingActions.isEmpty && matchingInvoices.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'No matching commands or invoices for "$_query".',
                    style: TextStyle(color: t.textSecondary),
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close (Esc)'),
        ),
      ],
    );
  }
}
