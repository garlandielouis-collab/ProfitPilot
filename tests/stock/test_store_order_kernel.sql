-- ═══════════════════════════════════════════════════════════════════════════════
-- TESTS — confirm_store_order() via le noyau transactionnel de stock
--
-- Valide la migration de confirm_store_order() vers fn_stock_operation()
-- à travers le wrapper fn_store_order_stock_operation().
--
-- Prérequis : test_schema.sql, setup_store_order_test.sql,
--             20261229000000_stock_transactional_kernel.sql,
--             20261231000000_store_order_stock_kernel.sql
-- ═══════════════════════════════════════════════════════════════════════════════

\set ON_ERROR_STOP off

-- ── Données de référence (test_schema.sql) ──────────────────────────────────
\set biz1 '11111111-1111-1111-1111-111111111111'
\set biz2 '22222222-2222-2222-2222-222222222222'
\set wh1  '31111111-1111-1111-1111-111111111111'
\set prod1 '51111111-1111-1111-1111-111111111111'
\set prod3 '53333333-3333-3333-3333-333333333333'

-- ── Réinitialisation de l'état de stock ─────────────────────────────────────
-- Ordre : orders d'abord (référence sales), puis sales, puis le reste
DELETE FROM public.order_items;
DELETE FROM public.orders;
DELETE FROM public.sale_items;
DELETE FROM public.sales;
DELETE FROM public.stock_operations;
DELETE FROM public.inventory_movements;
-- Nettoyer TOUS les warehouse_stock pour prod1 et recréer les 2 lignes canoniques
DELETE FROM public.warehouse_stock WHERE product_id = :'prod1';
INSERT INTO public.warehouse_stock (business_id, warehouse_id, product_id, quantity)
VALUES ('11111111-1111-1111-1111-111111111111', '31111111-1111-1111-1111-111111111111', :'prod1', 100);
INSERT INTO public.warehouse_stock (business_id, warehouse_id, product_id, quantity)
VALUES ('11111111-1111-1111-1111-111111111111', '32222222-2222-2222-2222-222222222222', :'prod1', 0);
UPDATE public.products SET stock_quantity = 100 WHERE id = :'prod1';
UPDATE public.products SET stock_quantity = 200 WHERE id = :'prod3';
UPDATE public.warehouse_stock SET quantity = 100 WHERE product_id = :'prod1' AND warehouse_id = :'wh1';
UPDATE public.warehouse_stock SET quantity = 0 WHERE product_id = :'prod1' AND warehouse_id = '32222222-2222-2222-2222-222222222222';

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 1 — Confirmation normale : stock décrémenté une fois'
\echo '═══════════════════════════════════════════════════════════════════════════════'

INSERT INTO public.orders (id, business_id, order_number, customer_name, customer_email, status, payment_status, total, currency)
VALUES ('a0000000-0000-0000-0000-000000000001', :'biz1', 'ORD-TEST-001', 'Client Test', 'client@test.local', 'pending', 'paid', 1500, 'HTG');

INSERT INTO public.order_items (order_id, business_id, product_id, product_name, quantity, unit_price, total_price)
VALUES ('a0000000-0000-0000-0000-000000000001', :'biz1', :'prod1', 'Produit Test 1', 10, 150, 1500);

SELECT 'Avant confirmation' AS etape, stock_quantity AS product_stock FROM public.products WHERE id = :'prod1';
SELECT 'Avant confirmation' AS etape, quantity AS warehouse_qty FROM public.warehouse_stock WHERE product_id = :'prod1' AND warehouse_id = :'wh1';

SELECT public.confirm_store_order('a0000000-0000-0000-0000-000000000001'::UUID) AS sale_id;

