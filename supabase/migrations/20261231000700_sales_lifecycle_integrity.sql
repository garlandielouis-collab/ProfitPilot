-- ═══════════════════════════════════════════════════════════════════════════════
-- SALES & RECEIVABLES INTEGRITY — Cycle de vie vente / annulation / remboursement
--
-- Complète les noyaux déjà livrés (SANS les reconstruire) :
--   • fn_record_sale_payment / fn_refund_sale_payment / fn_cancel_sale
--     (20261231000400_payment_integrity)
--   • fn_stock_operation (20261229000000_stock_transactional_kernel)
--
-- Apports :
--   1. Garde d'idempotence au niveau VENTE : index unique partiel sur
--      (business_id, metadata->>'client_ref') — un rejeu réseau concurrent ne
--      peut plus créer deux ventes pour une même référence client (la seule
--      vérification applicative préalable était une lecture non verrouillée).
--   2. fn_void_sale_with_stock() : annulation/remboursement complet atomique
--      d'une vente — rembourse chaque règlement via le noyau paiement, reverse
--      le stock via le noyau stock (mouvements return_in idempotents), préserve
--      la vente / les lignes / les paiements (aucune suppression), et passe la
--      vente en 'refunded' (argent remboursé) ou 'cancelled' (vente à crédit
--      sans règlement). Rejouable sans double effet.
-- ═══════════════════════════════════════════════════════════════════════════════

-- ── 1. Idempotence vente par référence client ─────────────────────────────────
-- Un index UNIQUE partiel : les ventes sans client_ref (la majorité des ventes
-- comptoir) ne sont pas concernées.
CREATE UNIQUE INDEX IF NOT EXISTS uq_sales_business_client_ref
  ON public.sales (business_id, (metadata->>'client_ref'))
  WHERE metadata->>'client_ref' IS NOT NULL;

-- ── 2. Annulation / remboursement / retour stock orchestrés ───────────────────

DROP FUNCTION IF EXISTS public.fn_void_sale_with_stock(UUID, UUID, TEXT, UUID);

