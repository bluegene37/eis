// Gene - Dec, 30, 2026: custom COA validation, fiscal period close to 3020, and dynamic PFRS statements
import {
  type CasJournalEntryDraft,
  type ChartOfAccountItem,
  type JournalLineDraft,
  mergeCoaList,
  pfrsChartOfAccounts,
} from './cas_books.ts';
import { fromCentavos, toCentavos } from './centavo_math.ts';

const VALID_CATEGORIES = new Set([
  'ASSET',
  'LIABILITY',
  'EQUITY',
  'REVENUE',
  'EXPENSE',
]);
const ACCOUNT_CODE_RE = /^[A-Z0-9-]{4,8}$/;
const PERIOD_YM_RE = /^\d{4}-(0[1-9]|1[0-2])$/;

export interface FiscalPeriodLockDraft {
  taxpayerId: string;
  periodYm: string;
  isLocked: boolean;
  netIncomeTransferred: number;
}

export function mergeChartOfAccounts(
  customAccounts?: ChartOfAccountItem[] | null,
): ChartOfAccountItem[] {
  return mergeCoaList(customAccounts);
}

export function validateCustomAccount(params: {
  code: string;
  name: string;
  category: string;
  normalBalance?: string | null;
}): ChartOfAccountItem {
  const normCode = String(params.code ?? '').trim().toUpperCase();
  if (!ACCOUNT_CODE_RE.test(normCode)) {
    throw new Error(
      `Account code "${params.code}" must be 4-8 alphanumeric/hyphen characters.`,
    );
  }
  if (pfrsChartOfAccounts.some((a) => a.code === normCode)) {
    throw new Error(
      `Cannot override built-in PFRS control account ${normCode}`,
    );
  }
  const normName = String(params.name ?? '').trim();
  if (!normName) {
    throw new Error('Account name is required.');
  }
  const normCategory = String(params.category ?? '').trim().toUpperCase();
  if (!VALID_CATEGORIES.has(normCategory)) {
    throw new Error(`Invalid account category: ${params.category}`);
  }
  const defaultNormal =
    normCategory === 'ASSET' || normCategory === 'EXPENSE'
      ? 'DEBIT'
      : 'CREDIT';
  const resolvedNormal =
    params.normalBalance && params.normalBalance.trim().length > 0
      ? params.normalBalance.trim().toUpperCase()
      : defaultNormal;
  if (resolvedNormal !== 'DEBIT' && resolvedNormal !== 'CREDIT') {
    throw new Error('normalBalance must be DEBIT or CREDIT.');
  }

  return {
    code: normCode,
    name: normName,
    category: normCategory,
    normalBalance: resolvedNormal,
    isSystem: false,
  };
}

