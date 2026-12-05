-- =====================================================================
-- 02_functions.sql — the three required functions of scenario S1 (Part H)
--
--   erp.material_requirements(product_id, quantity)  table function (BR7)
--   erp.order_total(order_id)                         net total of an order (BR4, BR9)
--   erp.customer_open_balance(customer_id)            receivables (BR5)
--
-- All three only read data: they are STABLE, so the planner may call them
-- once per statement for the same arguments. They raise a clear error for
-- an id that does not exist, instead of silently returning 0 or no rows.
-- =====================================================================
SET client_min_messages = warning;
SET search_path = erp, public;

-- ---------------------------------------------------------------------
-- material_requirements: the materials needed to make p_quantity units of
-- a product, using the BOM (BR7: net_quantity × (1 + waste_rate) × quantity,
-- rounded to the 3 decimals of a stock quantity), and how much of each is
-- available (on hand - reserved, summed over the warehouses). shortage > 0
-- means the work order cannot be completed yet.
--   SELECT * FROM erp.material_requirements(9, 40);   -- 40 walnut dining tables
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.material_requirements(p_product_id integer, p_quantity numeric)
RETURNS TABLE (
    material_id        integer,
    material_code      varchar,
    material_name      varchar,
    unit               erp.unit_of_measure,
    required_quantity  numeric,
    available_quantity numeric,
    shortage           numeric
)
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        RAISE EXCEPTION 'quantity must be positive, got %', p_quantity
            USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM erp.product p WHERE p.product_id = p_product_id) THEN
        RAISE EXCEPTION 'product % does not exist', p_product_id
            USING ERRCODE = 'no_data_found';
    END IF;

    RETURN QUERY
    SELECT b.material_id,
           i.item_code,
           i.name,
           i.unit,
           round(b.net_quantity * (1 + b.waste_rate) * p_quantity, 3)  AS required_quantity,
           coalesce(st.available, 0)                                   AS available_quantity,
           greatest(round(b.net_quantity * (1 + b.waste_rate) * p_quantity, 3)
                    - coalesce(st.available, 0), 0)                    AS shortage
    FROM erp.bom_line b
    JOIN erp.item i ON i.item_id = b.material_id
    LEFT JOIN (SELECT s.item_id, sum(s.on_hand - s.reserved) AS available
               FROM erp.stock s GROUP BY s.item_id) st ON st.item_id = b.material_id
    WHERE b.product_id = p_product_id
    ORDER BY i.item_code;
END;
$$;

COMMENT ON FUNCTION erp.material_requirements(integer, numeric) IS
    'Materials needed for a quantity of a product (BOM, waste included, BR7) with available stock and shortage.';

-- ---------------------------------------------------------------------
-- order_total: the net total of a sales order = sum of its line totals
-- (quantity × the unit price stored on the line, BR4). VAT is not
-- included; the invoice adds 20 % (BR9). Trigger 3 keeps
-- sales_order.total_amount equal to this value.
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.order_total(p_order_id integer)
RETURNS numeric
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_total numeric;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM erp.sales_order o WHERE o.order_id = p_order_id) THEN
        RAISE EXCEPTION 'sales order % does not exist', p_order_id
            USING ERRCODE = 'no_data_found';
    END IF;
    SELECT coalesce(sum(l.line_total), 0) INTO v_total
    FROM erp.sales_order_line l
    WHERE l.order_id = p_order_id;
    RETURN v_total;
END;
$$;

COMMENT ON FUNCTION erp.order_total(integer) IS
    'Net total of a sales order: sum of quantity × stored unit price of its lines (no VAT).';

-- ---------------------------------------------------------------------
-- customer_open_balance: what the customer still owes = the totals of its
-- invoices (VAT included) - the payments on them. Used by the credit check
-- of confirm_sales_order (BR5) and shown in v_customer_balance.
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.customer_open_balance(p_customer_id integer)
RETURNS numeric
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_invoiced numeric;
    v_paid     numeric;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM erp.customer c WHERE c.customer_id = p_customer_id) THEN
        RAISE EXCEPTION 'customer % does not exist', p_customer_id
            USING ERRCODE = 'no_data_found';
    END IF;

    SELECT coalesce(sum(i.total), 0) INTO v_invoiced
    FROM erp.invoice i
    JOIN erp.sales_order o ON o.order_id = i.order_id
    WHERE o.customer_id = p_customer_id;

    SELECT coalesce(sum(p.amount), 0) INTO v_paid
    FROM erp.payment p
    JOIN erp.invoice i     ON i.invoice_id = p.invoice_id
    JOIN erp.sales_order o ON o.order_id = i.order_id
    WHERE o.customer_id = p_customer_id;

    RETURN v_invoiced - v_paid;
END;
$$;

COMMENT ON FUNCTION erp.customer_open_balance(integer) IS
    'Open balance of a customer: invoice totals (VAT included) minus payments (BR5).';
