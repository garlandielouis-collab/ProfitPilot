-- ═══════════════════════════════════════════════════════════════════════════════
-- TESTS DU NOYAU TRANSACTIONNEL DE STOCK
--
-- Ces tests valident fn_stock_operation() et fn_stock_transfer() sur une base
-- de test locale. Ils utilisent le mock Supabase (schema de test) et non la
-- base de production.
-- ═══════════════════════════════════════════════════════════════════════════════

\set ON_ERROR_STOP on

-- Variables de test
\set biz1 '11111111-1111-1111-1111-111111111111'
\set biz2 '22222222-2222-2222-2222-222222222222'
\set wh1 '31111111-1111-1111-1111-111111111111'
\set wh2 '32222222-2222-2222-2222-222222222222'
\set wh3 '33333333-3333-3333-3333-333333333333'
\set prod1 '51111111-1111-1111-1111-111111111111'
\set prod2 '52222222-2222-2222-2222-222222222222'
\set prod3 '53333333-3333-3333-3333-333333333333'
\set user1 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'

-- Fonction helper pour afficher les résultats
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 1 — Ajustement de stock (entrée)'
\echo '═══════════════════════════════════════════════════════════════════════════════'

-- État avant
SELECT 'Avant ajustement' AS etape,
  ws.quantity AS warehouse_qty,
  p.stock_quantity AS product_qty
FROM public.warehouse_stock ws
JOIN public.products p ON p.id = ws.product_id
WHERE ws.business_id = :'biz1'
  AND ws.warehouse_id = :'wh1'
  AND ws.product_id = :'prod1';

-- Appel : entrée de +25 unités
SELECT * FROM public.fn_stock_operation(
  gen_random_uuid(),
  'adjustment_in',
  :'biz1', :'wh1', :'prod1', NULL,
  25, 100.0000, 'HTG',
  'adjustment', NULL, 'Inventaire physique',
  :'user1'
);

-- État après
SELECT 'Après ajustement (+25)' AS etape,
  ws.quantity AS warehouse_qty,
  p.stock_quantity AS product_qty
FROM public.warehouse_stock ws
JOIN public.products p ON p.id = ws.product_id
WHERE ws.business_id = :'biz1'
  AND ws.warehouse_id = :'wh1'
  AND ws.product_id = :'prod1';

-- Vérification : il doit y avoir exactement une entrée dans stock_operations
SELECT COUNT(*) AS nb_operations
FROM public.stock_operations
WHERE operation_key IS NOT NULL;

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 2 — Vente et décrémentation'
\echo '═══════════════════════════════════════════════════════════════════════════════'

-- État avant
SELECT 'Avant vente' AS etape,
  ws.quantity AS warehouse_qty
FROM public.warehouse_stock ws
WHERE ws.business_id = :'biz1'
  AND ws.warehouse_id = :'wh1'
  AND ws.product_id = :'prod1';

-- Vente : sortie de 30 unités
SELECT * FROM public.fn_stock_operation(
  gen_random_uuid(),
  'sale_out',
  :'biz1', :'wh1', :'prod1', NULL,
  -30, 100.0000, 'HTG',
  'sale_item', gen_random_uuid(), 'Vente INV-001',
  :'user1'
);

-- État après
SELECT 'Après vente (-30)' AS etape,
  ws.quantity AS warehouse_qty,
  p.stock_quantity AS product_qty
FROM public.warehouse_stock ws
JOIN public.products p ON p.id = ws.product_id
WHERE ws.business_id = :'biz1'
  AND ws.warehouse_id = :'wh1'
  AND ws.product_id = :'prod1';

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 3 — Retour et restauration'
\echo '═══════════════════════════════════════════════════════════════════════════════'

-- Retour : entrée de 10 unités (retour client)
SELECT * FROM public.fn_stock_operation(
  gen_random_uuid(),
  'return_in',
  :'biz1', :'wh1', :'prod1', NULL,
  10, 100.0000, 'HTG',
  'sale_return', gen_random_uuid(), 'Retour client RET-001',
  :'user1'
);

-- Vérification
SELECT 'Après retour (+10)' AS etape,
  ws.quantity AS warehouse_qty,
  p.stock_quantity AS product_qty
FROM public.warehouse_stock ws
JOIN public.products p ON p.id = ws.product_id
WHERE ws.business_id = :'biz1'
  AND ws.warehouse_id = :'wh1'
  AND ws.product_id = :'prod1';

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 4 — Transfert entre entrepôts'
\echo '═══════════════════════════════════════════════════════════════════════════════'

