"""Generates the Chen-style ER diagram (attributes listed in the entity boxes).

  python3 docs/er/gen_er.py docs/er/er_v1.dot           -> Milestone 1 version (v1)
  python3 docs/er/gen_er.py docs/er/er_final.dot final  -> final version (matches sql/01_schema.sql)
"""
import sys

FINAL = len(sys.argv) > 2 and sys.argv[2] == "final"

# name: (weak?, [attributes])  attribute markup: "_x_" = key (underlined), "~x~" = partial key (dashed underline -> shown as 'x (partial key)'),
# "{x}" multivalued, "/x" derived
ENT = {
 "DEPARTMENT": (False, ["_department_id_", "name (UK)"]),
 "EMPLOYEE": (False, ["_employee_id_", "first_name, last_name", "email (UK)", "phone", "hire_date", "job_title", "salary  [confidential, BR12]", "is_active"]),
 "WAREHOUSE": (False, ["_warehouse_id_", "code (UK)  IST/ANK/IZM", "name", "city", "address"]),
 "ITEM": (False, ["_item_id_", "item_code (UK)", "name", "unit (pcs, m2, kg, l, m)", "is_active"]),
 "PRODUCT": (False, ["category (CHAIR/TABLE/CABINET)", "list_price"]),
 "MATERIAL": (False, ["material_type", "/ preferred_supplier"]),
 "SUPPLIER": (False, ["_supplier_id_", "supplier_no (UK)", "name", "tax_no (UK)", "city", "phone, email", "is_active"]),
 "CUSTOMER": (False, ["_customer_id_", "customer_no (UK)", "name", "customer_type (COMPANY/INDIVIDUAL)", "tax_no (UK, nullable)", "city", "{ phones }", "email", "credit_limit", "payment_terms_days", "/ open_balance", "is_active"]),
 "SALES_ORDER": (False, ["_order_id_", "order_no (UK)", "order_date", "status (DRAFT..INVOICED, CANCELLED)", "total_amount", "confirmed_at, shipped_at"]),
 "SALES_ORDER_LINE": (True, ["~line_no~", "quantity", "unit_price  [price at time of sale, BR4]", "/ line_total"]),
 "PURCHASE_ORDER": (False, ["_po_id_", "po_no (UK)", "order_date", "expected_date", "status"]),
 "PURCHASE_ORDER_LINE": (True, ["~line_no~", "quantity_ordered", "unit_price", "/ quantity_received  [<= ordered, BR8]"]),
 "GOODS_RECEIPT": (False, ["_receipt_id_", "received_at", "quantity"]),
 "WORK_ORDER": (False, ["_work_order_id_", "wo_no (UK)", "quantity", "status (PLANNED/RELEASED/COMPLETED/CANCELLED)", "planned_start, planned_end", "completed_at"]),
 "INVOICE": (False, ["_invoice_id_", "invoice_no (UK)", "invoice_date", "due_date", "subtotal", "vat_amount  [20 %]", "total  [BR9]", "/ amount_paid"]),
 "INVOICE_LINE": (True, ["~line_no~", "quantity", "unit_price", "line_total"]),
 "PAYMENT": (False, ["_payment_id_", "payment_date", "amount", "method"]),
 "STOCK_MOVEMENT": (False, ["_movement_id_", "moved_at", "movement_type (RECEIPT/ISSUE/TRANSFER_IN/TRANSFER_OUT/", "   ADJUSTMENT/PRODUCTION_IN/PRODUCTION_OUT)", "quantity (signed)", "created_by", "note"]),
 "AUDIT_LOG": (False, ["_audit_id_", "table_name, row_key, column_name", "old_value (jsonb), new_value (jsonb)", "changed_by (current_user)", "changed_at (now())"]),
}

