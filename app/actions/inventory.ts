'use server';

import { getBusinessContext } from '../../lib/serverAuth';
import { revalidatePath } from 'next/cache';
import { attempt, UserFacingError, type ActionResult } from '../../lib/actionResult';

// ── Types ─────────────────────────────────────────────────────────────────────

export type InventoryProduct = {
  id: string;
  name: string;
  category: string | null;
  purchase_price: number;
  sale_price: number;
  stock_quantity: number;
  reorder_point: number | null;
  alert_active: boolean;
  currency: 'HTG' | 'USD';
};

export type StockAdjustmentPayload = {
  product_id: string;
  new_quantity: number;
  reason: string;
  /** Entrepôt cible (optionnel : utilise l'entrepôt par défaut si omis) */
  warehouse_id?: string;
};

export type InventoryMovement = {
  id: string;
  product_id: string;
  product_name: string;
  movement_type: string;
  quantity: number;
  unit_cost: number;
  total_cost: number;
  currency: string;
  reference_type: string | null;
  notes: string | null;
  created_at: string;
};

// ── getInventory ──────────────────────────────────────────────────────────────

export async function getInventory(): Promise<InventoryProduct[]> {
  const { supabase, businessId } = await getBusinessContext();

  // Tout est cadré par entreprise : produits comme alertes.
  const [prodRes, alertRes] = await Promise.all([
    supabase
      .from('products')
      .select('id, name, category, purchase_price, sale_price, stock_quantity, currency')
      .eq('business_id', businessId)
      .order('name'),
    supabase
      .from('low_stock_alerts')
      .select('product_id, reorder_point, is_resolved')
      .eq('business_id', businessId),
  ]);

  const alertMap = new Map<string, { reorder_point: number; is_resolved: boolean }>();
  for (const a of alertRes.data ?? []) {
    alertMap.set(a.product_id, {
      reorder_point: a.reorder_point,
      is_resolved:   a.is_resolved,
    });
  }

  return (prodRes.data ?? []).map((p: any) => {
    const alert = alertMap.get(p.id);
    return {
      id:             p.id,
      name:           p.name,
      category:       p.category ?? null,
      purchase_price: Number(p.purchase_price),
      sale_price:     Number(p.sale_price),
      stock_quantity: Number(p.stock_quantity),
      reorder_point:  alert?.reorder_point ?? null,
      alert_active:   alert ? !alert.is_resolved && Number(p.stock_quantity) <= (alert.reorder_point ?? 0) : false,
      currency:       p.currency ?? 'HTG',
    };
  });
}

// ── adjustStock ───────────────────────────────────────────────────────────────

