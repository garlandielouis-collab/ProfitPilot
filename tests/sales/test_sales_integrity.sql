-- ============================================================================
-- TESTS SQL - SALES & RECEIVABLES INTEGRITY
-- Cycle: vente -> paiement -> creance -> reglement -> annulation/remboursement
-- Base jetable: profitpilot_sales_test
--   bootstrap + tests/stock/test_schema.sql + fix_trigger.sql
--   + tests/sales/setup_sales_test.sql
--   + migrations 20261229000000_stock_transactional_kernel
--                20261231000400_payment_integrity
--                20261231000700_sales_lifecycle_integrity
-- Labels ASCII-only.
-- ============================================================================

\set ON_ERROR_STOP off

-- Reinitialisation du stock de reference (produit du harness stock).
UPDATE public.products SET stock_quantity = 100
 WHERE id = '51111111-1111-1111-1111-111111111111';
UPDATE public.warehouse_stock SET quantity = 100
 WHERE warehouse_id = '31111111-1111-1111-1111-111111111111'
   AND product_id = '51111111-1111-1111-1111-111111111111';

DELETE FROM public.sale_items WHERE sale_id LIKE 'a2000000-%';
DELETE FROM public.sale_payments WHERE sale_id LIKE 'a2000000-%';
DELETE FROM public.sales WHERE id LIKE 'a2000000-%';
DELETE FROM public.inventory_movements WHERE reference_id::text LIKE 'a2000000-%';
DELETE FROM public.stock_operations WHERE reference_id::text LIKE 'a2000000-%';

DROP TABLE IF EXISTS _sales_results;
CREATE TEMP TABLE _sales_results (id SERIAL, name TEXT, passed BOOLEAN, detail TEXT);

DO $$
DECLARE
  B1 UUID := '11111111-1111-1111-1111-111111111111';
  B2 UUID := '22222222-2222-2222-2222-222222222222';
  W1 UUID := '31111111-1111-1111-1111-111111111111';
  W3 UUID := '33333333-3333-3333-3333-333333333333';
  P1 UUID := '51111111-1111-1111-1111-111111111111';
  P3 UUID := '53333333-3333-3333-3333-333333333333';
  SA UUID := 'a2000000-0000-0000-0000-000000000001';
  SB UUID := 'a2000000-0000-0000-0000-000000000002';
  SC UUID := 'a2000000-0000-0000-0000-000000000003';
  SD UUID := 'a2000000-0000-0000-0000-000000000004';
  r RECORD; v_stock INT; v_paid NUMERIC; v_status TEXT; v_ret INT; v_pay INT;
