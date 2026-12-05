#!/usr/bin/env python3
"""Deterministic seed generator for the Çınar Furniture Works ERP (scenario S1).

    python3 seed/generate_seed.py            # writes sql/06_seed.sql

The output is committed, so build.sh does not need Python. The generator uses a
fixed random seed (RANDOM_SEED), so every run produces the same file byte for
byte (check: run it twice and `git diff` shows nothing).

Contents:
  * generate_seed.py  master data, stock rows, opening balances, output file
  * simulation.py     the 2026 business year day by day: sales orders, stock
                      reservations, shipments, transfers, work orders, MRP
                      purchasing with partial receipts
  * finance.py        credit check (BR5), invoices, payments
  * history.py        month-end cycle counts, audit trail of the 1 July price
                      change and salary raises, December hotel-project plans
  * check_seed.sql    checks the loaded data (volumes, BR consistency)
"""
from __future__ import annotations

import random
from datetime import date
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path

import master_data as md
from finance import Finance
from history import History
from simulation import Operations, SIM_END

RANDOM_SEED = 351
OUT = Path(__file__).resolve().parent.parent / "sql" / "06_seed.sql"
OPENING_TS = "2026-01-01 08:00:00+03"


# ------------------------------------------------------------------ helpers
def q(value) -> str:
    """SQL literal."""
    if value is None:
        return "NULL"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, Decimal)):
        return str(value)
    if isinstance(value, float):
        return str(Decimal(str(value)))
    if isinstance(value, date):
        return f"'{value.isoformat()}'"
    return "'" + str(value).replace("'", "''") + "'"


