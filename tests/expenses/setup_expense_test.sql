-- Schéma minimal dépenses pour tests d'intégrité (base jetable dédiée).
DO $$ BEGIN CREATE TYPE public.currency_code AS ENUM ('HTG','USD');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE TYPE public.payment_method_type AS ENUM
  ('Cash','MonCash','Natcash','Card','Virement','Cheque','Credit');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE TYPE public.payment_status_type AS ENUM
  ('pending','partial','paid','credit','overdue','cancelled','refunded');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

CREATE TABLE IF NOT EXISTS public.businesses (
  id UUID PRIMARY KEY, name TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL DEFAULT NOW());

CREATE TABLE IF NOT EXISTS public.expenses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  description TEXT NOT NULL DEFAULT 'Depense test',
  amount NUMERIC(20,4) NOT NULL DEFAULT 0 CHECK (amount >= 0),
  currency public.currency_code NOT NULL DEFAULT 'HTG',
  payment_method public.payment_method_type,
  payment_status public.payment_status_type NOT NULL DEFAULT 'pending',
  expense_date DATE NOT NULL DEFAULT CURRENT_DATE,
  exchange_rate NUMERIC(10,6) NOT NULL DEFAULT 1,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  deleted_at TIMESTAMPTZ
);

INSERT INTO public.businesses (id,name) VALUES
  ('eeee0000-0000-0000-0000-000000000001','Exp Biz 1'),
  ('eeee0000-0000-0000-0000-000000000002','Exp Biz 2')
ON CONFLICT (id) DO NOTHING;
