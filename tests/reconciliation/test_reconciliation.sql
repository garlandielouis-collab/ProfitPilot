-- ============================================================================
-- TESTS SQL - HISTORICAL DATA RECONCILIATION
-- Base jetable: profitpilot_recon_test
--   setup_recon_test.sql + 20261231000900_data_reconciliation.sql
-- Labels ASCII-only.
-- ============================================================================

\set ON_ERROR_STOP off

-- Nettoyage rejouable
DELETE FROM public.inventory_movements WHERE business_id IN ('f0000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000002');
DELETE FROM public.stock_operations WHERE business_id IN ('f0000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000002');
DELETE FROM public.warehouse_stock WHERE business_id IN ('f0000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000002');
DELETE FROM public.products WHERE business_id IN ('f0000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000002');
DELETE FROM public.expenses WHERE business_id IN ('f0000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000002');
DELETE FROM public.sale_payments WHERE business_id IN ('f0000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000002');
DELETE FROM public.sales WHERE business_id IN ('f0000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000002');
DELETE FROM public.warehouses WHERE business_id IN ('f0000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000002');

-- Entrepot B1
INSERT INTO public.warehouses (id,business_id,name) VALUES
  ('f1000000-0000-0000-0000-0000000000a1','f0000000-0000-0000-0000-000000000001','W1');

-- ── VENTES B1 ────────────────────────────────────────────────────────────────
-- S1 saine : total 1000, paye 300, un paiement 300 (coherent)
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,payment_status) VALUES
 ('f2000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000001',1000,300,'partial');
INSERT INTO public.sale_payments (sale_id,business_id,amount,refunded_at,idempotency_key) VALUES
 ('f2000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000001',300,NULL,'pay-s1');

-- S2 ouverte mais totalement payee -> open_status_but_fully_paid
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,payment_status) VALUES
 ('f2000000-0000-0000-0000-000000000002','f0000000-0000-0000-0000-000000000001',500,500,'partial');
INSERT INTO public.sale_payments (sale_id,business_id,amount,refunded_at,idempotency_key) VALUES
 ('f2000000-0000-0000-0000-000000000002','f0000000-0000-0000-0000-000000000002',500,NULL,'pay-s2');

-- S3 payee mais reste du -> paid_status_with_balance
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,payment_status) VALUES
 ('f2000000-0000-0000-0000-000000000003','f0000000-0000-0000-0000-000000000001',800,600,'paid');

-- S4 annulee avec paiement NON rembourse -> cancelled_sale_with_open_payment
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,payment_status) VALUES
 ('f2000000-0000-0000-0000-000000000004','f0000000-0000-0000-0000-000000000001',200,200,'cancelled');
INSERT INTO public.sale_payments (sale_id,business_id,amount,refunded_at,idempotency_key) VALUES
 ('f2000000-0000-0000-0000-000000000004','f0000000-0000-0000-0000-000000000001',200,NULL,'pay-s4');

-- S5 surv payee -> overpaid
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,payment_status) VALUES
 ('f2000000-0000-0000-0000-000000000005','f0000000-0000-0000-0000-000000000001',200,250,'paid');

-- S6 paid_amount incohérent avec la somme des paiements (300 declare vs 100 reel)
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,payment_status) VALUES
 ('f2000000-0000-0000-0000-000000000006','f0000000-0000-0000-0000-000000000001',1000,300,'partial');
INSERT INTO public.sale_payments (sale_id,business_id,amount,refunded_at,idempotency_key) VALUES
 ('f2000000-0000-0000-0000-000000000006','f0000000-0000-0000-0000-000000000001',100,NULL,'pay-s6');

-- Doublon de cle d idempotence paiement (2 lignes meme sale+key)
INSERT INTO public.sale_payments (sale_id,business_id,amount,refunded_at,idempotency_key) VALUES
 ('f2000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000001',50,NULL,'DUPKEY'),
 ('f2000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000001',50,NULL,'DUPKEY');

-- Paiement orphelin (vente inexistante)
INSERT INTO public.sale_payments (sale_id,business_id,amount,refunded_at,idempotency_key) VALUES
 ('f9999999-0000-0000-0000-000000000099','f0000000-0000-0000-0000-000000000001',77,NULL,'orphan');

-- ── DEPENSES B1 ──────────────────────────────────────────────────────────────
INSERT INTO public.expenses (business_id,amount,expense_date,description,payment_status,payment_method) VALUES
 ('f0000000-0000-0000-0000-000000000001',50,'2026-06-01','Doublon loyer','paid','Cash'),
 ('f0000000-0000-0000-0000-000000000001',50,'2026-06-01','Doublon loyer','paid','Cash'),
 ('f0000000-0000-0000-0000-000000000001',12,'2026-06-02','Sans methode','paid',NULL);

