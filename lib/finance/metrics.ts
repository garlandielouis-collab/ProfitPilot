// ═════════════════════════════════════════════════════════════════════════════
// Finance — règles et calculs canoniques du centre d'intelligence financière
//
// Source unique de vérité des DÉFINITIONS d'indicateurs pour le tableau de bord,
// les rapports et PilotAI. Auparavant, dashboard.ts, reports.ts et
// financialReporting.ts additionnaient chacun leurs montants avec des règles
// différentes (ventes annulées incluses, CA confondu avec encaissé, etc.).
//
// Ce module est pur : il ne lit pas la base. La couche appelante fournit les
// lignes DÉJÀ filtrées par business_id (isolation multi-tenant) et un
// convertisseur de devise (makeToReport) qui retourne null quand le taux est
// absent — jamais de taux inventé.
// ═════════════════════════════════════════════════════════════════════════════

/** Statuts de vente qui ne représentent PAS un revenu réalisé. */
export const EXCLUDED_SALE_STATUSES = ['cancelled', 'refunded'] as const;

/**
 * Filtre PostgREST à passer à `.not('payment_status', 'in', SALE_STATUS_FILTER)`.
 * Format attendu par PostgREST : `(cancelled,refunded)`.
 */
export const SALE_STATUS_FILTER = `(${EXCLUDED_SALE_STATUSES.join(',')})`;

/** Prédicat métier : une vente compte-t-elle dans le CA / les encaissements ? */
export function isRecognizedSaleStatus(status: string | null | undefined): boolean {
  return !EXCLUDED_SALE_STATUSES.includes((status ?? '') as (typeof EXCLUDED_SALE_STATUSES)[number]);
}

export type FinanceSaleRow = {
  id?: string;
  total_amount?: number | string | null;
  paid_amount?: number | string | null;
  balance_due?: number | string | null;
  currency?: string | null;
  payment_status?: string | null;
  sale_date?: string | null;
  created_at?: string | null;
};

export type FinanceExpenseRow = {
  amount?: number | string | null;
  currency?: string | null;
  expense_date?: string | null;
};

export type FinancePurchaseRow = {
  total_amount?: number | string | null;
  balance_due?: number | string | null;
  currency?: string | null;
};

/**
 * Convertisseur fourni par la couche rapport : ramène un montant dans la devise
 * du rapport. Retourne `null` si la conversion est impossible (taux absent).
 */
export type FinanceConverter = (
  amount: number,
  currency?: string | null,
  key?: string,
) => number | null;

function num(v: unknown): number {
  const n = typeof v === 'string' ? parseFloat(v) : Number(v);
  return Number.isFinite(n as number) ? (n as number) : 0;
}

/**
 * Convertit et additionne. Une valeur non convertible est EXCLUE du total (et
 * peut être comptée par l'appelant via un Set de clés, comme dans reports.ts).
 */
function convertSum<T>(
  rows: T[],
  pick: (row: T) => { amount: number; currency?: string | null; key: string },
  convert?: FinanceConverter,
): number {
  let sum = 0;
  for (const row of rows) {
    const { amount, currency, key } = pick(row);
    if (!amount) continue;
    if (!convert) { sum += amount; continue; }
    const v = convert(amount, currency, key);
    if (v !== null) sum += v;
  }
  return sum;
}

/**
 * Chiffre d'affaires RÉALISÉ : total des ventes valides (non annulées / non
 * remboursées), converti dans la devise du rapport. Les ventes à crédit
 * comptent en CA (la vente est faite) même si l'encaissement suit.
 */
export function revenueFromSales(sales: FinanceSaleRow[], convert?: FinanceConverter): number {
  const valid = sales.filter(s => isRecognizedSaleStatus(s.payment_status));
  return convertSum(valid, s => ({
    amount: num(s.total_amount),
    currency: s.currency,
    key: `sale:${s.id ?? ''}`,
  }), convert);
}

/**
 * ARGENT RÉELLEMENT ENCAISSÉ : somme des `paid_amount` des ventes valides.
 * Ne jamais utiliser total_amount ici : une vente à crédit n'est pas de la
 * trésorerie. Pour les ventes legacy au statut 'paid' sans paid_amount,
 * repli sur total_amount (comportement historique), mais JAMAIS pour une
 * vente à crédit/partielle dont le paid_amount serait nul.
 */
export function cashCollectedFromSales(sales: FinanceSaleRow[], convert?: FinanceConverter): number {
  const valid = sales.filter(s => isRecognizedSaleStatus(s.payment_status));
  return convertSum(valid, s => {
    const paid = s.paid_amount === null || s.paid_amount === undefined
      ? (s.payment_status === 'paid' ? num(s.total_amount) : 0)
      : num(s.paid_amount);
    return { amount: paid, currency: s.currency, key: `cash:${s.id ?? ''}` };
  }, convert);
}

