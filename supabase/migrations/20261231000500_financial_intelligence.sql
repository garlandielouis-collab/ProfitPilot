-- ═══════════════════════════════════════════════════════════════════════════════
-- PROFITPILOT — CENTRE D'INTELLIGENCE FINANCIÈRE (cœur SQL canonique)
--
-- Source de vérité SQL des indicateurs financiers par business / période / devise.
-- Applique les règles métier validées par les audits :
--   • ventes annulées / remboursées EXCLUES du CA, des encaissements, créances,
--     COGS et compte de ventes ;
--   • isolation stricte par business_id ;
--   • période sur la date de vente (sale_date) ;
--   • les paiements partiels sont respectés (paid_amount vs total_amount) ;
--   • conversion de devise déterministe via le taux de l'entreprise
--     (1 USD = exchange_rate HTG pour les businesses HTG) ;
--   • CA réalisé ≠ argent encaissé ≠ créances ≠ dépenses ≠ bénéfice ESTIMÉ.
--
-- Le bénéfice net retourné est une ESTIMATION (marge brute − dépenses), pas un
-- résultat comptable certifié (amortissements / fiscalité / régularisations
-- absents). Aucune donnée modifiée.
-- ═══════════════════════════════════════════════════════════════════════════════

-- Convertit un montant d'une devise vers la devise de référence de l'entreprise.
-- Fonction pure et IMMUTABLE : aucun accès table, aucun taux inventé au-delà de
-- celui fourni (exchange_rate de l'entreprise, déjà saisi par le marchand).
CREATE OR REPLACE FUNCTION public.fn_fin_convert(
  p_amount       NUMERIC,
  p_from         TEXT,
  p_default_cur  TEXT,
  p_rate         NUMERIC
)
RETURNS NUMERIC
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN p_amount IS NULL THEN 0
    WHEN COALESCE(p_from, 'HTG') = COALESCE(p_default_cur, 'HTG') THEN p_amount
    WHEN COALESCE(p_default_cur, 'HTG') = 'HTG' AND p_from = 'USD'
      THEN p_amount * COALESCE(NULLIF(p_rate, 0), 1)
    WHEN COALESCE(p_default_cur, 'HTG') = 'USD' AND p_from = 'HTG'
      THEN p_amount / NULLIF(COALESCE(NULLIF(p_rate, 0), 1), 0)
    ELSE p_amount
  END;
$$;

DROP FUNCTION IF EXISTS public.fn_financial_intelligence(UUID, DATE, DATE);

CREATE OR REPLACE FUNCTION public.fn_financial_intelligence(
  p_business_id UUID,
  p_from        DATE DEFAULT NULL,
  p_to          DATE DEFAULT NULL
)
RETURNS TABLE (
  revenue          NUMERIC,
  cash_collected  NUMERIC,
  receivables_due  NUMERIC,
  expenses_total   NUMERIC,
  purchases_total  NUMERIC,
  supplier_debt    NUMERIC,
  cogs             NUMERIC,
  gross_profit     NUMERIC,
  net_estimate     NUMERIC,
  sales_count      BIGINT
)
LANGUAGE sql
STABLE
AS $$
  WITH biz AS (
    SELECT default_currency::TEXT AS dc, exchange_rate AS rate
      FROM public.businesses WHERE id = p_business_id
  ),
  valid_sales AS (
    SELECT s.*
      FROM public.sales s
     WHERE s.business_id = p_business_id
       AND s.deleted_at IS NULL
       AND s.payment_status NOT IN ('cancelled', 'refunded')
       AND (p_from IS NULL OR s.sale_date >= p_from)
       AND (p_to   IS NULL OR s.sale_date <= p_to)
  ),
  sale_cogs AS (
    SELECT COALESCE(SUM(si.cost_price * si.quantity), 0) AS cogs_htg
      FROM public.sale_items si
      JOIN valid_sales vs ON vs.id = si.sale_id
  ),
  exp AS (
    SELECT COALESCE(SUM(
      public.fn_fin_convert(e.amount, e.currency::TEXT, b.dc, b.rate)
    ), 0) AS exp_htg
      FROM public.expenses e
      CROSS JOIN biz b
     WHERE e.business_id = p_business_id
       AND e.deleted_at IS NULL
       AND (p_from IS NULL OR e.expense_date >= p_from)
       AND (p_to   IS NULL OR e.expense_date <= p_to)
  ),
  purch AS (
    SELECT
      COALESCE(SUM(public.fn_fin_convert(p.total_amount, p.currency::TEXT, b.dc, b.rate)), 0) AS purch_htg,
      COALESCE(SUM(public.fn_fin_convert(p.balance_due,  p.currency::TEXT, b.dc, b.rate)), 0) AS debt_htg
      FROM public.purchases p
      CROSS JOIN biz b
     WHERE p.business_id = p_business_id
       AND p.deleted_at IS NULL
       AND (p_from IS NULL OR p.purchase_date >= p_from)
       AND (p_to   IS NULL OR p.purchase_date <= p_to)
  ),
  totals AS (
    SELECT
      (SELECT COALESCE(SUM(public.fn_fin_convert(
          vs.total_amount, vs.currency::TEXT, b.dc, b.rate)), 0)
         FROM valid_sales vs CROSS JOIN biz b) AS revenue,
      (SELECT COALESCE(SUM(public.fn_fin_convert(
          CASE
            WHEN vs.paid_amount IS NOT NULL THEN vs.paid_amount
            WHEN vs.payment_status = 'paid' THEN vs.total_amount
            ELSE 0
          END,
          vs.currency::TEXT, b.dc, b.rate)), 0)
         FROM valid_sales vs CROSS JOIN biz b) AS cash_collected,
      (SELECT COALESCE(SUM(public.fn_fin_convert(
          GREATEST(vs.total_amount - COALESCE(vs.paid_amount, 0), 0),
          vs.currency::TEXT, b.dc, b.rate)), 0)
         FROM valid_sales vs CROSS JOIN biz b
        WHERE vs.payment_status <> 'paid') AS receivables_due,
      (SELECT COUNT(*) FROM valid_sales) AS sales_count
  )
  SELECT
    t.revenue,
    t.cash_collected,
    t.receivables_due,
    e.exp_htg,
    pu.purch_htg,
    pu.debt_htg,
    c.cogs_htg,
    ROUND((t.revenue - c.cogs_htg)::NUMERIC, 2),
    ROUND((t.revenue - c.cogs_htg - e.exp_htg)::NUMERIC, 2),
    t.sales_count
  FROM totals t
  CROSS JOIN exp e
  CROSS JOIN purch pu
  CROSS JOIN sale_cogs c;
$$;

REVOKE ALL ON FUNCTION public.fn_financial_intelligence(UUID, DATE, DATE) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_financial_intelligence(UUID, DATE, DATE) TO authenticated, service_role;

COMMENT ON FUNCTION public.fn_financial_intelligence(UUID, DATE, DATE) IS
  'Indicateurs financiers canoniques par business/période : CA réalisé, encaissé, créances, dépenses, achats, dette fournisseur, COGS, marge brute et bénéfice NET ESTIMÉ. Exclut annulations/remboursements.';
