\set ON_ERROR_STOP off
SELECT ok, error_code, previous_qty, target_qty, delta, movement_created
  FROM public.fn_set_product_stock_absolute(
    '11111111-1111-1111-1111-111111111111'::UUID,
    '51111111-1111-1111-1111-111111111111'::UUID,
    27,
    '31111111-1111-1111-1111-111111111111'::UUID,
    'Concurrence absolue', NULL, NULL
  );
