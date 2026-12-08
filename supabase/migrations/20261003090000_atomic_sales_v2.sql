-- Atomic creation of a sale using the prices and line data supplied by the
-- existing forms. Stock movements remain owned by the deployed sale-item and
-- inventory-movement triggers; this function updates only products.stock_quantity.

CREATE OR REPLACE FUNCTION public.pp_create_sale_v2(
  p_business_id uuid,
  p_payload jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_role text;
  v_business public.businesses%ROWTYPE;
  v_customer_id uuid;
  v_customer_first text;
  v_customer_last text;
  v_existing_sale public.sales%ROWTYPE;
  v_sale_id uuid;
  v_invoice text;
  v_client_ref text := nullif(p_payload->>'client_ref', '');
  v_currency text := coalesce(p_payload->>'currency', 'HTG');
  v_status text := coalesce(p_payload->>'payment_status', 'paid');
  v_method text := coalesce(p_payload->>'payment_method', 'Cash');
  v_warehouse_id uuid := nullif(p_payload->>'warehouse_id', '')::uuid;
  v_subtotal numeric := 0;
  v_discount numeric := 0;
  v_tax numeric := 0;
  v_total numeric := 0;
  v_paid numeric := 0;
  v_payment_total numeric := 0;
  v_expected_lines integer;
  v_actual_lines integer;
  v_item record;
  v_product public.products%ROWTYPE;
  v_available numeric;
  v_has_stock_rows boolean;
  v_stock_updates jsonb;
  v_payment_repaired boolean := false;
  v_year text := extract(year FROM current_date)::text;
  v_rank bigint;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED' USING ERRCODE = '42501';
  END IF;

  SELECT bm.role::text INTO v_role
  FROM public.business_members bm
  JOIN public.businesses b ON b.id = bm.business_id
  WHERE bm.business_id = p_business_id
    AND bm.user_id = v_user_id
    AND bm.is_active IS TRUE
    AND bm.deleted_at IS NULL
    AND b.is_active IS TRUE
    AND b.deleted_at IS NULL
    AND b.archived_at IS NULL;

  IF v_role IS NULL THEN
    RAISE EXCEPTION 'BUSINESS_ACCESS_DENIED' USING ERRCODE = '42501';
  END IF;
  IF v_role NOT IN ('owner', 'admin', 'manager', 'cashier', 'employee') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED' USING ERRCODE = '42501';
  END IF;

  -- Serializes invoice numbering and idempotency checks for this business.
  SELECT * INTO v_business
  FROM public.businesses
  WHERE id = p_business_id
    AND is_active IS TRUE
    AND deleted_at IS NULL
    AND archived_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'BUSINESS_NOT_FOUND';
  END IF;

  IF jsonb_typeof(p_payload->'items') IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_payload->'items') = 0 THEN
    RAISE EXCEPTION 'SALE_ITEMS_REQUIRED';
  END IF;
  IF v_currency NOT IN ('HTG', 'USD') THEN
    RAISE EXCEPTION 'INVALID_CURRENCY';
  END IF;
  IF v_status NOT IN ('pending', 'paid', 'partial', 'credit') THEN
    RAISE EXCEPTION 'INVALID_PAYMENT_STATUS';
  END IF;
  IF v_method NOT IN ('Cash', 'MonCash', 'Natcash', 'Card', 'Bank', 'Cheque', 'Transfer') THEN
    RAISE EXCEPTION 'INVALID_PAYMENT_METHOD';
  END IF;
  IF coalesce((p_payload->>'discount_percent')::numeric, 0) < 0
     OR coalesce((p_payload->>'discount_percent')::numeric, 0) > 100
     OR coalesce((p_payload->>'tax_amount')::numeric, 0) < 0 THEN
    RAISE EXCEPTION 'INVALID_SALE_DISCOUNT_OR_TAX';
  END IF;
  IF v_currency = 'USD'
     AND (v_business.exchange_rate IS NULL OR v_business.exchange_rate <= 1) THEN
    RAISE EXCEPTION 'EXCHANGE_RATE_REQUIRED';
  END IF;

  IF v_warehouse_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.warehouses
    WHERE id = v_warehouse_id
      AND business_id = p_business_id
      AND is_active IS TRUE
      AND deleted_at IS NULL
  ) THEN
    RAISE EXCEPTION 'WAREHOUSE_NOT_FOUND';
  END IF;

  IF v_client_ref IS NOT NULL THEN
    SELECT * INTO v_existing_sale
    FROM public.sales
    WHERE business_id = p_business_id
      AND metadata->>'client_ref' = v_client_ref
    FOR UPDATE;

    IF FOUND THEN
      SELECT count(*) INTO v_actual_lines
      FROM public.sale_items
      WHERE business_id = p_business_id
        AND sale_id = v_existing_sale.id;
      v_expected_lines := jsonb_array_length(p_payload->'items');
      IF v_actual_lines <> v_expected_lines THEN
        RAISE EXCEPTION 'IDEMPOTENT_SALE_INCOMPLETE';
      END IF;

      SELECT coalesce(sum(amount), 0) INTO v_payment_total
      FROM public.sale_payments
      WHERE business_id = p_business_id
        AND sale_id = v_existing_sale.id;

      IF v_payment_total > coalesce(v_existing_sale.paid_amount, 0) THEN
        RAISE EXCEPTION 'IDEMPOTENT_SALE_INCOMPLETE';
      END IF;

      IF coalesce(v_existing_sale.paid_amount, 0) > v_payment_total THEN
        INSERT INTO public.sale_payments (
          sale_id, business_id, amount, currency, payment_method,
          payment_date, notes, received_by
        )
        VALUES (
          v_existing_sale.id,
          p_business_id,
          v_existing_sale.paid_amount - v_payment_total,
          v_existing_sale.currency,
          v_existing_sale.payment_method,
          v_existing_sale.sale_date,
          'Paiement initial — reprise idempotente',
          v_user_id
        );
        v_payment_repaired := true;
      END IF;

      RETURN jsonb_build_object(
        'sale_id', v_existing_sale.id,
        'invoice_number', v_existing_sale.invoice_number,
        'subtotal', v_existing_sale.subtotal_amount,
        'discount_amount', v_existing_sale.discount_amount,
        'total_amount', v_existing_sale.total_amount,
        'sale_date', coalesce(v_existing_sale.sale_date, current_date),
        'currency', coalesce(v_existing_sale.currency, 'HTG'),
        'exchange_rate', coalesce(v_existing_sale.exchange_rate, 1),
        'payment_status', coalesce(v_existing_sale.payment_status, 'pending'),
        'payment_method', coalesce(v_existing_sale.payment_method, 'Cash'),
        'already_exists', true,
        'payment_repaired', v_payment_repaired,
        'stock_updates', '[]'::jsonb
      );
    END IF;
  END IF;

  v_customer_id := nullif(p_payload->>'customer_id', '')::uuid;
  IF v_customer_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.customers
    WHERE id = v_customer_id AND business_id = p_business_id
  ) THEN
    RAISE EXCEPTION 'CUSTOMER_NOT_FOUND';
  END IF;

  IF v_status = 'credit' AND v_customer_id IS NULL THEN
    IF nullif(btrim(p_payload->>'customer_name'), '') IS NULL THEN
      RAISE EXCEPTION 'CUSTOMER_REQUIRED';
    END IF;

    v_customer_first := split_part(btrim(p_payload->>'customer_name'), ' ', 1);
    v_customer_last := nullif(
      btrim(substr(
        btrim(p_payload->>'customer_name'),
        length(v_customer_first) + 1
      )),
      ''
    );

    SELECT id INTO v_customer_id
    FROM public.customers
    WHERE business_id = p_business_id
      AND lower(first_name) = lower(v_customer_first)
      AND (
        v_customer_last IS NULL
        OR lower(last_name) = lower(v_customer_last)
      )
    ORDER BY created_at, id
    LIMIT 1
    FOR UPDATE;

    IF v_customer_id IS NULL THEN
      INSERT INTO public.customers (business_id, first_name, last_name, email)
      VALUES (
        p_business_id,
        v_customer_first,
        coalesce(v_customer_last, ''),
        'no-email-' || replace(p_business_id::text, '-', '') || '-' ||
          md5(lower(btrim(p_payload->>'customer_name')) || gen_random_uuid()::text) ||
          '@profitpilot.local'
      )
      RETURNING id INTO v_customer_id;
    END IF;
  END IF;

  IF v_status = 'credit' AND v_customer_id IS NULL THEN
    RAISE EXCEPTION 'CUSTOMER_REQUIRED';
  END IF;

  -- Lock products and warehouse rows in a stable order so concurrent sales
  -- cannot pass the same stock check and oversell.
  PERFORM p.id
  FROM public.products p
  JOIN (
    SELECT DISTINCT (element->>'product_id')::uuid AS product_id
    FROM jsonb_array_elements(p_payload->'items') element
  ) requested ON requested.product_id = p.id
  WHERE p.business_id = p_business_id
  ORDER BY p.id
  FOR UPDATE OF p;

  PERFORM ws.id
  FROM public.warehouse_stock ws
  JOIN (
    SELECT DISTINCT (element->>'product_id')::uuid AS product_id
    FROM jsonb_array_elements(p_payload->'items') element
  ) requested ON requested.product_id = ws.product_id
  WHERE ws.business_id = p_business_id
  ORDER BY ws.id
  FOR UPDATE OF ws;

  FOR v_item IN
    SELECT
      (element->>'product_id')::uuid AS product_id,
      nullif(element->>'variant_id', '')::uuid AS variant_id,
      sum((element->>'quantity')::numeric) AS quantity
    FROM jsonb_array_elements(p_payload->'items') element
    GROUP BY (element->>'product_id')::uuid, nullif(element->>'variant_id', '')::uuid
    ORDER BY (element->>'product_id')::uuid, nullif(element->>'variant_id', '')::uuid
  LOOP
    IF v_item.quantity IS NULL OR v_item.quantity <= 0 THEN
      RAISE EXCEPTION 'INVALID_QUANTITY';
    END IF;

    SELECT * INTO v_product
    FROM public.products
    WHERE id = v_item.product_id
      AND business_id = p_business_id
      AND deleted_at IS NULL;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'PRODUCT_NOT_FOUND';
    END IF;

    IF v_item.variant_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.product_variants
      WHERE id = v_item.variant_id
        AND product_id = v_item.product_id
        AND business_id = p_business_id
        AND is_active IS TRUE
        AND deleted_at IS NULL
    ) THEN
      RAISE EXCEPTION 'PRODUCT_VARIANT_NOT_FOUND';
    END IF;

    SELECT EXISTS (
      SELECT 1 FROM public.warehouse_stock
      WHERE business_id = p_business_id
        AND product_id = v_item.product_id
        AND variant_id IS NOT DISTINCT FROM v_item.variant_id
    ) INTO v_has_stock_rows;

    IF v_item.variant_id IS NOT NULL OR v_has_stock_rows THEN
      SELECT coalesce(sum(ws.quantity - coalesce(ws.reserved_qty, 0)), 0)
      INTO v_available
      FROM public.warehouse_stock ws
      WHERE ws.business_id = p_business_id
        AND ws.product_id = v_item.product_id
        AND ws.variant_id IS NOT DISTINCT FROM v_item.variant_id
        AND (v_warehouse_id IS NULL OR ws.warehouse_id = v_warehouse_id);
    ELSE
      v_available := coalesce(v_product.stock_quantity, 0);
    END IF;

    IF v_available < v_item.quantity
       OR coalesce(v_product.stock_quantity, 0) < v_item.quantity THEN
      RAISE EXCEPTION 'INSUFFICIENT_STOCK';
    END IF;
  END LOOP;

  FOR v_item IN
    SELECT element
    FROM jsonb_array_elements(p_payload->'items') element
  LOOP
    IF coalesce((v_item.element->>'quantity')::numeric, 0) <= 0
       OR coalesce((v_item.element->>'unit_price')::numeric, -1) < 0
       OR coalesce((v_item.element->>'discount_percent')::numeric, 0) < 0
       OR coalesce((v_item.element->>'discount_percent')::numeric, 0) > 100
       OR coalesce((v_item.element->>'tax_rate')::numeric, 0) < 0
       OR coalesce((v_item.element->>'tax_rate')::numeric, 0) > 100 THEN
      RAISE EXCEPTION 'INVALID_SALE_LINE';
    END IF;

    v_subtotal := v_subtotal
      + (v_item.element->>'unit_price')::numeric
      * (v_item.element->>'quantity')::numeric;
  END LOOP;

  v_subtotal := round(v_subtotal, 2);
  v_discount := round(
    v_subtotal * coalesce((p_payload->>'discount_percent')::numeric, 0) / 100,
    2
  );
  v_tax := round(coalesce((p_payload->>'tax_amount')::numeric, 0), 2);
  v_total := round(v_subtotal - v_discount + v_tax, 2);
  IF v_total <= 0 THEN
    RAISE EXCEPTION 'INVALID_SALE_TOTAL';
  END IF;

  v_paid := CASE WHEN v_status = 'paid' THEN v_total ELSE 0 END;
  v_rank := (
    SELECT greatest(
      count(*),
      coalesce(max(nullif(regexp_replace(invoice_number, '^INV-' || v_year || '-', ''), '')::bigint), 0)
    ) + 1
    FROM public.sales
    WHERE business_id = p_business_id
      AND invoice_number ~ ('^INV-' || v_year || '-[0-9]+$')
  );
  v_invoice := 'INV-' || v_year || '-' || lpad(v_rank::text, 5, '0');

  INSERT INTO public.sales (
    business_id, warehouse_id, customer_id, customer_name, invoice_number,
    sale_date, currency, exchange_rate, subtotal_amount, discount_amount,
    discount_percent, tax_amount, total_amount, paid_amount, balance_due,
    payment_method, payment_status, notes, metadata, created_by
  )
  VALUES (
    p_business_id,
    v_warehouse_id,
    v_customer_id,
    nullif(p_payload->>'customer_name', ''),
    v_invoice,
    coalesce(nullif(p_payload->>'sale_date', '')::date, current_date),
    v_currency,
    CASE WHEN v_currency = 'USD' THEN v_business.exchange_rate ELSE 1 END,
    v_subtotal,
    v_discount,
    coalesce((p_payload->>'discount_percent')::numeric, 0),
    v_tax,
    v_total,
    v_paid,
    v_total - v_paid,
    v_method,
    v_status,
    nullif(p_payload->>'notes', ''),
    CASE WHEN v_client_ref IS NULL THEN NULL
      ELSE jsonb_build_object('client_ref', v_client_ref) END,
    v_user_id
  )
  RETURNING id INTO v_sale_id;

  FOR v_item IN
    SELECT element
    FROM jsonb_array_elements(p_payload->'items') element
  LOOP
    INSERT INTO public.sale_items (
      sale_id, business_id, product_id, variant_id, product_name, sku,
      quantity, unit_price, cost_price, discount_percent, discount_amount,
      tax_rate, tax_amount, line_total, currency
    )
    VALUES (
      v_sale_id,
      p_business_id,
      (v_item.element->>'product_id')::uuid,
      nullif(v_item.element->>'variant_id', '')::uuid,
      v_item.element->>'product_name',
      nullif(v_item.element->>'sku', ''),
      (v_item.element->>'quantity')::integer,
      (v_item.element->>'unit_price')::numeric,
      coalesce((v_item.element->>'cost_price')::numeric, 0),
      coalesce((v_item.element->>'discount_percent')::numeric, 0),
      round(
        (v_item.element->>'unit_price')::numeric
        * (v_item.element->>'quantity')::numeric
        * coalesce((v_item.element->>'discount_percent')::numeric, 0) / 100,
        2
      ),
      coalesce((v_item.element->>'tax_rate')::numeric, 0),
      round(
        (v_item.element->>'unit_price')::numeric
        * (v_item.element->>'quantity')::numeric
        * coalesce((v_item.element->>'tax_rate')::numeric, 0) / 100,
        2
      ),
      round(
        (v_item.element->>'unit_price')::numeric
        * (v_item.element->>'quantity')::numeric
        * (1 - coalesce((p_payload->>'discount_percent')::numeric, 0) / 100),
        2
      ),
      v_currency
    );

    UPDATE public.products
    SET stock_quantity = stock_quantity - (v_item.element->>'quantity')::numeric
    WHERE id = (v_item.element->>'product_id')::uuid
      AND business_id = p_business_id
      AND stock_quantity >= (v_item.element->>'quantity')::numeric;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'INSUFFICIENT_STOCK';
    END IF;
  END LOOP;

  IF v_paid > 0 THEN
    INSERT INTO public.sale_payments (
      sale_id, business_id, amount, currency, payment_method,
      payment_date, notes, received_by
    )
    VALUES (
      v_sale_id,
      p_business_id,
      v_paid,
      v_currency,
      v_method,
      coalesce(nullif(p_payload->>'sale_date', '')::date, current_date),
      'Paiement initial',
      v_user_id
    );
  END IF;

  IF v_status = 'credit' AND v_customer_id IS NOT NULL
     AND EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema = 'public'
         AND table_name = 'customers'
         AND column_name = 'total_credit'
     ) THEN
    UPDATE public.customers
    SET total_credit = coalesce(total_credit, 0) + v_total
    WHERE id = v_customer_id
      AND business_id = p_business_id;
  END IF;

  SELECT coalesce(
    jsonb_agg(jsonb_build_object(
      'product_id', p.id,
      'product_name', p.name,
      'stock_quantity', p.stock_quantity,
      'reorder_point', p.reorder_point
    ) ORDER BY p.id),
    '[]'::jsonb
  )
  INTO v_stock_updates
  FROM public.products p
  WHERE p.business_id = p_business_id
    AND p.id IN (
      SELECT DISTINCT (element->>'product_id')::uuid
      FROM jsonb_array_elements(p_payload->'items') element
    );

  RETURN jsonb_build_object(
    'sale_id', v_sale_id,
    'invoice_number', v_invoice,
    'subtotal', v_subtotal,
    'discount_amount', v_discount,
    'total_amount', v_total,
    'sale_date', coalesce(nullif(p_payload->>'sale_date', '')::date, current_date),
    'currency', v_currency,
    'exchange_rate', CASE WHEN v_currency = 'USD' THEN v_business.exchange_rate ELSE 1 END,
    'payment_status', v_status,
    'payment_method', v_method,
    'already_exists', false,
    'payment_repaired', false,
    'stock_updates', v_stock_updates
  );
END;
$$;

REVOKE ALL ON FUNCTION public.pp_create_sale_v2(uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.pp_create_sale_v2(uuid, jsonb) TO authenticated;

COMMENT ON FUNCTION public.pp_create_sale_v2(uuid, jsonb) IS
  'Creates a sale atomically with submitted prices; relies on existing stock triggers and is called by createSaleAction.';
