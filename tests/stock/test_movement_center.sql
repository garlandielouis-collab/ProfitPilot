-- ═══════════════════════════════════════════════════════════════════════════════
-- TESTS SQL — fn_stock_movement_center()
-- Isolation business, pagination, filtres type/entrepôt/recherche/direction,
-- ajustements, regroupement transferts, absence de doublons, référence nulle.
-- ═══════════════════════════════════════════════════════════════════════════════

\set ON_ERROR_STOP off

-- ── Jeu de données dédié (indépendant des autres tests) ───────────────────────
INSERT INTO public.businesses (id, name) VALUES
  ('dddd0000-0000-0000-0000-000000000001', 'MC Biz 1'),
  ('dddd0000-0000-0000-0000-000000000002', 'MC Biz 2')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.warehouses (id, business_id, name, is_default) VALUES
  ('dddd1000-0000-0000-0000-00000000000a', 'dddd0000-0000-0000-0000-000000000001', 'MC Entrepôt A', TRUE),
  ('dddd1000-0000-0000-0000-00000000000b', 'dddd0000-0000-0000-0000-000000000001', 'MC Entrepôt B', FALSE),
  ('dddd1000-0000-0000-0000-00000000000c', 'dddd0000-0000-0000-0000-000000000002', 'MC Entrepôt C', TRUE)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.products (id, business_id, name, sku, purchase_price, sale_price, stock_quantity, currency, reorder_point)
VALUES
  ('dddd2000-0000-0000-0000-000000000001', 'dddd0000-0000-0000-0000-000000000001', 'MC Widget', 'MC-SKU-1', 10, 15, 100, 'HTG', 5),
  ('dddd2000-0000-0000-0000-000000000002', 'dddd0000-0000-0000-0000-000000000002', 'MC Autre Produit', 'MC-SKU-2', 10, 15, 50, 'HTG', 5)
ON CONFLICT (id) DO NOTHING;

-- Nettoyer les mouvements MC avant de réinsérer (rejeu du test)
DELETE FROM public.inventory_movements WHERE business_id IN (
  'dddd0000-0000-0000-0000-000000000001','dddd0000-0000-0000-0000-000000000002');

-- Amorcer warehouse_stock (le trigger des mouvements met à jour ces lignes)
DELETE FROM public.warehouse_stock WHERE product_id IN (
  'dddd2000-0000-0000-0000-000000000001','dddd2000-0000-0000-0000-000000000002');
INSERT INTO public.warehouse_stock (business_id, warehouse_id, product_id, quantity) VALUES
  ('dddd0000-0000-0000-0000-000000000001','dddd1000-0000-0000-0000-00000000000a','dddd2000-0000-0000-0000-000000000001', 100),
  ('dddd0000-0000-0000-0000-000000000001','dddd1000-0000-0000-0000-00000000000b','dddd2000-0000-0000-0000-000000000001', 0),
  ('dddd0000-0000-0000-0000-000000000002','dddd1000-0000-0000-0000-00000000000c','dddd2000-0000-0000-0000-000000000002', 50);

-- Biz1 : vente -3, achat +20, ajustement +5 (SANS référence), ajustement -2,
--        transfert -4 A->B (deux jambes partageant la référence T1)
INSERT INTO public.inventory_movements
  (business_id, warehouse_id, product_id, movement_type, quantity, reference_type, reference_id, notes)
VALUES
  ('dddd0000-0000-0000-0000-000000000001','dddd1000-0000-0000-0000-00000000000a','dddd2000-0000-0000-0000-000000000001','sale_out',      -3, 'sale',       'dddd3000-0000-0000-0000-0000000000a1', 'Vente MC'),
  ('dddd0000-0000-0000-0000-000000000001','dddd1000-0000-0000-0000-00000000000a','dddd2000-0000-0000-0000-000000000001','purchase_in',   20, 'purchase',   'dddd3000-0000-0000-0000-0000000000b1', 'Achat MC'),
  ('dddd0000-0000-0000-0000-000000000001','dddd1000-0000-0000-0000-00000000000a','dddd2000-0000-0000-0000-000000000001','adjustment_in',  5, 'adjustment', NULL,                                  'Ajustement sans ref'),
  ('dddd0000-0000-0000-0000-000000000001','dddd1000-0000-0000-0000-00000000000a','dddd2000-0000-0000-0000-000000000001','adjustment_out',-2, 'adjustment', 'dddd3000-0000-0000-0000-0000000000c1', 'Correction MC'),
  ('dddd0000-0000-0000-0000-000000000001','dddd1000-0000-0000-0000-00000000000a','dddd2000-0000-0000-0000-000000000001','transfer_out',  -4, 'stock_transfer','dddd3000-0000-0000-0000-0000000000d1','Transfert MC'),
  ('dddd0000-0000-0000-0000-000000000001','dddd1000-0000-0000-0000-00000000000b','dddd2000-0000-0000-0000-000000000001','transfer_in',    4, 'stock_transfer','dddd3000-0000-0000-0000-0000000000d1','Transfert MC');