export async function adjustStock(payload: StockAdjustmentPayload): Promise<ActionResult> {
  return attempt(async () => {
  if (!payload.product_id) throw new UserFacingError('Pwodui obligatwa.');
  if (payload.new_quantity < 0) throw new UserFacingError('Kantite pa ka negatif.');
  if (!payload.reason?.trim()) throw new UserFacingError('Rezon ajisteman obligatwa.');

  const { supabase, businessId, userId } = await getBusinessContext();

  // Get current product info
  const { data: product, error: pErr } = await supabase
    .from('products')
    .select('stock_quantity, name, business_id')
    .eq('id', payload.product_id)
    .single();

  if (pErr || !product) throw new UserFacingError('Pwodui pa jwenn.');

  // Verify business ownership (multi-tenant isolation)
  if (product.business_id !== businessId) {
    throw new UserFacingError('Pwodui pa nan enterpriz ou.');
  }

  const qtyBefore = Number(product.stock_quantity);
  const qtyAfter  = payload.new_quantity;
  const diff      = qtyAfter - qtyBefore;

  // Resolve target warehouse: explicit > default > first available
  let warehouseId = payload.warehouse_id;
  if (!warehouseId) {
    const { data: wh } = await supabase
      .from('warehouses')
      .select('id')
      .eq('business_id', businessId)
      .order('is_default', { ascending: false })
      .limit(1)
      .maybeSingle();
    warehouseId = wh?.id ?? null;
  }

  // Idempotency key: deterministic from operation parameters
  // Same parameters = same key = no duplicate application
  const clientRef = `adj-${payload.product_id}-${payload.new_quantity}-${payload.reason.trim().replace(/\s+/g, '-')}`;

  // Call the atomic stock operation kernel via RPC
  const { data: stockResult, error: stockErr } = await supabase
    .rpc('fn_stock_operation', {
      p_operation_key: clientRef,
      p_operation_type: diff >= 0 ? 'adjustment_in' : 'adjustment_out',
      p_business_id: businessId,
      p_warehouse_id: warehouseId,
      p_product_id: payload.product_id,
      p_variant_id: null,
      p_quantity: diff,
      p_unit_cost: 0,
      p_currency: 'HTG',
      p_reference_type: 'adjustment',
      p_reference_id: null,
      p_notes: payload.reason.trim(),
      p_created_by: userId,
    });

  if (stockErr) throw new Error(stockErr.message);
  const stockRow = (stockResult as any[])?.[0];
  if (!stockRow || !stockRow.ok) {
    throw new Error(stockRow?.error_message || 'Échec de l’ajustement de stock.');
  }

  // Record stock_adjustment (métier - séparé de l'idempotence)
  await supabase.from('stock_adjustments').insert({
    business_id:     businessId,
    product_id:      payload.product_id,
    quantity_before: qtyBefore,
    quantity_after:  qtyAfter,
    reason:          payload.reason.trim(),
    created_by:      userId,
  });

  // Resolve or update low_stock_alert
  await supabase
    .from('low_stock_alerts')
    .update({ current_qty: qtyAfter, is_resolved: qtyAfter > 0, resolved_at: qtyAfter > 0 ? new Date().toISOString() : null })
    .eq('product_id', payload.product_id)
    .eq('business_id', businessId)
    .eq('is_resolved', false);

  revalidatePath('/inventory');
  revalidatePath('/products');
  });
}

// ── setReorderPoint ───────────────────────────────────────────────────────────

export async function setReorderPoint(productId: string, reorderPoint: number): Promise<void> {
  const { supabase, businessId } = await getBusinessContext();

  const { data: existing } = await supabase
    .from('low_stock_alerts')
    .select('id')
    .eq('product_id', productId)
    .eq('business_id', businessId)
    .maybeSingle();

  const { data: product } = await supabase
    .from('products')
    .select('stock_quantity')
    .eq('id', productId)
    .single();

  const currentQty = Number(product?.stock_quantity ?? 0);

  if (existing) {
    await supabase
      .from('low_stock_alerts')
      .update({ reorder_point: reorderPoint, current_qty: currentQty, is_resolved: currentQty > reorderPoint })
      .eq('id', existing.id);
  } else {
    await supabase.from('low_stock_alerts').insert({
      business_id:   businessId,
      product_id:    productId,
      reorder_point: reorderPoint,
      current_qty:   currentQty,
      is_resolved:   currentQty > reorderPoint,
    });
  }

  revalidatePath('/inventory');
}

// ── getInventoryMovements ─────────────────────────────────────────────────────
// Derived from sale_items + purchase_items + stock_adjustments
// (does not depend on inventory_movements table permissions)

