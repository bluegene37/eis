// Gene - Nov, 20, 2026: Ported from eis_flutter screens.
// Gene - Nov, 20, 2026: Upgraded CAS 6 Books with Soft UI 2.0 icons, recessed Trial Balance table, sculpted journal tiles, and color-coded DR/CR figures.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
// Gene - Dec, 30, 2026: import PDF templates, COA/period close, and AR/AP aging services
import '../core/bir/bir_pdf_templates.dart';
import '../core/bir/cas_books_service.dart';
import '../core/bir/financial_statements_service.dart';
import '../core/bir/period_close_coa_service.dart';
import '../core/bir/settlement_aging_service.dart';
import '../models/ies_models.dart';
import '../services/ies_api_client.dart';
import '../theme/eis_neumorphic_theme.dart';
import '../utils/file_downloader.dart';
import '../widgets/neumorphic_widgets.dart';
import '../widgets/shared_components.dart';

class CasBooksScreen extends StatefulWidget {
  final TaxpayerProfileModel? activeTaxpayer;
  final IesApiClient api;
  // Gene - Nov, 20, 2026: Added refreshNonce so parent invoice/sync/backend-switch refreshes CAS books automatically.
  final int refreshNonce;

  // const CasBooksScreen({
  //   super.key,
  //   required this.activeTaxpayer,
  //   required this.api,
  // });
  const CasBooksScreen({
    super.key,
    required this.activeTaxpayer,
    required this.api,
    this.refreshNonce = 0,
  });

  @override
  State<CasBooksScreen> createState() => _CasBooksScreenState();
}

class _CasBooksScreenState extends State<CasBooksScreen> {
  String _selectedBook = 'ALL';
  CasBooksDataModel? _books;
  bool _loading = false;
  // Gene - Dec, 23, 2026: discard stale CAS book responses and show load errors
  String? _loadError;
  int _loadSeq = 0;
  // Gene - Dec, 25, 2026: controller for visible horizontal scrollbar on Trial Balance table
  final _tbScrollCtrl = ScrollController();
  // Gene - Dec, 25, 2026: search, date-range filters, and PFRS statement selector state
  String _statementView = 'TB';
  final _searchCtrl = TextEditingController();
  final _fromDateCtrl = TextEditingController();
  final _toDateCtrl = TextEditingController();
  // Gene - Dec, 30, 2026: state for AR/AP Aging, Chart of Accounts, and Fiscal Period Locks
  String _agingDirection = 'SALES';
  late final TextEditingController _agingAsOfCtrl;
  AgingReportResult? _agingReport;
  bool _loadingAging = false;
  String? _agingError;
  List<ChartOfAccountItem> _coa = pfrsChartOfAccounts;
  List<FiscalPeriodLockRecord> _periodLocks = const [];
  bool _loadingCoaLocks = false;
  String? _coaLocksError;
  late final TextEditingController _closePeriodCtrl;
  bool _closingPeriod = false;

  static const _bookLabels = {
    'ALL': 'All 6 Books (GL Consolidated)',
    'SJ': 'Sales Journal (SJ)',
    'PJ': 'Purchase Journal (PJ)',
    'CRJ': 'Cash Receipts Journal (CRJ)',
    'CDJ': 'Cash Disbursements Journal (CDJ)',
    'GJ': 'General Journal (GJ)',
    'GL': 'General Ledger (GL)',
  };

  @override
  void initState() {
    super.initState();
    // Gene - Dec, 30, 2026: initialize aging as-of date and period close inputs
    final todayUtc = DateTime.now().toUtc().toIso8601String();
    _agingAsOfCtrl = TextEditingController(text: todayUtc.substring(0, 10));
    _closePeriodCtrl = TextEditingController(text: todayUtc.substring(0, 7));
    _load();
  }

  // @override
  // void dispose() {
  //   _tbScrollCtrl.dispose();
  //   super.dispose();
  // }
  // Gene - Dec, 25, 2026: dispose search and date filter controllers along with scroll controller
  // Gene - Dec, 30, 2026: dispose aging and period close text controllers
  @override
  void dispose() {
    _tbScrollCtrl.dispose();
    _searchCtrl.dispose();
    _fromDateCtrl.dispose();
    _toDateCtrl.dispose();
    _agingAsOfCtrl.dispose();
    _closePeriodCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CasBooksScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // if (oldWidget.activeTaxpayer?.id != widget.activeTaxpayer?.id) {
    //   _load();
    // }
    // Gene - Nov, 20, 2026: Reload CAS books when active taxpayer, refreshNonce, or API client changes.
    if (oldWidget.activeTaxpayer?.id != widget.activeTaxpayer?.id ||
        oldWidget.refreshNonce != widget.refreshNonce ||
        oldWidget.api != widget.api) {
      _load();
      // Gene - Dec, 30, 2026: refresh aging or COA/locks when active sub-tab depends on them
      if (_statementView == 'AGING') {
        _loadAging();
      } else if (_statementView == 'COA') {
        _loadCoaAndLocks();
      }
    }
  }

  Future<void> _load() async {
    final reqSeq = ++_loadSeq;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final data = await widget.api.fetchCasBooks(
        taxpayerId: widget.activeTaxpayer?.id,
        bookType: _selectedBook,
      );
      if (mounted && reqSeq == _loadSeq) setState(() => _books = data);
    } catch (e) {
      if (mounted && reqSeq == _loadSeq) {
        setState(() => _loadError = e.toString());
      }
    } finally {
      if (mounted && reqSeq == _loadSeq) setState(() => _loading = false);
    }
  }

  // Gene - Dec, 30, 2026: load AR/AP aging report, merged COA, fiscal period locks, and PDF/dialog handlers
  Future<void> _loadAging() async {
    final tp = widget.activeTaxpayer;
    if (tp == null) return;
    setState(() {
      _loadingAging = true;
      _agingError = null;
    });
    try {
      final asOf = _agingAsOfCtrl.text.trim();
      final report = await widget.api.fetchAgingReport(
        taxpayerId: tp.id,
        direction: _agingDirection,
        asOfDate: asOf.isEmpty ? null : asOf,
      );
      if (mounted) {
        setState(() {
          _agingReport = report;
          _loadingAging = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _agingError = e.toString().replaceFirst('Exception: ', '');
          _loadingAging = false;
        });
      }
    }
  }

  Future<void> _loadCoaAndLocks() async {
    setState(() {
      _loadingCoaLocks = true;
      _coaLocksError = null;
    });
    try {
      final coa = await widget.api.fetchChartOfAccounts();
      final locks = await widget.api.fetchFiscalPeriodLocks(
        taxpayerId: widget.activeTaxpayer?.id,
      );
      if (mounted) {
        setState(() {
          _coa = coa;
          _periodLocks = locks;
          _loadingCoaLocks = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _coaLocksError = e.toString().replaceFirst('Exception: ', '');
          _loadingCoaLocks = false;
        });
      }
    }
  }

  Future<void> _exportPdf(String filename, Uint8List bytes) async {
    try {
      final saved = await downloadBinaryFile(
        filename: filename,
        bytes: bytes,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              saved != null ? 'Saved PDF: $saved' : 'Downloaded $filename',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF export failed: $e')),
        );
      }
    }
  }

  Future<void> _openManualGjDialog() async {
    final tp = widget.activeTaxpayer;
    if (tp == null) return;
    final posted = await showDialog<CasJournalEntry>(
      context: context,
      builder: (_) => _ManualGjDialog(taxpayerId: tp.id, api: widget.api),
    );
    if (posted == null || !mounted) return;
    await _load();
    if (_statementView == 'COA') await _loadCoaAndLocks();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Posted Manual GJ ${posted.referenceNo} (${formatPhp(posted.totalDebit)})',
          ),
        ),
      );
    }
  }

  Future<void> _openAddCustomCoaDialog() async {
    final created = await showDialog<ChartOfAccountItem>(
      context: context,
      builder: (_) => _AddCustomCoaDialog(api: widget.api),
    );
    if (created == null || !mounted) return;
    await _loadCoaAndLocks();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved account ${created.code} ${created.name}'),
        ),
      );
    }
  }

  Future<void> _closePeriod() async {
    final tp = widget.activeTaxpayer;
    if (tp == null || _closingPeriod) return;
    final ym = _closePeriodCtrl.text.trim();
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(ym)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Period must follow YYYY-MM format.')),
      );
      return;
    }
    setState(() => _closingPeriod = true);
    try {
      final lock = await widget.api.closeFiscalPeriod(
        taxpayerId: tp.id,
        periodYm: ym,
      );
      await _load();
      await _loadCoaAndLocks();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Closed & locked $ym (Net income ${formatPhp(lock.netIncomeTransferred)} -> 3020)',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Period close failed: ${e.toString().replaceFirst('Exception: ', '')}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _closingPeriod = false);
    }
  }

  Future<void> _unlockPeriod(String periodYm) async {
    final tp = widget.activeTaxpayer;
    if (tp == null) return;
    try {
      await widget.api.unlockFiscalPeriod(
        taxpayerId: tp.id,
        periodYm: periodYm,
      );
      await _loadCoaAndLocks();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unlocked period $periodYm')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unlock failed: $e')),
        );
      }
    }
  }

