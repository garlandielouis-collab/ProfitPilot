-- Setup tables needed for store order confirmation tests
-- Creates customers, orders, order_items, sales, sale_items tables

-- Enums needed by confirm_store_order()
DO $$ BEGIN
  CREATE TYPE public.payment_method_type AS ENUM ('Cash', 'Card', 'MonCash', 'Natcash', 'Virement', 'Chèque', 'Crédit');
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE public.payment_status_type AS ENUM ('pending', 'paid', 'partial', 'credit', 'cancelled', 'refunded');
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

-- Columns needed by confirm_store_order() that exist in production but not in test_schema.sql
ALTER TABLE public.businesses ADD COLUMN IF NOT EXISTS exchange_rate NUMERIC(12,4) NOT NULL DEFAULT 1;
ALTER TABLE public.businesses ADD COLUMN IF NOT EXISTS default_currency TEXT NOT NULL DEFAULT 'HTG';
ALTER TABLE public.products ADD COLUMN IF NOT EXISTS allow_backorders BOOLEAN NOT NULL DEFAULT FALSE;

-- Customers table (referenced by orders/sales)
CREATE TABLE IF NOT EXISTS public.customers (
  id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  first_name TEXT NOT NULL,
  last_name  TEXT NOT NULL DEFAULT '',
  email      TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.sales (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id      UUID NOT NULL REFERENCES public.businesses(id),
  invoice_number   TEXT NOT NULL,
  customer_id      UUID REFERENCES public.customers(id),
  customer_name    TEXT NOT NULL,
  customer_email   TEXT,
  sale_date        DATE NOT NULL DEFAULT CURRENT_DATE,
  currency         TEXT NOT NULL DEFAULT 'HTG',
  exchange_rate    NUMERIC(12,4) NOT NULL DEFAULT 1,
  payment_method   TEXT,
  payment_status   TEXT NOT NULL DEFAULT 'unpaid',
  discount_percent NUMERIC(5,2) NOT NULL DEFAULT 0,
  discount_amount  NUMERIC(12,2) NOT NULL DEFAULT 0,
  tax_amount       NUMERIC(12,2) NOT NULL DEFAULT 0,
  subtotal_amount  NUMERIC(12,2) NOT NULL DEFAULT 0,
  total_amount     NUMERIC(12,2) NOT NULL DEFAULT 0,
  paid_amount      NUMERIC(12,2) NOT NULL DEFAULT 0,
  notes            TEXT,
  metadata         JSONB,
  created_by       UUID REFERENCES public.auth_users_mock(id),
  created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.sale_items (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sale_id        UUID NOT NULL REFERENCES public.sales(id) ON DELETE CASCADE,
  business_id    UUID NOT NULL REFERENCES public.businesses(id),
  product_id     UUID,
  product_name   TEXT NOT NULL,
  sku            TEXT,
  quantity       INTEGER NOT NULL DEFAULT 1 CHECK (quantity > 0),
  unit_price     NUMERIC(12,2) NOT NULL DEFAULT 0,
  cost_price     NUMERIC(12,2) NOT NULL DEFAULT 0,
  discount_percent NUMERIC(5,2) NOT NULL DEFAULT 0,
  discount_amount  NUMERIC(12,2) NOT NULL DEFAULT 0,
  tax_rate         NUMERIC(5,2) NOT NULL DEFAULT 0,
  tax_amount       NUMERIC(12,2) NOT NULL DEFAULT 0,
  line_total       NUMERIC(12,2) NOT NULL DEFAULT 0,
  currency         TEXT NOT NULL DEFAULT 'HTG',
  created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.orders (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id     UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  order_number    TEXT NOT NULL,
  customer_id     UUID REFERENCES public.customers(id) ON DELETE SET NULL,
  customer_name   TEXT NOT NULL,
  customer_email  TEXT NOT NULL,
  customer_phone  TEXT,
  status          TEXT NOT NULL DEFAULT 'pending'
                  CHECK (status IN ('pending','confirmed','preparing','shipped','delivered','cancelled','refunded')),
  payment_status  TEXT NOT NULL DEFAULT 'unpaid'
                  CHECK (payment_status IN ('unpaid','paid','refunded')),
  payment_method  TEXT,
  subtotal        NUMERIC(12,2) NOT NULL DEFAULT 0,
  shipping_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  discount_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  total           NUMERIC(12,2) NOT NULL DEFAULT 0,
  currency        TEXT NOT NULL DEFAULT 'HTG',
  shipping_address JSONB,
  shipping_mode   TEXT,
  notes           TEXT,
  tracking_number TEXT,
  sale_id         UUID REFERENCES public.sales(id),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (business_id, order_number)
);

CREATE TABLE IF NOT EXISTS public.order_items (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id      UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  business_id   UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  product_id    UUID,
  product_name  TEXT NOT NULL,
  product_image TEXT,
  quantity      INTEGER NOT NULL DEFAULT 1 CHECK (quantity > 0),
  unit_price    NUMERIC(12,2) NOT NULL DEFAULT 0,
  total_price   NUMERIC(12,2) NOT NULL DEFAULT 0,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Grant permissions
GRANT ALL ON public.sales TO authenticated, service_role;
GRANT ALL ON public.sale_items TO authenticated, service_role;
GRANT ALL ON public.orders TO authenticated, service_role;
GRANT ALL ON public.order_items TO authenticated, service_role;
GRANT ALL ON public.customers TO authenticated, service_role;
