DROP FUNCTION IF EXISTS public.fn_apply_inventory_movement() CASCADE;
CREATE OR REPLACE FUNCTION public.fn_apply_inventory_movement()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  UPDATE public.warehouse_stock
  SET quantity = quantity + NEW.quantity,
      updated_at = NOW()
  WHERE business_id = NEW.business_id
    AND warehouse_id = NEW.warehouse_id
    AND product_id = NEW.product_id
    AND variant_id IS NOT DISTINCT FROM NEW.variant_id;

  IF NOT FOUND THEN
    INSERT INTO public.warehouse_stock (business_id, warehouse_id, product_id, variant_id, quantity)
    VALUES (NEW.business_id, NEW.warehouse_id, NEW.product_id, NEW.variant_id, NEW.quantity);
  END IF;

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