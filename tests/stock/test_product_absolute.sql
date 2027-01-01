-- ═══════════════════════════════════════════════════════════════════════════════
-- TESTS SQL — fn_set_product_stock_absolute()
--
-- Couvre : augmentation, diminution, quantité identique (no-op), quantité
-- insuffisante / erreur avec rollback complet, produit cross-business, produit
-- inexistant, cible négative. La concurrence réelle est dans
-- product_abs_concurrent.sql + deux sessions parallèles.
--
-- Prérequis : test_schema + setup_store_order_test + migrations noyau
--            + 20261231000200_product_stock_absolute_kernel
-- ═══════════════════════════════════════════════════════════════════════════════

\set ON_ERROR_STOP off

\set biz1  '11111111-1111-1111-1111-111111111111'
\set biz2  '22222222-2222-2222-2222-222222222222'
\set wh1   '31111111-1111-1111-1111-111111111111'
\set prod1 '51111111-1111-1111-1111-111111111111'

-- ── Réinitialisation ─────────────────────────────────────────────────────────
UPDATE public.products SET stock_quantity = 20
 WHERE id = :'prod1';
UPDATE public.warehouse_stock SET quantity = 20
 WHERE warehouse_id = :'wh1' AND product_id = :'prod1';
DELETE FROM public.inventory_movements WHERE reference_type = 'product_absolute_set';
DELETE FROM public.stock_operations WHERE reference_type = 'product_absolute_set';

DROP TABLE IF EXISTS _abs_results;
CREATE TEMP TABLE _abs_results (id SERIAL, name TEXT, passed BOOLEAN, detail TEXT);

-- ── AUGMENTATION 20 -> 27 (+7) ───────────────────────────────────────────────
DO $$
DECLARE r RECORD; v_p INT; v_w INT; v_mov INT; v_op INT;
BEGIN
  SELECT COUNT(*) INTO v_mov FROM public.inventory_movements WHERE reference_type='product_absolute_set';
  SELECT COUNT(*) INTO v_op  FROM public.stock_operations    WHERE reference_type='product_absolute_set';

  SELECT * INTO r FROM public.fn_set_product_stock_absolute(
    '11111111-1111-1111-1111-111111111111'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    27, '31111111-1111-1111-1111-111111111111'::UUID,
    'Test augmentation', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::UUID, NULL
  );

  SELECT stock_quantity INTO v_p FROM public.products WHERE id='51111111-1111-1111-1111-111111111111';
  SELECT quantity INTO v_w FROM public.warehouse_stock
   WHERE warehouse_id='31111111-1111-1111-1111-111111111111' AND product_id='51111111-1111-1111-1111-111111111111';

  INSERT INTO _abs_results(name, passed, detail)
  VALUES ('A1 augmentation 20->27 delta +7',
    r.ok = true AND r.delta = 7 AND r.movement_created = true AND v_p = 27 AND v_w = 27,
    'delta='||r.delta||' mv='||r.movement_created||' product='||v_p||' wh='||v_w);

  INSERT INTO _abs_results(name, passed, detail)
  SELECT 'A2 un mouvement adjustment_in +7',
         COUNT(*) = 1 AND COALESCE(SUM(quantity),0) = 7,
         'nouveaux mouvements='||COUNT(*)||' somme='||COALESCE(SUM(quantity),0)
    FROM public.inventory_movements
   WHERE reference_type='product_absolute_set' AND movement_type='adjustment_in' AND quantity=7;

  INSERT INTO _abs_results(name, passed, detail)
  SELECT 'A3 une opération stock tracée',
         COUNT(*) = 1, 'ops='||COUNT(*)
    FROM public.stock_operations WHERE reference_type='product_absolute_set';
END $$;

