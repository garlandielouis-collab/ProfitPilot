-- Test d'idempotence avec fn_stock_operation_test
\set ON_ERROR_STOP off

-- Réinitialiser
UPDATE public.warehouse_stock SET quantity = 100 WHERE product_id = '51111111-1111-1111-1111-111111111111';
UPDATE public.products SET stock_quantity = 100 WHERE id = '51111111-1111-1111-1111-111111111111';
DELETE FROM public.stock_operations WHERE product_id = '51111111-1111-1111-1111-111111111111';
DELETE FROM public.inventory_movements WHERE product_id = '51111111-1111-1111-1111-111111111111';

SELECT '=== Premier appel ===' AS etape;
SELECT * FROM public.fn_stock_operation_test(
  '11111111-1111-1111-1111-111111111111'::UUID,
  'adjustment_in',
  '11111111-1111-1111-1111-111111111111'::UUID,
  '31111111-1111-1111-1111-111111111111'::UUID,
  '51111111-1111-1111-1111-111111111111'::UUID,
  NULL,
  5, 100.0000, 'HTG',
  'test', NULL, 'Premier',
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::UUID
);

SELECT '=== Deuxième appel même clé ===' AS etape;
SELECT * FROM public.fn_stock_operation_test(
  '11111111-1111-1111-1111-111111111111'::UUID,
  'adjustment_in',
  '11111111-1111-1111-1111-111111111111'::UUID,
  '31111111-1111-1111-1111-111111111111'::UUID,
  '51111111-1111-1111-1111-111111111111'::UUID,
  NULL,
  100, 100.0000, 'HTG',
  'test', NULL, 'Deuxieme',
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::UUID
);

SELECT '=== Verification ===' AS etape;
SELECT quantity FROM public.warehouse_stock WHERE product_id = '51111111-1111-1111-1111-111111111111';
SELECT COUNT(*) AS nb_ops FROM public.stock_operations WHERE operation_key = '11111111-1111-1111-1111-111111111111'::UUID;