-- ═══════════════════════════════════════════════════════════════════════════════
-- PROFITPILOT — STOCK MOVEMENT CENTER
--
-- Vue unifiée, paginée et filtrable des mouvements de stock pour la page
-- /inventory/movements.
--
--   • Source unique : inventory_movements (+ products, warehouses).
--   • Les transferts (transfer_out / transfer_in partageant reference_id) sont
--     regroupés en UNE opération d'affichage, les deux lignes comptables restent.
--   • Isolation stricte par business_id ; fonction SECURITY INVOKER (RLS actif).
--   • Recherche / filtres / tri chronologique / pagination côté serveur.
--   • Les indicateurs (total, entrées, sorties, transferts, dernier mouvement)
--     portent sur l'ensemble filtré, pas seulement la page courante, via un
--     agrégat LATERAL global.
--
-- Aucune table dupliquée, aucune donnée modifiée.
-- ═══════════════════════════════════════════════════════════════════════════════

-- Index composite couvrant le parcours business + tri chronologique.
CREATE INDEX IF NOT EXISTS idx_invmov_biz_created
  ON public.inventory_movements (business_id, created_at DESC);

DROP FUNCTION IF EXISTS public.fn_stock_movement_center(
  UUID, TEXT, TEXT, UUID, INTEGER, TEXT, INTEGER, INTEGER
);