//   @override
//   Widget build(BuildContext context) {
//     final books = _books;
//     return ListView(
//       padding: const EdgeInsets.all(20),
//       children: [
//         SectionCard(
//           title: 'BIR CAS 6 Mandatory Books of Accounts (RR No. 9-2009 & PFRS)',
//           subtitle:
//               'Every BIR EIS invoice, credit memo, or vendor bill automatically posts balanced double-entry journals.',
//           trailing: IconButton(
//             onPressed: _load,
//             icon: const Icon(Icons.refresh_rounded),
//           ),
//           child: Wrap(
//             spacing: 8,
//             runSpacing: 8,
//             children: _bookLabels.entries.map((e) {
//               return ChoiceChip(
//                 label: Text(e.value),
//                 selected: _selectedBook == e.key,
//                 onSelected: (_) {
//                   setState(() => _selectedBook = e.key);
//                   _load();
//                 },
//               );
//             }).toList(),
//           ),
//         ),
//         const SizedBox(height: 16),
//         if (_loading || books == null)
//           const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
//         else ...[
//           // PFRS Trial Balance Verification
//           SectionCard(
//             title: 'PFRS General Ledger Trial Balance',
//             subtitle:
//                 'Debits: ${formatPhp(books.totalDebits)}  |  Credits: ${formatPhp(books.totalCredits)}',
//             trailing: StatusBadge(
//               label: books.isBalanced ? 'BALANCED (DR == CR)' : 'UNBALANCED',
//               color: books.isBalanced
//                   ? const Color(0xFF0F766E)
//                   : Theme.of(context).colorScheme.error,
//               icon: books.isBalanced ? Icons.check_circle_outline : Icons.error_outline,
//             ),
//             child: SingleChildScrollView(
//               scrollDirection: Axis.horizontal,
//               child: DataTable(
//                 headingRowHeight: 38,
//                 columns: const [
//                   DataColumn(label: Text('Acct Code')),
//                   DataColumn(label: Text('Account Title')),
//                   DataColumn(label: Text('Category')),
//                   DataColumn(label: Text('Total Debit'), numeric: true),
//                   DataColumn(label: Text('Total Credit'), numeric: true),
//                   DataColumn(label: Text('Net Balance'), numeric: true),
//                 ],
//                 rows: books.trialBalanceRows.map((r) {
//                   return DataRow(
//                     cells: [
//                       DataCell(Text(r.accountCode,
//                           style: const TextStyle(fontFamily: 'monospace'))),
//                       DataCell(Text(r.accountName)),
//                       DataCell(Text(r.category)),
//                       DataCell(Text(formatPhp(r.debitTotal))),
//                       DataCell(Text(formatPhp(r.creditTotal))),
//                       DataCell(Text(formatPhp(r.netBalance),
//                           style: const TextStyle(fontWeight: FontWeight.w600))),
//                     ],
//                   );
//                 }).toList(),
//               ),
//             ),
//           ),
//           const SizedBox(height: 16),
//
//           // Journal Entries List
//           SectionCard(
//             title: 'Book Entries (${books.entries.length})',
//             subtitle: 'Filtered view: ${_bookLabels[_selectedBook]}',
//             child: Column(
//               children: books.entries.map((entry) {
//                 return ExpansionTile(
//                   tilePadding: EdgeInsets.zero,
//                   leading: StatusBadge(
//                     label: entry.bookType,
//                     color: Theme.of(context).colorScheme.primary,
//                   ),
//                   title: Text(
//                     '${entry.referenceNo} — ${entry.counterpartyName}',
//                     style: const TextStyle(fontWeight: FontWeight.w600),
//                   ),
//                   subtitle: Text(
//                     '${entry.entryDate} | ${entry.particulars} | DR/CR: ${formatPhp(entry.totalDebit)}',
//                     style: const TextStyle(fontSize: 12),
//                   ),
//                   children: [
//                     Padding(
//                       padding: const EdgeInsets.only(bottom: 12, left: 12, right: 12),
//                       child: Column(
//                         children: entry.lines.map((ln) {
//                           return Padding(
//                             padding: const EdgeInsets.symmetric(vertical: 3),
//                             child: Row(
//                               children: [
//                                 SizedBox(
//                                   width: 60,
//                                   child: Text(ln.accountCode,
//                                       style: const TextStyle(fontFamily: 'monospace')),
//                                 ),
//                                 Expanded(child: Text(ln.accountName)),
//                                 SizedBox(
//                                   width: 140,
//                                   child: Text(
//                                     ln.debit > 0 ? 'DR ${formatPhp(ln.debit)}' : '',
//                                     textAlign: TextAlign.right,
//                                     style: const TextStyle(fontFamily: 'monospace'),
//                                   ),
//                                 ),
//                                 SizedBox(
//                                   width: 140,
//                                   child: Text(
//                                     ln.credit > 0 ? 'CR ${formatPhp(ln.credit)}' : '',
//                                     textAlign: TextAlign.right,
//                                     style: const TextStyle(fontFamily: 'monospace'),
//                                   ),
//                                 ),
//                               ],
//                             ),
//                           );
//                         }).toList(),
//                       ),
//                     ),
//                   ],
//                 );
//               }).toList(),
//             ),
//           ),
//         ],
//       ],
//     );
//   }
  // Gene - Dec, 25, 2026: filter journal entries by search query and optional YYYY-MM-DD date range
  List<CasJournalEntryModel> _filterEntries(List<CasJournalEntryModel> entries) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final from = _fromDateCtrl.text.trim();
    final to = _toDateCtrl.text.trim();
    if (q.isEmpty && from.isEmpty && to.isEmpty) return entries;

    return entries.where((e) {
      if (q.isNotEmpty) {
        final lineMatch = e.lines.any(
          (l) =>
              l.accountCode.toLowerCase().contains(q) ||
              l.accountName.toLowerCase().contains(q),
        );
        final headerMatch = e.referenceNo.toLowerCase().contains(q) ||
            e.eisUniqueId.toLowerCase().contains(q) ||
            e.counterpartyName.toLowerCase().contains(q) ||
            e.particulars.toLowerCase().contains(q);
        if (!lineMatch && !headerMatch) return false;
      }
      final day =
          e.entryDate.length >= 10 ? e.entryDate.substring(0, 10) : e.entryDate;
      if (from.isNotEmpty && day.isNotEmpty && day.compareTo(from) < 0) {
        return false;
      }
      if (to.isNotEmpty && day.isNotEmpty && day.compareTo(to) > 0) {
        return false;
      }
      return true;
    }).toList();
  }

  // Gene - Dec, 25, 2026: download CSV export or fall back to clipboard on web/stub targets
  Future<void> _exportCsv(String filename, String csvContent) async {
    try {
      final result = await downloadTextFile(
        filename: filename,
        content: csvContent,
        mimeType: 'text/csv;charset=utf-8',
      );
      if (result != null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(result)),
          );
        }
        return;
      }
      await Clipboard.setData(ClipboardData(text: csvContent));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Copied $filename to clipboard')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('CSV export failed: $e')),
        );
      }
    }
  }

  Widget _buildStatementRow(
    BuildContext context,
    String label,
    String amount, {
    String? code,
    bool bold = false,
    Color? amountColor,
  }) {
    final tokens = EisNeumorphicTokens.of(context);
    final labelText = code != null && code.isNotEmpty ? '$code  $label' : label;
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
                Text(labelText, style: labelStyle),
                const SizedBox(height: 2),
                Text(amount, style: valStyle),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(child: Text(labelText, style: labelStyle)),
              const SizedBox(width: 12),
              Text(amount, style: valStyle),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStatementGroupHeader(BuildContext context, String title) {
    final tokens = EisNeumorphicTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: tokens.textSecondary,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final books = _books;
    final tokens = EisNeumorphicTokens.of(context);
    const tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
    final tinPrefix = (widget.activeTaxpayer?.tin.trim().isNotEmpty ?? false)
        ? widget.activeTaxpayer!.tin.trim()
        : 'EIS';
    final taxpayerName =
        widget.activeTaxpayer?.registeredName ?? 'Registered Taxpayer';
    final periodLabel = _bookLabels[_selectedBook] ?? _selectedBook;
    /*
    final incomeStmt = books == null
        ? null
        : computeIncomeStatementFromModels(
            books.entries,
            taxpayerName: taxpayerName,
            periodLabel: periodLabel,
          );
    final balanceSheet = books == null
        ? null
        : computeBalanceSheetFromModels(
            books.entries,
            taxpayerName: taxpayerName,
            asOfLabel: periodLabel,
          );
    */
    // Gene - Dec, 30, 2026: include custom COA accounts when building PFRS statements
    final incomeStmt = books == null
        ? null
        : computeIncomeStatementFromModels(
            books.entries,
            taxpayerName: taxpayerName,
            periodLabel: periodLabel,
            customAccounts: _coa,
          );
    final balanceSheet = books == null
        ? null
        : computeBalanceSheetFromModels(
            books.entries,
            taxpayerName: taxpayerName,
            asOfLabel: periodLabel,
            customAccounts: _coa,
          );
    final filteredEntries =
        books == null ? const <CasJournalEntryModel>[] : _filterEntries(books.entries);
    final hasFilter = _searchCtrl.text.trim().isNotEmpty ||
        _fromDateCtrl.text.trim().isNotEmpty ||
        _toDateCtrl.text.trim().isNotEmpty;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        SectionCard(
          icon: Icons.menu_book_rounded,
          title: 'BIR CAS 6 Mandatory Books of Accounts (RR No. 9-2009 & PFRS)',
          subtitle:
              'Every BIR EIS invoice, credit memo, or vendor bill automatically posts balanced double-entry journals.',
          trailing: IconButton(
            tooltip: 'Refresh CAS Books',
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
          /*
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _bookLabels.entries.map((e) {
              return ChoiceChip(
                label: Text(e.value),
                selected: _selectedBook == e.key,
                onSelected: (_) {
                  setState(() => _selectedBook = e.key);
                  _load();
                },
              );
            }).toList(),
          ),
          */
          // Gene - Dec, 30, 2026: add Post Manual GJ Entry button alongside the 6 CAS book filter chips
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ..._bookLabels.entries.map((e) {
                return ChoiceChip(
                  label: Text(e.value),
                  selected: _selectedBook == e.key,
                  onSelected: (_) {
                    setState(() => _selectedBook = e.key);
                    _load();
                  },
                );
              }),
              FilledButton.tonalIcon(
                key: const Key('cas_post_manual_gj_btn'),
                onPressed: widget.activeTaxpayer == null
                    ? null
                    : _openManualGjDialog,
                icon: const Icon(Icons.edit_note_rounded, size: 18),
                label: const Text('Post Manual GJ Entry'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        if (_loadError != null)
          SectionCard(
            icon: Icons.error_outline_rounded,
            title: 'Could not load CAS Books',
            trailing: FilledButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Retry'),
            ),
            child: Text(_loadError!),
          )
        else if (_loading || books == null)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: CircularProgressIndicator(),
            ),
          )
        else ...[
          // // PFRS Trial Balance Verification
          // SectionCard(
          //   icon: Icons.balance_rounded,
          //   title: 'PFRS General Ledger Trial Balance',
          //   subtitle:
          //       'Debits: ${formatPhp(books.totalDebits)}  |  Credits: ${formatPhp(books.totalCredits)}',
          //   trailing: StatusBadge(
          //     label: books.isBalanced ? 'BALANCED (DR == CR)' : 'UNBALANCED',
          //     color: books.isBalanced ? tokens.success : tokens.danger,
          //     icon: books.isBalanced
          //         ? Icons.check_circle_outline
          //         : Icons.error_outline,
          //   ),
          //   child: NeumorphicWell(
          //     borderRadius: 14,
          //     padding: EdgeInsets.zero,
          //     child: ClipRRect(
          //       borderRadius: BorderRadius.circular(14),
          //       // Gene - Dec, 25, 2026: add visible horizontal scrollbar and unbounded row height for 2.0x text scale
          //       child: Scrollbar(
          //         controller: _tbScrollCtrl,
          //         thumbVisibility: true,
          //         child: SingleChildScrollView(
          //           controller: _tbScrollCtrl,
          //           scrollDirection: Axis.horizontal,
          //           child: DataTable(
          //             headingRowHeight: null,
          //             dataRowMaxHeight: double.infinity,
          //             columns: const [
          //               DataColumn(label: Text('Acct Code')),
          //               DataColumn(label: Text('Account Title')),
          //               DataColumn(label: Text('Category')),
          //               DataColumn(label: Text('Total Debit'), numeric: true),
          //               DataColumn(label: Text('Total Credit'), numeric: true),
          //               DataColumn(label: Text('Net Balance'), numeric: true),
          //             ],
          //             rows: books.trialBalanceRows.map((r) {
          //               return DataRow(
          //                 cells: [
          //                   DataCell(Text(
          //                     r.accountCode,
          //                     style: const TextStyle(fontFamily: 'monospace'),
          //                   )),
          //                   DataCell(Text(r.accountName)),
          //                   DataCell(Text(r.category)),
          //                   DataCell(Text(formatPhp(r.debitTotal), style: tabular)),
          //                   DataCell(Text(formatPhp(r.creditTotal), style: tabular)),
          //                   DataCell(Text(
          //                     formatPhp(r.netBalance),
          //                     style: const TextStyle(
          //                       fontWeight: FontWeight.w700,
          //                       fontFeatures: [FontFeature.tabularFigures()],
          //                     ),
          //                   )),
          //                 ],
          //               );
          //             }).toList(),
          //           ),
          //         ),
          //       ),
          //     ),
          //   ),
          // ),
          // const SizedBox(height: 18),
          //
          // // Journal Entries List
          // SectionCard(
          //   icon: Icons.list_alt_rounded,
          //   title: 'Book Entries (${books.entries.length})',
          //   subtitle: 'Filtered view: ${_bookLabels[_selectedBook]}',
          //   child: Column(
          //     children: books.entries.map((entry) {
          //       return NeumorphicSurface(
          //         depth: NeumorphicDepth.subtle,
          //         borderRadius: 16,
          //         margin: const EdgeInsets.only(bottom: 10),
          //         padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          //         child: Theme(
          //           data: Theme.of(context).copyWith(
          //             dividerColor: Colors.transparent,
          //           ),
          //           child: ExpansionTile(
          //             tilePadding: const EdgeInsets.symmetric(horizontal: 4),
          //             shape: const Border(),
          //             collapsedShape: const Border(),
          //             leading: StatusBadge(
          //               label: entry.bookType,
          //               color: tokens.accentPrimary,
          //             ),
          //             title: Text(
          //               '${entry.referenceNo} — ${entry.counterpartyName}',
          //               style: const TextStyle(fontWeight: FontWeight.w600),
          //             ),
          //             subtitle: Text(
          //               '${entry.entryDate} | ${entry.particulars} | DR/CR: ${formatPhp(entry.totalDebit)}',
          //               style: TextStyle(
          //                 fontSize: 12,
          //                 color: tokens.textSecondary,
          //               ),
          //             ),
          //             children: [
          //               NeumorphicWell(
          //                 borderRadius: 12,
          //                 margin: const EdgeInsets.only(bottom: 10),
          //                 padding: const EdgeInsets.all(12),
          //                 // Gene - Dec, 25, 2026: stack journal line items on mobile / large text scale so account names never squeeze to 1 char per line
          //                 child: LayoutBuilder(
          //                   builder: (context, constraints) {
          //                     final compact = constraints.maxWidth < 520 ||
          //                         MediaQuery.textScalerOf(context).scale(1.0) >
          //                             1.3;
          //                     return Column(
          //                       children: entry.lines.map((ln) {
          //                         final drStyle = TextStyle(
          //                           fontFamily: 'monospace',
          //                           fontWeight: FontWeight.w600,
          //                           color: tokens.success,
          //                           fontFeatures: const [
          //                             FontFeature.tabularFigures(),
          //                           ],
          //                         );
          //                         final crStyle = TextStyle(
          //                           fontFamily: 'monospace',
          //                           fontWeight: FontWeight.w600,
          //                           color: tokens.accentSecondary,
          //                           fontFeatures: const [
          //                             FontFeature.tabularFigures(),
          //                           ],
          //                         );
          //                         if (compact) {
          //                           return Padding(
          //                             padding: const EdgeInsets.symmetric(
          //                               vertical: 6,
          //                             ),
          //                             child: Column(
          //                               crossAxisAlignment:
          //                                   CrossAxisAlignment.start,
          //                               children: [
          //                                 Text(
          //                                   '${ln.accountCode}  ${ln.accountName}',
          //                                   style: const TextStyle(
          //                                     fontWeight: FontWeight.w600,
          //                                   ),
          //                                 ),
          //                                 const SizedBox(height: 2),
          //                                 Wrap(
          //                                   spacing: 12,
          //                                   runSpacing: 2,
          //                                   children: [
          //                                     if (ln.debit > 0)
          //                                       Text(
          //                                         'DR ${formatPhp(ln.debit)}',
          //                                         style: drStyle,
          //                                       ),
          //                                     if (ln.credit > 0)
          //                                       Text(
          //                                         'CR ${formatPhp(ln.credit)}',
          //                                         style: crStyle,
          //                                       ),
          //                                   ],
          //                                 ),
          //                               ],
          //                             ),
          //                           );
          //                         }
          //                         return Padding(
          //                           padding: const EdgeInsets.symmetric(
          //                             vertical: 4,
          //                           ),
          //                           child: Row(
          //                             children: [
          //                               SizedBox(
          //                                 width: 60,
          //                                 child: Text(
          //                                   ln.accountCode,
          //                                   style: TextStyle(
          //                                     fontFamily: 'monospace',
          //                                     fontWeight: FontWeight.w600,
          //                                     color: tokens.textSecondary,
          //                                   ),
          //                                 ),
          //                               ),
          //                               Expanded(child: Text(ln.accountName)),
          //                               SizedBox(
          //                                 width: 140,
          //                                 child: Text(
          //                                   ln.debit > 0
          //                                       ? 'DR ${formatPhp(ln.debit)}'
          //                                       : '',
          //                                   textAlign: TextAlign.right,
          //                                   style: drStyle,
          //                                 ),
          //                               ),
          //                               SizedBox(
          //                                 width: 140,
          //                                 child: Text(
          //                                   ln.credit > 0
          //                                       ? 'CR ${formatPhp(ln.credit)}'
          //                                       : '',
          //                                   textAlign: TextAlign.right,
          //                                   style: crStyle,
          //                                 ),
          //                               ),
          //                             ],
          //                           ),
          //                         );
          //                       }).toList(),
          //                     );
          //                   },
          //                 ),
          //               ),
          //             ],
          //           ),
          //         ),
          //       );
          //     }).toList(),
          //   ),
          // ),
          // Gene - Dec, 25, 2026: add PFRS Trial Balance / Income Statement / Balance Sheet switcher, CSV exports, and journal search/date filter bar
          // Gene - Dec, 30, 2026: extend CAS view switcher with AR/AP Aging, COA & Period Close, and PDF exports
          SectionCard(
            icon: switch (_statementView) {
              'IS' => Icons.trending_up_rounded,
              'BS' => Icons.account_balance_rounded,
              'AGING' => Icons.schedule_rounded,
              'COA' => Icons.lock_clock_outlined,
              _ => Icons.balance_rounded,
            },
            title: switch (_statementView) {
              'IS' => 'PFRS Income Statement (P&L)',
              'BS' => 'PFRS Balance Sheet',
              'AGING' => 'AR / AP Open Balance Aging Schedule',
              'COA' => 'Chart of Accounts & Fiscal Period Close',
              _ => 'PFRS General Ledger Trial Balance',
            },
            subtitle: switch (_statementView) {
              'IS' =>
                'Net Revenue: ${formatPhp(incomeStmt!.netRevenue)}  |  Net Income: ${formatPhp(incomeStmt.netIncome)}',
              'BS' =>
                'Assets: ${formatPhp(balanceSheet!.totalAssets)}  |  Liabilities + Equity: ${formatPhp(balanceSheet.totalLiabilities + balanceSheet.totalEquity)}',
              'AGING' => _agingReport == null
                  ? 'Select AR (Sales) or AP (Purchase) and As-of Date'
                  : '${_agingReport!.direction} As Of ${_agingReport!.asOfDate}  |  Total Open: ${formatPhp(_agingReport!.totalOpenAmt)}',
              'COA' =>
                '${_coa.length} COA accounts  |  ${_periodLocks.where((l) => l.isLocked).length} locked period(s)',
              _ =>
                'Debits: ${formatPhp(books.totalDebits)}  |  Credits: ${formatPhp(books.totalCredits)}',
            },
            trailing: switch (_statementView) {
              'IS' => StatusBadge(
                  label: incomeStmt!.netIncome >= 0 ? 'NET PROFIT' : 'NET LOSS',
                  color: incomeStmt.netIncome >= 0
                      ? tokens.success
                      : tokens.warning,
                  icon: incomeStmt.netIncome >= 0
                      ? Icons.trending_up_rounded
                      : Icons.trending_down_rounded,
                ),
              'BS' => StatusBadge(
                  label: balanceSheet!.isBalanced
                      ? 'BALANCED (A == L + E)'
                      : 'UNBALANCED',
                  color:
                      balanceSheet.isBalanced ? tokens.success : tokens.danger,
                  icon: balanceSheet.isBalanced
                      ? Icons.check_circle_outline
                      : Icons.error_outline,
                ),
              'AGING' => StatusBadge(
                  label: _agingDirection == 'SALES' ? 'AR AGING' : 'AP AGING',
                  color: tokens.accentPrimary,
                ),
              'COA' => StatusBadge(
                  label: '${_periodLocks.where((l) => l.isLocked).length} LOCKED',
                  color: tokens.accentSecondary,
                ),
              _ => StatusBadge(
                  label: books.isBalanced
                      ? 'BALANCED (DR == CR)'
                      : 'UNBALANCED',
                  color: books.isBalanced ? tokens.success : tokens.danger,
                  icon: books.isBalanced
                      ? Icons.check_circle_outline
                      : Icons.error_outline,
                ),
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text('Trial Balance'),
                      selected: _statementView == 'TB',
                      onSelected: (_) => setState(() => _statementView = 'TB'),
                    ),
                    ChoiceChip(
                      label: const Text('Income Statement (P&L)'),
                      selected: _statementView == 'IS',
                      onSelected: (_) => setState(() => _statementView = 'IS'),
                    ),
                    ChoiceChip(
                      label: const Text('Balance Sheet'),
                      selected: _statementView == 'BS',
                      onSelected: (_) => setState(() => _statementView = 'BS'),
                    ),
                    /*
                    if (_statementView == 'TB')
                      OutlinedButton.icon(
                        onPressed: () => _exportCsv(
                          '${tinPrefix}_TRIAL_BALANCE.csv',
                          exportTrialBalanceModelsCsv(books.trialBalanceRows),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Export Trial Balance CSV'),
                      )
                    else if (_statementView == 'IS')
                      OutlinedButton.icon(
                        onPressed: () => _exportCsv(
                          '${tinPrefix}_INCOME_STATEMENT.csv',
                          incomeStmt!.toCsv(),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Export P&L CSV'),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: () => _exportCsv(
                          '${tinPrefix}_BALANCE_SHEET.csv',
                          balanceSheet!.toCsv(),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Export Balance Sheet CSV'),
                      ),
                    */
                    ChoiceChip(
                      key: const Key('cas_tab_aging'),
                      label: const Text('AR / AP Aging'),
                      selected: _statementView == 'AGING',
                      onSelected: (_) {
                        setState(() => _statementView = 'AGING');
                        _loadAging();
                      },
                    ),
                    ChoiceChip(
                      key: const Key('cas_tab_period_close'),
                      label: const Text('COA & Period Close'),
                      selected: _statementView == 'COA',
                      onSelected: (_) {
                        setState(() => _statementView = 'COA');
                        _loadCoaAndLocks();
                      },
                    ),
                    if (_statementView == 'TB') ...[
                      OutlinedButton.icon(
                        onPressed: () => _exportCsv(
                          '${tinPrefix}_TRIAL_BALANCE.csv',
                          exportTrialBalanceModelsCsv(books.trialBalanceRows),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Export Trial Balance CSV'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _exportPdf(
                          '${tinPrefix}_TRIAL_BALANCE.pdf',
                          BirPdfTemplates.renderTrialBalancePdf(
                            rows: books.trialBalanceRows
                                .map(
                                  (r) => TrialBalanceRow(
                                    accountCode: r.accountCode,
                                    accountName: r.accountName,
                                    category: r.category,
                                    debitTotal: r.debitTotal,
                                    creditTotal: r.creditTotal,
                                    netBalance: r.netBalance,
                                  ),
                                )
                                .toList(),
                            taxpayerName: taxpayerName,
                            taxpayerTin: tinPrefix,
                            periodLabel: periodLabel,
                          ),
                        ),
                        icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                        label: const Text('Download PDF'),
                      ),
                    ] else if (_statementView == 'IS') ...[
                      OutlinedButton.icon(
                        onPressed: () => _exportCsv(
                          '${tinPrefix}_INCOME_STATEMENT.csv',
                          incomeStmt!.toCsv(),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Export P&L CSV'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _exportPdf(
                          '${tinPrefix}_INCOME_STATEMENT.pdf',
                          BirPdfTemplates.renderIncomeStatementPdf(
                            incomeStmt!,
                            taxpayerName: taxpayerName,
                            taxpayerTin: tinPrefix,
                          ),
                        ),
                        icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                        label: const Text('Download PDF'),
                      ),
                    ] else if (_statementView == 'BS') ...[
                      OutlinedButton.icon(
                        onPressed: () => _exportCsv(
                          '${tinPrefix}_BALANCE_SHEET.csv',
                          balanceSheet!.toCsv(),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Export Balance Sheet CSV'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _exportPdf(
                          '${tinPrefix}_BALANCE_SHEET.pdf',
                          BirPdfTemplates.renderBalanceSheetPdf(
                            balanceSheet!,
                            taxpayerName: taxpayerName,
                            taxpayerTin: tinPrefix,
                          ),
                        ),
                        icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                        label: const Text('Download PDF'),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 14),
                if (_statementView == 'TB')
                  NeumorphicWell(
                    borderRadius: 14,
                    padding: EdgeInsets.zero,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Scrollbar(
                        controller: _tbScrollCtrl,
                        thumbVisibility: true,
                        child: SingleChildScrollView(
                          controller: _tbScrollCtrl,
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowHeight: null,
                            dataRowMaxHeight: double.infinity,
                            columns: const [
                              DataColumn(label: Text('Acct Code')),
                              DataColumn(label: Text('Account Title')),
                              DataColumn(label: Text('Category')),
                              DataColumn(
                                label: Text('Total Debit'),
                                numeric: true,
                              ),
                              DataColumn(
                                label: Text('Total Credit'),
                                numeric: true,
                              ),
                              DataColumn(
                                label: Text('Net Balance'),
                                numeric: true,
                              ),
                            ],
                            rows: books.trialBalanceRows.map((r) {
                              return DataRow(
                                cells: [
                                  DataCell(Text(
                                    r.accountCode,
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                    ),
                                  )),
                                  DataCell(Text(r.accountName)),
                                  DataCell(Text(r.category)),
                                  DataCell(Text(
                                    formatPhp(r.debitTotal),
                                    style: tabular,
                                  )),
                                  DataCell(Text(
                                    formatPhp(r.creditTotal),
                                    style: tabular,
                                  )),
                                  DataCell(Text(
                                    formatPhp(r.netBalance),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  )),
                                ],
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                    ),
                  )
                else if (_statementView == 'IS')
                  NeumorphicWell(
                    borderRadius: 14,
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildStatementGroupHeader(context, 'REVENUE'),
                        if (incomeStmt!.revenueLines.isEmpty)
                          _buildStatementRow(
                            context,
                            'No revenue posted',
                            formatPhp(0),
                          )
                        else
                          for (final line in incomeStmt.revenueLines)
                            _buildStatementRow(
                              context,
                              line.label,
                              formatPhp(line.amount),
                              code: line.accountCode,
                            ),
                        if (incomeStmt.contraRevenueLines.isNotEmpty) ...[
                          _buildStatementGroupHeader(
                            context,
                            'CONTRA-REVENUE',
                          ),
                          for (final line in incomeStmt.contraRevenueLines)
                            _buildStatementRow(
                              context,
                              line.label,
                              '-${formatPhp(line.amount)}',
                              code: line.accountCode,
                              amountColor: tokens.warning,
                            ),
                        ],
                        Divider(height: 16, color: tokens.borderSubtle),
                        _buildStatementRow(
                          context,
                          'Net Revenue',
                          formatPhp(incomeStmt.netRevenue),
                          bold: true,
                        ),
                        _buildStatementGroupHeader(context, 'EXPENSES'),
                        if (incomeStmt.expenseLines.isEmpty)
                          _buildStatementRow(
                            context,
                            'No expenses posted',
                            formatPhp(0),
                          )
                        else
                          for (final line in incomeStmt.expenseLines)
                            _buildStatementRow(
                              context,
                              line.label,
                              formatPhp(line.amount),
                              code: line.accountCode,
                            ),
                        Divider(height: 16, color: tokens.borderSubtle),
                        _buildStatementRow(
                          context,
                          'Total Expenses',
                          formatPhp(incomeStmt.totalExpenses),
                          bold: true,
                        ),
                        const SizedBox(height: 4),
                        _buildStatementRow(
                          context,
                          'Net Income / (Loss)',
                          formatPhp(incomeStmt.netIncome),
                          bold: true,
                          amountColor: incomeStmt.netIncome >= 0
                              ? tokens.success
                              : tokens.danger,
                        ),
                      ],
                    ),
                  )
                /*
                else
                */
                // Gene - Dec, 30, 2026: support AR/AP Aging and COA & Period Close sub-tabs
                else if (_statementView == 'BS')
                  NeumorphicWell(
                    borderRadius: 14,
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildStatementGroupHeader(context, 'ASSETS'),
                        if (balanceSheet!.assetLines.isEmpty)
                          _buildStatementRow(
                            context,
                            'No assets posted',
                            formatPhp(0),
                          )
                        else
                          for (final line in balanceSheet.assetLines)
                            _buildStatementRow(
                              context,
                              line.label,
                              formatPhp(line.amount),
                              code: line.accountCode,
                            ),
                        Divider(height: 16, color: tokens.borderSubtle),
                        _buildStatementRow(
                          context,
                          'Total Assets',
                          formatPhp(balanceSheet.totalAssets),
                          bold: true,
                          amountColor: tokens.accentPrimary,
                        ),
                        _buildStatementGroupHeader(context, 'LIABILITIES'),
                        if (balanceSheet.liabilityLines.isEmpty)
                          _buildStatementRow(
                            context,
                            'No liabilities posted',
                            formatPhp(0),
                          )
                        else
                          for (final line in balanceSheet.liabilityLines)
                            _buildStatementRow(
                              context,
                              line.label,
                              formatPhp(line.amount),
                              code: line.accountCode,
                            ),
                        Divider(height: 16, color: tokens.borderSubtle),
                        _buildStatementRow(
                          context,
                          'Total Liabilities',
                          formatPhp(balanceSheet.totalLiabilities),
                          bold: true,
                        ),
                        _buildStatementGroupHeader(context, 'EQUITY'),
                        for (final line in balanceSheet.equityLines)
                          _buildStatementRow(
                            context,
                            line.label,
                            formatPhp(line.amount),
                            code: line.accountCode,
                          ),
                        Divider(height: 16, color: tokens.borderSubtle),
                        _buildStatementRow(
                          context,
                          'Total Equity (incl. Current Net Income)',
                          formatPhp(balanceSheet.totalEquity),
                          bold: true,
                        ),
                        const SizedBox(height: 4),
                        _buildStatementRow(
                          context,
                          'Total Liabilities + Equity',
                          formatPhp(
                            balanceSheet.totalLiabilities +
                                balanceSheet.totalEquity,
                          ),
                          bold: true,
                          amountColor: balanceSheet.isBalanced
                              ? tokens.success
                              : tokens.danger,
                        ),
                      ],
                    ),
                  // ),
                  )
                // Gene - Dec, 30, 2026: render AR/AP Aging and COA & Period Close views
                else if (_statementView == 'AGING')
                  _buildAgingPanel(
                    context,
                    tokens: tokens,
                    taxpayerName: taxpayerName,
                    tinPrefix: tinPrefix,
                  )
                else
                  _buildCoaAndPeriodClosePanel(context, tokens: tokens),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Journal Entries List
          SectionCard(
            icon: Icons.list_alt_rounded,
            title:
                'Book Entries (${filteredEntries.length}${filteredEntries.length == books.entries.length ? '' : ' / ${books.entries.length}'})',
            subtitle: 'Filtered view: ${_bookLabels[_selectedBook]}',
            trailing: OutlinedButton.icon(
              onPressed: filteredEntries.isEmpty
                  ? null
                  : () => _exportCsv(
                        '${tinPrefix}_CAS_$_selectedBook.csv',
                        exportJournalEntryModelsCsv(filteredEntries),
                      ),
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('Export Book CSV'),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final narrow = constraints.maxWidth < 520;
                    final searchWidth = narrow ? constraints.maxWidth : 280.0;
                    final dateWidth =
                        narrow ? (constraints.maxWidth - 10) / 2 : 155.0;
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: searchWidth,
                          child: TextField(
                            controller: _searchCtrl,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Search ref #, EIS ID, party, acct',
                              prefixIcon: Icon(
                                Icons.search_rounded,
                                size: 18,
                              ),
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: dateWidth,
                          child: TextField(
                            controller: _fromDateCtrl,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'From (YYYY-MM-DD)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: dateWidth,
                          child: TextField(
                            controller: _toDateCtrl,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'To (YYYY-MM-DD)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: hasFilter
                              ? () {
                                  _searchCtrl.clear();
                                  _fromDateCtrl.clear();
                                  _toDateCtrl.clear();
                                  setState(() {});
                                }
                              : null,
                          icon: const Icon(Icons.clear_rounded, size: 16),
                          label: const Text('Clear'),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 14),
                if (filteredEntries.isEmpty)
                  NeumorphicWell(
                    borderRadius: 12,
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'No journal entries match the current filters.',
                      style: TextStyle(color: tokens.textSecondary),
                    ),
                  )
                else
                  ...filteredEntries.map((entry) {
                    return NeumorphicSurface(
                      depth: NeumorphicDepth.subtle,
                      borderRadius: 16,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: Theme(
                        data: Theme.of(context).copyWith(
                          dividerColor: Colors.transparent,
                        ),
                        child: ExpansionTile(
                          tilePadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          shape: const Border(),
                          collapsedShape: const Border(),
                          leading: StatusBadge(
                            label: entry.bookType,
                            color: tokens.accentPrimary,
                          ),
                          title: Text(
                            '${entry.referenceNo} — ${entry.counterpartyName}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${entry.entryDate} | ${entry.particulars} | DR/CR: ${formatPhp(entry.totalDebit)}',
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.textSecondary,
                            ),
                          ),
                          children: [
                            NeumorphicWell(
                              borderRadius: 12,
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.all(12),
                              // Gene - Dec, 25, 2026: stack journal line items on mobile / large text scale so account names never squeeze to 1 char per line
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final compact = constraints.maxWidth < 520 ||
                                      MediaQuery.textScalerOf(context)
                                              .scale(1.0) >
                                          1.3;
                                  return Column(
                                    children: entry.lines.map((ln) {
                                      final drStyle = TextStyle(
                                        fontFamily: 'monospace',
                                        fontWeight: FontWeight.w600,
                                        color: tokens.success,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      );
                                      final crStyle = TextStyle(
                                        fontFamily: 'monospace',
                                        fontWeight: FontWeight.w600,
                                        color: tokens.accentSecondary,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      );
                                      if (compact) {
                                        return Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 6,
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '${ln.accountCode}  ${ln.accountName}',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Wrap(
                                                spacing: 12,
                                                runSpacing: 2,
                                                children: [
                                                  if (ln.debit > 0)
                                                    Text(
                                                      'DR ${formatPhp(ln.debit)}',
                                                      style: drStyle,
                                                    ),
                                                  if (ln.credit > 0)
                                                    Text(
                                                      'CR ${formatPhp(ln.credit)}',
                                                      style: crStyle,
                                                    ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        );
                                      }
                                      return Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 4,
                                        ),
                                        child: Row(
                                          children: [
                                            SizedBox(
                                              width: 60,
                                              child: Text(
                                                ln.accountCode,
                                                style: TextStyle(
                                                  fontFamily: 'monospace',
                                                  fontWeight: FontWeight.w600,
                                                  color: tokens.textSecondary,
                                                ),
                                              ),
                                            ),
                                            Expanded(
                                              child: Text(ln.accountName),
                                            ),
                                            SizedBox(
                                              width: 140,
                                              child: Text(
                                                ln.debit > 0
                                                    ? 'DR ${formatPhp(ln.debit)}'
                                                    : '',
                                                textAlign: TextAlign.right,
                                                style: drStyle,
                                              ),
                                            ),
                                            SizedBox(
                                              width: 140,
                                              child: Text(
                                                ln.credit > 0
                                                    ? 'CR ${formatPhp(ln.credit)}'
                                                    : '',
                                                textAlign: TextAlign.right,
                                                style: crStyle,
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    }).toList(),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
              ],
            ),
          ),
        ],
      ],
    );
  }

  // Gene - Dec, 30, 2026: AR/AP Aging schedule view with bucket summary, CSV, and PDF export
  Widget _buildAgingPanel(
    BuildContext context, {
    required EisNeumorphicTokens tokens,
    required String taxpayerName,
    required String tinPrefix,
  }) {
    final report = _agingReport;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              label: const Text('AR (SALES)'),
              selected: _agingDirection == 'SALES',
              onSelected: (_) {
                setState(() => _agingDirection = 'SALES');
                _loadAging();
              },
            ),
            ChoiceChip(
              label: const Text('AP (PURCHASE)'),
              selected: _agingDirection == 'PURCHASE',
              onSelected: (_) {
                setState(() => _agingDirection = 'PURCHASE');
                _loadAging();
              },
            ),
            SizedBox(
              width: 170,
              child: TextField(
                controller: _agingAsOfCtrl,
                decoration: const InputDecoration(
                  labelText: 'As-of Date (YYYY-MM-DD)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            OutlinedButton.icon(
              onPressed: _loadingAging ? null : _loadAging,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Refresh'),
            ),
            if (report != null) ...[
              OutlinedButton.icon(
                onPressed: () => _exportCsv(
                  '${tinPrefix}_${report.direction}_AGING_${report.asOfDate}.csv',
                  report.toCsv(),
                ),
                icon: const Icon(Icons.download_rounded, size: 16),
                label: const Text('Download Aging CSV'),
              ),
              OutlinedButton.icon(
                onPressed: () => _exportPdf(
                  '${tinPrefix}_${report.direction}_AGING_${report.asOfDate}.pdf',
                  BirPdfTemplates.renderAgingSchedulePdf(
                    report,
                    taxpayerName: taxpayerName,
                    taxpayerTin: tinPrefix,
                  ),
                ),
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                label: const Text('Download Aging PDF'),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        if (_loadingAging)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_agingError != null)
          NeumorphicWell(
            padding: const EdgeInsets.all(12),
            child: Text(_agingError!, style: TextStyle(color: tokens.danger)),
          )
        else if (report == null)
          NeumorphicWell(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Select an active taxpayer and click Refresh to compute aging.',
              style: TextStyle(color: tokens.textSecondary),
            ),
          )
        else ...[
          NeumorphicWell(
            borderRadius: 14,
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 18,
              runSpacing: 10,
              children: [
                _agingMetric(tokens, 'Current', report.currentAmt),
                _agingMetric(tokens, '1-30d', report.days1To30Amt),
                _agingMetric(tokens, '31-60d', report.days31To60Amt),
                _agingMetric(tokens, '61-90d', report.days61To90Amt),
                _agingMetric(tokens, '90+d', report.days90PlusAmt),
                _agingMetric(
                  tokens,
                  'Total Open',
                  report.totalOpenAmt,
                  highlight: true,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (report.counterpartyRows.isEmpty)
            NeumorphicWell(
              padding: const EdgeInsets.all(12),
              child: Text(
                'No open ${report.direction == 'SALES' ? 'receivable' : 'payable'} balances as of ${report.asOfDate}.',
                style: TextStyle(color: tokens.textSecondary),
              ),
            )
          else
            ...report.counterpartyRows.map(
              (cp) => NeumorphicWell(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${cp.counterpartyName}'
                            '${cp.counterpartyTin != null && cp.counterpartyTin!.isNotEmpty ? ' (TIN ${cp.counterpartyTin})' : ''}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                        Text(
                          formatPhp(cp.totalOpenAmt),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 12.5,
                            color: tokens.accentPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Current: ${formatPhp(cp.currentAmt)}',
                          style: TextStyle(fontSize: 11.5, color: tokens.textSecondary),
                        ),
                        Text(
                          '1-30d: ${formatPhp(cp.days1To30Amt)}',
                          style: TextStyle(fontSize: 11.5, color: tokens.textSecondary),
                        ),
                        Text(
                          '31-60d: ${formatPhp(cp.days31To60Amt)}',
                          style: TextStyle(fontSize: 11.5, color: tokens.textSecondary),
                        ),
                        Text(
                          '61-90d: ${formatPhp(cp.days61To90Amt)}',
                          style: TextStyle(fontSize: 11.5, color: tokens.textSecondary),
                        ),
                        Text(
                          '90+d: ${formatPhp(cp.days90PlusAmt)}',
                          style: TextStyle(fontSize: 11.5, color: tokens.textSecondary),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _agingMetric(
    EisNeumorphicTokens tokens,
    String label,
    double amount, {
    bool highlight = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: tokens.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          formatPhp(amount),
          style: TextStyle(
            fontSize: highlight ? 14.5 : 13,
            fontWeight: highlight ? FontWeight.w800 : FontWeight.w700,
            color: highlight ? tokens.accentPrimary : tokens.textPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  // Gene - Dec, 30, 2026: COA management and fiscal period lock/close sub-tab
  Widget _buildCoaAndPeriodClosePanel(
    BuildContext context, {
    required EisNeumorphicTokens tokens,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_loadingCoaLocks)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_coaLocksError != null)
          NeumorphicWell(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            child: Text(
              _coaLocksError!,
              style: TextStyle(color: tokens.danger, fontSize: 12),
            ),
          ),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Chart of Accounts (${_coa.length})',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            FilledButton.tonalIcon(
              key: const Key('cas_add_custom_coa_btn'),
              onPressed: _openAddCustomCoaDialog,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Add Custom Account'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        NeumorphicWell(
          borderRadius: 12,
          padding: const EdgeInsets.all(10),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 440;
              return Column(
                children: _coa.map((acct) {
                  final badge = StatusBadge(
                    label: acct.isSystem ? 'SYSTEM' : 'CUSTOM',
                    color: acct.isSystem
                        ? tokens.accentSecondary
                        : tokens.accentPrimary,
                  );
                  final meta = Text(
                    '${acct.category} (${acct.normalBalance})',
                    style: TextStyle(
                      fontSize: 11,
                      color: tokens.textSecondary,
                    ),
                  );
                  if (narrow) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 56,
                                child: Text(
                                  acct.code,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  acct.name,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [meta, badge],
                          ),
                        ],
                      ),
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    /*
                    child: Row(
                      children: [
                        SizedBox(
                          width: 60,
                          child: Text(
                            acct.code,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            acct.name,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${acct.category} (${acct.normalBalance})',
                          style: TextStyle(
                            fontSize: 11,
                            color: tokens.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        StatusBadge(
                          label: acct.isSystem ? 'SYSTEM' : 'CUSTOM',
                          color: acct.isSystem
                              ? tokens.accentSecondary
                              : tokens.accentPrimary,
                        ),
                      ],
                    ),
                    */
                    // Gene - Dec, 30, 2026: wrap COA category and badge on narrow mobile screens
                    child: Row(
                      children: [
                        SizedBox(
                          width: 60,
                          child: Text(
                            acct.code,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            acct.name,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 8),
                        meta,
                        const SizedBox(width: 8),
                        badge,
                      ],
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Fiscal Period Locks (Close Net Income to 3020 Retained Earnings)',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 170,
              child: TextField(
                controller: _closePeriodCtrl,
                decoration: const InputDecoration(
                  labelText: 'Period (YYYY-MM)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            FilledButton.icon(
              key: const Key('cas_close_period_btn'),
              onPressed: (_closingPeriod || widget.activeTaxpayer == null)
                  ? null
                  : _closePeriod,
              icon: const Icon(Icons.lock_outline_rounded, size: 16),
              label: Text(
                _closingPeriod ? 'Closing...' : 'Close & Lock Period',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_periodLocks.isEmpty)
          NeumorphicWell(
            padding: const EdgeInsets.all(10),
            child: Text(
              'No closed fiscal periods yet.',
              style: TextStyle(fontSize: 12, color: tokens.textSecondary),
            ),
          )
        else
          ..._periodLocks.map((lock) {
            return NeumorphicWell(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  StatusBadge(
                    label: lock.isLocked ? 'LOCKED' : 'UNLOCKED',
                    color: lock.isLocked ? tokens.danger : tokens.success,
                  ),
                  Text(
                    lock.periodYm,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                  Text(
                    'Net Income -> 3020: ${formatPhp(lock.netIncomeTransferred)}'
                    '${lock.closingEntryId != null ? ' · Closing JE: ${lock.closingEntryId}' : ''}',
                    style: TextStyle(
                      fontSize: 12,
                      color: tokens.textSecondary,
                    ),
                  ),
                  if (lock.isLocked)
                    OutlinedButton(
                      onPressed: () => _unlockPeriod(lock.periodYm),
                      child: const Text('Unlock'),
                    ),
                ],
              ),
            );
          }),
      ],
    );
  }
}

// Gene - Dec, 30, 2026: balanced multi-line Manual General Journal (GJ) entry dialog
class _ManualGjDialog extends StatefulWidget {
  final String taxpayerId;
  final IesApiClient api;

  const _ManualGjDialog({
    required this.taxpayerId,
    required this.api,
  });

  @override
  State<_ManualGjDialog> createState() => _ManualGjDialogState();
}

class _ManualGjLineState {
  String accountCode;
  final TextEditingController debitCtrl;
  final TextEditingController creditCtrl;

  _ManualGjLineState({
    required this.accountCode,
    String debit = '0',
    String credit = '0',
  })  : debitCtrl = TextEditingController(text: debit),
        creditCtrl = TextEditingController(text: credit);

  void dispose() {
    debitCtrl.dispose();
    creditCtrl.dispose();
  }
}

class _ManualGjDialogState extends State<_ManualGjDialog> {
  late final TextEditingController _dateCtrl;
  late final TextEditingController _refCtrl;
  final _particularsCtrl = TextEditingController();
  List<ChartOfAccountItem> _accounts = pfrsChartOfAccounts;
  final List<_ManualGjLineState> _lines = [];
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now().toUtc().toIso8601String().substring(0, 10);
    _dateCtrl = TextEditingController(text: today);
    _refCtrl = TextEditingController(
      text: 'GJ-${DateTime.now().millisecondsSinceEpoch % 100000}',
    );
    _lines.add(_ManualGjLineState(accountCode: '6010'));
    _lines.add(_ManualGjLineState(accountCode: '1010'));
    _loadCoa();
  }

  @override
  void dispose() {
    _dateCtrl.dispose();
    _refCtrl.dispose();
    _particularsCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  Future<void> _loadCoa() async {
    try {
      final list = await widget.api.fetchChartOfAccounts();
      if (mounted && list.isNotEmpty) {
        setState(() => _accounts = list);
      }
    } catch (_) {}
  }

  double get _totalDr => _lines.fold(
        0.0,
        (s, l) => s + (double.tryParse(l.debitCtrl.text.trim()) ?? 0.0),
      );

  double get _totalCr => _lines.fold(
        0.0,
        (s, l) => s + (double.tryParse(l.creditCtrl.text.trim()) ?? 0.0),
      );

  Future<void> _submit() async {
    final date = _dateCtrl.text.trim();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
      setState(() => _error = 'Entry date must follow YYYY-MM-DD format.');
      return;
    }
    final ref = _refCtrl.text.trim();
    final particulars = _particularsCtrl.text.trim();
    if (ref.isEmpty || particulars.isEmpty) {
      setState(() => _error = 'Reference No. and Particulars are required.');
      return;
    }
    final parsedLines = <ManualJournalLineInput>[];
    for (final l in _lines) {
      final dr = double.tryParse(l.debitCtrl.text.trim()) ?? 0.0;
      final cr = double.tryParse(l.creditCtrl.text.trim()) ?? 0.0;
      if (dr < 0 || cr < 0) {
        setState(() => _error = 'Debit and Credit amounts cannot be negative.');
        return;
      }
      if (dr == 0 && cr == 0) continue;
      parsedLines.add(
        ManualJournalLineInput(
          accountCode: l.accountCode,
          debit: dr,
          credit: cr,
        ),
      );
    }
    if (parsedLines.length < 2) {
      setState(() => _error = 'Enter at least 2 non-zero journal lines.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final entry = await widget.api.postManualJournalEntry(
        taxpayerId: widget.taxpayerId,
        entryDate: date,
        referenceNo: ref,
        particulars: particulars,
        lines: parsedLines,
      );
      if (mounted) Navigator.of(context).pop(entry);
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
    final tokens = EisNeumorphicTokens.of(context);
    final balanced = (_totalDr - _totalCr).abs() <= 0.01 && _totalDr > 0;

    return AlertDialog(
      title: const Text('Post Manual General Journal (GJ)'),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  SizedBox(
                    width: 165,
                    child: TextField(
                      controller: _dateCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Entry Date (YYYY-MM-DD)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 180,
                    child: TextField(
                      controller: _refCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Reference No.',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 550,
                    child: TextField(
                      controller: _particularsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Particulars',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ...List.generate(_lines.length, (idx) {
                final line = _lines[idx];
                return NeumorphicWell(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 240,
                        child: DropdownButtonFormField<String>(
                          initialValue: _accounts.any(
                            (a) => a.code == line.accountCode,
                          )
                              ? line.accountCode
                              : _accounts.first.code,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Account',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: _accounts
                              .map(
                                (a) => DropdownMenuItem(
                                  value: a.code,
                                  child: Text(
                                    '${a.code} · ${a.name}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => line.accountCode = v);
                          },
                        ),
                      ),
                      SizedBox(
                        width: 130,
                        child: TextField(
                          controller: line.debitCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Debit (PHP)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 130,
                        child: TextField(
                          controller: line.creditCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Credit (PHP)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      if (_lines.length > 2)
                        IconButton(
                          tooltip: 'Remove line',
                          onPressed: () {
                            setState(() {
                              final removed = _lines.removeAt(idx);
                              removed.dispose();
                            });
                          },
                          icon: Icon(
                            Icons.remove_circle_outline,
                            color: tokens.danger,
                            size: 18,
                          ),
                        ),
                    ],
                  ),
                );
              }),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _lines.add(
                          _ManualGjLineState(accountCode: _accounts.first.code),
                        );
                      });
                    },
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Add Line'),
                  ),
                  Text(
                    'Total DR: ${formatPhp(_totalDr)} | Total CR: ${formatPhp(_totalCr)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: balanced ? tokens.success : tokens.warning,
                    ),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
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
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Posting...' : 'Post Journal Entry'),
        ),
      ],
    );
  }
}

// Gene - Dec, 30, 2026: dialog to add custom Chart of Accounts entries
class _AddCustomCoaDialog extends StatefulWidget {
  final IesApiClient api;

  const _AddCustomCoaDialog({required this.api});

  @override
  State<_AddCustomCoaDialog> createState() => _AddCustomCoaDialogState();
}

class _AddCustomCoaDialogState extends State<_AddCustomCoaDialog> {
  final _codeCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  String _category = 'EXPENSE';
  String _normalBalance = 'AUTO';
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final acct = await widget.api.upsertCustomAccount(
        code: _codeCtrl.text.trim().toUpperCase(),
        name: _nameCtrl.text.trim(),
        category: _category,
        normalBalance: _normalBalance == 'AUTO' ? null : _normalBalance,
      );
      if (mounted) Navigator.of(context).pop(acct);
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
    final tokens = EisNeumorphicTokens.of(context);
    return AlertDialog(
      title: const Text('Add Custom COA Account'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _codeCtrl,
                decoration: const InputDecoration(
                  labelText: 'Account Code (e.g. 6250)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Account Name',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _category,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Category',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(value: 'ASSET', child: Text('ASSET')),
                  DropdownMenuItem(
                    value: 'LIABILITY',
                    child: Text('LIABILITY'),
                  ),
                  DropdownMenuItem(value: 'EQUITY', child: Text('EQUITY')),
                  DropdownMenuItem(value: 'REVENUE', child: Text('REVENUE')),
                  DropdownMenuItem(value: 'EXPENSE', child: Text('EXPENSE')),
                ],
                onChanged: (v) => setState(() => _category = v ?? 'EXPENSE'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _normalBalance,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Normal Balance',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'AUTO',
                    child: Text('Auto (by category)'),
                  ),
                  DropdownMenuItem(value: 'DEBIT', child: Text('DEBIT')),
                  DropdownMenuItem(value: 'CREDIT', child: Text('CREDIT')),
                ],
                onChanged: (v) => setState(() => _normalBalance = v ?? 'AUTO'),
              ),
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
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving...' : 'Save Account'),
        ),
      ],
    );
  }
}
