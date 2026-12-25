// Gene - Dec, 25, 2026: interactive full/partial Credit & Debit Memo builder dialog with BIR CorrectionCd
import 'package:material_ui/material_ui.dart';
import '../core/bir/bir_eis_schema.dart';
import '../core/bir/centavo_math.dart';
import '../core/bir/tax_calculator_service.dart';
import '../models/ies_models.dart';
import '../theme/eis_neumorphic_theme.dart';
import 'neumorphic_widgets.dart';
import 'shared_components.dart';

class PartialMemoSubmission {
  final String reason;
  final String correctionCd;
  final List<Map<String, dynamic>>? items;

  const PartialMemoSubmission({
    required this.reason,
    required this.correctionCd,
    this.items,
  });
}

class _EditableMemoLine {
  bool selected;
  final BirEisItem source;
  final TextEditingController qtyCtrl;
  final TextEditingController priceCtrl;

  _EditableMemoLine({
    required this.selected,
    required this.source,
  })  : qtyCtrl = TextEditingController(text: source.qty.toStringAsFixed(2)),
        priceCtrl = TextEditingController(text: source.unitCost.toStringAsFixed(2));

  void dispose() {
    qtyCtrl.dispose();
    priceCtrl.dispose();
  }
}

Future<PartialMemoSubmission?> showPartialMemoDialog(
  BuildContext context, {
  required StoredInvoiceModel invoice,
  required bool isDebit,
  double? remainingCreditableNetSales,
}) {
  return showDialog<PartialMemoSubmission>(
    context: context,
    builder: (ctx) => _PartialMemoDialog(
      invoice: invoice,
      isDebit: isDebit,
      remainingCreditableNetSales: remainingCreditableNetSales,
    ),
  );
}

class _PartialMemoDialog extends StatefulWidget {
  final StoredInvoiceModel invoice;
  final bool isDebit;
  final double? remainingCreditableNetSales;

  const _PartialMemoDialog({
    required this.invoice,
    required this.isDebit,
    this.remainingCreditableNetSales,
  });

  @override
  State<_PartialMemoDialog> createState() => _PartialMemoDialogState();
}