export function buildPeriodClosingEntry(params: {
  taxpayerId: string;
  periodYm: string;
  journalEntries: Array<
    CasJournalEntryDraft & { taxpayerId?: string }
  >;
  existingLocks: Array<{
    taxpayerId: string;
    periodYm: string;
    isLocked: boolean;
  }>;
  customAccounts?: ChartOfAccountItem[] | null;
}): { lock: FiscalPeriodLockDraft; closingEntry: CasJournalEntryDraft | null } {
  const normYm = params.periodYm.trim();
  if (!PERIOD_YM_RE.test(normYm)) {
    throw new Error('periodYm must follow YYYY-MM format.');
  }
  const alreadyLocked = params.existingLocks.some(
    (l) => l.taxpayerId === params.taxpayerId && l.periodYm === normYm && l.isLocked,
  );
  if (alreadyLocked) {
    throw new Error(`PERIOD_LOCKED: Fiscal period ${normYm} is already locked.`);
  }

  const mergedCoa = mergeChartOfAccounts(params.customAccounts);
  const coaMap = new Map(mergedCoa.map((a) => [a.code, a]));

  const netCreditCents = new Map<string, number>();
  for (const entry of params.journalEntries) {
    if (entry.taxpayerId && entry.taxpayerId !== params.taxpayerId) continue;
    if (!entry.entryDate.startsWith(normYm)) continue;
    if (entry.referenceNo.startsWith('CLOSE-')) continue;

    for (const ln of entry.lines) {
      const acct = coaMap.get(ln.accountCode);
      if (!acct) continue;
      if (acct.category !== 'REVENUE' && acct.category !== 'EXPENSE') continue;
      const delta = toCentavos(ln.credit) - toCentavos(ln.debit);
      netCreditCents.set(
        acct.code,
        (netCreditCents.get(acct.code) ?? 0) + delta,
      );
    }
  }

  const closingLines: JournalLineDraft[] = [];
  let netIncomeCents = 0;
  for (const acct of mergedCoa) {
    if (acct.category !== 'REVENUE' && acct.category !== 'EXPENSE') continue;
    const balCents = netCreditCents.get(acct.code) ?? 0;
    if (balCents === 0) continue;
    netIncomeCents += balCents;
    if (balCents > 0) {
      closingLines.push({
        accountCode: acct.code,
        accountName: acct.name,
        debit: fromCentavos(balCents),
        credit: 0,
      });
    } else {
      closingLines.push({
        accountCode: acct.code,
        accountName: acct.name,
        debit: 0,
        credit: fromCentavos(-balCents),
      });
    }
  }

  let closingEntry: CasJournalEntryDraft | null = null;
  if (closingLines.length > 0) {
    const retained = coaMap.get('3020');
    if (netIncomeCents > 0) {
      closingLines.push({
        accountCode: '3020',
        accountName: retained?.name ?? 'Retained Earnings',
        debit: 0,
        credit: fromCentavos(netIncomeCents),
      });
    } else if (netIncomeCents < 0) {
      closingLines.push({
        accountCode: '3020',
        accountName: retained?.name ?? 'Retained Earnings',
        debit: fromCentavos(-netIncomeCents),
        credit: 0,
      });
    }

    const [yStr, mStr] = normYm.split('-');
    const year = Number(yStr);
    const month = Number(mStr);
    const lastDay = new Date(Date.UTC(year, month, 0));
    const entryDate = `${lastDay.getUTCFullYear()}-${String(
      lastDay.getUTCMonth() + 1,
    ).padStart(2, '0')}-${String(lastDay.getUTCDate()).padStart(2, '0')}`;

    const totalDrCents = closingLines.reduce(
      (acc, l) => acc + toCentavos(l.debit),
      0,
    );
    const totalCrCents = closingLines.reduce(
      (acc, l) => acc + toCentavos(l.credit),
      0,
    );

    closingEntry = {
      bookType: 'GJ',
      entryDate,
      referenceNo: `CLOSE-${normYm}`,
      eisUniqueId: `CLOSE-${normYm}`,
      counterpartyName: 'Fiscal Period Close',
      counterpartyTin: null,
      particulars: `Close ${normYm} nominal accounts to Retained Earnings`,
      lines: closingLines,
      totalDebit: fromCentavos(totalDrCents),
      totalCredit: fromCentavos(totalCrCents),
    };
  }

  return {
    lock: {
      taxpayerId: params.taxpayerId,
      periodYm: normYm,
      isLocked: true,
      netIncomeTransferred: fromCentavos(netIncomeCents),
    },
    closingEntry,
  };
}

function aggregateByAccount(
  entries: CasJournalEntryDraft[],
): Map<string, { debit: number; credit: number }> {
  const agg = new Map<string, { debit: number; credit: number }>();
  for (const e of entries) {
    for (const ln of e.lines) {
      const cur = agg.get(ln.accountCode) ?? { debit: 0, credit: 0 };
      agg.set(ln.accountCode, {
        debit: cur.debit + toCentavos(ln.debit),
        credit: cur.credit + toCentavos(ln.credit),
      });
    }
  }
  return agg;
}

export function computeDynamicIncomeStatement(params: {
  entries: CasJournalEntryDraft[];
  taxpayerName: string;
  periodLabel?: string;
  customAccounts?: ChartOfAccountItem[] | null;
  excludeClosingEntries?: boolean;
}) {
  const excludeClose = params.excludeClosingEntries !== false;
  const filtered = excludeClose
    ? params.entries.filter((e) => !e.referenceNo.startsWith('CLOSE-'))
    : params.entries;
  const agg = aggregateByAccount(filtered);

  const revenueLines: Array<{ accountCode: string; label: string; amount: number }> = [];
  const contraRevenueLines: Array<{ accountCode: string; label: string; amount: number }> = [];
  const expenseLines: Array<{ accountCode: string; label: string; amount: number }> = [];
  let grossRevCents = 0;
  let contraCents = 0;
  let expenseCents = 0;

  for (const acct of mergeChartOfAccounts(params.customAccounts)) {
    const val = agg.get(acct.code);
    if (!val) continue;
    if (acct.category === 'REVENUE') {
      if (acct.normalBalance === 'CREDIT') {
        const bal = val.credit - val.debit;
        grossRevCents += bal;
        revenueLines.push({
          accountCode: acct.code,
          label: acct.name,
          amount: fromCentavos(bal),
        });
      } else {
        const bal = val.debit - val.credit;
        contraCents += bal;
        contraRevenueLines.push({
          accountCode: acct.code,
          label: acct.name,
          amount: fromCentavos(bal),
        });
      }
    } else if (acct.category === 'EXPENSE') {
      const bal = val.debit - val.credit;
      expenseCents += bal;
      expenseLines.push({
        accountCode: acct.code,
        label: acct.name,
        amount: fromCentavos(bal),
      });
    }
  }

  const netRevCents = grossRevCents - contraCents;
  const netIncomeCents = netRevCents - expenseCents;
  return {
    taxpayerName: params.taxpayerName,
    periodLabel: params.periodLabel ?? 'All Posted Periods',
    revenueLines,
    contraRevenueLines,
    expenseLines,
    grossRevenue: fromCentavos(grossRevCents),
    totalContraRevenue: fromCentavos(contraCents),
    netRevenue: fromCentavos(netRevCents),
    totalExpenses: fromCentavos(expenseCents),
    netIncome: fromCentavos(netIncomeCents),
  };
}