# relationships: name, identifying?, [(entity, card, total?, role)], [rel attributes]
REL = [
 ("WORKS_IN", False, [("EMPLOYEE", "N", True, ""), ("DEPARTMENT", "1", False, "")], []),
 ("MANAGES", False, [("EMPLOYEE", "1", False, "manager"), ("EMPLOYEE", "N", False, "subordinate")], []),
 ("ASSIGNED_TO", False, [("CUSTOMER", "N", True, ""), ("EMPLOYEE", "1", False, "sales rep")], []),
 ("PLACES", False, [("CUSTOMER", "1", False, ""), ("SALES_ORDER", "N", True, "")], []),
 ("TAKES", False, [("EMPLOYEE", "1", False, "sales rep"), ("SALES_ORDER", "N", True, "")], []),
 ("SHIPS_FROM", False, [("SALES_ORDER", "N", True, ""), ("WAREHOUSE", "1", False, "")], []),
 ("SO_HAS_LINE", True, [("SALES_ORDER", "1", False, ""), ("SALES_ORDER_LINE", "N", True, "")], []),
 ("SOLD_ITEM", False, [("SALES_ORDER_LINE", "N", True, ""), ("PRODUCT", "1", False, "")], []),
 ("BOM", False, [("PRODUCT", "M", True, ""), ("MATERIAL", "N", False, "")], ["net_quantity", "waste_rate"]),
 ("OFFERS", False, [("SUPPLIER", "M", False, ""), ("MATERIAL", "N", False, "")], ["unit_price", "lead_time_days", "is_preferred"]),
 ("STOCKED_IN", False, [("ITEM", "M", False, ""), ("WAREHOUSE", "N", False, "")], ["on_hand", "reserved", "reorder_point"]),
 ("ORDERED_FROM", False, [("PURCHASE_ORDER", "N", True, ""), ("SUPPLIER", "1", False, "")], []),
 ("DELIVER_TO", False, [("PURCHASE_ORDER", "N", True, ""), ("WAREHOUSE", "1", False, "")], []),
 ("BUYS", False, [("EMPLOYEE", "1", False, "purchasing officer"), ("PURCHASE_ORDER", "N", True, "")], []),
 ("PO_HAS_LINE", True, [("PURCHASE_ORDER", "1", False, ""), ("PURCHASE_ORDER_LINE", "N", True, "")], []),
 ("ORDERED_ITEM", False, [("PURCHASE_ORDER_LINE", "N", True, ""), ("MATERIAL", "1", False, "")], []),
 ("RECEIVED_IN", False, [("PURCHASE_ORDER_LINE", "1", False, ""), ("GOODS_RECEIPT", "N", True, "")], []),
 ("PRODUCES", False, [("WORK_ORDER", "N", True, ""), ("PRODUCT", "1", False, "")], []),
 ("PRODUCED_AT", False, [("WORK_ORDER", "N", True, ""), ("WAREHOUSE", "1", False, "")], []),
 ("PLANS", False, [("EMPLOYEE", "1", False, "planner"), ("WORK_ORDER", "N", True, "")], []),
 ("BILLED_BY", False, [("SALES_ORDER", "1", False, ""), ("INVOICE", "1", True, "")], []),
 ("INV_HAS_LINE", True, [("INVOICE", "1", True, ""), ("INVOICE_LINE", "N", True, "")], []),
 ("BILLS_LINE", False, [("INVOICE_LINE", "1", True, ""), ("SALES_ORDER_LINE", "1", False, "")], []),
 ("PAYS", False, [("PAYMENT", "N", True, ""), ("INVOICE", "1", False, "")], []),
 ("MOVES", False, [("STOCK_MOVEMENT", "N", True, ""), ("ITEM", "1", False, "")], []),
 ("MOVED_AT", False, [("STOCK_MOVEMENT", "N", True, ""), ("WAREHOUSE", "1", False, "")], []),
 ("SHIPMENT", False, [("SALES_ORDER", "1", False, ""), ("STOCK_MOVEMENT", "N", False, "ISSUE")], []),
 ("RECEIPT_POST", False, [("GOODS_RECEIPT", "1", True, ""), ("STOCK_MOVEMENT", "1", False, "RECEIPT")], []),
 ("PRODUCTION", False, [("WORK_ORDER", "1", False, ""), ("STOCK_MOVEMENT", "N", False, "PRODUCTION_IN/OUT")], []),
]

