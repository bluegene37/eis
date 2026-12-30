// Gene - Dec, 30, 2026: custom COA validation, fiscal period locks, and nominal closing to 3020
import 'dart:math';

import 'bir_eis_schema.dart';
import 'cas_books_service.dart';
import 'centavo_math.dart';

const Set<String> _validAccountCategories = {
  'ASSET',
  'LIABILITY',
  'EQUITY',
  'REVENUE',
  'EXPENSE',
};

final RegExp _accountCodePattern = RegExp(r'^[A-Z0-9-]{4,8}$');
final RegExp _periodYmPattern = RegExp(r'^\d{4}-(0[1-9]|1[0-2])$');

String _randomLockId() {
  final rng = Random.secure();
  final hex = List.generate(
    4,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join().toUpperCase();
  return 'LOCK-$hex';
}

String _randomCloseJeId() {
  final rng = Random.secure();
  final hex = List.generate(
    4,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join().toUpperCase();
  return 'JE-$hex';
}

class FiscalPeriodLockRecord {
  final String id;
  final String taxpayerId;
  final String periodYm; // YYYY-MM
  final bool isLocked;
  final String? closingEntryId;
  final double netIncomeTransferred;
  final String lockedAt;
  final String lockedBy;
  final String? unlockedAt;
  final String? unlockedBy;

  const FiscalPeriodLockRecord({
    required this.id,
    required this.taxpayerId,
    required this.periodYm,
    required this.isLocked,
    this.closingEntryId,
    required this.netIncomeTransferred,
    required this.lockedAt,
    required this.lockedBy,
    this.unlockedAt,
    this.unlockedBy,
  });

  FiscalPeriodLockRecord copyWith({
    bool? isLocked,
    String? closingEntryId,
    double? netIncomeTransferred,
    String? lockedAt,
    String? lockedBy,
    String? unlockedAt,
    String? unlockedBy,
  }) {
    return FiscalPeriodLockRecord(
      id: id,
      taxpayerId: taxpayerId,
      periodYm: periodYm,
      isLocked: isLocked ?? this.isLocked,
      closingEntryId: closingEntryId ?? this.closingEntryId,
      netIncomeTransferred: netIncomeTransferred ?? this.netIncomeTransferred,
      lockedAt: lockedAt ?? this.lockedAt,
      lockedBy: lockedBy ?? this.lockedBy,
      unlockedAt: unlockedAt ?? this.unlockedAt,
      unlockedBy: unlockedBy ?? this.unlockedBy,
    );
  }

  factory FiscalPeriodLockRecord.fromJson(Map<String, dynamic> json) =>
      FiscalPeriodLockRecord(
        id: json['id']?.toString() ?? '',
        taxpayerId: json['taxpayerId']?.toString() ?? '',
        periodYm: json['periodYm']?.toString() ?? '',
        isLocked: json['isLocked'] == true,
        closingEntryId: json['closingEntryId']?.toString(),
        netIncomeTransferred:
            (json['netIncomeTransferred'] as num?)?.toDouble() ?? 0.0,
        lockedAt: json['lockedAt']?.toString() ?? '',
        lockedBy: json['lockedBy']?.toString() ?? '',
        unlockedAt: json['unlockedAt']?.toString(),
        unlockedBy: json['unlockedBy']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'taxpayerId': taxpayerId,
        'periodYm': periodYm,
        'isLocked': isLocked,
        'closingEntryId': closingEntryId,
        'netIncomeTransferred': netIncomeTransferred,
        'lockedAt': lockedAt,
        'lockedBy': lockedBy,
        'unlockedAt': unlockedAt,
        'unlockedBy': unlockedBy,
      };
}

class PeriodCloseCoaService {
  const PeriodCloseCoaService._();

  static List<ChartOfAccountItem> mergeAccounts(
    List<ChartOfAccountItem> customAccounts,
  ) {
    final systemCodes = {for (final a in pfrsChartOfAccounts) a.code};
    final customByCode = <String, ChartOfAccountItem>{};
    for (final c in customAccounts) {
      final code = c.code.trim().toUpperCase();
      if (code.isNotEmpty && !systemCodes.contains(code)) {
        customByCode[code] = ChartOfAccountItem(
          code: code,
          name: c.name,
          category: c.category,
          normalBalance: c.normalBalance,
          isSystem: false,
        );
      }
    }
    final extras = customByCode.values.toList()
      ..sort((a, b) => a.code.compareTo(b.code));
    return [...pfrsChartOfAccounts, ...extras];
  }

  static ChartOfAccountItem validateCustomAccount({
    required String code,
    required String name,
    required String category,
    String? normalBalance,
  }) {
    final normCode = code.trim().toUpperCase();
    if (!_accountCodePattern.hasMatch(normCode)) {
      throw ArgumentError(
        'Account code "$code" must be 4-8 alphanumeric/hyphen characters.',
      );
    }
    if (pfrsChartOfAccounts.any((a) => a.code == normCode)) {
      throw ArgumentError(
        'Cannot override built-in PFRS control account $normCode',
      );
    }
    final normName = name.trim();
    if (normName.isEmpty) {
      throw ArgumentError('Account name is required.');
    }
    final normCategory = category.trim().toUpperCase();
    if (!_validAccountCategories.contains(normCategory)) {
      throw ArgumentError('Invalid account category: $category');
    }

    final defaultNormal =
        (normCategory == 'ASSET' || normCategory == 'EXPENSE')
            ? 'DEBIT'
            : 'CREDIT';
    final resolvedNormal = (normalBalance != null && normalBalance.trim().isNotEmpty)
        ? normalBalance.trim().toUpperCase()
        : defaultNormal;
    if (resolvedNormal != 'DEBIT' && resolvedNormal != 'CREDIT') {
      throw ArgumentError('normalBalance must be DEBIT or CREDIT.');
    }

    return ChartOfAccountItem(
      code: normCode,
      name: normName,
      category: normCategory,
      normalBalance: resolvedNormal,
      isSystem: false,
    );
  }

  static void assertPeriodUnlocked({
    required String taxpayerId,
    required String dateOrDtm,
    required List<FiscalPeriodLockRecord> locks,
  }) {
    final trimmed = dateOrDtm.trim();
    if (trimmed.length < 7) return;
    final ym = trimmed.substring(0, 7);
    final locked = locks.any(
      (l) => l.taxpayerId == taxpayerId && l.periodYm == ym && l.isLocked,
    );
    if (locked) {
      throw StateError(
        'PERIOD_LOCKED: Fiscal period $ym is closed and locked for taxpayer $taxpayerId.',
      );
    }
  }

  static ({FiscalPeriodLockRecord lock, CasJournalEntry? closingEntry})
      closePeriod({
    required String taxpayerId,
    required String periodYm,
    required List<CasJournalEntry> journalEntries,
    required List<FiscalPeriodLockRecord> existingLocks,
    List<ChartOfAccountItem> customAccounts = const [],
    String actor = 'accountant',
    String branchCd = '0000',
  }) {
    final normYm = periodYm.trim();
    if (!_periodYmPattern.hasMatch(normYm)) {
      throw ArgumentError('periodYm must follow YYYY-MM format.');
    }
    final alreadyLocked = existingLocks.any(
      (l) => l.taxpayerId == taxpayerId && l.periodYm == normYm && l.isLocked,
    );
    if (alreadyLocked) {
      throw StateError(
        'PERIOD_LOCKED: Fiscal period $normYm is already locked.',
      );
    }

    final mergedCoa = mergeAccounts(customAccounts);
    final coaMap = {for (final a in mergedCoa) a.code: a};

    // Sum credit minus debit cents per nominal (REVENUE / EXPENSE) account.
    final netCreditCents = <String, int>{};
    for (final entry in journalEntries) {
      if (entry.taxpayerId != taxpayerId) continue;
      if (!entry.entryDate.startsWith(normYm)) continue;
      if (entry.referenceNo.startsWith('CLOSE-')) continue;

      for (final ln in entry.lines) {
        final acct = coaMap[ln.accountCode];
        if (acct == null) continue;
        if (acct.category != 'REVENUE' && acct.category != 'EXPENSE') continue;
        final delta = toCentavos(ln.credit) - toCentavos(ln.debit);
        netCreditCents[acct.code] = (netCreditCents[acct.code] ?? 0) + delta;
      }
    }

    final closingLines = <JournalLine>[];
    var netIncomeCents = 0;
    for (final acct in mergedCoa) {
      if (acct.category != 'REVENUE' && acct.category != 'EXPENSE') continue;
      final balCents = netCreditCents[acct.code] ?? 0;
      if (balCents == 0) continue;
      netIncomeCents += balCents;
      if (balCents > 0) {
        closingLines.add(
          JournalLine(
            accountCode: acct.code,
            accountName: acct.name,
            debit: fromCentavos(balCents),
            credit: 0.0,
          ),
        );
      } else {
        closingLines.add(
          JournalLine(
            accountCode: acct.code,
            accountName: acct.name,
            debit: 0.0,
            credit: fromCentavos(-balCents),
          ),
        );
      }
    }

    final nowIso = DateTime.now().toUtc().toIso8601String();
    CasJournalEntry? closingEntry;

    if (closingLines.isNotEmpty) {
      final retainedAcct = coaMap['3020'];
      if (netIncomeCents > 0) {
        closingLines.add(
          JournalLine(
            accountCode: '3020',
            accountName: retainedAcct?.name ?? 'Retained Earnings',
            debit: 0.0,
            credit: fromCentavos(netIncomeCents),
          ),
        );
      } else if (netIncomeCents < 0) {
        closingLines.add(
          JournalLine(
            accountCode: '3020',
            accountName: retainedAcct?.name ?? 'Retained Earnings',
            debit: fromCentavos(-netIncomeCents),
            credit: 0.0,
          ),
        );
      }

      final parts = normYm.split('-');
      final year = int.parse(parts[0]);
      final month = int.parse(parts[1]);
      final lastDay = DateTime.utc(year, month + 1, 0);
      final entryDate =
          '${lastDay.year.toString().padLeft(4, '0')}-${lastDay.month.toString().padLeft(2, '0')}-${lastDay.day.toString().padLeft(2, '0')}';

      final totalDrCents =
          closingLines.fold<int>(0, (acc, l) => acc + toCentavos(l.debit));
      final totalCrCents =
          closingLines.fold<int>(0, (acc, l) => acc + toCentavos(l.credit));

      closingEntry = CasJournalEntry(
        id: _randomCloseJeId(),
        taxpayerId: taxpayerId,
        branchCd: normalizeBranchCd(branchCd),
        bookType: 'GJ',
        entryDate: entryDate,
        referenceNo: 'CLOSE-$normYm',
        eisUniqueId: 'CLOSE-$normYm',
        counterpartyName: 'Fiscal Period Close',
        particulars: 'Close $normYm nominal accounts to Retained Earnings',
        lines: closingLines,
        totalDebit: fromCentavos(totalDrCents),
        totalCredit: fromCentavos(totalCrCents),
        createdAt: nowIso,
      );
    }

    final lock = FiscalPeriodLockRecord(
      id: _randomLockId(),
      taxpayerId: taxpayerId,
      periodYm: normYm,
      isLocked: true,
      closingEntryId: closingEntry?.id,
      netIncomeTransferred: fromCentavos(netIncomeCents),
      lockedAt: nowIso,
      lockedBy: actor,
    );

    return (lock: lock, closingEntry: closingEntry);
  }
}