CREATE OR REPLACE FUNCTION public.fn_void_sale_with_stock(
  p_business_id UUID,
  p_sale_id     UUID,
  p_reason      TEXT DEFAULT NULL,
  p_actor       UUID DEFAULT NULL
)
RETURNS TABLE (
  ok                     BOOLEAN,
  refusal                TEXT,
  sale_id                UUID,
  sale_status            TEXT,
  refunded_total         NUMERIC,
  stock_items_reversed   INTEGER,
  already_void           BOOLEAN
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_sale          public.sales%ROWTYPE;
  v_pay           RECORD;
  v_refund        RECORD;
  v_item          RECORD;
  v_stock         RECORD;
  v_wh            UUID;
  v_refunded      NUMERIC(20,4) := 0;
  v_items         INTEGER := 0;
  v_key           UUID;
  v_has_payments  BOOLEAN;
  v_final_status  public.payment_status_type;
  v_prior_refunded NUMERIC(20,4) := 0;
BEGIN
  -- Verrouille la vente : annulations/remboursements concurrents sérialisés.
  SELECT * INTO v_sale
    FROM public.sales s
   WHERE s.id = p_sale_id
     AND s.business_id = p_business_id
     AND s.deleted_at IS NULL
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'not_found', p_sale_id, NULL::TEXT, 0::NUMERIC, 0, FALSE;
    RETURN;
  END IF;

  -- Idempotence : vente déjà annulée/remboursée. On ne rejoue PAS les
  -- remboursements ni les retours stock (les clés déterministes les protègent
  -- aussi côté noyau, mais ce garde évite tout travail superflu).
  IF v_sale.payment_status IN ('cancelled', 'refunded') THEN
    SELECT COALESCE(SUM(sp.amount), 0) INTO v_prior_refunded
      FROM public.sale_payments sp
     WHERE sp.sale_id = p_sale_id AND sp.refunded_at IS NOT NULL;

    RETURN QUERY SELECT TRUE, NULL, p_sale_id, v_sale.payment_status::TEXT,
                        v_prior_refunded, 0, TRUE;
    RETURN;
  END IF;

  -- Entrepôt de retour : celui de la vente, sinon l'entrepôt par défaut du
  -- business (une vente ancienne peut avoir warehouse_id = NULL).
  v_wh := v_sale.warehouse_id;
  IF v_wh IS NULL THEN
    SELECT w.id INTO v_wh
      FROM public.warehouses w
     WHERE w.business_id = p_business_id
     ORDER BY w.is_default DESC, w.created_at ASC
     LIMIT 1;
  END IF;

  -- a) Rembourser chaque règlement non encore remboursé, via le noyau paiement
  --    (qui verrouille le paiement + la vente et décrémente paid_amount).
  FOR v_pay IN
    SELECT sp.id, sp.amount
      FROM public.sale_payments sp
     WHERE sp.sale_id = p_sale_id
       AND sp.business_id = p_business_id
       AND sp.refunded_at IS NULL
     ORDER BY sp.created_at
  LOOP
    SELECT * INTO v_refund
      FROM public.fn_refund_sale_payment(
        p_business_id, v_pay.id,
        COALESCE(p_reason, 'Annulation vente'), p_actor
      );
    IF v_refund.ok THEN
      v_refunded := v_refunded + COALESCE(v_refund.refunded_amount, v_pay.amount);
    END IF;
  END LOOP;

  -- b) Retour stock via le noyau stock : une entrée return_in par ligne vendue,
  --    avec clé d'idempotence DÉTERMINISTE (vente + produit + variante) :
  --    un double appel ne reverse jamais deux fois la même ligne.
  IF v_wh IS NOT NULL THEN
    FOR v_item IN
      SELECT si.product_id, si.variant_id, si.quantity
        FROM public.sale_items si
       WHERE si.sale_id = p_sale_id
    LOOP
      v_key := md5(
        'sale-void:' || p_sale_id::TEXT ||
        ':' || v_item.product_id::TEXT ||
        ':' || COALESCE(v_item.variant_id::TEXT, 'null')
      )::UUID;

      SELECT * INTO v_stock
        FROM public.fn_stock_operation(
          v_key,
          'return_in'::public.inventory_movement_type,
          p_business_id,
          v_wh,
          v_item.product_id,
          v_item.variant_id,
          v_item.quantity,
          0::NUMERIC,
          'HTG'::public.currency_code,
          'sale_void',
          p_sale_id,
          COALESCE(p_reason, 'Annulation vente'),
          p_actor
        );

      IF v_stock.ok THEN
        v_items := v_items + 1;
      END IF;
    END LOOP;
  END IF;

  -- c) Statut final : 'refunded' si la vente avait des règlements (remboursés
  --    ou préexistants), sinon 'cancelled' (vente à crédit sans encaissement).
  SELECT EXISTS (
    SELECT 1 FROM public.sale_payments sp WHERE sp.sale_id = p_sale_id
  ) INTO v_has_payments;

  v_final_status := CASE
    WHEN v_has_payments THEN 'refunded'::public.payment_status_type
    ELSE 'cancelled'::public.payment_status_type
  END;

  UPDATE public.sales
     SET payment_status = v_final_status,
         updated_at    = NOW(),
         metadata      = COALESCE(metadata, '{}'::JSONB)
                         || jsonb_build_object(
                              'void_reason', COALESCE(p_reason, 'Annulation'),
                              'voided_by', p_actor,
                              'voided_at', NOW()
                            )
   WHERE id = p_sale_id;

  RETURN QUERY SELECT TRUE, NULL, p_sale_id, v_final_status::TEXT,
                      v_refunded, v_items, FALSE;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_void_sale_with_stock(UUID, UUID, TEXT, UUID)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_void_sale_with_stock(UUID, UUID, TEXT, UUID)
  TO authenticated, service_role;

COMMENT ON FUNCTION public.fn_void_sale_with_stock(UUID, UUID, TEXT, UUID) IS
  'Annule une vente en preservant l historique : rembourse les reglements via fn_refund_sale_payment et reverse le stock via fn_stock_operation (return_in idempotent). Rejouable sans double effet.';