export async function getInventoryMovements(limit = 50): Promise<InventoryMovement[]> {
  const { supabase, businessId } = await getBusinessContext();

  // All 4 queries in parallel — no waterfall
  const [salesRes, purchRes, adjRes, prodsRes] = await Promise.all([
    supabase
      .from('sale_items')
      .select('id, product_id, product_name, quantity, unit_price, line_total, currency, sale_id, created_at, sales!inner(invoice_number, business_id)')
      .eq('sales.business_id', businessId)
      .order('created_at', { ascending: false })
      .limit(limit),

    supabase
      .from('purchase_items')
      .select('id, product_id, product_name, quantity, unit_cost, line_total, currency, purchase_id, created_at, purchases!inner(po_number, business_id)')
      .eq('purchases.business_id', businessId)
      .order('created_at', { ascending: false })
      .limit(limit),

    supabase
      .from('stock_adjustments')
      .select('id, product_id, quantity_before, quantity_after, reason, created_at')
      .eq('business_id', businessId)
      .order('created_at', { ascending: false })
      .limit(limit),

    // Product names for adjustments — fetched in parallel, not after
    supabase.from('products').select('id, name').eq('business_id', businessId),
  ]);

  const prodNameMap = new Map((prodsRes.data ?? []).map((p: any) => [p.id, p.name]));

  const movements: InventoryMovement[] = [];

  // Sales → sale_out
  for (const r of salesRes.data ?? []) {
    const sale = (r as any).sales;
    movements.push({
      id:             r.id,
      product_id:     r.product_id,
      product_name:   r.product_name ?? '—',
      movement_type:  'sale_out',
      quantity:       Number(r.quantity),
      unit_cost:      Number(r.unit_price),
      total_cost:     Number(r.line_total),
      currency:       r.currency ?? 'HTG',
      reference_type: 'sale',
      notes:          `Vant — ${sale?.invoice_number ?? ''}`,
      created_at:     r.created_at,
    });
  }

  // Purchases → purchase_in
  for (const r of purchRes.data ?? []) {
    const purch = (r as any).purchases;
    movements.push({
      id:             r.id,
      product_id:     r.product_id,
      product_name:   r.product_name ?? '—',
      movement_type:  'purchase_in',
      quantity:       Number(r.quantity),
      unit_cost:      Number(r.unit_cost),
      total_cost:     Number(r.line_total),
      currency:       r.currency ?? 'HTG',
      reference_type: 'purchase',
      notes:          `Acha — ${purch?.po_number ?? ''}`,
      created_at:     r.created_at,
    });
  }

  // Adjustments
  for (const r of adjRes.data ?? []) {
    const diff = Number(r.quantity_after) - Number(r.quantity_before);
    movements.push({
      id:             r.id,
      product_id:     r.product_id,
      product_name:   prodNameMap.get(r.product_id) ?? '—',
      movement_type:  diff >= 0 ? 'adjustment_in' : 'adjustment_out',
      quantity:       Math.abs(diff),
      unit_cost:      0,
      total_cost:     0,
      currency:       'HTG',
      reference_type: 'adjustment',
      notes:          r.reason ?? null,
      created_at:     r.created_at,
    });
  }

  // Sort by date desc and limit
  return movements
    .sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime())
    .slice(0, limit);
}

// ═══════════════════════════════════════════════════════════════════════════
// TRANSFERTS D'ENTREPÔTS
//
// Toutes les mutations passent exclusivement par fn_stock_transfer() (noyau
// transactionnel). Aucune mise à jour directe de products.stock_quantity ou
// warehouse_stock depuis ces actions.
// ═══════════════════════════════════════════════════════════════════════════

export type Warehouse = {
  id: string;
  name: string;
  is_default: boolean;
};

/** Ligne de stock par entrepôt (produits simples : variant_id nul). */
export type TransferStockRow = {
  product_id: string;
  warehouse_id: string;
  quantity: number;
};

export type TransferProduct = {
  id: string;
  name: string;
  sku: string | null;
};

export type TransferContext = {
  warehouses: Warehouse[];
  stock: TransferStockRow[];
  products: TransferProduct[];
};

export type TransferRecord = {
  /** Clé de groupe = operation_key / reference_id des deux mouvements. */
  id: string;
  product_id: string;
  product_name: string;
  source_warehouse_id: string;
  source_name: string;
  dest_warehouse_id: string;
  dest_name: string;
  quantity: number;
  notes: string | null;
  created_at: string;
  status: 'completed';
};

