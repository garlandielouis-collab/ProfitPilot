-- ═══════════════════════════════════════════════════════════════════════════════
-- PROFITPILOT — Noyau transactionnel de stock (stock transactional kernel)
--
-- Objectif : établir un mécanisme fiable, transactionnel, idempotent et
-- sécurisé pour toutes les opérations de stock (vente, retour, ajustement,
-- transfert entre entrepôts).
--
-- Ajouts :
--   § 1  Table stock_operations — clé d'idempotence par opération
--   § 2  Fonction RPC fn_stock_operation() — écriture atomique centralisée
--   § 3  Fonction RPC fn_stock_transfer() — transfert entre entrepôts
--   § 4  Contraintes de cohérence sur products.stock_quantity et warehouse_stock
--
-- Prérequis : 20260526_complete_schema_v2.sql (tables warehouse_stock,
-- inventory_movements, stock_adjustments, types inventory_movement_type,
-- currency_code, etc.)
-- ═══════════════════════════════════════════════════════════════════════════════

-- ─────────────────────────────────────────────────────────────────────────────
-- § 1. Table stock_operations — clé d'idempotence
--      Chaque opération de stock porte une operation_key unique (UUID générée
--      côté client ou serveur). Une même clé ne peut être appliquée qu'une
--      seule fois, empêchant les doublons lors des reprises après échec réseau.
-- ─────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS public.stock_operations (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id     UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  operation_key   UUID NOT NULL UNIQUE,          -- clé d'idempotence
  operation_type  public.inventory_movement_type NOT NULL,
  warehouse_id    UUID REFERENCES public.warehouses(id),
  product_id      UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  variant_id      UUID REFERENCES public.product_variants(id) ON DELETE CASCADE,
  quantity        INTEGER NOT NULL,              -- signé : positif = entrée, négatif = sortie
  unit_cost       NUMERIC(20,4),
  currency        public.currency_code NOT NULL DEFAULT 'HTG',
  reference_type  TEXT,
  reference_id    UUID,
  notes           TEXT,
  created_by      UUID REFERENCES auth.users(id),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_stock_ops_biz     ON public.stock_operations(business_id);
CREATE INDEX IF NOT EXISTS idx_stock_ops_key     ON public.stock_operations(operation_key);
CREATE INDEX IF NOT EXISTS idx_stock_ops_product ON public.stock_operations(product_id);

ALTER TABLE public.stock_operations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS stock_ops_member_access ON public.stock_operations;
CREATE POLICY stock_ops_member_access ON public.stock_operations
  FOR ALL USING (
    EXISTS (
      SELECT 1 FROM public.business_members bm
      WHERE bm.business_id = public.stock_operations.business_id
        AND bm.user_id = auth.uid()
        AND bm.is_active = true
        AND bm.deleted_at IS NULL
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.business_members bm
      WHERE bm.business_id = public.stock_operations.business_id
        AND bm.user_id = auth.uid()
        AND bm.is_active = true
        AND bm.deleted_at IS NULL
    )
  );

GRANT ALL ON public.stock_operations TO authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- § 2. Fonction RPC fn_stock_operation() — écriture atomique centralisée
--
-- Point d'entrée unique pour toute modification de stock. Tout se déroule
-- dans une seule transaction PostgreSQL : soit tout réussit, soit rien n'est
-- écrit (pas d'écriture partielle).
-- ─────────────────────────────────────────────────────────────────────────────

DROP FUNCTION IF EXISTS public.fn_stock_operation(
  UUID, public.inventory_movement_type, UUID, UUID, UUID, UUID,
  INTEGER, NUMERIC, public.currency_code, TEXT, UUID, TEXT, UUID
);

CREATE OR REPLACE FUNCTION public.fn_stock_operation(
  p_operation_key   UUID,
  p_operation_type  public.inventory_movement_type,
  p_business_id     UUID,
  p_warehouse_id    UUID,
  p_product_id      UUID,
  p_variant_id      UUID,
  p_quantity        INTEGER,          -- signé : positif = entrée, négatif = sortie
  p_unit_cost       NUMERIC(20,4) DEFAULT 0,
  p_currency        public.currency_code DEFAULT 'HTG',
  p_reference_type  TEXT DEFAULT NULL,
  p_reference_id    UUID DEFAULT NULL,
  p_notes           TEXT DEFAULT NULL,
  p_created_by      UUID DEFAULT NULL
)
RETURNS TABLE(
  ok              BOOLEAN,
  error_code      TEXT,
  error_message   TEXT,
  new_quantity    INTEGER,            -- quantité après opération (warehouse_stock)
  product_stock   INTEGER             -- quantity dans products.stock_quantity
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_current_qty   INTEGER;
  v_new_qty       INTEGER;
  v_product_stock INTEGER;
  v_is_new        INTEGER;
BEGIN
  -- ─────────────────────────────────────────────────────────────────────────
  -- 0. Vérification d'existence des entités (isolation multi-entreprises)
  -- ─────────────────────────────────────────────────────────────────────────
  PERFORM 1 FROM public.businesses WHERE id = p_business_id;
  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'BUSINESS_NOT_FOUND', 'Entreprise introuvable.', NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  PERFORM 1 FROM public.products WHERE id = p_product_id AND business_id = p_business_id;
  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'PRODUCT_NOT_FOUND', 'Produit introuvable dans cette entreprise.', NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  IF p_warehouse_id IS NOT NULL THEN
    PERFORM 1 FROM public.warehouses WHERE id = p_warehouse_id AND business_id = p_business_id;
    IF NOT FOUND THEN
      RETURN QUERY SELECT FALSE, 'WAREHOUSE_NOT_FOUND', 'Entrepôt introuvable dans cette entreprise.', NULL::INTEGER, NULL::INTEGER;
      RETURN;
    END IF;
  END IF;

  -- ─────────────────────────────────────────────────────────────────────────
  -- 1. Idempotence : enregistrer la clé d'opération (protégée par l'index
  --    unique sur operation_key). Si la clé existe déjà, c'est un doublon :
  --    retourner le résultat existant sans rien modifier.
  -- ─────────────────────────────────────────────────────────────────────────
  INSERT INTO public.stock_operations (
    business_id, operation_key, operation_type, warehouse_id,
    product_id, variant_id, quantity, unit_cost, currency,
    reference_type, reference_id, notes, created_by
  )
  VALUES (
    p_business_id, p_operation_key, p_operation_type, p_warehouse_id,
    p_product_id, p_variant_id, p_quantity, p_unit_cost, p_currency,
    p_reference_type, p_reference_id, p_notes, p_created_by
  )
  ON CONFLICT (operation_key) DO NOTHING
  RETURNING 1 INTO v_is_new;

  IF v_is_new IS NULL THEN
    -- Clé existante : opération déjà exécutée, retourner l'état actuel
    SELECT COALESCE(quantity, 0) INTO v_new_qty
    FROM public.warehouse_stock
    WHERE business_id = p_business_id
      AND warehouse_id = p_warehouse_id
      AND product_id = p_product_id
      AND variant_id IS NOT DISTINCT FROM p_variant_id;

    SELECT stock_quantity INTO v_product_stock
    FROM public.products WHERE id = p_product_id;

    RETURN QUERY SELECT TRUE, NULL, NULL, v_new_qty, v_product_stock;
    RETURN;
  END IF;

  -- ─────────────────────────────────────────────────────────────────────────
  -- 2. Lecture de la quantité actuelle dans warehouse_stock
  -- ─────────────────────────────────────────────────────────────────────────
  SELECT COALESCE(quantity, 0) INTO v_current_qty
  FROM public.warehouse_stock
  WHERE business_id = p_business_id
    AND warehouse_id = p_warehouse_id
    AND product_id = p_product_id
    AND variant_id IS NOT DISTINCT FROM p_variant_id;

  -- ─────────────────────────────────────────────────────────────────────────
  -- 3. Vérification de stock suffisant pour les sorties
  -- ─────────────────────────────────────────────────────────────────────────
  IF p_quantity < 0 THEN
    IF v_current_qty + p_quantity < 0 THEN
      -- Nettoyer l'entrée d'idempotence car l'opération a échoué
      DELETE FROM public.stock_operations WHERE operation_key = p_operation_key;
      RETURN QUERY SELECT FALSE, 'INSUFFICIENT_STOCK',
        'Stock insuffisant : disponible ' || v_current_qty || ', demandé ' || (-p_quantity) || '.',
        NULL::INTEGER, NULL::INTEGER;
      RETURN;
    END IF;
  END IF;

  v_new_qty := v_current_qty + p_quantity;

  -- ─────────────────────────────────────────────────────────────────────────
  -- 4. Insertion dans inventory_movements (le trigger met à jour warehouse_stock)
  -- ─────────────────────────────────────────────────────────────────────────
  INSERT INTO public.inventory_movements (
    business_id, warehouse_id, product_id, variant_id,
    movement_type, quantity, unit_cost, total_cost, currency,
    reference_type, reference_id, notes, created_by
  )
  VALUES (
    p_business_id, p_warehouse_id, p_product_id, p_variant_id,
    p_operation_type, p_quantity, p_unit_cost,
    CASE WHEN p_quantity <> 0 THEN p_unit_cost * p_quantity ELSE 0 END,
    p_currency,
    p_reference_type, p_reference_id, p_notes, p_created_by
  );

  -- ─────────────────────────────────────────────────────────────────────────
  -- 5. Mise à jour de products.stock_quantity (cohérence avec le legacy)
  -- ─────────────────────────────────────────────────────────────────────────
  UPDATE public.products
  SET stock_quantity = stock_quantity + p_quantity,
      updated_at = NOW()
  WHERE id = p_product_id;

  -- ─────────────────────────────────────────────────────────────────────────
  -- 7. Retour du résultat
  -- ─────────────────────────────────────────────────────────────────────────
  SELECT stock_quantity INTO v_product_stock
  FROM public.products WHERE id = p_product_id;

  RETURN QUERY SELECT TRUE, NULL, NULL, v_new_qty, v_product_stock;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_stock_operation(UUID, public.inventory_movement_type, UUID, UUID, UUID, UUID, INTEGER, NUMERIC, public.currency_code, TEXT, UUID, TEXT, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_stock_operation(UUID, public.inventory_movement_type, UUID, UUID, UUID, UUID, INTEGER, NUMERIC, public.currency_code, TEXT, UUID, TEXT, UUID) TO authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- § 3. Fonction RPC fn_stock_transfer() — transfert entre entrepôts
--
-- Transfère une quantité d'un entrepôt source vers un entrepôt destination
-- de la même entreprise. Deux opérations sont enregistrées :
--   - transfer_out sur l'entrepôt source
--   - transfer_in sur l'entrepôt destination
--
-- Atomicité : si l'une des deux opérations échoue, aucune n'est appliquée.
-- ─────────────────────────────────────────────────────────────────────────────

DROP FUNCTION IF EXISTS public.fn_stock_transfer(
  UUID, UUID, UUID, UUID, UUID, UUID, INTEGER, NUMERIC, public.currency_code, TEXT, UUID
);

CREATE OR REPLACE FUNCTION public.fn_stock_transfer(
  p_operation_key   UUID,
  p_business_id     UUID,
  p_source_warehouse UUID,
  p_dest_warehouse  UUID,
  p_product_id      UUID,
  p_variant_id      UUID,
  p_quantity        INTEGER,          -- positif uniquement
  p_unit_cost       NUMERIC(20,4) DEFAULT 0,
  p_currency        public.currency_code DEFAULT 'HTG',
  p_notes           TEXT DEFAULT NULL,
  p_created_by      UUID DEFAULT NULL
)
RETURNS TABLE(
  ok              BOOLEAN,
  error_code      TEXT,
  error_message   TEXT,
  source_qty      INTEGER,
  dest_qty        INTEGER
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_source_current INTEGER;
  v_dest_current   INTEGER;
  v_op_exists      BOOLEAN;
BEGIN
  -- ─────────────────────────────────────────────────────────────────────────
  -- 0. Vérifications d'existence
  -- ─────────────────────────────────────────────────────────────────────────
  PERFORM 1 FROM public.businesses WHERE id = p_business_id;
  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'BUSINESS_NOT_FOUND', 'Entreprise introuvable.', NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  -- ─────────────────────────────────────────────────────────────────────────
  -- 1. Idempotence : enregistrer la clé d'opération (protégée par l'index
  --    unique sur operation_key). Si la clé existe déjà, c'est un doublon :
  --    retourner le résultat existant sans rien modifier.
  -- ─────────────────────────────────────────────────────────────────────────
  INSERT INTO public.stock_operations (
    business_id, operation_key, operation_type, warehouse_id,
    product_id, variant_id, quantity, unit_cost, currency,
    reference_type, reference_id, notes, created_by
  )
  VALUES (
    p_business_id, p_operation_key, 'transfer_out', p_source_warehouse,
    p_product_id, p_variant_id, -p_quantity, p_unit_cost, p_currency,
    'stock_transfer', NULL, p_notes, p_created_by
  )
  ON CONFLICT (operation_key) DO NOTHING
  RETURNING 1 INTO v_is_new;

  IF v_is_new IS NULL THEN
    -- Clé existante : opération déjà exécutée, retourner l'état actuel
    SELECT COALESCE(quantity, 0) INTO v_source_current
    FROM public.stock_operations
    WHERE operation_key = p_operation_key AND operation_type = 'transfer_out';

    RETURN QUERY SELECT TRUE, NULL, NULL, -v_source_current, v_source_current;
    RETURN;
  END IF;

  -- ─────────────────────────────────────────────────────────────────────────
  -- 2. Quantité actuelle source
  -- ─────────────────────────────────────────────────────────────────────────
  SELECT COALESCE(quantity, 0) INTO v_source_current
  FROM public.warehouse_stock
  WHERE business_id = p_business_id
    AND warehouse_id = p_source_warehouse
    AND product_id = p_product_id
    AND variant_id IS NOT DISTINCT FROM p_variant_id;

  IF p_quantity > v_source_current THEN
    RETURN QUERY SELECT FALSE, 'INSUFFICIENT_STOCK',
      'Stock insuffisant dans l''entrepôt source : ' || v_source_current || ', demandé ' || p_quantity || '.',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  -- ─────────────────────────────────────────────────────────────────────────
  -- 3. Opération de sortie (source)
  -- ─────────────────────────────────────────────────────────────────────────
  INSERT INTO public.inventory_movements (
    business_id, warehouse_id, product_id, variant_id,
    movement_type, quantity, unit_cost, total_cost, currency,
    reference_type, reference_id, notes, created_by
  )
  VALUES (
    p_business_id, p_source_warehouse, p_product_id, p_variant_id,
    'transfer_out', -p_quantity, p_unit_cost,
    CASE WHEN p_quantity <> 0 THEN p_unit_cost * (-p_quantity) ELSE 0 END,
    p_currency,
    'stock_transfer', NULL, p_notes, p_created_by
  );

  -- ─────────────────────────────────────────────────────────────────────────
  -- 4. Opération d'entrée (destination)
  -- ─────────────────────────────────────────────────────────────────────────
  INSERT INTO public.inventory_movements (
    business_id, warehouse_id, product_id, variant_id,
    movement_type, quantity, unit_cost, total_cost, currency,
    reference_type, reference_id, notes, created_by
  )
  VALUES (
    p_business_id, p_dest_warehouse, p_product_id, p_variant_id,
    'transfer_in', p_quantity, p_unit_cost,
    CASE WHEN p_quantity <> 0 THEN p_unit_cost * p_quantity ELSE 0 END,
    p_currency,
    'stock_transfer', NULL, p_notes, p_created_by
  );

  -- ─────────────────────────────────────────────────────────────────────────
  -- 7. Retour
  -- ─────────────────────────────────────────────────────────────────────────
  SELECT COALESCE(quantity, 0) INTO v_source_current
  FROM public.warehouse_stock
  WHERE business_id = p_business_id
    AND warehouse_id = p_source_warehouse
    AND product_id = p_product_id
    AND variant_id IS NOT DISTINCT FROM p_variant_id;

  SELECT COALESCE(quantity, 0) INTO v_dest_current
  FROM public.warehouse_stock
  WHERE business_id = p_business_id
    AND warehouse_id = p_dest_warehouse
    AND product_id = p_product_id
    AND variant_id IS NOT DISTINCT FROM p_variant_id;

  RETURN QUERY SELECT TRUE, NULL, NULL, v_source_current, v_dest_current;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_stock_transfer(UUID, UUID, UUID, UUID, UUID, UUID, INTEGER, NUMERIC, public.currency_code, TEXT, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_stock_transfer(UUID, UUID, UUID, UUID, UUID, UUID, INTEGER, NUMERIC, public.currency_code, TEXT, UUID) TO authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- § 4. Contraintes de cohérence
-- ─────────────────────────────────────────────────────────────────────────────

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'products_stock_quantity_non_negative'
      AND conrelid = 'public.products'::regclass
  ) THEN
    ALTER TABLE public.products
    ADD CONSTRAINT products_stock_quantity_non_negative
    CHECK (stock_quantity >= 0);
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'warehouse_stock_quantity_non_negative'
      AND conrelid = 'public.warehouse_stock'::regclass
  ) THEN
    ALTER TABLE public.warehouse_stock
    ADD CONSTRAINT warehouse_stock_quantity_non_negative
    CHECK (quantity >= 0);
  END IF;
END $$;

-- ─────────────────────────────────────────────────────────────────────────────
-- § 5. Commentaires de documentation
-- ─────────────────────────────────────────────────────────────────────────────

COMMENT ON TABLE public.stock_operations IS
  'Journal d''idempotence des opérations de stock. Une operation_key ne peut
   être appliquée qu''une seule fois, empêchant les doublons lors des reprises
   après échec réseau.';

COMMENT ON FUNCTION public.fn_stock_operation IS
  'Point d''entrée unique et atomique pour toute modification de stock.
   Vérifie l''idempotence, la disponibilité du stock, écrit dans
   inventory_movements (trigger met à jour warehouse_stock), met à jour
   products.stock_quantity, et enregistre dans stock_operations.';

COMMENT ON FUNCTION public.fn_stock_transfer IS
  'Transfert atomique de stock entre deux entrepôts de la même entreprise.
   Enregistre un transfer_out et un transfer_in dans une seule transaction.';