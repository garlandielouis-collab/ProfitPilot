'use server';

import { revalidatePath } from 'next/cache';
import { verifyBusinessAccess, getBusinessContext } from '../../lib/serverAuth';
import { createSaleSchema, type CreateSaleInput } from '../../lib/validations';
import { recordSaleEntry } from '../../lib/accounting/posting';
import { logActivity } from '../../lib/activityLog';
import { notify } from '../../lib/notify';
import { makeToReport } from '../../lib/currency';
import { attempt, type ActionResult } from '../../lib/actionResult';

// ── Types (backward compat pour le UI) ────────────────────────────────────────

export type CartItemPayload = {
  product_id: string;
  product_name: string;
  quantity: number;
  unit_price: number;
  discount_percent?: number;
  tax_rate?: number;
};

export type CreateSaleResult =
  | { success: true;  invoiceNumber: string; subtotal: number; discountAmount: number; totalAmount: number }
  | { success: false; errors: Array<{ field: string; message: string }> };

// ── Helpers ───────────────────────────────────────────────────────────────────

type AtomicSaleResult = {
  sale_id: string;
  invoice_number: string;
  subtotal: number;
  discount_amount: number;
  total_amount: number;
  sale_date: string;
  currency: 'HTG' | 'USD';
  exchange_rate: number;
  payment_status: string;
  payment_method: string;
  already_exists: boolean;
  payment_repaired: boolean;
  stock_updates: Array<{
    product_id: string;
    product_name: string;
    stock_quantity: number;
    reorder_point: number | null;
  }>;
};

function isAtomicSaleResult(value: unknown): value is AtomicSaleResult {
  if (!value || typeof value !== 'object') return false;
  const row = value as Record<string, unknown>;
  if (
    typeof row.sale_id !== 'string'
    || typeof row.invoice_number !== 'string'
    || typeof row.sale_date !== 'string'
    || (row.currency !== 'HTG' && row.currency !== 'USD')
    || !Number.isFinite(Number(row.exchange_rate))
    || typeof row.payment_status !== 'string'
    || typeof row.payment_method !== 'string'
    || typeof row.already_exists !== 'boolean'
    || typeof row.payment_repaired !== 'boolean'
    || !Number.isFinite(Number(row.subtotal))
    || !Number.isFinite(Number(row.discount_amount))
    || !Number.isFinite(Number(row.total_amount))
    || !Array.isArray(row.stock_updates)
  ) return false;

  return row.stock_updates.every((update) => {
    if (!update || typeof update !== 'object') return false;
    const stock = update as Record<string, unknown>;
    return typeof stock.product_id === 'string'
      && typeof stock.product_name === 'string'
      && Number.isFinite(Number(stock.stock_quantity))
      && (stock.reorder_point === null || Number.isFinite(Number(stock.reorder_point)));
  });
}

function atomicSaleError(error: { message?: string }): { field: string; message: string } {
  const message = error.message ?? '';
  if (message.includes('INSUFFICIENT_STOCK')) {
    return { field: 'items', message: 'Stock insuffisant pour un ou plusieurs produits.' };
  }
  if (message.includes('WAREHOUSE_REQUIRED')) {
    return { field: 'warehouse_id', message: 'Choisissez un entrepôt avant d’enregistrer cette vente.' };
  }
  if (message.includes('WAREHOUSE_NOT_FOUND')) {
    return { field: 'warehouse_id', message: 'L’entrepôt sélectionné n’est plus disponible.' };
  }
  if (message.includes('CUSTOMER_REQUIRED') || message.includes('CUSTOMER_NOT_FOUND')) {
    return { field: 'customer_id', message: 'Le client de cette vente n’a pas pu être identifié.' };
  }
  if (message.includes('EXCHANGE_RATE_REQUIRED')) {
    return { field: 'currency', message: EXCHANGE_RATE_MISSING_MESSAGE };
  }
  if (message.includes('IDEMPOTENT_SALE_INCOMPLETE')) {
    return { field: 'sale', message: 'Cette vente hors ligne existe déjà mais est incomplète. Contactez le support avant de la renvoyer.' };
  }
  return { field: 'sale', message: 'La vente n’a pas pu être enregistrée. Réessayez.' };
}