export type CreateTransferPayload = {
  source_warehouse_id: string;
  dest_warehouse_id: string;
  product_id: string;
  quantity: number;
  note?: string;
  /**
   * Clé d'idempotence stable générée côté client pour CETTE soumission.
   * Conservée en cas de nouvelle tentative réseau : un rejeu avec la même clé
   * ne transfère jamais deux fois.
   */
  operation_key: string;
};

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Données nécessaires au formulaire de transfert : entrepôts du business,
 * stock par entrepôt et catalogue produits. Tout est cadré par business_id
 * (les politiques RLS filtrent aussi, mais le filtre explicite reste la
 * défense en profondeur).
 */
export async function getTransferContext(): Promise<TransferContext> {
  const { supabase, businessId } = await getBusinessContext();

  const [whRes, stockRes, prodRes] = await Promise.all([
    supabase
      .from('warehouses')
      .select('id, name, is_default')
      .eq('business_id', businessId)
      .is('deleted_at', null)
      .order('is_default', { ascending: false })
      .order('name', { ascending: true }),
    supabase
      .from('warehouse_stock')
      .select('product_id, warehouse_id, quantity, variant_id')
      .eq('business_id', businessId)
      .is('variant_id', null),
    supabase
      .from('products')
      .select('id, name, sku')
      .eq('business_id', businessId)
      .order('name', { ascending: true }),
  ]);

  if (whRes.error) throw new Error(whRes.error.message);
  if (stockRes.error) throw new Error(stockRes.error.message);
  if (prodRes.error) throw new Error(prodRes.error.message);

  return {
    warehouses: (whRes.data ?? []) as Warehouse[],
    stock: (stockRes.data ?? []).map((r: any) => ({
      product_id: r.product_id,
      warehouse_id: r.warehouse_id,
      quantity: Number(r.quantity ?? 0),
    })),
    products: (prodRes.data ?? []) as TransferProduct[],
  };
}

/**
 * Historique des transferts reconstitué depuis inventory_movements.
 *
 * Chaque transfert produit deux lignes (transfer_out source, transfer_in
 * destination) partageant le même reference_id (= operation_key). On lit les
 * jambes de sortie (une par transfert) et on retrouve la jambe d'entrée pour
 * nommer la destination. Aucune table parallèle.
 */
export async function getTransferHistory(limit = 50): Promise<TransferRecord[]> {
  const { supabase, businessId } = await getBusinessContext();

  const { data: outRows, error: outErr } = await supabase
    .from('inventory_movements')
    .select('id, product_id, warehouse_id, quantity, notes, created_at, reference_id')
    .eq('business_id', businessId)
    .eq('movement_type', 'transfer_out')
    .eq('reference_type', 'stock_transfer')
    .not('reference_id', 'is', null)
    .order('created_at', { ascending: false })
    .limit(limit);

  if (outErr) throw new Error(outErr.message);
  if (!outRows || outRows.length === 0) return [];

  const groupIds = outRows.map((r: any) => r.reference_id as string);

  const [inRes, whRes, prodRes] = await Promise.all([
    supabase
      .from('inventory_movements')
      .select('reference_id, warehouse_id')
      .eq('business_id', businessId)
      .eq('movement_type', 'transfer_in')
      .in('reference_id', groupIds),
    supabase
      .from('warehouses')
      .select('id, name')
      .eq('business_id', businessId),
    supabase
      .from('products')
      .select('id, name')
      .eq('business_id', businessId),
  ]);

  if (inRes.error) throw new Error(inRes.error.message);
  if (whRes.error) throw new Error(whRes.error.message);
  if (prodRes.error) throw new Error(prodRes.error.message);

  const destByGroup = new Map<string, string>();
  for (const r of inRes.data ?? []) {
    if (r.reference_id) destByGroup.set(r.reference_id, r.warehouse_id);
  }
  const whName = new Map((whRes.data ?? []).map((w: any) => [w.id, w.name]));
  const prodName = new Map((prodRes.data ?? []).map((p: any) => [p.id, p.name]));

  return outRows.map((r: any) => {
    const destId = destByGroup.get(r.reference_id) ?? '';
    return {
      id: r.reference_id,
      product_id: r.product_id,
      product_name: prodName.get(r.product_id) ?? 'Produit supprimé',
      source_warehouse_id: r.warehouse_id,
      source_name: whName.get(r.warehouse_id) ?? 'Entrepôt inconnu',
      dest_warehouse_id: destId,
      dest_name: whName.get(destId) ?? 'Entrepôt inconnu',
      quantity: Math.abs(Number(r.quantity ?? 0)),
      notes: r.notes ?? null,
      created_at: r.created_at,
      status: 'completed' as const,
    };
  });
}

