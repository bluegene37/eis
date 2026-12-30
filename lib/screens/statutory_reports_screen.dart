// Gene - Nov, 20, 2026: Ported from eis_flutter screens.
// Gene - Nov, 20, 2026: Upgraded Statutory Reports with Soft UI 2.0 icons, recessed .DAT/Form 2307 consoles, and one-tap Copy actions.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
// Gene - Dec, 30, 2026: import annual returns service and PDF templates for 2306/1604/2550Q/1601EQ/2307 PDFs
import '../core/bir/annual_returns_fx_service.dart';
import '../core/bir/bir_forms_service.dart';
import '../core/bir/bir_pdf_templates.dart';
import '../models/ies_models.dart';
import '../services/ies_api_client.dart';
import '../theme/eis_neumorphic_theme.dart';
// Gene - Dec, 4, 2026: wire cross-platform file downloader for BIR .DAT, .CSV, and Form 2307 HTML
import '../utils/file_downloader.dart';
import '../widgets/neumorphic_widgets.dart';
import '../widgets/shared_components.dart';

class StatutoryReportsScreen extends StatefulWidget {
  final TaxpayerProfileModel? activeTaxpayer;
  final List<StoredInvoiceModel> invoices;
  final IesApiClient api;

  const StatutoryReportsScreen({
    super.key,
    required this.activeTaxpayer,
    required this.invoices,
    required this.api,
  });

  @override
  State<StatutoryReportsScreen> createState() => _StatutoryReportsScreenState();
}

class _StatutoryReportsScreenState extends State<StatutoryReportsScreen> {
  StatutoryReportModel? _activeReport;
  Map<String, dynamic>? _activeForm2307;
  // Gene - Dec, 25, 2026: hold active Form 2550Q / Form 1601-EQ returns and scroll controller for ATC table
  Form2550qReportModel? _activeForm2550q;
  Form1601eqReportModel? _activeForm1601eq;
  final _eqTableScrollCtrl = ScrollController();
  // Gene - Dec, 30, 2026: state for Form 2306 (FWT) and Annual 1604-E/1604-F Alphalists
  Form2306CertificateResult? _activeForm2306;
  Annual1604ReturnResult? _activeForm1604;
  final _f2306PeriodCtrl = TextEditingController(text: '2026Q4');
  final _f1604YearCtrl = TextEditingController(text: '2026');
  final _f1604TableScrollCtrl = ScrollController();
  String _form1604Code = '1604-E';
  bool _f2306Loading = false;
  bool _f1604Loading = false;
  String _activeTitle = '';
  // Gene - Dec, 5, 2026: make fiscal reporting period selectable instead of hardcoding Nov/Dec 2026
  // Gene - Dec, 23, 2026: default period to current YYYYMM, add period filter toggle, role gate, and error handling
  late final TextEditingController _periodCtrl;
  bool _filterByPeriod = false;
  // Gene - Dec, 25, 2026: archive statutory exports to Supabase eis-exports 10-year retention bucket by default in cloud mode
  bool _archiveToStorage = true;
  bool _loading = false;

  bool get _canExportReports =>
      !widget.api.isSupabase ||
      (widget.api.activeRole?.canExportReports ?? false);

  static String _currentPeriodYm() {
    final now = DateTime.now();
    return '${now.year}${now.month.toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    _periodCtrl = TextEditingController(text: _currentPeriodYm());
  }

