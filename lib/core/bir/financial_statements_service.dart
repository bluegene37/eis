// Gene - Dec, 25, 2026: PFRS Income Statement, Balance Sheet, and CSV/HTML exports derived from CAS 6 Books
import '../../models/ies_models.dart';
import 'cas_books_service.dart';
import 'centavo_math.dart';

String _escCsv(String v) {
  final clean = v.replaceAll('"', '').replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
  if (RegExp(r'^[=+\-@\t]').hasMatch(clean)) return "'$clean";
  return clean;
}

class FinancialLineItem {
  final String accountCode;
  final String label;
  final double amount;

  const FinancialLineItem({
    required this.accountCode,
    required this.label,
    required this.amount,
  });
}

class PfrsIncomeStatementModel {
  final String taxpayerName;
  final String periodLabel;
  final List<FinancialLineItem> revenueLines;
  final List<FinancialLineItem> contraRevenueLines;
  final List<FinancialLineItem> expenseLines;
  final double grossRevenue;
  final double totalContraRevenue;
  final double netRevenue;
  final double totalExpenses;
  final double netIncome;

  const PfrsIncomeStatementModel({
    required this.taxpayerName,
    required this.periodLabel,
    required this.revenueLines,
    required this.contraRevenueLines,
    required this.expenseLines,
    required this.grossRevenue,
    required this.totalContraRevenue,
    required this.netRevenue,
    required this.totalExpenses,
    required this.netIncome,
  });

  String toCsv() {
    final lines = <String>[
      'SECTION,ACCOUNT_CODE,ACCOUNT_NAME,AMOUNT_PHP',
      for (final l in revenueLines)
        'REVENUE,${l.accountCode},"${_escCsv(l.label)}",${l.amount.toStringAsFixed(2)}',
      for (final l in contraRevenueLines)
        'CONTRA_REVENUE,${l.accountCode},"${_escCsv(l.label)}",-${l.amount.toStringAsFixed(2)}',
      'SUBTOTAL,,"Net Revenue",${netRevenue.toStringAsFixed(2)}',
      for (final l in expenseLines)
        'EXPENSE,${l.accountCode},"${_escCsv(l.label)}",${l.amount.toStringAsFixed(2)}',
      'TOTAL,,"Net Income (Loss)",${netIncome.toStringAsFixed(2)}',
    ];
    return lines.join('\n');
  }
}

class PfrsBalanceSheetModel {
  final String taxpayerName;
  final String asOfLabel;
  final List<FinancialLineItem> assetLines;
  final List<FinancialLineItem> liabilityLines;
  final List<FinancialLineItem> equityLines;
  final double totalAssets;
  final double totalLiabilities;
  final double totalEquity;
  final bool isBalanced;

  const PfrsBalanceSheetModel({
    required this.taxpayerName,
    required this.asOfLabel,
    required this.assetLines,
    required this.liabilityLines,
    required this.equityLines,
    required this.totalAssets,
    required this.totalLiabilities,
    required this.totalEquity,
    required this.isBalanced,
  });

  String toCsv() {
    final lines = <String>[
      'SECTION,ACCOUNT_CODE,ACCOUNT_NAME,AMOUNT_PHP',
      for (final l in assetLines)
        'ASSET,${l.accountCode},"${_escCsv(l.label)}",${l.amount.toStringAsFixed(2)}',
      'TOTAL_ASSETS,,"Total Assets",${totalAssets.toStringAsFixed(2)}',
      for (final l in liabilityLines)
        'LIABILITY,${l.accountCode},"${_escCsv(l.label)}",${l.amount.toStringAsFixed(2)}',
      'TOTAL_LIABILITIES,,"Total Liabilities",${totalLiabilities.toStringAsFixed(2)}',
      for (final l in equityLines)
        'EQUITY,${l.accountCode},"${_escCsv(l.label)}",${l.amount.toStringAsFixed(2)}',
      'TOTAL_EQUITY,,"Total Equity",${totalEquity.toStringAsFixed(2)}',
      'CHECK,,"Total Liabilities + Equity",${(totalLiabilities + totalEquity).toStringAsFixed(2)}',
    ];
    return lines.join('\n');
  }
}