SELECT 'Après confirmation' AS etape, stock_quantity AS product_stock FROM public.products WHERE id = :'prod1';
SELECT 'Après confirmation' AS etape, quantity AS warehouse_qty FROM public.warehouse_stock WHERE product_id = :'prod1' AND warehouse_id = :'wh1';
SELECT 'Opérations stock' AS etape, COUNT(*) AS nb_ops FROM public.stock_operations WHERE product_id = :'prod1';
SELECT 'Mouvements' AS etape, COUNT(*) AS nb_mov FROM public.inventory_movements WHERE product_id = :'prod1';

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 2 — Deuxième confirmation : aucune nouvelle décrémentation'
\echo '═══════════════════════════════════════════════════════════════════════════════'

SELECT public.confirm_store_order('a0000000-0000-0000-0000-000000000001'::UUID) AS sale_id_2eme_appel;

SELECT 'Après 2ème confirmation' AS etape, stock_quantity AS product_stock FROM public.products WHERE id = :'prod1';
SELECT 'Opérations stock' AS etape, COUNT(*) AS nb_ops FROM public.stock_operations WHERE product_id = :'prod1';
SELECT 'Mouvements' AS etape, COUNT(*) AS nb_mov FROM public.inventory_movements WHERE product_id = :'prod1';

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 3 — Stock insuffisant : transaction annulée, aucune écriture partielle'
\echo '═══════════════════════════════════════════════════════════════════════════════'

UPDATE public.products SET stock_quantity = 5 WHERE id = :'prod1';
UPDATE public.warehouse_stock SET quantity = 5 WHERE product_id = :'prod1' AND warehouse_id = :'wh1';
UPDATE public.warehouse_stock SET quantity = 0 WHERE product_id = :'prod1' AND warehouse_id = '32222222-2222-2222-2222-222222222222';

INSERT INTO public.orders (id, business_id, order_number, customer_name, customer_email, status, payment_status, total, currency)
VALUES ('a0000000-0000-0000-0000-000000000002', :'biz1', 'ORD-TEST-002', 'Client Test', 'client@test.local', 'pending', 'paid', 15000, 'HTG');

INSERT INTO public.order_items (order_id, business_id, product_id, product_name, quantity, unit_price, total_price)
VALUES ('a0000000-0000-0000-0000-000000000002', :'biz1', :'prod1', 'Produit Test 1', 100, 150, 15000);

SELECT 'Avant tentative' AS etape, stock_quantity AS product_stock FROM public.products WHERE id = :'prod1';
SELECT 'Opérations avant' AS etape, COUNT(*) AS nb_ops FROM public.stock_operations WHERE product_id = :'prod1';
SELECT 'Ventes avant' AS etape, COUNT(*) AS nb_sales FROM public.sales;

\echo '→ Appel confirm_store_order (doit échouer avec stock insuffisant)'
SELECT public.confirm_store_order('a0000000-0000-0000-0000-000000000002'::UUID) AS echec_attendu;

SELECT 'Après échec' AS etape, stock_quantity AS product_stock FROM public.products WHERE id = :'prod1';
SELECT 'Opérations après' AS etape, COUNT(*) AS nb_ops FROM public.stock_operations WHERE product_id = :'prod1';
SELECT 'Ventes après' AS etape, COUNT(*) AS nb_sales FROM public.sales;
SELECT 'Mouvements après' AS etape, COUNT(*) AS nb_mov FROM public.inventory_movements WHERE product_id = :'prod1';
SELECT 'Statut commande' AS etape, status, sale_id FROM public.orders WHERE id = 'a0000000-0000-0000-0000-000000000002';

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 4 — Nouvelle tentative après correction du stock : confirmation possible'
\echo '═══════════════════════════════════════════════════════════════════════════════'

UPDATE public.products SET stock_quantity = 200 WHERE id = :'prod1';
UPDATE public.warehouse_stock SET quantity = 200 WHERE product_id = :'prod1' AND warehouse_id = :'wh1';
UPDATE public.warehouse_stock SET quantity = 0 WHERE product_id = :'prod1' AND warehouse_id = '32222222-2222-2222-2222-222222222222';

\echo '→ Stock corrigé à 200, nouvel appel confirm_store_order'
SELECT public.confirm_store_order('a0000000-0000-0000-0000-000000000002'::UUID) AS sale_id_apres_correction;

