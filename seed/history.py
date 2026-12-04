"""Events of 2026 that are not daily routine (part 3 of the seed).

* Month-end cycle counts: stock differences are booked as ADJUSTMENT
  movements with a note that says why (BR6; the schema requires the note).
* 1 July 2026: new list prices for some products and the mid-year salary
  raise. The rows inserted into product/employee already hold the current
  values, so the history of these changes exists only in erp.audit_log, in the
  same format that the audit trigger (BR11) writes.
* December 2026: two large work orders for a hotel project are planned for
  the middle of December; their materials are not all in stock yet (query 9).
"""
from __future__ import annotations

import json
from datetime import date
from decimal import Decimal

import master_data as md

MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
          "October", "November", "December"]
# Promotions after the July raise: employee_no -> (date, old salary)
PROMOTIONS = {"E-008": ("2026-10-01 10:30:00+03", 52000), "E-020": ("2026-09-01 10:15:00+03", 54000)}
HOTEL_PROJECT = [("P-TB-002", 40), ("P-SF-001", 30), ("P-BD-001", 30)]
HOTEL_PROJECT_DAY = date(2026, 12, 1)


class History:
    """Mixin for Seed: cycle counts, audit trail, December plans."""

    def is_month_end(self, d: date) -> bool:
        nxt = self.wd(d, 1)
        return nxt.month != d.month

    def cycle_count(self, d: date) -> None:
        month = MONTHS[d.month - 1]
        who = self.login["E-009"]                 # warehouse manager
        for _ in range(self.rng.choice([2, 3])):
            if self.rng.random() < 0.6:
                code = self.rng.choice([p[0] for p in md.PRODUCTS])
                wh = self.rng.choice(["IST", "ANK", "IZM"])
                n = Decimal(self.rng.choice([1, 1, 2]))
                if self.rng.random() < 0.7 and self.available(code, wh) >= n:
                    note = f"Cycle count {month} 2026: {n} pcs damaged in handling, written off"
                    q = -n
                else:
                    note = f"Cycle count {month} 2026: {n} pcs found (receipt booked short earlier)"
                    q = n
            else:
                code, _n, unit, *_ = self.rng.choice(md.MATERIALS)
                wh = "IST"
                on_hand = self.stock[(code, wh)]
                if on_hand <= 0:
                    continue
                diff = on_hand * Decimal(str(self.rng.uniform(0.005, 0.02)))
                diff = diff.to_integral_value() if unit in ("pcs", "set") else diff.quantize(Decimal("0.001"))
                if diff <= 0:
                    continue
                q = -diff if self.rng.random() < 0.75 else diff
                note = f"Cycle count {month} 2026: physical count differs from the book (scrap, measuring)"
            self.move(code, wh, "ADJUSTMENT", q, self.tick(d, 20, 40), who, note=note)

    def december_plans(self, d: date) -> None:
        if d != HOTEL_PROJECT_DAY:
            return
        for code, q in HOTEL_PROJECT:
            # starts on 14 December; released by the planner when the materials are in
            self.add_work_order(code, Decimal(q), d, start_in=9, hold=True)

    def audit_rows(self) -> None:
        rows = []
        ts = md.PRICE_CHANGE_DATE
        for code, old in md.PRICE_CHANGES.items():
            rows.append(["product", json.dumps({"product_id": self.item_id[code]}), "U", "list_price",
                         num(old), num(self.list_price[code]),
                         self.login["E-002"], ts])
        # mid-year salary raise on 1 July (11-14 %), entered by HR
        raise_ts = "2026-07-01 11:00:00+03"
        current = {no: Decimal(salary) for no, _f, _l, _d, _t, _h, salary, _m in md.EMPLOYEES}
        for no, *_ in md.EMPLOYEES:
            new = current[no]
            if no in PROMOTIONS:
                new = Decimal(PROMOTIONS[no][1])          # salary before the promotion
            old = (new / Decimal(str(self.rng.choice([1.11, 1.12, 1.13, 1.14]))) / 100).to_integral_value() * 100
            rows.append(["employee", json.dumps({"employee_id": self.emp_id[no]}), "U", "salary",
                         num(old), num(new), self.login["E-025"], raise_ts])
        for no, (pts, before) in sorted(PROMOTIONS.items(), key=lambda kv: kv[1][0]):
            rows.append(["employee", json.dumps({"employee_id": self.emp_id[no]}), "U", "salary",
                         num(before), num(current[no]), self.login["E-025"], pts])
        rows.sort(key=lambda r: r[7])
        self.add("Audit trail of 2026 (BR11): list prices changed on 1 July, salary raises and promotions",
                 "audit_log", ["table_name", "row_key", "operation", "column_name", "old_value", "new_value",
                               "changed_by", "changed_at"], rows)



def num(x) -> str:
    """A jsonb number with two decimals, as to_jsonb(numeric(12,2)) gives it."""
    return f"{Decimal(x):.2f}"