-- ── DIMINUTION 27 -> 15 (-12) ───────────────────────────────────────────────
DO $$
DECLARE r RECORD; v_p INT; v_w INT;
BEGIN
  SELECT * INTO r FROM public.fn_set_product_stock_absolute(
    '11111111-1111-1111-1111-111111111111'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    15, '31111111-1111-1111-1111-111111111111'::UUID,
    'Test diminution', NULL, NULL
  );

  SELECT stock_quantity INTO v_p FROM public.products WHERE id='51111111-1111-1111-1111-111111111111';
  SELECT quantity INTO v_w FROM public.warehouse_stock
   WHERE warehouse_id='31111111-1111-1111-1111-111111111111' AND product_id='51111111-1111-1111-1111-111111111111';

  INSERT INTO _abs_results(name, passed, detail)
  VALUES ('D1 diminution 27->15 delta -12',
    r.ok = true AND r.delta = -12 AND r.movement_created = true AND v_p = 15 AND v_w = 15,
    'delta='||r.delta||' product='||v_p||' wh='||v_w);

  INSERT INTO _abs_results(name, passed, detail)
  SELECT 'D2 mouvement adjustment_out -12',
         COUNT(*) = 1, 'mouvements -12='||COUNT(*)
    FROM public.inventory_movements
   WHERE reference_type='product_absolute_set' AND movement_type='adjustment_out' AND quantity=-12;
END $$;

-- ── QUANTITÉ IDENTIQUE : no-op, aucun mouvement ─────────────────────────────
DO $$
DECLARE r RECORD; v_mov_before INT; v_mov_after INT; v_op_before INT; v_op_after INT;
BEGIN
  SELECT COUNT(*) INTO v_mov_before FROM public.inventory_movements WHERE reference_type='product_absolute_set';
  SELECT COUNT(*) INTO v_op_before  FROM public.stock_operations    WHERE reference_type='product_absolute_set';

  SELECT * INTO r FROM public.fn_set_product_stock_absolute(
    '11111111-1111-1111-1111-111111111111'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    15, '31111111-1111-1111-1111-111111111111'::UUID,
    'Rejeu identique', NULL, NULL
  );

  SELECT COUNT(*) INTO v_mov_after FROM public.inventory_movements WHERE reference_type='product_absolute_set';
  SELECT COUNT(*) INTO v_op_after  FROM public.stock_operations    WHERE reference_type='product_absolute_set';

  INSERT INTO _abs_results(name, passed, detail)
  VALUES ('N1 quantité identique = no-op',
    r.ok = true AND r.movement_created = false AND r.delta = 0
      AND v_mov_after = v_mov_before AND v_op_after = v_op_before,
    'mv='||r.movement_created||' delta='||r.delta||' mouvements '||v_mov_before||'->'||v_mov_after);
END $$;

-- ── SOUISSION RÉPÉTÉE (même cible après succès) : idempotence par convergence ─
DO $$
DECLARE r1 RECORD; r2 RECORD; v_mov INT;
BEGIN
  -- 15 -> 18 (première soumission)
  SELECT * INTO r1 FROM public.fn_set_product_stock_absolute(
    '11111111-1111-1111-1111-111111111111'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    18, '31111111-1111-1111-1111-111111111111'::UUID, NULL, NULL, NULL);
  -- répétition de la même soumission (cible 18)
  SELECT * INTO r2 FROM public.fn_set_product_stock_absolute(
    '11111111-1111-1111-1111-111111111111'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    18, '31111111-1111-1111-1111-111111111111'::UUID, NULL, NULL, NULL);

  SELECT COUNT(*) INTO v_mov FROM public.inventory_movements
   WHERE reference_type='product_absolute_set' AND quantity=3;

  INSERT INTO _abs_results(name, passed, detail)
  VALUES ('R1 soumission répétée sans double mouvement',
    r1.movement_created = true AND r2.movement_created = false AND v_mov = 1,
    'm1='||r1.movement_created||' m2='||r2.movement_created||' mv +3='||v_mov);
END $$;

-- ── QUANTITÉ INSUFFISANTE / ERREUR : rollback complet ───────────────────────
-- On crée une dérive : produit=20 mais entrepôt=5. Une cible 0 demande -20,
-- le noyau refuse (5-20 < 0). Tout doit rester inchangé (rollback).
DO $$
DECLARE
  r RECORD; v_p INT; v_w INT; v_mov_before INT; v_mov_after INT; v_op_after INT;
  v_sqlstate TEXT; v_msg TEXT;
