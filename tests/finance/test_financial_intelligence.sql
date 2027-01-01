-- ═══════════════════════════════════════════════════════════════════════════════
-- TESTS SQL — fn_financial_intelligence
-- Annulations/remboursements, paiements partiels, devise, période, isolation.
-- Base : profitpilot_fin_test (setup_finance_test.sql + migration finance)
-- ═══════════════════════════════════════════════════════════════════════════════

\set ON_ERROR_STOP off

-- Réinitialisation
DELETE FROM public.sale_items WHERE business_id = 'ffff0000-0000-0000-0000-000000000001';
DELETE FROM public.sales WHERE business_id IN ('ffff0000-0000-0000-0000-000000000001','ffff0000-0000-0000-0000-000000000002');
DELETE FROM public.expenses WHERE business_id = 'ffff0000-0000-0000-0000-000000000001';
DELETE FROM public.purchases WHERE business_id = 'ffff0000-0000-0000-0000-000000000001';

-- ── Ventes F1 (période 2026-06) ──────────────────────────────────────────────
-- S1 payée HTG 1000, coût 400
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,currency,payment_status,sale_date)
VALUES ('ffff1000-0000-0000-0000-000000000001','ffff0000-0000-0000-0000-000000000001',1000,1000,'HTG','paid','2026-06-15');
INSERT INTO public.sale_items (sale_id,business_id,quantity,cost_price,currency)
VALUES ('ffff1000-0000-0000-0000-000000000001','ffff0000-0000-0000-0000-000000000001',1,400,'HTG');

-- S2 partielle HTG 500, payé 100, dû 400
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,currency,payment_status,sale_date)
VALUES ('ffff1000-0000-0000-0000-000000000002','ffff0000-0000-0000-0000-000000000001',500,100,'HTG','partial','2026-06-16');

-- S3 annulée HTG 999 (exclue)
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,currency,payment_status,sale_date)
VALUES ('ffff1000-0000-0000-0000-000000000003','ffff0000-0000-0000-0000-000000000001',999,999,'HTG','cancelled','2026-06-17');

-- S4 remboursée USD 10 (exclue)
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,currency,payment_status,sale_date)
VALUES ('ffff1000-0000-0000-0000-000000000004','ffff0000-0000-0000-0000-000000000001',10,10,'USD','refunded','2026-06-18');

-- S5 payée USD 10 -> 1300 HTG
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,currency,payment_status,sale_date)
VALUES ('ffff1000-0000-0000-0000-000000000005','ffff0000-0000-0000-0000-000000000001',10,10,'USD','paid','2026-06-19');

-- S6 hors période (2025) HTG 700
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,currency,payment_status,sale_date)
VALUES ('ffff1000-0000-0000-0000-000000000006','ffff0000-0000-0000-0000-000000000001',700,700,'HTG','paid','2025-01-10');

-- ── Dépenses F1 : 200 HTG + 50 USD (6500) en juin ; 999 hors période ─────────
INSERT INTO public.expenses (business_id,amount,currency,expense_date) VALUES
  ('ffff0000-0000-0000-0000-000000000001',200,'HTG','2026-06-20'),
  ('ffff0000-0000-0000-0000-000000000001',50,'USD','2026-06-21'),
  ('ffff0000-0000-0000-0000-000000000001',999,'HTG','2025-02-01');

-- ── Achats / dettes fournisseurs F1 ──────────────────────────────────────────
INSERT INTO public.purchases (business_id,total_amount,balance_due,currency,purchase_date) VALUES
  ('ffff0000-0000-0000-0000-000000000001',800,300,'HTG','2026-06-12');

-- ── Biz2 : une vente HTG 500 (isolation) ─────────────────────────────────────
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,currency,payment_status,sale_date)
VALUES ('ffff2000-0000-0000-0000-000000000001','ffff0000-0000-0000-0000-000000000002',500,500,'HTG','paid','2026-06-15');

DROP TABLE IF EXISTS _fi_results;
CREATE TEMP TABLE _fi_results (id SERIAL, name TEXT, passed BOOLEAN, detail TEXT);

DO $$
DECLARE r RECORD; r2 RECORD;
BEGIN
  -- Période juin 2026
  SELECT * INTO r FROM public.fn_financial_intelligence(
    'ffff0000-0000-0000-0000-000000000001','2026-06-01','2026-06-30');

  INSERT INTO _fi_results VALUES (DEFAULT,'F01 CA = 2800 (1000+500+1300, annulées exclues)',
    r.revenue = 2800, 'revenue='||r.revenue);
  INSERT INTO _fi_results VALUES (DEFAULT,'F02 encaissé = 2400 (1000+100+1300)',
    r.cash_collected = 2400, 'cash='||r.cash_collected);
  INSERT INTO _fi_results VALUES (DEFAULT,'F03 créances = 400 (partielle)',
    r.receivables_due = 400, 'due='||r.receivables_due);
  INSERT INTO _fi_results VALUES (DEFAULT,'F04 dépenses = 6700 (200 + 50*130)',
    r.expenses_total = 6700, 'exp='||r.expenses_total);
  INSERT INTO _fi_results VALUES (DEFAULT,'F05 achats 800 / dette 300',
    r.purchases_total = 800 AND r.supplier_debt = 300, 'purch='||r.purchases_total||' debt='||r.supplier_debt);
  INSERT INTO _fi_results VALUES (DEFAULT,'F06 COGS = 400',
    r.cogs = 400, 'cogs='||r.cogs);
  INSERT INTO _fi_results VALUES (DEFAULT,'F07 marge brute = 2400',
    r.gross_profit = 2400, 'gross='||r.gross_profit);
  INSERT INTO _fi_results VALUES (DEFAULT,'F08 bénéfice ESTIMÉ = -4300',
    r.net_estimate = -4300, 'net='||r.net_estimate);
  INSERT INTO _fi_results VALUES (DEFAULT,'F09 nombre de ventes reconnues = 3',
    r.sales_count = 3, 'count='||r.sales_count);

  -- Période sans aucune vente
  SELECT * INTO r FROM public.fn_financial_intelligence(
    'ffff0000-0000-0000-0000-000000000001','2026-03-01','2026-03-31');
  INSERT INTO _fi_results VALUES (DEFAULT,'F10 période vide -> CA 0 et compte 0',
    r.revenue = 0 AND r.sales_count = 0, 'rev='||r.revenue||' n='||r.sales_count);

  -- Isolation business
  SELECT * INTO r2 FROM public.fn_financial_intelligence(
    'ffff0000-0000-0000-0000-000000000002','2026-06-01','2026-06-30');
  INSERT INTO _fi_results VALUES (DEFAULT,'F11 isolation biz2 CA = 500 (aucune donnée biz1)',
    r2.revenue = 500 AND r2.sales_count = 1, 'rev='||r2.revenue||' n='||r2.sales_count);

  -- Business sans aucune donnée : la fonction retourne une ligne de zéros
  SELECT * INTO r FROM public.fn_financial_intelligence(
    '00000000-0000-0000-0000-000000000099',NULL,NULL);
  INSERT INTO _fi_results VALUES (DEFAULT,'F12 business inconnu -> ligne zéro',
    r.revenue = 0 AND r.sales_count = 0 AND r.net_estimate = 0, 'rev='||r.revenue);
END $$;

SELECT name, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS resultat, detail
  FROM _fi_results ORDER BY id;

SELECT COUNT(*) FILTER (WHERE passed) AS tests_reussis,
       COUNT(*) FILTER (WHERE NOT passed) AS tests_echoues,
       COUNT(*) AS total
  FROM _fi_results;