-- ── STOCK B1 ─────────────────────────────────────────────────────────────────
-- P1 drift: stock produit 999 vs entrepot 100
INSERT INTO public.products (id,business_id,stock_quantity) VALUES
 ('f3000000-0000-0000-0000-000000000001','f0000000-0000-0000-0000-000000000001',999);
INSERT INTO public.warehouse_stock (business_id,product_id,warehouse_id,quantity) VALUES
 ('f0000000-0000-0000-0000-000000000001','f3000000-0000-0000-0000-000000000001','f1000000-0000-0000-0000-0000000000a1',100);

-- P2 sain: 50 = 50 (aucune anomalie)
INSERT INTO public.products (id,business_id,stock_quantity) VALUES
 ('f3000000-0000-0000-0000-000000000002','f0000000-0000-0000-0000-000000000001',50);
INSERT INTO public.warehouse_stock (business_id,product_id,warehouse_id,quantity) VALUES
 ('f0000000-0000-0000-0000-000000000001','f3000000-0000-0000-0000-000000000002','f1000000-0000-0000-0000-0000000000a1',50);

-- P3 stock sans ligne entrepot
INSERT INTO public.products (id,business_id,stock_quantity) VALUES
 ('f3000000-0000-0000-0000-000000000003','f0000000-0000-0000-0000-000000000001',10);

-- Operation stock dupliquee
INSERT INTO public.stock_operations (business_id,operation_key) VALUES
 ('f0000000-0000-0000-0000-000000000001','f4000000-0000-0000-0000-0000000000d1'),
 ('f0000000-0000-0000-0000-000000000001','f4000000-0000-0000-0000-0000000000d1');

-- Ligne warehouse_stock orpheline (produit manquant)
INSERT INTO public.warehouse_stock (business_id,product_id,warehouse_id,quantity) VALUES
 ('f0000000-0000-0000-0000-000000000001','f9999999-0000-0000-0000-000000000098','f1000000-0000-0000-0000-0000000000a1',7);

-- Transfert incomplet (transfer_out sans transfer_in de meme reference)
INSERT INTO public.inventory_movements (business_id,product_id,quantity,movement_type,reference_id) VALUES
 ('f0000000-0000-0000-0000-000000000001','f3000000-0000-0000-0000-000000000001',-5,'transfer_out','f5000000-0000-0000-0000-000000000001');

-- ── B2 propre (une seule vente saine + stock coherent) ───────────────────────
INSERT INTO public.sales (id,business_id,total_amount,paid_amount,payment_status) VALUES
 ('f2000000-0000-0000-0000-0000000000b2','f0000000-0000-0000-0000-000000000002',100,100,'paid');
INSERT INTO public.products (id,business_id,stock_quantity) VALUES
 ('f3000000-0000-0000-0000-0000000000b2','f0000000-0000-0000-0000-000000000002',5);
INSERT INTO public.warehouses (id,business_id,name) VALUES
 ('f1000000-0000-0000-0000-0000000000b2','f0000000-0000-0000-0000-000000000002','W2');
INSERT INTO public.warehouse_stock (business_id,product_id,warehouse_id,quantity) VALUES
 ('f0000000-0000-0000-0000-000000000002','f3000000-0000-0000-0000-0000000000b2','f1000000-0000-0000-0000-0000000000b2',5);

-- ── Rapports ─────────────────────────────────────────────────────────────────
DROP TABLE IF EXISTS recon_b1;
CREATE TEMP TABLE recon_b1 AS SELECT * FROM public.fn_reconcile_business('f0000000-0000-0000-0000-000000000001');
DROP TABLE IF EXISTS recon_b2;
CREATE TEMP TABLE recon_b2 AS SELECT * FROM public.fn_reconcile_business('f0000000-0000-0000-0000-000000000002');

DROP TABLE IF EXISTS _recon_results;
CREATE TEMP TABLE _recon_results (id SERIAL, name TEXT, passed BOOLEAN, detail TEXT);