Map<String, ({int debit, int credit})> _aggregateCentavosFromEntries(
  Iterable<({String accountCode, double debit, double credit})> lines,
) {
  final map = <String, ({int debit, int credit})>{};
  for (final ln in lines) {
    final cur = map[ln.accountCode] ?? (debit: 0, credit: 0);
    map[ln.accountCode] = (
      debit: cur.debit + toCentavos(ln.debit),
      credit: cur.credit + toCentavos(ln.credit),
    );
  }
  return map;
}

/*
PfrsIncomeStatementModel _buildIncomeStatementFromMap(
  Map<String, ({int debit, int credit})> agg, {
  required String taxpayerName,
  String periodLabel = 'All Posted Periods',
}) {
  final revenueLines = <FinancialLineItem>[];
  final contraLines = <FinancialLineItem>[];
  final expenseLines = <FinancialLineItem>[];

  var grossRevCents = 0;
  var contraCents = 0;
  var expenseCents = 0;

  for (final acct in pfrsChartOfAccounts) {
    final val = agg[acct.code];
    if (val == null) continue;
    if (acct.category == 'REVENUE') {
      if (acct.normalBalance == 'CREDIT') {
        final bal = val.credit - val.debit;
        grossRevCents += bal;
        revenueLines.add(
          FinancialLineItem(
            accountCode: acct.code,
            label: acct.name,
            amount: fromCentavos(bal),
          ),
        );
      } else {
        final bal = val.debit - val.credit;
        contraCents += bal;
        contraLines.add(
          FinancialLineItem(
            accountCode: acct.code,
            label: acct.name,
            amount: fromCentavos(bal),
          ),
        );
      }
    } else if (acct.category == 'EXPENSE') {
      final bal = val.debit - val.credit;
      expenseCents += bal;
      expenseLines.add(
        FinancialLineItem(
          accountCode: acct.code,
          label: acct.name,
          amount: fromCentavos(bal),
        ),
      );
    }
  }

  final netRevCents = grossRevCents - contraCents;
  final netIncomeCents = netRevCents - expenseCents;

  return PfrsIncomeStatementModel(
    taxpayerName: taxpayerName,
    periodLabel: periodLabel,
    revenueLines: revenueLines,
    contraRevenueLines: contraLines,
    expenseLines: expenseLines,
    grossRevenue: fromCentavos(grossRevCents),
    totalContraRevenue: fromCentavos(contraCents),
    netRevenue: fromCentavos(netRevCents),
    totalExpenses: fromCentavos(expenseCents),
    netIncome: fromCentavos(netIncomeCents),
  );
}

PfrsBalanceSheetModel _buildBalanceSheetFromMap(
  Map<String, ({int debit, int credit})> agg, {
  required String taxpayerName,
  String asOfLabel = 'As of Current Ledger',
}) {
  final assetLines = <FinancialLineItem>[];
  final liabilityLines = <FinancialLineItem>[];
  final equityLines = <FinancialLineItem>[];

  var assetsCents = 0;
  var liabilitiesCents = 0;
  var equityCents = 0;

  for (final acct in pfrsChartOfAccounts) {
    final val = agg[acct.code];
    if (val == null) continue;
    if (acct.category == 'ASSET') {
      final bal = val.debit - val.credit;
      assetsCents += bal;
      assetLines.add(
        FinancialLineItem(
          accountCode: acct.code,
          label: acct.name,
          amount: fromCentavos(bal),
        ),
      );
    } else if (acct.category == 'LIABILITY') {
      final bal = val.credit - val.debit;
      liabilitiesCents += bal;
      liabilityLines.add(
        FinancialLineItem(
          accountCode: acct.code,
          label: acct.name,
          amount: fromCentavos(bal),
        ),
      );
    } else if (acct.category == 'EQUITY') {
      final bal = val.credit - val.debit;
      equityCents += bal;
      equityLines.add(
        FinancialLineItem(
          accountCode: acct.code,
          label: acct.name,
          amount: fromCentavos(bal),
        ),
      );
    }
  }

  // Close current period net income into Equity so Assets == Liabilities + Equity.
  final isStmt = _buildIncomeStatementFromMap(
    agg,
    taxpayerName: taxpayerName,
    periodLabel: asOfLabel,
  );
  final netIncomeCents = toCentavos(isStmt.netIncome);
  equityCents += netIncomeCents;
  equityLines.add(
    FinancialLineItem(
      accountCode: '3900',
      label: 'Current Period Net Income / (Loss)',
      amount: fromCentavos(netIncomeCents),
    ),
  );

  return PfrsBalanceSheetModel(
    taxpayerName: taxpayerName,
    asOfLabel: asOfLabel,
    assetLines: assetLines,
    liabilityLines: liabilityLines,
    equityLines: equityLines,
    totalAssets: fromCentavos(assetsCents),
    totalLiabilities: fromCentavos(liabilitiesCents),
    totalEquity: fromCentavos(equityCents),
    isBalanced: assetsCents == (liabilitiesCents + equityCents),
  );
}

PfrsIncomeStatementModel computeIncomeStatement(
  List<CasJournalEntry> entries, {
  required String taxpayerName,
  String periodLabel = 'All Posted Periods',
}) {
  final flat = entries.expand(
    (e) => e.lines.map(
      (l) => (accountCode: l.accountCode, debit: l.debit, credit: l.credit),
    ),
  );
  return _buildIncomeStatementFromMap(
    _aggregateCentavosFromEntries(flat),
    taxpayerName: taxpayerName,
    periodLabel: periodLabel,
  );
}

PfrsBalanceSheetModel computeBalanceSheet(
  List<CasJournalEntry> entries, {
  required String taxpayerName,
  String asOfLabel = 'As of Current Ledger',
}) {
  final flat = entries.expand(
    (e) => e.lines.map(
      (l) => (accountCode: l.accountCode, debit: l.debit, credit: l.credit),
    ),
  );
  return _buildBalanceSheetFromMap(
    _aggregateCentavosFromEntries(flat),
    taxpayerName: taxpayerName,
    asOfLabel: asOfLabel,
  );
}

PfrsIncomeStatementModel computeIncomeStatementFromModels(
  List<CasJournalEntryModel> entries, {
  required String taxpayerName,
  String periodLabel = 'All Posted Periods',
}) {
  final flat = entries.expand(
    (e) => e.lines.map(
      (l) => (accountCode: l.accountCode, debit: l.debit, credit: l.credit),
    ),
  );
  return _buildIncomeStatementFromMap(
    _aggregateCentavosFromEntries(flat),
    taxpayerName: taxpayerName,
    periodLabel: periodLabel,
  );
}

PfrsBalanceSheetModel computeBalanceSheetFromModels(
  List<CasJournalEntryModel> entries, {
  required String taxpayerName,
  String asOfLabel = 'As of Current Ledger',
}) {
  final flat = entries.expand(
    (e) => e.lines.map(
      (l) => (accountCode: l.accountCode, debit: l.debit, credit: l.credit),
    ),
  );
  return _buildBalanceSheetFromMap(
    _aggregateCentavosFromEntries(flat),
    taxpayerName: taxpayerName,
    asOfLabel: asOfLabel,
  );
}
*/
// Gene - Dec, 30, 2026: support custom COA accounts, closing entry exclusion on P&L, and FinancialStatementsService wrapper
PfrsIncomeStatementModel _buildIncomeStatementFromMap(
  Map<String, ({int debit, int credit})> agg, {
  required String taxpayerName,
  String periodLabel = 'All Posted Periods',
  List<ChartOfAccountItem>? customAccounts,
}) {
  final revenueLines = <FinancialLineItem>[];
  final contraLines = <FinancialLineItem>[];
  final expenseLines = <FinancialLineItem>[];

  var grossRevCents = 0;
  var contraCents = 0;
  var expenseCents = 0;

  for (final acct in mergeChartOfAccounts(customAccounts)) {
    final val = agg[acct.code];
    if (val == null) continue;
    if (acct.category == 'REVENUE') {
      if (acct.normalBalance == 'CREDIT') {
        final bal = val.credit - val.debit;
        grossRevCents += bal;
        revenueLines.add(
          FinancialLineItem(
            accountCode: acct.code,
            label: acct.name,
            amount: fromCentavos(bal),
          ),
        );
      } else {
        final bal = val.debit - val.credit;
        contraCents += bal;
        contraLines.add(
          FinancialLineItem(
            accountCode: acct.code,
            label: acct.name,
            amount: fromCentavos(bal),
          ),
        );
      }
    } else if (acct.category == 'EXPENSE') {
      final bal = val.debit - val.credit;
      expenseCents += bal;
      expenseLines.add(
        FinancialLineItem(
          accountCode: acct.code,
          label: acct.name,
          amount: fromCentavos(bal),
        ),
      );
    }
  }

  final netRevCents = grossRevCents - contraCents;
  final netIncomeCents = netRevCents - expenseCents;

  return PfrsIncomeStatementModel(
    taxpayerName: taxpayerName,
    periodLabel: periodLabel,
    revenueLines: revenueLines,
    contraRevenueLines: contraLines,
    expenseLines: expenseLines,
    grossRevenue: fromCentavos(grossRevCents),
    totalContraRevenue: fromCentavos(contraCents),
    netRevenue: fromCentavos(netRevCents),
    totalExpenses: fromCentavos(expenseCents),
    netIncome: fromCentavos(netIncomeCents),
  );
}

