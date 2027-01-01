-- Schéma minimal pour fn_financial_intelligence (base jetable dédiée).
CREATE TYPE public.currency_code AS ENUM ('HTG', 'USD');

CREATE TABLE public.businesses (
  id UUID PRIMARY KEY,
  name TEXT NOT NULL,
  default_currency public.currency_code NOT NULL DEFAULT 'HTG',
  exchange_rate NUMERIC(10,6) NOT NULL DEFAULT 130
);

CREATE TABLE public.sales (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  total_amount NUMERIC(20,4) NOT NULL DEFAULT 0,
  paid_amount NUMERIC(20,4) NOT NULL DEFAULT 0,
  currency public.currency_code NOT NULL DEFAULT 'HTG',
  payment_status TEXT NOT NULL DEFAULT 'paid',
  sale_date DATE NOT NULL DEFAULT CURRENT_DATE,
  deleted_at TIMESTAMPTZ
);

CREATE TABLE public.sale_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sale_id UUID NOT NULL REFERENCES public.sales(id) ON DELETE CASCADE,
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  quantity INTEGER NOT NULL DEFAULT 1,
  cost_price NUMERIC(20,4) NOT NULL DEFAULT 0,
  currency public.currency_code NOT NULL DEFAULT 'HTG'
);

CREATE TABLE public.expenses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  amount NUMERIC(20,4) NOT NULL DEFAULT 0,
  currency public.currency_code NOT NULL DEFAULT 'HTG',
  expense_date DATE NOT NULL DEFAULT CURRENT_DATE,
  deleted_at TIMESTAMPTZ
);

CREATE TABLE public.purchases (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  total_amount NUMERIC(20,4) NOT NULL DEFAULT 0,
  balance_due NUMERIC(20,4) NOT NULL DEFAULT 0,
  currency public.currency_code NOT NULL DEFAULT 'HTG',
  purchase_date DATE NOT NULL DEFAULT CURRENT_DATE,
  deleted_at TIMESTAMPTZ
);

INSERT INTO public.businesses (id, name, default_currency, exchange_rate) VALUES
  ('ffff0000-0000-0000-0000-000000000001', 'Fin Biz HTG', 'HTG', 130),
  ('ffff0000-0000-0000-0000-000000000002', 'Fin Biz Two', 'HTG', 130);