-- Biz2 : une vente (isolation)
INSERT INTO public.inventory_movements
  (business_id, warehouse_id, product_id, movement_type, quantity, reference_type, reference_id, notes)
VALUES
  ('dddd0000-0000-0000-0000-000000000002','dddd1000-0000-0000-0000-00000000000c','dddd2000-0000-0000-0000-000000000002','sale_out', -1, 'sale', 'dddd3000-0000-0000-0000-0000000000a2', 'Vente autre biz');

-- ── Harnais de résultats ─────────────────────────────────────────────────────
DROP TABLE IF EXISTS _mc_results;
CREATE TEMP TABLE _mc_results (id SERIAL, name TEXT, passed BOOLEAN, detail TEXT);

-- T01 : ensemble complet biz1 = 5 opérations unifiées (4 normales + 1 transfert)
DO $$
DECLARE v_rows INT; v_total BIGINT; v_in NUMERIC; v_out NUMERIC; v_tc BIGINT; v_tq NUMERIC; v_last TIMESTAMPTZ;
BEGIN
  SELECT count(*), max(total_count), max(sum_in_qty), max(sum_out_qty),
         max(transfer_count), max(transfer_qty), max(last_movement_at)
    INTO v_rows, v_total, v_in, v_out, v_tc, v_tq, v_last
  FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000001', NULL,'all',NULL,NULL,NULL,100,0);

  INSERT INTO _mc_results VALUES (DEFAULT,'T01 total unifié = 5', v_rows=5 AND v_total=5,
    'rows='||v_rows||' total='||v_total);
  INSERT INTO _mc_results VALUES (DEFAULT,'T02 indicateurs entrées=25 sorties=5',
    v_in=25 AND v_out=5, 'in='||v_in||' out='||v_out);
  INSERT INTO _mc_results VALUES (DEFAULT,'T03 transferts: 1 groupe / 4 unités',
    v_tc=1 AND v_tq=4, 'tcount='||v_tc||' tqty='||v_tq);
  INSERT INTO _mc_results VALUES (DEFAULT,'T04 dernier mouvement renseigné',
    v_last IS NOT NULL, 'last='||COALESCE(v_last::TEXT,'null'));
END $$;

-- T05 : filtre catégorie adjustment = 2
DO $$ DECLARE v INT; BEGIN
  SELECT count(*) INTO v FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000001', NULL,'adjustment',NULL,NULL,NULL,100,0);
  INSERT INTO _mc_results VALUES (DEFAULT,'T05 filtre ajustements = 2', v=2, 'adj='||v);
END $$;

-- T06 : filtre transfert = 1 avec source/dest
DO $$
DECLARE r RECORD;
BEGIN
  SELECT * INTO r FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000001', NULL,'transfer',NULL,NULL,NULL,100,0) LIMIT 1;
  INSERT INTO _mc_results VALUES (DEFAULT,'T06 transfert groupé A->B qté 4',
    r.category='transfer' AND r.quantity=4
      AND r.source_warehouse_id='dddd1000-0000-0000-0000-00000000000a'
      AND r.dest_warehouse_id='dddd1000-0000-0000-0000-00000000000b'
      AND r.group_ref='dddd3000-0000-0000-0000-0000000000d1',
    'qty='||r.quantity||' src='||COALESCE(r.source_warehouse_name,'?')||' dst='||COALESCE(r.dest_warehouse_name,'?'));
END $$;

-- T07 : filtre entrepôt B (destination) -> uniquement le transfert
DO $$ DECLARE v INT; BEGIN
  SELECT count(*) INTO v FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000001', NULL,'all','dddd1000-0000-0000-0000-00000000000b',NULL,NULL,100,0);
  INSERT INTO _mc_results VALUES (DEFAULT,'T07 entrepôt B -> 1 (transfert)', v=1, 'whB='||v);
END $$;

-- T08 : filtre entrepôt A -> les 5 (4 lignes + transfert source)
DO $$ DECLARE v INT; BEGIN
  SELECT count(*) INTO v FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000001', NULL,'all','dddd1000-0000-0000-0000-00000000000a',NULL,NULL,100,0);
  INSERT INTO _mc_results VALUES (DEFAULT,'T08 entrepôt A -> 5', v=5, 'whA='||v);
END $$;

-- T09 : recherche nom produit
DO $$ DECLARE v INT; BEGIN
  SELECT count(*) INTO v FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000001', 'Widget',NULL,NULL,NULL,NULL,100,0);
  INSERT INTO _mc_results VALUES (DEFAULT,'T09 recherche nom = 5', v=5, 'nom='||v);
END $$;

