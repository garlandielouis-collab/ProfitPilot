-- Test d'idempotence isolé
\set ON_ERROR_STOP off
\set biz1 '11111111-1111-1111-1111-111111111111'
\set wh1 '31111111-1111-1111-1111-111111111111'
\set prod1 '51111111-1111-1111-1111-111111111111'
\set user1 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'

-- Réinitialiser les données pour ce produit
UPDATE public.warehouse_stock SET quantity = 100 WHERE product_id = :'prod1';
UPDATE public.products SET stock_quantity = 100 WHERE id = :'prod1';
DELETE FROM public.stock_operations WHERE product_id = :'prod1';
DELETE FROM public.inventory_movements WHERE product_id = :'prod1';

\echo '=== Premier appel avec clé clé-idem-001 ==='
SELECT * FROM public.fn_stock_operation(
  '11111111-1111-1111-1111-111111111111'::UUID,
  'adjustment_in',
  :'biz1', :'wh1', :'prod1', NULL,
  5, 100.0000, 'HTG',
  'test', NULL, 'Premier appel',
  :'user1'
);

\echo '=== Vérification stock_operations après premier appel ==='
SELECT operation_key, quantity, operation_type FROM public.stock_operations WHERE product_id = :'prod1';

\echo '=== Deuxième appel avec la MÊME clé ==='
SELECT * FROM public.fn_stock_operation(
  '11111111-1111-1111-1111-111111111111'::UUID,
  'adjustment_in',
  :'biz1', :'wh1', :'prod1', NULL,
  100, 100.0000, 'HTG',
  'test', NULL, 'Deuxième appel même clé',
  :'user1'
);

\echo '=== Vérification stock_operations après deuxième appel ==='
SELECT operation_key, quantity, operation_type FROM public.stock_operations WHERE product_id = :'prod1';

\echo '=== Vérification warehouse_stock ==='
SELECT quantity FROM public.warehouse_stock WHERE product_id = :'prod1';