// Gene - Dec, 25, 2026: 3-tab Invoice Inspector (BIR EOPT Receipt & QR, Transmission & CAS Books, Crypto Proof & JSON)
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../core/bir/bir_eis_schema.dart';
// Gene - Dec, 30, 2026: import PDF templates and settlement aging models for inspector downloads and CRJ/CDJ
import '../core/bir/bir_pdf_templates.dart';
import '../core/bir/eopt_document_renderer.dart';
import '../core/bir/settlement_aging_service.dart';
import '../models/ies_models.dart';
import '../models/middleware_models.dart';
import '../services/ies_api_client.dart';
import '../theme/eis_neumorphic_theme.dart';
import '../utils/file_downloader.dart';
import 'neumorphic_widgets.dart';
import 'qr_code_widget.dart';
import 'shared_components.dart';

/*
Future<void> showInvoiceInspectorDialog(
  BuildContext context, {
  required StoredInvoiceModel invoice,
  required IesApiClient api,
  List<StoredInvoiceModel> allInvoices = const [],
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _InvoiceInspectorDialog(
      invoice: invoice,
      api: api,
      allInvoices: allInvoices,
    ),
  );
}

class _InvoiceInspectorDialog extends StatefulWidget {
  final StoredInvoiceModel invoice;
  final IesApiClient api;
  final List<StoredInvoiceModel> allInvoices;

  const _InvoiceInspectorDialog({
    required this.invoice,
    required this.api,
    required this.allInvoices,
  });

  @override
  State<_InvoiceInspectorDialog> createState() =>
      _InvoiceInspectorDialogState();
}
*/
// Gene - Dec, 30, 2026: accept optional onInvoiceUpdated callback when settlements modify payment state
Future<void> showInvoiceInspectorDialog(
  BuildContext context, {
  required StoredInvoiceModel invoice,
  required IesApiClient api,
  List<StoredInvoiceModel> allInvoices = const [],
  VoidCallback? onInvoiceUpdated,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _InvoiceInspectorDialog(
      invoice: invoice,
      api: api,
      allInvoices: allInvoices,
      onInvoiceUpdated: onInvoiceUpdated,
    ),
  );
}

class _InvoiceInspectorDialog extends StatefulWidget {
  final StoredInvoiceModel invoice;
  final IesApiClient api;
  final List<StoredInvoiceModel> allInvoices;
  final VoidCallback? onInvoiceUpdated;

  const _InvoiceInspectorDialog({
    required this.invoice,
    required this.api,
    required this.allInvoices,
    this.onInvoiceUpdated,
  });

  @override
  State<_InvoiceInspectorDialog> createState() =>
      _InvoiceInspectorDialogState();
}

