-- Schéma minimal pour les tests de réconciliation (base jetable dédiée).
-- Reproduit les colonnes utilisées par fn_reconcile_business.
CREATE TABLE IF NOT EXISTS public.businesses (
  id UUID PRIMARY KEY, name TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL DEFAULT NOW());

CREATE TABLE IF NOT EXISTS public.sales (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  total_amount NUMERIC(20,4) NOT NULL DEFAULT 0,
  paid_amount NUMERIC(20,4) NOT NULL DEFAULT 0,
  currency TEXT NOT NULL DEFAULT 'HTG',
  payment_status TEXT NOT NULL DEFAULT 'credit',
  deleted_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS public.sale_payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sale_id UUID,
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  amount NUMERIC(20,4) NOT NULL DEFAULT 0,
  refunded_at TIMESTAMPTZ,
  idempotency_key TEXT
);

CREATE TABLE IF NOT EXISTS public.expenses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  amount NUMERIC(20,4) NOT NULL DEFAULT 0,
  expense_date DATE NOT NULL DEFAULT CURRENT_DATE,
  description TEXT,
  payment_status TEXT NOT NULL DEFAULT 'paid',
  payment_method TEXT,
  deleted_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS public.products (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  stock_quantity NUMERIC NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS public.warehouses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  name TEXT NOT NULL DEFAULT 'W'
);

CREATE TABLE IF NOT EXISTS public.warehouse_stock (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  product_id UUID,
  warehouse_id UUID,
  quantity NUMERIC NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS public.stock_operations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  operation_key UUID
);

CREATE TABLE IF NOT EXISTS public.inventory_movements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  product_id UUID,
  quantity NUMERIC NOT NULL DEFAULT 0,
  movement_type TEXT NOT NULL,
  reference_id UUID
);

INSERT INTO public.businesses (id,name) VALUES
  ('f0000000-0000-0000-0000-000000000001','Recon Biz 1'),
  ('f0000000-0000-0000-0000-000000000002','Recon Biz 2')
ON CONFLICT (id) DO NOTHING;
