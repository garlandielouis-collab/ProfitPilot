-- ═══════════════════════════════════════════════════════════════════════════════
-- TESTS SQL — INTÉGRITÉ DES RÈGLEMENTS (fn_record_sale_payment / refund / cancel)
-- Base : profitpilot_pay_test (setup_payment_test.sql + migration payment_integrity)
-- ═══════════════════════════════════════════════════════════════════════════════

\set ON_ERROR_STOP off

-- Réinitialisation déterministe
DELETE FROM public.sale_payments WHERE sale_id IN (
  'eeee1000-0000-0000-0000-000000000001',
  'eeee1000-0000-0000-0000-000000000002',
  'eeee1000-0000-0000-0000-000000000004'
);
UPDATE public.sales SET paid_amount=0, payment_status='credit', deleted_at=NULL
 WHERE id IN ('eeee1000-0000-0000-0000-000000000001','eeee1000-0000-0000-0000-000000000002','eeee1000-0000-0000-0000-000000000004');

DROP TABLE IF EXISTS _pay_results;
CREATE TEMP TABLE _pay_results (id SERIAL, name TEXT, passed BOOLEAN, detail TEXT);

DO $$
DECLARE
  B1 UUID := 'eeee0000-0000-0000-0000-000000000001';
  B2 UUID := 'eeee0000-0000-0000-0000-000000000002';
  S1 UUID := 'eeee1000-0000-0000-0000-000000000001';
  S2 UUID := 'eeee1000-0000-0000-0000-000000000002';
  S3 UUID := 'eeee1000-0000-0000-0000-000000000003';
  S4 UUID := 'eeee1000-0000-0000-0000-000000000004';
  r RECORD; rr RECORD; cr RECORD;
  v_count INT; v_paid NUMERIC; v_status TEXT; v_methods INT; v_cur TEXT;
  k1 TEXT := 'key-partial-001';
  k2 TEXT := 'key-full-002';
  k3 TEXT := 'key-usd-003';
  p_k1 UUID; p_k2 UUID;
