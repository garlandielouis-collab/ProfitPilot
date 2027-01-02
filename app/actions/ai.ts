'use server';

import { getBusinessContext } from '../../lib/serverAuth';
import { getSupabaseServer } from '../../lib/supabaseServerClient';
import { hasFeature } from '../../lib/entitlements';
import { makeToReport, isExchangeRateSet } from '../../lib/currency';

// ── Dashboard v2 types ────────────────────────────────────────────────────────

export type LedgerRow = {
  id: string;
  date: string;
  description: string;
  category: string;
  type: 'Vann' | 'Acha' | 'Dèt';
  payment_method: string;
  amount: number;
  currency: string;
  source: 'sales' | 'expenses' | 'purchases';
};

export type CashflowPoint = {
  label: string;
  cashIn: number;
  cashOut: number;
  profit: number;
};

export type DashboardProduct = {
  id: string;
  name: string;
  stock_quantity: number;
  sale_price: number;
  purchase_price: number;
  category: string | null;
  reorder_point: number | null;
};

export type DashboardExtra = {
  clientsCount:    number;
  productsCount:   number;
  invoicesCount:   number;
  todaySalesTotal: number;
  todaySalesCount: number;
  companyName:     string;
  currency:        string;
};

export type DashboardV2Data = {
  cashflow: CashflowPoint[];
  ledger: LedgerRow[];
  totals: { cashIn: number; cashOut: number; profit: number; debtTotal: number };
  products?: DashboardProduct[];
  extra?: DashboardExtra;
};

// ── Conversion vers la devise de l'entreprise ────────────────────────────────
//
// Une vente en USD et une dépense en HTG ne s'additionnent pas telles quelles.
// Chaque montant est ramené à `businesses.default_currency` au taux
// `businesses.exchange_rate` (1 USD = taux HTG) par `makeToReport`
// (lib/currency.ts), la règle unique. Elle renvoie `null` quand la conversion
// est impossible (taux non renseigné) : l'appelant exclut alors le montant au
// lieu d'inventer un chiffre.

// ── getDashboardV2Action ──────────────────────────────────────────────────────

