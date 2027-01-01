-- ═══════════════════════════════════════════════════════════════════════════════
-- PROFITPILOT — INTÉGRITÉ DES RÈGLEMENTS CLIENTS
--
-- Problèmes historiques confirmés dans le code :
--   • collectOnSale() faisait un UPDATE de verrouillage (claim) AVANT la
--     vérification d'idempotence clientRef : une nouvelle tentative réseau
--     après un acompte partiel (statut 'partial') repassait les gardes et
--     incrémentait paid_amount une 2e fois SANS nouveau versement.
--   • Le trigger legacy trg_sale_payment_update recalcule paid_amount =
--     SUM(sale_payments) après l'insertion ; le code applicatif restaurait
--     ensuite sa propre valeur via une 2e écriture (logique fragile).
--   • Aucune clé d'idempotence persistante et unique sur sale_payments
--     (clientRef enfoui dans notes via ILIKE).
--   • Pas de garde SQL contre le double remboursement ni l'annulation
--     incohérente d'une vente ayant des règlements.
--
-- Cette migration fournit le cœur transactionnel sur les tables EXISTANTES
-- (sales / sale_payments) — aucun deuxième système de paiement :
--   1. sale_payments.idempotency_key + index unique partiel.
--   2. fn_record_sale_payment() : règlement atomique (verrou FOR UPDATE),
--      idempotent par clé, montants/statut/solde cohérents, valeur faisant
--      autorité réaffirmée APRÈS le trigger legacy.
--   3. fn_refund_sale_payment() : remboursement atomique anti-double.
--   4. fn_cancel_sale() : annulation préservant l'historique, refusée tant
--      que des règlements non remboursés existent.
--
-- Aucune donnée détruite ; colonnes ajoutées de façon additive.
-- ═══════════════════════════════════════════════════════════════════════════════

-- ── 1. Colonne d'idempotence + colonnes de remboursement ──────────────────────

ALTER TABLE public.sale_payments
  ADD COLUMN IF NOT EXISTS idempotency_key TEXT;

ALTER TABLE public.sale_payments
  ADD COLUMN IF NOT EXISTS refunded_at   TIMESTAMPTZ;
ALTER TABLE public.sale_payments
  ADD COLUMN IF NOT EXISTS refund_reason TEXT;
ALTER TABLE public.sale_payments
  ADD COLUMN IF NOT EXISTS refunded_by   UUID;

-- Un même règlement logique (clientRef) ne peut être inséré deux fois pour une
-- même vente. Les lignes historiques (clé NULL) ne sont pas concernées.
CREATE UNIQUE INDEX IF NOT EXISTS uq_sale_payments_idem_key
  ON public.sale_payments (sale_id, idempotency_key)
  WHERE idempotency_key IS NOT NULL;

-- ── 2. Cœur atomique d'encaissement ─────────────────────────────────────────

DROP FUNCTION IF EXISTS public.fn_record_sale_payment(
  UUID, UUID, NUMERIC, payment_method_type, TEXT, TEXT, TEXT, UUID
);

