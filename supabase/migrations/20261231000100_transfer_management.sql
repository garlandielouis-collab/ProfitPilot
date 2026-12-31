-- ═══════════════════════════════════════════════════════════════════════════════
-- PROFITPILOT — GESTION COMPLÈTE DES TRANSFERTS D'ENTREPÔTS
--
-- Cette migration :
--   1. Rend le trigger d'application des mouvements NULL-safe sur variant_id
--      (les produits simples ont variant_id = NULL ; ON CONFLICT ne détecte pas
--      les conflits NULL en PostgreSQL, ce qui créait des lignes en double).
--   2. Durcit fn_stock_transfer() :
--        • validations source ≠ destination, mêmes business, produit du business,
--          quantité strictement positive ;
--        • idempotence atomique par INSERT ... ON CONFLICT DO NOTHING (plus de
--          race condition entre deux appels concurrents de même clé) ;
--        • la clé d'idempotence sert aussi de reference_id aux deux mouvements,
--          permettant de reconstruire l'historique des transferts SANS table
--          parallèle ;
--        • aucune écriture partielle en cas de stock insuffisant.
--
-- Aucune suppression de table, aucune modification destructive de données.
-- ═══════════════════════════════════════════════════════════════════════════════

-- ─────────────────────────────────────────────────────────────────────────────
-- § 1. Trigger NULL-safe : met à jour la ligne warehouse_stock existante
--      (y compris variant_id NULL) avant de créer une ligne si absente.
--      Préserve exactement la logique d'alerte de stock basse d'origine.
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.fn_apply_inventory_movement()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  -- Mise à jour NULL-safe (IS NOT DISTINCT FROM) de la ligne de stock cible.
  UPDATE public.warehouse_stock
     SET quantity   = quantity + NEW.quantity,
         updated_at = NOW()
   WHERE business_id  = NEW.business_id
     AND warehouse_id = NEW.warehouse_id
     AND product_id   = NEW.product_id
     AND variant_id IS NOT DISTINCT FROM NEW.variant_id;

  -- Aucune ligne correspondante : on la crée avec la quantité du mouvement.
  IF NOT FOUND THEN
    INSERT INTO public.warehouse_stock
      (business_id, warehouse_id, product_id, variant_id, quantity)
    VALUES
      (NEW.business_id, NEW.warehouse_id, NEW.product_id, NEW.variant_id, NEW.quantity);
  END IF;

  -- Alerte de stock bas (identique au comportement historique).
  IF NEW.quantity < 0 THEN
    INSERT INTO public.low_stock_alerts
      (business_id, product_id, warehouse_id, current_qty, reorder_point)
    SELECT NEW.business_id, NEW.product_id, NEW.warehouse_id,
           ws.quantity, p.reorder_point
      FROM public.warehouse_stock ws
      JOIN public.products p ON p.id = NEW.product_id
     WHERE ws.warehouse_id = NEW.warehouse_id
       AND ws.product_id   = NEW.product_id
       AND ws.variant_id IS NOT DISTINCT FROM NEW.variant_id
       AND ws.quantity <= p.reorder_point
       AND p.reorder_point > 0
    ON CONFLICT DO NOTHING;
  END IF;

  RETURN NEW;
END;
$$;

-- Le trigger existe déjà (20260526_complete_schema_v2) ; CREATE OR REPLACE
-- sur la fonction suffit, le trigger pointe déjà vers elle. On le recrée de
-- façon idempotente pour garantir la présence du trigger.
DROP TRIGGER IF EXISTS trg_inventory_movement ON public.inventory_movements;
CREATE TRIGGER trg_inventory_movement
  AFTER INSERT ON public.inventory_movements
  FOR EACH ROW EXECUTE FUNCTION public.fn_apply_inventory_movement();

-- ─────────────────────────────────────────────────────────────────────────────
-- § 2. fn_stock_transfer() durcie
--      Même signature que la version du noyau (11 paramètres) : les appels
--      existants (Server Actions, tests SQL) restent compatibles.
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
  v_is_new         INTEGER;
  v_src_biz        UUID;
  v_dst_biz        UUID;
  v_prod_biz       UUID;
