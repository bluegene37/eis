// Gene - Dec, 25, 2026: interactive CSV batch pre-flight validation workbench before BIR dispatch
import 'package:material_ui/material_ui.dart';
import '../core/bir/csv_preflight_service.dart';
import '../theme/eis_neumorphic_theme.dart';
import 'shared_components.dart';

/// Shows a pre-flight validation modal for [rawCsv] and returns a clean CSV
/// containing only the selected valid rows (or null if cancelled).
Future<String?> showCsvPreflightDialog(
  BuildContext context, {
  required String rawCsv,
  Set<String> existingRefs = const {},
}) {
  final analysis = analyzeCsvBatch(rawCsv, existingRefs: existingRefs);
  return showDialog<String>(
    context: context,
    builder: (ctx) => _CsvPreflightDialog(analysis: analysis),
  );
}

class _CsvPreflightDialog extends StatefulWidget {
  final CsvPreflightResult analysis;

  const _CsvPreflightDialog({required this.analysis});

  @override
  State<_CsvPreflightDialog> createState() => _CsvPreflightDialogState();
}

class _CsvPreflightDialogState extends State<_CsvPreflightDialog> {
  late final Set<int> _selectedRows;

  @override
  void initState() {
    super.initState();
    _selectedRows = widget.analysis.rows
        .where((r) => r.isValid)
        .map((r) => r.rowNumber)
        .toSet();
  }

  @override
  Widget build(BuildContext context) {
    final t = EisNeumorphicTokens.of(context);
    final rows = widget.analysis.rows;
    final selectedValid = rows
        .where((r) => r.isValid && _selectedRows.contains(r.rowNumber))
        .toList();

    return AlertDialog(
      title: const Text('CSV Batch Pre-Flight Validation Workbench'),
      content: SizedBox(
        width: 760,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  StatusBadge(
                    label: '${rows.length} Total Rows',
                    color: t.accentSecondary,
                    icon: Icons.table_rows_outlined,
                  ),
                  StatusBadge(
                    label: '${widget.analysis.validCount} Valid',
                    color: t.success,
                    icon: Icons.check_circle_outline,
                  ),
                  if (widget.analysis.errorCount > 0)
                    StatusBadge(
                      label: '${widget.analysis.errorCount} Flagged',
                      color: t.danger,
                      icon: Icons.error_outline,
                    ),
                  StatusBadge(
                    label: '${selectedValid.length} Selected for BIR Dispatch',
                    color: t.accentPrimary,
                    icon: Icons.send_outlined,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (rows.isEmpty)
                Text(
                  'No data rows detected. Ensure the CSV has a header row followed by invoice lines.',
                  style: TextStyle(color: t.danger, fontSize: 13),
                )
              else
                ...rows.map((r) {
                  final checked = _selectedRows.contains(r.rowNumber);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: r.isValid
                          ? t.surfaceElevated
                          : t.danger.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: r.isValid ? t.borderSubtle : t.danger,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Checkbox(
                          value: checked,
                          onChanged: r.isValid
                              ? (v) => setState(() {
                                    if (v == true) {
                                      _selectedRows.add(r.rowNumber);
                                    } else {
                                      _selectedRows.remove(r.rowNumber);
                                    }
                                  })
                              : null,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    'Row ${r.rowNumber}: ${r.compInvoiceId.isEmpty ? '(No InvoiceNo)' : r.compInvoiceId}',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12.5,
                                      color: t.textPrimary,
                                    ),
                                  ),
                                  StatusBadge(
                                    label: r.isValid ? 'VALID' : 'BLOCKED',
                                    color: r.isValid ? t.success : t.danger,
                                  ),
                                  Text(
                                    '${r.direction} | Doc ${r.docType} | ${r.transClass} | ${r.taxClass}${r.atcCode != null ? ' | ATC ${r.atcCode}' : ''}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: t.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${r.buyerName} (TIN: ${r.buyerTin.isEmpty ? 'NONE' : r.buyerTin}) — ${r.itemNm} (${r.qty} x ${formatPhp(r.unitPrice)})',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: t.textPrimary,
                                ),
                              ),
                              if (r.errors.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  r.errors.join(' | '),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: t.danger,
                                  ),
                                ),
                              ],
                              if (r.warnings.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  r.warnings.join(' | '),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: t.warning,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        if (widget.analysis.validCount > 0)
          TextButton(
            onPressed: () => setState(() {
              _selectedRows
                ..clear()
                ..addAll(
                  rows.where((r) => r.isValid).map((r) => r.rowNumber),
                );
            }),
            child: const Text('Select All Valid'),
          ),
        FilledButton.icon(
          onPressed: selectedValid.isEmpty
              ? null
              : () => Navigator.of(context).pop(
                    buildCleanCsvFromRows(
                      selectedValid,
                      headerLine: widget.analysis.headerLine.isNotEmpty
                          ? widget.analysis.headerLine
                          : 'InvoiceNo,BuyerName,BuyerTIN,DocType,TransClass,ItemName,Qty,UnitPrice,TaxClass,AtcCode,BranchCd,Direction',
                    ),
                  ),
          icon: const Icon(Icons.cloud_upload_rounded, size: 18),
          label: Text('Dispatch ${selectedValid.length} Valid Row(s)'),
        ),
      ],
    );
  }
}
