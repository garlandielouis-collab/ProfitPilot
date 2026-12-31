-- Concurrency setup: transfer same key, two parallel sessions
UPDATE public.products SET stock_quantity = 100 WHERE id = '51111111-1111-1111-1111-111111111111';
UPDATE public.warehouse_stock SET quantity = 100
 WHERE warehouse_id = '31111111-1111-1111-1111-111111111111' AND product_id = '51111111-1111-1111-1111-111111111111';
UPDATE public.warehouse_stock SET quantity = 0
 WHERE warehouse_id = '32222222-2222-2222-2222-222222222222' AND product_id = '51111111-1111-1111-1111-111111111111';
DELETE FROM public.inventory_movements WHERE reference_id = 'd2000000-0000-0000-0000-000000000010'::UUID;
DELETE FROM public.stock_operations WHERE operation_key = 'd2000000-0000-0000-0000-000000000010'::UUID;
SELECT 'TRANSFER CONCURRENCY READY' AS etape;