BEGIN
  -- ── 0. Validations d'entrée ────────────────────────────────────────────────
  IF p_quantity IS NULL OR p_quantity <= 0 THEN
    RETURN QUERY SELECT FALSE, 'INVALID_QUANTITY',
      'La quantité transférée doit être un entier strictement positif.',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  IF p_source_warehouse IS NULL OR p_dest_warehouse IS NULL THEN
    RETURN QUERY SELECT FALSE, 'WAREHOUSE_REQUIRED',
      'Les entrepôts source et destination sont obligatoires.',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  IF p_source_warehouse = p_dest_warehouse THEN
    RETURN QUERY SELECT FALSE, 'SAME_WAREHOUSE',
      'L''entrepôt source et l''entrepôt destination doivent être différents.',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  PERFORM 1 FROM public.businesses WHERE id = p_business_id;
  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'BUSINESS_NOT_FOUND', 'Entreprise introuvable.',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  -- Les deux entrepôts doivent exister ET appartenir au business.
  SELECT business_id INTO v_src_biz FROM public.warehouses WHERE id = p_source_warehouse;
  IF v_src_biz IS NULL THEN
    RETURN QUERY SELECT FALSE, 'SOURCE_WAREHOUSE_NOT_FOUND', 'Entrepôt source introuvable.',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;
  IF v_src_biz <> p_business_id THEN
    RETURN QUERY SELECT FALSE, 'CROSS_BUSINESS_WAREHOUSE',
      'L''entrepôt source n''appartient pas à cette entreprise.',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  SELECT business_id INTO v_dst_biz FROM public.warehouses WHERE id = p_dest_warehouse;
  IF v_dst_biz IS NULL THEN
    RETURN QUERY SELECT FALSE, 'DEST_WAREHOUSE_NOT_FOUND', 'Entrepôt destination introuvable.',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;
  IF v_dst_biz <> p_business_id THEN
    RETURN QUERY SELECT FALSE, 'CROSS_BUSINESS_WAREHOUSE',
      'L''entrepôt destination n''appartient pas à cette entreprise.',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  -- Le produit doit exister et appartenir au business.
  SELECT business_id INTO v_prod_biz FROM public.products WHERE id = p_product_id;
  IF v_prod_biz IS NULL THEN
    RETURN QUERY SELECT FALSE, 'PRODUCT_NOT_FOUND', 'Produit introuvable.',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;
  IF v_prod_biz <> p_business_id THEN
    RETURN QUERY SELECT FALSE, 'CROSS_BUSINESS_PRODUCT',
      'Le produit n''appartient pas à cette entreprise.',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  -- ── 1. Idempotence atomique ────────────────────────────────────────────────
  -- La contrainte UNIQUE sur operation_key sérialise les appels concurrents :
  -- un seul INSERT réussit ; les autres reçoivent v_is_new = NULL.
  INSERT INTO public.stock_operations (
    business_id, operation_key, operation_type, warehouse_id,
    product_id, variant_id, quantity, unit_cost, currency,
    reference_type, reference_id, notes, created_by
  )
  VALUES (
    p_business_id, p_operation_key, 'transfer_out', p_source_warehouse,
    p_product_id, p_variant_id, -p_quantity, p_unit_cost, p_currency,
    'stock_transfer', p_operation_key, p_notes, p_created_by
  )
  ON CONFLICT (operation_key) DO NOTHING
  RETURNING 1 INTO v_is_new;

  IF v_is_new IS NULL THEN
    -- Doublon (rejeu ou appel concurrent gagné par un autre) : retourner
    -- l'état actuel sans réappliquer le transfert.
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
    RETURN;
  END IF;

  -- ── 2. Stock source disponible (lecture NULL-safe) ─────────────────────────
  SELECT COALESCE(quantity, 0) INTO v_source_current
    FROM public.warehouse_stock
   WHERE business_id = p_business_id
     AND warehouse_id = p_source_warehouse
     AND product_id = p_product_id
     AND variant_id IS NOT DISTINCT FROM p_variant_id;

  IF p_quantity > v_source_current THEN
    -- Libérer la clé d'idempotence : l'opération a échoué, une nouvelle
    -- tentative après réapprovisionnement doit pouvoir réutiliser la clé.
    DELETE FROM public.stock_operations WHERE operation_key = p_operation_key;
    RETURN QUERY SELECT FALSE, 'INSUFFICIENT_STOCK',
      'Stock insuffisant dans l''entrepôt source : ' || v_source_current ||
      ' disponible(s), ' || p_quantity || ' demandé(s).',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  -- ── 3. Mouvement de sortie (source) ───────────────────────────────────────
  -- reference_id = operation_key : groupe les deux jambes du transfert pour
  -- l'historique (une seule clé de groupe, aucune table supplémentaire).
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
    'stock_transfer', p_operation_key, p_notes, p_created_by
  );

  -- ── 4. Mouvement d'entrée (destination) ───────────────────────────────────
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
    'stock_transfer', p_operation_key, p_notes, p_created_by
  );

  -- ── 5. Quantités finales ───────────────────────────────────────────────────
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

REVOKE ALL ON FUNCTION public.fn_stock_transfer(
  UUID, UUID, UUID, UUID, UUID, UUID, INTEGER, NUMERIC, public.currency_code, TEXT, UUID
) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.fn_stock_transfer(
  UUID, UUID, UUID, UUID, UUID, UUID, INTEGER, NUMERIC, public.currency_code, TEXT, UUID
) TO authenticated, service_role;

COMMENT ON FUNCTION public.fn_stock_transfer(
  UUID, UUID, UUID, UUID, UUID, UUID, INTEGER, NUMERIC, public.currency_code, TEXT, UUID
) IS
  'Transfert atomique de stock entre deux entrepôts d''une même entreprise.
   Idempotent via operation_key (unique). Les deux mouvements transfer_out /
   transfer_in partagent operation_key comme reference_id pour l''historique.';
