-- ═══════════════════════════════════════════════════════════════════════════════
-- TESTS SQL — fn_stock_transfer() durcie (gestion des transferts d'entrepôts)
--
-- 12 scénarios : transfert normal, décrément source, incrément dest, stock
-- insuffisant, cross-business, produit/entrepôt introuvables, même entrepôt,
-- rejeu idempotent, échec sans écriture partielle, cohérence.
-- (La concurrence réelle est testée via test_transfer_concurrent.sql + 2 sessions.)
--
-- Prérequis : test_schema.sql + setup_store_order_test.sql + migrations noyau
--            + 20261231000100_transfer_management.sql
-- Exécution : psql -d profitpilot_store_test -f test_transfer_kernel.sql
-- ═══════════════════════════════════════════════════════════════════════════════

\set ON_ERROR_STOP off

\set biz1  '11111111-1111-1111-1111-111111111111'
\set biz2  '22222222-2222-2222-2222-222222222222'
\set wh1   '31111111-1111-1111-1111-111111111111'
\set wh2   '32222222-2222-2222-2222-222222222222'
\set wh3   '33333333-3333-3333-3333-333333333333'
\set prod1 '51111111-1111-1111-1111-111111111111'
\set prod3 '53333333-3333-3333-3333-333333333333'

-- ── Réinitialisation déterministe ───────────────────────────────────────────
-- products.stock_quantity = total legacy : un transfert ne change pas le total,
-- donc on le réaligne sur 100 (les tests store-order antérieurs ont pu le modifier).
UPDATE public.products SET stock_quantity = 100 WHERE id = :'prod1';
UPDATE public.warehouse_stock SET quantity = 100
 WHERE warehouse_id = :'wh1' AND product_id = :'prod1';
UPDATE public.warehouse_stock SET quantity = 0
 WHERE warehouse_id = :'wh2' AND product_id = :'prod1';

DELETE FROM public.inventory_movements WHERE reference_type = 'stock_transfer';
DELETE FROM public.stock_operations WHERE reference_type = 'stock_transfer';

-- Table de résultats (session psql unique)
DROP TABLE IF EXISTS _transfer_results;
CREATE TEMP TABLE _transfer_results (id SERIAL, name TEXT, passed BOOLEAN, detail TEXT);

-- ── T01 + T02 + T03 + T12 : transfert normal 15 unités wh1 -> wh2 ──────────
DO $$
DECLARE r RECORD; v_src INT; v_dst INT; v_total INT; v_prod INT;
BEGIN
  SELECT * INTO r FROM public.fn_stock_transfer(
    'c1000000-0000-0000-0000-000000000001'::UUID,
    '11111111-1111-1111-1111-111111111111'::UUID,
    '31111111-1111-1111-1111-111111111111'::UUID,
    '32222222-2222-2222-2222-222222222222'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    NULL, 15, 0, 'HTG', 'Transfert test T01',
    'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::UUID
  );

  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T01 transfert normal ok', r.ok = true AND r.source_qty = 85 AND r.dest_qty = 15,
          'ok='||r.ok||' src='||r.source_qty||' dst='||r.dest_qty||' err='||COALESCE(r.error_code,''));

  SELECT quantity INTO v_src FROM public.warehouse_stock
   WHERE warehouse_id='31111111-1111-1111-1111-111111111111' AND product_id='51111111-1111-1111-1111-111111111111';
  SELECT quantity INTO v_dst FROM public.warehouse_stock
   WHERE warehouse_id='32222222-2222-2222-2222-222222222222' AND product_id='51111111-1111-1111-1111-111111111111';

  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T02 source décrémentée (100->85)', v_src = 85, 'source='||v_src);
  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T03 destination incrémentée (0->15)', v_dst = 15, 'dest='||v_dst);

  SELECT COALESCE(SUM(quantity),0) INTO v_total FROM public.warehouse_stock
   WHERE product_id='51111111-1111-1111-1111-111111111111'
     AND warehouse_id IN ('31111111-1111-1111-1111-111111111111','32222222-2222-2222-2222-222222222222');
  SELECT stock_quantity INTO v_prod FROM public.products
   WHERE id='51111111-1111-1111-1111-111111111111';

  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T12 cohérence total entrepôts = produit (100)', v_total = 100 AND v_prod = 100,
          'sum_wh='||v_total||' products.stock='||v_prod);