/**
 * Exécute un transfert via fn_stock_transfer().
 * Retourne un ActionResult (jamais de message technique levé à l'écran).
 */
export async function createTransfer(
  payload: CreateTransferPayload,
): Promise<ActionResult<{ transfer_id: string }>> {
  return attempt(async () => {
    // ── Validations serveur de tous les identifiants ──────────────────────
    if (!payload.source_warehouse_id || !UUID_RE.test(payload.source_warehouse_id)) {
      throw new UserFacingError('Entrepôt source invalide.');
    }
    if (!payload.dest_warehouse_id || !UUID_RE.test(payload.dest_warehouse_id)) {
      throw new UserFacingError('Entrepôt destination invalide.');
    }
    if (!payload.product_id || !UUID_RE.test(payload.product_id)) {
      throw new UserFacingError('Produit invalide.');
    }
    if (payload.source_warehouse_id === payload.dest_warehouse_id) {
      throw new UserFacingError("L'entrepôt source et la destination doivent être différents.");
    }
    const qty = Math.floor(Number(payload.quantity));
    if (!Number.isFinite(qty) || qty <= 0) {
      throw new UserFacingError('La quantité doit être un nombre entier positif.');
    }
    if (!payload.operation_key || !UUID_RE.test(payload.operation_key)) {
      throw new UserFacingError('Clé d’idempotence invalide.');
    }

    const { supabase, businessId, userId } = await getBusinessContext();

    // Vérification d'appartenance des deux entrepôts au business (défense en
    // profondeur ; la fonction SQL re-vérifie de son côté).
    const { data: whs, error: whErr } = await supabase
      .from('warehouses')
      .select('id, business_id')
      .eq('business_id', businessId)
      .in('id', [payload.source_warehouse_id, payload.dest_warehouse_id]);

    if (whErr) throw new Error(whErr.message);
    const ownedIds = new Set((whs ?? []).map((w: any) => w.id));
    if (!ownedIds.has(payload.source_warehouse_id)) {
      throw new UserFacingError('Entrepôt source introuvable dans votre entreprise.');
    }
    if (!ownedIds.has(payload.dest_warehouse_id)) {
      throw new UserFacingError('Entrepôt destination introuvable dans votre entreprise.');
    }

    // Le produit doit appartenir au business.
    const { data: prod, error: prodErr } = await supabase
      .from('products')
      .select('id, business_id')
      .eq('id', payload.product_id)
      .eq('business_id', businessId)
      .maybeSingle();

    if (prodErr) throw new Error(prodErr.message);
    if (!prod) throw new UserFacingError('Produit introuvable dans votre entreprise.');

    const { data, error } = await supabase.rpc('fn_stock_transfer', {
      p_operation_key: payload.operation_key,
      p_business_id: businessId,
      p_source_warehouse: payload.source_warehouse_id,
      p_dest_warehouse: payload.dest_warehouse_id,
      p_product_id: payload.product_id,
      p_variant_id: null,
      p_quantity: qty,
      p_unit_cost: 0,
      p_currency: 'HTG',
      p_notes: payload.note?.trim() || null,
      p_created_by: userId,
    });

    if (error) throw new Error(error.message);

    const row = (data as any[])?.[0];
    if (!row || row.ok !== true) {
      // Les erreurs fonctionnelles du noyau (stock insuffisant, etc.) portent
      // un message lisible : on le transmet tel quel au marchand.
      throw new UserFacingError(row?.error_message || 'Le transfert a échoué.');
    }

    revalidatePath('/inventory');
    return { transfer_id: payload.operation_key };
  });
}
