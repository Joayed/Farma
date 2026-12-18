CREATE OR REPLACE FUNCTION public.delete_sale_transaction(p_sale_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO public
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_sale public.sales%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_inventory public.inventory%ROWTYPE;
  v_invoice public.invoices%ROWTYPE;
  v_small_qty numeric := 0;
  v_old_total numeric := 0;
  v_old_remaining numeric := 0;
  v_new_total numeric := 0;
  v_new_remaining numeric := 0;
  v_debt_reversal numeric := 0;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_sale
  FROM public.sales
  WHERE id = p_sale_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'SALE_NOT_FOUND';
  END IF;

  SELECT * INTO v_product
  FROM public.products
  WHERE id = v_sale.product_id
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'PRODUCT_NOT_FOUND';
  END IF;

  v_small_qty := COALESCE(v_sale.quantity, 0);
  IF v_sale.unit_sold::text = COALESCE(v_product.unit_medium, '') THEN
    v_small_qty := v_sale.quantity * COALESCE(v_product.unit_medium_to_small, 1);
  ELSIF v_sale.unit_sold::text = COALESCE(v_product.unit_large, '') THEN
    v_small_qty := v_sale.quantity
      * COALESCE(v_product.unit_medium_to_small, 1)
      * COALESCE(v_product.unit_large_to_medium, 1);
  END IF;

  SELECT * INTO v_inventory
  FROM public.inventory
  WHERE product_id = v_sale.product_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'INVENTORY_NOT_FOUND';
  END IF;

  IF v_sale.sale_group_id IS NOT NULL THEN
    SELECT * INTO v_invoice
    FROM public.invoices
    WHERE sale_group_id = v_sale.sale_group_id
    FOR UPDATE;

    IF FOUND THEN
      v_old_total := COALESCE(v_invoice.total, 0);
      v_old_remaining := COALESCE(v_invoice.remaining_amount, 0);
      v_new_total := GREATEST(0, v_old_total - COALESCE(v_sale.sale_price, 0));
      v_new_remaining := GREATEST(0, v_new_total - COALESCE(v_invoice.paid_amount, 0));
      v_debt_reversal := GREATEST(0, v_old_remaining - v_new_remaining);

      UPDATE public.invoices
      SET subtotal = GREATEST(0, COALESCE(subtotal, 0) - COALESCE(v_sale.original_sale_price, v_sale.sale_price, 0)),
          total = v_new_total,
          discount_amount = GREATEST(0, COALESCE(discount_amount, 0) - GREATEST(0, COALESCE(v_sale.original_sale_price, v_sale.sale_price, 0) - COALESCE(v_sale.sale_price, 0))),
          remaining_amount = v_new_remaining,
          payment_status = CASE WHEN v_new_remaining = 0 THEN 'paid' WHEN COALESCE(v_invoice.paid_amount, 0) > 0 THEN 'partial' ELSE 'unpaid' END,
          payment_updated_at = now()
      WHERE sale_group_id = v_sale.sale_group_id;
    END IF;
  END IF;

  DELETE FROM public.sales WHERE id = p_sale_id;

  UPDATE public.inventory
  SET quantity_smallest_unit = COALESCE(quantity_smallest_unit, 0) + v_small_qty,
      updated_at = now()
  WHERE product_id = v_sale.product_id;

  IF v_sale.customer_id IS NOT NULL AND v_debt_reversal > 0 THEN
    INSERT INTO public.customer_ledger(customer_id, sale_group_id, amount, entry_type, note, created_by)
    VALUES (v_sale.customer_id, v_sale.sale_group_id, -v_debt_reversal, 'return', 'إرجاع صنف من البيع', v_uid);
  END IF;

  RETURN jsonb_build_object(
    'sale_id', p_sale_id,
    'returned_small_qty', v_small_qty,
    'debt_reversal', v_debt_reversal,
    'sale_group_id', v_sale.sale_group_id
  );
END;
$function$;

GRANT EXECUTE ON FUNCTION public.delete_sale_transaction(uuid) TO authenticated;
