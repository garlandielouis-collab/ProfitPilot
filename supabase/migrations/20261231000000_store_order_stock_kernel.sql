-- ═════════════════════════════════════════════════════════════════════════════════
-- PROFITPILOT — Confirmation de commande boutique → Noyau transactionnel de stock
--
-- Objectif : faire passer les mutations de stock de confirm_store_order()
-- par le noyau transactionnel (fn_stock_operation) afin d'assurer :
--   • atomicité (tout ou rien),
--   • idempotence (une même commande ne décrémente qu'une fois),
--   • cohérence entre products.stock_quantity et warehouse_stock,
--   • traçabilité dans inventory_movements,
--   • isolation multi-business via RLS préservée.
--
-- Architecture :
--   1. fn_stock_operation() reçoit un paramètre optionnel p_allow_backorders
--      pour préserver le comportement « vente à découvert » existant.
--   2. Nouvelle fonction interne fn_store_order_stock_operation() (SECURITY
--      DEFINER, executable uniquement par service_role) valide la commande,
--      initialise warehouse_stock si nécessaire et délègue au noyau.
--   3. confirm_store_order() est redéfinie pour appeler cette fonction
--      interne au lieu d'effectuer des écritures SQL directes.
--
-- Aucune modification des données existantes. Aucune suppression de fonction.
-- ════════════════════════════════════════════════════════════════════════════════

-- ─────────────────────────────────────────────────────────────────────────────
-- § 1. Ajout de p_allow_backorders à fn_stock_operation()
--      Valeur par défaut FALSE : comportement inchangé pour tous les
--      appelants existants. Lorsqu'elle vaut TRUE, la vérification de stock
--      insuffisant est sautée (vente à découvert préservée).
-- ─────────────────────────────────────────────────────────────────────────────

DROP FUNCTION IF EXISTS public.fn_stock_operation(
  UUID, public.inventory_movement_type, UUID, UUID, UUID, UUID,
  INTEGER, NUMERIC, public.currency_code, TEXT, UUID, TEXT, UUID, BOOLEAN
);

CREATE OR REPLACE FUNCTION public.fn_stock_operation(
  p_operation_key      UUID,
  p_operation_type     public.inventory_movement_type,
  p_business_id        UUID,
  p_warehouse_id       UUID,
  p_product_id         UUID,
  p_variant_id         UUID,
  p_quantity           INTEGER,          -- signé : positif = entrée, négatif = sortie
  p_unit_cost          NUMERIC(20,4) DEFAULT 0,
  p_currency           public.currency_code DEFAULT 'HTG',
  p_reference_type     TEXT DEFAULT NULL,
  p_reference_id       UUID DEFAULT NULL,
  p_notes              TEXT DEFAULT NULL,
  p_created_by         UUID DEFAULT NULL,
  p_allow_backorders   BOOLEAN DEFAULT FALSE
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
  --      Sauf si p_allow_backorders = TRUE (vente à découvert préservée).
  -- ─────────────────────────────────────────────────────────────────────────
  IF p_quantity < 0 AND NOT p_allow_backorders THEN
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

REVOKE ALL ON FUNCTION public.fn_stock_operation(
  UUID, public.inventory_movement_type, UUID, UUID, UUID, UUID,
  INTEGER, NUMERIC, public.currency_code, TEXT, UUID, TEXT, UUID, BOOLEAN
) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_stock_operation(
  UUID, public.inventory_movement_type, UUID, UUID, UUID, UUID,
  INTEGER, NUMERIC, public.currency_code, TEXT, UUID, TEXT, UUID, BOOLEAN
) TO authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- § 2. Fonction interne fn_store_order_stock_operation()
--      Wrapper sécurisé appelé exclusivement par confirm_store_order().
--      SECURITY DEFINER : s'exécute avec les privilèges de son propriétaire
--      pour contourner RLS sur stock_operations dans ce contexte privilégié.
--      Accordée uniquement à service_role (jamais à PUBLIC/anon/authenticated).
-- ─────────────────────────────────────────────────────────────────────────────

DROP FUNCTION IF EXISTS public.fn_store_order_stock_operation(
  UUID, UUID, UUID, UUID, INTEGER, NUMERIC, public.currency_code,
  UUID, TEXT, UUID, BOOLEAN
);

CREATE OR REPLACE FUNCTION public.fn_store_order_stock_operation(
  p_order_id         UUID,
  p_business_id      UUID,
  p_product_id       UUID,
  p_variant_id       UUID,
  p_quantity         INTEGER,   -- quantité commandée (positive)
  p_unit_cost        NUMERIC(20,4),
  p_currency         public.currency_code,
  p_reference_id     UUID,      -- sale_id
  p_notes            TEXT,
  p_created_by       UUID,
  p_allow_backorders BOOLEAN DEFAULT FALSE
)
RETURNS TABLE(
  ok              BOOLEAN,
  error_code      TEXT,
  error_message   TEXT,
  new_quantity    INTEGER,
  product_stock   INTEGER
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order_business UUID;
  v_warehouse_id   UUID;
  v_result         RECORD;
  v_op_key         UUID;
BEGIN
  -- ─────────────────────────────────────────────────────────────────────────
  -- 1. Validation : la commande existe et appartient au business déclaré.
  --      On ne fait jamais confiance à un business_id transmis sans vérification.
  -- ─────────────────────────────────────────────────────────────────────────
  SELECT business_id INTO v_order_business
  FROM public.orders
  WHERE id = p_order_id;

  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'ORDER_NOT_FOUND', 'Commande introuvable.', NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  IF v_order_business IS DISTINCT FROM p_business_id THEN
    RETURN QUERY SELECT FALSE, 'BUSINESS_MISMATCH',
      'Commande appartenant à un autre business.', NULL::INTEGER, NULL::INTEGER;
    RETURN;
  END IF;

  -- ─────────────────────────────────────────────────────────────────────────
  -- 2. Résolution de l'entrepôt : le premier entrepôt du business, ou création
  --      d'un dépôt principal par défaut si aucun n'existe.
  -- ─────────────────────────────────────────────────────────────────────────
  SELECT id INTO v_warehouse_id
  FROM public.warehouses
  WHERE business_id = p_business_id
  ORDER BY is_default DESC, created_at ASC
  LIMIT 1;

  IF v_warehouse_id IS NULL THEN
    INSERT INTO public.warehouses (business_id, name, is_default)
    VALUES (p_business_id, 'Dépôt principal', true)
    RETURNING id INTO v_warehouse_id;
  END IF;

  -- ─────────────────────────────────────────────────────────────────────────
  -- 3. Initialisation de warehouse_stock depuis products.stock_quantity si
  --      aucune ligne n'existe encore pour ce produit/entrepôt.
  --      Le noyau transactionnel lit warehouse_stock pour sa vérification :
  --      sans ligne existante, la quantité lue serait 0 et toute sortie
  --      serait rejetée à tort.
  --
  --      Note : `ON CONFLICT (warehouse_id, product_id, variant_id)` ne
  --      détecte PAS un conflit lorsque variant_id est NULL (NULL ≠ NULL en
  --      PostgreSQL). On vérifie donc l'existence explicitement avec
  --      IS NOT DISTINCT FROM, qui est NULL-safe.
  -- ─────────────────────────────────────────────────────────────────────────
  IF NOT EXISTS (
    SELECT 1 FROM public.warehouse_stock
    WHERE warehouse_id = v_warehouse_id
      AND product_id = p_product_id
      AND variant_id IS NOT DISTINCT FROM p_variant_id
  ) THEN
    INSERT INTO public.warehouse_stock (business_id, warehouse_id, product_id, variant_id, quantity)
    SELECT p_business_id, v_warehouse_id, p_product_id, p_variant_id, p.stock_quantity
    FROM public.products p
    WHERE p.id = p_product_id;
  END IF;

  -- ─────────────────────────────────────────────────────────────────────────
  -- 4. Clé d'idempotence déterministe : même commande + même produit +
  --      même variante = même clé. Une deuxième confirmation ne génère aucune
  --      nouvelle décrémentation.
  -- ─────────────────────────────────────────────────────────────────────────
  v_op_key := (md5(p_order_id::TEXT || ':' || p_product_id::TEXT || ':' || COALESCE(p_variant_id::TEXT, '')))::UUID;

  -- ─────────────────────────────────────────────────────────────────────────
  -- 5. Délégation au noyau transactionnel.
  --      p_quantity est négatif (sortie) pour une vente.
  -- ─────────────────────────────────────────────────────────────────────────
  FOR v_result IN
    SELECT * FROM public.fn_stock_operation(
      v_op_key,
      'sale_out',
      p_business_id,
      v_warehouse_id,
      p_product_id,
      p_variant_id,
      -p_quantity,                   -- signé : négatif = sortie de stock
      p_unit_cost,
      p_currency,
      'sale',
      p_reference_id,
      p_notes,
      p_created_by,
      p_allow_backorders
    )
  LOOP
    RETURN QUERY SELECT v_result.ok, v_result.error_code, v_result.error_message,
                        v_result.new_quantity, v_result.product_stock;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_store_order_stock_operation(
  UUID, UUID, UUID, UUID, INTEGER, NUMERIC, public.currency_code,
  UUID, TEXT, UUID, BOOLEAN
) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_store_order_stock_operation(
  UUID, UUID, UUID, UUID, INTEGER, NUMERIC, public.currency_code,
  UUID, TEXT, UUID, BOOLEAN
) TO service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- § 3. Redéfinition de confirm_store_order()
--      Les mutations de stock (UPDATE products.stock_quantity,
--      INSERT inventory_movements) sont remplacées par des appels à
--      fn_store_order_stock_operation(). Le reste de la fonction est
--      préservé : création de la vente, insertion des sale_items,
--      mise à jour du statut de la commande.
-- ─────────────────────────────────────────────────────────────────────────────

DROP FUNCTION IF EXISTS public.confirm_store_order(UUID);

CREATE OR REPLACE FUNCTION public.confirm_store_order(p_order_id UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order    orders%ROWTYPE;
  v_biz      RECORD;
  v_sale_id  UUID;
  v_invoice  TEXT;
  v_n        BIGINT;
  v_it       RECORD;
  v_cost     NUMERIC(12,2);
  v_rate     NUMERIC;
  v_method   payment_method_type;
  v_currency currency_code;
  v_back     BOOLEAN;
  v_stock    INTEGER;
  v_stock_result RECORD;
BEGIN
  SELECT * INTO v_order FROM orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Commande introuvable.' USING ERRCODE = 'P0002';
  END IF;

  IF v_order.sale_id IS NOT NULL THEN
    RETURN v_order.sale_id;   -- déjà intégrée (idempotence au niveau commande)
  END IF;

  SELECT b.exchange_rate, b.default_currency INTO v_biz
  FROM businesses b WHERE b.id = v_order.business_id;

  v_currency := CASE WHEN upper(COALESCE(v_order.currency, 'HTG')) = 'USD'
                     THEN 'USD' ELSE 'HTG' END::currency_code;

  v_method := CASE lower(COALESCE(v_order.payment_method, 'cash'))
                WHEN 'moncash'  THEN 'MonCash'
                WHEN 'natcash'  THEN 'Natcash'
                WHEN 'card'     THEN 'Card'
                WHEN 'virement' THEN 'Virement'
                ELSE 'Cash'
              END::payment_method_type;

  v_rate := CASE WHEN v_currency = 'USD'
                 THEN COALESCE(v_biz.exchange_rate, 1)
                 ELSE 1 END;

  PERFORM pg_advisory_xact_lock(hashtext('pp_invoice:' || v_order.business_id::TEXT));

  SELECT GREATEST(
           COUNT(*),
           COALESCE(MAX(CASE WHEN s.invoice_number ~ '^INV-\d{4}-\d+$'
                             THEN split_part(s.invoice_number, '-', 3)::BIGINT END), 0)
         ) + 1
    INTO v_n
    FROM sales s
   WHERE s.business_id = v_order.business_id;

  v_invoice := 'INV-' || to_char(NOW(), 'YYYY') || '-' || lpad(v_n::TEXT, 5, '0');

  INSERT INTO sales (
    business_id, invoice_number, customer_id, customer_name, sale_date,
    currency, exchange_rate, payment_method, payment_status,
    subtotal_amount, discount_amount, tax_amount, total_amount, paid_amount,
    notes
  ) VALUES (
    v_order.business_id, v_invoice, v_order.customer_id,
    v_order.customer_name, CURRENT_DATE,
    v_currency, v_rate,
    v_method,
    (CASE WHEN v_order.payment_status = 'paid' THEN 'paid' ELSE 'pending' END)::payment_status_type,
    v_order.subtotal, v_order.discount_amount, 0, v_order.total,
    CASE WHEN v_order.payment_status = 'paid' THEN v_order.total ELSE 0 END,
    'Commande boutique #' || v_order.order_number
  )
  RETURNING id INTO v_sale_id;

  FOR v_it IN
    SELECT oi.product_id, oi.product_name, oi.quantity, oi.unit_price, oi.total_price
    FROM order_items oi
    WHERE oi.order_id = v_order.id
    ORDER BY oi.product_id
  LOOP
    v_cost := 0;

    IF v_it.product_id IS NULL THEN
      RAISE EXCEPTION
        '« % » n''est plus rattaché à une fiche produit : la commande ne peut pas être convertie en vente.',
        v_it.product_name USING ERRCODE = 'P0002';
    END IF;

    SELECT p.stock_quantity, COALESCE(p.purchase_price, 0), COALESCE(p.allow_backorders, FALSE)
      INTO v_stock, v_cost, v_back
      FROM products p
     WHERE p.id = v_it.product_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION
        '« % » n''existe plus dans votre catalogue : recréez la fiche ou annulez la commande.',
        v_it.product_name USING ERRCODE = 'P0002';
    END IF;

    -- Mise à jour du stock via le noyau transactionnel (remplace les écritures
    -- directes sur products.stock_quantity et inventory_movements).
    -- La clé d'idempotence (md5 de order_id:product_id:variant_id) garantit
    -- qu'une même commande ne décrémente qu'une fois, même en cas de rejeu.
    SELECT * INTO v_stock_result
    FROM public.fn_store_order_stock_operation(
      v_order.id,                        -- p_order_id
      v_order.business_id,               -- p_business_id
      v_it.product_id,                   -- p_product_id
      NULL,                              -- p_variant_id (order_items n'a pas de variante)
      v_it.quantity,                     -- p_quantity (positive)
      v_cost,                            -- p_unit_cost
      v_currency,                        -- p_currency
      v_sale_id,                         -- p_reference_id (sale_id)
      'Commande boutique — ' || v_order.order_number,  -- p_notes
      NULL,                              -- p_created_by (sera résolu par auth.uid() si nécessaire)
      v_back                             -- p_allow_backorders
    );

    IF NOT v_stock_result.ok THEN
      -- Annuler toute la transaction : pas de confirmation partielle.
      RAISE EXCEPTION '%', v_stock_result.error_message USING ERRCODE = '23514';
    END IF;

    INSERT INTO sale_items (
      sale_id, business_id, product_id, product_name,
      quantity, unit_price, cost_price,
      discount_percent, discount_amount, tax_rate, tax_amount,
      line_total, currency
    ) VALUES (
      v_sale_id, v_order.business_id, v_it.product_id, v_it.product_name,
      v_it.quantity, v_it.unit_price, v_cost,
      0, 0, 0, 0,
      v_it.total_price, v_currency
    );
  END LOOP;

  UPDATE orders
     SET sale_id = v_sale_id,
         status  = 'confirmed'
   WHERE id = v_order.id;

  RETURN v_sale_id;
END $$;

REVOKE ALL ON FUNCTION public.confirm_store_order(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_store_order(UUID) TO service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- § 4. Commentaires de documentation
-- ─────────────────────────────────────────────────────────────────────────────

COMMENT ON FUNCTION public.fn_store_order_stock_operation(
  UUID, UUID, UUID, UUID, INTEGER, NUMERIC, public.currency_code,
  UUID, TEXT, UUID, BOOLEAN
) IS
  'Wrapper interne appelé par confirm_store_order(). Valide l''appartenance
   de la commande au business, initialise warehouse_stock si nécessaire, et
   délègue les mutations de stock à fn_stock_operation(). SECURITY DEFINER,
   exécutable uniquement par service_role. Ne doit jamais être appelée
   directement depuis l''interface utilisateur.';

COMMENT ON FUNCTION public.confirm_store_order(UUID) IS
  'Confirme une commande boutique : crée la vente, décrémente le stock via
   le noyau transactionnel (fn_store_order_stock_operation), insère les
   sale_items et passe la commande en statut confirmé. Idempotente : une
   commande déjà confirmée retourne son sale_id sans nouvelle mutation.';
