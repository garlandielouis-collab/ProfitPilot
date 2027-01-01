-- ═══════════════════════════════════════════════════════════════════════════════
-- PROFITPILOT — MISE À JOUR ABSOLUE DE QUANTITÉ PRODUIT VIA LE NOYAU STOCK
--
-- Problème : updateProductAction() écrivait directement products.stock_quantity
-- avec une valeur absolue, sans mouvement tracé ni calcul atomique du delta.
--
-- Solution : fn_set_product_stock_absolute()
--   1. Verrouille la ligne produit (SELECT ... FOR UPDATE) et vérifie le business ;
--   2. Calcule le delta à partir de la quantité RÉELLEMENT verrouillée
--      (jamais une lecture TypeScript suivie d'un calcul) ;
--   3. No-op si la cible égale la quantité actuelle ;
--   4. Résout un entrepôt (explicite, par défaut, ou crée « Dépôt principal »)
--      et réconcilie une ligne warehouse_stock manquante avec le total produit ;
--   5. Applique le delta via fn_stock_operation() (mouvement + stock_operations
--      + warehouse_stock + products.stock_quantity) ;
--   6. Toute erreur métier est levée (RAISE) : la transaction RPC est entièrement
--      annulée, sans écriture partielle.
--
-- Aucune modification destructive. Aucun affaiblissement RLS.
-- ═══════════════════════════════════════════════════════════════════════════════

DROP FUNCTION IF EXISTS public.fn_set_product_stock_absolute(
  UUID, UUID, INTEGER, UUID, TEXT, UUID, UUID
);

CREATE OR REPLACE FUNCTION public.fn_set_product_stock_absolute(
  p_business_id      UUID,
  p_product_id       UUID,
  p_target_quantity  INTEGER,
  p_warehouse_id     UUID DEFAULT NULL,
  p_notes            TEXT DEFAULT NULL,
  p_created_by       UUID DEFAULT NULL,
  p_operation_key    UUID DEFAULT NULL
)
RETURNS TABLE(
  ok               BOOLEAN,
  error_code       TEXT,
  error_message    TEXT,
  previous_qty     INTEGER,
  target_qty       INTEGER,
  delta            INTEGER,
  operation_key    UUID,
  movement_created BOOLEAN
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_current   INTEGER;
  v_prod_biz  UUID;
  v_wh        UUID;
  v_wh_biz    UUID;
  v_key       UUID;
  v_delta     INTEGER;
  v_op        RECORD;
BEGIN
  -- ── 1. Validation de la cible ──────────────────────────────────────────────
  IF p_target_quantity IS NULL OR p_target_quantity < 0 THEN
    RAISE EXCEPTION 'La quantité cible doit être un nombre entier positif ou nul.'
      USING ERRCODE = 'P0003';
  END IF;

  -- ── 2. Verrouillage produit + isolation business ──────────────────────────
  SELECT p.stock_quantity, p.business_id
    INTO v_current, v_prod_biz
    FROM public.products p
   WHERE p.id = p_product_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produit introuvable.'
      USING ERRCODE = 'P0002';
  END IF;

  IF v_prod_biz IS DISTINCT FROM p_business_id THEN
    RAISE EXCEPTION 'Ce produit n’appartient pas à votre entreprise.'
      USING ERRCODE = '42501';
  END IF;

  v_delta := p_target_quantity - v_current;

  -- ── 3. No-op si identique : aucun mouvement artificiel ────────────────────
  IF v_delta = 0 THEN
    RETURN QUERY SELECT TRUE, 'NO_CHANGE', NULL,
                        v_current, p_target_quantity, 0, NULL::UUID, FALSE;
    RETURN;
  END IF;

  -- ── 4. Résolution de l'entrepôt ───────────────────────────────────────────
  IF p_warehouse_id IS NOT NULL THEN
    SELECT w.business_id INTO v_wh_biz
      FROM public.warehouses w
     WHERE w.id = p_warehouse_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Entrepôt introuvable.'
        USING ERRCODE = 'P0002';
    END IF;
    IF v_wh_biz IS DISTINCT FROM p_business_id THEN
      RAISE EXCEPTION 'Cet entrepôt n’appartient pas à votre entreprise.'
        USING ERRCODE = '42501';
    END IF;
    v_wh := p_warehouse_id;
  ELSE
    SELECT w.id INTO v_wh
      FROM public.warehouses w
     WHERE w.business_id = p_business_id
     ORDER BY w.is_default DESC, w.created_at ASC
     LIMIT 1;

    -- Un commerce peut n'avoir aucun entrepôt (comme dans le flux achat) :
    -- on matérialise l'entrepôt principal plutôt que d'échouer.
    IF v_wh IS NULL THEN
      INSERT INTO public.warehouses (business_id, name, is_default)
      VALUES (p_business_id, 'Dépôt principal', TRUE)
      RETURNING id INTO v_wh;
    END IF;
  END IF;

  -- Réconciliation d'une ligne warehouse_stock manquante avec le total produit
  -- verrouillé : sans cela, le noyau lirait 0 et rejetterait une correction
  -- à la baisse pour un produit legacy jamais ventilé en entrepôt.
  IF NOT EXISTS (
    SELECT 1 FROM public.warehouse_stock ws
     WHERE ws.warehouse_id = v_wh
       AND ws.product_id   = p_product_id
       AND ws.variant_id IS NOT DISTINCT FROM NULL
  ) THEN
    INSERT INTO public.warehouse_stock
      (business_id, warehouse_id, product_id, variant_id, quantity)
    VALUES
      (p_business_id, v_wh, p_product_id, NULL, v_current);
  END IF;

  -- ── 5. Clé d'opération (fournie ou générée pour ce delta) ─────────────────
  v_key := COALESCE(p_operation_key, gen_random_uuid());

  -- ── 6. Application via le noyau transactionnel ────────────────────────────
  -- Appel explicite de la forme à 14 paramètres (avec p_allow_backorders=FALSE)
  -- pour lever toute ambiguïté de surcharge.
  SELECT * INTO v_op
    FROM public.fn_stock_operation(
      v_key,
      CASE WHEN v_delta > 0 THEN 'adjustment_in'::public.inventory_movement_type
           ELSE 'adjustment_out'::public.inventory_movement_type END,
      p_business_id,
      v_wh,
      p_product_id,
      NULL::UUID,
      v_delta,
      0::NUMERIC,
      'HTG'::public.currency_code,
      'product_absolute_set'::TEXT,
      p_product_id,
      COALESCE(p_notes, 'Mise à jour de la quantité produit (valeur absolue)'),
      p_created_by,
      FALSE
    );

  IF v_op.ok IS NOT TRUE THEN
    -- Lever plutôt que retourner : annule aussi la création d'entrepôt /
    -- l'amorçage warehouse_stock éventuels de cette transaction.
    RAISE EXCEPTION '%', COALESCE(v_op.error_message, 'La mise à jour du stock a échoué.')
      USING ERRCODE = 'P0005';
  END IF;

  RETURN QUERY SELECT TRUE, NULL, NULL,
                      v_current, p_target_quantity, v_delta, v_key, TRUE;
END;
$$;

-- ── Permissions explicites (mêmes rôles que le noyau) ───────────────────────
REVOKE ALL ON FUNCTION public.fn_set_product_stock_absolute(
  UUID, UUID, INTEGER, UUID, TEXT, UUID, UUID
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.fn_set_product_stock_absolute(
  UUID, UUID, INTEGER, UUID, TEXT, UUID, UUID
) TO authenticated, service_role;

COMMENT ON FUNCTION public.fn_set_product_stock_absolute(
  UUID, UUID, INTEGER, UUID, TEXT, UUID, UUID
) IS
  'Définit la quantité absolue d un produit en calculant atomiquement le delta sous verrou FOR UPDATE, puis applique l ajustement via fn_stock_operation. No-op si la cible est identique. Isole par business et annule tout en cas d erreur.';