BEGIN
  -- â”€â”€ Vente A : comptant 100 (2 unites) â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  INSERT INTO public.sales (id,business_id,warehouse_id,customer_name,invoice_number,
      total_amount,paid_amount,currency,payment_status,sale_date)
  VALUES (SA,B1,W1,'Client A','INV-A',100,0,'HTG','credit','2026-06-15');
  INSERT INTO public.sale_items (sale_id,business_id,product_id,product_name,quantity,unit_price,line_total,currency)
  VALUES (SA,B1,P1,'Produit Test 1',2,50,100,'HTG');
  PERFORM public.fn_stock_operation(gen_random_uuid(),'sale_out'::public.inventory_movement_type,
      B1,W1,P1,NULL, -2, 100,'HTG','sale',SA,'Vente A',NULL);
  SELECT quantity INTO v_stock FROM public.warehouse_stock WHERE warehouse_id=W1 AND product_id=P1;
  INSERT INTO _sales_results VALUES (DEFAULT,'S01 vente A: stock debite 100->98', v_stock=98, 'stock='||v_stock);

  -- Encaissement complet 100
  SELECT * INTO r FROM public.fn_record_sale_payment(B1,SA,100,'Cash','pay-A','CASH-A','Vente A',NULL);
  INSERT INTO _sales_results VALUES (DEFAULT,'S02 paiement comptant 100 -> paid',
    r.ok AND r.fully_paid AND r.paid_amount=100, 'paid='||r.paid_amount||' status='||r.payment_status);

  -- Annulation + remboursement + retour stock
  SELECT * INTO r FROM public.fn_void_sale_with_stock(B1,SA,'Annulation A',NULL);
  SELECT quantity INTO v_stock FROM public.warehouse_stock WHERE warehouse_id=W1 AND product_id=P1;
  SELECT payment_status INTO v_status FROM public.sales WHERE id=SA;
  INSERT INTO _sales_results VALUES (DEFAULT,'S03 void A: rembourse 100 + stock retourne 98->100 + refunded',
    r.ok AND r.refunded_total=100 AND r.stock_items_reversed=1 AND v_stock=100 AND v_status='refunded',
    'refund='||r.refunded_total||' items='||r.stock_items_reversed||' stock='||v_stock||' status='||v_status);

  -- Double annulation idempotente : pas de second retour stock
  SELECT * INTO r FROM public.fn_void_sale_with_stock(B1,SA,'Retry',NULL);
  SELECT COUNT(*) INTO v_ret FROM public.inventory_movements
   WHERE reference_id=SA AND movement_type='return_in';
  SELECT quantity INTO v_stock FROM public.warehouse_stock WHERE warehouse_id=W1 AND product_id=P1;
  INSERT INTO _sales_results VALUES (DEFAULT,'S04 double void A idempotent (1 seul retour, stock 100)',
    r.ok AND r.already_void=true AND v_ret=1 AND v_stock=100,
    'already='||r.already_void||' retours='||v_ret||' stock='||v_stock);

  -- â”€â”€ Vente B : credit 1000, acompte 300, annulation rembourse l acompte â”€â”€â”€â”€
  INSERT INTO public.sales (id,business_id,warehouse_id,customer_name,invoice_number,
      total_amount,paid_amount,currency,payment_status,sale_date)
  VALUES (SB,B1,W1,'Client B','INV-B',1000,0,'HTG','credit','2026-06-16');
  INSERT INTO public.sale_items (sale_id,business_id,product_id,product_name,quantity,unit_price,line_total,currency)
  VALUES (SB,B1,P1,'Produit Test 1',10,100,1000,'HTG');
  PERFORM public.fn_stock_operation(gen_random_uuid(),'sale_out'::public.inventory_movement_type,
      B1,W1,P1,NULL, -10, 100,'HTG','sale',SB,'Vente B',NULL);
  SELECT * INTO r FROM public.fn_record_sale_payment(B1,SB,300,'MonCash','pay-B1','MC-B','Acompte B',NULL);
  SELECT paid_amount INTO v_paid FROM public.sales WHERE id=SB;
  INSERT INTO _sales_results VALUES (DEFAULT,'S05 vente B acompte 300 -> partial',
    r.ok AND r.paid_amount=300 AND r.payment_status='partial', 'paid='||v_paid);

  SELECT * INTO r FROM public.fn_void_sale_with_stock(B1,SB,'Annulation B',NULL);
  SELECT quantity INTO v_stock FROM public.warehouse_stock WHERE warehouse_id=W1 AND product_id=P1;
  SELECT paid_amount, payment_status INTO v_paid, v_status FROM public.sales WHERE id=SB;
  SELECT COUNT(*) INTO v_pay FROM public.sale_payments WHERE sale_id=SB AND refunded_at IS NULL;
  INSERT INTO _sales_results VALUES (DEFAULT,'S06 void B: rembourse 300, stock +10, solde 0, aucun paiement ouvert',
    r.ok AND r.refunded_total=300 AND v_stock=100 AND v_paid=0 AND v_status='refunded' AND v_pay=0,
    'refund='||r.refunded_total||' stock='||v_stock||' paid='||v_paid||' openPay='||v_pay);

  -- â”€â”€ Vente C : credit SANS paiement -> annulation cancelled (pas refunded) â”€
  INSERT INTO public.sales (id,business_id,warehouse_id,customer_name,invoice_number,
      total_amount,paid_amount,currency,payment_status,sale_date)
  VALUES (SC,B1,W1,'Client C','INV-C',200,0,'HTG','credit','2026-06-17');
  INSERT INTO public.sale_items (sale_id,business_id,product_id,product_name,quantity,unit_price,line_total,currency)
  VALUES (SC,B1,P1,'Produit Test 1',1,200,200,'HTG');
  PERFORM public.fn_stock_operation(gen_random_uuid(),'sale_out'::public.inventory_movement_type,
      B1,W1,P1,NULL, -1, 100,'HTG','sale',SC,'Vente C',NULL);
  SELECT * INTO r FROM public.fn_void_sale_with_stock(B1,SC,'Annulation C',NULL);
  SELECT payment_status INTO v_status FROM public.sales WHERE id=SC;
  SELECT quantity INTO v_stock FROM public.warehouse_stock WHERE warehouse_id=W1 AND product_id=P1;
  INSERT INTO _sales_results VALUES (DEFAULT,'S07 void C sans paiement -> cancelled + stock retourne',
    r.ok AND r.refunded_total=0 AND v_status='cancelled' AND v_stock=100,
    'status='||v_status||' stock='||v_stock);

  -- â”€â”€ Isolation multi-tenant : B1 ne peut pas annuler une vente de B2 â”€â”€â”€â”€â”€â”€â”€
  INSERT INTO public.sales (id,business_id,warehouse_id,customer_name,invoice_number,
      total_amount,paid_amount,currency,payment_status,sale_date)
  VALUES (SD,B2,W3,'Client D','INV-D',500,0,'HTG','credit','2026-06-18');
  INSERT INTO public.sale_items (sale_id,business_id,product_id,product_name,quantity,unit_price,line_total,currency)
  VALUES (SD,B2,P3,'Produit Entreprise B',1,500,500,'HTG');
  SELECT * INTO r FROM public.fn_void_sale_with_stock(B1,SD,'Hack',NULL);
  INSERT INTO _sales_results VALUES (DEFAULT,'S08 void cross-business refuse (not_found)',
    (NOT r.ok) AND r.refusal='not_found', 'refusal='||r.refusal);

  -- â”€â”€ Idempotence client_ref : index unique (business, ref) â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  INSERT INTO public.sales (id,business_id,metadata) VALUES
    ('a2000000-0000-0000-0000-000000000010', B1, jsonb_build_object('client_ref','ref-xyz-001'));
  BEGIN
    INSERT INTO public.sales (id,business_id,metadata) VALUES
      ('a2000000-0000-0000-0000-000000000011', B1, jsonb_build_object('client_ref','ref-xyz-001'));
    INSERT INTO _sales_results VALUES (DEFAULT,'S09 double client_ref bloque par index unique', false, 'aucune exception');
  EXCEPTION WHEN unique_violation THEN
    INSERT INTO _sales_results VALUES (DEFAULT,'S09 double client_ref bloque par index unique', true, 'unique_violation');
  END;

  -- Meme ref dans un AUTRE business : autorise (index par business)
  BEGIN
    INSERT INTO public.sales (id,business_id,metadata) VALUES
      ('a2000000-0000-0000-0000-000000000012', B2, jsonb_build_object('client_ref','ref-xyz-001'));
    INSERT INTO _sales_results VALUES (DEFAULT,'S10 meme ref autre business autorise', true, 'ok');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _sales_results VALUES (DEFAULT,'S10 meme ref autre business autorise', false, SQLERRM);
  END;

  -- â”€â”€ CohÃ©rence stock finale : 3 ventes annulees -> 3 retours, stock 100 â”€â”€â”€â”€
  SELECT COUNT(*) INTO v_ret FROM public.inventory_movements
   WHERE reference_id IN (SA,SB,SC) AND movement_type='return_in';
  SELECT quantity INTO v_stock FROM public.warehouse_stock WHERE warehouse_id=W1 AND product_id=P1;
  INSERT INTO _sales_results VALUES (DEFAULT,'S11 3 retours stock et quantite finale 100',
    v_ret=3 AND v_stock=100, 'retours='||v_ret||' stock='||v_stock);
END $$;

SELECT name, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS resultat, detail
  FROM _sales_results ORDER BY id;

SELECT COUNT(*) FILTER (WHERE passed) AS tests_reussis,
       COUNT(*) FILTER (WHERE NOT passed) AS tests_echoues,
       COUNT(*) AS total
  FROM _sales_results;
