-- ============================================================================
-- TESTS SQL - EXPENSE PAYMENT INTEGRITY (fn_pay_expense)
-- Base jetable: profitpilot_expense_test
--   setup_expense_test.sql + 20261231000800_expense_payment_integrity.sql
-- Labels ASCII-only.
-- ============================================================================

\set ON_ERROR_STOP off

DELETE FROM public.expenses WHERE business_id IN (
  'eeee0000-0000-0000-0000-000000000001','eeee0000-0000-0000-0000-000000000002');

DROP TABLE IF EXISTS _exp_results;
CREATE TEMP TABLE _exp_results (id SERIAL, name TEXT, passed BOOLEAN, detail TEXT);

DO $$
DECLARE
  B1 UUID := 'eeee0000-0000-0000-0000-000000000001';
  B2 UUID := 'eeee0000-0000-0000-0000-000000000002';
  E1 UUID; E2 UUID; E3 UUID; E4 UUID; E5 UUID;
  r RECORD; v_status TEXT; v_method TEXT; v_ref TEXT; v_key TEXT; v_paid_at TIMESTAMPTZ;
  s1 UUID; s2 UUID;
BEGIN
  -- E1: depense credit 500 HTG sans methode
  INSERT INTO public.expenses (business_id,description,amount,currency,payment_status)
  VALUES (B1,'Loyer',500,'HTG','credit') RETURNING id INTO E1;

  SELECT * INTO r FROM public.fn_pay_expense(B1,E1,NULL,NULL,'expense-pay:'||E1,NULL);
  SELECT payment_status, payment_method::TEXT, payment_ref, payment_key, paid_at
    INTO v_status, v_method, v_ref, v_key, v_paid_at FROM public.expenses WHERE id=E1;
  s1 := r.settlement_id;
  INSERT INTO _exp_results VALUES (DEFAULT,'X01 paiement depense -> paid + methode Cash par defaut',
    r.ok AND r.duplicate=false AND r.payment_status='paid' AND v_status='paid'
      AND v_method='Cash' AND v_paid_at IS NOT NULL AND r.settlement_id IS NOT NULL,
    'status='||v_status||' method='||v_method||' paid_at='||COALESCE(v_paid_at::TEXT,'null'));

  -- X02: rejeu meme cle -> duplicate, meme settlement
  SELECT * INTO r FROM public.fn_pay_expense(B1,E1,'Cash',NULL,'expense-pay:'||E1,NULL);
  s2 := r.settlement_id;
  INSERT INTO _exp_results VALUES (DEFAULT,'X02 rejeu meme cle idempotent (duplicate, settlement stable)',
    r.ok AND r.duplicate=true AND s1=s2, 'dup='||r.duplicate||' same_settlement='||(s1=s2));

  -- X03: appel sans cle sur depense deja payee -> reconciliation idempotente
  SELECT * INTO r FROM public.fn_pay_expense(B1,E1,'Cash',NULL,NULL,NULL);
  INSERT INTO _exp_results VALUES (DEFAULT,'X03 appel sans cle sur payee -> ok duplicate',
    r.ok AND r.duplicate=true, 'dup='||r.duplicate);

  -- X04: cle DIFFERENTE sur depense payee -> already_paid
  SELECT * INTO r FROM public.fn_pay_expense(B1,E1,'Cash',NULL,'another-key',NULL);
  INSERT INTO _exp_results VALUES (DEFAULT,'X04 double paiement par autre cle refuse',
    (NOT r.ok) AND r.refusal='already_paid', 'refusal='||r.refusal);

  -- E2: depense USD 100 en attente, MonCash + reference
  INSERT INTO public.expenses (business_id,description,amount,currency,payment_status,payment_method)
  VALUES (B1,'Achat USD',100,'USD','pending','MonCash') RETURNING id INTO E2;
  SELECT * INTO r FROM public.fn_pay_expense(B1,E2,'MonCash','MC-REF-9','key-usd',NULL);
  SELECT payment_method::TEXT, payment_ref INTO v_method, v_ref FROM public.expenses WHERE id=E2;
  INSERT INTO _exp_results VALUES (DEFAULT,'X05 USD + MonCash + reference preserves',
    r.ok AND r.currency='USD' AND r.amount=100 AND v_method='MonCash' AND v_ref='MC-REF-9',
    'cur='||r.currency||' method='||v_method||' ref='||v_ref);

  -- E3: Cheque HTG
  INSERT INTO public.expenses (business_id,description,amount,currency,payment_status)
  VALUES (B1,'Fournitures',80,'HTG','pending') RETURNING id INTO E3;
  SELECT * INTO r FROM public.fn_pay_expense(B1,E3,'Cheque','CHQ-77','key-chq',NULL);
  SELECT payment_method::TEXT INTO v_method FROM public.expenses WHERE id=E3;
  INSERT INTO _exp_results VALUES (DEFAULT,'X06 methode Cheque + reference',
    r.ok AND v_method='Cheque', 'method='||v_method);

  -- E4: montant 0 -> invalid_amount, statut inchange
  INSERT INTO public.expenses (business_id,description,amount,currency,payment_status)
  VALUES (B1,'Zero',0,'HTG','pending') RETURNING id INTO E4;
  SELECT * INTO r FROM public.fn_pay_expense(B1,E4,'Cash','R','key-zero',NULL);
  SELECT payment_status INTO v_status FROM public.expenses WHERE id=E4;
  INSERT INTO _exp_results VALUES (DEFAULT,'X07 montant 0 refuse sans transition',
    (NOT r.ok) AND r.refusal='invalid_amount' AND v_status='pending',
    'refusal='||r.refusal||' status='||v_status);

  -- E5: depense B2 ; B1 ne peut pas la payer
  INSERT INTO public.expenses (business_id,description,amount,currency,payment_status)
  VALUES (B2,'Depense B2',200,'HTG','credit') RETURNING id INTO E5;
  SELECT * INTO r FROM public.fn_pay_expense(B1,E5,'Cash','X','key-x',NULL);
  INSERT INTO _exp_results VALUES (DEFAULT,'X08 isolation: B1 ne paie pas une depense B2',
    (NOT r.ok) AND r.refusal='not_found', 'refusal='||r.refusal);

  -- X09: B2 peut payer sa propre depense
  SELECT * INTO r FROM public.fn_pay_expense(B2,E5,'Cash',NULL,'key-b2',NULL);
  SELECT payment_status INTO v_status FROM public.expenses WHERE id=E5;
  INSERT INTO _exp_results VALUES (DEFAULT,'X09 B2 paie sa depense -> paid',
    r.ok AND v_status='paid', 'status='||v_status);

  -- X10: depense supprimee (soft delete) -> not_found
  UPDATE public.expenses SET deleted_at=NOW() WHERE id=E3;
  SELECT * INTO r FROM public.fn_pay_expense(B1,E3,'Cheque',NULL,'key-del',NULL);
  INSERT INTO _exp_results VALUES (DEFAULT,'X10 depense annulee/supprimee non payable',
    (NOT r.ok) AND r.refusal='not_found', 'refusal='||r.refusal);
END $$;

SELECT name, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS resultat, detail
  FROM _exp_results ORDER BY id;

SELECT COUNT(*) FILTER (WHERE passed) AS tests_reussis,
       COUNT(*) FILTER (WHERE NOT passed) AS tests_echoues,
       COUNT(*) AS total
  FROM _exp_results;
