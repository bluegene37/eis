// Gene - Nov, 20, 2026: Ported from eis_flutter screens.
// Gene - Nov, 20, 2026: Upgraded CAS 6 Books with Soft UI 2.0 icons, recessed Trial Balance table, sculpted journal tiles, and color-coded DR/CR figures.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../core/bir/financial_statements_service.dart';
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
    _load();
  }

  // @override
  // void dispose() {
  //   _tbScrollCtrl.dispose();
  //   super.dispose();
  // }
  // Gene - Dec, 25, 2026: dispose search and date filter controllers along with scroll controller
  @override
  void dispose() {
    _tbScrollCtrl.dispose();
    _searchCtrl.dispose();
    _fromDateCtrl.dispose();
    _toDateCtrl.dispose();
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
          SectionCard(
            icon: switch (_statementView) {
              'IS' => Icons.trending_up_rounded,
              'BS' => Icons.account_balance_rounded,
              _ => Icons.balance_rounded,
            },
            title: switch (_statementView) {
              'IS' => 'PFRS Income Statement (P&L)',
              'BS' => 'PFRS Balance Sheet',
              _ => 'PFRS General Ledger Trial Balance',
            },
            subtitle: switch (_statementView) {
              'IS' =>
                'Net Revenue: ${formatPhp(incomeStmt!.netRevenue)}  |  Net Income: ${formatPhp(incomeStmt.netIncome)}',
              'BS' =>
                'Assets: ${formatPhp(balanceSheet!.totalAssets)}  |  Liabilities + Equity: ${formatPhp(balanceSheet.totalLiabilities + balanceSheet.totalEquity)}',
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
                else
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
                  ),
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
}