/**
 * CRÉANCES ENCORE DUES : reste à encaisser (total − payé) des ventes valides
 * qui ne sont pas soldées. Utilise balance_due si fourni (colonne générée en
 * base), sinon recalcule. Les ventes annulées/remboursées sont exclues.
 */
export function receivablesFromSales(sales: FinanceSaleRow[], convert?: FinanceConverter): number {
  const open = sales.filter(
    s => isRecognizedSaleStatus(s.payment_status) && s.payment_status !== 'paid',
  );
  return convertSum(open, s => {
    const due = s.balance_due !== null && s.balance_due !== undefined
      ? num(s.balance_due)
      : Math.max(num(s.total_amount) - num(s.paid_amount), 0);
    return { amount: due, currency: s.currency, key: `due:${s.id ?? ''}` };
  }, convert);
}

/** Dépenses engagées (toutes dépenses non supprimées ; le scope personnel est
 *  déjà filtré par la requête si nécessaire). */
export function expensesTotal(expenses: FinanceExpenseRow[], convert?: FinanceConverter): number {
  return convertSum(expenses, e => ({
    amount: num(e.amount),
    currency: e.currency,
    key: `expense:${(e as { id?: string }).id ?? ''}`,
  }), convert);
}

/** Achats (montant total) sur la période. */
export function purchasesTotal(purchases: FinancePurchaseRow[], convert?: FinanceConverter): number {
  return convertSum(purchases, p => ({
    amount: num(p.total_amount),
    currency: p.currency,
    key: `purchase:${(p as { id?: string }).id ?? ''}`,
  }), convert);
}

/** Dettes fournisseurs : solde restant dû des achats. */
export function supplierDebtFromPurchases(purchases: FinancePurchaseRow[], convert?: FinanceConverter): number {
  return convertSum(purchases, p => ({
    amount: num(p.balance_due),
    currency: p.currency,
    key: `pdebt:${(p as { id?: string }).id ?? ''}`,
  }), convert);
}

/** Bénéfice brut = CA − coût des marchandises vendues (COGS déjà converti). */
export function grossProfit(revenue: number, cogs: number): number {
  return revenue - cogs;
}

/**
 * Bénéfice NET ESTIMÉ = marge brute − dépenses.
 *
 * ⚠️ Ce n'est PAS un résultat comptable certifié : il ne tient pas compte des
 * amortissements, charges fiscales, écritures de régularisation ni de la
 * comptabilité en partie double. PilotAI et les écrans doivent le présenter
 * comme une ESTIMATION, jamais comme un bénéfice net certain.
 */
export function netProfitEstimate(gross: number, expenses: number): number {
  return gross - expenses;
}

/**
 * Filtre une liste de ventes par période sur la date de vente (repli
 * created_at), au format YYYY-MM-DD inclusif.
 */
export function filterSalesByPeriod<T extends FinanceSaleRow>(
  sales: T[],
  fromIso?: string | null,
  toIso?: string | null,
): T[] {
  if (!fromIso && !toIso) return sales;
  return sales.filter(s => {
    const day = (s.sale_date ?? (s.created_at ? s.created_at.slice(0, 10) : ''));
    if (!day) return false;
    if (fromIso && day < fromIso) return false;
    if (toIso && day > toIso) return false;
    return true;
  });
}

export type FinanceSummary = {
  revenue: number;
  cashCollected: number;
  receivablesDue: number;
  expenses: number;
  purchases: number;
  supplierDebt: number;
  cogs: number;
  grossMargin: number;
  netEstimate: number;
  salesCount: number;
  recognizedSalesCount: number;
};

/**
 * Synthèse canonique. Le COGS est calculé par l'appelant à partir des lignes de
 * vente (coût au moment de la vente) puis converti, car il vit dans sale_items.
 * Tous les montants sont dans la devise du rapport (via `convert`).
 */
export function summarizeFinance(input: {
  sales: FinanceSaleRow[];
  expenses?: FinanceExpenseRow[];
  purchases?: FinancePurchaseRow[];
  cogs?: number;
  convert?: FinanceConverter;
}): FinanceSummary {
  const { sales, expenses = [], purchases = [], cogs = 0, convert } = input;
  const recognized = sales.filter(s => isRecognizedSaleStatus(s.payment_status));
  const revenue = revenueFromSales(sales, convert);
  const gross = grossProfit(revenue, cogs);
  const exp = expensesTotal(expenses, convert);

  return {
    revenue,
    cashCollected: cashCollectedFromSales(sales, convert),
    receivablesDue: receivablesFromSales(sales, convert),
    expenses: exp,
    purchases: purchasesTotal(purchases, convert),
    supplierDebt: supplierDebtFromPurchases(purchases, convert),
    cogs,
    grossMargin: gross,
    netEstimate: netProfitEstimate(gross, exp),
    salesCount: sales.length,
    recognizedSalesCount: recognized.length,
  };
}
