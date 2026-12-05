-- Allow admins to remove pending or cancelled purchase orders safely.
-- Pending orders never change inventory; deleting one restores the product's
-- normal eligibility in public.shortages. Received orders remain protected.

CREATE OR REPLACE FUNCTION public.delete_purchase_order(p_order_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_status text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin'
  ) THEN
    RAISE EXCEPTION 'admin_only';
  END IF;

  SELECT status INTO v_status
  FROM public.purchase_orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'order_not_found';
  END IF;

  IF v_status NOT IN ('ordered', 'cancelled') THEN
    RAISE EXCEPTION 'only_pending_or_cancelled_orders_can_be_deleted';
  END IF;

  DELETE FROM public.purchase_orders WHERE id = p_order_id;
END;
$function$;