SELECT 'Après correction' AS etape, stock_quantity AS product_stock FROM public.products WHERE id = :'prod1';
SELECT 'Statut commande' AS etape, status, sale_id IS NOT NULL AS a_une_vente FROM public.orders WHERE id = 'a0000000-0000-0000-0000-000000000002';

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 5 — Commande d''un autre business : refusée par le wrapper'
\echo '═══════════════════════════════════════════════════════════════════════════════'

-- Tenter d'appeler le wrapper avec un business_id ne correspondant pas à la commande
SELECT * FROM public.fn_store_order_stock_operation(
  'a0000000-0000-0000-0000-000000000001'::UUID,  -- p_order_id (appartient à biz1)
  '22222222-2222-2222-2222-222222222222'::UUID,  -- p_business_id (biz2 - FAUX)
  :'prod1',                                       -- p_product_id
  NULL,                                           -- p_variant_id
  1,                                              -- p_quantity
  0,                                              -- p_unit_cost
  'HTG',                                          -- p_currency
  NULL,                                           -- p_reference_id
  'Tentative cross-business',                     -- p_notes
  NULL,                                           -- p_created_by
  FALSE                                           -- p_allow_backorders
);

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 6 — Commande inexistante : refusée'
\echo '═══════════════════════════════════════════════════════════════════════════════'

SELECT * FROM public.fn_store_order_stock_operation(
  'ffffffff-ffff-ffff-ffff-ffffffffffff'::UUID,  -- p_order_id (inexistant)
  :'biz1',                                        -- p_business_id
  :'prod1',                                       -- p_product_id
  NULL, 1, 0, 'HTG', NULL, 'Commande inexistante', NULL, FALSE
);

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 7 — Permissions : fn_store_order_stock_operation inaccessible à authenticated'
\echo '═══════════════════════════════════════════════════════════════════════════════'

\echo '→ Tentative SET ROLE authenticated + appel (doit échouer avec permission denied)'
SET ROLE authenticated;
SELECT * FROM public.fn_store_order_stock_operation(
  'a0000000-0000-0000-0000-000000000001'::UUID,
  '11111111-1111-1111-1111-111111111111'::UUID,
  '51111111-1111-1111-1111-111111111111'::UUID,
  NULL, 1, 0, 'HTG', NULL, 'Test permission', NULL, FALSE
);
RESET ROLE;

\echo ''
\echo '→ Vérification : authenticated n''a pas le GRANT EXECUTE'
SELECT grantee, privilege_type
FROM information_schema.routine_privileges
WHERE routine_name = 'fn_store_order_stock_operation'
ORDER BY grantee;

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 8 — Cohérence finale : products / warehouse_stock / stock_operations / inventory_movements'
\echo '═══════════════════════════════════════════════════════════════════════════════'

SELECT p.id, p.stock_quantity AS product_stock,
       COALESCE(SUM(ws.quantity), 0) AS warehouse_total,
       CASE WHEN p.stock_quantity = COALESCE(SUM(ws.quantity), 0) THEN 'COHERENT' ELSE 'INCOHERENT' END AS statut
FROM public.products p
LEFT JOIN public.warehouse_stock ws ON ws.product_id = p.id AND ws.business_id = p.business_id
WHERE p.id = :'prod1'
GROUP BY p.id, p.stock_quantity;

SELECT 'Résumé stock_operations' AS etape,
       operation_type, quantity, reference_type,
       (reference_id IS NOT NULL) AS a_reference
FROM public.stock_operations
WHERE product_id = :'prod1'
ORDER BY created_at;

SELECT 'Résumé inventory_movements' AS etape,
       movement_type, quantity, reference_type
FROM public.inventory_movements
WHERE product_id = :'prod1'
ORDER BY created_at;

SELECT 'Résumé commandes' AS etape, order_number, status, (sale_id IS NOT NULL) AS confirmee
FROM public.orders
ORDER BY order_number;

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TOUS LES TESTS TERMINÉS'
\echo '═══════════════════════════════════════════════════════════════════════════════'