END $$;

-- ── T04 + T11 : stock insuffisant, aucune écriture partielle ────────────────
DO $$
DECLARE r RECORD; v_src INT; v_mov INT; v_ops INT;
BEGIN
  SELECT * INTO r FROM public.fn_stock_transfer(
    'c1000000-0000-0000-0000-000000000004'::UUID,
    '11111111-1111-1111-1111-111111111111'::UUID,
    '31111111-1111-1111-1111-111111111111'::UUID,
    '32222222-2222-2222-2222-222222222222'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    NULL, 1000, 0, 'HTG', 'Tentative insuffisante', NULL
  );

  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T04 stock insuffisant refusé', r.ok = false AND r.error_code = 'INSUFFICIENT_STOCK',
          'ok='||r.ok||' code='||COALESCE(r.error_code,'')||' msg='||COALESCE(r.error_message,''));

  SELECT quantity INTO v_src FROM public.warehouse_stock
   WHERE warehouse_id='31111111-1111-1111-1111-111111111111' AND product_id='51111111-1111-1111-1111-111111111111';
  SELECT COUNT(*) INTO v_mov FROM public.inventory_movements
   WHERE reference_id='c1000000-0000-0000-0000-000000000004'::UUID;
  SELECT COUNT(*) INTO v_ops FROM public.stock_operations
   WHERE operation_key='c1000000-0000-0000-0000-000000000004'::UUID;

  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T11 échec sans écriture partielle', v_src = 85 AND v_mov = 0 AND v_ops = 0,
          'source='||v_src||' mouvements='||v_mov||' opérations='||v_ops);
END $$;

-- ── T05 : entrepôt destination d'un autre business ──────────────────────────
DO $$
DECLARE r RECORD;
BEGIN
  SELECT * INTO r FROM public.fn_stock_transfer(
    'c1000000-0000-0000-0000-000000000005'::UUID,
    '11111111-1111-1111-1111-111111111111'::UUID,
    '31111111-1111-1111-1111-111111111111'::UUID,
    '33333333-3333-3333-3333-333333333333'::UUID,  -- wh3 biz2
    '51111111-1111-1111-1111-111111111111'::UUID,
    NULL, 1, 0, 'HTG', 'Cross biz dest', NULL
  );
  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T05 destination cross-business refusée', r.ok = false AND r.error_code = 'CROSS_BUSINESS_WAREHOUSE',
          'code='||COALESCE(r.error_code,''));
END $$;

-- ── T05b : entrepôt source d'un autre business ──────────────────────────────
DO $$
DECLARE r RECORD;
BEGIN
  SELECT * INTO r FROM public.fn_stock_transfer(
    'c1000000-0000-0000-0000-00000000005b'::UUID,
    '11111111-1111-1111-1111-111111111111'::UUID,
    '33333333-3333-3333-3333-333333333333'::UUID,  -- wh3 biz2 en source
    '32222222-2222-2222-2222-222222222222'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    NULL, 1, 0, 'HTG', 'Cross biz source', NULL
  );
  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T05b source cross-business refusée', r.ok = false AND r.error_code = 'CROSS_BUSINESS_WAREHOUSE',
          'code='||COALESCE(r.error_code,''));
END $$;

-- ── T06 : produit inexistant ────────────────────────────────────────────────
DO $$
DECLARE r RECORD;
BEGIN
  SELECT * INTO r FROM public.fn_stock_transfer(
    'c1000000-0000-0000-0000-000000000006'::UUID,
    '11111111-1111-1111-1111-111111111111'::UUID,
    '31111111-1111-1111-1111-111111111111'::UUID,
    '32222222-2222-2222-2222-222222222222'::UUID,
    '99999999-9999-9999-9999-999999999999'::UUID,
    NULL, 1, 0, 'HTG', 'Produit absent', NULL
  );
  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T06 produit inexistant refusé', r.ok = false AND r.error_code = 'PRODUCT_NOT_FOUND',
          'code='||COALESCE(r.error_code,''));
END $$;

