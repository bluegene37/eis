// Gene - Dec, 30, 2026: invoice settlements (CRJ/CDJ), PAS 21 realized FX gain/loss, manual GJ, and AR/AP aging
import 'dart:math';

import 'bir_eis_schema.dart';
import 'cas_books_service.dart';
import 'centavo_math.dart';

const Set<String> _validPaymentMethods = {
  'CASH',
  'BANK_TRANSFER',
  'CHECK',
  'EWALLET',
};

final RegExp _isoDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

String _randomId(String prefix) {
  final rng = Random.secure();
  final hex = List.generate(
    4,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join().toUpperCase();
  return '$prefix-$hex';
}

DateTime _parseStrictIsoDate(String raw, String fieldName) {
  final trimmed = raw.trim();
  if (!_isoDatePattern.hasMatch(trimmed)) {
    throw ArgumentError('$fieldName must follow YYYY-MM-DD format.');
  }
  final parts = trimmed.split('-');
  final year = int.parse(parts[0]);
  final month = int.parse(parts[1]);
  final day = int.parse(parts[2]);
  if (month < 1 || month > 12) {
    throw ArgumentError('$fieldName has invalid month: $trimmed');
  }
  final parsed = DateTime.utc(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    throw ArgumentError('$fieldName is not a valid calendar date: $trimmed');
  }
  return parsed;
}

String _sanitizeCsvCell(String value) {
  final clean = value
      .replaceAll('"', '')
      .replaceAll(RegExp(r'[\r\n]+'), ' ')
      .trim();
  if (RegExp(r'^[=+\-@\t]').hasMatch(clean)) {
    return "'$clean";
  }
  return clean;
}

class InvoiceSettlementRecord {
  final String id;
  final String taxpayerId;
  final String invoiceId;
  final String eisUniqueId;
  final String compInvoiceId;
  final String direction; // SALES | PURCHASE
  final String settlementDate; // YYYY-MM-DD
  final double amountSettledPhp;
  final double cwt2307Amt;
  final String settlementCurrency;
  final double settlementFxRate;
  final double realizedFxVariancePhp;
  final String paymentMethod; // CASH | BANK_TRANSFER | CHECK | EWALLET
  final String referenceNo;
  final String casEntryId;
  final String createdAt;

  const InvoiceSettlementRecord({
    required this.id,
    required this.taxpayerId,
    required this.invoiceId,
    required this.eisUniqueId,
    required this.compInvoiceId,
    required this.direction,
    required this.settlementDate,
    required this.amountSettledPhp,
    this.cwt2307Amt = 0.0,
    this.settlementCurrency = 'PHP',
    this.settlementFxRate = 1.0,
    this.realizedFxVariancePhp = 0.0,
    this.paymentMethod = 'BANK_TRANSFER',
    required this.referenceNo,
    required this.casEntryId,
    required this.createdAt,
  });

  factory InvoiceSettlementRecord.fromJson(Map<String, dynamic> json) =>
      InvoiceSettlementRecord(
        id: json['id']?.toString() ?? '',
        taxpayerId: json['taxpayerId']?.toString() ?? '',
        invoiceId: json['invoiceId']?.toString() ?? '',
        eisUniqueId: json['eisUniqueId']?.toString() ?? '',
        compInvoiceId: json['compInvoiceId']?.toString() ?? '',
        direction: json['direction']?.toString() ?? 'SALES',
        settlementDate: json['settlementDate']?.toString() ?? '',
        amountSettledPhp: (json['amountSettledPhp'] as num?)?.toDouble() ?? 0.0,
        cwt2307Amt: (json['cwt2307Amt'] as num?)?.toDouble() ?? 0.0,
        settlementCurrency:
            json['settlementCurrency']?.toString() ?? 'PHP',
        settlementFxRate:
            (json['settlementFxRate'] as num?)?.toDouble() ?? 1.0,
        realizedFxVariancePhp:
            (json['realizedFxVariancePhp'] as num?)?.toDouble() ?? 0.0,
        paymentMethod: json['paymentMethod']?.toString() ?? 'BANK_TRANSFER',
        referenceNo: json['referenceNo']?.toString() ?? '',
        casEntryId: json['casEntryId']?.toString() ?? '',
        createdAt: json['createdAt']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'taxpayerId': taxpayerId,
        'invoiceId': invoiceId,
        'eisUniqueId': eisUniqueId,
        'compInvoiceId': compInvoiceId,
        'direction': direction,
        'settlementDate': settlementDate,
        'amountSettledPhp': amountSettledPhp,
        'cwt2307Amt': cwt2307Amt,
        'settlementCurrency': settlementCurrency,
        'settlementFxRate': settlementFxRate,
        'realizedFxVariancePhp': realizedFxVariancePhp,
        'paymentMethod': paymentMethod,
        'referenceNo': referenceNo,
        'casEntryId': casEntryId,
        'createdAt': createdAt,
      };
}

class ManualJournalLineInput {
  final String accountCode;
  final double debit;
  final double credit;

  const ManualJournalLineInput({
    required this.accountCode,
    this.debit = 0.0,
    this.credit = 0.0,
  });

  factory ManualJournalLineInput.fromJson(Map<String, dynamic> json) =>
      ManualJournalLineInput(
        accountCode: json['accountCode']?.toString() ?? '',
        debit: (json['debit'] as num?)?.toDouble() ?? 0.0,
        credit: (json['credit'] as num?)?.toDouble() ?? 0.0,
      );

  Map<String, dynamic> toJson() => {
        'accountCode': accountCode,
        'debit': debit,
        'credit': credit,
      };
}

class AgingInvoiceItem {
  final String invoiceId;
  final String eisUniqueId;
  final String compInvoiceId;
  final String counterpartyName;
  final String? counterpartyTin;
  final String issueDate;
  final String dueDate;
  final int daysPastDue;
  final String bucket; // CURRENT | DAYS_1_30 | DAYS_31_60 | DAYS_61_90 | DAYS_90_PLUS
  final double originalDuePhp;
  final double memoAdjustmentPhp;
  final double settledPhp;
  final double openBalancePhp;

  const AgingInvoiceItem({
    required this.invoiceId,
    required this.eisUniqueId,
    required this.compInvoiceId,
    required this.counterpartyName,
    this.counterpartyTin,
    required this.issueDate,
    required this.dueDate,
    required this.daysPastDue,
    required this.bucket,
    required this.originalDuePhp,
    required this.memoAdjustmentPhp,
    required this.settledPhp,
    required this.openBalancePhp,
  });

  factory AgingInvoiceItem.fromJson(Map<String, dynamic> json) =>
      AgingInvoiceItem(
        invoiceId: json['invoiceId']?.toString() ?? '',
        eisUniqueId: json['eisUniqueId']?.toString() ?? '',
        compInvoiceId: json['compInvoiceId']?.toString() ?? '',
        counterpartyName: json['counterpartyName']?.toString() ?? '',
        counterpartyTin: json['counterpartyTin']?.toString(),
        issueDate: json['issueDate']?.toString() ?? '',
        dueDate: json['dueDate']?.toString() ?? '',
        daysPastDue: (json['daysPastDue'] as num?)?.toInt() ?? 0,
        bucket: json['bucket']?.toString() ?? 'CURRENT',
        originalDuePhp: (json['originalDuePhp'] as num?)?.toDouble() ?? 0.0,
        memoAdjustmentPhp:
            (json['memoAdjustmentPhp'] as num?)?.toDouble() ?? 0.0,
        settledPhp: (json['settledPhp'] as num?)?.toDouble() ?? 0.0,
        openBalancePhp: (json['openBalancePhp'] as num?)?.toDouble() ?? 0.0,
      );

  Map<String, dynamic> toJson() => {
        'invoiceId': invoiceId,
        'eisUniqueId': eisUniqueId,
        'compInvoiceId': compInvoiceId,
        'counterpartyName': counterpartyName,
        'counterpartyTin': counterpartyTin,
        'issueDate': issueDate,
        'dueDate': dueDate,
        'daysPastDue': daysPastDue,
        'bucket': bucket,
        'originalDuePhp': originalDuePhp,
        'memoAdjustmentPhp': memoAdjustmentPhp,
        'settledPhp': settledPhp,
        'openBalancePhp': openBalancePhp,
      };
}

class AgingCounterpartyRow {
  final String counterpartyName;
  final String? counterpartyTin;
  final double currentAmt;
  final double days1To30Amt;
  final double days31To60Amt;
  final double days61To90Amt;
  final double days90PlusAmt;
  final double totalOpenAmt;

  const AgingCounterpartyRow({
    required this.counterpartyName,
    this.counterpartyTin,
    required this.currentAmt,
    required this.days1To30Amt,
    required this.days31To60Amt,
    required this.days61To90Amt,
    required this.days90PlusAmt,
    required this.totalOpenAmt,
  });

  factory AgingCounterpartyRow.fromJson(Map<String, dynamic> json) =>
      AgingCounterpartyRow(
        counterpartyName: json['counterpartyName']?.toString() ?? '',
        counterpartyTin: json['counterpartyTin']?.toString(),
        currentAmt: (json['currentAmt'] as num?)?.toDouble() ?? 0.0,
        days1To30Amt: (json['days1To30Amt'] as num?)?.toDouble() ?? 0.0,
        days31To60Amt: (json['days31To60Amt'] as num?)?.toDouble() ?? 0.0,
        days61To90Amt: (json['days61To90Amt'] as num?)?.toDouble() ?? 0.0,
        days90PlusAmt: (json['days90PlusAmt'] as num?)?.toDouble() ?? 0.0,
        totalOpenAmt: (json['totalOpenAmt'] as num?)?.toDouble() ?? 0.0,
      );

  Map<String, dynamic> toJson() => {
        'counterpartyName': counterpartyName,
        'counterpartyTin': counterpartyTin,
        'currentAmt': currentAmt,
        'days1To30Amt': days1To30Amt,
        'days31To60Amt': days31To60Amt,
        'days61To90Amt': days61To90Amt,
        'days90PlusAmt': days90PlusAmt,
        'totalOpenAmt': totalOpenAmt,
      };
}

class AgingReportResult {
  final String taxpayerId;
  final String direction; // SALES | PURCHASE
  final String asOfDate; // YYYY-MM-DD
  final double currentAmt;
  final double days1To30Amt;
  final double days31To60Amt;
  final double days61To90Amt;
  final double days90PlusAmt;
  final double totalOpenAmt;
  final List<AgingCounterpartyRow> counterpartyRows;
  final List<AgingInvoiceItem> items;

  const AgingReportResult({
    required this.taxpayerId,
    required this.direction,
    required this.asOfDate,
    required this.currentAmt,
    required this.days1To30Amt,
    required this.days31To60Amt,
    required this.days61To90Amt,
    required this.days90PlusAmt,
    required this.totalOpenAmt,
    required this.counterpartyRows,
    required this.items,
  });

  factory AgingReportResult.fromJson(Map<String, dynamic> json) =>
      AgingReportResult(
        taxpayerId: json['taxpayerId']?.toString() ?? '',
        direction: json['direction']?.toString() ?? 'SALES',
        asOfDate: json['asOfDate']?.toString() ?? '',
        currentAmt: (json['currentAmt'] as num?)?.toDouble() ?? 0.0,
        days1To30Amt: (json['days1To30Amt'] as num?)?.toDouble() ?? 0.0,
        days31To60Amt: (json['days31To60Amt'] as num?)?.toDouble() ?? 0.0,
        days61To90Amt: (json['days61To90Amt'] as num?)?.toDouble() ?? 0.0,
        days90PlusAmt: (json['days90PlusAmt'] as num?)?.toDouble() ?? 0.0,
        totalOpenAmt: (json['totalOpenAmt'] as num?)?.toDouble() ?? 0.0,
        counterpartyRows: ((json['counterpartyRows'] as List<dynamic>?) ??
                const [])
            .map((e) =>
                AgingCounterpartyRow.fromJson(e as Map<String, dynamic>))
            .toList(),
        items: ((json['items'] as List<dynamic>?) ?? const [])
            .map((e) => AgingInvoiceItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'taxpayerId': taxpayerId,
        'direction': direction,
        'asOfDate': asOfDate,
        'currentAmt': currentAmt,
        'days1To30Amt': days1To30Amt,
        'days31To60Amt': days31To60Amt,
        'days61To90Amt': days61To90Amt,
        'days90PlusAmt': days90PlusAmt,
        'totalOpenAmt': totalOpenAmt,
        'counterpartyRows': counterpartyRows.map((r) => r.toJson()).toList(),
        'items': items.map((i) => i.toJson()).toList(),
      };

  String toCsv() {
    final lines = <String>[
      'DIRECTION,AS_OF_DATE,COUNTERPARTY_NAME,COUNTERPARTY_TIN,COMP_INVOICE_ID,EIS_UNIQUE_ID,ISSUE_DATE,DUE_DATE,DAYS_PAST_DUE,BUCKET,ORIGINAL_DUE_PHP,MEMO_ADJUSTMENT_PHP,SETTLED_PHP,OPEN_BALANCE_PHP',
      for (final item in items)
        [
          direction,
          asOfDate,
          '"${_sanitizeCsvCell(item.counterpartyName)}"',
          item.counterpartyTin ?? '',
          '"${_sanitizeCsvCell(item.compInvoiceId)}"',
          item.eisUniqueId,
          item.issueDate,
          item.dueDate,
          item.daysPastDue,
          item.bucket,
          item.originalDuePhp.toStringAsFixed(2),
          item.memoAdjustmentPhp.toStringAsFixed(2),
          item.settledPhp.toStringAsFixed(2),
          item.openBalancePhp.toStringAsFixed(2),
        ].join(','),
    ];
    return lines.join('\n');
  }
}

class SettlementAgingService {
  const SettlementAgingService._();

  static int _memoDeltaCents(
    StoredInvoiceRecord invoice,
    List<StoredInvoiceRecord> allInvoices,
  ) {
    var delta = 0;
    final eisId = invoice.payload.eisUniqueId;
    for (final memo in allInvoices) {
      if (memo.status == 'REJECTED') continue;
      if (memo.payload.refEisUniqueId != eisId) continue;
      final amtCents = toCentavos(memo.payload.summary.totalAmountDue);
      if (memo.payload.docType == '03') {
        delta -= amtCents;
      } else if (memo.payload.docType == '04') {
        delta += amtCents;
      }
    }
    return delta;
  }

  static int computeOpenBalanceCents(
    StoredInvoiceRecord invoice,
    List<StoredInvoiceRecord> allInvoices,
  ) {
    if (invoice.status == 'REJECTED' ||
        invoice.payload.docType == '03' ||
        invoice.payload.docType == '04') {
      return 0;
    }
    final baseCents = toCentavos(invoice.payload.summary.totalAmountDue);
    final adjustedDueCents =
        (baseCents + _memoDeltaCents(invoice, allInvoices)).clamp(0, 1 << 60);
    final paidCents = toCentavos(invoice.amountPaid);
    final openCents = adjustedDueCents - paidCents;
    return openCents > 0 ? openCents : 0;
  }

  static ({
    InvoiceSettlementRecord settlement,
    CasJournalEntry journalEntry,
    StoredInvoiceRecord updatedInvoice,
  }) createSettlement({
    required StoredInvoiceRecord invoice,
    required List<StoredInvoiceRecord> allInvoices,
    required String settlementDate,
    required double amountSettledPhp,
    double cwt2307Amt = 0.0,
    String settlementCurrency = 'PHP',
    double settlementFxRate = 1.0,
    double? arClearedPhp,
    String paymentMethod = 'BANK_TRANSFER',
    String referenceNo = '',
    List<ChartOfAccountItem>? customAccounts,
  }) {
    if (invoice.status == 'REJECTED') {
      throw ArgumentError('Cannot settle a REJECTED invoice.');
    }
    if (invoice.payload.docType == '03' || invoice.payload.docType == '04') {
      throw ArgumentError('Cannot settle a Credit or Debit Memo directly.');
    }
    _parseStrictIsoDate(settlementDate, 'settlementDate');

    if (amountSettledPhp.isNaN ||
        amountSettledPhp.isInfinite ||
        amountSettledPhp < 0) {
      throw ArgumentError('amountSettledPhp must be non-negative.');
    }
    if (cwt2307Amt.isNaN || cwt2307Amt.isInfinite || cwt2307Amt < 0) {
      throw ArgumentError('cwt2307Amt must be non-negative.');
    }
    if (settlementFxRate.isNaN ||
        settlementFxRate.isInfinite ||
        settlementFxRate <= 0) {
      throw ArgumentError('settlementFxRate must be greater than zero.');
    }

    final normMethod = paymentMethod.trim().toUpperCase();
    if (!_validPaymentMethods.contains(normMethod)) {
      throw ArgumentError('Unsupported paymentMethod: $paymentMethod');
    }

    final cashPhpCents = toCentavos(amountSettledPhp);
    final cwtCents = toCentavos(cwt2307Amt);
    if (invoice.direction == 'PURCHASE' && cwtCents > 0) {
      throw ArgumentError(
        'cwt2307Amt is only supported for SALES collections.',
      );
    }

    final openCents = computeOpenBalanceCents(invoice, allInvoices);
    if (openCents <= 0) {
      throw ArgumentError(
        'Invoice ${invoice.id} has no remaining open balance.',
      );
    }

    final normCurrency = settlementCurrency.trim().toUpperCase();
    final isForeignInvoice = invoice.payload.curCd != 'PHP' &&
        invoice.payload.fxRate > 0 &&
        (settlementFxRate - invoice.payload.fxRate).abs() > 1e-9;

    final int arOrApClearedCents;
    if (arClearedPhp != null) {
      arOrApClearedCents = toCentavos(arClearedPhp);
    } else if (isForeignInvoice ||
        (invoice.payload.curCd != 'PHP' &&
            normCurrency == invoice.payload.curCd &&
            settlementFxRate > 0)) {
      final rawCleared =
          roundHalfAwayFromZero((cashPhpCents / settlementFxRate) * invoice.payload.fxRate) +
              cwtCents;
      // Allow up to 2 centavos of FX division rounding before rejecting overpayment.
      if (rawCleared > openCents && rawCleared - openCents <= 2) {
        arOrApClearedCents = openCents;
      } else {
        arOrApClearedCents = rawCleared;
      }
    } else {
      arOrApClearedCents = cashPhpCents + cwtCents;
    }

    if (arOrApClearedCents <= 0) {
      throw ArgumentError('Settlement amount must be greater than zero.');
    }
    if (arOrApClearedCents > openCents) {
      throw ArgumentError(
        'Settlement (${fromCentavos(arOrApClearedCents).toStringAsFixed(2)}) exceeds open balance (${fromCentavos(openCents).toStringAsFixed(2)}).',
      );
    }

    final coaMap = {
      for (final a in mergeChartOfAccounts(customAccounts)) a.code: a,
    };
    JournalLine line(String code, int drCents, int crCents) {
      final acct = coaMap[code];
      return JournalLine(
        accountCode: code,
        accountName: acct?.name ?? 'Account $code',
        debit: fromCentavos(drCents),
        credit: fromCentavos(crCents),
      );
    }

    final lines = <JournalLine>[];
    final int fxVarianceCents;
    final String bookType;
    final String counterpartyName;
    final String? counterpartyTin;
    final String defaultRef;

    if (invoice.direction == 'SALES') {
      bookType = 'CRJ';
      counterpartyName = invoice.payload.buyer.regNm;
      counterpartyTin = invoice.payload.buyer.tin;
      defaultRef = 'OR-${invoice.payload.compInvoiceId}';
      fxVarianceCents = (cashPhpCents + cwtCents) - arOrApClearedCents;

      if (cashPhpCents > 0) lines.add(line('1010', cashPhpCents, 0));
      if (cwtCents > 0) lines.add(line('1150', cwtCents, 0));
      if (fxVarianceCents < 0) lines.add(line('6090', -fxVarianceCents, 0));
      lines.add(line('1110', 0, arOrApClearedCents));
      if (fxVarianceCents > 0) lines.add(line('4090', 0, fxVarianceCents));
    } else {
      bookType = 'CDJ';
      counterpartyName = invoice.payload.seller.regNm;
      counterpartyTin = invoice.payload.seller.tin;
      defaultRef = 'PV-${invoice.payload.compInvoiceId}';
      fxVarianceCents = arOrApClearedCents - cashPhpCents;

      lines.add(line('2010', arOrApClearedCents, 0));
      if (fxVarianceCents < 0) lines.add(line('6090', -fxVarianceCents, 0));
      if (cashPhpCents > 0) lines.add(line('1010', 0, cashPhpCents));
      if (fxVarianceCents > 0) lines.add(line('4090', 0, fxVarianceCents));
    }

    final totalDrCents =
        lines.fold<int>(0, (acc, ln) => acc + toCentavos(ln.debit));
    final totalCrCents =
        lines.fold<int>(0, (acc, ln) => acc + toCentavos(ln.credit));
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final ref = referenceNo.trim().isNotEmpty ? referenceNo.trim() : defaultRef;

    final entry = CasJournalEntry(
      id: _randomId('JE'),
      taxpayerId: invoice.taxpayerId,
      branchCd: invoice.branchCd,
      bookType: bookType,
      entryDate: settlementDate.trim(),
      referenceNo: ref,
      eisUniqueId: invoice.payload.eisUniqueId,
      counterpartyName: counterpartyName,
      counterpartyTin: counterpartyTin,
      particulars:
          '${invoice.direction == 'SALES' ? 'Collection' : 'Disbursement'} ($normMethod) for ${invoice.payload.compInvoiceId}',
      lines: lines,
      totalDebit: fromCentavos(totalDrCents),
      totalCredit: fromCentavos(totalCrCents),
      createdAt: nowIso,
    );

    final settlement = InvoiceSettlementRecord(
      id: _randomId('STL'),
      taxpayerId: invoice.taxpayerId,
      invoiceId: invoice.id,
      eisUniqueId: invoice.payload.eisUniqueId,
      compInvoiceId: invoice.payload.compInvoiceId,
      direction: invoice.direction,
      settlementDate: settlementDate.trim(),
      amountSettledPhp: fromCentavos(cashPhpCents),
      cwt2307Amt: fromCentavos(cwtCents),
      settlementCurrency: normCurrency,
      settlementFxRate: settlementFxRate,
      realizedFxVariancePhp: fromCentavos(fxVarianceCents),
      paymentMethod: normMethod,
      referenceNo: ref,
      casEntryId: entry.id,
      createdAt: nowIso,
    );

    final baseCents = toCentavos(invoice.payload.summary.totalAmountDue);
    final adjustedDueCents =
        (baseCents + _memoDeltaCents(invoice, allInvoices)).clamp(0, 1 << 60);
    final nextPaidCents = toCentavos(invoice.amountPaid) + arOrApClearedCents;
    final nextStatus = nextPaidCents >= adjustedDueCents ? 'PAID' : 'PARTIAL';

    final updatedInvoice = invoice.copyWithPayment(
      amountPaid: fromCentavos(nextPaidCents),
      paymentStatus: nextStatus,
    );

    return (
      settlement: settlement,
      journalEntry: entry,
      updatedInvoice: updatedInvoice,
    );
  }

  static CasJournalEntry createManualJournalEntry({
    required String taxpayerId,
    String branchCd = '0000',
    required String entryDate,
    required String referenceNo,
    required String particulars,
    String counterpartyName = 'Internal Adjustment',
    String? counterpartyTin,
    required List<ManualJournalLineInput> lines,
    List<ChartOfAccountItem>? customAccounts,
  }) {
    _parseStrictIsoDate(entryDate, 'entryDate');
    if (referenceNo.trim().isEmpty) {
      throw ArgumentError('referenceNo is required.');
    }
    // Gene - Dec, 30, 2026: reserve CLOSE- prefix for automated period closing entries
    if (referenceNo.trim().toUpperCase().startsWith('CLOSE-')) {
      throw ArgumentError(
        'Reference numbers starting with CLOSE- are reserved for automated fiscal period closing entries.',
      );
    }
    if (particulars.trim().isEmpty) {
      throw ArgumentError('particulars is required.');
    }
    if (lines.length < 2) {
      throw ArgumentError('Manual journal entry requires at least 2 lines.');
    }

    final coaMap = {
      for (final a in mergeChartOfAccounts(customAccounts))
        a.code.toUpperCase(): a,
    };

    final builtLines = <JournalLine>[];
    var totalDebitCents = 0;
    var totalCreditCents = 0;

    for (final raw in lines) {
      final code = raw.accountCode.trim().toUpperCase();
      final acct = coaMap[code];
      if (acct == null) {
        throw ArgumentError('Unknown chart of account code: $code');
      }
      if (raw.debit.isNaN ||
          raw.debit.isInfinite ||
          raw.credit.isNaN ||
          raw.credit.isInfinite ||
          raw.debit < 0 ||
          raw.credit < 0) {
        throw ArgumentError(
          'Negative or invalid debit/credit on account $code.',
        );
      }
      final drCents = toCentavos(raw.debit);
      final crCents = toCentavos(raw.credit);
      if (drCents > 0 && crCents > 0) {
        throw ArgumentError(
          'Journal line $code cannot have both debit and credit amounts.',
        );
      }
      if (drCents == 0 && crCents == 0) {
        throw ArgumentError(
          'Journal line $code must have a non-zero debit or credit.',
        );
      }
      totalDebitCents += drCents;
      totalCreditCents += crCents;
      builtLines.add(
        JournalLine(
          accountCode: acct.code,
          accountName: acct.name,
          debit: fromCentavos(drCents),
          credit: fromCentavos(crCents),
        ),
      );
    }

    if (totalDebitCents <= 0 || totalDebitCents != totalCreditCents) {
      throw ArgumentError(
        'Manual journal entry must balance (Debits ${fromCentavos(totalDebitCents).toStringAsFixed(2)} != Credits ${fromCentavos(totalCreditCents).toStringAsFixed(2)}).',
      );
    }

    return CasJournalEntry(
      id: _randomId('JE'),
      taxpayerId: taxpayerId,
      branchCd: normalizeBranchCd(branchCd),
      bookType: 'GJ',
      entryDate: entryDate.trim(),
      referenceNo: referenceNo.trim(),
      eisUniqueId: '',
      counterpartyName: counterpartyName.trim().isEmpty
          ? 'Internal Adjustment'
          : counterpartyName.trim(),
      counterpartyTin: counterpartyTin,
      particulars: particulars.trim(),
      lines: builtLines,
      totalDebit: fromCentavos(totalDebitCents),
      totalCredit: fromCentavos(totalCreditCents),
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );
  }

  static String _agingBucket(int daysPastDue) {
    if (daysPastDue <= 0) return 'CURRENT';
    if (daysPastDue <= 30) return 'DAYS_1_30';
    if (daysPastDue <= 60) return 'DAYS_31_60';
    if (daysPastDue <= 90) return 'DAYS_61_90';
    return 'DAYS_90_PLUS';
  }

  static AgingReportResult buildAgingReport({
    required String taxpayerId,
    required List<StoredInvoiceRecord> invoices,
    String direction = 'SALES',
    String? asOfDate,
  }) {
    final normDir = direction.trim().toUpperCase();
    if (normDir != 'SALES' && normDir != 'PURCHASE') {
      throw ArgumentError('direction must be SALES or PURCHASE.');
    }
    final nowUtc = DateTime.now().toUtc();
    final effectiveAsOf = (asOfDate != null && asOfDate.trim().isNotEmpty)
        ? asOfDate.trim()
        : '${nowUtc.year.toString().padLeft(4, '0')}-${nowUtc.month.toString().padLeft(2, '0')}-${nowUtc.day.toString().padLeft(2, '0')}';
    final asOfDt = _parseStrictIsoDate(effectiveAsOf, 'asOfDate');

    var totalCurrent = 0;
    var total1To30 = 0;
    var total31To60 = 0;
    var total61To90 = 0;
    var total90Plus = 0;

    final items = <AgingInvoiceItem>[];
    final byCounterparty = <String, ({
      String name,
      String? tin,
      int current,
      int d1To30,
      int d31To60,
      int d61To90,
      int d90Plus,
    })>{};

    for (final inv in invoices) {
      if (inv.taxpayerId != taxpayerId) continue;
      if (inv.direction != normDir) continue;
      if (inv.status == 'REJECTED') continue;
      if (inv.payload.docType != '01' && inv.payload.docType != '02') continue;

      final issueDate = inv.payload.issueDtm.length >= 10
          ? inv.payload.issueDtm.substring(0, 10)
          : effectiveAsOf;
      final issueDt = _parseStrictIsoDate(issueDate, 'issueDate');
      if (issueDt.isAfter(asOfDt)) continue;

      final openCents = computeOpenBalanceCents(inv, invoices);
      if (openCents <= 0) continue;

      final effectiveDueDate =
          _isoDatePattern.hasMatch(inv.dueDate) ? inv.dueDate : issueDate;
      final dueDt = _parseStrictIsoDate(effectiveDueDate, 'dueDate');
      final daysPastDue = asOfDt.difference(dueDt).inDays;
      final bucket = _agingBucket(daysPastDue);

      final cpName = normDir == 'SALES'
          ? inv.payload.buyer.regNm
          : inv.payload.seller.regNm;
      final cpTin =
          normDir == 'SALES' ? inv.payload.buyer.tin : inv.payload.seller.tin;

      final origDueCents = toCentavos(inv.payload.summary.totalAmountDue);
      final memoCents = _memoDeltaCents(inv, invoices);
      final settledCents = toCentavos(inv.amountPaid);

      items.add(
        AgingInvoiceItem(
          invoiceId: inv.id,
          eisUniqueId: inv.payload.eisUniqueId,
          compInvoiceId: inv.payload.compInvoiceId,
          counterpartyName: cpName,
          counterpartyTin: cpTin,
          issueDate: issueDate,
          dueDate: effectiveDueDate,
          daysPastDue: daysPastDue,
          bucket: bucket,
          originalDuePhp: fromCentavos(origDueCents),
          memoAdjustmentPhp: fromCentavos(memoCents),
          settledPhp: fromCentavos(settledCents),
          openBalancePhp: fromCentavos(openCents),
        ),
      );

      switch (bucket) {
        case 'CURRENT':
          totalCurrent += openCents;
          break;
        case 'DAYS_1_30':
          total1To30 += openCents;
          break;
        case 'DAYS_31_60':
          total31To60 += openCents;
          break;
        case 'DAYS_61_90':
          total61To90 += openCents;
          break;
        default:
          total90Plus += openCents;
          break;
      }

      final cpKey = '${cpTin ?? ''}|${cpName.trim().toUpperCase()}';
      final prev = byCounterparty[cpKey] ??
          (
            name: cpName,
            tin: cpTin,
            current: 0,
            d1To30: 0,
            d31To60: 0,
            d61To90: 0,
            d90Plus: 0,
          );
      byCounterparty[cpKey] = (
        name: prev.name,
        tin: prev.tin,
        current: prev.current + (bucket == 'CURRENT' ? openCents : 0),
        d1To30: prev.d1To30 + (bucket == 'DAYS_1_30' ? openCents : 0),
        d31To60: prev.d31To60 + (bucket == 'DAYS_31_60' ? openCents : 0),
        d61To90: prev.d61To90 + (bucket == 'DAYS_61_90' ? openCents : 0),
        d90Plus: prev.d90Plus + (bucket == 'DAYS_90_PLUS' ? openCents : 0),
      );
    }

    items.sort((a, b) {
      final byDays = b.daysPastDue.compareTo(a.daysPastDue);
      return byDays != 0
          ? byDays
          : b.openBalancePhp.compareTo(a.openBalancePhp);
    });

    final counterpartyRows = byCounterparty.values.map((v) {
      final totalCents =
          v.current + v.d1To30 + v.d31To60 + v.d61To90 + v.d90Plus;
      return AgingCounterpartyRow(
        counterpartyName: v.name,
        counterpartyTin: v.tin,
        currentAmt: fromCentavos(v.current),
        days1To30Amt: fromCentavos(v.d1To30),
        days31To60Amt: fromCentavos(v.d31To60),
        days61To90Amt: fromCentavos(v.d61To90),
        days90PlusAmt: fromCentavos(v.d90Plus),
        totalOpenAmt: fromCentavos(totalCents),
      );
    }).toList()
      ..sort((a, b) {
        final byTotal = b.totalOpenAmt.compareTo(a.totalOpenAmt);
        return byTotal != 0
            ? byTotal
            : a.counterpartyName.compareTo(b.counterpartyName);
      });

    final totalOpenCents =
        totalCurrent + total1To30 + total31To60 + total61To90 + total90Plus;

    return AgingReportResult(
      taxpayerId: taxpayerId,
      direction: normDir,
      asOfDate: effectiveAsOf,
      currentAmt: fromCentavos(totalCurrent),
      days1To30Amt: fromCentavos(total1To30),
      days31To60Amt: fromCentavos(total31To60),
      days61To90Amt: fromCentavos(total61To90),
      days90PlusAmt: fromCentavos(total90Plus),
      totalOpenAmt: fromCentavos(totalOpenCents),
      counterpartyRows: counterpartyRows,
      items: items,
    );
  }
}