DO $$
DECLARE n INT;
BEGIN
  -- Chaque type d anomalie attendu present pour B1
  PERFORM 1 FROM recon_b1 WHERE anomaly_type='sale_paid_amount_mismatch';
  INSERT INTO _recon_results VALUES (DEFAULT,'R01 sale_paid_amount_mismatch detecte', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='open_status_but_fully_paid';
  INSERT INTO _recon_results VALUES (DEFAULT,'R02 open_status_but_fully_paid', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='paid_status_with_balance';
  INSERT INTO _recon_results VALUES (DEFAULT,'R03 paid_status_with_balance', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='cancelled_sale_with_open_payment';
  INSERT INTO _recon_results VALUES (DEFAULT,'R04 cancelled_sale_with_open_payment', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='overpaid_sale';
  INSERT INTO _recon_results VALUES (DEFAULT,'R05 overpaid_sale', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='duplicate_payment_idempotency_key';
  INSERT INTO _recon_results VALUES (DEFAULT,'R06 duplicate_payment_key', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='orphan_payment';
  INSERT INTO _recon_results VALUES (DEFAULT,'R07 orphan_payment', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='duplicate_expense';
  INSERT INTO _recon_results VALUES (DEFAULT,'R08 duplicate_expense', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='paid_expense_without_method';
  INSERT INTO _recon_results VALUES (DEFAULT,'R09 paid_expense_without_method', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='stock_quantity_drift';
  INSERT INTO _recon_results VALUES (DEFAULT,'R10 stock_quantity_drift', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='stock_without_warehouse_row';
  INSERT INTO _recon_results VALUES (DEFAULT,'R11 stock_without_warehouse_row', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='duplicate_stock_operation_key';
  INSERT INTO _recon_results VALUES (DEFAULT,'R12 duplicate_stock_operation_key', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='orphan_warehouse_stock';
  INSERT INTO _recon_results VALUES (DEFAULT,'R13 orphan_warehouse_stock', FOUND, NULL);

  PERFORM 1 FROM recon_b1 WHERE anomaly_type='incomplete_transfer';
  INSERT INTO _recon_results VALUES (DEFAULT,'R14 incomplete_transfer', FOUND, NULL);

  -- Le produit sain P2 ne doit PAS etre signale en drift
  PERFORM 1 FROM recon_b1 WHERE anomaly_type='stock_quantity_drift' AND entity_id='f3000000-0000-0000-0000-000000000002';
  INSERT INTO _recon_results VALUES (DEFAULT,'R15 produit coherent NON signale (pas de faux positif)', NOT FOUND, NULL);

  -- Isolation : B2 n a AUCUNE anomalie (ses donnees sont saines)
  SELECT COUNT(*) INTO n FROM recon_b2;
  INSERT INTO _recon_results VALUES (DEFAULT,'R16 isolation: B2 propre (0 anomalie)', n=0, 'anomalies B2='||n);

  -- Toutes les anomalies B1 portent bien le business B1
  SELECT COUNT(*) INTO n FROM recon_b1 WHERE business_id <> 'f0000000-0000-0000-0000-000000000001';
  INSERT INTO _recon_results VALUES (DEFAULT,'R17 toutes les lignes sont scopees B1', n=0, 'hors scope='||n);
END $$;

-- ── Correction idempotente du drift stock P1 ─────────────────────────────────
DO $$
DECLARE r RECORD; n_log INT;
BEGIN
  SELECT * INTO r FROM public.fn_reconcile_apply_stock_fix(
    'f0000000-0000-0000-0000-000000000001','f3000000-0000-0000-0000-000000000001',NULL);
  INSERT INTO _recon_results VALUES (DEFAULT,'R18 correction stock 999 -> 100',
    r.ok AND NOT r.already_corrected AND r.old_qty=999 AND r.new_qty=100,
    'old='||r.old_qty||' new='||r.new_qty);

  SELECT * INTO r FROM public.fn_reconcile_apply_stock_fix(
    'f0000000-0000-0000-0000-000000000001','f3000000-0000-0000-0000-000000000001',NULL);
  INSERT INTO _recon_results VALUES (DEFAULT,'R19 correction rejouee idempotente',
    r.ok AND r.already_corrected, 'already='||r.already_corrected);

  SELECT COUNT(*) INTO n_log FROM public.reconciliation_correction_log
   WHERE business_id='f0000000-0000-0000-0000-000000000001'
     AND anomaly_type='stock_quantity_drift'
     AND entity_id='f3000000-0000-0000-0000-000000000001';
  INSERT INTO _recon_results VALUES (DEFAULT,'R20 une seule entree de journal de correction', n_log=1, 'logs='||n_log);

  -- La valeur est bien corrigee en base
  PERFORM 1 FROM public.products
   WHERE id='f3000000-0000-0000-0000-000000000001' AND stock_quantity=100;
  INSERT INTO _recon_results VALUES (DEFAULT,'R21 stock produit aligne sur 100', FOUND, NULL);
END $$;

SELECT name, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS resultat, detail
  FROM _recon_results ORDER BY id;

SELECT COUNT(*) FILTER (WHERE passed) AS tests_reussis,
       COUNT(*) FILTER (WHERE NOT passed) AS tests_echoues,
       COUNT(*) AS total
  FROM _recon_results;