/** Non exporté : un fichier 'use server' n'exporte que des fonctions async. */
const EXCHANGE_RATE_MISSING_MESSAGE =
  "Renseignez le taux USD/HTG de l'entreprise (Paramètres) avant d'enregistrer un montant en dollars.";

// ── Main action ───────────────────────────────────────────────────────────────

export async function createSaleAction(input: CreateSaleInput): Promise<ActionResult<CreateSaleResult>> {
  return attempt(async () => {
    const parsed = createSaleSchema.safeParse(input);
    if (!parsed.success) {
      return {
        success: false,
        errors: parsed.error.issues.map((issue) => ({
          field: issue.path.join('.'),
          message: issue.message,
        })),
      };
    }

    const data = parsed.data;
    const ctx = await verifyBusinessAccess(data.business_id);
    const { supabase, userId, businessId } = ctx;
    const today = data.sale_date ?? new Date().toISOString().split('T')[0];

    if (data.payment_status === 'credit' && !data.customer_id && !data.customer_name?.trim()) {
      return {
        success: false,
        errors: [{ field: 'customer_id', message: 'Client requis pour les ventes à crédit.' }],
      };
    }

    const exchangeRate = ctx.exchangeRate;
    const rateMissing = [{ field: 'currency', message: EXCHANGE_RATE_MISSING_MESSAGE }];
    if (data.currency === 'USD' && !ctx.exchangeRateSet) {
      return { success: false, errors: rateMissing };
    }

    const productIds = [...new Set(data.items.map((item) => item.product_id))];
    const { data: products, error: productsError } = await supabase
      .from('products')
      .select('id, purchase_price, currency')
      .in('id', productIds);

    if (productsError) {
      console.error('[sales] unable to load product costs:', productsError.message);
      return {
        success: false,
        errors: [{ field: 'items', message: 'Les coûts des produits n’ont pas pu être vérifiés. Réessayez.' }],
      };
    }

    const variantIds = [...new Set(data.items.flatMap((item) => item.variant_id ? [item.variant_id] : []))];
    const variantCost = new Map<string, number>();
    if (variantIds.length > 0) {
      const { data: variants, error: variantsError } = await supabase
        .from('product_variants')
        .select('id, purchase_price')
        .in('id', variantIds);

      if (variantsError) {
        console.error('[sales] unable to load variant costs:', variantsError.message);
        return {
          success: false,
          errors: [{ field: 'items', message: 'Les coûts des variantes n’ont pas pu être vérifiés. Réessayez.' }],
        };
      }
      for (const variant of variants ?? []) {
        variantCost.set(variant.id, Number(variant.purchase_price ?? 0));
      }
    }

    const productCost = new Map<string, { cost: number; currency: string }>();
    for (const product of products ?? []) {
      productCost.set(product.id, {
        cost: Number(product.purchase_price ?? 0),
        currency: String(product.currency ?? 'HTG').toUpperCase(),
      });
    }

    const lineCosts: number[] = [];
    for (const item of data.items) {
      const variantPurchasePrice = item.variant_id ? (variantCost.get(item.variant_id) ?? 0) : 0;
      if (variantPurchasePrice !== 0) {
        lineCosts.push(variantPurchasePrice);
        continue;
      }

      const product = productCost.get(item.product_id);
      if (!product || !product.cost || product.currency === data.currency) {
        lineCosts.push(product?.cost ?? 0);
        continue;
      }
      if (product.currency !== 'HTG' && product.currency !== 'USD') {
        lineCosts.push(0);
        continue;
      }
      if (!ctx.exchangeRateSet) {
        return { success: false, errors: rateMissing };
      }
      const converted = product.currency === 'USD'
        ? product.cost * exchangeRate
        : product.cost / exchangeRate;
      lineCosts.push(parseFloat(converted.toFixed(4)));
    }

    const payload = {
      warehouse_id: data.warehouse_id ?? null,
      customer_id: data.customer_id ?? null,
      customer_name: data.customer_name ?? null,
      sale_date: today,
      currency: data.currency,
      payment_method: data.payment_method,
      payment_status: data.payment_status,
      discount_percent: data.discount_percent,
      tax_amount: data.tax_amount,
      notes: data.notes ?? null,
      client_ref: data.client_ref ?? null,
      items: data.items.map((item, index) => ({
        product_id: item.product_id,
        variant_id: item.variant_id ?? null,
        product_name: item.product_name,
        sku: item.sku ?? null,
        quantity: item.quantity,
        unit_price: item.unit_price,
        cost_price: lineCosts[index] ?? 0,
        discount_percent: item.discount_percent,
        tax_rate: item.tax_rate,
      })),
    };

    const { data: rpcData, error: rpcError } = await supabase.rpc('pp_create_sale_v2', {
      p_business_id: businessId,
      p_payload: payload,
    });

    if (rpcError) {
      console.error('[sales] atomic creation failed:', rpcError.message);
      return { success: false, errors: [atomicSaleError(rpcError)] };
    }
    if (!isAtomicSaleResult(rpcData)) {
      console.error('[sales] atomic creation returned an invalid response');
      return {
        success: false,
        errors: [{ field: 'sale', message: 'La vente a été traitée, mais sa confirmation est indisponible. Vérifiez la facture avant de réessayer.' }],
      };
    }

    const sale = rpcData;
    if (sale.already_exists) {
      try {
        await recordSaleEntry({
          saleId: sale.sale_id,
          invoiceNumber: sale.invoice_number,
          amount: Number(sale.total_amount),
          isCredit: sale.payment_status === 'credit',
          date: sale.sale_date,
          currency: sale.currency,
          paymentMethod: sale.payment_method,
          exchangeRate: Number(sale.exchange_rate),
        });
      } catch (error) {
        console.error('[accounting] recordSaleEntry retry failed:', (error as Error).message);
      }
      revalidatePath('/sales');
      revalidatePath('/customers');
      revalidatePath('/dettes');
      revalidatePath('/rapports/comptabilite');
      return {
        success: true,
        invoiceNumber: sale.invoice_number,
        subtotal: Number(sale.subtotal),
        discountAmount: Number(sale.discount_amount),
        totalAmount: Number(sale.total_amount),
      };
    }

    for (const update of sale.stock_updates) {
      const quantity = Number(update.stock_quantity);
      const threshold = Number(update.reorder_point) || 5;
      if (quantity <= threshold) {
        void notify({
          companyId: businessId,
          triggeredBy: userId,
          type: 'stock_low',
          title: `Stock faible — ${update.product_name}`,
          body: `Il reste ${quantity} unité${quantity !== 1 ? 's' : ''} en stock.`,
          entity: 'product',
          entityId: update.product_id,
          data: { product: update.product_name, quantity },
        });
      }
    }

    void logActivity({
      action: 'create',
      entity: 'sale',
      entityId: sale.invoice_number,
      newValues: {
        invoice: sale.invoice_number,
        total: Number(sale.total_amount),
        customer: data.customer_name,
        payment: data.payment_method,
      },
    });
    void notify({
      companyId: businessId,
      triggeredBy: userId,
      type: data.payment_status === 'paid' ? 'invoice_paid' : 'sale_created',
      title: data.payment_status === 'paid'
        ? `Facture payée — ${sale.invoice_number}`
        : `Nouvelle vente — ${sale.invoice_number}`,
      body: data.customer_name
        ? `Client : ${data.customer_name} · Montant : ${Number(sale.total_amount).toLocaleString('fr-FR')} ${data.currency}`
        : `Montant : ${Number(sale.total_amount).toLocaleString('fr-FR')} ${data.currency}`,
      entity: 'sale',
      entityId: sale.invoice_number,
      data: {
        invoice: sale.invoice_number,
        total: Number(sale.total_amount),
        currency: data.currency,
        customer: data.customer_name,
      },
    });

    try {
      await recordSaleEntry({
        saleId: sale.sale_id,
        invoiceNumber: sale.invoice_number,
        amount: Number(sale.total_amount),
        isCredit: data.payment_status === 'credit',
        date: today,
        currency: data.currency,
        paymentMethod: data.payment_method,
        exchangeRate: data.currency === 'USD' ? exchangeRate : 1,
      });
    } catch (error) {
      console.error('[accounting] recordSaleEntry failed:', (error as Error).message);
    }

    revalidatePath('/sales');
    revalidatePath('/customers');
    revalidatePath('/dettes');
    revalidatePath('/rapports/comptabilite');

    return {
      success: true,
      invoiceNumber: sale.invoice_number,
      subtotal: Number(sale.subtotal),
      discountAmount: Number(sale.discount_amount),
      totalAmount: Number(sale.total_amount),
    };
  });
}
// ── Total du jour ─────────────────────────────────────────────────────────────