export async function getDashboardV2Action(
  mode: 'month' | 'year' | 'range',
  year: number,
  monthFrom: number = 0,
  monthTo: number = monthFrom,
): Promise<DashboardV2Data> {
  const EMPTY = { cashflow: [], ledger: [], totals: { cashIn: 0, cashOut: 0, profit: 0, debtTotal: 0 }, products: [] };

  // Gating serveur : le masquage côté client ne protège rien d'un appel direct.
  // Une lecture non couverte par l'offre renvoie du vide plutôt que de lever —
  // le dashboard reste affichable, il est simplement sans chiffres.
  if (!(await hasFeature('basic_dashboard'))) return EMPTY;

  let businessId: string;
  let userId: string;
  let supabase: any;

  try {
    const ctx = await getBusinessContext();
    businessId = ctx.businessId;
    userId     = ctx.userId;
    supabase   = ctx.supabase;
  } catch { return EMPTY; }

  let dateFrom: string;
  let dateTo:   string;
  if (mode === 'year') {
    dateFrom = `${year}-01-01`;
    dateTo   = `${year}-12-31`;
  } else {
    dateFrom = new Date(year, monthFrom, 1).toISOString().split('T')[0];
    dateTo   = new Date(year, monthTo + 1, 0).toISOString().split('T')[0];
  }

  // ── Parallel fetch — all data in one network round ────────────────────────
  const todayISO = new Date().toISOString().split('T')[0];

  const [
    { data: biz },
    { data: salesRaw },
    { data: expRaw },
    { data: purchRaw },
    { data: prodsRaw },
    { data: alertsRaw },
    { count: clientsCount },
    { count: invoicesCount },
    { data: todaySalesRaw },
  ] = await Promise.all([
    supabase
      .from('businesses')
      .select('name, exchange_rate, default_currency')
      .eq('id', businessId)
      .maybeSingle(),
    supabase
      .from('sales')
      .select('id, total_amount, currency, payment_method, payment_status, customer_name, invoice_number, created_at')
      .eq('business_id', businessId)
      .is('deleted_at', null)
      .gte('created_at', `${dateFrom}T00:00:00`)
      .lte('created_at', `${dateTo}T23:59:59`),
    supabase
      .from('expenses')
      .select('id, amount, currency, payment_method, payment_status, description, expense_date, expense_categories(name)')
      .eq('business_id', businessId)
      .is('deleted_at', null)
      .gte('expense_date', dateFrom)
      .lte('expense_date', dateTo),
    supabase
      .from('purchases')
      .select('id, total_amount, currency, payment_status, purchase_date, supplier_id')
      .eq('business_id', businessId)
      .is('deleted_at', null)
      .gte('purchase_date', dateFrom)
      .lte('purchase_date', dateTo),
    supabase
      .from('products')
      .select('id, name, stock_quantity, sale_price, purchase_price, category')
      .eq('business_id', businessId)
      .order('name'),
    supabase
      .from('low_stock_alerts')
      .select('product_id, reorder_point')
      .eq('business_id', businessId),
    // `customers` n'a pas de `deleted_at` : la suppression y est définitive
    // (app/actions/customers.ts:159). Le filtre faisait échouer la requête
    // entière — « column customers.deleted_at does not exist » — et l'AI Pilot
    // recevait donc un nombre de clients nul.
    supabase
      .from('customers')
      .select('id', { count: 'exact', head: true })
      .eq('business_id', businessId),
    supabase
      .from('sales')
      .select('id', { count: 'exact', head: true })
      .eq('business_id', businessId)
      .is('deleted_at', null),
    supabase
      .from('sales')
      .select('id, total_amount, currency')
      .eq('business_id', businessId)
      .is('deleted_at', null)
      .gte('created_at', `${todayISO}T00:00:00`)
      .lte('created_at', `${todayISO}T23:59:59`),
  ]);

  const sales     = (salesRaw  ?? []) as any[];
  const expenses  = (expRaw    ?? []) as any[];
  const purchases = (purchRaw  ?? []) as any[];
  const alertMap  = new Map<string, number>(
    (alertsRaw ?? []).map((a: any) => [a.product_id, a.reorder_point])
  );
  const products  = ((prodsRaw ?? []) as any[]).map((p) => ({
    ...p,
    reorder_point: alertMap.get(p.id) ?? null,
  })) as DashboardProduct[];

  // ── Taux et devise (lus en parallèle ci-dessus) ───────────────────────────
  // Pas de taux de repli : un taux non renseigné (NULL, ou 1 par défaut) exclut
  // les montants étrangers au lieu de les compter à 130.
  const reportCurrency = ((biz as any)?.default_currency ?? 'HTG') as 'HTG' | 'USD';
  const convert  = makeToReport({
    exchangeRate:    Number((biz as any)?.exchange_rate),
    exchangeRateSet: isExchangeRateSet((biz as any)?.exchange_rate),
    defaultCurrency: reportCurrency,
  });
  const toReport = (amount: number, currency: string): number => convert(amount, currency) ?? 0;

  // ── Build ledger ──────────────────────────────────────────────────────────
  const seenInvoices = new Set<string>();
  const ledger: LedgerRow[] = [];

  for (const s of sales) {
    const inv = s.invoice_number ?? s.id;
    if (seenInvoices.has(inv)) continue;
    seenInvoices.add(inv);
    ledger.push({
      id:             s.id,
      date:           (s.created_at as string).split('T')[0],
      description:    s.customer_name ? `Vant — ${s.customer_name}` : `Vant #${String(inv).slice(-6)}`,
      category:       s.customer_name ?? 'Kliyan',
      type:           'Vann',
      payment_method: s.payment_method ?? '—',
      amount:         toReport(Number(s.total_amount), s.currency),
      currency:       reportCurrency,
      source:         'sales',
    });
  }

  for (const e of expenses) {
    const catName = (e.expense_categories as any)?.name ?? '—';
    ledger.push({
      id:             e.id,
      date:           e.expense_date,
      description:    e.description ?? catName ?? 'Depans',
      category:       catName,
      type:           'Acha',
      payment_method: e.payment_method ?? '—',
      amount:         toReport(Number(e.amount), e.currency),
      currency:       reportCurrency,
      source:         'expenses',
    });
  }

  for (const p of purchases) {
    ledger.push({
      id:             p.id,
      date:           p.purchase_date,
      description:    'Acha — Founisè',
      category:       'Acha Stock',
      type:           'Dèt',
      payment_method: p.payment_status ?? '—',
      amount:         toReport(Number(p.total_amount), p.currency),
      currency:       reportCurrency,
      source:         'purchases',
    });
  }

  ledger.sort((a, b) => b.date.localeCompare(a.date));

  // ── Build cashflow buckets ────────────────────────────────────────────────
  const MONTHS_SHORT = ['Jan','Fev','Mas','Avr','Me','Jen','Jil','Out','Sep','Okt','Nov','Des'];
  const bucketMap = new Map<string, { cashIn: number; cashOut: number }>();

  if (mode === 'month') {
    const daysInMonth = new Date(year, monthFrom + 1, 0).getDate();
    for (let d = 1; d <= daysInMonth; d++)
      bucketMap.set(String(d).padStart(2, '0'), { cashIn: 0, cashOut: 0 });

    for (const s of sales) {
      const day = String(new Date(s.created_at).getDate()).padStart(2, '0');
      const b = bucketMap.get(day);
      if (b) b.cashIn += toReport(Number(s.total_amount), s.currency);
    }
    for (const e of expenses) {
      const day = String(new Date(e.expense_date + 'T00:00:00').getDate()).padStart(2, '0');
      const b = bucketMap.get(day);
      if (b) b.cashOut += toReport(Number(e.amount), e.currency);
    }
    for (const p of purchases) {
      const day = String(new Date(p.purchase_date + 'T00:00:00').getDate()).padStart(2, '0');
      const b = bucketMap.get(day);
      if (b) b.cashOut += toReport(Number(p.total_amount), p.currency);
    }
  } else {
    const startM = mode === 'year' ? 0  : monthFrom;
    const endM   = mode === 'year' ? 11 : monthTo;
    for (let m = startM; m <= endM; m++)
      bucketMap.set(MONTHS_SHORT[m], { cashIn: 0, cashOut: 0 });

    for (const s of sales) {
      const m = MONTHS_SHORT[new Date(s.created_at).getMonth()];
      const b = bucketMap.get(m);
      if (b) b.cashIn += toReport(Number(s.total_amount), s.currency);
    }
    for (const e of expenses) {
      const m = MONTHS_SHORT[new Date(e.expense_date + 'T00:00:00').getMonth()];
      const b = bucketMap.get(m);
      if (b) b.cashOut += toReport(Number(e.amount), e.currency);
    }
    for (const p of purchases) {
      const m = MONTHS_SHORT[new Date(p.purchase_date + 'T00:00:00').getMonth()];
      const b = bucketMap.get(m);
      if (b) b.cashOut += toReport(Number(p.total_amount), p.currency);
    }
  }

  const cashflow: CashflowPoint[] = Array.from(bucketMap.entries()).map(([label, { cashIn, cashOut }]) => ({
    label, cashIn, cashOut, profit: cashIn - cashOut,
  }));

  // ── Totals ────────────────────────────────────────────────────────────────
  const cashIn    = sales.reduce((s: number, r: any) => s + toReport(Number(r.total_amount), r.currency), 0);
  const cashOut   = expenses.reduce((s: number, r: any) => s + toReport(Number(r.amount), r.currency), 0);
  const debtTotal = purchases.reduce((s: number, r: any) => s + toReport(Number(r.total_amount), r.currency), 0);

  const todaySales = (todaySalesRaw ?? []) as any[];
  const todaySalesTotal = todaySales.reduce(
    (s: number, r: any) => s + toReport(Number(r.total_amount), r.currency), 0
  );

  return {
    cashflow,
    ledger,
    totals: { cashIn, cashOut, profit: cashIn - cashOut, debtTotal },
    products,
    extra: {
      clientsCount:    clientsCount ?? 0,
      productsCount:   (prodsRaw ?? []).length,
      invoicesCount:   invoicesCount ?? 0,
      todaySalesTotal,
      todaySalesCount: todaySales.length,
      companyName:     (biz as any)?.name ?? '',
      currency:        reportCurrency,
    },
  };
}

export type DashboardData = {
  monthlyData: Array<{ month: string; revenue: number; expenses: number; profit: number }>;
  annualData: Array<{ month: string; netProfit: number }>;
  currentMonth: { revenue: number; expenses: number; profit: number };
}