if FINAL:
    # What changed between ER v1 (M1) and the schema that was built (M2/Final).
    ENT["DEPARTMENT"] = (False, ["_department_id_", "code (UK)", "name (UK)"])
    ENT["EMPLOYEE"] = (False, ["_employee_id_", "employee_no (UK)", "first_name, last_name", "email (UK)  [login = local part]", "phone", "hire_date", "job_title", "salary  [confidential, BR12]", "is_active"])
    ENT["WAREHOUSE"] = (False, ["_warehouse_id_", "code (UK)  IST/ANK/IZM", "name (UK)", "city", "address"])
    ENT["ITEM"] = (False, ["_item_id_", "item_code (UK)", "item_type (PRODUCT/MATERIAL)  [ISA discriminator]", "name", "unit (pcs, m2, kg, l, m)", "is_active"])
    ENT["CUSTOMER"] = (False, ["_customer_id_", "customer_no (UK)", "name", "customer_type (COMPANY/INDIVIDUAL)", "tax_no (UK, nullable)", "city, address", "{ phones }", "email", "credit_limit", "payment_terms_days", "created_at", "/ open_balance", "is_active"])
    ENT["SALES_ORDER"] = (False, ["_order_id_", "order_no (UK)", "order_date", "status (DRAFT/CONFIRMED/SHIPPED/INVOICED/CANCELLED)", "total_amount  [= sum of lines]", "confirmed_at, shipped_at, cancelled_at", "note"])
    ENT["INVOICE"] = (False, ["_invoice_id_", "invoice_no (UK)", "invoice_date", "due_date", "subtotal", "vat_rate, vat_amount  [20 %]", "total  [BR9]", "/ amount_paid"])
    ENT["PAYMENT"] = (False, ["_payment_id_", "payment_date", "amount", "method (BANK_TRANSFER/CARD/CASH/CHEQUE)", "reference (UK)"])
    ENT["STOCK_MOVEMENT"] = (False, ["_movement_id_", "moved_at", "movement_type (RECEIPT/ISSUE/TRANSFER_IN/TRANSFER_OUT/", "   ADJUSTMENT/PRODUCTION_IN/PRODUCTION_OUT)", "quantity (signed)", "transfer_ref  [pairs the two transfer legs]", "created_by", "note"])
    ENT["AUDIT_LOG"] = (False, ["_audit_id_", "table_name, row_key (jsonb), operation", "column_name", "old_value (jsonb), new_value (jsonb)", "changed_by (current_user)", "changed_at (now())"])
    REL.append(("RECEIVES", False, [("EMPLOYEE", "1", False, "receiver"), ("GOODS_RECEIPT", "N", True, "")], []))

def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")

def attr_html(a):
    if a.startswith("_") and a.endswith("_"):
        return "<U>" + esc(a[1:-1]) + "</U>  (PK)"
    if a.startswith("~") and a.endswith("~"):
        return "<U>" + esc(a[1:-1]) + "</U>  (partial key)"
    return esc(a)