/**
 * Le total encaissé aujourd'hui, et rien d'autre.
 *
 * C'est le chiffre vers lequel « vole » le montant d'une vente qu'on vient
 * d'enregistrer (audit §7, moment 1) : le marchand voit où son argent est allé,
 * et le total s'incrémente sous ses yeux. Une requête minuscule, parce qu'elle
 * part depuis la feuille de vente, sur une connexion irrégulière.
 *
 * Silencieux en cas d'échec : un total indisponible n'est pas une erreur à
 * montrer au milieu d'une vente. On renvoie 0 et la feuille n'affiche rien.
 *
 * Total dans la devise de l'entreprise (`currency`), par `makeToReport` : une
 * vente dans l'autre devise sans taux saisi reste HORS du total et compte dans
 * `unconvertedCount`. Jamais de taux de repli.
 */
export async function getTodaySalesTotal(): Promise<{
  total: number; count: number; currency: string; unconvertedCount?: number;
}> {
  try {
    const { supabase, businessId, exchangeRate, exchangeRateSet, defaultCurrency } = await getBusinessContext();
    const toReport = makeToReport({ exchangeRate, exchangeRateSet, defaultCurrency });

    const start = new Date();
    start.setHours(0, 0, 0, 0);

    const { data } = await supabase
      .from('sales')
      .select('total_amount, currency')
      .eq('business_id', businessId)
      .gte('created_at', start.toISOString());

    const rows = data ?? [];
    let unconvertedCount = 0;
    const total = rows.reduce((sum: number, r: any) => {
      const v = toReport(parseFloat(r.total_amount ?? 0) || 0, r.currency);
      if (v === null) { unconvertedCount += 1; return sum; }
      return sum + v;
    }, 0);

    return { total: parseFloat(total.toFixed(2)), count: rows.length, currency: defaultCurrency, unconvertedCount };
  } catch {
    return { total: 0, count: 0, currency: 'HTG' };
  }
}