class _InvoiceInspectorDialogState extends State<_InvoiceInspectorDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  late final BirEisPayloadV201 _payload;
  // Gene - Dec, 30, 2026: track mutable invoice copy and recorded settlements
  late StoredInvoiceModel _invoice;
  List<CasJournalEntryModel> _linkedJournals = const [];
  List<CompliancePermitModel> _permits = const [];
  List<InvoiceSettlementRecord> _settlements = const [];
  Map<String, dynamic>? _liveStatus;
  bool _loadingDetails = true;
  bool _queryingStatus = false;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 3, vsync: this);
    // Gene - Dec, 30, 2026: hold mutable invoice state so settlements update UI immediately
    // _payload = BirEisPayloadV201.fromJson(widget.invoice.payload);
    _invoice = widget.invoice;
    _payload = BirEisPayloadV201.fromJson(_invoice.payload);
    _loadRelatedComplianceData();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  /*
  Future<void> _loadRelatedComplianceData() async {
    try {
      final cas = await widget.api.fetchCasBooks(
        taxpayerId: widget.invoice.taxpayerId,
      );
      List<CompliancePermitModel> permits = const [];
      try {
        permits = await widget.api.fetchPermits();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _linkedJournals = cas.entries
              .where((e) => e.eisUniqueId == widget.invoice.eisUniqueId)
              .toList();
          _permits = permits
              .where((p) => p.taxpayerId == widget.invoice.taxpayerId)
              .toList();
          _loadingDetails = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingDetails = false);
    }
  }
  */
  // Gene - Dec, 30, 2026: also fetch invoice settlements alongside CAS journals and permits
  Future<void> _loadRelatedComplianceData() async {
    try {
      final cas = await widget.api.fetchCasBooks(
        taxpayerId: _invoice.taxpayerId,
      );
      List<CompliancePermitModel> permits = const [];
      try {
        permits = await widget.api.fetchPermits();
      } catch (_) {}
      List<InvoiceSettlementRecord> settlements = const [];
      try {
        settlements = await widget.api.listSettlements(
          invoiceId: _invoice.id,
        );
      } catch (_) {}
      if (mounted) {
        setState(() {
          _linkedJournals = cas.entries
              .where((e) => e.eisUniqueId == _invoice.eisUniqueId)
              .toList();
          _permits = permits
              .where((p) => p.taxpayerId == _invoice.taxpayerId)
              .toList();
          _settlements = settlements;
          _loadingDetails = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingDetails = false);
    }
  }

  StoredInvoiceRecord _toStoredRecord(StoredInvoiceModel inv) {
    return StoredInvoiceRecord(
      id: inv.id,
      taxpayerId: inv.taxpayerId,
      branchCd: inv.branchCd,
      sourceSystem: inv.sourceSystem,
      direction: inv.direction,
      isPaid: inv.paymentStatus == 'PAID',
      amountPaid: inv.amountPaid,
      paymentStatus: inv.paymentStatus,
      dueDate: inv.dueDate,
      payload: BirEisPayloadV201.fromJson(inv.payload),
      jwsToken: inv.jwsToken,
      aesEnvelope: AesGcmEnvelope.fromJson(inv.aesEnvelope),
      status: inv.status,
      retryCount: inv.retryCount,
      threeDayDeadlineAt: inv.threeDayDeadlineAt,
      lastReceipt: inv.lastReceipt != null
          ? BirGatewayReceipt.fromJson(inv.lastReceipt!)
          : null,
      createdAt: inv.issueDtm,
    );
  }

  double _remainingOpenBalancePhp() {
    var adjustedDue = _invoice.summary.totalAmountDue;
    for (final m in widget.allInvoices) {
      if (m.status == 'REJECTED') continue;
      if (m.payload['RefEisUniqueId']?.toString() != _invoice.eisUniqueId) {
        continue;
      }
      if (m.docType == '03') {
        adjustedDue -= m.summary.totalAmountDue;
      } else if (m.docType == '04') {
        adjustedDue += m.summary.totalAmountDue;
      }
    }
    final open = adjustedDue - _invoice.amountPaid;
    return open > 0 ? open : 0.0;
  }

  Future<void> _downloadPdf({required bool thermal}) async {
    final record = _toStoredRecord(_invoice);
    final isOffline = _invoice.status == 'OFFLINE_OUTBOX';
    final bytes = thermal
        ? BirPdfTemplates.renderThermalPosPdf(
            record: record,
            permits: _permits,
            provisionalOffline: isOffline,
          )
        : BirPdfTemplates.renderEoptInvoicePdf(
            record: record,
            permits: _permits,
            provisionalOffline: isOffline,
          );
    final suffix = thermal ? '80mm_receipt' : 'eopt_invoice';
    final safeId =
        _invoice.compInvoiceId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final saved = await downloadBinaryFile(
      filename: '${safeId}_$suffix.pdf',
      bytes: bytes,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved != null
                ? 'Saved PDF: $saved'
                : 'Downloaded ${safeId}_$suffix.pdf',
          ),
        ),
      );
    }
  }

  Future<void> _openRecordPaymentDialog() async {
    final openBal = _remainingOpenBalancePhp();
    final saved = await showDialog<InvoiceSettlementRecord>(
      context: context,
      builder: (_) => _RecordPaymentDialog(
        invoice: _invoice,
        api: widget.api,
        initialOpenBalancePhp: openBal,
      ),
    );
    if (saved == null || !mounted) return;

    try {
      final refreshed = await widget.api.fetchInvoices(
        taxpayerId: _invoice.taxpayerId,
      );
      final updated = refreshed.where((i) => i.id == _invoice.id).firstOrNull;
      if (updated != null && mounted) {
        setState(() => _invoice = updated);
      }
    } catch (_) {
      // Keep local settlement update if remote list fails.
    }

    await _loadRelatedComplianceData();
    widget.onInvoiceUpdated?.call();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Posted ${saved.direction == 'SALES' ? 'CRJ' : 'CDJ'} settlement '
            'PHP ${saved.amountSettledPhp.toStringAsFixed(2)} (${saved.casEntryId})',
          ),
        ),
      );
    }
  }

  Future<void> _refreshBirStatus() async {
    setState(() => _queryingStatus = true);
    try {
      final res = await widget.api.queryInvoiceStatus(widget.invoice.id);
      if (mounted) {
        setState(() => _liveStatus = res);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('BIR status inquiry failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _queryingStatus = false);
    }
  }

  Future<void> _downloadHtml({required bool thermal}) async {
    final html = thermal
        ? renderThermalReceiptHtmlForModel(widget.invoice, permits: _permits)
        : renderEoptInvoiceHtmlForModel(widget.invoice, permits: _permits);
    final suffix = thermal ? '80mm_receipt' : 'eopt_invoice';
    final safeId = widget.invoice.compInvoiceId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final saved = await downloadTextFile(
      filename: '${safeId}_$suffix.html',
      content: html,
      mimeType: 'text/html',
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved != null
                ? 'Saved printable HTML to $saved'
                : 'Downloaded ${safeId}_$suffix.html',
          ),
        ),
      );
    }
  }

  Map<String, dynamic> _decodeJwsHeader(String token) {
    final parts = token.split('.');
    if (parts.isEmpty) return const {};
    try {
      final normalized = base64Url.normalize(parts.first);
      final raw = utf8.decode(base64Url.decode(normalized));
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return const {};
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = EisNeumorphicTokens.of(context);
    /*
    final inv = widget.invoice;
    */
    // Gene - Dec, 30, 2026: read from mutable _invoice so payment strip and buttons update after settlement
    final inv = _invoice;
    final canRecordSettlement = inv.paymentStatus != 'PAID' &&
        (inv.docType == '01' || inv.docType == '02') &&
        inv.status != 'REJECTED';
    final qrData = buildBirQrVerificationPayloadForModel(inv);
    final linkedMemos = widget.allInvoices
        .where(
          (i) =>
              i.payload['RefEisUniqueId']?.toString() == inv.eisUniqueId &&
              (i.docType == '03' || i.docType == '04'),
        )
        .toList();
    final jwsHeader = _decodeJwsHeader(inv.jwsToken);
    final prettyPayload = const JsonEncoder.withIndent('  ').convert(inv.payload);

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 16, 16, 0),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${inv.compInvoiceId} · ${inv.counterpartyName}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              StatusBadge(
                label: inv.ackCode,
                color: statusColor(context, inv.status),
              ),
            ],
          ),
          const SizedBox(height: 6),
          TabBar(
            controller: _tabCtrl,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: const [
              Tab(text: 'BIR Receipt & QR'),
              Tab(text: 'Transmission & CAS'),
              Tab(text: 'Crypto Proof & JSON'),
            ],
          ),
        ],
      ),
      content: SizedBox(
        width: 720,
        height: 490,
        child: TabBarView(
          controller: _tabCtrl,
          children: [
            // Tab 1: BIR EOPT Receipt & Scannable QR Preview
            SingleChildScrollView(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      // Gene - Dec, 30, 2026: add native A4 and 80mm POS PDF download buttons
                      FilledButton.icon(
                        key: const Key('inspector_download_a4_pdf'),
                        onPressed: () => _downloadPdf(thermal: false),
                        icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                        label: const Text('Download A4 PDF'),
                      ),
                      OutlinedButton.icon(
                        key: const Key('inspector_download_pos_pdf'),
                        onPressed: () => _downloadPdf(thermal: true),
                        icon: const Icon(Icons.receipt_long_rounded, size: 18),
                        label: const Text('Download 80mm POS PDF'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _downloadHtml(thermal: false),
                        icon: const Icon(Icons.print_rounded, size: 18),
                        label: const Text('Download A4 EOPT Invoice (.html)'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _downloadHtml(thermal: true),
                        icon: const Icon(Icons.receipt_rounded, size: 18),
                        label: const Text('Download 80mm POS Receipt (.html)'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Gene - Dec, 30, 2026: show payment status, due date, and foreign currency FX strip
                  NeumorphicWell(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Wrap(
                      spacing: 14,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Payment: ${inv.paymentStatus} '
                          '(Paid PHP ${inv.amountPaid.toStringAsFixed(2)} / '
                          'Due ${inv.dueDate.isEmpty ? '-' : inv.dueDate})',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: inv.paymentStatus == 'PAID'
                                ? t.success
                                : t.accentPrimary,
                          ),
                        ),
                        if (inv.curCd != 'PHP')
                          Text(
                            'FX: ${inv.curCd} @ ${inv.fxRate.toStringAsFixed(4)}'
                            '${inv.foreignTotalAmountDue != null ? ' (${inv.curCd} ${inv.foreignTotalAmountDue!.toStringAsFixed(2)})' : ''}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: t.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  NeumorphicWell(
                    padding: const EdgeInsets.all(14),
                    child: LayoutBuilder(
                      builder: (ctx, c) {
                        final narrow = c.maxWidth < 460;
                        final qrPanel = Column(
                          children: [
                            QrCodeWidget(
                              data: qrData,
                              size: 138,
                              semanticLabel:
                                  'BIR EIS Verification QR Code for ${inv.eisUniqueId}',
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'BIR EIS v2.01 QR',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: t.textSecondary,
                              ),
                            ),
                          ],
                        );
                        final detailsPanel = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _payload.seller.regNm,
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14.5,
                                color: t.accentPrimary,
                              ),
                            ),
                            Text(
                              'Seller TIN: ${_payload.seller.tin}-${_payload.seller.branchCd} (${_payload.seller.type})',
                              style: TextStyle(fontSize: 12, color: t.textSecondary),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Counterparty: ${inv.counterpartyName}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              'TIN: ${inv.counterpartyTin ?? 'N/A'} | Class: ${inv.transClass} | DocType: ${inv.docType}',
                              style: TextStyle(fontSize: 12, color: t.textSecondary),
                            ),
                            Text(
                              'EisUniqueId: ${inv.eisUniqueId}',
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11.5,
                              ),
                            ),
                            Text(
                              'BIR ACK ID: ${inv.birAckId ?? 'PENDING'}',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11.5,
                                color: statusColor(context, inv.status),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        );
                        if (narrow) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              detailsPanel,
                              const SizedBox(height: 12),
                              Center(child: qrPanel),
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: detailsPanel),
                            const SizedBox(width: 14),
                            qrPanel,
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Line Items (${_payload.itemList.length})',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  ..._payload.itemList.map(
                    (item) => Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${item.lineNo}. ${item.itemNm} (${item.qty} x ${formatPhp(item.unitCost)}) · ${item.taxClassification}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          Text(
                            formatPhp(item.netSales + item.vatAmt),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Divider(height: 16),
                  _KvRow('VATable Sales', formatPhp(inv.summary.vatableSales)),
                  _KvRow('VAT-Exempt Sales', formatPhp(inv.summary.vatExemptSales)),
                  _KvRow('Zero-Rated Sales', formatPhp(inv.summary.zeroRatedSales)),
                  _KvRow('12% VAT', formatPhp(inv.summary.vatAmt)),
                  if (inv.summary.withholdingTaxAmt > 0)
                    _KvRow(
                      'Less CWT',
                      '-${formatPhp(inv.summary.withholdingTaxAmt)}',
                    ),
                  _KvRow(
                    'Total Amount Due',
                    formatPhp(inv.summary.totalAmountDue),
                    highlight: true,
                  ),
                ],
              ),
            ),

            // Tab 2: Transmission Timeline, Linked Memos & CAS Double-Entry Books
            SingleChildScrollView(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'BIR Gateway & 3-Day SLA Status',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: t.textPrimary,
                          ),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _queryingStatus ? null : _refreshBirStatus,
                        icon: _queryingStatus
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.radar_rounded, size: 16),
                        label: const Text('Query BIR Status'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  NeumorphicWell(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _KvRow('Status', _liveStatus?['status']?.toString() ?? inv.status),
                        _KvRow('ACK Code', _liveStatus?['ackCode']?.toString() ?? inv.ackCode),
                        _KvRow('BIR ACK ID', _liveStatus?['birAckId']?.toString() ?? (inv.birAckId ?? 'Pending')),
                        _KvRow('Retries', '${inv.retryCount}'),
                        _KvRow('3-Day SLA Deadline', inv.threeDayDeadlineAt),
                        if (_liveStatus?['remainingCreditableNetSales'] != null)
                          _KvRow(
                            'Remaining Creditable Net',
                            formatPhp(
                              (_liveStatus!['remainingCreditableNetSales'] as num)
                                  .toDouble(),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (linkedMemos.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Text(
                      'Linked Credit / Debit Memos',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    ...linkedMemos.map(
                      (m) => Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: NeumorphicWell(
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${m.docType == '03' ? 'Credit Memo' : 'Debit Memo'} ${m.compInvoiceId} (Cd ${m.correctionCd ?? '-'})',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Text(
                                formatPhp(m.summary.totalAmountDue),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  // Gene - Dec, 30, 2026: display recorded CRJ/CDJ settlements for this invoice
                  Text(
                    'Settlements & Collections (${inv.direction == 'SALES' ? 'CRJ' : 'CDJ'}) (${_settlements.length})',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  if (_settlements.isEmpty)
                    Text(
                      'No payments or settlements recorded yet.',
                      style: TextStyle(fontSize: 12, color: t.textSecondary),
                    )
                  else
                    ..._settlements.map(
                      (s) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: NeumorphicWell(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${s.settlementDate} · ${s.paymentMethod}'
                                      '${s.referenceNo.isNotEmpty ? ' · Ref ${s.referenceNo}' : ''}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    formatPhp(s.amountSettledPhp),
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                      color: t.success,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'CAS Entry: ${s.casEntryId}'
                                '${s.cwt2307Amt > 0 ? ' · Form 2307 CWT: ${formatPhp(s.cwt2307Amt)}' : ''}'
                                '${s.realizedFxVariancePhp.abs() > 0.009 ? ' · FX Variance: ${formatPhp(s.realizedFxVariancePhp)}' : ''}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: t.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 14),
                  Text(
                    'Linked CAS 6-Book Journal Entries (${_linkedJournals.length})',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  if (_loadingDetails)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_linkedJournals.isEmpty)
                    Text(
                      'No CAS journal entries posted for this document.',
                      style: TextStyle(fontSize: 12, color: t.textSecondary),
                    )
                  else
                    ..._linkedJournals.map(
                      (je) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: NeumorphicWell(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '[${je.bookType}] ${je.referenceNo} (${je.entryDate})',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 4),
                              ...je.lines.map(
                                (ln) => Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${ln.accountCode} ${ln.accountName}',
                                        style: const TextStyle(fontSize: 11.5),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Text(
                                      ln.debit > 0
                                          ? 'DR ${formatPhp(ln.debit)}'
                                          : 'CR ${formatPhp(ln.credit)}',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Tab 3: Cryptographic Proof & Raw BIR EIS v2.01 JSON
            SingleChildScrollView(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NeumorphicWell(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _KvRow(
                          'JWS Header',
                          'alg=${jwsHeader['alg'] ?? 'RS256'} | typ=${jwsHeader['typ'] ?? 'BIR-EIS+jwt'} | kid=${jwsHeader['kid'] ?? '-'}',
                        ),
                        _KvRow(
                          'AES-256-GCM Digest',
                          inv.aesEnvelope['sha256Digest']?.toString() ?? '-',
                        ),
                        _KvRow(
                          'AES IV (hex)',
                          inv.aesEnvelope['ivHex']?.toString() ?? '-',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'BIR EIS JSON v2.01 Payload',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: prettyPayload));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Copied BIR JSON payload.')),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('Copy JSON'),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: inv.jwsToken));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Copied JWS token.')),
                          );
                        },
                        icon: const Icon(Icons.vpn_key_outlined, size: 16),
                        label: const Text('Copy JWS'),
                      ),
                    ],
                  ),
                  NeumorphicWell(
                    padding: const EdgeInsets.all(12),
                    child: SelectableText(
                      prettyPayload,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        // Gene - Dec, 30, 2026: expose Record Payment action on eligible unpaid invoices
        if (canRecordSettlement)
          FilledButton.icon(
            key: const Key('inspector_record_payment_btn'),
            onPressed: _openRecordPaymentDialog,
            icon: const Icon(Icons.payments_outlined, size: 18),
            label: const Text('Record Payment'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

// Gene - Dec, 30, 2026: dialog to capture CRJ/CDJ invoice settlements with optional 2307 CWT and FX rate
class _RecordPaymentDialog extends StatefulWidget {
  final StoredInvoiceModel invoice;
  final IesApiClient api;
  final double initialOpenBalancePhp;

  const _RecordPaymentDialog({
    required this.invoice,
    required this.api,
    required this.initialOpenBalancePhp,
  });

  @override
  State<_RecordPaymentDialog> createState() => _RecordPaymentDialogState();
}

class _RecordPaymentDialogState extends State<_RecordPaymentDialog> {
  late final TextEditingController _amountCtrl;
  late final TextEditingController _cwtCtrl;
  late final TextEditingController _dateCtrl;
  late final TextEditingController _refCtrl;
  late final TextEditingController _fxCtrl;
  String _paymentMethod = 'BANK_TRANSFER';
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now().toUtc().toIso8601String().substring(0, 10);
    _amountCtrl = TextEditingController(
      text: widget.initialOpenBalancePhp.toStringAsFixed(2),
    );
    _cwtCtrl = TextEditingController(text: '0');
    _dateCtrl = TextEditingController(text: today);
    _refCtrl = TextEditingController();
    _fxCtrl = TextEditingController(text: widget.invoice.fxRate.toString());
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _cwtCtrl.dispose();
    _dateCtrl.dispose();
    _refCtrl.dispose();
    _fxCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final amt = double.tryParse(_amountCtrl.text.trim());
    if (amt == null || !amt.isFinite || amt < 0) {
      setState(() => _error = 'Enter a valid non-negative settlement amount.');
      return;
    }
    final cwt = widget.invoice.direction == 'SALES'
        ? (double.tryParse(_cwtCtrl.text.trim()) ?? 0.0)
        : 0.0;
    if (!cwt.isFinite || cwt < 0) {
      setState(() => _error = 'Form 2307 CWT must be non-negative.');
      return;
    }
    if (amt == 0 && cwt == 0) {
      setState(() => _error = 'Settlement amount or CWT must be greater than 0.');
      return;
    }
    final date = _dateCtrl.text.trim();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
      setState(() => _error = 'Settlement date must follow YYYY-MM-DD.');
      return;
    }
    final fx = widget.invoice.curCd != 'PHP'
        ? (double.tryParse(_fxCtrl.text.trim()) ?? 0.0)
        : 1.0;
    if (!fx.isFinite || fx <= 0) {
      setState(() => _error = 'Settlement FX rate must be greater than 0.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await widget.api.recordInvoiceSettlement(
        invoiceId: widget.invoice.id,
        settlementDate: date,
        amountSettledPhp: amt,
        cwt2307Amt: cwt,
        settlementCurrency: widget.invoice.curCd,
        settlementFxRate: fx,
        paymentMethod: _paymentMethod,
        referenceNo: _refCtrl.text.trim(),
      );
      if (mounted) Navigator.of(context).pop(result);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = EisNeumorphicTokens.of(context);
    final isSales = widget.invoice.direction == 'SALES';
    final isForeign = widget.invoice.curCd != 'PHP';

    return AlertDialog(
      title: Text(
        isSales
            ? 'Record Customer Collection (CRJ)'
            : 'Record Supplier Disbursement (CDJ)',
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Invoice ${widget.invoice.compInvoiceId} · Open PHP ${widget.initialOpenBalancePhp.toStringAsFixed(2)}',
                style: TextStyle(fontSize: 12, color: t.textSecondary),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('settlement_amount_field'),
                controller: _amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Amount Settled (PHP)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (isSales) ...[
                const SizedBox(height: 10),
                TextField(
                  key: const Key('settlement_cwt_field'),
                  controller: _cwtCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'BIR Form 2307 CWT (PHP)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: _dateCtrl,
                decoration: const InputDecoration(
                  labelText: 'Settlement Date (YYYY-MM-DD)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _paymentMethod,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Payment Method',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'BANK_TRANSFER',
                    child: Text('Bank Transfer'),
                  ),
                  DropdownMenuItem(value: 'CASH', child: Text('Cash')),
                  DropdownMenuItem(value: 'CHECK', child: Text('Check')),
                  DropdownMenuItem(value: 'EWALLET', child: Text('E-Wallet')),
                ],
                onChanged: (v) =>
                    setState(() => _paymentMethod = v ?? 'BANK_TRANSFER'),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('settlement_ref_field'),
                controller: _refCtrl,
                decoration: const InputDecoration(
                  labelText: 'Reference No. (OR / Check / Wire)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (isForeign) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _fxCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Settlement FX Rate (${widget.invoice.curCd} -> PHP)',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: TextStyle(color: t.danger, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Posting...' : 'Post Settlement'),
        ),
      ],
    );
  }
}

class _KvRow extends StatelessWidget {
  final String label;
  final String value;
  final bool highlight;

  const _KvRow(this.label, this.value, {this.highlight = false});

  @override
  Widget build(BuildContext context) {
    final t = EisNeumorphicTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 155,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: highlight ? t.textPrimary : t.textSecondary,
                fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: 12,
                fontWeight: highlight ? FontWeight.w800 : FontWeight.w600,
                color: highlight ? t.accentPrimary : t.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