CREATE OR REPLACE FUNCTION public.fn_record_sale_payment(
  p_business_id     UUID,
  p_sale_id         UUID,
  p_amount          NUMERIC,            -- NULL = payer le reste dû
  p_method          public.payment_method_type,
  p_idempotency_key TEXT DEFAULT NULL,
  p_reference       TEXT DEFAULT NULL,
  p_notes           TEXT DEFAULT NULL,
  p_received_by     UUID DEFAULT NULL
)
RETURNS TABLE (
  ok             BOOLEAN,
  refusal        TEXT,
  payment_id     UUID,
  amount         NUMERIC,
  currency       public.currency_code,
  paid_amount    NUMERIC,
  payment_status TEXT,
  balance_due    NUMERIC,
  fully_paid     BOOLEAN,
  duplicate      BOOLEAN
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_sale          public.sales%ROWTYPE;
  v_total         NUMERIC(20,4);
  v_paid          NUMERIC(20,4);
  v_rest          NUMERIC(20,4);
  v_amount        NUMERIC(20,4);
  v_new_paid      NUMERIC(20,4);
  v_fully         BOOLEAN;
  v_new_status    public.payment_status_type;
  v_currency      public.currency_code;
  v_existing      public.sale_payments%ROWTYPE;
  v_payment_id    UUID;
BEGIN
  -- Verrouillage de la vente : les règlements concurrents sont sérialisés.
  SELECT * INTO v_sale
    FROM public.sales s
   WHERE s.id = p_sale_id
     AND s.business_id = p_business_id
     AND s.deleted_at IS NULL
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'not_found', NULL::UUID, NULL::NUMERIC, NULL::public.currency_code,
                        NULL::NUMERIC, NULL::TEXT, NULL::NUMERIC, FALSE, FALSE;
    RETURN;
  END IF;

  IF v_sale.payment_status IN ('cancelled', 'refunded') THEN
    RETURN QUERY SELECT FALSE, 'cancelled', NULL::UUID, NULL::NUMERIC, v_sale.currency,
                        v_sale.paid_amount, v_sale.payment_status::TEXT,
                        GREATEST(COALESCE(v_sale.total_amount,0) - COALESCE(v_sale.paid_amount,0), 0),
                        FALSE, FALSE;
    RETURN;
  END IF;

  v_total    := COALESCE(v_sale.total_amount, 0);
  v_paid     := COALESCE(v_sale.paid_amount, 0);
  v_rest     := ROUND(GREATEST(v_total - v_paid, 0), 2);
  v_currency := v_sale.currency;

  -- Idempotence : un règlement déjà enregistré avec cette clé pour cette vente
  -- est retourné tel quel, SANS nouvelle écriture (rejeu réseau / double clic).
  IF p_idempotency_key IS NOT NULL AND btrim(p_idempotency_key) <> '' THEN
    SELECT * INTO v_existing
      FROM public.sale_payments sp
     WHERE sp.sale_id = p_sale_id
       AND sp.idempotency_key = p_idempotency_key
     LIMIT 1;

    IF FOUND THEN
      RETURN QUERY SELECT TRUE, NULL, v_existing.id, v_existing.amount, v_existing.currency,
                          v_paid, v_sale.payment_status::TEXT,
                          v_rest, (v_rest < 0.01), TRUE;
      RETURN;
    END IF;
  END IF;

  -- Montant : NULL / négatif / nul / supérieur au reste → refus (aucune écriture).
  IF p_amount IS NULL THEN
    v_amount := v_rest;
  ELSE
    v_amount := ROUND(p_amount, 2);
  END IF;

  IF v_sale.payment_status = 'paid' OR v_rest < 0.01 THEN
    RETURN QUERY SELECT FALSE, 'already_settled', NULL::UUID, NULL::NUMERIC, v_currency,
                        v_paid, 'paid', 0::NUMERIC, TRUE, FALSE;
    RETURN;
  END IF;

  IF v_amount IS NULL OR v_amount < 0.01 THEN
    RETURN QUERY SELECT FALSE, 'invalid_amount', NULL::UUID, NULL::NUMERIC, v_currency,
                        v_paid, v_sale.payment_status::TEXT, v_rest, FALSE, FALSE;
    RETURN;
  END IF;

  IF v_amount > v_rest + 0.005 THEN
    RETURN QUERY SELECT FALSE, 'exceeds_balance', NULL::UUID, NULL::NUMERIC, v_currency,
                        v_paid, v_sale.payment_status::TEXT, v_rest, FALSE, FALSE;
    RETURN;
  END IF;

  v_fully    := (v_rest - v_amount) < 0.01;
  v_new_paid := CASE WHEN v_fully THEN v_total ELSE ROUND(v_paid + v_amount, 2) END;
  v_new_status := CASE WHEN v_fully THEN 'paid'::public.payment_status_type
                       ELSE 'partial'::public.payment_status_type END;

  -- 1) Insertion du versement. Le trigger legacy peut recalculer sales à partir
  --    de SUM(sale_payments) ; on réaffirmera juste après la valeur faisant
  --    autorité (qui inclut les règlements hors table, ex. customer_transactions).
  INSERT INTO public.sale_payments (
    sale_id, business_id, amount, currency, payment_method,
    reference, notes, received_by, idempotency_key
  ) VALUES (
    p_sale_id, p_business_id, v_amount, v_currency, p_method,
    p_reference, p_notes, p_received_by,
    CASE WHEN p_idempotency_key IS NOT NULL AND btrim(p_idempotency_key) <> ''
         THEN p_idempotency_key ELSE NULL END
  )
  RETURNING id INTO v_payment_id;

  -- 2) Valeur faisant autorité (gagne contre le trigger legacy dans la tx).
  UPDATE public.sales
     SET paid_amount    = v_new_paid,
         payment_status = v_new_status,
         updated_at     = NOW()
   WHERE id = p_sale_id;

  RETURN QUERY SELECT TRUE, NULL, v_payment_id, v_amount, v_currency,
                      v_new_paid, v_new_status::TEXT,
                      CASE WHEN v_fully THEN 0::NUMERIC ELSE ROUND(v_rest - v_amount, 2) END,
                      v_fully, FALSE;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_record_sale_payment(
  UUID, UUID, NUMERIC, payment_method_type, TEXT, TEXT, TEXT, UUID
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_record_sale_payment(
  UUID, UUID, NUMERIC, payment_method_type, TEXT, TEXT, TEXT, UUID
) TO authenticated, service_role;

-- ── 3. Remboursement atomique anti-double ────────────────────────────────────

DROP FUNCTION IF EXISTS public.fn_refund_sale_payment(UUID, UUID, TEXT, UUID);

CREATE OR REPLACE FUNCTION public.fn_refund_sale_payment(
  p_business_id UUID,
  p_payment_id  UUID,
  p_reason      TEXT DEFAULT NULL,
  p_refunded_by UUID DEFAULT NULL
)
RETURNS TABLE (
  ok                BOOLEAN,
  refusal           TEXT,
  payment_id        UUID,
  refunded_amount   NUMERIC,
  sale_id           UUID,
  paid_amount       NUMERIC,
  payment_status    TEXT,
  already_refunded  BOOLEAN
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_pay       public.sale_payments%ROWTYPE;
  v_sale      public.sales%ROWTYPE;
  v_new_paid  NUMERIC(20,4);
  v_status    public.payment_status_type;
BEGIN
  SELECT * INTO v_pay
    FROM public.sale_payments sp
   WHERE sp.id = p_payment_id
     AND sp.business_id = p_business_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'payment_not_found', p_payment_id, NULL::NUMERIC, NULL::UUID,
                        NULL::NUMERIC, NULL::TEXT, FALSE;
    RETURN;
  END IF;

  -- Idempotence remboursement : un remboursement répété ne passe pas deux fois.
  IF v_pay.refunded_at IS NOT NULL THEN
    SELECT * INTO v_sale FROM public.sales s WHERE s.id = v_pay.sale_id;
    RETURN QUERY SELECT TRUE, NULL, v_pay.id, v_pay.amount, v_pay.sale_id,
                        COALESCE(v_sale.paid_amount,0), v_sale.payment_status::TEXT, TRUE;
    RETURN;
  END IF;

  UPDATE public.sale_payments
     SET refunded_at   = NOW(),
         refund_reason = p_reason,
         refunded_by   = p_refunded_by
   WHERE id = p_payment_id;

  -- Verrouiller la vente et reverser le montant remboursé sur le solde payé.
  SELECT * INTO v_sale
    FROM public.sales s
   WHERE s.id = v_pay.sale_id
   FOR UPDATE;

  v_new_paid := ROUND(GREATEST(COALESCE(v_sale.paid_amount,0) - v_pay.amount, 0), 2);
  v_status   := CASE WHEN v_new_paid < 0.01 THEN 'credit'::public.payment_status_type
                     ELSE 'partial'::public.payment_status_type END;

  UPDATE public.sales
     SET paid_amount    = v_new_paid,
         payment_status = v_status,
         updated_at     = NOW()
   WHERE id = v_sale.id;

  RETURN QUERY SELECT TRUE, NULL, v_pay.id, v_pay.amount, v_sale.id,
                      v_new_paid, v_status::TEXT, FALSE;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_refund_sale_payment(UUID, UUID, TEXT, UUID)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_refund_sale_payment(UUID, UUID, TEXT, UUID)
  TO authenticated, service_role;

-- ── 4. Annulation de vente cohérente (historique préservé) ──────────────────

DROP FUNCTION IF EXISTS public.fn_cancel_sale(UUID, UUID, TEXT);

CREATE OR REPLACE FUNCTION public.fn_cancel_sale(
  p_business_id UUID,
  p_sale_id     UUID,
  p_reason      TEXT DEFAULT NULL
)
RETURNS TABLE (
  ok                BOOLEAN,
  refusal           TEXT,
  sale_id           UUID,
  payment_status    TEXT,
  already_cancelled BOOLEAN
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_sale public.sales%ROWTYPE;
  v_paid_count INT;
BEGIN
  SELECT * INTO v_sale
    FROM public.sales s
   WHERE s.id = p_sale_id
     AND s.business_id = p_business_id
     AND s.deleted_at IS NULL
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'not_found', p_sale_id, NULL::TEXT, FALSE;
    RETURN;
  END IF;

  -- Annulation idempotente.
  IF v_sale.payment_status IN ('cancelled', 'refunded') THEN
    RETURN QUERY SELECT TRUE, NULL, v_sale.id, v_sale.payment_status::TEXT, TRUE;
    RETURN;
  END IF;

  -- Une vente ayant des règlements DOIT être remboursée avant annulation :
  -- annuler en laissant les paiements créerait une incohérence de trésorerie.
  SELECT COUNT(*) INTO v_paid_count
    FROM public.sale_payments sp
   WHERE sp.sale_id = p_sale_id
     AND sp.refunded_at IS NULL;

  IF v_paid_count > 0 THEN
    RETURN QUERY SELECT FALSE, 'payments_exist', p_sale_id,
                        v_sale.payment_status::TEXT, FALSE;
    RETURN;
  END IF;

  -- Annulation logique : la ligne vente et l'historique sont conservés.
  UPDATE public.sales
     SET payment_status = 'cancelled'::public.payment_status_type,
         updated_at     = NOW()
   WHERE id = p_sale_id;

  RETURN QUERY SELECT TRUE, NULL, p_sale_id, 'cancelled', FALSE;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_cancel_sale(UUID, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_cancel_sale(UUID, UUID, TEXT) TO authenticated, service_role;

COMMENT ON FUNCTION public.fn_record_sale_payment(UUID, UUID, NUMERIC, payment_method_type, TEXT, TEXT, TEXT, UUID)
  IS 'Règlement client atomique sur vente à crédit : verrou vente, idempotence par clé, solde et statut cohérents.';
COMMENT ON FUNCTION public.fn_refund_sale_payment(UUID, UUID, TEXT, UUID)
  IS 'Remboursement atomique d un règlement avec garde anti-double et réajustement du solde vente.';
COMMENT ON FUNCTION public.fn_cancel_sale(UUID, UUID, TEXT)
  IS 'Annulation logique idempotente d une vente, refusée si des règlements non remboursés subsistent.';