// ── Metrics ───────────────────────────────────────────────────────────────────

export type SalesMetrics = {
  monthlyTotal:  number;
  allTimeTotal:  number;
  monthlyCount:  number;
  topClient:     string | null;
  /** Devise des totaux : celle de l'entreprise. */
  currency:      string;
  /** Ventes dans l'autre devise restées hors des totaux, faute de taux saisi. */
  unconvertedCount?: number;
};

export async function getSalesMetrics(): Promise<SalesMetrics> {
  let supabase: any, businessId: string, ctx: Awaited<ReturnType<typeof getBusinessContext>>;
  try {
    ctx = await getBusinessContext();
    supabase = ctx.supabase; businessId = ctx.businessId;
  } catch { return { monthlyTotal: 0, allTimeTotal: 0, monthlyCount: 0, topClient: null, currency: 'HTG' }; }

  const now        = new Date();
  const monthStart = new Date(now.getFullYear(), now.getMonth(), 1).toISOString();

  // Conversion vers la devise de l'entreprise ; `null` = exclu et compté (par
  // id de vente : le mois est inclus dans « depuis le début », une même vente
  // ne compte qu'une fois).
  const convert = makeToReport(ctx);
  const unconverted = new Set<string>();
  const add = (r: any): number => {
    const v = convert(parseFloat(r.total_amount ?? 0) || 0, r.currency);
    if (v === null) { unconverted.add(String(r.id)); return 0; }
    return v;
  };

  const [monthly, allTime] = await Promise.all([
    supabase.from('sales').select('id, total_amount, customer_name, currency')
      .eq('business_id', businessId).gte('created_at', monthStart),
    supabase.from('sales').select('id, total_amount, currency')
      .eq('business_id', businessId),
  ]);

  const sum = (rows: any[] | null) =>
    (rows ?? []).reduce((s: number, r: any) => s + add(r), 0);

  // Top client this month
  const clientTotals: Record<string, number> = {};
  for (const r of monthly.data ?? []) {
    if (r.customer_name) {
      clientTotals[r.customer_name] = (clientTotals[r.customer_name] ?? 0) + add(r);
    }
  }
  const topClient = Object.entries(clientTotals).sort((a, b) => b[1] - a[1])[0]?.[0] ?? null;

  return {
    monthlyTotal: parseFloat(sum(monthly.data).toFixed(2)),
    allTimeTotal: parseFloat(sum(allTime.data).toFixed(2)),
    monthlyCount: (monthly.data ?? []).length,
    topClient,
    currency:         ctx.defaultCurrency,
    unconvertedCount: unconverted.size,
  };
}