PfrsBalanceSheetModel _buildBalanceSheetFromMap(
  Map<String, ({int debit, int credit})> agg, {
  required String taxpayerName,
  String asOfLabel = 'As of Current Ledger',
  List<ChartOfAccountItem>? customAccounts,
}) {
  final assetLines = <FinancialLineItem>[];
  final liabilityLines = <FinancialLineItem>[];
  final equityLines = <FinancialLineItem>[];

  var assetsCents = 0;
  var liabilitiesCents = 0;
  var equityCents = 0;

  for (final acct in mergeChartOfAccounts(customAccounts)) {
    final val = agg[acct.code];
    if (val == null) continue;
    if (acct.category == 'ASSET') {
      final bal = val.debit - val.credit;
      assetsCents += bal;
      assetLines.add(
        FinancialLineItem(
          accountCode: acct.code,
          label: acct.name,
          amount: fromCentavos(bal),
        ),
      );
    } else if (acct.category == 'LIABILITY') {
      final bal = val.credit - val.debit;
      liabilitiesCents += bal;
      liabilityLines.add(
        FinancialLineItem(
          accountCode: acct.code,
          label: acct.name,
          amount: fromCentavos(bal),
        ),
      );
    } else if (acct.category == 'EQUITY') {
      final bal = val.credit - val.debit;
      equityCents += bal;
      equityLines.add(
        FinancialLineItem(
          accountCode: acct.code,
          label: acct.name,
          amount: fromCentavos(bal),
        ),
      );
    }
  }

  // Close unclosed nominal net income into Equity so Assets == Liabilities + Equity.
  final isStmt = _buildIncomeStatementFromMap(
    agg,
    taxpayerName: taxpayerName,
    periodLabel: asOfLabel,
    customAccounts: customAccounts,
  );
  final netIncomeCents = toCentavos(isStmt.netIncome);
  equityCents += netIncomeCents;
  equityLines.add(
    FinancialLineItem(
      accountCode: '3900',
      label: 'Current Period Net Income / (Loss)',
      amount: fromCentavos(netIncomeCents),
    ),
  );

  return PfrsBalanceSheetModel(
    taxpayerName: taxpayerName,
    asOfLabel: asOfLabel,
    assetLines: assetLines,
    liabilityLines: liabilityLines,
    equityLines: equityLines,
    totalAssets: fromCentavos(assetsCents),
    totalLiabilities: fromCentavos(liabilitiesCents),
    totalEquity: fromCentavos(equityCents),
    isBalanced: assetsCents == (liabilitiesCents + equityCents),
  );
}

