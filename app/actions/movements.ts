'use server';

import { getBusinessContext } from '../../lib/serverAuth';

// ── Types ────────────────────────────────────────────────────────────────────

export type MovementCategory =
  | 'all'
  | 'sale'
  | 'purchase'
  | 'adjustment'
  | 'transfer'
  | 'return';

export type MovementDirection = 'in' | 'out' | null;

export type MovementCenterItem = {
  item_id: string;
  group_ref: string | null;
  category: string;
  movement_type: string;
  product_id: string;
  product_name: string | null;
  sku: string | null;
  quantity: number;
  direction: 'in' | 'out' | 'neutral';
  warehouse_id: string | null;
  warehouse_name: string | null;
  source_warehouse_id: string | null;
  source_warehouse_name: string | null;
  dest_warehouse_id: string | null;
  dest_warehouse_name: string | null;
  reference_type: string | null;
  reference_id: string | null;
  notes: string | null;
  created_at: string;
};

export type MovementCenterSummary = {
  totalCount: number;
  totalIn: number;
  totalOut: number;
  transferCount: number;
  transferQty: number;
  lastMovementAt: string | null;
};

export type MovementCenterResult = {
  items: MovementCenterItem[];
  pagination: {
    page: number;
    pageSize: number;
    totalCount: number;
    totalPages: number;
  };
  summary: MovementCenterSummary;
};

export type MovementCenterQuery = {
  search?: string;
  category?: MovementCategory;
  warehouseId?: string | null;
  days?: number | null;
  direction?: MovementDirection;
  page?: number;
  pageSize?: number;
};

export type WarehouseOption = { id: string; name: string };

// ── Entrepôts (filtre) ──────────────────────────────────────────────────────

export async function getWarehouseOptions(): Promise<WarehouseOption[]> {
  const { supabase, businessId } = await getBusinessContext();
  const { data, error } = await supabase
    .from('warehouses')
    .select('id, name')
    .eq('business_id', businessId)
    .is('deleted_at', null)
    .order('is_default', { ascending: false })
    .order('name', { ascending: true });

  if (error) throw new Error(error.message);
  return (data ?? []) as WarehouseOption[];
}

// ── Centre des mouvements (filtrage + pagination serveur) ────────────────────

/**
 * Interroge fn_stock_movement_center(). Tout le filtrage, la recherche,
 * le tri et la pagination sont faits en PostgreSQL ; le client ne reçoit
 * qu'une page + les indicateurs agrégés sur l'ensemble filtré.
 */
export async function getMovementCenter(
  query: MovementCenterQuery = {},
): Promise<MovementCenterResult> {
  const { supabase, businessId } = await getBusinessContext();

  const pageSize = Math.min(Math.max(Number(query.pageSize) || 10, 1), 100);
  const page = Math.max(Number(query.page) || 1, 1);
  const offset = (page - 1) * pageSize;

  const search = query.search?.trim() ? query.search.trim() : null;
  const category = query.category && query.category !== 'all' ? query.category : 'all';
  const warehouseId = query.warehouseId && query.warehouseId !== 'all' ? query.warehouseId : null;
  const days = query.days && query.days > 0 ? query.days : null;
  const direction = query.direction === 'in' || query.direction === 'out' ? query.direction : null;

  const { data, error } = await supabase.rpc('fn_stock_movement_center', {
    p_business_id: businessId,
    p_search: search,
    p_category: category,
    p_warehouse_id: warehouseId,
    p_days: days,
    p_direction: direction,
    p_limit: pageSize,
    p_offset: offset,
  });

  if (error) throw new Error(error.message);

  const rows = (data ?? []) as Record<string, unknown>[];

  const items: MovementCenterItem[] = rows.map(r => ({
    item_id: r.item_id as string,
    group_ref: (r.group_ref as string | null) ?? null,
    category: r.category as string,
    movement_type: r.movement_type as string,
    product_id: r.product_id as string,
    product_name: (r.product_name as string | null) ?? 'Produit supprimé',
    sku: (r.sku as string | null) ?? null,
    quantity: Number(r.quantity ?? 0),
    direction: r.direction as MovementCenterItem['direction'],
    warehouse_id: (r.warehouse_id as string | null) ?? null,
    warehouse_name: (r.warehouse_name as string | null) ?? null,
    source_warehouse_id: (r.source_warehouse_id as string | null) ?? null,
    source_warehouse_name: (r.source_warehouse_name as string | null) ?? null,
    dest_warehouse_id: (r.dest_warehouse_id as string | null) ?? null,
    dest_warehouse_name: (r.dest_warehouse_name as string | null) ?? null,
    reference_type: (r.reference_type as string | null) ?? null,
    reference_id: (r.reference_id as string | null) ?? null,
    notes: (r.notes as string | null) ?? null,
    created_at: r.created_at as string,
  }));

  // Les indicateurs sont répétés sur chaque ligne par la fonction SQL.
  const first = rows[0];
  const totalCount = first ? Number(first.total_count ?? 0) : 0;
  const summary: MovementCenterSummary = {
    totalCount,
    totalIn: first ? Number(first.sum_in_qty ?? 0) : 0,
    totalOut: first ? Number(first.sum_out_qty ?? 0) : 0,
    transferCount: first ? Number(first.transfer_count ?? 0) : 0,
    transferQty: first ? Number(first.transfer_qty ?? 0) : 0,
    lastMovementAt: first ? (first.last_movement_at as string | null) : null,
  };

  return {
    items,
    pagination: {
      page,
      pageSize,
      totalCount,
      totalPages: Math.max(1, Math.ceil(totalCount / pageSize)),
    },
    summary,
  };
}
