-- Show only products with a positive alert threshold in the shortages view.
-- Inventory remains unchanged; this only removes zero-threshold rows from the shortage list.

CREATE OR REPLACE VIEW public.shortages AS
SELECT
  p.id AS product_id,
  p.name,
  i.quantity_smallest_unit,
  p.min_stock_threshold,
  p.name_en
FROM public.products p
JOIN public.inventory i ON i.product_id = p.id
WHERE p.min_stock_threshold > 0
  AND i.quantity_smallest_unit <= p.min_stock_threshold *
    CASE
      WHEN p.unit_large IS NOT NULL THEN coalesce(p.unit_large_to_medium, 1) * coalesce(p.unit_medium_to_small, 1)
      ELSE coalesce(p.unit_medium_to_small, 1)
    END
  AND NOT EXISTS (
    SELECT 1
    FROM public.purchase_order_items poi
    JOIN public.purchase_orders po ON po.id = poi.order_id
    WHERE poi.product_id = p.id
      AND po.status = 'ordered'
  );
