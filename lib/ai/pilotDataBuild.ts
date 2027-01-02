// ═════════════════════════════════════════════════════════════════════════════
// PilotAI — assemblage du contexte BUSINESS_CALCULÉ
//
// Ce module est le CŒUR de calcul de PilotAI : il lit les données du commerce
// via le client Supabase DÉJÀ authentifié et isolé par `business_id`, applique
// les permissions du rôle, puis produit des indicateurs calculés côté serveur.
//
// Il ne dépend d'aucun runtime Next (`next/headers`, cookies) : le contexte
// métier lui est fourni par `pilotBusinessData.loadPilotBusinessData` (qui, lui,
// appelle getBusinessContext). Cette séparation rend toute la logique
// testable sous Node avec un faux client Supabase, sans toucher à la base.
//
// Règles de fond :
//   • chaque requête métier est filtrée par `business_id` (isolation tenant) ;
//   • seuls les indicateurs requis par les intentions détectées sont chargés ;
//   • les montants passent par `makeToReport` (même règle que les rapports) ;
//   • un montant inconvertible est EXCLU et compté dans `limitations`, jamais
//     inventé ;
//   • le modèle linguistique ne reçoit que l'objet JSON retourné ici, jamais
//     d'accès base de données.
// ═════════════════════════════════════════════════════════════════════════════

import { makeToReport } from '../currency';
import type { BusinessContext } from '../serverAuth';
import {
  classifyPilotIntents,
  parsePilotPeriod,
  containsPromptManipulation,
  pilotStatusFilter,
  roundPilotAmount,
  summarizePilotFinance,
  type PilotIntent,
  type PilotPeriod,
} from './pilotIntelligence';
import type { FinanceExpenseRow, FinanceSaleRow } from '../finance/metrics';

const ROW_LIMIT = 12;

type SupabaseResult<T> = { data: T[] | null; error: { message: string } | null };

type ProductRow = {
  id: string;
  name: string;
  stock_quantity: number | null;
  reorder_point?: number | null;
  category: string | null;
};

type ReceivableRow = {
  sale_id: string;
  customer_name: string | null;
  balance_due: number | string | null;
  status: string | null;
  days_overdue: number | null;
  currency: string | null;
};

type SaleItemRow = {
  sale_id: string;
  product_id: string | null;
  product_name: string | null;
  quantity: number | string | null;
  line_total: number | string | null;
  cost_price: number | string | null;
  currency: string | null;
  sales: { currency: string | null; payment_status: string | null } | { currency: string | null; payment_status: string | null }[];
};

export type PilotBusinessData = {
  period: PilotPeriod;
  currency: 'HTG' | 'USD';
  businessId: string;
  intents: PilotIntent[];
  indicators: string[];
  limitations: string[];
  manipulationDetected: boolean;
  data: Record<string, unknown>;
};

export class PilotDataError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'PilotDataError';
  }
}

function assertQuery<T>(result: SupabaseResult<T>, label: string): T[] {
  if (result.error) throw new PilotDataError(`Impossible de lire ${label}. ${result.error.message}`);
  return result.data ?? [];
}

function nestedSale(row: SaleItemRow) {
  return Array.isArray(row.sales) ? row.sales[0] : row.sales;
}