def money(x) -> Decimal:
    return Decimal(str(x)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


def qty(x) -> Decimal:
    return Decimal(str(x)).quantize(Decimal("0.001"), rounding=ROUND_HALF_UP)


def ascii_slug(s: str) -> str:
    table = str.maketrans("çğıöşüÇĞİÖŞÜ", "cgiosuCGIOSU")
    return "".join(ch for ch in s.translate(table).lower() if ch.isalnum())


class Seed(History, Finance, Operations):
    def __init__(self) -> None:
        self.rng = random.Random(RANDOM_SEED)
        self.blocks: list[tuple[str, str, list[str], list[str]]] = []  # title, table, cols, rows
        # id maps
        self.dept_id: dict[str, int] = {}
        self.emp_id: dict[str, int] = {}
        self.wh_id: dict[str, int] = {}
        self.item_id: dict[str, int] = {}
        self.supplier_id: dict[str, int] = {}
        self.customer: list[dict] = []
        self.offers: dict[str, list[dict]] = {}     # material code -> offers
        self.stock: dict[tuple[str, str], Decimal] = {}   # (item code, wh) -> on hand
        self.reorder: dict[tuple[str, str], Decimal] = {}
        self.movement_rows: list[str] = []
        self.used_tax_numbers: set[str] = set()

    # -------------------------------------------------------------- output
    def add(self, title: str, table: str, cols: list[str], rows: list[list]) -> None:
        self.blocks.append((title, table, cols, [", ".join(q(v) for v in r) for r in rows]))

    def phone(self, city: str, mobile: bool = False) -> str:
        prefix = self.rng.choice(md.MOBILE_PREFIXES) if mobile else self.rng.choice(md.AREA_CODES[city])
        n = self.rng.randrange(2000000, 9999999)
        s = f"{n:07d}"
        return f"{prefix} {s[:3]} {s[3:5]} {s[5:]}"

    def tax_no(self, digits: int) -> str:
        while True:
            first = self.rng.randrange(1, 10)
            rest = "".join(str(self.rng.randrange(10)) for _ in range(digits - 1))
            t = f"{first}{rest}"
            if t not in self.used_tax_numbers:
                self.used_tax_numbers.add(t)
                return t

    # -------------------------------------------------------- master data
    def organisation(self) -> None:
        rows = []
        for i, (code, name) in enumerate(md.DEPARTMENTS, start=1):
            self.dept_id[code] = i
            rows.append([i, code, name])
        self.add("Departments", "department", ["department_id", "code", "name"], rows)

        rows = []
        for i, (no, first, last, dept, title, hired, salary, mgr) in enumerate(md.EMPLOYEES, start=1):
            self.emp_id[no] = i
        for no, first, last, dept, title, hired, salary, mgr in md.EMPLOYEES:
            email = f"{ascii_slug(first)}.{ascii_slug(last)}@cinarmobilya.com.tr"
            rows.append([self.emp_id[no], no, first, last, email, self.phone("Istanbul", mobile=True),
                         self.dept_id[dept], self.emp_id[mgr] if mgr else None, title,
                         date.fromisoformat(hired), money(salary), True])
        self.add("Employees (salary is confidential, BR12)", "employee",
                 ["employee_id", "employee_no", "first_name", "last_name", "email", "phone",
                  "department_id", "manager_id", "job_title", "hire_date", "salary", "is_active"], rows)

        rows = []
        for i, (code, name, city, addr) in enumerate(md.WAREHOUSES, start=1):
            self.wh_id[code] = i
            rows.append([i, code, name, city, addr])
        self.add("Warehouses", "warehouse", ["warehouse_id", "code", "name", "city", "address"], rows)

    def items(self) -> None:
        item_rows, product_rows, material_rows = [], [], []
        next_id = 1
        for code, name, cat, price in md.PRODUCTS:
            self.item_id[code] = next_id
            item_rows.append([next_id, code, "PRODUCT", name, "pcs", True])
            product_rows.append([next_id, cat, money(price)])
            next_id += 1
        for code, name, unit, mtype, price, rop in md.MATERIALS:
            self.item_id[code] = next_id
            item_rows.append([next_id, code, "MATERIAL", name, unit, True])
            material_rows.append([next_id, mtype])
            next_id += 1
        self.add("Items (supertype)", "item", ["item_id", "item_code", "item_type", "name", "unit", "is_active"], item_rows)
        self.add("Products (subtype; current list prices)", "product", ["product_id", "category", "list_price"], product_rows)
        self.add("Materials (subtype)", "material", ["material_id", "material_type"], material_rows)

        mtype = {m[0]: m[3] for m in md.MATERIALS}
        rows = []
        for p, lines in md.BOM.items():
            for m, net in lines:
                rows.append([self.item_id[p], self.item_id[m], qty(net), Decimal(str(md.WASTE[mtype[m]])).quantize(Decimal("0.001"))])
        self.add("Bill of materials (M:N product–material)", "bom_line",
                 ["product_id", "material_id", "net_quantity", "waste_rate"], rows)

    def suppliers(self) -> None:
        rows = []
        for i, (no, name, city, _types) in enumerate(md.SUPPLIERS, start=1):
            self.supplier_id[no] = i
            domain = ascii_slug(name.split()[0]) + ascii_slug(name.split()[1])
            rows.append([i, no, name, self.tax_no(10), city, self.phone(city), f"satis@{domain}.com.tr", True])
        self.add("Suppliers", "supplier",
                 ["supplier_id", "supplier_no", "name", "tax_no", "city", "phone", "email", "is_active"], rows)

        rows = []
        by_type: dict[str, list[str]] = {}
        for no, _n, _c, types in md.SUPPLIERS:
            for t in types:
                by_type.setdefault(t, []).append(no)
        for code, _name, _unit, mtype, ref_price, _rop in md.MATERIALS:
            cands = by_type[mtype]
            k = min(len(cands), 3 if self.rng.random() < 0.35 else 2)
            chosen = sorted(self.rng.sample(cands, k))
            offers = []
            for s in chosen:
                factor = self.rng.uniform(0.92, 1.12)
                lead = max(1, md.LEAD_TIME[s] + self.rng.randint(-2, 3))
                offers.append({"supplier": s, "price": money(ref_price * factor), "lead": lead, "preferred": False})
            # preferred = best price/lead-time trade-off, which is not always the cheapest
            best = min(offers, key=lambda o: float(o["price"]) * (1 + o["lead"] / 60))
            best["preferred"] = True
            self.offers[code] = offers
            for o in offers:
                rows.append([self.supplier_id[o["supplier"]], self.item_id[code], o["price"], o["lead"], o["preferred"]])
        # the wholesaler: every material of a few simple products, never preferred
        wanted = sorted({m for p in md.WHOLESALER_PRODUCTS for m, _net in md.BOM[p]})
        ref = {m[0]: m[4] for m in md.MATERIALS}
        for code in wanted:
            o = {"supplier": md.WHOLESALER, "price": money(ref[code] * self.rng.uniform(1.14, 1.22)),
                 "lead": md.LEAD_TIME[md.WHOLESALER], "preferred": False}
            self.offers[code].append(o)
            rows.append([self.supplier_id[md.WHOLESALER], self.item_id[code], o["price"], o["lead"], False])
        self.add("Supplier offers (M:N supplier–material; one preferred per material)", "supplier_offer",
                 ["supplier_id", "material_id", "unit_price", "lead_time_days", "is_preferred"], rows)

    def customers(self) -> None:
        rows, phones = [], []
        cid = 0
        n_companies = len(md.COMPANIES)
        for idx, (name, city, addr, limit, terms) in enumerate(md.COMPANIES):
            cid += 1
            new = idx >= n_companies - md.NEW_COMPANIES_WITHOUT_ORDERS
            created = date(2026, 12, self.rng.randint(1, 20)) if new else date(2025, self.rng.randint(1, 12), self.rng.randint(1, 28))
            rep = self.rng.choice(md.REP_BY_CITY[city])
            email = "info@" + ascii_slug(" ".join(name.split()[:2])) + ".com.tr"
            c = {"id": cid, "no": f"C-{cid:03d}", "type": "COMPANY", "name": name, "city": city,
                 "limit": money(limit), "terms": terms, "rep": rep, "created": created, "new": new}
            self.customer.append(c)
            rows.append([cid, c["no"], "COMPANY", name, self.tax_no(10), city, addr, email, c["limit"], terms,
                         self.emp_id[rep], created, True])
            n_ph = self.rng.choice([1, 2, 2, 3])
            for j in range(n_ph):
                phones.append([cid, self.phone(city, mobile=(j > 0)), j == 0])
        city_weights = [24, 14, 12, 7, 7, 4, 5, 4, 3, 4, 5, 3]
        for _ in range(md.N_INDIVIDUALS):
            cid += 1
            first = self.rng.choice(md.FIRST_NAMES)
            last = self.rng.choice(md.LAST_NAMES)
            city = self.rng.choices(md.CUSTOMER_CITIES, weights=city_weights)[0]
            district = self.rng.choice(md.DISTRICTS[city])
            street = self.rng.choice(["Atatürk Cad.", "Cumhuriyet Cad.", "İnönü Sok.", "Gül Sok.", "Lale Sok.",
                                      "Bahar Cad.", "Çamlık Sok.", "Okul Sok.", "Menekşe Sok.", "Barış Cad."])
            addr = f"{street} No:{self.rng.randint(1, 180)} D:{self.rng.randint(1, 24)}, {district}"
            limit = money(self.rng.choice([60000, 80000, 100000, 120000, 150000]))
            rep = self.rng.choice(md.REP_BY_CITY[city])
            created = date(2025, self.rng.randint(1, 12), self.rng.randint(1, 28))
            email = f"{ascii_slug(first)}.{ascii_slug(last)}{self.rng.randint(10, 99)}@mail.example"
            c = {"id": cid, "no": f"C-{cid:03d}", "type": "INDIVIDUAL", "name": f"{first} {last}", "city": city,
                 "limit": limit, "terms": 0, "rep": rep, "created": created, "new": False}
            self.customer.append(c)
            rows.append([cid, c["no"], "INDIVIDUAL", c["name"], self.tax_no(11), city, addr, email, limit, 0,
                         self.emp_id[rep], created, True])
            phones.append([cid, self.phone(city, mobile=True), True])
            if self.rng.random() < 0.3:
                phones.append([cid, self.phone(city), False])
        self.add("Customers (companies and individuals in 12 cities)", "customer",
                 ["customer_id", "customer_no", "customer_type", "name", "tax_no", "city", "address", "email",
                  "credit_limit", "payment_terms_days", "sales_rep_id", "created_at", "is_active"], rows)
        self.add("Customer phones (multivalued attribute, 1NF)", "customer_phone",
                 ["customer_id", "phone", "is_primary"], phones)

    # ------------------------------------------------- stock and opening
    def stock_rows(self) -> None:
        """One stock row per item and warehouse. Materials are kept at the
        Istanbul factory warehouse (production happens there, AS-8); finished
        products are kept in all three warehouses."""
        rows = []
        for code, *_ in md.PRODUCTS:
            for wh in ("IST", "ANK", "IZM"):
                rop = Decimal(self.rng.choice([4, 6, 8, 10])) if wh == "IST" else Decimal(self.rng.choice([2, 3, 4, 5]))
                self.reorder[(code, wh)] = rop
                self.stock[(code, wh)] = Decimal(0)
                rows.append([self.item_id[code], self.wh_id[wh], Decimal(0), Decimal(0), rop])
        for code, _n, _u, _t, _p, rop in md.MATERIALS:
            for wh in ("IST", "ANK", "IZM"):
                r = qty(rop) if wh == "IST" else Decimal(0)
                self.reorder[(code, wh)] = r
                self.stock[(code, wh)] = Decimal(0)
                rows.append([self.item_id[code], self.wh_id[wh], Decimal(0), Decimal(0), r])
        self.add("Stock rows (balances start at 0 and are built from the ledger)", "stock",
                 ["item_id", "warehouse_id", "on_hand", "reserved", "reorder_point"], rows)

    def move(self, item: str, wh: str, mtype: str, quantity: Decimal, ts: str, created_by: str, *,
             sales_order_id=None, receipt_id=None, work_order_id=None, transfer_ref=None, note=None) -> None:
        new = self.stock[(item, wh)] + quantity
        if new < 0:
            raise ValueError(f"negative stock for {item} in {wh} at {ts}: {new}")
        self.stock[(item, wh)] = new
        self.movement_rows.append(", ".join(q(v) for v in [
            self.item_id[item], self.wh_id[wh], mtype, qty(quantity), ts, created_by,
            sales_order_id, receipt_id, work_order_id, transfer_ref, note]))

    def opening_balances(self) -> None:
        note = "Opening balance 1 January 2026 (stock count of 31 December 2025)"
        for code, *_ in md.PRODUCTS:
            for wh, rng in (("IST", (12, 30)), ("ANK", (6, 16)), ("IZM", (6, 16))):
                self.move(code, wh, "ADJUSTMENT", Decimal(self.rng.randint(*rng)), OPENING_TS, "erp_admin", note=note)
        for code, _n, unit, _t, _p, rop in md.MATERIALS:
            factor = self.rng.uniform(1.8, 3.2)
            amount = rop * factor
            amount = Decimal(round(amount)) if unit in ("pcs", "set") else qty(amount)
            if amount > 0:
                self.move(code, "IST", "ADJUSTMENT", amount, OPENING_TS, "erp_admin", note=note)

    # ----------------------------------------------------------- write file
    def write(self) -> None:
        out = [
            "-- =====================================================================",
            "-- 06_seed.sql — GENERATED by seed/generate_seed.py — do not edit by hand",
            f"-- Deterministic (random seed {RANDOM_SEED}): re-running the generator gives the same file.",
            "-- Scenario S1 Furniture ERP · data for 1 January – 31 December 2026",
            "-- All people, companies, tax numbers and phone numbers are fictional.",
            "-- =====================================================================",
            "SET client_min_messages = warning;",
            "SET search_path = erp, public;",
            "BEGIN;",
            "",
        ]
        for title, table, cols, rows in self.blocks:
            out.append(f"-- {title}: {len(rows)} rows")
            out.append(f"INSERT INTO erp.{table} ({', '.join(cols)}) VALUES")
            out.append(",\n".join(f"  ({r})" for r in rows) + ";")
            out.append("")
        if self.movement_rows:
            out.append(f"-- Stock-movement ledger in chronological order: {len(self.movement_rows)} rows")
            out.append("INSERT INTO erp.stock_movement (item_id, warehouse_id, movement_type, quantity, moved_at, "
                       "created_by, sales_order_id, receipt_id, work_order_id, transfer_ref, note) VALUES")
            out.append(",\n".join(f"  ({r})" for r in self.movement_rows) + ";")
            out.append("")
        out += [
            "-- Order totals = sum of the lines (query 8 must return 0 rows). Idempotent:",
            "-- when trigger 3 already kept the totals, this changes nothing.",
            "UPDATE erp.sales_order o SET total_amount = l.total",
            "FROM (SELECT order_id, sum(line_total) AS total FROM erp.sales_order_line GROUP BY order_id) l",
            "WHERE o.order_id = l.order_id AND o.total_amount <> l.total;",
            "",
            "-- Balances = sum of the ledger (BR6). Idempotent: when trigger 1 already",
            "-- maintained stock during the inserts above, this changes nothing.",
            "UPDATE erp.stock s SET on_hand = m.total",
            "FROM (SELECT item_id, warehouse_id, sum(quantity) AS total",
            "      FROM erp.stock_movement GROUP BY item_id, warehouse_id) m",
            "WHERE s.item_id = m.item_id AND s.warehouse_id = m.warehouse_id AND s.on_hand <> m.total;",
            "",
            "-- Reservations = lines of the CONFIRMED (not yet shipped) orders (BR2)",
            "UPDATE erp.stock s SET reserved = r.total",
            "FROM (SELECT l.product_id, o.warehouse_id, sum(l.quantity) AS total",
            "      FROM erp.sales_order o JOIN erp.sales_order_line l USING (order_id)",
            "      WHERE o.status = 'CONFIRMED' GROUP BY l.product_id, o.warehouse_id) r",
            "WHERE s.item_id = r.product_id AND s.warehouse_id = r.warehouse_id AND s.reserved <> r.total;",
            "",
            "-- Identity sequences continue after the explicit ids used above",
        ]
        for table, col in [("department", "department_id"), ("employee", "employee_id"), ("warehouse", "warehouse_id"),
                           ("item", "item_id"), ("supplier", "supplier_id"), ("customer", "customer_id"),
                           ("sales_order", "order_id"), ("purchase_order", "po_id"),
                           ("purchase_order_line", "po_line_id"), ("goods_receipt", "receipt_id"),
                           ("work_order", "work_order_id"), ("stock_movement", "movement_id"),
                           ("invoice", "invoice_id"), ("payment", "payment_id"), ("audit_log", "audit_id")]:
            out.append(f"SELECT setval(pg_get_serial_sequence('erp.{table}', '{col}'), "
                       f"(SELECT coalesce(max({col}), 0) + 1 FROM erp.{table}), false);")
        out += ["", "COMMIT;", ""]
        OUT.write_text("\n".join(out), encoding="utf-8")

    def run(self) -> None:
        self.organisation()
        self.items()
        self.suppliers()
        self.customers()
        self.stock_rows()
        self.opening_balances()
        self.simulate()
        self.operations_blocks()
        self.finance_blocks()
        self.audit_rows()
        self.write()


if __name__ == "__main__":
    Seed().run()
    print(f"wrote {OUT}")