PfrsIncomeStatementModel computeIncomeStatement(
  List<CasJournalEntry> entries, {
  required String taxpayerName,
  String periodLabel = 'All Posted Periods',
  List<ChartOfAccountItem>? customAccounts,
  bool excludeClosingEntries = true,
}) {
  final filtered = excludeClosingEntries
      ? entries.where((e) => !e.referenceNo.startsWith('CLOSE-'))
      : entries;
  final flat = filtered.expand(
    (e) => e.lines.map(
      (l) => (accountCode: l.accountCode, debit: l.debit, credit: l.credit),
    ),
  );
  return _buildIncomeStatementFromMap(
    _aggregateCentavosFromEntries(flat),
    taxpayerName: taxpayerName,
    periodLabel: periodLabel,
    customAccounts: customAccounts,
  );
}

PfrsBalanceSheetModel computeBalanceSheet(
  List<CasJournalEntry> entries, {
  required String taxpayerName,
  String asOfLabel = 'As of Current Ledger',
  String? asOfDate,
  List<ChartOfAccountItem>? customAccounts,
}) {
  final filtered = (asOfDate != null && asOfDate.isNotEmpty)
      ? entries.where((e) => e.entryDate.compareTo(asOfDate) <= 0)
      : entries;
  final flat = filtered.expand(
    (e) => e.lines.map(
      (l) => (accountCode: l.accountCode, debit: l.debit, credit: l.credit),
    ),
  );
  return _buildBalanceSheetFromMap(
    _aggregateCentavosFromEntries(flat),
    taxpayerName: taxpayerName,
    asOfLabel: asOfLabel,
    customAccounts: customAccounts,
  );
}

