-- Concurrency setup: two parallel absolute-set calls, same target 27 from 20
UPDATE public.products SET stock_quantity = 20
 WHERE id = '51111111-1111-1111-1111-111111111111';
UPDATE public.warehouse_stock SET quantity = 20
 WHERE warehouse_id = '31111111-1111-1111-1111-111111111111' AND product_id = '51111111-1111-1111-1111-111111111111';
DELETE FROM public.inventory_movements WHERE reference_type = 'product_absolute_set';
DELETE FROM public.stock_operations WHERE reference_type = 'product_absolute_set';
SELECT 'PRODUCT ABS CONCURRENCY READY' AS etape;