BEGIN
  UPDATE public.products SET stock_quantity = 20 WHERE id='51111111-1111-1111-1111-111111111111';
  UPDATE public.warehouse_stock SET quantity = 5
   WHERE warehouse_id='31111111-1111-1111-1111-111111111111' AND product_id='51111111-1111-1111-1111-111111111111';

  SELECT COUNT(*) INTO v_mov_before FROM public.inventory_movements WHERE reference_type='product_absolute_set';

  BEGIN
    SELECT * INTO r FROM public.fn_set_product_stock_absolute(
      '11111111-1111-1111-1111-111111111111'::UUID,
      '51111111-1111-1111-1111-111111111111'::UUID,
      0, '31111111-1111-1111-1111-111111111111'::UUID,
      'Tentative insuffisante', NULL, NULL);
  EXCEPTION WHEN OTHERS THEN
    v_sqlstate := SQLSTATE; v_msg := SQLERRM;
  END;

  SELECT stock_quantity INTO v_p FROM public.products WHERE id='51111111-1111-1111-1111-111111111111';
  SELECT quantity INTO v_w FROM public.warehouse_stock
   WHERE warehouse_id='31111111-1111-1111-1111-111111111111' AND product_id='51111111-1111-1111-1111-111111111111';
  SELECT COUNT(*) INTO v_mov_after FROM public.inventory_movements WHERE reference_type='product_absolute_set';
  SELECT COUNT(*) INTO v_op_after FROM public.stock_operations WHERE reference_type='product_absolute_set';

  INSERT INTO _abs_results(name, passed, detail)
  VALUES ('E1 stock insuffisant refusé + rollback complet',
    v_sqlstate = 'P0005' AND v_p = 20 AND v_w = 5 AND v_mov_after = v_mov_before,
    'sqlstate='||COALESCE(v_sqlstate,'')||' product='||v_p||' wh='||v_w||' mv '||v_mov_before||'->'||v_mov_after);
END $$;

-- ── PRODUIT CROSS-BUSINESS ──────────────────────────────────────────────────
DO $$
DECLARE r RECORD; v_state TEXT;
BEGIN
  BEGIN
    SELECT * INTO r FROM public.fn_set_product_stock_absolute(
      '22222222-2222-2222-2222-222222222222'::UUID,  -- biz2
      '51111111-1111-1111-1111-111111111111'::UUID,  -- produit biz1
      30, NULL, NULL, NULL, NULL);
  EXCEPTION WHEN OTHERS THEN v_state := SQLSTATE;
  END;
  INSERT INTO _abs_results(name, passed, detail)
  VALUES ('S1 produit cross-business refusé', v_state = '42501', 'sqlstate='||COALESCE(v_state,''));
END $$;

-- ── PRODUIT INEXISTANT ───────────────────────────────────────────────────────
DO $$
DECLARE r RECORD; v_state TEXT;
BEGIN
  BEGIN
    SELECT * INTO r FROM public.fn_set_product_stock_absolute(
      '11111111-1111-1111-1111-111111111111'::UUID,
      '99999999-9999-9999-9999-999999999999'::UUID,
      30, NULL, NULL, NULL, NULL);
  EXCEPTION WHEN OTHERS THEN v_state := SQLSTATE;
  END;
  INSERT INTO _abs_results(name, passed, detail)
  VALUES ('S2 produit inexistant refusé', v_state = 'P0002', 'sqlstate='||COALESCE(v_state,''));
END $$;

-- ── CIBLE NÉGATIVE ──────────────────────────────────────────────────────────
DO $$
DECLARE r RECORD; v_state TEXT;
BEGIN
  BEGIN
    SELECT * INTO r FROM public.fn_set_product_stock_absolute(
      '11111111-1111-1111-1111-111111111111'::UUID,
      '51111111-1111-1111-1111-111111111111'::UUID,
      -5, NULL, NULL, NULL, NULL);
  EXCEPTION WHEN OTHERS THEN v_state := SQLSTATE;
  END;
  INSERT INTO _abs_results(name, passed, detail)
  VALUES ('S3 quantité négative refusée', v_state = 'P0003', 'sqlstate='||COALESCE(v_state,''));
END $$;

-- ── RÉSULTAT ────────────────────────────────────────────────────────────────
SELECT name, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS resultat, detail
  FROM _abs_results ORDER BY id;

SELECT COUNT(*) FILTER (WHERE passed) AS tests_reussis,
       COUNT(*) FILTER (WHERE NOT passed) AS tests_echoues,
       COUNT(*) AS total
  FROM _abs_results;