-- État avant transfert
SELECT 'Avant transfert' AS etape,
  ws_source.quantity AS source_qty,
  ws_dest.quantity AS dest_qty
FROM public.warehouse_stock ws_source
JOIN public.warehouse_stock ws_dest
  ON ws_dest.business_id = ws_source.business_id
  AND ws_dest.product_id = ws_source.product_id
  AND ws_dest.warehouse_id = :'wh2'
WHERE ws_source.business_id = :'biz1'
  AND ws_source.warehouse_id = :'wh1'
  AND ws_source.product_id = :'prod1';

-- Transfert de 15 unités de wh1 vers wh2
SELECT * FROM public.fn_stock_transfer(
  gen_random_uuid(),
  :'biz1', :'wh1', :'wh2', :'prod1', NULL,
  15, 100.0000, 'HTG',
  'Transfert entrepôt principal -> secondaire',
  :'user1'
);

-- État après transfert
SELECT 'Après transfert (15 de wh1 vers wh2)' AS etape,
  ws_source.quantity AS source_qty,
  ws_dest.quantity AS dest_qty
FROM public.warehouse_stock ws_source
JOIN public.warehouse_stock ws_dest
  ON ws_dest.business_id = ws_source.business_id
  AND ws_dest.product_id = ws_source.product_id
  AND ws_dest.warehouse_id = :'wh2'
WHERE ws_source.business_id = :'biz1'
  AND ws_source.warehouse_id = :'wh1'
  AND ws_source.product_id = :'prod1';

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 5 — Cohérence products.stock_quantity vs warehouse_stock'
\echo '═══════════════════════════════════════════════════════════════════════════════'

SELECT p.id, p.name,
  p.stock_quantity AS product_stock,
  COALESCE(SUM(ws.quantity), 0) AS warehouse_total_stock,
  CASE WHEN p.stock_quantity = COALESCE(SUM(ws.quantity), 0)
    THEN 'COHERENT' ELSE 'INCOHERENT' END AS statut
FROM public.products p
LEFT JOIN public.warehouse_stock ws ON ws.product_id = p.id AND ws.business_id = p.business_id
WHERE p.business_id = :'biz1'
GROUP BY p.id, p.name, p.stock_quantity
ORDER BY p.id;

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 6 — Prévention des doubles opérations (idempotence)'
\echo '═══════════════════════════════════════════════════════════════════════════════'

-- Sauvegarder l'état avant
SELECT 'Avant double opération' AS etape,
  ws.quantity AS warehouse_qty
FROM public.warehouse_stock ws
WHERE ws.business_id = :'biz1'
  AND ws.warehouse_id = :'wh1'
  AND ws.product_id = :'prod1';

-- Première opération avec une clé spécifique
SELECT * FROM public.fn_stock_operation(
  'aaaaaaaa-1111-1111-1111-111111111111'::UUID,
  'adjustment_in',
  :'biz1', :'wh1', :'prod1', NULL,
  5, 100.0000, 'HTG',
  'test_idempotence', NULL, 'Première opération',
  :'user1'
);

-- Deuxième opération avec la MÊME clé (devrait être rejetée comme doublon)
SELECT * FROM public.fn_stock_operation(
  'aaaaaaaa-1111-1111-1111-111111111111'::UUID,
  'adjustment_in',
  :'biz1', :'wh1', :'prod1', NULL,
  100, 100.0000, 'HTG',  -- quantité différente, doit être ignorée
  'test_idempotence', NULL, 'Doublon rejeté',
  :'user1'
);

-- Vérification : la quantité n'a augmenté que de 5 (pas de 105)
SELECT 'Après double tentative (+5 seulement)' AS etape,
  ws.quantity AS warehouse_qty
FROM public.warehouse_stock ws
WHERE ws.business_id = :'biz1'
  AND ws.warehouse_id = :'wh1'
  AND ws.product_id = :'prod1';

