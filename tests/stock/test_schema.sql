-- Schéma de test minimal pour valider le noyau transactionnel de stock

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- Types (sans IF NOT EXISTS, pas supporté)
DROP TYPE IF EXISTS public.currency_code CASCADE;
CREATE TYPE public.currency_code AS ENUM ('HTG', 'USD');

DROP TYPE IF EXISTS public.inventory_movement_type CASCADE;
CREATE TYPE public.inventory_movement_type AS ENUM (
  'purchase_in', 'sale_out', 'return_in', 'return_out',
  'adjustment_in', 'adjustment_out', 'transfer_in', 'transfer_out'
);

DROP TYPE IF EXISTS public.member_role_type CASCADE;
CREATE TYPE public.member_role_type AS ENUM (
  'owner', 'admin', 'accountant', 'cashier', 'inventory_manager', 'viewer'
);

-- Table businesses
DROP TABLE IF EXISTS public.stock_operations CASCADE;
DROP TABLE IF EXISTS public.inventory_movements CASCADE;
DROP TABLE IF EXISTS public.warehouse_stock CASCADE;
DROP TABLE IF EXISTS public.stock_adjustments CASCADE;
DROP TABLE IF EXISTS public.low_stock_alerts CASCADE;
DROP TABLE IF EXISTS public.product_variants CASCADE;
DROP TABLE IF EXISTS public.products CASCADE;
DROP TABLE IF EXISTS public.warehouses CASCADE;
DROP TABLE IF EXISTS public.business_members CASCADE;
DROP TABLE IF EXISTS public.businesses CASCADE;
DROP TABLE IF EXISTS public.auth_users_mock CASCADE;

CREATE TABLE public.businesses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.auth_users_mock (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  email TEXT NOT NULL
);

