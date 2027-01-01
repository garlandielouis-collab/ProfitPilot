-- ═══════════════════════════════════════════════════════════════════════════════
-- Schéma minimal de test pour l'intégrité des règlements (base jetable dédiée).
-- Reproduit les colonnes réellement touchées par fn_record_sale_payment /
-- fn_refund_sale_payment / fn_cancel_sale + le trigger legacy de recalcul.
-- ═══════════════════════════════════════════════════════════════════════════════

CREATE TYPE public.currency_code AS ENUM ('HTG', 'USD');
CREATE TYPE public.payment_method_type AS ENUM ('Cash', 'MonCash', 'Natcash', 'Card', 'Virement', 'Cheque', 'Credit');
CREATE TYPE public.payment_status_type AS ENUM ('pending','partial','paid','credit','overdue','cancelled','refunded');

CREATE TABLE public.businesses (
  id UUID PRIMARY KEY,
  name TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.sales (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  customer_id UUID,
  invoice_number TEXT,
  customer_name TEXT,
  total_amount NUMERIC(20,4) NOT NULL DEFAULT 0,
  paid_amount NUMERIC(20,4) NOT NULL DEFAULT 0,
  currency public.currency_code NOT NULL DEFAULT 'HTG',
  exchange_rate NUMERIC(12,4) NOT NULL DEFAULT 1,
  payment_method TEXT,
  payment_status public.payment_status_type NOT NULL DEFAULT 'credit',
  deleted_at TIMESTAMPTZ,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.sale_payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sale_id UUID NOT NULL REFERENCES public.sales(id) ON DELETE CASCADE,
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  amount NUMERIC(20,4) NOT NULL CHECK (amount > 0),
  currency public.currency_code NOT NULL DEFAULT 'HTG',
  payment_method public.payment_method_type NOT NULL,
  payment_date DATE NOT NULL DEFAULT CURRENT_DATE,
  reference TEXT,
  notes TEXT,
  received_by UUID,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX idx_sp_sale ON public.sale_payments(sale_id);

-- Réplique simplifiée du trigger legacy fn_on_sale_payment (recalcule
-- paid_amount = SUM(sale_payments) + statut) pour prouver que le RPC
-- réaffirme ensuite la valeur faisant autorité DANS la même transaction.
CREATE OR REPLACE FUNCTION public.fn_legacy_sale_payment()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
DECLARE v_paid NUMERIC; v_total NUMERIC; v_status public.payment_status_type;
BEGIN
  SELECT COALESCE(SUM(amount),0) INTO v_paid FROM public.sale_payments WHERE sale_id = NEW.sale_id;
  SELECT total_amount INTO v_total FROM public.sales WHERE id = NEW.sale_id;
  v_status := CASE WHEN v_paid <= 0 THEN 'pending'
                   WHEN v_paid < v_total THEN 'partial'
                   WHEN v_paid >= v_total THEN 'paid' ELSE 'pending' END;
  UPDATE public.sales SET paid_amount = v_paid, payment_status = v_status WHERE id = NEW.sale_id;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_sale_payment_update AFTER INSERT ON public.sale_payments
  FOR EACH ROW EXECUTE FUNCTION public.fn_legacy_sale_payment();

-- Données : deux businesses, une vente HTG 1000 et une USD 100.
INSERT INTO public.businesses (id, name) VALUES
  ('eeee0000-0000-0000-0000-000000000001', 'Pay Biz 1'),
  ('eeee0000-0000-0000-0000-000000000002', 'Pay Biz 2');

INSERT INTO public.sales (id, business_id, invoice_number, customer_name, total_amount, paid_amount, currency, payment_status)
VALUES
  ('eeee1000-0000-0000-0000-000000000001', 'eeee0000-0000-0000-0000-000000000001', 'INV-PAY-1', 'Client Un', 1000, 0, 'HTG', 'credit'),
  ('eeee1000-0000-0000-0000-000000000002', 'eeee0000-0000-0000-0000-000000000001', 'INV-PAY-2', 'Client Deux', 100, 0, 'USD', 'credit'),
  ('eeee1000-0000-0000-0000-000000000003', 'eeee0000-0000-0000-0000-000000000002', 'INV-OTHER', 'Autre Biz', 500, 0, 'HTG', 'credit'),
  ('eeee1000-0000-0000-0000-000000000004', 'eeee0000-0000-0000-0000-000000000001', 'INV-PAY-4', 'Client Quatre', 500, 0, 'HTG', 'credit');