out = []
w = out.append
w(f"// ER diagram {'final' if FINAL else 'v1'} — S1 Furniture ERP (Çınar Furniture Works), schema erp")
w("// Generated notation (Chen-style):")
w("//   rectangle = entity, double rectangle = weak entity, diamond = relationship,")
w("//   double diamond = identifying relationship, ellipse = relationship attribute,")
w("//   double line = total participation, single line = partial participation,")
w("//   1 / N / M = cardinality, triangle ISA = specialization (d = disjoint, double line = total).")
w("//   In entity boxes: underlined = key, (partial key) = discriminator of a weak entity,")
w("//   { } = multivalued attribute, / = derived attribute, (UK) = alternate candidate key.")
w("// Render: dot -Tpdf docs/er/er_final.dot -o docs/er/er_final.pdf (v1: er_v1.dot -> docs/ER_v1.pdf)" if FINAL else "// Render: dot -Tpdf docs/er/er_v1.dot -o docs/ER_v1.pdf")
w("graph ER {")
w('  graph [rankdir=TB, splines=true, overlap=false, nodesep=0.35, ranksep=0.55, fontname="Helvetica", fontsize=22, labelloc=t,')
w('         label=<<B>Çınar Furniture Works — ER diagram ' + ("(final)" if FINAL else "v1") + '</B><BR/><FONT POINT-SIZE="13">Scenario S1 Furniture ERP · schema erp · CMPE351 Project 03 · ' + ("Final" if FINAL else "Milestone 1") + '</FONT>>];')
w('  node [fontname="Helvetica", fontsize=11];')
w('  edge [fontname="Helvetica", fontsize=12, fontcolor="#b00000"];')
for name, (weak, attrs) in ENT.items():
    rows = "".join(f'<TR><TD ALIGN="LEFT" BALIGN="LEFT">{attr_html(a)}</TD></TR>' for a in attrs)
    border = 'BORDER="3" STYLE="ROUNDED"' if False else ""
    tbl = (f'<TABLE BORDER="0" CELLBORDER="0" CELLSPACING="0" CELLPADDING="2">'
           f'<TR><TD BGCOLOR="{"#fde2c8" if weak else "#d9e8fb"}"><B>{name}</B>{"  (weak)" if weak else ""}</TD></TR>'
           f'<HR/>{rows}</TABLE>')
    w(f'  {name} [shape=box, style=filled, fillcolor=white, peripheries={2 if weak else 1}, margin=0.05, label=<{tbl}>];')

# specialization
w('  ISA_ITEM [shape=triangle, orientation=90, label="ISA\\nd", fontsize=11, style=filled, fillcolor="#eeeeee", width=0.8, height=0.8];')
w('  ITEM -- ISA_ITEM [color="black:invis:black", penwidth=1.2, label="total"];')
w('  ISA_ITEM -- PRODUCT;')
w('  ISA_ITEM -- MATERIAL;')

for rname, ident, ends, rattrs in REL:
    w(f'  R_{rname} [shape=diamond, style=filled, fillcolor="#fff6bf", peripheries={2 if ident else 1}, label="{rname}", fontsize=10];')
    for i, (ent, card, total, role) in enumerate(ends):
        lab = card + (f" ({role})" if role else "")
        style = 'color="black:invis:black", penwidth=1.2' if total else 'color=black'
        if i == 0 or ends[0][0] == ent:
            w(f'  {ent} -- R_{rname} [{style}, label="{lab}"];')
        else:
            w(f'  R_{rname} -- {ent} [{style}, label="{lab}"];')
    for a in rattrs:
        aid = f"A_{rname}_{a}"
        w(f'  {aid} [shape=ellipse, label="{a}", fontsize=10, style=filled, fillcolor="#f2f2f2"];')
        w(f'  R_{rname} -- {aid} [style=dashed, color="#666666"];')

w('  NOTE [shape=note, fontsize=10, style=filled, fillcolor="#ffffee", label=<' +
  '<B>Legend</B><BR ALIGN="LEFT"/>' +
  'double box = weak entity; double diamond = identifying relationship<BR ALIGN="LEFT"/>' +
  'double line = total participation; single line = partial<BR ALIGN="LEFT"/>' +
  '1 / N / M = cardinality (red); ISA d = disjoint specialization<BR ALIGN="LEFT"/>' +
  '<U>underlined</U> = key; (UK) = alternate key; { } = multivalued; / = derived<BR ALIGN="LEFT"/>' +
  'AUDIT_LOG is written by triggers for any audited table (BR11),<BR ALIGN="LEFT"/>so it has no FK relationship.<BR ALIGN="LEFT"/>>];')
w("}")
open(sys.argv[1], "w").write("\n".join(out) + "\n")