export function computeDynamicBalanceSheet(params: {
  entries: CasJournalEntryDraft[];
  taxpayerName: string;
  asOfLabel?: string;
  asOfDate?: string | null;
  customAccounts?: ChartOfAccountItem[] | null;
}) {
  const filtered =
    params.asOfDate && params.asOfDate.trim().length > 0
      ? params.entries.filter((e) => e.entryDate <= params.asOfDate!.trim())
      : params.entries;
  const agg = aggregateByAccount(filtered);

  const assetLines: Array<{ accountCode: string; label: string; amount: number }> = [];
  const liabilityLines: Array<{ accountCode: string; label: string; amount: number }> = [];
  const equityLines: Array<{ accountCode: string; label: string; amount: number }> = [];
  let assetsCents = 0;
  let liabilitiesCents = 0;
  let equityCents = 0;

  for (const acct of mergeChartOfAccounts(params.customAccounts)) {
    const val = agg.get(acct.code);
    if (!val) continue;
    if (acct.category === 'ASSET') {
      const bal = val.debit - val.credit;
      assetsCents += bal;
      assetLines.push({
        accountCode: acct.code,
        label: acct.name,
        amount: fromCentavos(bal),
      });
    } else if (acct.category === 'LIABILITY') {
      const bal = val.credit - val.debit;
      liabilitiesCents += bal;
      liabilityLines.push({
        accountCode: acct.code,
        label: acct.name,
        amount: fromCentavos(bal),
      });
    } else if (acct.category === 'EQUITY') {
      const bal = val.credit - val.debit;
      equityCents += bal;
      equityLines.push({
        accountCode: acct.code,
        label: acct.name,
        amount: fromCentavos(bal),
      });
    }
  }

  const pnl = computeDynamicIncomeStatement({
    entries: filtered,
    taxpayerName: params.taxpayerName,
    periodLabel: params.asOfLabel ?? 'As of Current Ledger',
    customAccounts: params.customAccounts,
    excludeClosingEntries: false,
  });
  const unclosedNetCents = toCentavos(pnl.netIncome);
  equityCents += unclosedNetCents;
  equityLines.push({
    accountCode: '3900',
    label: 'Current Period Net Income / (Loss)',
    amount: fromCentavos(unclosedNetCents),
  });

  return {
    taxpayerName: params.taxpayerName,
    asOfLabel: params.asOfLabel ?? 'As of Current Ledger',
    assetLines,
    liabilityLines,
    equityLines,
    totalAssets: fromCentavos(assetsCents),
    totalLiabilities: fromCentavos(liabilitiesCents),
    totalEquity: fromCentavos(equityCents),
    isBalanced: assetsCents === liabilitiesCents + equityCents,
  };
}

export function serializePeriodLockRow(
  row: Record<string, unknown>,
): Record<string, unknown> {
  return {
    id: row['id'],
    taxpayerId: row['taxpayer_id'],
    periodYm: row['period_ym'],
    isLocked: row['is_locked'] === true,
    closingEntryId: row['closing_entry_id'] ?? null,
    netIncomeTransferred: Number(row['net_income_transferred'] ?? 0),
    lockedAt: row['locked_at'] ?? '',
    lockedBy: row['locked_by'] ?? '',
    unlockedAt: row['unlocked_at'] ?? null,
    unlockedBy: row['unlocked_by'] ?? null,
  };
}
