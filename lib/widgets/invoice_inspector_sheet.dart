// Gene - Dec, 25, 2026: 3-tab Invoice Inspector (BIR EOPT Receipt & QR, Transmission & CAS Books, Crypto Proof & JSON)
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../core/bir/bir_eis_schema.dart';
import '../core/bir/eopt_document_renderer.dart';
import '../models/ies_models.dart';
import '../models/middleware_models.dart';
import '../services/ies_api_client.dart';
import '../theme/eis_neumorphic_theme.dart';
import '../utils/file_downloader.dart';
import 'neumorphic_widgets.dart';
import 'qr_code_widget.dart';
import 'shared_components.dart';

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

class _InvoiceInspectorDialogState extends State<_InvoiceInspectorDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  late final BirEisPayloadV201 _payload;
  List<CasJournalEntryModel> _linkedJournals = const [];
  List<CompliancePermitModel> _permits = const [];
  Map<String, dynamic>? _liveStatus;
  bool _loadingDetails = true;
  bool _queryingStatus = false;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 3, vsync: this);
    _payload = BirEisPayloadV201.fromJson(widget.invoice.payload);
    _loadRelatedComplianceData();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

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
    final inv = widget.invoice;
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
                      FilledButton.icon(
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
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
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
