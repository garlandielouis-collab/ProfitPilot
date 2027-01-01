-- ═══════════════════════════════════════════════════════════════════════════════
-- EXPENSES & CASH MANAGEMENT — Intégrité des règlements de dépenses
--
-- Problème corrigé : markExpensePaid() lisait le statut puis faisait un UPDATE
-- inconditionnel, SANS clé d'idempotence ; l'écriture de journal de règlement
-- n'avait pas de settlementId. Un double clic / une répétition réseau / une
-- concurrence pouvaient faire passer deux fois une dépense en payée et poster
-- deux écritures de règlement.
--
-- Ce cœur SQL rend la transition de statut ATOMIQUE (verrou FOR UPDATE),
-- idempotente (clé de règlement par dépense + garde statut), et conserve
-- méthode / référence / date de paiement. Le journal comptable reste le grand
-- livre de trésorerie (recordExpensePaymentEntry avec settlement_id déterministe)
-- : aucune table de mouvements parallèle, donc aucun double comptage.
-- ═══════════════════════════════════════════════════════════════════════════════

-- ── Colonnes de règlement (additif, non destructif) ───────────────────────────
ALTER TABLE public.expenses
  ADD COLUMN IF NOT EXISTS payment_ref      TEXT;
ALTER TABLE public.expenses
  ADD COLUMN IF NOT EXISTS paid_at          TIMESTAMPTZ;
ALTER TABLE public.expenses
  ADD COLUMN IF NOT EXISTS payment_key      TEXT;

-- Une même clé de règlement ne peut être utilisée qu'une fois par business.
CREATE UNIQUE INDEX IF NOT EXISTS uq_expenses_payment_key
  ON public.expenses (business_id, payment_key)
  WHERE payment_key IS NOT NULL;

-- ── Paiement atomique d'une dépense ───────────────────────────────────────────

DROP FUNCTION IF EXISTS public.fn_pay_expense(UUID, UUID, payment_method_type, TEXT, TEXT, UUID);

CREATE OR REPLACE FUNCTION public.fn_pay_expense(
  p_business_id     UUID,
  p_expense_id      UUID,
  p_method          public.payment_method_type DEFAULT NULL,
  p_reference       TEXT DEFAULT NULL,
  p_idempotency_key TEXT DEFAULT NULL,
  p_actor           UUID DEFAULT NULL
)
RETURNS TABLE (
  ok              BOOLEAN,
  refusal         TEXT,
  expense_id      UUID,
  amount          NUMERIC,
  currency        public.currency_code,
  payment_method  TEXT,
  payment_status  TEXT,
  settlement_id   UUID,
  duplicate       BOOLEAN
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_exp           public.expenses%ROWTYPE;
  v_method        public.payment_method_type;
  v_settlement    UUID;
BEGIN
  -- Verrouille la dépense : deux règlements concurrents sont sérialisés.
  SELECT * INTO v_exp
    FROM public.expenses e
   WHERE e.id = p_expense_id
     AND e.business_id = p_business_id
     AND e.deleted_at IS NULL
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'not_found', p_expense_id, NULL::NUMERIC,
                        NULL::public.currency_code, NULL::TEXT, NULL::TEXT, NULL::UUID, FALSE;
    RETURN;
  END IF;

  -- Identifiant de règlement DÉTERMINISTE par dépense : le journal utilise la
  -- même clé settlement_id, donc une répétition est aussi dédupliquée côté
  -- écriture comptable (uq_je_document_event).
  v_settlement := md5('expense-pay:' || p_expense_id::TEXT)::UUID;

  -- Déjà payée : rejeu idempotent si la clé correspond (ou si appel sans clé
  -- sur un règlement déjà effectué) ; sinon refus explicite de double paiement.
  IF v_exp.payment_status = 'paid' THEN
    IF p_idempotency_key IS NOT NULL
       AND v_exp.payment_key IS NOT NULL
       AND v_exp.payment_key = p_idempotency_key THEN
      RETURN QUERY SELECT TRUE, NULL, p_expense_id, v_exp.amount, v_exp.currency,
                          COALESCE(v_exp.payment_method::TEXT, 'Cash'), 'paid',
                          v_settlement, TRUE;
      RETURN;
    END IF;

    -- Appel de réconciliation sans clé : la dépense est déjà réglée, on ne
    -- crée PAS de second mouvement (comportement idempotent côté UI).
    IF p_idempotency_key IS NULL THEN
      RETURN QUERY SELECT TRUE, NULL, p_expense_id, v_exp.amount, v_exp.currency,
                          COALESCE(v_exp.payment_method::TEXT, 'Cash'), 'paid',
                          v_settlement, TRUE;
      RETURN;
    END IF;

    RETURN QUERY SELECT FALSE, 'already_paid', p_expense_id, v_exp.amount, v_exp.currency,
                        COALESCE(v_exp.payment_method::TEXT, 'Cash'), 'paid',
                        v_settlement, FALSE;
    RETURN;
  END IF;

  IF COALESCE(v_exp.amount, 0) <= 0 THEN
    RETURN QUERY SELECT FALSE, 'invalid_amount', p_expense_id, v_exp.amount, v_exp.currency,
                        NULL::TEXT, v_exp.payment_status::TEXT, v_settlement, FALSE;
    RETURN;
  END IF;

  v_method := COALESCE(p_method, v_exp.payment_method, 'Cash'::public.payment_method_type);

  UPDATE public.expenses
     SET payment_status = 'paid'::public.payment_status_type,
         payment_method = v_method,
         payment_ref    = COALESCE(p_reference, payment_ref),
         paid_at        = COALESCE(paid_at, NOW()),
         payment_key    = COALESCE(p_idempotency_key, payment_key),
         updated_at     = NOW()
   WHERE id = p_expense_id;

  RETURN QUERY SELECT TRUE, NULL, p_expense_id, v_exp.amount, v_exp.currency,
                      v_method::TEXT, 'paid', v_settlement, FALSE;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_pay_expense(UUID, UUID, payment_method_type, TEXT, TEXT, UUID)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_pay_expense(UUID, UUID, payment_method_type, TEXT, TEXT, UUID)
  TO authenticated, service_role;

COMMENT ON FUNCTION public.fn_pay_expense(UUID, UUID, payment_method_type, TEXT, TEXT, UUID) IS
  'Reglement atomique et idempotent d une depense : verrou FOR UPDATE, garde anti-double paiement, methode/reference/date conservees, settlement_id deterministe pour le journal.';