BEGIN
  -- ── 1. Paiement partiel 300 Cash ──────────────────────────────────────────
  SELECT * INTO r FROM public.fn_record_sale_payment(B1,S1,300,'Cash',k1,'CASH-1','Acompte',NULL);
  SELECT id INTO p_k1 FROM public.sale_payments WHERE idempotency_key=k1;
  INSERT INTO _pay_results VALUES (DEFAULT,'P01 paiement partiel 300',
    r.ok AND r.payment_id IS NOT NULL AND r.paid_amount=300 AND r.payment_status='partial'
      AND r.balance_due=700 AND r.fully_paid=false AND r.duplicate=false,
    'paid='||r.paid_amount||' status='||r.payment_status||' due='||r.balance_due);

  -- ── 2. Répétition réseau de la MÊME clé (montant différent ignoré) ───────
  SELECT * INTO r FROM public.fn_record_sale_payment(B1,S1,999,'Cash',k1,'CASH-1','Retry',NULL);
  SELECT COUNT(*) INTO v_count FROM public.sale_payments WHERE sale_id=S1 AND idempotency_key=k1;
  SELECT paid_amount INTO v_paid FROM public.sales WHERE id=S1;
  INSERT INTO _pay_results VALUES (DEFAULT,'P02 rejeu même clé = doublon sans écriture',
    r.ok AND r.duplicate=true AND v_count=1 AND v_paid=300,
    'dup='||r.duplicate||' lignes='||v_count||' paid='||v_paid);

  -- ── 3. Paiement complet du reste (NULL) via k2 ────────────────────────────
  SELECT * INTO r FROM public.fn_record_sale_payment(B1,S1,NULL,'MonCash',k2,'MC-TX-2','Solde',NULL);
  SELECT id INTO p_k2 FROM public.sale_payments WHERE idempotency_key=k2;
  INSERT INTO _pay_results VALUES (DEFAULT,'P03 solde complet 700 -> paid',
    r.ok AND r.amount=700 AND r.paid_amount=1000 AND r.payment_status='paid'
      AND r.balance_due=0 AND r.fully_paid=true,
    'amount='||r.amount||' paid='||r.paid_amount||' status='||r.payment_status);

  -- ── 4. Déjà soldé : nouveau règlement refusé ──────────────────────────────
  SELECT * INTO r FROM public.fn_record_sale_payment(B1,S1,10,'Cash','key-late',NULL,NULL,NULL);
  INSERT INTO _pay_results VALUES (DEFAULT,'P04 vente soldée -> already_settled',
    (NOT r.ok) AND r.refusal='already_settled', 'refusal='||r.refusal);

  -- ── 5. Montant supérieur au reste (sur vente ouverte S4) ───────────────────
  SELECT * INTO r FROM public.fn_record_sale_payment(B1,S4,9999,'Cash','key-over',NULL,NULL,NULL);
  SELECT COUNT(*) INTO v_count FROM public.sale_payments WHERE sale_id=S4;
  INSERT INTO _pay_results VALUES (DEFAULT,'P05 dépassement refusé sans écriture',
    (NOT r.ok) AND r.refusal='exceeds_balance' AND v_count=0,
    'refusal='||r.refusal||' paiements='||v_count);

  -- ── 6. Montant invalide (0) ───────────────────────────────────────────────
  SELECT * INTO r FROM public.fn_record_sale_payment(B1,S4,0,'Cash','key-zero',NULL,NULL,NULL);
  INSERT INTO _pay_results VALUES (DEFAULT,'P06 montant 0 refusé',
    (NOT r.ok) AND r.refusal='invalid_amount', 'refusal='||r.refusal);

  -- ── 7. Devise + méthodes de paiement (USD, 5 méthodes) ─────────────────────
  PERFORM public.fn_record_sale_payment(B1,S2,10,'MonCash',k3||'-mc',NULL,NULL,NULL);
  PERFORM public.fn_record_sale_payment(B1,S2,10,'Natcash',k3||'-nc',NULL,NULL,NULL);
  PERFORM public.fn_record_sale_payment(B1,S2,10,'Card',   k3||'-card',NULL,NULL,NULL);
  PERFORM public.fn_record_sale_payment(B1,S2,10,'Virement',k3||'-vir',NULL,NULL,NULL);
  PERFORM public.fn_record_sale_payment(B1,S2,10,'Chèque', k3||'-cq',NULL,NULL,NULL);
  SELECT COUNT(DISTINCT payment_method), MAX(currency) INTO v_methods, v_cur
    FROM public.sale_payments WHERE sale_id=S2;
  SELECT paid_amount INTO v_paid FROM public.sales WHERE id=S2;
  INSERT INTO _pay_results VALUES (DEFAULT,'P07 5 méthodes + devise USD préservée (50/100)',
    v_methods=5 AND v_cur='USD' AND v_paid=50,
    'methodes='||v_methods||' devise='||v_cur||' paid='||v_paid);

  -- ── 8. Isolation business : B2 ne peut pas encaisser S1 (B1) ──────────────
  SELECT * INTO r FROM public.fn_record_sale_payment(B2,S1,10,'Cash','key-x1',NULL,NULL,NULL);
  INSERT INTO _pay_results VALUES (DEFAULT,'P08a cross-business paiement refusé',
    (NOT r.ok) AND r.refusal='not_found', 'refusal='||r.refusal);
  -- B1 ne peut pas encaisser S3 (B2)
  SELECT * INTO r FROM public.fn_record_sale_payment(B1,S3,10,'Cash','key-x2',NULL,NULL,NULL);
  INSERT INTO _pay_results VALUES (DEFAULT,'P08b vente autre business refusée',
    (NOT r.ok) AND r.refusal='not_found', 'refusal='||r.refusal);

  -- ── 9. Cohérence trigger legacy / canal externe (S4 : paid=50 hors table) ─
  UPDATE public.sales SET paid_amount=50, payment_status='partial' WHERE id=S4;
  SELECT * INTO r FROM public.fn_record_sale_payment(B1,S4,150,'Cash','key-ext',NULL,NULL,NULL);
  SELECT paid_amount INTO v_paid FROM public.sales WHERE id=S4;
  INSERT INTO _pay_results VALUES (DEFAULT,'P09 solde faisant autorité après trigger (50+150=200)',
    r.ok AND v_paid=200, 'paid='||v_paid||' (trigger SUM=150 écrasé par 200)');

  -- ── 10. Remboursement de l'acompte k1 (300) ───────────────────────────────
  SELECT * INTO rr FROM public.fn_refund_sale_payment(B1,p_k1,'Annulation acompte',NULL);
  SELECT paid_amount, payment_status INTO v_paid, v_status FROM public.sales WHERE id=S1;
  INSERT INTO _pay_results VALUES (DEFAULT,'P10 remboursement 300 -> paid 700 partial',
    rr.ok AND rr.already_refunded=false AND rr.refunded_amount=300 AND v_paid=700 AND v_status='partial',
    'paid='||v_paid||' status='||v_status);

  -- ── 11. Double remboursement du même paiement ─────────────────────────────
  SELECT * INTO rr FROM public.fn_refund_sale_payment(B1,p_k1,'Retry remboursement',NULL);
  SELECT paid_amount INTO v_paid FROM public.sales WHERE id=S1;
  INSERT INTO _pay_results VALUES (DEFAULT,'P11 remboursement répété idempotent (reste 700)',
    rr.ok AND rr.already_refunded=true AND v_paid=700,
    'already='||rr.already_refunded||' paid='||v_paid);

  -- ── 12. Annulation refusée tant que k2 (700) non remboursé ────────────────
  SELECT * INTO cr FROM public.fn_cancel_sale(B1,S1,'Test annulation');
  INSERT INTO _pay_results VALUES (DEFAULT,'P12 annulation avec règlements -> payments_exist',
    (NOT cr.ok) AND cr.refusal='payments_exist', 'refusal='||cr.refusal);

  -- ── 13. Rembourser k2 puis annuler ────────────────────────────────────────
  SELECT * INTO rr FROM public.fn_refund_sale_payment(B1,p_k2,'Remboursement solde',NULL);
  SELECT paid_amount, payment_status INTO v_paid, v_status FROM public.sales WHERE id=S1;
  INSERT INTO _pay_results VALUES (DEFAULT,'P13 remboursement k2 -> paid 0 credit',
    rr.ok AND v_paid=0 AND v_status='credit', 'paid='||v_paid||' status='||v_status);

  SELECT * INTO cr FROM public.fn_cancel_sale(B1,S1,'Annulation finale');
  INSERT INTO _pay_results VALUES (DEFAULT,'P14 annulation après remboursements -> cancelled',
    cr.ok AND cr.already_cancelled=false AND cr.payment_status='cancelled',
    'status='||cr.payment_status);

  -- ── 14. Double annulation idempotente ─────────────────────────────────────
  SELECT * INTO cr FROM public.fn_cancel_sale(B1,S1,'Retry');
  INSERT INTO _pay_results VALUES (DEFAULT,'P15 annulation répétée idempotente',
    cr.ok AND cr.already_cancelled=true, 'already='||cr.already_cancelled);

  -- ── 15. Annulation cross-business / introuvable ───────────────────────────
  SELECT * INTO cr FROM public.fn_cancel_sale(B2,S1,'Hack');
  INSERT INTO _pay_results VALUES (DEFAULT,'P16 annulation cross-business refusée',
    (NOT cr.ok) AND cr.refusal='not_found', 'refusal='||cr.refusal);

  -- ── 16. Cohérence finale : aucun paiement non remboursé sur S1, solde 0 ───
  SELECT COUNT(*) INTO v_count FROM public.sale_payments
   WHERE sale_id=S1 AND refunded_at IS NULL;
  SELECT paid_amount INTO v_paid FROM public.sales WHERE id=S1;
  INSERT INTO _pay_results VALUES (DEFAULT,'P17 cohérence finale S1 (0 non remboursé, solde 0)',
    v_count=0 AND v_paid=0, 'non_remb='||v_count||' paid='||v_paid);
END $$;

SELECT name, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS resultat, detail
  FROM _pay_results ORDER BY id;

SELECT COUNT(*) FILTER (WHERE passed) AS tests_reussis,
       COUNT(*) FILTER (WHERE NOT passed) AS tests_echoues,
       COUNT(*) AS total
  FROM _pay_results;
