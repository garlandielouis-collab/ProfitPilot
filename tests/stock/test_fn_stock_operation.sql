-- Test de la fonction fn_stock_operation avec PERFORM ... IF FOUND
DROP FUNCTION IF EXISTS public.fn_stock_operation_test(
  UUID, public.inventory_movement_type, UUID, UUID, UUID, UUID,
  INTEGER, NUMERIC, public.currency_code, TEXT, UUID, TEXT, UUID
);

CREATE OR REPLACE FUNCTION public.fn_stock_operation_test(
  p_operation_key   UUID,
  p_operation_type  public.inventory_movement_type,
  p_business_id     UUID,
  p_warehouse_id    UUID,
  p_product_id      UUID,
  p_variant_id      UUID,
  p_quantity        INTEGER,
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
  new_quantity    INTEGER,
  product_stock   INTEGER
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_current_qty   INTEGER;
  v_new_qty       INTEGER;
  v_product_stock INTEGER;
BEGIN
  -- Vérification d'existence
  PERFORM 1 FROM public.businesses WHERE id = p_business_id;
  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'BUSINESS_NOT_FOUND', 'Entreprise introuvable.', NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  PERFORM 1 FROM public.products WHERE id = p_product_id AND business_id = p_business_id;
  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'PRODUCT_NOT_FOUND', 'Produit introuvable.', NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  IF p_warehouse_id IS NOT NULL THEN
    PERFORM 1 FROM public.warehouses WHERE id = p_warehouse_id AND business_id = p_business_id;
    IF NOT FOUND THEN
      RETURN QUERY SELECT FALSE, 'WAREHOUSE_NOT_FOUND', 'Entrepôt introuvable.', NULL::INTEGER, NULL::INTEGER;
      RETURN;
    END IF;
  END IF;

  -- Idempotence avec PERFORM ... IF FOUND
  PERFORM 1 FROM public.stock_operations WHERE operation_key = p_operation_key;
  IF FOUND THEN
    SELECT quantity INTO v_new_qty
    FROM public.stock_operations WHERE operation_key = p_operation_key;
    SELECT stock_quantity INTO v_product_stock
    FROM public.products WHERE id = p_product_id;
    RETURN QUERY SELECT TRUE, NULL::TEXT, NULL::TEXT, v_new_qty, v_product_stock;
    RETURN;
  END IF;

  -- Quantité actuelle
  SELECT COALESCE(quantity, 0) INTO v_current_qty
  FROM public.warehouse_stock
  WHERE business_id = p_business_id
    AND warehouse_id = p_warehouse_id
    AND product_id = p_product_id
    AND variant_id IS NOT DISTINCT FROM p_variant_id;

  -- Vérification stock suffisant
  IF p_quantity < 0 AND v_current_qty + p_quantity < 0 THEN
    RETURN QUERY SELECT FALSE, 'INSUFFICIENT_STOCK',
      'Stock insuffisant : ' || v_current_qty || ' disponible, ' || (-p_quantity) || ' demandé.',
      NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  v_new_qty := v_current_qty + p_quantity;

  -- Insertion mouvement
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

  -- Mise à jour products.stock_quantity
  UPDATE public.products
  SET stock_quantity = stock_quantity + p_quantity,
      updated_at = NOW()
  WHERE id = p_product_id;

  -- Enregistrement idempotence
  INSERT INTO public.stock_operations (
    business_id, operation_key, operation_type, warehouse_id,
    product_id, variant_id, quantity, unit_cost, currency,
    reference_type, reference_id, notes, created_by
  )
  VALUES (
    p_business_id, p_operation_key, p_operation_type, p_warehouse_id,
    p_product_id, p_variant_id, p_quantity, p_unit_cost, p_currency,
    p_reference_type, p_reference_id, p_notes, p_created_by
  );

  -- Retour
  SELECT stock_quantity INTO v_product_stock
  FROM public.products WHERE id = p_product_id;

  RETURN QUERY SELECT TRUE, NULL, NULL, v_new_qty, v_product_stock;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_stock_operation_test(
  UUID, public.inventory_movement_type, UUID, UUID, UUID, UUID,
  INTEGER, NUMERIC, public.currency_code, TEXT, UUID, TEXT, UUID
) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_stock_operation_test(
  UUID, public.inventory_movement_type, UUID, UUID, UUID, UUID,
  INTEGER, NUMERIC, public.currency_code, TEXT, UUID, TEXT, UUID
) TO authenticated, service_role;