-- ── T07 : entrepôt source inexistant ────────────────────────────────────────
DO $$
DECLARE r RECORD;
BEGIN
  SELECT * INTO r FROM public.fn_stock_transfer(
    'c1000000-0000-0000-0000-000000000007'::UUID,
    '11111111-1111-1111-1111-111111111111'::UUID,
    '88888888-8888-8888-8888-888888888888'::UUID,
    '32222222-2222-2222-2222-222222222222'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    NULL, 1, 0, 'HTG', 'Entrepôt absent', NULL
  );
  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T07 entrepôt inexistant refusé', r.ok = false AND r.error_code = 'SOURCE_WAREHOUSE_NOT_FOUND',
          'code='||COALESCE(r.error_code,''));
END $$;

-- ── T08 : source = destination ──────────────────────────────────────────────
DO $$
DECLARE r RECORD;
BEGIN
  SELECT * INTO r FROM public.fn_stock_transfer(
    'c1000000-0000-0000-0000-000000000008'::UUID,
    '11111111-1111-1111-1111-111111111111'::UUID,
    '31111111-1111-1111-1111-111111111111'::UUID,
    '31111111-1111-1111-1111-111111111111'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    NULL, 1, 0, 'HTG', 'Même entrepôt', NULL
  );
  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T08 même entrepôt refusé', r.ok = false AND r.error_code = 'SAME_WAREHOUSE',
          'code='||COALESCE(r.error_code,''));
END $$;

-- ── T08b : quantité nulle / négative ────────────────────────────────────────
DO $$
DECLARE r RECORD;
BEGIN
  SELECT * INTO r FROM public.fn_stock_transfer(
    'c1000000-0000-0000-0000-00000000008b'::UUID,
    '11111111-1111-1111-1111-111111111111'::UUID,
    '31111111-1111-1111-1111-111111111111'::UUID,
    '32222222-2222-2222-2222-222222222222'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    NULL, 0, 0, 'HTG', 'Qté nulle', NULL
  );
  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T08b quantité invalide refusée', r.ok = false AND r.error_code = 'INVALID_QUANTITY',
          'code='||COALESCE(r.error_code,''));
END $$;

-- ── T09 : rejeu idempotent de T01 (même clé, mêmes arguments) ───────────────
DO $$
DECLARE r RECORD; v_ops INT; v_mov INT; v_src INT; v_dst INT;
BEGIN
  SELECT * INTO r FROM public.fn_stock_transfer(
    'c1000000-0000-0000-0000-000000000001'::UUID,
    '11111111-1111-1111-1111-111111111111'::UUID,
    '31111111-1111-1111-1111-111111111111'::UUID,
    '32222222-2222-2222-2222-222222222222'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    NULL, 15, 0, 'HTG', 'Transfert test T01 rejeu',
    'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::UUID
  );

  SELECT COUNT(*) INTO v_ops FROM public.stock_operations
   WHERE operation_key='c1000000-0000-0000-0000-000000000001'::UUID;
  SELECT COUNT(*) INTO v_mov FROM public.inventory_movements
   WHERE reference_id='c1000000-0000-0000-0000-000000000001'::UUID;
  SELECT quantity INTO v_src FROM public.warehouse_stock
   WHERE warehouse_id='31111111-1111-1111-1111-111111111111' AND product_id='51111111-1111-1111-1111-111111111111';
  SELECT quantity INTO v_dst FROM public.warehouse_stock
   WHERE warehouse_id='32222222-2222-2222-2222-222222222222' AND product_id='51111111-1111-1111-1111-111111111111';

  INSERT INTO _transfer_results(name, passed, detail)
  VALUES ('T09 rejeu idempotent (1 op, 2 mvts, qtés stables)',
          r.ok = true AND v_ops = 1 AND v_mov = 2 AND v_src = 85 AND v_dst = 15,
          'ok='||r.ok||' ops='||v_ops||' mvts='||v_mov||' src='||v_src||' dst='||v_dst);
END $$;

-- ── Résultat final ──────────────────────────────────────────────────────────
SELECT name,
       CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS resultat,
       detail
  FROM _transfer_results
 ORDER BY id;

SELECT COUNT(*) FILTER (WHERE passed) AS tests_reussis,
       COUNT(*) FILTER (WHERE NOT passed) AS tests_echoues,
       COUNT(*) AS total
  FROM _transfer_results;