PfrsIncomeStatementModel computeIncomeStatementFromModels(
  List<CasJournalEntryModel> entries, {
  required String taxpayerName,
  String periodLabel = 'All Posted Periods',
  List<ChartOfAccountItem>? customAccounts,
  bool excludeClosingEntries = true,
}) {
  final filtered = excludeClosingEntries
      ? entries.where((e) => !e.referenceNo.startsWith('CLOSE-'))
      : entries;
  final flat = filtered.expand(
    (e) => e.lines.map(
      (l) => (accountCode: l.accountCode, debit: l.debit, credit: l.credit),
    ),
  );
  return _buildIncomeStatementFromMap(
    _aggregateCentavosFromEntries(flat),
    taxpayerName: taxpayerName,
    periodLabel: periodLabel,
    customAccounts: customAccounts,
  );
}

PfrsBalanceSheetModel computeBalanceSheetFromModels(
  List<CasJournalEntryModel> entries, {
  required String taxpayerName,
  String asOfLabel = 'As of Current Ledger',
  String? asOfDate,
  List<ChartOfAccountItem>? customAccounts,
}) {
  final filtered = (asOfDate != null && asOfDate.isNotEmpty)
      ? entries.where((e) => e.entryDate.compareTo(asOfDate) <= 0)
      : entries;
  final flat = filtered.expand(
    (e) => e.lines.map(
      (l) => (accountCode: l.accountCode, debit: l.debit, credit: l.credit),
    ),
  );
  return _buildBalanceSheetFromMap(
    _aggregateCentavosFromEntries(flat),
    taxpayerName: taxpayerName,
    asOfLabel: asOfLabel,
    customAccounts: customAccounts,
  );
}

class FinancialStatementsService {
  const FinancialStatementsService._();