-- Vérifier qu'il n'y a qu'une seule opération avec cette clé
SELECT COUNT(*) AS nb_operations_avec_cle
FROM public.stock_operations
WHERE operation_key = 'aaaaaaaa-1111-1111-1111-111111111111'::UUID;

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 7 — Échec transactionnel : stock insuffisant (pas d\'écriture partielle)'
\echo '═══════════════════════════════════════════════════════════════════════════════'

-- État avant (wh2 a 0 unités de prod1)
SELECT 'Avant tentative insuffisante' AS etape,
  ws.quantity AS warehouse_qty
FROM public.warehouse_stock ws
WHERE ws.business_id = :'biz1'
  AND ws.warehouse_id = :'wh2'
  AND ws.product_id = :'prod1';

-- Tentative de sortir 1000 unités (impossible, seulement 0 en stock)
SELECT * FROM public.fn_stock_operation(
  gen_random_uuid(),
  'sale_out',
  :'biz1', :'wh2', :'prod1', NULL,
  -1000, 100.0000, 'HTG',
  'sale_item', NULL, 'Tentative stock insuffisant',
  :'user1'
);

-- Vérification : la quantité n'a pas changé (toujours 0)
SELECT 'Après tentative échouée (toujours 0)' AS etape,
  ws.quantity AS warehouse_qty
FROM public.warehouse_stock ws
WHERE ws.business_id = :'biz1'
  AND ws.warehouse_id = :'wh2'
  AND ws.product_id = :'prod1';

-- Vérifier qu'aucun mouvement n'a été enregistré pour cette tentative
SELECT COUNT(*) AS nb_mouvements_echec
FROM public.inventory_movements im
WHERE im.reference_type = 'sale_item'
  AND im.notes = 'Tentative stock insuffisant';

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 8 — Isolation entre deux entreprises'
\echo '═══════════════════════════════════════════════════════════════════════════════'

-- État des deux entreprises avant
SELECT 'Entreprise A avant' AS etape,
  ws.quantity AS warehouse_qty
FROM public.warehouse_stock ws
WHERE ws.business_id = :'biz1'
  AND ws.warehouse_id = :'wh1'
  AND ws.product_id = :'prod1';

SELECT 'Entreprise B avant' AS etape,
  ws.quantity AS warehouse_qty
FROM public.warehouse_stock ws
WHERE ws.business_id = :'biz2'
  AND ws.warehouse_id = :'wh3'
  AND ws.product_id = :'prod3';

-- Opération sur l'entreprise A
SELECT * FROM public.fn_stock_operation(
  gen_random_uuid(),
  'sale_out',
  :'biz1', :'wh1', :'prod1', NULL,
  -5, 100.0000, 'HTG',
  'sale_item', NULL, 'Vente entreprise A',
  :'user1'
);

-- Vérification : entreprise B n'est pas affectée
SELECT 'Entreprise A après (-5)' AS etape,
  ws.quantity AS warehouse_qty
FROM public.warehouse_stock ws
WHERE ws.business_id = :'biz1'
  AND ws.warehouse_id = :'wh1'
  AND ws.product_id = :'prod1';

SELECT 'Entreprise B après (inchangée)' AS etape,
  ws.quantity AS warehouse_qty
FROM public.warehouse_stock ws
WHERE ws.business_id = :'biz2'
  AND ws.warehouse_id = :'wh3'
  AND ws.product_id = :'prod3';

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 9 — Reprise après échec réseau (même clé, même résultat)'
\echo '═══════════════════════════════════════════════════════════════════════════════'

-- Première opération réussie
SELECT * FROM public.fn_stock_operation(
  'bbbbbbbb-2222-2222-2222-222222222222'::UUID,
  'adjustment_in',
  :'biz1', :'wh1', :'prod1', NULL,
  7, 100.0000, 'HTG',
  'adjustment', NULL, 'Reprise réseau',
  :'user1'
);

-- Deuxième tentative avec la même clé (simule reprise après échec)
SELECT * FROM public.fn_stock_operation(
  'bbbbbbbb-2222-2222-2222-222222222222'::UUID,
  'adjustment_in',
  :'biz1', :'wh1', :'prod1', NULL,
  999, 100.0000, 'HTG',  -- quantité différente, doit être ignorée
  'adjustment', NULL, 'Reprise doublon',
  :'user1'
);

-- Vérification : seulement +7, pas +1006
SELECT 'Après reprise (toujours +7 seulement)' AS etape,
  ws.quantity AS warehouse_qty
FROM public.warehouse_stock ws
WHERE ws.business_id = :'biz1'
  AND ws.warehouse_id = :'wh1'
  AND ws.product_id = :'prod1';

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TEST 10 — Inventaire complet : tous les mouvements sont tracés'
\echo '═══════════════════════════════════════════════════════════════════════════════'

SELECT im.movement_type,
  COUNT(*) AS nb_mouvements,
  SUM(im.quantity) AS quantite_totale
FROM public.inventory_movements im
WHERE im.business_id = :'biz1'
  AND im.product_id = :'prod1'
GROUP BY im.movement_type
ORDER BY im.movement_type;

\echo ''
\echo '═══════════════════════════════════════════════════════════════════════════════'
\echo 'TOUS LES TESTS TERMINÉS'
\echo '═══════════════════════════════════════════════════════════════════════════════'