  // @override
  // void didUpdateWidget(covariant StatutoryReportsScreen oldWidget) {
  //   super.didUpdateWidget(oldWidget);
  //   if (oldWidget.activeTaxpayer?.id != widget.activeTaxpayer?.id) {
  //     _activeReport = null;
  //     _activeForm2307 = null;
  //     _activeTitle = '';
  //   }
  // }
  //
  // @override
  // void dispose() {
  //   _periodCtrl.dispose();
  //   super.dispose();
  // }
  /*
  // Gene - Dec, 25, 2026: clear Form 2550Q / 1601-EQ state on taxpayer change and dispose ATC table scroll controller
  @override
  void didUpdateWidget(covariant StatutoryReportsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeTaxpayer?.id != widget.activeTaxpayer?.id) {
      _activeReport = null;
      _activeForm2307 = null;
      _activeForm2550q = null;
      _activeForm1601eq = null;
      _activeTitle = '';
    }
  }

  @override
  void dispose() {
    _periodCtrl.dispose();
    _eqTableScrollCtrl.dispose();
    super.dispose();
  }
  */
  // Gene - Dec, 30, 2026: also clear Form 2306 and 1604 state on taxpayer change and dispose their controllers
  @override
  void didUpdateWidget(covariant StatutoryReportsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeTaxpayer?.id != widget.activeTaxpayer?.id) {
      _activeReport = null;
      _activeForm2307 = null;
      _activeForm2550q = null;
      _activeForm1601eq = null;
      _activeForm2306 = null;
      _activeForm1604 = null;
      _activeTitle = '';
    }
  }

  @override
  void dispose() {
    _periodCtrl.dispose();
    _eqTableScrollCtrl.dispose();
    _f2306PeriodCtrl.dispose();
    _f1604YearCtrl.dispose();
    _f1604TableScrollCtrl.dispose();
    super.dispose();
  }

  String get _effectivePeriod {
    final clean = _periodCtrl.text.trim();
    return clean.isEmpty ? _currentPeriodYm() : clean;
  }

  Future<void> _loadReport(String type) async {
    // setState(() {
    //   _loading = true;
    //   _activeForm2307 = null;
    // });
    // Gene - Dec, 25, 2026: clear active VAT/EWT forms when generating .DAT reports
    setState(() {
      _loading = true;
      _activeForm2307 = null;
      _activeForm2550q = null;
      _activeForm1601eq = null;
    });
    try {
      final tpId = widget.activeTaxpayer?.id;
      final period = _effectivePeriod;
      late final StatutoryReportModel rep;
      /*
      switch (type) {
        case 'SLSP_SALES':
          _activeTitle = 'BIR RELIEF — Summary List of Sales (SLSP .DAT / .CSV)';
          rep = await widget.api.fetchSlsp(taxpayerId: tpId, kind: 'SALES');
        case 'SLSP_PURCHASES':
          _activeTitle = 'BIR RELIEF — Summary List of Purchases (SLSP .DAT / .CSV)';
          rep = await widget.api.fetchSlsp(taxpayerId: tpId, kind: 'PURCHASES');
        case 'SAWT':
          _activeTitle = 'BIR SAWT — Summary Alphalist of Withholding Taxes (.DAT)';
          rep = await widget.api.fetchWithholdingDat(taxpayerId: tpId, kind: 'SAWT');
        default:
          _activeTitle = 'BIR QAP — Quarterly Alphalist of Payees 1601-EQ (.DAT)';
          rep = await widget.api.fetchWithholdingDat(taxpayerId: tpId, kind: 'QAP');
      }
      */
      final shouldArchive = widget.api.isSupabase && _archiveToStorage;
      switch (type) {
        case 'SLSP_SALES':
          _activeTitle = 'BIR RELIEF - Summary List of Sales ($period .DAT / .CSV)';
          rep = await widget.api.fetchSlsp(
            taxpayerId: tpId,
            kind: 'SALES',
            period: period,
            filterByPeriod: _filterByPeriod,
            archiveToStorage: shouldArchive,
          );
        case 'SLSP_PURCHASES':
          _activeTitle = 'BIR RELIEF - Summary List of Purchases ($period .DAT / .CSV)';
          rep = await widget.api.fetchSlsp(
            taxpayerId: tpId,
            kind: 'PURCHASES',
            period: period,
            filterByPeriod: _filterByPeriod,
            archiveToStorage: shouldArchive,
          );
        case 'SAWT':
          _activeTitle = 'BIR SAWT - Summary Alphalist of Withholding ($period .DAT)';
          rep = await widget.api.fetchWithholdingDat(
            taxpayerId: tpId,
            kind: 'SAWT',
            period: period,
            filterByPeriod: _filterByPeriod,
            archiveToStorage: shouldArchive,
          );
        default:
          _activeTitle = 'BIR QAP - Quarterly Alphalist of Payees 1601-EQ ($period .DAT)';
          rep = await widget.api.fetchWithholdingDat(
            taxpayerId: tpId,
            kind: 'QAP',
            period: period,
            filterByPeriod: _filterByPeriod,
            archiveToStorage: shouldArchive,
          );
      }
      if (mounted) setState(() => _activeReport = rep);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Report generation failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _load2307(String invoiceId) async {
    // setState(() {
    //   _loading = true;
    //   _activeReport = null;
    // });
    // Gene - Dec, 25, 2026: clear active VAT/EWT forms when opening Form 2307
    setState(() {
      _loading = true;
      _activeReport = null;
      _activeForm2550q = null;
      _activeForm1601eq = null;
    });
    try {
      // final data = await widget.api.fetchForm2307(invoiceId);
      // Gene - Dec, 25, 2026: archive Form 2307 to private eis-exports bucket when enabled in Supabase mode
      final data = await widget.api.fetchForm2307(
        invoiceId,
        archiveToStorage: widget.api.isSupabase && _archiveToStorage,
      );
      if (mounted) {
        setState(() {
          _activeTitle = 'BIR Form No. 2307 - ${data['referenceInvoice']}';
          _activeForm2307 = data;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Form 2307 failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

//   @override
//   Widget build(BuildContext context) {
//     final cwtInvoices = widget.invoices
//         .where((i) => i.summary.withholdingTaxAmt > 0)
//         .toList();
//
//     return ListView(
//       padding: const EdgeInsets.all(20),
//       children: [
//         SectionCard(
//           title: 'BIR Statutory .DAT / .CSV File Generators',
//           subtitle:
//               'Generate BIR RELIEF SLSP, SAWT, and QAP (1601-EQ) transmittal files compliant with BIR validation modules.',
//           child: Wrap(
//             spacing: 10,
//             runSpacing: 10,
//             children: [
//               FilledButton.icon(
//                 onPressed: _loading ? null : () => _loadReport('SLSP_SALES'),
//                 icon: const Icon(Icons.description_outlined),
//                 label: const Text('SLSP Sales (.DAT)'),
//               ),
//               FilledButton.tonalIcon(
//                 onPressed: _loading ? null : () => _loadReport('SLSP_PURCHASES'),
//                 icon: const Icon(Icons.receipt_long_outlined),
//                 label: const Text('SLSP Purchases (.DAT)'),
//               ),
//               FilledButton.tonalIcon(
//                 onPressed: _loading ? null : () => _loadReport('SAWT'),
//                 icon: const Icon(Icons.table_chart_outlined),
//                 label: const Text('SAWT Alphalist (.DAT)'),
//               ),
//               FilledButton.tonalIcon(
//                 onPressed: _loading ? null : () => _loadReport('QAP'),
//                 icon: const Icon(Icons.summarize_outlined),
//                 label: const Text('QAP 1601-EQ (.DAT)'),
//               ),
//             ],
//           ),
//         ),
//         const SizedBox(height: 16),
//         SectionCard(
//           title: 'BIR Form 2307 Certificates (Creditable Tax Withheld at Source)',
//           subtitle:
//               'Invoices carrying ATC codes (${cwtInvoices.length} available)',
//           child: cwtInvoices.isEmpty
//               ? const Text('No invoices with CWT/ATC withholding recorded yet.')
//               : Wrap(
//                   spacing: 10,
//                   runSpacing: 10,
//                   children: cwtInvoices.map((inv) {
//                     return ActionChip(
//                       avatar: const Icon(Icons.picture_as_pdf_outlined, size: 18),
//                       label: Text(
//                         '${inv.compInvoiceId} (${formatPhp(inv.summary.withholdingTaxAmt)})',
//                       ),
//                       onPressed: _canExportReports ? () => _load2307(inv.id) : null,
//                     );
//                   }).toList(),
//                 ),
//         ),
//         if (_loading)
//           const Padding(
//             padding: EdgeInsets.all(24),
//             child: Center(child: CircularProgressIndicator()),
//           ),
//         if (_activeReport != null) ...[
//           const SizedBox(height: 16),
//           SectionCard(
//             title: _activeTitle,
//             subtitle:
//                 'Filename: ${_activeReport!.filename}  |  Rows: ${_activeReport!.rowCount}',
//             child: DefaultTabController(
//               length: 2,
//               child: Column(
//                 crossAxisAlignment: CrossAxisAlignment.start,
//                 children: [
//                   const TabBar(
//                     tabs: [
//                       Tab(text: 'BIR .DAT Format'),
//                       Tab(text: 'CSV Export'),
//                     ],
//                   ),
//                   SizedBox(
//                     height: 260,
//                     child: TabBarView(
//                       children: [
//                         SingleChildScrollView(
//                           padding: const EdgeInsets.all(12),
//                           child: SelectableText(
//                             _activeReport!.datContent,
//                             style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
//                           ),
//                         ),
//                         SingleChildScrollView(
//                           padding: const EdgeInsets.all(12),
//                           child: SelectableText(
//                             _activeReport!.csvContent,
//                             style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
//                           ),
//                         ),
//                       ],
//                     ),
//                   ),
//                 ],
//               ),
//             ),
//           ),
//         ],
//         if (_activeForm2307 != null) ...[
//           const SizedBox(height: 16),
//           SectionCard(
//             title: _activeTitle,
//             subtitle:
//                 'Period: ${_activeForm2307!['periodFrom']} to ${_activeForm2307!['periodTo']}',
//             child: Column(
//               crossAxisAlignment: CrossAxisAlignment.start,
//               children: [
//                 Text(
//                   'Payee: ${(_activeForm2307!['payee'] as Map)['name']} (TIN: ${(_activeForm2307!['payee'] as Map)['tin']})',
//                 ),
//                 Text(
//                   'Payor: ${(_activeForm2307!['payor'] as Map)['name']} (TIN: ${(_activeForm2307!['payor'] as Map)['tin']})',
//                 ),
//                 const SizedBox(height: 8),
//                 Text(
//                   'Total Tax Withheld: ${formatPhp((_activeForm2307!['totalTaxWithheld'] as num).toDouble())}',
//                   style: const TextStyle(fontWeight: FontWeight.w700),
//                 ),
//                 const SizedBox(height: 12),
//                 const Text('Printable HTML Template:',
//                     style: TextStyle(fontWeight: FontWeight.w600)),
//                 const SizedBox(height: 6),
//                 Container(
//                   padding: const EdgeInsets.all(10),
//                   decoration: BoxDecoration(
//                     color: Theme.of(context).colorScheme.surfaceContainerLowest,
//                     borderRadius: BorderRadius.circular(8),
//                   ),
//                   child: SelectableText(
//                     _activeForm2307!['printableHtml'].toString(),
//                     style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
//                   ),
//                 ),
//               ],
//             ),
//           ),
//         ],
//       ],
//     );
//   }
  // Gene - Dec, 25, 2026: generate BIR Form 2550Q and Form 1601-EQ returns with period and storage options
  Future<void> _loadForm2550q() async {
    setState(() {
      _loading = true;
      _activeReport = null;
      _activeForm2307 = null;
      _activeForm1601eq = null;
    });
    try {
      final period = _effectivePeriod;
      final rep = await widget.api.fetchForm2550q(
        taxpayerId: widget.activeTaxpayer?.id,
        period: period,
        filterByPeriod: _filterByPeriod,
        archiveToStorage: widget.api.isSupabase && _archiveToStorage,
      );
      if (mounted) {
        setState(() {
          _activeTitle = 'BIR Form 2550Q - Quarterly VAT Return ($period)';
          _activeForm2550q = rep;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Form 2550Q failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadForm1601eq() async {
    setState(() {
      _loading = true;
      _activeReport = null;
      _activeForm2307 = null;
      _activeForm2550q = null;
    });
    try {
      final period = _effectivePeriod;
      final rep = await widget.api.fetchForm1601eq(
        taxpayerId: widget.activeTaxpayer?.id,
        period: period,
        filterByPeriod: _filterByPeriod,
        archiveToStorage: widget.api.isSupabase && _archiveToStorage,
      );
      if (mounted) {
        setState(() {
          _activeTitle = 'BIR Form 1601-EQ - Quarterly EWT Return ($period)';
          _activeForm1601eq = rep;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Form 1601-EQ failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _buildVatSummaryRow(
    BuildContext context,
    String label,
    double amount, {
    bool bold = false,
    Color? amountColor,
  }) {
    final tokens = EisNeumorphicTokens.of(context);
    final labelStyle = TextStyle(
      fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
      color: tokens.textPrimary,
    );
    final valStyle = TextStyle(
      fontFamily: 'monospace',
      fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
      color: amountColor ?? tokens.textPrimary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 400 ||
            MediaQuery.textScalerOf(context).scale(1.0) > 1.4;
        if (compact) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: labelStyle),
                const SizedBox(height: 2),
                Text(formatPhp(amount), style: valStyle),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(child: Text(label, style: labelStyle)),
              const SizedBox(width: 12),
              Text(formatPhp(amount), style: valStyle),
            ],
          ),
        );
      },
    );
  }

  Future<void> _copyText(String content, String label) async {
    await Clipboard.setData(ClipboardData(text: content));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Copied $label to clipboard')),
      );
    }
  }

  // Gene - Dec, 4, 2026: download statutory files in browser or save locally on native desktop
  Future<void> _downloadFile(
    String filename,
    String content,
    String mimeType,
  ) async {
    try {
      final result = await downloadTextFile(
        filename: filename,
        content: content,
        mimeType: mimeType,
      );
      if (result != null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(result)),
          );
        }
        return;
      }
      await _copyText(content, filename);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download failed: $e')),
        );
      }
    }
  }

  // Gene - Dec, 30, 2026: save generated PDF locally or in browser and archive in Supabase when enabled
  Future<void> _downloadPdf(String filename, Uint8List pdfBytes) async {
    try {
      String? archivedNote;
      if (widget.api.isSupabase && _archiveToStorage) {
        try {
          final arch = await widget.api.archiveBinaryPdfToStorage(
            filename: filename,
            pdfBytes: pdfBytes,
            taxpayerId: widget.activeTaxpayer?.id,
          );
          if (arch['archived'] == true && arch['storagePath'] != null) {
            archivedNote = ' | Archived: ${arch['storagePath']}';
          }
        } catch (_) {
          // Still save local download if cloud archival fails.
        }
      }
      final saved = await downloadBinaryFile(
        filename: filename,
        bytes: pdfBytes,
      );
      if (mounted) {
        final base = saved != null ? 'Saved PDF: $saved' : 'Downloaded $filename';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$base${archivedNote ?? ''}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF download failed: $e')),
        );
      }
    }
  }

  Future<void> _loadForm2306() async {
    final tp = widget.activeTaxpayer;
    if (tp == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select an active taxpayer first.')),
      );
      return;
    }
    final period = _f2306PeriodCtrl.text.trim().isEmpty
        ? '2026Q4'
        : _f2306PeriodCtrl.text.trim();
    setState(() => _f2306Loading = true);
    try {
      final res = await widget.api.generateForm2306(
        taxpayerId: tp.id,
        period: period,
        archiveToStorage: widget.api.isSupabase && _archiveToStorage,
      );
      if (mounted) setState(() => _activeForm2306 = res);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Form 2306 generation failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _f2306Loading = false);
    }
  }

  Future<void> _loadForm1604() async {
    final tp = widget.activeTaxpayer;
    if (tp == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select an active taxpayer first.')),
      );
      return;
    }
    final year = int.tryParse(_f1604YearCtrl.text.trim()) ?? 2026;
    setState(() => _f1604Loading = true);
    try {
      final res = await widget.api.generateAnnual1604Return(
        taxpayerId: tp.id,
        formCode: _form1604Code,
        taxYear: year,
        archiveToStorage: widget.api.isSupabase && _archiveToStorage,
      );
      if (mounted) setState(() => _activeForm1604 = res);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Annual $_form1604Code failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _f1604Loading = false);
    }
  }

  Widget _buildForm2306Card(BuildContext context, EisNeumorphicTokens tokens) {
    final cert = _activeForm2306;
    final tin = widget.activeTaxpayer?.tin ?? cert?.payorTin ?? '000000000';
    return SectionCard(
      icon: Icons.verified_outlined,
      title: 'BIR Form 2306 (Certificate of Final Tax Withheld at Source)',
      subtitle:
          'Generate quarterly or monthly Final Withholding Tax (FWT) certificates from purchase ATCs (WI260, WC260, WI202, WC410).',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 190,
                child: TextField(
                  controller: _f2306PeriodCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Period (YYYYMM / YYYYQn)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              FilledButton.icon(
                key: const Key('statutory_generate_2306_btn'),
                onPressed: (_f2306Loading || !_canExportReports)
                    ? null
                    : _loadForm2306,
                icon: const Icon(Icons.assignment_turned_in_outlined, size: 18),
                label: const Text('Generate Form 2306'),
              ),
              if (_f2306Loading)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          if (cert != null) ...[
            const SizedBox(height: 14),
            NeumorphicWell(
              borderRadius: 14,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Certificate No: ${cert.certificateNo} | Period: ${cert.period}',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text('Payor: ${cert.payorName} (TIN: ${cert.payorTin})'),
                  Text('Payee: ${cert.payeeName} (TIN: ${cert.payeeTin})'),
                  const SizedBox(height: 8),
                  _buildVatSummaryRow(
                    context,
                    'Total FWT Tax Base',
                    cert.totalTaxBase,
                  ),
                  _buildVatSummaryRow(
                    context,
                    'Total Final Tax Withheld',
                    cert.totalFinalTaxWithheld,
                    bold: true,
                    amountColor: tokens.accentPrimary,
                  ),
                  if (cert.lines.isEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      'No FWT purchase lines recorded for ${cert.period}.',
                      style: TextStyle(color: tokens.textSecondary, fontSize: 12),
                    ),
                  ] else ...[
                    const SizedBox(height: 8),
                    ...cert.lines.map(
                      (ln) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 4,
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            Text(
                              '${ln.atcCode} - ${ln.description}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 12.5,
                              ),
                            ),
                            Text(
                              'Base: ${formatPhp(ln.taxBase)} (${(ln.taxRate * 100).toStringAsFixed(1)}%) -> FWT: ${formatPhp(ln.finalTaxWithheld)}',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                                color: tokens.accentPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _downloadFile(
                    'FORM2306_${tin}_${cert.period}.csv',
                    cert.csvContent,
                    'text/csv;charset=utf-8',
                  ),
                  icon: const Icon(Icons.table_view_rounded, size: 16),
                  label: const Text('Download CSV'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _downloadFile(
                    'FORM2306_${tin}_${cert.period}.html',
                    cert.htmlContent,
                    'text/html;charset=utf-8',
                  ),
                  icon: const Icon(Icons.html_rounded, size: 16),
                  label: const Text('Download HTML'),
                ),
                FilledButton.icon(
                  key: const Key('statutory_download_2306_pdf_btn'),
                  onPressed: () => _downloadPdf(
                    formatEafsFilename(
                      tin: tin,
                      formCode: '2306',
                      period: cert.period,
                    ),
                    BirPdfTemplates.renderForm2306Pdf(cert),
                  ),
                  icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                  label: const Text('Download Form 2306 PDF'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildForm1604Card(BuildContext context, EisNeumorphicTokens tokens) {
    final res = _activeForm1604;
    final tin = widget.activeTaxpayer?.tin ?? res?.taxpayerTin ?? '000000000';
    return SectionCard(
      icon: Icons.calendar_month_rounded,
      title: 'BIR Annual Information Returns (Form 1604-E & 1604-F Alphalists)',
      subtitle:
          'Compile annual Expanded (1604-E) or Final (1604-F) withholding tax alphalists in BIR .DAT, .CSV, and eAFS .PDF formats.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: '1604-E',
                      label: Text('1604-E (EWT)'),
                    ),
                    ButtonSegment(
                      value: '1604-F',
                      label: Text('1604-F (FWT)'),
                    ),
                  ],
                  selected: {_form1604Code},
                  onSelectionChanged: (sel) =>
                      setState(() => _form1604Code = sel.first),
                ),
              ),
              SizedBox(
                width: 120,
                child: TextField(
                  controller: _f1604YearCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Tax Year',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              FilledButton.icon(
                key: const Key('statutory_generate_1604_btn'),
                onPressed: (_f1604Loading || !_canExportReports)
                    ? null
                    : _loadForm1604,
                icon: const Icon(Icons.summarize_rounded, size: 18),
                label: const Text('Generate Annual Alphalist'),
              ),
              if (_f1604Loading)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          if (res != null) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                StatusBadge(
                  label: '${res.formCode} (${res.taxYear})',
                  color: tokens.accentPrimary,
                ),
                StatusBadge(
                  label: 'Payees: ${res.rows.length}',
                  color: tokens.accentSecondary,
                ),
                StatusBadge(
                  label: 'Base: ${formatPhp(res.totalIncomePayment)}',
                  color: tokens.textSecondary,
                ),
                StatusBadge(
                  label: 'Withheld: ${formatPhp(res.totalTaxWithheld)}',
                  color: tokens.success,
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (res.rows.isEmpty)
              NeumorphicWell(
                borderRadius: 14,
                padding: const EdgeInsets.all(14),
                child: Text(
                  'No ${res.formCode} payee withholding entries found for ${res.taxYear}.',
                  style: TextStyle(color: tokens.textSecondary),
                ),
              )
            else
              NeumorphicWell(
                borderRadius: 14,
                padding: EdgeInsets.zero,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Scrollbar(
                    controller: _f1604TableScrollCtrl,
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      controller: _f1604TableScrollCtrl,
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        headingRowHeight: null,
                        dataRowMaxHeight: double.infinity,
                        columns: const [
                          DataColumn(label: Text('Seq'), numeric: true),
                          DataColumn(label: Text('Payee TIN')),
                          DataColumn(label: Text('Payee Name')),
                          DataColumn(label: Text('ATC')),
                          DataColumn(label: Text('Income Payment'), numeric: true),
                          DataColumn(label: Text('Rate'), numeric: true),
                          DataColumn(label: Text('Tax Withheld'), numeric: true),
                        ],
                        rows: res.rows.map((r) {
                          return DataRow(
                            cells: [
                              DataCell(Text('${r.seq}')),
                              DataCell(Text(
                                '${r.supplierTin}-${r.supplierBranchCd}',
                                style: const TextStyle(fontFamily: 'monospace'),
                              )),
                              DataCell(Text(r.supplierName)),
                              DataCell(Text(
                                r.atcCode,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w700,
                                ),
                              )),
                              DataCell(Text(formatPhp(r.incomePayment))),
                              DataCell(
                                Text('${(r.taxRate * 100).toStringAsFixed(1)}%'),
                              ),
                              DataCell(Text(
                                formatPhp(r.taxWithheld),
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              )),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _downloadFile(
                    res.filename,
                    res.datContent,
                    'text/plain;charset=utf-8',
                  ),
                  icon: const Icon(Icons.download_rounded, size: 16),
                  label: const Text('Download Alphalist .DAT'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _downloadFile(
                    res.filename.replaceAll(
                      RegExp(r'\.dat$', caseSensitive: false),
                      '.csv',
                    ),
                    res.csvContent,
                    'text/csv;charset=utf-8',
                  ),
                  icon: const Icon(Icons.table_view_rounded, size: 16),
                  label: const Text('Download .CSV'),
                ),
                FilledButton.icon(
                  key: const Key('statutory_download_1604_pdf_btn'),
                  onPressed: () => _downloadPdf(
                    formatEafsFilename(
                      tin: tin,
                      formCode: res.formCode.replaceAll('-', ''),
                      period: '${res.taxYear}',
                    ),
                    BirPdfTemplates.renderAnnual1604Pdf(
                      res,
                      taxpayerName: widget.activeTaxpayer?.registeredName,
                    ),
                  ),
                  icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                  label: const Text('Download Annual Return .PDF'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = EisNeumorphicTokens.of(context);
    final cwtInvoices = widget.invoices
        .where((i) => i.summary.withholdingTaxAmt > 0)
        .toList();

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        SectionCard(
          icon: Icons.file_download_rounded,
          title: 'BIR Statutory .DAT / .CSV File Generators',
          subtitle:
              'Generate BIR RELIEF SLSP, SAWT, and QAP (1601-EQ) transmittal files compliant with BIR validation modules.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Gene - Dec, 5, 2026: add fiscal period field and quick presets above export buttons
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 190,
                    child: TextField(
                      controller: _periodCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Fiscal Period (YYYYMM)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  for (final preset in const ['202612', '202611', '202610', '2026Q4'])
                    Semantics(
                      button: true,
                      label: 'Set fiscal period to $preset',
                      excludeSemantics: true,
                      child: ActionChip(
                        label: Text(preset),
                        onPressed: () => setState(() => _periodCtrl.text = preset),
                      ),
                    ),
                  FilterChip(
                    selected: _filterByPeriod,
                    label: const Text('Filter by Period'),
                    onSelected: (v) => setState(() => _filterByPeriod = v),
                  ),
                  if (widget.api.isSupabase)
                    FilterChip(
                      selected: _archiveToStorage,
                      label: const Text('Archive to 10-Year Storage'),
                      onSelected: (v) => setState(() => _archiveToStorage = v),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: (_loading || !_canExportReports)
                        ? null
                        : () => _loadReport('SLSP_SALES'),
                    icon: const Icon(Icons.description_outlined),
                    label: const Text('SLSP Sales (.DAT)'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: (_loading || !_canExportReports)
                        ? null
                        : () => _loadReport('SLSP_PURCHASES'),
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: const Text('SLSP Purchases (.DAT)'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: (_loading || !_canExportReports)
                        ? null
                        : () => _loadReport('SAWT'),
                    icon: const Icon(Icons.table_chart_outlined),
                    label: const Text('SAWT Alphalist (.DAT)'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: (_loading || !_canExportReports)
                        ? null
                        : () => _loadReport('QAP'),
                    icon: const Icon(Icons.summarize_outlined),
                    label: const Text('QAP 1601-EQ (.DAT)'),
                  ),
                  // Gene - Dec, 25, 2026: add BIR Form 2550Q and Form 1601-EQ return generator buttons
                  FilledButton.tonalIcon(
                    onPressed: (_loading || !_canExportReports)
                        ? null
                        : _loadForm2550q,
                    icon: const Icon(Icons.receipt_rounded),
                    label: const Text('Form 2550Q (VAT Return)'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: (_loading || !_canExportReports)
                        ? null
                        : _loadForm1601eq,
                    icon: const Icon(Icons.account_balance_wallet_rounded),
                    label: const Text('Form 1601-EQ (EWT Return)'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        SectionCard(
          icon: Icons.workspace_premium_rounded,
          title: 'BIR Form 2307 Certificates (Creditable Tax Withheld at Source)',
          subtitle:
              'Invoices carrying ATC codes (${cwtInvoices.length} available)',
          child: cwtInvoices.isEmpty
              ? const Text('No invoices with CWT/ATC withholding recorded yet.')
              : Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: cwtInvoices.map((inv) {
                    return ActionChip(
                      avatar: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                      label: Text(
                        '${inv.compInvoiceId} (${formatPhp(inv.summary.withholdingTaxAmt)})',
                      ),
                      onPressed: _canExportReports ? () => _load2307(inv.id) : null,
                    );
                  }).toList(),
                ),
        ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (_activeReport != null) ...[
          const SizedBox(height: 18),
          SectionCard(
            icon: Icons.code_rounded,
            title: _activeTitle,
            subtitle:
                'Filename: ${_activeReport!.filename}  |  Rows: ${_activeReport!.rowCount}',
            // trailing: FilledButton.tonalIcon(
            //   onPressed: () => _copyText(
            //     _activeReport!.datContent,
            //     '${_activeReport!.filename} (.DAT)',
            //   ),
            //   icon: const Icon(Icons.copy_rounded, size: 16),
            //   label: const Text('Copy .DAT'),
            // ),
            // Gene - Dec, 4, 2026: expose direct .DAT and .CSV download buttons alongside clipboard copy
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    onPressed: () => _downloadFile(
                      _activeReport!.filename,
                      _activeReport!.datContent,
                      'text/plain;charset=utf-8',
                    ),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text('Download .DAT'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      final csvName = _activeReport!.filename.replaceAll(
                        RegExp(r'\.dat$', caseSensitive: false),
                        '.csv',
                      );
                      _downloadFile(
                        csvName == _activeReport!.filename
                            ? '$csvName.csv'
                            : csvName,
                        _activeReport!.csvContent,
                        'text/csv;charset=utf-8',
                      );
                    },
                    icon: const Icon(Icons.table_view_rounded, size: 16),
                    label: const Text('Download .CSV'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _copyText(
                      _activeReport!.datContent,
                      '${_activeReport!.filename} (.DAT)',
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copy .DAT'),
                  ),
                ],
              ),
            ),
            child: DefaultTabController(
              length: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const TabBar(
                    tabs: [
                      Tab(text: 'BIR .DAT Format'),
                      Tab(text: 'CSV Export'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 260,
                    child: TabBarView(
                      children: [
                        NeumorphicWell(
                          borderRadius: 14,
                          padding: const EdgeInsets.all(14),
                          child: SingleChildScrollView(
                            child: SelectableText(
                              _activeReport!.datContent,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                        NeumorphicWell(
                          borderRadius: 14,
                          padding: const EdgeInsets.all(14),
                          child: SingleChildScrollView(
                            child: SelectableText(
                              _activeReport!.csvContent,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (_activeForm2307 != null) ...[
          const SizedBox(height: 18),
          SectionCard(
            icon: Icons.description_rounded,
            title: _activeTitle,
            subtitle:
                'Period: ${_activeForm2307!['periodFrom']} to ${_activeForm2307!['periodTo']}',
            // trailing: FilledButton.tonalIcon(
            //   onPressed: () => _copyText(
            //     _activeForm2307!['printableHtml'].toString(),
            //     'Form 2307 HTML',
            //   ),
            //   icon: const Icon(Icons.copy_rounded, size: 16),
            //   label: const Text('Copy HTML'),
            // ),
            /*
            // Gene - Dec, 4, 2026: add Form 2307 HTML file download button
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    onPressed: () => _downloadFile(
                      'FORM2307-${_activeForm2307!['referenceInvoice'] ?? 'certificate'}.html',
                      _activeForm2307!['printableHtml'].toString(),
                      'text/html;charset=utf-8',
                    ),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text('Download HTML'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _copyText(
                      _activeForm2307!['printableHtml'].toString(),
                      'Form 2307 HTML',
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copy HTML'),
                  ),
                ],
              ),
            ),
            */
            // Gene - Dec, 30, 2026: add Download 2307 .PDF button alongside HTML download
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    onPressed: () => _downloadFile(
                      'FORM2307-${_activeForm2307!['referenceInvoice'] ?? 'certificate'}.html',
                      _activeForm2307!['printableHtml'].toString(),
                      'text/html;charset=utf-8',
                    ),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text('Download HTML'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _downloadPdf(
                      'FORM2307-${_activeForm2307!['referenceInvoice'] ?? 'certificate'}.pdf',
                      BirPdfTemplates.renderForm2307FromMap(_activeForm2307!),
                    ),
                    icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                    label: const Text('Download 2307 .PDF'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _copyText(
                      _activeForm2307!['printableHtml'].toString(),
                      'Form 2307 HTML',
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copy HTML'),
                  ),
                ],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NeumorphicWell(
                  borderRadius: 14,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Payee: ${(_activeForm2307!['payee'] as Map)['name']} (TIN: ${(_activeForm2307!['payee'] as Map)['tin']})',
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Payor: ${(_activeForm2307!['payor'] as Map)['name']} (TIN: ${(_activeForm2307!['payor'] as Map)['tin']})',
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Total Tax Withheld: ${formatPhp((_activeForm2307!['totalTaxWithheld'] as num).toDouble())}',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: tokens.accentPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Printable HTML Template:',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                NeumorphicWell(
                  borderRadius: 14,
                  padding: const EdgeInsets.all(14),
                  child: SelectableText(
                    _activeForm2307!['printableHtml'].toString(),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
        ],
        // Gene - Dec, 25, 2026: render structured BIR Form 2550Q and Form 1601-EQ cards with CSV and printable HTML downloads
        if (_activeForm2550q != null) ...[
          const SizedBox(height: 18),
          SectionCard(
            icon: Icons.receipt_rounded,
            title: _activeTitle,
            subtitle:
                '${_activeForm2550q!.taxpayerName} (TIN: ${_activeForm2550q!.taxpayerTin}) | RDO: ${_activeForm2550q!.rdoCode} | Docs: ${_activeForm2550q!.salesDocCount} Sales, ${_activeForm2550q!.purchaseDocCount} Purchases',
            /*
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    onPressed: () => _downloadFile(
                      _activeForm2550q!.filename,
                      _activeForm2550q!.csvContent,
                      'text/csv;charset=utf-8',
                    ),
                    icon: const Icon(Icons.table_view_rounded, size: 16),
                    label: const Text('Download 2550Q .CSV'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _downloadFile(
                      '${_activeForm2550q!.taxpayerTin}_2550Q_${_activeForm2550q!.period}.html',
                      _activeForm2550q!.htmlContent,
                      'text/html;charset=utf-8',
                    ),
                    icon: const Icon(Icons.print_rounded, size: 16),
                    label: const Text('Download Printable 2550Q .HTML'),
                  ),
                ],
              ),
            ),
            */
            // Gene - Dec, 30, 2026: add Download 2550Q .PDF button in Wrap row
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    onPressed: () => _downloadFile(
                      _activeForm2550q!.filename,
                      _activeForm2550q!.csvContent,
                      'text/csv;charset=utf-8',
                    ),
                    icon: const Icon(Icons.table_view_rounded, size: 16),
                    label: const Text('Download 2550Q .CSV'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _downloadFile(
                      '${_activeForm2550q!.taxpayerTin}_2550Q_${_activeForm2550q!.period}.html',
                      _activeForm2550q!.htmlContent,
                      'text/html;charset=utf-8',
                    ),
                    icon: const Icon(Icons.print_rounded, size: 16),
                    label: const Text('Download Printable 2550Q .HTML'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _downloadPdf(
                      formatEafsFilename(
                        tin: _activeForm2550q!.taxpayerTin,
                        formCode: '2550Q',
                        period: _activeForm2550q!.period,
                      ),
                      BirPdfTemplates.renderForm2550QPdf(
                        _activeForm2550q!,
                        taxpayerName: widget.activeTaxpayer?.registeredName,
                      ),
                    ),
                    icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                    label: const Text('Download 2550Q .PDF'),
                  ),
                ],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_activeForm2550q!.storagePath != null &&
                    _activeForm2550q!.storagePath!.isNotEmpty) ...[
                  StatusBadge(
                    label: 'ARCHIVED: ${_activeForm2550q!.storagePath}',
                    color: tokens.success,
                    icon: Icons.cloud_done_rounded,
                  ),
                  const SizedBox(height: 12),
                ],
                NeumorphicWell(
                  borderRadius: 14,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildVatSummaryRow(
                        context,
                        'VATable Sales (Private)',
                        _activeForm2550q!.vatableSales,
                      ),
                      _buildVatSummaryRow(
                        context,
                        'Sales to Government',
                        _activeForm2550q!.govtSales,
                      ),
                      _buildVatSummaryRow(
                        context,
                        'Zero-Rated Sales',
                        _activeForm2550q!.zeroRatedSales,
                      ),
                      _buildVatSummaryRow(
                        context,
                        'VAT-Exempt Sales',
                        _activeForm2550q!.vatExemptSales,
                      ),
                      _buildVatSummaryRow(
                        context,
                        'Total Sales / Receipts',
                        _activeForm2550q!.totalSales,
                        bold: true,
                      ),
                      _buildVatSummaryRow(
                        context,
                        'Total Output VAT (12%)',
                        _activeForm2550q!.totalOutputVat,
                        bold: true,
                        amountColor: tokens.accentPrimary,
                      ),
                      Divider(height: 16, color: tokens.borderSubtle),
                      _buildVatSummaryRow(
                        context,
                        'Domestic Purchases (Goods)',
                        _activeForm2550q!.domesticPurchasesGoods,
                      ),
                      _buildVatSummaryRow(
                        context,
                        'Domestic Purchases (Services)',
                        _activeForm2550q!.domesticPurchasesServices,
                      ),
                      _buildVatSummaryRow(
                        context,
                        'Total Allowable Input VAT',
                        _activeForm2550q!.totalInputVat,
                        bold: true,
                        amountColor: tokens.accentSecondary,
                      ),
                      Divider(height: 16, color: tokens.borderSubtle),
                      _buildVatSummaryRow(
                        context,
                        'Net VAT Payable / (Overpayment)',
                        _activeForm2550q!.netVatPayable,
                        bold: true,
                        amountColor: _activeForm2550q!.netVatPayable >= 0
                            ? tokens.accentPrimary
                            : tokens.success,
                      ),
                      _buildVatSummaryRow(
                        context,
                        'Excess Input VAT Credit Carryover',
                        _activeForm2550q!.excessInputVatCredit,
                        bold: true,
                        amountColor: tokens.success,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_activeForm1601eq != null) ...[
          const SizedBox(height: 18),
          SectionCard(
            icon: Icons.account_balance_wallet_rounded,
            title: _activeTitle,
            subtitle:
                '${_activeForm1601eq!.taxpayerName} (TIN: ${_activeForm1601eq!.taxpayerTin}) | RDO: ${_activeForm1601eq!.rdoCode} | ATC Groups: ${_activeForm1601eq!.rows.length}',
            /*
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    onPressed: () => _downloadFile(
                      _activeForm1601eq!.filename,
                      _activeForm1601eq!.csvContent,
                      'text/csv;charset=utf-8',
                    ),
                    icon: const Icon(Icons.table_view_rounded, size: 16),
                    label: const Text('Download 1601-EQ .CSV'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _downloadFile(
                      '${_activeForm1601eq!.taxpayerTin}_1601EQ_${_activeForm1601eq!.period}.html',
                      _activeForm1601eq!.htmlContent,
                      'text/html;charset=utf-8',
                    ),
                    icon: const Icon(Icons.print_rounded, size: 16),
                    label: const Text('Download Printable 1601-EQ .HTML'),
                  ),
                ],
              ),
            ),
            */
            // Gene - Dec, 30, 2026: add Download 1601-EQ .PDF button in Wrap row
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    onPressed: () => _downloadFile(
                      _activeForm1601eq!.filename,
                      _activeForm1601eq!.csvContent,
                      'text/csv;charset=utf-8',
                    ),
                    icon: const Icon(Icons.table_view_rounded, size: 16),
                    label: const Text('Download 1601-EQ .CSV'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _downloadFile(
                      '${_activeForm1601eq!.taxpayerTin}_1601EQ_${_activeForm1601eq!.period}.html',
                      _activeForm1601eq!.htmlContent,
                      'text/html;charset=utf-8',
                    ),
                    icon: const Icon(Icons.print_rounded, size: 16),
                    label: const Text('Download Printable 1601-EQ .HTML'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _downloadPdf(
                      formatEafsFilename(
                        tin: _activeForm1601eq!.taxpayerTin,
                        formCode: '1601EQ',
                        period: _activeForm1601eq!.period,
                      ),
                      BirPdfTemplates.renderForm1601EQPdf(
                        _activeForm1601eq!,
                        taxpayerName: widget.activeTaxpayer?.registeredName,
                      ),
                    ),
                    icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                    label: const Text('Download 1601-EQ .PDF'),
                  ),
                ],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_activeForm1601eq!.storagePath != null &&
                    _activeForm1601eq!.storagePath!.isNotEmpty) ...[
                  StatusBadge(
                    label: 'ARCHIVED: ${_activeForm1601eq!.storagePath}',
                    color: tokens.success,
                    icon: Icons.cloud_done_rounded,
                  ),
                  const SizedBox(height: 12),
                ],
                if (_activeForm1601eq!.rows.isEmpty)
                  NeumorphicWell(
                    borderRadius: 14,
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'No withholding purchase transactions recorded for this period.',
                      style: TextStyle(color: tokens.textSecondary),
                    ),
                  )
                else
                  NeumorphicWell(
                    borderRadius: 14,
                    padding: EdgeInsets.zero,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Scrollbar(
                        controller: _eqTableScrollCtrl,
                        thumbVisibility: true,
                        child: SingleChildScrollView(
                          controller: _eqTableScrollCtrl,
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowHeight: null,
                            dataRowMaxHeight: double.infinity,
                            columns: const [
                              DataColumn(label: Text('ATC Code')),
                              DataColumn(label: Text('Description')),
                              DataColumn(label: Text('Rate'), numeric: true),
                              DataColumn(label: Text('Tax Base'), numeric: true),
                              DataColumn(
                                label: Text('Tax Withheld'),
                                numeric: true,
                              ),
                              DataColumn(label: Text('Docs'), numeric: true),
                            ],
                            rows: _activeForm1601eq!.rows.map((r) {
                              return DataRow(
                                cells: [
                                  DataCell(Text(
                                    r.atcCode,
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontWeight: FontWeight.w700,
                                    ),
                                  )),
                                  DataCell(Text(r.description)),
                                  DataCell(Text(
                                    '${(r.rate * 100).toStringAsFixed(1)}%',
                                    style: const TextStyle(
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  )),
                                  DataCell(Text(
                                    formatPhp(r.taxBase),
                                    style: const TextStyle(
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  )),
                                  DataCell(Text(
                                    formatPhp(r.taxWithheld),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  )),
                                  DataCell(Text('${r.documentCount}')),
                                ],
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                NeumorphicWell(
                  borderRadius: 14,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildVatSummaryRow(
                        context,
                        'Total Tax Base',
                        _activeForm1601eq!.totalTaxBase,
                      ),
                      _buildVatSummaryRow(
                        context,
                        'Total Remittance Due',
                        _activeForm1601eq!.totalTaxWithheld,
                        bold: true,
                        amountColor: tokens.accentPrimary,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        // Gene - Dec, 30, 2026: place BIR Form 2306 (FWT) and Annual 1604-E/1604-F cards below active preview output
        const SizedBox(height: 18),
        _buildForm2306Card(context, tokens),
        const SizedBox(height: 18),
        _buildForm1604Card(context, tokens),
      ],
    );
  }
}