  static PfrsIncomeStatementModel buildIncomeStatement(
    List<CasJournalEntry> entries, {
    required String taxpayerName,
    String periodLabel = 'All Posted Periods',
    List<ChartOfAccountItem>? customAccounts,
    bool excludeClosingEntries = true,
  }) =>
      computeIncomeStatement(
        entries,
        taxpayerName: taxpayerName,
        periodLabel: periodLabel,
        customAccounts: customAccounts,
        excludeClosingEntries: excludeClosingEntries,
      );

  static PfrsBalanceSheetModel buildBalanceSheet(
    List<CasJournalEntry> entries, {
    required String taxpayerName,
    String asOfLabel = 'As of Current Ledger',
    String? asOfDate,
    List<ChartOfAccountItem>? customAccounts,
  }) =>
      computeBalanceSheet(
        entries,
        taxpayerName: taxpayerName,
        asOfLabel: asOfLabel,
        asOfDate: asOfDate,
        customAccounts: customAccounts,
      );
}

String exportTrialBalanceCsv(List<TrialBalanceRow> rows) {
  final lines = <String>[
    'ACCOUNT_CODE,ACCOUNT_NAME,CATEGORY,DEBIT_PHP,CREDIT_PHP,NET_BALANCE_PHP',
    for (final r in rows)
      '${r.accountCode},"${_escCsv(r.accountName)}",${r.category},${r.debitTotal.toStringAsFixed(2)},${r.creditTotal.toStringAsFixed(2)},${r.netBalance.toStringAsFixed(2)}',
  ];
  return lines.join('\n');
}

String exportTrialBalanceModelsCsv(List<TrialBalanceRowModel> rows) {
  final lines = <String>[
    'ACCOUNT_CODE,ACCOUNT_NAME,CATEGORY,DEBIT_PHP,CREDIT_PHP,NET_BALANCE_PHP',
    for (final r in rows)
      '${r.accountCode},"${_escCsv(r.accountName)}",${r.category},${r.debitTotal.toStringAsFixed(2)},${r.creditTotal.toStringAsFixed(2)},${r.netBalance.toStringAsFixed(2)}',
  ];
  return lines.join('\n');
}

String exportJournalEntriesCsv(List<CasJournalEntry> entries) {
  final lines = <String>[
    'ENTRY_DATE,BOOK_TYPE,REFERENCE_NO,EIS_UNIQUE_ID,COUNTERPARTY,ACCOUNT_CODE,ACCOUNT_NAME,DEBIT_PHP,CREDIT_PHP,PARTICULARS',
  ];
  for (final e in entries) {
    for (final ln in e.lines) {
      lines.add(
        '${e.entryDate},${e.bookType},"${_escCsv(e.referenceNo)}","${_escCsv(e.eisUniqueId)}","${_escCsv(e.counterpartyName)}",${ln.accountCode},"${_escCsv(ln.accountName)}",${ln.debit.toStringAsFixed(2)},${ln.credit.toStringAsFixed(2)},"${_escCsv(e.particulars)}"',
      );
    }
  }
  return lines.join('\n');
}

String exportJournalEntryModelsCsv(List<CasJournalEntryModel> entries) {
  final lines = <String>[
    'ENTRY_DATE,BOOK_TYPE,REFERENCE_NO,EIS_UNIQUE_ID,COUNTERPARTY,ACCOUNT_CODE,ACCOUNT_NAME,DEBIT_PHP,CREDIT_PHP,PARTICULARS',
  ];
  for (final e in entries) {
    for (final ln in e.lines) {
      lines.add(
        '${e.entryDate},${e.bookType},"${_escCsv(e.referenceNo)}","${_escCsv(e.eisUniqueId)}","${_escCsv(e.counterpartyName)}",${ln.accountCode},"${_escCsv(ln.accountName)}",${ln.debit.toStringAsFixed(2)},${ln.credit.toStringAsFixed(2)},"${_escCsv(e.particulars)}"',
      );
    }
  }
  return lines.join('\n');
}