// ── CRM data ──────────────────────────────────────────────────────────────────

export type ClientSummary = {
  name:     string;
  /** Dans `currency`, la devise de l'entreprise ; hors ventes inconvertibles. */
  total:    number;
  count:    number;
  lastDate: string;
  methods:  string[];
  currency: string;
  /** Ventes de ce client restées hors de `total`, faute de taux saisi. */
  unconvertedCount?: number;
};

export async function getSalesCRMData(): Promise<ClientSummary[]> {
  let supabase: any, businessId: string, ctx: Awaited<ReturnType<typeof getBusinessContext>>;
  try {
    ctx = await getBusinessContext();
    supabase = ctx.supabase; businessId = ctx.businessId;
  } catch { return []; }

  const convert  = makeToReport(ctx);
  const currency = ctx.defaultCurrency;

  const { data } = await supabase
    .from('sales')
    .select('customer_name, total_amount, currency, payment_method, created_at')
    .eq('business_id', businessId)
    .not('customer_name', 'is', null)
    .order('created_at', { ascending: false });

  const map = new Map<string, ClientSummary>();
  for (const row of (data ?? [])) {
    const name = row.customer_name ?? 'Anonim';
    const amt  = parseFloat(String(row.total_amount ?? 0)) || 0;
    const v    = convert(amt, row.currency);
    if (!map.has(name)) {
      map.set(name, { name, total: 0, count: 0, lastDate: row.created_at, methods: [], currency, unconvertedCount: 0 });
    }
    const c = map.get(name)!;
    if (v === null) c.unconvertedCount = (c.unconvertedCount ?? 0) + 1;
    else c.total += v;
    c.count += 1;
    if (row.created_at > c.lastDate) c.lastDate = row.created_at;
    if (row.payment_method && !c.methods.includes(row.payment_method))
      c.methods.push(row.payment_method);
  }

  return [...map.values()].sort((a, b) => b.total - a.total);
}

// ── Get sales list ────────────────────────────────────────────────────────────

export async function getSalesAction(limit = 50) {
  const { supabase, businessId } = await getBusinessContext();

  const { data, error } = await supabase
    .from('sales')
    .select(`
      id, invoice_number, customer_id, customer_name,
      total_amount, currency, payment_method, payment_status,
      discount_percent, sale_date, created_at
    `)
    .eq('business_id', businessId)
    .order('created_at', { ascending: false })
    .limit(limit);

  if (error) throw new Error(error.message);
  return data ?? [];
}
