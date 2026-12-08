-- Atomic sales and purchase creation.
-- Apply and validate on an isolated staging project before production rollout.

ALTER TABLE public.journal_entries
  ADD COLUMN IF NOT EXISTS event_type text NOT NULL DEFAULT 'created',
  ADD COLUMN IF NOT EXISTS reversal_of uuid REFERENCES public.journal_entries(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS settlement_id uuid;

ALTER TABLE public.journal_entries
  DROP CONSTRAINT IF EXISTS journal_entries_event_type_check;
ALTER TABLE public.journal_entries
  ADD CONSTRAINT journal_entries_event_type_check
  CHECK (event_type IN ('created', 'payment', 'cogs', 'reversal', 'adjustment'));

CREATE UNIQUE INDEX IF NOT EXISTS uq_je_document_event
  ON public.journal_entries (
    business_id, reference_type, reference_id, event_type,
    COALESCE(settlement_id, '00000000-0000-0000-0000-000000000000'::uuid)
  )
  WHERE status <> 'void' AND reference_id IS NOT NULL AND event_type <> 'reversal';

DO $$
DECLARE
  t record;
BEGIN
  FOR t IN
    SELECT * FROM (VALUES
      ('trg_journal_sale', 'sales'),
      ('trg_journal_sale_payment', 'sale_payments'),
      ('trg_journal_purchase', 'purchases')
    ) AS v(trigger_name, table_name)
  LOOP
    IF to_regclass('public.' || quote_ident(t.table_name)) IS NOT NULL THEN
      EXECUTE format('DROP TRIGGER IF EXISTS %I ON public.%I', t.trigger_name, t.table_name);
    END IF;
  END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION public.pp_assert_business_writer(
  p_business_id uuid,
  p_user_id uuid,
  p_operation text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_role text;
  v_allowed boolean;
BEGIN
  IF p_user_id IS NULL OR auth.uid() IS DISTINCT FROM p_user_id THEN
    RAISE EXCEPTION 'AUTH_REQUIRED' USING ERRCODE = '42501';
  END IF;

  SELECT bm.role::text INTO v_role
  FROM public.business_members bm
  JOIN public.businesses b ON b.id = bm.business_id
  WHERE bm.business_id = p_business_id
    AND bm.user_id = p_user_id
    AND bm.is_active IS TRUE
    AND bm.deleted_at IS NULL
    AND b.is_active IS TRUE
    AND b.deleted_at IS NULL
    AND b.archived_at IS NULL;

  IF v_role IS NULL THEN
    RAISE EXCEPTION 'BUSINESS_ACCESS_DENIED' USING ERRCODE = '42501';
  END IF;

  v_allowed := CASE p_operation
    WHEN 'sales:create' THEN v_role IN ('owner', 'admin', 'manager', 'cashier', 'employee')
    WHEN 'purchases:create' THEN v_role IN ('owner', 'admin', 'manager', 'inventory_manager')
    ELSE false
  END;

  IF NOT v_allowed THEN
    RAISE EXCEPTION 'PERMISSION_DENIED' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.pp_post_atomic_journal_entry(
  p_business_id uuid,
  p_user_id uuid,
  p_date date,
  p_reference_type text,
  p_reference_id uuid,
  p_event_type text,
  p_settlement_id uuid,
  p_description text,
  p_currency text,
  p_exchange_rate numeric,
  p_debit_code text,
  p_credit_code text,
  p_amount numeric
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_entry_id uuid;
  v_period_id uuid;
  v_fiscal_year_id uuid;
  v_account_id uuid;
  v_start date := date_trunc('month', p_date)::date;
  v_end date := (date_trunc('month', p_date) + interval '1 month - 1 day')::date;
  v_year_start date := make_date(extract(year FROM p_date)::integer, 1, 1);
  v_year_end date := make_date(extract(year FROM p_date)::integer, 12, 31);
  v_code text;
  v_name text;
  v_class text;
BEGIN
  IF p_amount <= 0 THEN
    RETURN NULL;
  END IF;

  SELECT id INTO v_period_id
  FROM public.accounting_periods
  WHERE business_id = p_business_id
    AND start_date <= p_date AND end_date >= p_date
  FOR UPDATE;

  IF v_period_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.accounting_periods
    WHERE id = v_period_id AND is_closed IS TRUE
  ) THEN
    RAISE EXCEPTION 'ACCOUNTING_PERIOD_CLOSED';
  END IF;

  IF v_period_id IS NULL THEN
    SELECT id INTO v_fiscal_year_id
    FROM public.fiscal_years
    WHERE business_id = p_business_id
      AND start_date <= p_date AND end_date >= p_date
    FOR UPDATE;

    IF v_fiscal_year_id IS NULL THEN
      INSERT INTO public.fiscal_years (business_id, name, start_date, end_date)
      VALUES (p_business_id, 'Ane Fiskal ' || extract(year FROM p_date)::text, v_year_start, v_year_end)
      RETURNING id INTO v_fiscal_year_id;
    END IF;

    INSERT INTO public.accounting_periods (
      business_id, fiscal_year_id, name, start_date, end_date
    )
    VALUES (
      p_business_id, v_fiscal_year_id,
      to_char(p_date, 'TMMonth YYYY'), v_start, v_end
    )
    RETURNING id INTO v_period_id;
  END IF;

  FOREACH v_code IN ARRAY ARRAY[p_debit_code, p_credit_code] LOOP
    v_name := CASE v_code
      WHEN '4110' THEN 'Clients'
      WHEN '4010' THEN 'Fournisseurs'
      WHEN '5110' THEN 'Banque'
      WHEN '5310' THEN 'Caisse'
      WHEN '6030' THEN 'Coût des marchandises vendues'
      WHEN '3700' THEN 'Stock de marchandises'
      WHEN '7010' THEN 'Ventes de marchandises'
      ELSE v_code
    END;
    v_class := CASE left(v_code, 1)
      WHEN '1' THEN 'Equity'
      WHEN '2' THEN 'Asset'
      WHEN '3' THEN 'Asset'
      WHEN '5' THEN 'Asset'
      WHEN '6' THEN 'Expense'
      WHEN '7' THEN 'Revenue'
      ELSE 'Liability'
    END;
    INSERT INTO public.chart_of_accounts (
      business_id, code, name, name_ht, account_class, is_system
    )
    VALUES (p_business_id, v_code, v_name, v_name, v_class, true)
    ON CONFLICT (business_id, code) DO NOTHING;
  END LOOP;

  INSERT INTO public.journal_entries (
    business_id, period_id, entry_date, reference, reference_type,
    reference_id, event_type, settlement_id, description, status,
    currency, exchange_rate, total_debit, total_credit, is_auto, created_by
  )
  VALUES (
    p_business_id, v_period_id, p_date, p_reference_type || ':' || p_reference_id::text,
    p_reference_type, p_reference_id, p_event_type, p_settlement_id,
    p_description, 'posted', p_currency, p_exchange_rate,
    p_amount, p_amount, true, p_user_id
  )
  RETURNING id INTO v_entry_id;

  FOREACH v_code IN ARRAY ARRAY[p_debit_code, p_credit_code] LOOP
    SELECT id INTO v_account_id
    FROM public.chart_of_accounts
    WHERE business_id = p_business_id AND code = v_code;

    INSERT INTO public.journal_entry_lines (
      journal_entry_id, business_id, account_id, description,
      debit_amount, credit_amount, currency, exchange_rate,
      base_debit, base_credit
    )
    VALUES (
      v_entry_id, p_business_id, v_account_id, p_description,
      CASE WHEN v_code = p_debit_code THEN p_amount ELSE 0 END,
      CASE WHEN v_code = p_credit_code THEN p_amount ELSE 0 END,
      p_currency, p_exchange_rate,
      round(CASE WHEN v_code = p_debit_code THEN p_amount * p_exchange_rate ELSE 0 END, 2),
      round(CASE WHEN v_code = p_credit_code THEN p_amount * p_exchange_rate ELSE 0 END, 2)
    );
  END LOOP;

  RETURN v_entry_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.pp_create_sale_atomic(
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
  v_business public.businesses%ROWTYPE;
  v_item record;
  v_product public.products%ROWTYPE;
  v_variant public.product_variants%ROWTYPE;
  v_customer_id uuid;
  v_sale_id uuid;
  v_invoice text;
  v_client_ref text := nullif(p_payload->>'client_ref', '');
  v_currency text := coalesce(p_payload->>'currency', 'HTG');
  v_status text := coalesce(p_payload->>'payment_status', 'paid');
  v_method text := coalesce(p_payload->>'payment_method', 'Cash');
  v_exchange numeric;
  v_subtotal numeric := 0;
  v_discount numeric := 0;
  v_tax numeric := 0;
  v_total numeric := 0;
  v_paid numeric := 0;
  v_line_gross numeric;
  v_line_discount numeric;
  v_line_tax numeric;
  v_unit_price numeric;
  v_cost numeric;
  v_cost_total numeric := 0;
  v_revenue_debit text;
  v_default_warehouse uuid;
  v_warehouse uuid;
  v_stock_total numeric;
  v_remaining numeric;
  v_take numeric;
  v_stock record;
  v_lines jsonb := '[]'::jsonb;
  v_year text := extract(year FROM current_date)::text;
  v_rank bigint;
BEGIN
  PERFORM public.pp_assert_business_writer(p_business_id, v_user_id, 'sales:create');
  PERFORM 1 FROM public.businesses WHERE id = p_business_id FOR UPDATE;
  SELECT * INTO v_business FROM public.businesses
  WHERE id = p_business_id AND is_active IS TRUE
    AND deleted_at IS NULL AND archived_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'BUSINESS_NOT_FOUND'; END IF;

  IF jsonb_typeof(p_payload->'items') IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_payload->'items') = 0 THEN
    RAISE EXCEPTION 'SALE_ITEMS_REQUIRED';
  END IF;
  IF v_currency NOT IN ('HTG', 'USD') THEN RAISE EXCEPTION 'INVALID_CURRENCY'; END IF;
  IF v_status NOT IN ('paid', 'partial', 'credit', 'pending') THEN RAISE EXCEPTION 'INVALID_PAYMENT_STATUS'; END IF;
  IF v_method NOT IN ('Cash', 'MonCash', 'Natcash', 'Card', 'Bank', 'Cheque', 'Transfer') THEN
    RAISE EXCEPTION 'INVALID_PAYMENT_METHOD';
  END IF;
  IF coalesce((p_payload->>'discount_percent')::numeric, 0) < 0
     OR coalesce((p_payload->>'discount_percent')::numeric, 0) > 100 THEN
    RAISE EXCEPTION 'INVALID_DISCOUNT';
  END IF;
  v_exchange := CASE WHEN v_currency = 'USD' THEN v_business.exchange_rate ELSE 1 END;
  IF v_currency = 'USD' AND (v_exchange IS NULL OR v_exchange <= 1) THEN
    RAISE EXCEPTION 'EXCHANGE_RATE_REQUIRED';
  END IF;

  IF v_client_ref IS NOT NULL THEN
    SELECT id INTO v_sale_id FROM public.sales
    WHERE business_id = p_business_id AND metadata->>'client_ref' = v_client_ref
    LIMIT 1;
    IF v_sale_id IS NOT NULL THEN
      RETURN (SELECT jsonb_build_object(
        'sale_id', id, 'invoice_number', invoice_number,
        'subtotal', subtotal_amount, 'discount_amount', discount_amount,
        'total_amount', total_amount, 'paid_amount', paid_amount
      ) FROM public.sales WHERE id = v_sale_id);
    END IF;
  END IF;

  v_customer_id := nullif(p_payload->>'customer_id', '')::uuid;
  IF v_customer_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.customers
    WHERE id = v_customer_id AND business_id = p_business_id
  ) THEN
    RAISE EXCEPTION 'CUSTOMER_NOT_FOUND';
  END IF;
  IF v_status IN ('credit', 'partial', 'pending') AND v_customer_id IS NULL
     AND nullif(btrim(p_payload->>'customer_name'), '') IS NOT NULL THEN
    INSERT INTO public.customers (
      business_id, first_name, last_name, email
    )
    SELECT p_business_id, split_part(btrim(p_payload->>'customer_name'), ' ', 1),
      nullif(btrim(substr(btrim(p_payload->>'customer_name'),
        length(split_part(btrim(p_payload->>'customer_name'), ' ', 1)) + 1)), ''),
      'no-email-' || replace(p_business_id::text, '-', '') || '-' ||
        md5(lower(btrim(p_payload->>'customer_name')) || gen_random_uuid()::text) ||
        '@profitpilot.local'
    RETURNING id INTO v_customer_id;
  END IF;
  IF v_status IN ('credit', 'partial') AND v_customer_id IS NULL THEN
    RAISE EXCEPTION 'CUSTOMER_REQUIRED';
  END IF;

  SELECT id INTO v_default_warehouse
  FROM public.warehouses
  WHERE business_id = p_business_id AND is_active IS TRUE AND deleted_at IS NULL
  ORDER BY is_default DESC, created_at, id
  LIMIT 1;
  IF p_payload->>'warehouse_id' IS NOT NULL THEN
    SELECT id INTO v_warehouse FROM public.warehouses
    WHERE id = (p_payload->>'warehouse_id')::uuid
      AND business_id = p_business_id AND is_active IS TRUE AND deleted_at IS NULL;
    IF v_warehouse IS NULL THEN RAISE EXCEPTION 'WAREHOUSE_NOT_FOUND'; END IF;
  ELSE
    v_warehouse := v_default_warehouse;
  END IF;
  IF v_warehouse IS NULL THEN
    INSERT INTO public.warehouses (business_id, name, is_default, is_active)
    VALUES (p_business_id, 'Dépôt principal', true, true)
    RETURNING id INTO v_warehouse;
  END IF;

  -- Lock every referenced product in deterministic order before checking or changing stock.
  PERFORM p.id FROM public.products p
  JOIN (
    SELECT DISTINCT (e->>'product_id')::uuid AS product_id
    FROM jsonb_array_elements(p_payload->'items') e
  ) i ON i.product_id = p.id
  WHERE p.business_id = p_business_id
  ORDER BY p.id
  FOR UPDATE OF p;

  FOR v_item IN
    SELECT * FROM jsonb_to_recordset(p_payload->'items') AS x(
      product_id uuid, variant_id uuid, quantity integer,
      discount_percent numeric, tax_rate numeric
    )
  LOOP
    IF v_item.quantity IS NULL OR v_item.quantity <= 0 THEN RAISE EXCEPTION 'INVALID_QUANTITY'; END IF;
    IF coalesce(v_item.discount_percent, 0) < 0 OR coalesce(v_item.discount_percent, 0) > 100
       OR coalesce(v_item.tax_rate, 0) < 0 OR coalesce(v_item.tax_rate, 0) > 100 THEN
      RAISE EXCEPTION 'INVALID_LINE_DISCOUNT_OR_TAX';
    END IF;
    SELECT * INTO v_product FROM public.products
    WHERE id = v_item.product_id AND business_id = p_business_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'PRODUCT_NOT_FOUND'; END IF;

    v_unit_price := v_product.sale_price;
    v_cost := coalesce(v_product.purchase_price, 0);
    IF v_item.variant_id IS NOT NULL THEN
      SELECT * INTO v_variant FROM public.product_variants
      WHERE id = v_item.variant_id AND product_id = v_product.id
        AND business_id = p_business_id AND is_active IS TRUE AND deleted_at IS NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'PRODUCT_VARIANT_NOT_FOUND'; END IF;
      v_unit_price := coalesce(v_variant.sale_price, v_unit_price);
      v_cost := coalesce(nullif(v_variant.purchase_price, 0), v_cost);
    END IF;
    IF v_currency = 'USD' THEN
      IF upper(coalesce(v_product.currency, 'HTG')) = 'HTG' THEN
        v_unit_price := v_unit_price / v_exchange;
        IF upper(coalesce(v_product.currency, 'HTG')) = 'HTG' THEN v_cost := v_cost / v_exchange; END IF;
      END IF;
    ELSIF upper(coalesce(v_product.currency, 'HTG')) = 'USD' THEN
      v_unit_price := v_unit_price * v_exchange;
      v_cost := v_cost * v_exchange;
    END IF;

    IF v_item.variant_id IS NULL THEN
      SELECT coalesce(sum(ws.quantity), 0) INTO v_stock_total
      FROM public.warehouse_stock ws
      WHERE ws.business_id = p_business_id AND ws.product_id = v_product.id
        AND ws.variant_id IS NULL;
      IF NOT EXISTS (
        SELECT 1 FROM public.warehouse_stock ws
        WHERE ws.business_id = p_business_id AND ws.product_id = v_product.id
          AND ws.variant_id IS NULL
      ) THEN
        INSERT INTO public.warehouse_stock (
          business_id, warehouse_id, product_id, variant_id, quantity, reserved_qty
        ) VALUES (p_business_id, v_warehouse, v_product.id, NULL, v_product.stock_quantity, 0);
        v_stock_total := v_product.stock_quantity;
      END IF;
    ELSE
      SELECT coalesce(sum(ws.quantity), 0) INTO v_stock_total
      FROM public.warehouse_stock ws
      WHERE ws.business_id = p_business_id AND ws.product_id = v_product.id
        AND ws.variant_id = v_item.variant_id;
    END IF;

    IF v_item.variant_id IS NULL AND v_stock_total <> coalesce(v_product.stock_quantity, 0) THEN
      RAISE EXCEPTION 'STOCK_RECONCILIATION_REQUIRED';
    END IF;
    IF coalesce(v_product.stock_quantity, 0) < v_item.quantity THEN
      RAISE EXCEPTION 'INSUFFICIENT_STOCK';
    END IF;
    IF v_warehouse IS NOT NULL AND p_payload->>'warehouse_id' IS NOT NULL THEN
      SELECT coalesce(sum(quantity - reserved_qty), 0) INTO v_stock_total
      FROM public.warehouse_stock
      WHERE business_id = p_business_id AND product_id = v_product.id
        AND variant_id IS NOT DISTINCT FROM v_item.variant_id
        AND warehouse_id = v_warehouse;
      IF v_stock_total < v_item.quantity THEN RAISE EXCEPTION 'INSUFFICIENT_STOCK'; END IF;
    ELSE
      SELECT coalesce(sum(quantity - reserved_qty), 0) INTO v_stock_total
      FROM public.warehouse_stock
      WHERE business_id = p_business_id AND product_id = v_product.id
        AND variant_id IS NOT DISTINCT FROM v_item.variant_id;
      IF v_stock_total < v_item.quantity THEN RAISE EXCEPTION 'INSUFFICIENT_STOCK'; END IF;
    END IF;

    v_line_gross := round(v_unit_price * v_item.quantity, 2);
    v_line_discount := round(v_line_gross * coalesce(v_item.discount_percent, 0) / 100, 2);
    v_line_tax := round((v_line_gross - v_line_discount) * coalesce(v_item.tax_rate, 0) / 100, 2);
    v_subtotal := v_subtotal + v_line_gross;
    v_discount := v_discount + v_line_discount;
    v_tax := v_tax + v_line_tax;
    v_cost_total := v_cost_total + round(v_cost * v_item.quantity, 2);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'product_id', v_product.id, 'variant_id', v_item.variant_id,
      'product_name', v_product.name, 'sku', NULL,
      'quantity', v_item.quantity, 'unit_price', v_unit_price,
      'cost_price', v_cost, 'discount_percent', coalesce(v_item.discount_percent, 0),
      'discount_amount', v_line_discount, 'tax_rate', coalesce(v_item.tax_rate, 0),
      'tax_amount', v_line_tax, 'line_total', round(v_line_gross - v_line_discount, 2)
    ));
  END LOOP;

  v_discount := round(v_discount + v_subtotal * coalesce((p_payload->>'discount_percent')::numeric, 0) / 100, 2);
  v_total := round(v_subtotal - v_discount + v_tax, 2);
  IF v_total <= 0 THEN RAISE EXCEPTION 'INVALID_SALE_TOTAL'; END IF;
  v_paid := CASE
    WHEN v_status = 'paid' THEN v_total
    WHEN v_status = 'partial' THEN round(coalesce((p_payload->>'initial_payment_amount')::numeric, 0), 2)
    ELSE 0
  END;
  IF v_paid < 0 OR v_paid > v_total OR (v_status = 'partial' AND v_paid <= 0) THEN
    RAISE EXCEPTION 'INVALID_INITIAL_PAYMENT';
  END IF;
  IF v_status = 'partial' AND v_paid = v_total THEN v_status := 'paid'; END IF;
  IF v_status IN ('credit', 'pending') AND coalesce((p_payload->>'initial_payment_amount')::numeric, 0) <> 0 THEN
    RAISE EXCEPTION 'INVALID_INITIAL_PAYMENT';
  END IF;

  SELECT greatest(count(*), coalesce(max(nullif(regexp_replace(invoice_number,
    '^INV-' || v_year || '-', ''), '')::bigint), 0)) + 1
  INTO v_rank FROM public.sales
  WHERE business_id = p_business_id
    AND invoice_number ~ ('^INV-' || v_year || '-[0-9]+$');
  v_invoice := 'INV-' || v_year || '-' || lpad(v_rank::text, 5, '0');

  INSERT INTO public.sales (
    business_id, warehouse_id, customer_id, customer_name, invoice_number,
    sale_date, currency, exchange_rate, subtotal_amount, discount_amount,
    discount_percent, tax_amount, total_amount, paid_amount,
    payment_method, payment_status, notes, metadata, created_by
  )
  VALUES (
    p_business_id, v_warehouse, v_customer_id, nullif(p_payload->>'customer_name', ''),
    v_invoice, coalesce((p_payload->>'sale_date')::date, current_date),
    v_currency, v_exchange, round(v_subtotal, 2), v_discount,
    coalesce((p_payload->>'discount_percent')::numeric, 0), round(v_tax, 2),
    v_total, v_paid, v_method, v_status,
    nullif(p_payload->>'notes', ''),
    CASE WHEN v_client_ref IS NULL THEN '{}'::jsonb
      ELSE jsonb_build_object('client_ref', v_client_ref) END,
    v_user_id
  )
  RETURNING id INTO v_sale_id;

  FOR v_item IN SELECT * FROM jsonb_to_recordset(v_lines) AS x(
    product_id uuid, variant_id uuid, product_name text, sku text,
    quantity integer, unit_price numeric, cost_price numeric,
    discount_percent numeric, discount_amount numeric, tax_rate numeric,
    tax_amount numeric, line_total numeric
  )
  LOOP
    INSERT INTO public.sale_items (
      sale_id, business_id, product_id, variant_id, product_name, sku,
      quantity, unit_price, cost_price, discount_percent, discount_amount,
      tax_rate, tax_amount, line_total, currency
    )
    VALUES (
      v_sale_id, p_business_id, v_item.product_id, v_item.variant_id,
      v_item.product_name, v_item.sku, v_item.quantity, v_item.unit_price,
      v_item.cost_price, v_item.discount_percent, v_item.discount_amount,
      v_item.tax_rate, v_item.tax_amount, v_item.line_total, v_currency
    );

    v_remaining := v_item.quantity;
    FOR v_stock IN
      SELECT ws.id, ws.warehouse_id, ws.quantity, ws.reserved_qty
      FROM public.warehouse_stock ws
      WHERE ws.business_id = p_business_id AND ws.product_id = v_item.product_id
        AND ws.variant_id IS NOT DISTINCT FROM v_item.variant_id
        AND (p_payload->>'warehouse_id' IS NULL OR ws.warehouse_id = v_warehouse)
        AND ws.quantity > ws.reserved_qty
      ORDER BY ws.warehouse_id
      FOR UPDATE
    LOOP
      EXIT WHEN v_remaining <= 0;
      v_take := least(v_remaining, v_stock.quantity - v_stock.reserved_qty);
      UPDATE public.warehouse_stock SET quantity = quantity - v_take, updated_at = now()
      WHERE id = v_stock.id;
      INSERT INTO public.inventory_movements (
        business_id, warehouse_id, product_id, variant_id, movement_type,
        quantity, unit_cost, total_cost, currency, reference_type, reference_id,
        notes, created_by
      )
      VALUES (
        p_business_id, v_stock.warehouse_id, v_item.product_id, v_item.variant_id,
        'sale_out', v_take, v_item.cost_price, round(v_item.cost_price * v_take, 2),
        v_currency, 'sale', v_sale_id, 'Vente — ' || v_invoice, v_user_id
      );
      v_remaining := v_remaining - v_take;
    END LOOP;
    IF v_remaining > 0 THEN RAISE EXCEPTION 'INSUFFICIENT_STOCK'; END IF;

    UPDATE public.products SET stock_quantity = stock_quantity - v_item.quantity
    WHERE id = v_item.product_id AND business_id = p_business_id
      AND stock_quantity >= v_item.quantity;
    IF NOT FOUND THEN RAISE EXCEPTION 'INSUFFICIENT_STOCK'; END IF;
  END LOOP;

  IF v_paid > 0 THEN
    INSERT INTO public.sale_payments (
      sale_id, business_id, amount, currency, payment_method,
      payment_date, notes, received_by
    )
    VALUES (v_sale_id, p_business_id, v_paid, v_currency, v_method,
      coalesce((p_payload->>'sale_date')::date, current_date), 'Paiement initial', v_user_id);
  END IF;

  IF v_customer_id IS NOT NULL AND v_total > v_paid THEN
    UPDATE public.customers
    SET total_credit = coalesce(total_credit, 0) + (v_total - v_paid)
    WHERE id = v_customer_id AND business_id = p_business_id;
  END IF;

  v_revenue_debit := CASE WHEN v_paid = v_total
    THEN CASE WHEN v_method IN ('Bank', 'Card', 'Transfer') THEN '5110' ELSE '5310' END
    ELSE '4110' END;
  PERFORM public.pp_post_atomic_journal_entry(
    p_business_id, v_user_id, coalesce((p_payload->>'sale_date')::date, current_date),
    'sale', v_sale_id, 'created', NULL, 'Vente ' || v_invoice, v_currency,
    v_exchange, v_revenue_debit, '7010', v_total
  );
  IF v_paid > 0 AND v_paid < v_total THEN
    PERFORM public.pp_post_atomic_journal_entry(
      p_business_id, v_user_id, coalesce((p_payload->>'sale_date')::date, current_date),
      'sale', v_sale_id, 'payment', (SELECT id FROM public.sale_payments WHERE sale_id = v_sale_id ORDER BY created_at DESC LIMIT 1),
      'Paiement initial ' || v_invoice, v_currency, v_exchange,
      CASE WHEN v_method IN ('Bank', 'Card', 'Transfer') THEN '5110' ELSE '5310' END,
      '4110', v_paid
    );
  END IF;
  IF v_cost_total > 0 THEN
    PERFORM public.pp_post_atomic_journal_entry(
      p_business_id, v_user_id, coalesce((p_payload->>'sale_date')::date, current_date),
      'sale', v_sale_id, 'cogs', NULL, 'Coût des marchandises — ' || v_invoice,
      v_currency, v_exchange, '6030', '3700', v_cost_total
    );
  END IF;

  RETURN jsonb_build_object(
    'sale_id', v_sale_id, 'invoice_number', v_invoice,
    'subtotal', round(v_subtotal, 2), 'discount_amount', v_discount,
    'total_amount', v_total, 'paid_amount', v_paid
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.pp_create_purchase_atomic(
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
  v_business public.businesses%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_supplier_id uuid := (p_payload->>'supplier_id')::uuid;
  v_product_id uuid := (p_payload->>'product_id')::uuid;
  v_warehouse_id uuid;
  v_purchase_id uuid;
  v_client_ref text := nullif(p_payload->>'client_ref', '');
  v_currency text := coalesce(p_payload->>'currency', 'HTG');
  v_status text := coalesce(p_payload->>'payment_status', 'credit');
  v_method text := coalesce(p_payload->>'payment_method', 'Cash');
  v_quantity integer := (p_payload->>'quantity')::integer;
  v_unit_cost numeric := (p_payload->>'unit_cost')::numeric;
  v_subtotal numeric;
  v_discount numeric;
  v_total numeric;
  v_paid numeric;
  v_exchange numeric;
  v_number text;
  v_rank bigint;
BEGIN
  PERFORM public.pp_assert_business_writer(p_business_id, v_user_id, 'purchases:create');
  PERFORM 1 FROM public.businesses WHERE id = p_business_id FOR UPDATE;
  SELECT * INTO v_business FROM public.businesses
  WHERE id = p_business_id AND is_active IS TRUE
    AND deleted_at IS NULL AND archived_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'BUSINESS_NOT_FOUND'; END IF;
  IF v_currency NOT IN ('HTG', 'USD') THEN RAISE EXCEPTION 'INVALID_CURRENCY'; END IF;
  IF v_quantity IS NULL OR v_quantity <= 0 OR v_unit_cost IS NULL OR v_unit_cost < 0 THEN
    RAISE EXCEPTION 'INVALID_PURCHASE_AMOUNT';
  END IF;
  IF coalesce((p_payload->>'discount_percent')::numeric, 0) < 0
     OR coalesce((p_payload->>'discount_percent')::numeric, 0) > 100 THEN
    RAISE EXCEPTION 'INVALID_DISCOUNT';
  END IF;
  IF v_status NOT IN ('paid', 'credit') THEN RAISE EXCEPTION 'INVALID_PAYMENT_STATUS'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.suppliers
    WHERE id = v_supplier_id AND business_id = p_business_id
  ) THEN RAISE EXCEPTION 'SUPPLIER_NOT_FOUND'; END IF;
  IF v_currency = 'USD' AND (v_business.exchange_rate IS NULL OR v_business.exchange_rate <= 1) THEN
    RAISE EXCEPTION 'EXCHANGE_RATE_REQUIRED';
  END IF;
  v_exchange := CASE WHEN v_currency = 'USD' THEN v_business.exchange_rate ELSE 1 END;

  IF v_client_ref IS NOT NULL THEN
    SELECT id INTO v_purchase_id FROM public.purchases
    WHERE business_id = p_business_id AND metadata->>'client_ref' = v_client_ref
    LIMIT 1;
    IF v_purchase_id IS NOT NULL THEN
      RETURN (SELECT jsonb_build_object('purchase_id', id, 'po_number', po_number, 'total_amount', total_amount)
        FROM public.purchases WHERE id = v_purchase_id);
    END IF;
  END IF;

  SELECT * INTO v_product FROM public.products
  WHERE id = v_product_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'PRODUCT_NOT_FOUND'; END IF;
  v_subtotal := round(v_quantity * v_unit_cost, 2);
  v_discount := round(v_subtotal * coalesce((p_payload->>'discount_percent')::numeric, 0) / 100, 2);
  v_total := round(v_subtotal - v_discount, 2);
  IF v_total <= 0 THEN RAISE EXCEPTION 'INVALID_PURCHASE_AMOUNT'; END IF;
  v_paid := CASE WHEN v_status = 'paid' THEN v_total ELSE 0 END;

  v_warehouse_id := nullif(p_payload->>'warehouse_id', '')::uuid;
  IF v_warehouse_id IS NULL THEN
    SELECT id INTO v_warehouse_id FROM public.warehouses
    WHERE business_id = p_business_id AND is_active IS TRUE AND deleted_at IS NULL
    ORDER BY is_default DESC, created_at, id LIMIT 1;
  ELSIF NOT EXISTS (
    SELECT 1 FROM public.warehouses
    WHERE id = v_warehouse_id AND business_id = p_business_id
      AND is_active IS TRUE AND deleted_at IS NULL
  ) THEN
    RAISE EXCEPTION 'WAREHOUSE_NOT_FOUND';
  END IF;
  IF v_warehouse_id IS NULL THEN
    INSERT INTO public.warehouses (business_id, name, is_default, is_active)
    VALUES (p_business_id, 'Dépôt principal', true, true)
    RETURNING id INTO v_warehouse_id;
  END IF;

  SELECT greatest(count(*), coalesce(max(nullif(regexp_replace(po_number,
    '^PO-' || extract(year FROM current_date)::text || '-', ''), '')::bigint), 0)) + 1
  INTO v_rank FROM public.purchases
  WHERE business_id = p_business_id
    AND po_number ~ ('^PO-' || extract(year FROM current_date)::text || '-[0-9]+$');
  v_number := 'PO-' || extract(year FROM current_date)::text || '-' || lpad(v_rank::text, 6, '0');

  INSERT INTO public.purchases (
    business_id, supplier_id, warehouse_id, po_number, purchase_date, status,
    currency, exchange_rate, subtotal_amount, discount_amount, total_amount,
    paid_amount, payment_method, payment_status, notes, metadata, created_by
  )
  VALUES (
    p_business_id, v_supplier_id, v_warehouse_id, v_number,
    coalesce((p_payload->>'purchase_date')::date, current_date), 'confirmed',
    v_currency, v_exchange, v_subtotal, v_discount, v_total, v_paid,
    v_method, v_status, nullif(p_payload->>'notes', ''),
    coalesce(p_payload->'metadata', '{}'::jsonb) ||
      CASE WHEN v_client_ref IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('client_ref', v_client_ref) END,
    v_user_id
  )
  RETURNING id INTO v_purchase_id;

  INSERT INTO public.purchase_items (
    purchase_id, business_id, product_id, product_name, quantity, unit_cost,
    discount_percent, discount_amount, line_total, quantity_received, currency
  )
  VALUES (
    v_purchase_id, p_business_id, v_product.id, v_product.name, v_quantity,
    v_unit_cost, coalesce((p_payload->>'discount_percent')::numeric, 0),
    v_discount, v_total, v_quantity, v_currency
  );

  IF NOT EXISTS (
    SELECT 1 FROM public.warehouse_stock
    WHERE business_id = p_business_id AND product_id = v_product_id AND variant_id IS NULL
  ) AND coalesce(v_product.stock_quantity, 0) > 0 THEN
    INSERT INTO public.warehouse_stock (
      business_id, warehouse_id, product_id, variant_id, quantity, reserved_qty
    ) VALUES (p_business_id, v_warehouse_id, v_product_id, NULL, v_product.stock_quantity, 0);
  END IF;
  IF (
    SELECT coalesce(sum(quantity), 0) FROM public.warehouse_stock
    WHERE business_id = p_business_id AND product_id = v_product_id AND variant_id IS NULL
  ) <> coalesce(v_product.stock_quantity, 0) THEN
    RAISE EXCEPTION 'STOCK_RECONCILIATION_REQUIRED';
  END IF;

  UPDATE public.products SET stock_quantity = coalesce(stock_quantity, 0) + v_quantity
  WHERE id = v_product_id AND business_id = p_business_id;
  UPDATE public.warehouse_stock
  SET quantity = quantity + v_quantity, updated_at = now()
  WHERE business_id = p_business_id AND warehouse_id = v_warehouse_id
    AND product_id = v_product_id AND variant_id IS NULL;
  IF NOT FOUND THEN
    INSERT INTO public.warehouse_stock (
      business_id, warehouse_id, product_id, variant_id, quantity, reserved_qty
    ) VALUES (p_business_id, v_warehouse_id, v_product_id, NULL, v_quantity, 0);
  END IF;

  INSERT INTO public.inventory_movements (
    business_id, warehouse_id, product_id, movement_type, quantity, unit_cost,
    total_cost, currency, reference_type, reference_id, notes, created_by
  )
  VALUES (
    p_business_id, v_warehouse_id, v_product_id, 'purchase_in', v_quantity,
    v_unit_cost, v_total, v_currency, 'purchase', v_purchase_id,
    'Acha — ' || v_number, v_user_id
  );

  INSERT INTO public.supplier_transactions (
    business_id, supplier_id, transaction_date, type, amount, currency,
    description, reference_type, reference_id, created_by
  )
  VALUES (
    p_business_id, v_supplier_id, now(),
    CASE WHEN v_status = 'credit' THEN 'credit' ELSE 'purchase' END,
    v_total, v_currency, 'Acha ' || v_product.name || ' ×' || v_quantity || ' — ' || v_number,
    'purchase', v_purchase_id, v_user_id
  );

  PERFORM public.pp_post_atomic_journal_entry(
    p_business_id, v_user_id, coalesce((p_payload->>'purchase_date')::date, current_date),
    'purchase', v_purchase_id, 'created', NULL, 'Acha ' || v_number, v_currency,
    v_exchange, '3700',
    CASE WHEN v_status = 'paid'
      THEN CASE WHEN v_method IN ('Bank', 'Card', 'Transfer', 'Virement', 'Chèque') THEN '5110' ELSE '5310' END
      ELSE '4010' END,
    v_total
  );

  RETURN jsonb_build_object(
    'purchase_id', v_purchase_id, 'po_number', v_number, 'total_amount', v_total
  );
END;
$$;

REVOKE ALL ON FUNCTION public.pp_assert_business_writer(uuid, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.pp_post_atomic_journal_entry(uuid, uuid, date, text, uuid, text, uuid, text, text, numeric, text, text, numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.pp_create_sale_atomic(uuid, jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.pp_create_purchase_atomic(uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.pp_create_sale_atomic(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pp_create_purchase_atomic(uuid, jsonb) TO authenticated;

COMMENT ON FUNCTION public.pp_create_sale_atomic(uuid, jsonb) IS
  'Creates sale, lines, stock movements, initial payment, customer balance, and journal entries atomically. Requires staging validation before rollout.';
COMMENT ON FUNCTION public.pp_create_purchase_atomic(uuid, jsonb) IS
  'Creates purchase, line, stock receipt, supplier transaction, and journal entry atomically. Requires staging validation before rollout.';
