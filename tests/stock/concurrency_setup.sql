-- Concurrency test: two simultaneous confirm_store_order calls on the SAME order
\set biz1 '11111111-1111-1111-1111-111111111111'
\set wh1  '31111111-1111-1111-1111-111111111111'
\set prod1 '51111111-1111-1111-1111-111111111111'

-- Reset stock
UPDATE public.products SET stock_quantity = 100 WHERE id = :'prod1';
UPDATE public.warehouse_stock SET quantity = 100 WHERE product_id = :'prod1' AND warehouse_id = :'wh1';

-- Clean any prior concurrency order (order_items first, then orders)
DELETE FROM public.order_items WHERE order_id = 'b0000000-0000-0000-0000-000000000099';
DELETE FROM public.orders WHERE id = 'b0000000-0000-0000-0000-000000000099';

-- Create a fresh pending order for 7 units
INSERT INTO public.orders (id, business_id, order_number, customer_name, customer_email, status, payment_status, total, currency)
VALUES ('b0000000-0000-0000-0000-000000000099', :'biz1', 'ORD-CONC-001', 'Concurrent', 'conc@test.local', 'pending', 'paid', 1050, 'HTG');

INSERT INTO public.order_items (order_id, business_id, product_id, product_name, quantity, unit_price, total_price)
VALUES ('b0000000-0000-0000-0000-000000000099', :'biz1', :'prod1', 'Produit Test 1', 7, 150, 1050);

SELECT 'READY FOR CONCURRENCY TEST' AS etape;