CREATE OR REPLACE FUNCTION public.fn_stock_movement_center(
  p_business_id   UUID,
  p_search        TEXT    DEFAULT NULL,
  p_category      TEXT    DEFAULT 'all',
  p_warehouse_id  UUID    DEFAULT NULL,
  p_days          INTEGER DEFAULT NULL,
  p_direction     TEXT    DEFAULT NULL,
  p_limit         INTEGER DEFAULT 25,
  p_offset        INTEGER DEFAULT 0
)
RETURNS TABLE (
  item_id                 UUID,
  group_ref               UUID,
  category                TEXT,
  movement_type           TEXT,
  product_id              UUID,
  product_name            TEXT,
  sku                     TEXT,
  quantity                INTEGER,
  direction               TEXT,
  warehouse_id            UUID,
  warehouse_name          TEXT,
  source_warehouse_id     UUID,
  source_warehouse_name   TEXT,
  dest_warehouse_id       UUID,
  dest_warehouse_name     TEXT,
  reference_type          TEXT,
  reference_id            UUID,
  notes                   TEXT,
  created_at              TIMESTAMPTZ,
  total_count             BIGINT,
  sum_in_qty              NUMERIC,
  sum_out_qty             NUMERIC,
  transfer_count          BIGINT,
  transfer_qty            NUMERIC,
  last_movement_at        TIMESTAMPTZ
)
LANGUAGE sql
STABLE
AS $$
  WITH
  normal_mov AS (
    SELECT
      im.id                AS item_id,
      im.reference_id      AS group_ref,
      CASE im.movement_type
        WHEN 'sale_out'       THEN 'sale'
        WHEN 'purchase_in'    THEN 'purchase'
        WHEN 'adjustment_in'  THEN 'adjustment'
        WHEN 'adjustment_out' THEN 'adjustment'
        WHEN 'return_in'      THEN 'return'
        WHEN 'return_out'     THEN 'return'
        ELSE 'other'
      END                  AS category,
      im.movement_type::TEXT AS movement_type,
      im.product_id,
      p.name               AS product_name,
      p.sku                AS sku,
      ABS(im.quantity)     AS quantity,
      CASE WHEN im.quantity > 0 THEN 'in' ELSE 'out' END AS direction,
      im.warehouse_id,
      w.name               AS warehouse_name,
      CAST(NULL AS UUID)   AS source_warehouse_id,
      CAST(NULL AS TEXT)   AS source_warehouse_name,
      CAST(NULL AS UUID)   AS dest_warehouse_id,
      CAST(NULL AS TEXT)   AS dest_warehouse_name,
      im.reference_type,
      im.reference_id,
      im.notes,
      im.created_at
    FROM public.inventory_movements im
    LEFT JOIN public.products   p ON p.id = im.product_id
    LEFT JOIN public.warehouses w ON w.id = im.warehouse_id
    WHERE im.business_id = p_business_id
      AND im.movement_type NOT IN ('transfer_in', 'transfer_out')
  ),
  transfer_mov AS (
    SELECT
      out_m.id              AS item_id,
      out_m.reference_id    AS group_ref,
      'transfer'            AS category,
      'transfer'            AS movement_type,
      out_m.product_id,
      p.name                AS product_name,
      p.sku                 AS sku,
      ABS(out_m.quantity)   AS quantity,
      'neutral'             AS direction,
      out_m.warehouse_id,
      ws.name               AS warehouse_name,
      out_m.warehouse_id    AS source_warehouse_id,
      ws.name               AS source_warehouse_name,
      in_m.warehouse_id     AS dest_warehouse_id,
      wd.name               AS dest_warehouse_name,
      out_m.reference_type,
      out_m.reference_id,
      out_m.notes,
      out_m.created_at
    FROM public.inventory_movements out_m
    LEFT JOIN public.inventory_movements in_m
           ON in_m.reference_id = out_m.reference_id
          AND in_m.movement_type = 'transfer_in'
          AND in_m.business_id  = out_m.business_id
    LEFT JOIN public.products   p  ON p.id  = out_m.product_id
    LEFT JOIN public.warehouses ws ON ws.id = out_m.warehouse_id
    LEFT JOIN public.warehouses wd ON wd.id = in_m.warehouse_id
    WHERE out_m.business_id = p_business_id
      AND out_m.movement_type = 'transfer_out'
  ),
  unified AS (
    SELECT * FROM normal_mov
    UNION ALL
    SELECT * FROM transfer_mov
  ),
  filtered AS (
    SELECT u.*
    FROM unified u
    WHERE
      (
        NULLIF(btrim(COALESCE(p_search, '')), '') IS NULL
        OR u.product_name ILIKE '%' || btrim(p_search) || '%'
        OR u.sku ILIKE '%' || btrim(p_search) || '%'
      )
      AND (COALESCE(p_category, 'all') = 'all' OR u.category = p_category)
      AND (
        p_warehouse_id IS NULL
        OR u.warehouse_id = p_warehouse_id
        OR u.dest_warehouse_id = p_warehouse_id
      )
      AND (
        p_days IS NULL OR p_days <= 0
        OR u.created_at >= NOW() - make_interval(days => p_days)
      )
      AND (p_direction IS NULL OR u.direction = p_direction)
  ),
  totals AS (
    SELECT
      COUNT(*) AS g_total,
      COALESCE(SUM(CASE WHEN category <> 'transfer' AND direction = 'in'
                        THEN quantity ELSE 0 END), 0)  AS g_in,
      COALESCE(SUM(CASE WHEN category <> 'transfer' AND direction = 'out'
                        THEN quantity ELSE 0 END), 0)  AS g_out,
      COALESCE(SUM(CASE WHEN category = 'transfer' THEN 1 ELSE 0 END), 0) AS g_tcount,
      COALESCE(SUM(CASE WHEN category = 'transfer' THEN quantity ELSE 0 END), 0) AS g_tqty,
      MAX(created_at) AS g_last
    FROM filtered
  )
  SELECT
    f.item_id,
    f.group_ref,
    f.category,
    f.movement_type,
    f.product_id,
    f.product_name,
    f.sku,
    f.quantity,
    f.direction,
    f.warehouse_id,
    f.warehouse_name,
    f.source_warehouse_id,
    f.source_warehouse_name,
    f.dest_warehouse_id,
    f.dest_warehouse_name,
    f.reference_type,
    f.reference_id,
    f.notes,
    f.created_at,
    t.g_total::BIGINT,
    t.g_in,
    t.g_out,
    t.g_tcount::BIGINT,
    t.g_tqty,
    t.g_last
  FROM (
    SELECT f0.*
    FROM filtered f0
    ORDER BY f0.created_at DESC, f0.item_id DESC
    LIMIT GREATEST(COALESCE(p_limit, 25), 1)
    OFFSET GREATEST(COALESCE(p_offset, 0), 0)
  ) f
  CROSS JOIN totals t
  ORDER BY f.created_at DESC, f.item_id DESC;
$$;

REVOKE ALL ON FUNCTION public.fn_stock_movement_center(
  UUID, TEXT, TEXT, UUID, INTEGER, TEXT, INTEGER, INTEGER
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.fn_stock_movement_center(
  UUID, TEXT, TEXT, UUID, INTEGER, TEXT, INTEGER, INTEGER
) TO authenticated, service_role;

COMMENT ON FUNCTION public.fn_stock_movement_center(
  UUID, TEXT, TEXT, UUID, INTEGER, TEXT, INTEGER, INTEGER
) IS
  'Centre des mouvements de stock : vue unifiée paginée avec transferts regroupés, filtres serveur et indicateurs globaux sur le jeu filtré.';