CREATE TABLE public.warehouses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  is_default BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.products (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  sku TEXT,
  category TEXT,
  purchase_price NUMERIC DEFAULT 0,
  sale_price NUMERIC DEFAULT 0,
  stock_quantity INTEGER DEFAULT 0 CHECK (stock_quantity >= 0),
  currency TEXT NOT NULL DEFAULT 'HTG',
  reorder_point INTEGER DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.product_variants (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  sku TEXT,
  purchase_price NUMERIC(20,4),
  sale_price NUMERIC(20,4),
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.warehouse_stock (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  warehouse_id UUID NOT NULL REFERENCES public.warehouses(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  variant_id UUID REFERENCES public.product_variants(id) ON DELETE CASCADE,
  quantity INTEGER NOT NULL DEFAULT 0 CHECK (quantity >= 0),
  reserved_qty INTEGER NOT NULL DEFAULT 0 CHECK (reserved_qty >= 0),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (warehouse_id, product_id, variant_id)
);

CREATE TABLE public.inventory_movements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  warehouse_id UUID NOT NULL REFERENCES public.warehouses(id) ON DELETE RESTRICT,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  variant_id UUID REFERENCES public.product_variants(id),
  movement_type public.inventory_movement_type NOT NULL,
  quantity INTEGER NOT NULL,
  unit_cost NUMERIC(20,4),
  total_cost NUMERIC(20,4),
  currency public.currency_code NOT NULL DEFAULT 'HTG',
  reference_type TEXT,
  reference_id UUID,
  notes TEXT,
  created_by UUID REFERENCES public.auth_users_mock(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.stock_adjustments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  warehouse_id UUID NOT NULL REFERENCES public.warehouses(id),
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  variant_id UUID REFERENCES public.product_variants(id),
  quantity_before INTEGER NOT NULL,
  quantity_after INTEGER NOT NULL,
  reason TEXT NOT NULL,
  approved_by UUID REFERENCES public.auth_users_mock(id),
  created_by UUID REFERENCES public.auth_users_mock(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.business_members (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES public.auth_users_mock(id),
  role public.member_role_type NOT NULL DEFAULT 'viewer',
  is_active BOOLEAN NOT NULL DEFAULT true,
  deleted_at TIMESTAMPTZ,
  UNIQUE (business_id, user_id)
);

CREATE TABLE public.stock_operations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  operation_key UUID NOT NULL UNIQUE,
  operation_type public.inventory_movement_type NOT NULL,
  warehouse_id UUID REFERENCES public.warehouses(id),
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  variant_id UUID REFERENCES public.product_variants(id) ON DELETE CASCADE,
  quantity INTEGER NOT NULL,
  unit_cost NUMERIC(20,4),
  currency public.currency_code NOT NULL DEFAULT 'HTG',
  reference_type TEXT,
  reference_id UUID,
  notes TEXT,
  created_by UUID REFERENCES public.auth_users_mock(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.low_stock_alerts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  warehouse_id UUID REFERENCES public.warehouses(id),
  current_qty INTEGER NOT NULL,
  reorder_point INTEGER NOT NULL,
  is_resolved BOOLEAN NOT NULL DEFAULT false,
  resolved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Trigger fn_apply_inventory_movement
DROP FUNCTION IF EXISTS public.fn_apply_inventory_movement();
CREATE OR REPLACE FUNCTION public.fn_apply_inventory_movement()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.warehouse_stock (business_id, warehouse_id, product_id, variant_id, quantity)
  VALUES (NEW.business_id, NEW.warehouse_id, NEW.product_id, NEW.variant_id, NEW.quantity)
  ON CONFLICT (warehouse_id, product_id, variant_id) DO UPDATE
    SET quantity = public.warehouse_stock.quantity + NEW.quantity,
        updated_at = NOW();

  IF NEW.quantity < 0 THEN
    INSERT INTO public.low_stock_alerts (business_id, product_id, warehouse_id, current_qty, reorder_point)
    SELECT NEW.business_id, NEW.product_id, NEW.warehouse_id,
           ws.quantity, p.reorder_point
    FROM public.warehouse_stock ws
    JOIN public.products p ON p.id = NEW.product_id
    WHERE ws.warehouse_id = NEW.warehouse_id
      AND ws.product_id = NEW.product_id
      AND ws.quantity <= p.reorder_point
      AND p.reorder_point > 0
    ON CONFLICT DO NOTHING;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_inventory_movement ON public.inventory_movements;
CREATE TRIGGER trg_inventory_movement
  AFTER INSERT ON public.inventory_movements
  FOR EACH ROW EXECUTE FUNCTION public.fn_apply_inventory_movement();

-- RLS policies
ALTER TABLE public.businesses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.warehouse_stock ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_movements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_adjustments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.business_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.warehouses ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS test_all_access ON public.businesses;
CREATE POLICY test_all_access ON public.businesses FOR ALL USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS test_all_access ON public.products;
CREATE POLICY test_all_access ON public.products FOR ALL USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS test_all_access ON public.warehouse_stock;
CREATE POLICY test_all_access ON public.warehouse_stock FOR ALL USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS test_all_access ON public.inventory_movements;
CREATE POLICY test_all_access ON public.inventory_movements FOR ALL USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS test_all_access ON public.stock_operations;
CREATE POLICY test_all_access ON public.stock_operations FOR ALL USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS test_all_access ON public.stock_adjustments;
CREATE POLICY test_all_access ON public.stock_adjustments FOR ALL USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS test_all_access ON public.business_members;
CREATE POLICY test_all_access ON public.business_members FOR ALL USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS test_all_access ON public.warehouses;
CREATE POLICY test_all_access ON public.warehouses FOR ALL USING (true) WITH CHECK (true);

GRANT ALL ON ALL TABLES IN SCHEMA public TO postgres;
GRANT ALL ON ALL FUNCTIONS IN SCHEMA public TO postgres;

-- Données de test avec de vrais UUID
INSERT INTO public.businesses (id, name) VALUES
  ('11111111-1111-1111-1111-111111111111', 'Entreprise Test A'),
  ('22222222-2222-2222-2222-222222222222', 'Entreprise Test B')
ON CONFLICT DO NOTHING;

INSERT INTO public.auth_users_mock (id, email) VALUES
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'user@test.local'),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'user2@test.local')
ON CONFLICT DO NOTHING;

INSERT INTO public.warehouses (id, business_id, name, is_default) VALUES
  ('31111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', 'Entrepôt Principal', true),
  ('32222222-2222-2222-2222-222222222222', '11111111-1111-1111-1111-111111111111', 'Entrepôt Secondaire', false),
  ('33333333-3333-3333-3333-333333333333', '22222222-2222-2222-2222-222222222222', 'Entrepôt Entreprise B', true)
ON CONFLICT DO NOTHING;

INSERT INTO public.business_members (id, business_id, user_id, role, is_active) VALUES
  ('41111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'owner', true),
  ('42222222-2222-2222-2222-222222222222', '22222222-2222-2222-2222-222222222222', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'owner', true)
ON CONFLICT DO NOTHING;

INSERT INTO public.products (id, business_id, name, purchase_price, sale_price, stock_quantity, currency, reorder_point) VALUES
  ('51111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', 'Produit Test 1', 100, 150, 100, 'HTG', 5),
  ('52222222-2222-2222-2222-222222222222', '11111111-1111-1111-1111-111111111111', 'Produit Test 2', 200, 300, 50, 'HTG', 10),
  ('53333333-3333-3333-3333-333333333333', '22222222-2222-2222-2222-222222222222', 'Produit Entreprise B', 50, 80, 200, 'HTG', 0)
ON CONFLICT DO NOTHING;

INSERT INTO public.warehouse_stock (business_id, warehouse_id, product_id, quantity) VALUES
  ('11111111-1111-1111-1111-111111111111', '31111111-1111-1111-1111-111111111111', '51111111-1111-1111-1111-111111111111', 100),
  ('11111111-1111-1111-1111-111111111111', '32222222-2222-2222-2222-222222222222', '51111111-1111-1111-1111-111111111111', 0),
  ('11111111-1111-1111-1111-111111111111', '31111111-1111-1111-1111-111111111111', '52222222-2222-2222-2222-222222222222', 50),
  ('22222222-2222-2222-2222-222222222222', '33333333-3333-3333-3333-333333333333', '53333333-3333-3333-3333-333333333333', 200)
ON CONFLICT DO NOTHING;