class _PartialMemoDialogState extends State<_PartialMemoDialog> {
  late final BirEisPayloadV201 _payload;
  late final List<_EditableMemoLine> _lines;
  late final TextEditingController _reasonCtrl;
  late String _correctionCd;
  bool _partialMode = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _payload = BirEisPayloadV201.fromJson(widget.invoice.payload);
    _lines = _payload.itemList
        .map((item) => _EditableMemoLine(selected: true, source: item))
        .toList();
    _correctionCd = widget.isDebit ? '02' : '01';
    _reasonCtrl = TextEditingController(
      text: widget.isDebit
          ? 'Additional Billing / Price Adjustment'
          : 'Sales Return / Price Adjustment',
    );
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    for (final ln in _lines) {
      ln.dispose();
    }
    super.dispose();
  }

  List<RawLineItemInput> _buildSelectedItems() {
    final reason = _reasonCtrl.text.trim().isEmpty
        ? (widget.isDebit ? 'Debit Adj' : 'Credit Adj')
        : _reasonCtrl.text.trim();
    final out = <RawLineItemInput>[];
    for (final ln in _lines) {
      if (!ln.selected) continue;
      final qty = double.tryParse(ln.qtyCtrl.text.trim()) ?? 0;
      final price = double.tryParse(ln.priceCtrl.text.trim()) ?? 0;
      out.add(
        RawLineItemInput(
          itemCd: ln.source.itemCd,
          itemNm: '${ln.source.itemNm} ($reason)',
          unit: ln.source.unit,
          qty: qty,
          unitPrice: price,
          taxClassification: ln.source.taxClassification,
          regularDiscountAmt: _partialMode ? 0 : ln.source.discountAmt,
          atcCode: ln.source.atcCode,
        ),
      );
    }
    return out;
  }

  void _submit() {
    final reason = _reasonCtrl.text.trim();
    if (reason.isEmpty) {
      setState(() => _error = 'Please enter a BIR adjustment reason.');
      return;
    }

    if (!_partialMode) {
      final rem = widget.remainingCreditableNetSales;
      if (!widget.isDebit &&
          rem != null &&
          toCentavos(_payload.summary.netSales) > toCentavos(rem) + 1) {
        setState(
          () => _error =
              'Full Credit Memo (${formatPhp(_payload.summary.netSales)}) exceeds remaining balance (${formatPhp(rem)}). Switch to Partial Line Adjustment.',
        );
        return;
      }
      Navigator.of(context).pop(
        PartialMemoSubmission(
          reason: reason,
          correctionCd: _correctionCd,
          items: null,
        ),
      );
      return;
    }

    final selected = _lines.where((l) => l.selected).toList();
    if (selected.isEmpty) {
      setState(() => _error = 'Select at least one line item to adjust.');
      return;
    }
    for (final ln in selected) {
      final qty = double.tryParse(ln.qtyCtrl.text.trim());
      final price = double.tryParse(ln.priceCtrl.text.trim());
      if (qty == null || qty <= 0) {
        setState(
          () => _error = 'Quantity for "${ln.source.itemNm}" must be > 0.',
        );
        return;
      }
      if (price == null || price <= 0) {
        setState(
          () => _error = 'Unit price for "${ln.source.itemNm}" must be > 0.',
        );
        return;
      }
    }

    final built = _buildSelectedItems();
    final preview = computeBirTaxBreakdown(
      built,
      _payload.seller.type,
      buyerCategory: widget.invoice.direction == 'PURCHASE'
          ? 'REGULAR'
          : _payload.buyer.buyerCategory,
    );
    final rem = widget.remainingCreditableNetSales;
    if (!widget.isDebit &&
        rem != null &&
        toCentavos(preview.summary.netSales) > toCentavos(rem) + 1) {
      setState(
        () => _error =
            'Selected Credit Memo net (${formatPhp(preview.summary.netSales)}) exceeds remaining balance (${formatPhp(rem)}).',
      );
      return;
    }

    Navigator.of(context).pop(
      PartialMemoSubmission(
        reason: reason,
        correctionCd: _correctionCd,
        items: built
            .map(
              (i) => {
                'itemCd': i.itemCd,
                'itemNm': i.itemNm,
                'unit': i.unit,
                'qty': i.qty,
                'unitPrice': i.unitPrice,
                'taxClassification': i.taxClassification,
                'regularDiscountAmt': i.regularDiscountAmt,
                if (i.atcCode != null) 'atcCode': i.atcCode,
              },
            )
            .toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = EisNeumorphicTokens.of(context);
    final previewItems = _partialMode
        ? _buildSelectedItems()
        : _payload.itemList
            .map(
              (i) => RawLineItemInput(
                itemCd: i.itemCd,
                itemNm: i.itemNm,
                unit: i.unit,
                qty: i.qty,
                unitPrice: i.unitCost,
                taxClassification: i.taxClassification,
                regularDiscountAmt: i.discountAmt,
                atcCode: i.atcCode,
              ),
            )
            .toList();
    final preview = computeBirTaxBreakdown(
      previewItems,
      _payload.seller.type,
      buyerCategory: widget.invoice.direction == 'PURCHASE'
          ? 'REGULAR'
          : _payload.buyer.buyerCategory,
    );

    return AlertDialog(
      title: Text(
        widget.isDebit
            ? 'Issue Debit Memo (DocType 04)'
            : 'Issue Credit Memo (DocType 03)',
      ),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Ref: ${widget.invoice.compInvoiceId} | ${widget.invoice.eisUniqueId}',
                style: TextStyle(
                  fontSize: 12,
                  fontFamily: 'monospace',
                  color: t.textSecondary,
                ),
              ),
              if (!widget.isDebit &&
                  widget.remainingCreditableNetSales != null) ...[
                const SizedBox(height: 6),
                StatusBadge(
                  label:
                      'Remaining Creditable Net: ${formatPhp(widget.remainingCreditableNetSales!)}',
                  color: t.accentSecondary,
                  icon: Icons.account_balance_wallet_outlined,
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _correctionCd,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'BIR Correction Code',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: '01',
                          child: Text(
                            '01 - Sales Return / Cancellation',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: '02',
                          child: Text(
                            '02 - Discount / Price Adjustment',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: '03',
                          child: Text(
                            '03 - Quantity / Clerical Error',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: '04',
                          child: Text(
                            '04 - Other BIR Adjustment',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _correctionCd = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Adjustment Reason',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) => setState(() => _error = null),
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Partial Line-Level Adjustment',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  _partialMode
                      ? 'Pick specific items and adjust qty or unit cost.'
                      : 'Mirrors 100% of original invoice lines.',
                  style: const TextStyle(fontSize: 11.5),
                ),
                value: _partialMode,
                onChanged: (v) => setState(() {
                  _partialMode = v;
                  _error = null;
                }),
              ),
              if (_partialMode) ...[
                const SizedBox(height: 6),
                ..._lines.map((ln) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: NeumorphicWell(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            value: ln.selected,
                            title: Text(
                              '${ln.source.itemCd} - ${ln.source.itemNm}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              'Orig: ${ln.source.qty} ${ln.source.unit} @ ${formatPhp(ln.source.unitCost)} (${ln.source.taxClassification})',
                              style: const TextStyle(fontSize: 11),
                            ),
                            onChanged: (v) => setState(() {
                              ln.selected = v ?? false;
                              _error = null;
                            }),
                          ),
                          if (ln.selected)
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: ln.qtyCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                    decoration: const InputDecoration(
                                      labelText: 'Adjust Qty',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                    onChanged: (_) => setState(() => _error = null),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: ln.priceCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                    decoration: const InputDecoration(
                                      labelText: 'Unit Cost (PHP)',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                    onChanged: (_) => setState(() => _error = null),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
              const SizedBox(height: 8),
              NeumorphicWell(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    _PreviewRow('Memo Net Sales', formatPhp(preview.summary.netSales)),
                    _PreviewRow('12% VAT Impact', formatPhp(preview.summary.vatAmt)),
                    if (preview.summary.withholdingTaxAmt > 0)
                      _PreviewRow(
                        'CWT Adjustment',
                        formatPhp(preview.summary.withholdingTaxAmt),
                      ),
                    const Divider(height: 12),
                    _PreviewRow(
                      'Total Memo Amount',
                      formatPhp(preview.summary.totalAmountDue),
                      bold: true,
                    ),
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Semantics(
                  container: true,
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: t.danger,
                    ),
                  ),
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
        FilledButton.icon(
          onPressed: _submit,
          icon: Icon(
            widget.isDebit ? Icons.add_card_rounded : Icons.assignment_return_rounded,
            size: 18,
          ),
          label: Text(widget.isDebit ? 'Transmit Debit Memo' : 'Transmit Credit Memo'),
        ),
      ],
    );
  }
}

class _PreviewRow extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;

  const _PreviewRow(this.label, this.value, {this.bold = false});

  @override
  Widget build(BuildContext context) {
    final t = EisNeumorphicTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              color: bold ? t.textPrimary : t.textSecondary,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: bold ? t.accentPrimary : t.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