export async function buildPilotBusinessData(
  ctx: BusinessContext,
  question: string,
  now: Date = new Date(),
): Promise<PilotBusinessData> {
  if (!ctx.can('ai:use')) throw new PilotDataError('Votre rôle ne permet pas d’utiliser PilotAI.');

  const period = parsePilotPeriod(question, now);
  const intents = classifyPilotIntents(question);
  const allowed: Partial<Record<PilotIntent, boolean>> = {
    sales: ctx.can('sales:read') && ctx.can('reports:read'),
    cash: ctx.can('sales:read') && ctx.can('reports:read'),
    expenses: ctx.can('expenses:read') && ctx.can('reports:read'),
    receivables: ctx.can('debts:read'),
    customers: ctx.can('clients:read'),
    suppliers: ctx.can('suppliers:read') && ctx.can('purchases:read'),
    products: ctx.can('sales:read') && ctx.can('products:read'),
    margins: ctx.can('sales:read') && ctx.can('reports:read') && ctx.can('products:read'),
    stock: ctx.can('inventory:read') && ctx.can('products:read'),
    trend: ctx.can('sales:read') && ctx.can('reports:read'),
  };
  const visibleIntents = intents.filter((intent) => allowed[intent]);
  const limitations = intents
    .filter((intent) => !allowed[intent])
    .map((intent) => `Accès insuffisant pour l’indicateur « ${intent} ».`);

  const needsSales = visibleIntents.some((intent) =>
    ['sales', 'cash', 'trend', 'margins'].includes(intent),
  );
  const needsItems = visibleIntents.some((intent) => ['products', 'margins'].includes(intent));
  const needsExpenses = visibleIntents.includes('expenses') || visibleIntents.includes('margins');
  const unconverted = new Set<string>();
  const convert = makeToReport(ctx);
  const toReport = (amount: unknown, currency?: string | null, key = ''): number => {
    const converted = convert(Number(amount ?? 0), currency);
    if (converted === null) {
      unconverted.add(key || `${currency ?? 'unknown'}:${amount ?? 0}`);
      return 0;
    }
    return converted;
  };

  const salesQuery = needsSales
    ? ctx.supabase
        .from('sales')
        .select('id, total_amount, paid_amount, balance_due, currency, payment_status, sale_date, created_at')
        .eq('business_id', ctx.businessId)
        .is('deleted_at', null)
        .not('payment_status', 'in', pilotStatusFilter())
        .gte('sale_date', period.from)
        .lte('sale_date', period.to)
    : Promise.resolve({ data: [], error: null });

  const baselineSalesQuery = visibleIntents.includes('trend') && period.baselineFrom && period.baselineTo
    ? ctx.supabase
        .from('sales')
        .select('id, total_amount, paid_amount, balance_due, currency, payment_status, sale_date, created_at')
        .eq('business_id', ctx.businessId)
        .is('deleted_at', null)
        .not('payment_status', 'in', pilotStatusFilter())
        .gte('sale_date', period.baselineFrom)
        .lte('sale_date', period.baselineTo)
    : Promise.resolve({ data: [], error: null });

  const itemsQuery = needsItems
    ? ctx.supabase
        .from('sale_items')
        .select('sale_id, product_id, product_name, quantity, line_total, cost_price, currency, sales!inner(currency, payment_status, sale_date, deleted_at)')
        .eq('business_id', ctx.businessId)
        .is('sales.deleted_at', null)
        .gte('sales.sale_date', period.from)
        .lte('sales.sale_date', period.to)
    : Promise.resolve({ data: [], error: null });

  const expensesQuery = needsExpenses
    ? ctx.supabase
        .from('expenses')
        .select('id, amount, currency, expense_date, description, expense_categories(name)')
        .eq('business_id', ctx.businessId)
        .is('deleted_at', null)
        .gte('expense_date', period.from)
        .lte('expense_date', period.to)
    : Promise.resolve({ data: [], error: null });

  const productsQuery = visibleIntents.includes('stock')
    ? ctx.supabase
        .from('products')
        .select('id, name, stock_quantity, reorder_point, category')
        .eq('business_id', ctx.businessId)
    : Promise.resolve({ data: [], error: null });

  const receivablesQuery = visibleIntents.includes('receivables')
    ? ctx.supabase
        .from('v_receivables')
        .select('sale_id, customer_name, balance_due, status, days_overdue, currency')
        .eq('business_id', ctx.businessId)
    : Promise.resolve({ data: [], error: null });

  const customersQuery = visibleIntents.includes('customers')
    ? ctx.supabase
        .from('customers')
        .select('id, name, created_at')
        .eq('business_id', ctx.businessId)
        .order('created_at', { ascending: false })
        .limit(ROW_LIMIT)
    : Promise.resolve({ data: [], error: null });

  const purchasesQuery = visibleIntents.includes('suppliers')
    ? ctx.supabase
        .from('purchases')
        .select('id, supplier_id, total_amount, paid_amount, balance_due, currency, payment_status, purchase_date')
        .eq('business_id', ctx.businessId)
        .is('deleted_at', null)
        .not('payment_status', 'in', '(paid,cancelled,refunded)')
    : Promise.resolve({ data: [], error: null });

  const suppliersQuery = visibleIntents.includes('suppliers')
    ? ctx.supabase.from('suppliers').select('id, name').eq('business_id', ctx.businessId)
    : Promise.resolve({ data: [], error: null });

  const [
    salesResult,
    baselineSalesResult,
    itemsResult,
    expensesResult,
    productsResult,
    receivablesResult,
    customersResult,
    purchasesResult,
    suppliersResult,
  ] = await Promise.all([
    salesQuery,
    baselineSalesQuery,
    itemsQuery,
    expensesQuery,
    productsQuery,
    receivablesQuery,
    customersQuery,
    purchasesQuery,
    suppliersQuery,
  ]);

  const sales = assertQuery<FinanceSaleRow>(salesResult as SupabaseResult<FinanceSaleRow>, 'les ventes');
  const baselineSales = assertQuery<FinanceSaleRow>(
    baselineSalesResult as SupabaseResult<FinanceSaleRow>,
    'la période de comparaison',
  );
  const items = assertQuery<SaleItemRow>(itemsResult as SupabaseResult<SaleItemRow>, 'les lignes de vente');
  const expenses = assertQuery<
    FinanceExpenseRow & { id?: string; description?: string | null; expense_categories?: { name?: string } | null }
  >(expensesResult as SupabaseResult<
    FinanceExpenseRow & { id?: string; description?: string | null; expense_categories?: { name?: string } | null }
  >, 'les dépenses');
  const products = assertQuery<ProductRow>(
    productsResult as SupabaseResult<ProductRow>,
    'le stock',
  );
  const receivables = assertQuery<ReceivableRow>(
    receivablesResult as SupabaseResult<ReceivableRow>,
    'les créances',
  );
  const customers = assertQuery<{ id: string; name: string | null; created_at: string }>(
    customersResult as SupabaseResult<{ id: string; name: string | null; created_at: string }>,
    'les clients',
  );
  const purchases = assertQuery<{
    id: string;
    supplier_id: string | null;
    total_amount: number | null;
    paid_amount: number | null;
    balance_due: number | null;
    currency: string | null;
  }>(
    purchasesResult as SupabaseResult<{
      id: string;
      supplier_id: string | null;
      total_amount: number | null;
      paid_amount: number | null;
      balance_due: number | null;
      currency: string | null;
    }>,
    'les achats',
  );
  const suppliers = assertQuery<{ id: string; name: string | null }>(
    suppliersResult as SupabaseResult<{ id: string; name: string | null }>,
    'les fournisseurs',
  );

  const validItems = items.filter((item) => {
    const status = nestedSale(item)?.payment_status ?? '';
    return status !== 'cancelled' && status !== 'refunded';
  });
  const productMap = new Map<string, {
    name: string;
    quantity: number;
    revenue: number;
    cost: number;
  }>();
  let cogs = 0;
  for (const item of validItems) {
    const sale = nestedSale(item);
    const currency = item.currency ?? sale?.currency;
    const key = item.product_id ?? item.product_name ?? item.sale_id;
    const name = item.product_name ?? 'Produit sans nom';
    const quantity = Number(item.quantity ?? 0);
    const revenue = toReport(Number(item.line_total ?? 0), currency, `item-revenue:${item.sale_id}:${key}`);
    const cost = toReport(
      Number(item.cost_price ?? 0) * quantity,
      currency,
      `item-cost:${item.sale_id}:${key}`,
    );
    cogs += cost;
    const existing = productMap.get(key) ?? { name, quantity: 0, revenue: 0, cost: 0 };
    existing.quantity += quantity;
    existing.revenue += revenue;
    existing.cost += cost;
    productMap.set(key, existing);
  }

  const financialSummary = needsSales || needsExpenses
    ? summarizePilotFinance({ sales, expenses, convert: toReport, cogs })
    : null;
  const productMetrics = [...productMap.values()].map((product) => ({
    name: product.name,
    quantity: roundPilotAmount(product.quantity),
    revenue: roundPilotAmount(product.revenue),
    grossMargin: roundPilotAmount(product.revenue - product.cost),
    marginRate: product.revenue > 0
      ? roundPilotAmount(((product.revenue - product.cost) / product.revenue) * 100)
      : 0,
  }));

  const data: Record<string, unknown> = {};
  const indicators: string[] = [];
  if (needsSales && financialSummary) {
    const revenue = roundPilotAmount(financialSummary.revenue);
    data.sales = {
      revenue,
      transactions: financialSummary.recognizedSalesCount,
      definition: 'Total des ventes non annulées ni remboursées, même à crédit.',
    };
    indicators.push('Chiffre d’affaires des ventes réalisées');
  }
  if (visibleIntents.includes('cash') && financialSummary) {
    data.cash = {
      collected: roundPilotAmount(financialSummary.cashCollected),
      receivableBalance: roundPilotAmount(financialSummary.receivablesDue),
      definition: 'Somme réellement encaissée via paid_amount; une vente à crédit n’est pas totalement encaissée.',
    };
    indicators.push('Encaissements réels');
  }
  if (needsExpenses && financialSummary) {
    const categories = new Map<string, number>();
    for (const expense of expenses) {
      const category = expense.expense_categories?.name ?? 'Non classée';
      const amount = toReport(expense.amount, expense.currency, `expense:${expense.id}`);
      categories.set(category, (categories.get(category) ?? 0) + amount);
    }
    data.expenses = {
      total: roundPilotAmount(financialSummary.expenses),
      topCategories: [...categories.entries()]
        .sort((a, b) => b[1] - a[1])
        .slice(0, ROW_LIMIT)
        .map(([name, amount]) => ({ name, amount: roundPilotAmount(amount) })),
    };
    indicators.push('Dépenses engagées et principales catégories');
  }
  if (visibleIntents.includes('margins') && financialSummary) {
    data.margins = {
      cogs: roundPilotAmount(cogs),
      grossMargin: roundPilotAmount(financialSummary.grossMargin),
      netEstimate: roundPilotAmount(financialSummary.netEstimate),
      note: 'Le résultat net est une estimation opérationnelle, pas un résultat comptable certifié.',
      products: [...productMetrics]
        .sort((a, b) => b.grossMargin - a.grossMargin)
        .slice(0, ROW_LIMIT),
    };
    indicators.push('Marge brute, coût des produits vendus et résultat net estimé');
  }
  if (visibleIntents.includes('products')) {
    data.topProducts = [...productMetrics]
      .sort((a, b) => b.revenue - a.revenue || b.quantity - a.quantity)
      .slice(0, ROW_LIMIT)
      .map(({ name, quantity, revenue }) => ({ name, quantity, revenue }));
    indicators.push('Classement des produits par chiffre d’affaires');
  }
  if (visibleIntents.includes('stock')) {
    data.stockRisks = products
      .map((product) => ({
        name: product.name,
        stock: roundPilotAmount(Number(product.stock_quantity ?? 0)),
        reorderPoint: Number(product.reorder_point ?? 5),
        category: product.category ?? null,
      }))
      .filter((product) => product.stock <= product.reorderPoint)
      .sort((a, b) => a.stock - a.reorderPoint - (b.stock - b.reorderPoint))
      .slice(0, ROW_LIMIT);
    indicators.push('Produits au seuil de réapprovisionnement');
  }
  if (visibleIntents.includes('receivables')) {
    const total = receivables.reduce(
      (sum, row) => sum + toReport(row.balance_due, row.currency, `receivable:${row.sale_id}`),
      0,
    );
    data.receivables = {
      total: roundPilotAmount(total),
      debtors: receivables
        .map((row) => ({
          customer: row.customer_name ?? 'Client',
          balance: roundPilotAmount(toReport(
            row.balance_due,
            row.currency,
            `receivable:${row.sale_id}`,
          )),
          status: row.status ?? 'open',
          daysOverdue: Math.max(Number(row.days_overdue ?? 0), 0),
        }))
        .sort((a, b) => b.daysOverdue - a.daysOverdue || b.balance - a.balance)
        .slice(0, ROW_LIMIT),
    };
    indicators.push('Créances ouvertes et retard');
  }
  if (visibleIntents.includes('customers')) {
    data.customers = {
      recent: customers.map((customer) => ({
        name: customer.name ?? 'Client',
        createdAt: customer.created_at,
      })),
      note: 'Liste limitée aux clients récents; coordonnées de contact exclues.',
    };
    indicators.push('Clients récents');
  }
  if (visibleIntents.includes('suppliers')) {
    const supplierNames = new Map(suppliers.map((supplier) => [supplier.id, supplier.name ?? 'Fournisseur']));
    const debts = new Map<string, number>();
    for (const purchase of purchases) {
      const supplier = supplierNames.get(purchase.supplier_id ?? '') ?? 'Fournisseur inconnu';
      const due = purchase.balance_due ?? Math.max(
        Number(purchase.total_amount ?? 0) - Number(purchase.paid_amount ?? 0),
        0,
      );
      debts.set(
        supplier,
        (debts.get(supplier) ?? 0) + toReport(due, purchase.currency, `purchase:${purchase.id}`),
      );
    }
    data.supplierDebts = [...debts.entries()]
      .map(([supplier, balance]) => ({ supplier, balance: roundPilotAmount(balance) }))
      .filter((row) => row.balance > 0)
      .sort((a, b) => b.balance - a.balance)
      .slice(0, ROW_LIMIT);
    indicators.push('Soldes dus aux fournisseurs');
  }
  if (visibleIntents.includes('trend')) {
    const current = financialSummary?.revenue ?? 0;
    const previous = summarizePilotFinance({
      sales: baselineSales,
      expenses: [],
      convert: toReport,
    }).revenue;
    data.trend = {
      currentRevenue: roundPilotAmount(current),
      previousRevenue: roundPilotAmount(previous),
      changeAmount: roundPilotAmount(current - previous),
      changePercent: previous > 0
        ? roundPilotAmount(((current - previous) / previous) * 100)
        : null,
      comparisonPeriod: period.baselineFrom && period.baselineTo
        ? { from: period.baselineFrom, to: period.baselineTo }
        : null,
      note: previous === 0
        ? 'Variation en pourcentage non calculable sans ventes sur la période précédente.'
        : null,
    };
    indicators.push('Évolution des ventes versus période précédente équivalente');
  }

  if (unconverted.size > 0) {
    limitations.push(
      `${unconverted.size} montant(s) en autre devise ont été exclus faute de taux de change valide.`,
    );
  }
  if (intents.length === 0) {
    limitations.push('Aucun indicateur métier requis par cette question; aucune donnée business transmise au modèle.');
  }

  return {
    period,
    currency: ctx.defaultCurrency,
    businessId: ctx.businessId,
    intents,
    indicators,
    limitations,
    manipulationDetected: containsPromptManipulation(question),
    data,
  };
}
