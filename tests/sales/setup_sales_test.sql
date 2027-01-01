-- ═══════════════════════════════════════════════════════════════════════════════
-- Schéma minimal du cycle VENTE pour tests d'intégrité (base jetable dédiée).
-- À appliquer APRÈS tests/db/bootstrap_supabase.sql + tests/stock/test_schema.sql
-- + tests/stock/fix_trigger.sql. Fournit sales / sale_items / sale_payments et
-- les enums de paiement attendus par les migrations payment_integrity + lifecycle.
-- ═══════════════════════════════════════════════════════════════════════════════

DO $$ BEGIN
  CREATE TYPE public.payment_method_type AS ENUM
    ('Cash','MonCash','Natcash','Card','Virement','Chèque','Crédit');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  CREATE TYPE public.payment_status_type AS ENUM
    ('pending','partial','paid','credit','overdue','cancelled','refunded');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

CREATE TABLE IF NOT EXISTS public.sales (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id      UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  warehouse_id     UUID REFERENCES public.warehouses(id),
  customer_id      UUID,
  customer_name    TEXT,
  invoice_number   TEXT NOT NULL DEFAULT 'INV-TEST',
  sale_date        DATE NOT NULL DEFAULT CURRENT_DATE,
  currency         public.currency_code NOT NULL DEFAULT 'HTG',
  exchange_rate    NUMERIC(10,6) NOT NULL DEFAULT 1.0,
  subtotal_amount  NUMERIC(20,4) NOT NULL DEFAULT 0,
  discount_amount  NUMERIC(20,4) NOT NULL DEFAULT 0,
  discount_percent NUMERIC(5,2) NOT NULL DEFAULT 0,
  tax_amount       NUMERIC(20,4) NOT NULL DEFAULT 0,
  total_amount     NUMERIC(20,4) NOT NULL DEFAULT 0,
  paid_amount      NUMERIC(20,4) NOT NULL DEFAULT 0,
  payment_method   public.payment_method_type,
  payment_status   public.payment_status_type NOT NULL DEFAULT 'credit',
  notes            TEXT,
  metadata         JSONB,
  created_by       UUID,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  deleted_at       TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS public.sale_items (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sale_id          UUID NOT NULL REFERENCES public.sales(id) ON DELETE CASCADE,
  business_id      UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  product_id       UUID NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  variant_id       UUID,
  product_name     TEXT NOT NULL,
  quantity         INTEGER NOT NULL CHECK (quantity > 0),
  unit_price       NUMERIC(20,4) NOT NULL CHECK (unit_price >= 0),
  cost_price       NUMERIC(20,4) NOT NULL DEFAULT 0,
  line_total       NUMERIC(20,4) NOT NULL DEFAULT 0,
  currency         public.currency_code NOT NULL DEFAULT 'HTG',
  created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- La migration payment_integrity ajoute idempotency_key / refunded_* via ALTER.
CREATE TABLE IF NOT EXISTS public.sale_payments (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sale_id        UUID NOT NULL REFERENCES public.sales(id) ON DELETE CASCADE,
  business_id    UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  amount         NUMERIC(20,4) NOT NULL CHECK (amount > 0),
  currency       public.currency_code NOT NULL DEFAULT 'HTG',
  payment_method public.payment_method_type NOT NULL,
  payment_date   DATE NOT NULL DEFAULT CURRENT_DATE,
  reference      TEXT,
  notes          TEXT,
  received_by    UUID,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_sp_sale ON public.sale_payments(sale_id);