-- T10 : recherche SKU
DO $$ DECLARE v INT; BEGIN
  SELECT count(*) INTO v FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000001', 'MC-SKU',NULL,NULL,NULL,NULL,100,0);
  INSERT INTO _mc_results VALUES (DEFAULT,'T10 recherche SKU = 5', v=5, 'sku='||v);
END $$;

-- T11 : recherche sans résultat
DO $$ DECLARE v INT; BEGIN
  SELECT count(*) INTO v FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000001', 'INEXISTANT-XYZ',NULL,NULL,NULL,NULL,100,0);
  INSERT INTO _mc_results VALUES (DEFAULT,'T11 recherche vide = 0', v=0, 'none='||v);
END $$;

-- T12 : direction entrées = achat + ajustement+ = 2
DO $$ DECLARE v INT; BEGIN
  SELECT count(*) INTO v FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000001', NULL,NULL,NULL,NULL,'in',100,0);
  INSERT INTO _mc_results VALUES (DEFAULT,'T12 entrées uniquement = 2', v=2, 'in='||v);
END $$;

-- T13 : direction sorties = vente + ajustement- = 2
DO $$ DECLARE v INT; BEGIN
  SELECT count(*) INTO v FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000001', NULL,NULL,NULL,NULL,'out',100,0);
  INSERT INTO _mc_results VALUES (DEFAULT,'T13 sorties uniquement = 2', v=2, 'out='||v);
END $$;

-- T14 : pagination 2 par page, 3 pages, total_count stable = 5, ids disjoints
DO $$
DECLARE p1 UUID[]; p2 UUID[]; p3 UUID[]; c1 INT; c2 INT; c3 INT; tc BIGINT;
BEGIN
  SELECT array_agg(item_id), count(*), max(total_count) INTO p1,c1,tc
    FROM public.fn_stock_movement_center('dddd0000-0000-0000-0000-000000000001',NULL,'all',NULL,NULL,NULL,2,0);
  SELECT array_agg(item_id), count(*) INTO p2,c2
    FROM public.fn_stock_movement_center('dddd0000-0000-0000-0000-000000000001',NULL,'all',NULL,NULL,NULL,2,2);
  SELECT array_agg(item_id), count(*) INTO p3,c3
    FROM public.fn_stock_movement_center('dddd0000-0000-0000-0000-000000000001',NULL,'all',NULL,NULL,NULL,2,4);

  INSERT INTO _mc_results VALUES (DEFAULT,'T14 pagination 2/2/1 + total 5',
    c1=2 AND c2=2 AND c3=1 AND tc=5, 'pages='||c1||'/'||c2||'/'||c3||' total='||tc);
  INSERT INTO _mc_results VALUES (DEFAULT,'T15 pages sans doublon',
    NOT (p1 && p2) AND NOT (p2 && p3) AND NOT (p1 && p3), 'ids disjoints');
END $$;

-- T16 : isolation business (biz2 ne voit que son mouvement, pas MC Widget biz1)
DO $$ DECLARE v INT; v_other INT; BEGIN
  SELECT count(*) INTO v FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000002', NULL,'all',NULL,NULL,NULL,100,0);
  SELECT count(*) INTO v_other FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000002', 'Widget',NULL,NULL,NULL,NULL,100,0);
  INSERT INTO _mc_results VALUES (DEFAULT,'T16 isolation biz2 = 1 et aucun Widget',
    v=1 AND v_other=0, 'biz2='||v||' widget='||v_other);
END $$;

-- T17 : mouvement sans référence optionnelle bien présent (ajustement NULL)
DO $$ DECLARE v INT; BEGIN
  SELECT count(*) INTO v FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000001', NULL,'adjustment',NULL,NULL,NULL,100,0)
   WHERE reference_id IS NULL;
  INSERT INTO _mc_results VALUES (DEFAULT,'T17 ajustement sans référence accepté', v=1, 'null_ref='||v);
END $$;

-- T18 : absence de doublon transfert (1 groupe pour 2 lignes comptables)
DO $$ DECLARE g INT; rows_raw INT; BEGIN
  SELECT count(*) INTO g FROM public.fn_stock_movement_center(
    'dddd0000-0000-0000-0000-000000000001', NULL,'transfer',NULL,NULL,NULL,100,0);
  SELECT count(*) INTO rows_raw FROM public.inventory_movements
   WHERE business_id='dddd0000-0000-0000-0000-000000000001' AND movement_type IN ('transfer_in','transfer_out');
  INSERT INTO _mc_results VALUES (DEFAULT,'T18 transfert: 1 vue / 2 lignes comptables',
    g=1 AND rows_raw=2, 'vue='||g||' lignes='||rows_raw);
END $$;

-- ── Résultats ────────────────────────────────────────────────────────────────
SELECT name, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS resultat, detail
  FROM _mc_results ORDER BY id;

SELECT COUNT(*) FILTER (WHERE passed) AS tests_reussis,
       COUNT(*) FILTER (WHERE NOT passed) AS tests_echoues,
       COUNT(*) AS total
  FROM _mc_results;
