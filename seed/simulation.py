"""Day-by-day simulation of the 2026 business year (part 2 of the seed).

Used by generate_seed.py (class Seed inherits from Operations). Every working
day of 2026 (up to SIM_END, 31 December) runs these steps in this
order, with a clock that only moves forward, so the stock-movement ledger is
chronological and never makes a balance negative (BR1, BR6):

    1. goods receipts of purchase-order lines that arrive today   (BR8)
    2. transfers that arrive at Ankara / Izmir today
    3. work orders: release the ones that start today, complete the ones
       that are due and whose materials are available             (BR7)
    4. confirm DRAFT orders when stock is available               (BR2)
    5. ship confirmed orders whose shipping day has come
    6. take today's new orders (DRAFT)
    7. replenish Ankara / Izmir from Istanbul (transfer out)
    8. plan work orders for products that run short (production planner)
    9. purchasing run (MRP): order materials that run short

Prices: an order line stores the list price of its order date (BR4); products
in PRICE_CHANGES had their old price before the 1 July 2026 price change.
"""
from __future__ import annotations

import math
import uuid
from datetime import date, timedelta
from decimal import Decimal, ROUND_CEILING, ROUND_HALF_UP

import master_data as md

SIM_START = date(2026, 1, 2)
SIM_END = date(2026, 12, 31)           # the data covers 1 January - 31 December 2026 (Part D)
PRICE_CHANGE_DAY = date(2026, 7, 1)
# Official holidays in Türkiye in 2026 (and 1 January 2027) (no business on these days)
HOLIDAYS = {date(2026, 1, 1), date(2026, 3, 20), date(2026, 4, 23), date(2026, 5, 1), date(2026, 5, 19),
            date(2026, 5, 27), date(2026, 5, 28), date(2026, 5, 29), date(2026, 7, 15), date(2026, 10, 29), date(2027, 1, 1)}
ORDERS_PER_DAY = 1.85
MONTH_FACTOR = {1: 0.75, 2: 0.8, 3: 1.0, 4: 1.1, 5: 1.15, 6: 1.1, 7: 0.9, 8: 0.8, 9: 1.2, 10: 1.25, 11: 1.15, 12: 1.0}

# Demand profile per customer segment and product category
SEGMENT_KEYWORDS = [
    ("HOTEL", ("Otel", "Pansiyon", "Tatil", "Dağ Evleri", "Taş Evler", "Yurt")),
    ("HORECA", ("Kafe", "Kahve", "Restoran", "Pastane", "Kafeterya", "Yat Kulübü")),
    ("OFFICE", ("Ofis", "Plaza", "Kamu", "Okul", "Liman", "Kültür")),
    ("RETAIL", ("Mobilya", "Dekorasyon")),
]
CATEGORY_WEIGHT = {
    "HOTEL":      {"CHAIR": 3, "TABLE": 3, "CABINET": 4, "SHELF": 1, "BED": 5, "SOFA": 3},
    "HORECA":     {"CHAIR": 8, "TABLE": 6, "CABINET": 0.5, "SHELF": 1, "BED": 0, "SOFA": 1},
    "OFFICE":     {"CHAIR": 6, "TABLE": 5, "CABINET": 2, "SHELF": 3, "BED": 0, "SOFA": 1},
    "RETAIL":     {"CHAIR": 3, "TABLE": 3, "CABINET": 3, "SHELF": 2, "BED": 2, "SOFA": 2},
    "INDIVIDUAL": {"CHAIR": 3, "TABLE": 3, "CABINET": 3, "SHELF": 2, "BED": 2, "SOFA": 2},
}
FAVOURITES = {
    "HORECA": {"P-CH-002", "P-CH-005", "P-CH-006", "P-TB-003", "P-TB-004"},
    "OFFICE": {"P-CH-007", "P-TB-006", "P-SH-001"},
    "HOTEL": {"P-BD-001", "P-BD-002", "P-CB-001", "P-CB-002", "P-TB-004", "P-CH-005"},
}
QTY_RANGE = {  # (company, individual)
    "CHAIR": ((6, 30), (2, 6)), "TABLE": ((2, 10), (1, 1)), "CABINET": ((1, 6), (1, 2)),
    "SHELF": ((2, 10), (1, 2)), "BED": ((1, 4), (1, 1)), "SOFA": ((1, 4), (1, 1)),
}
# Products that stopped selling (query 7: not sold in the last 90 days)
LAST_SALE_DAY = {"P-CH-004": date(2026, 8, 20), "P-CB-005": date(2026, 8, 7), "P-SH-002": date(2026, 7, 30)}
BATCH = {"CHAIR": 60, "TABLE": 20, "CABINET": 15, "SHELF": 30, "BED": 10, "SOFA": 10}
WO_DAYS = {"CHAIR": 3, "TABLE": 4, "CABINET": 4, "SHELF": 2, "BED": 5, "SOFA": 6}


def ceil_to(x: Decimal, step: Decimal) -> Decimal:
    return (x / step).to_integral_value(rounding=ROUND_CEILING) * step


class Operations:
    """Mixin for Seed: the operational part of the 2026 simulation. The finance
    steps (credit_ok, after_shipment, daily_finance) come from finance.Finance."""

    # ------------------------------------------------------------ calendar
    def calendar(self) -> None:
        self.days: list[date] = []
        d = SIM_START
        while d <= date(2027, 6, 30):
            if d.weekday() < 5 and d not in HOLIDAYS:
                self.days.append(d)
            d += timedelta(days=1)
        self.day_idx = {d: i for i, d in enumerate(self.days)}
        self._clock_day = None
        self._clock = 0

    def wd(self, d: date, n: int) -> date:
        """The working day n working days after d (d itself must be a working day)."""
        return self.days[self.day_idx[d] + n]

    def on_or_after(self, d: date) -> date:
        while d not in self.day_idx:
            d += timedelta(days=1)
        return d

    def tick(self, d: date, lo: int = 2, hi: int = 9) -> str:
        """Timestamp on day d; the clock only moves forward within a day."""
        if self._clock_day != d:
            self._clock_day = d
            self._clock = 8 * 60 + self.rng.randint(5, 20)
        self._clock += self.rng.randint(lo, hi)
        if self._clock >= 23 * 60:
            raise ValueError(f"too many events on {d}")
        return f"{d.isoformat()} {self._clock // 60:02d}:{self._clock % 60:02d}:00+03"

    # ------------------------------------------------------- reference data
    def setup_operations(self) -> None:
        self.calendar()
        self.login = {no: f"{slug(first)}.{slug(last)}" for no, first, last, *_ in md.EMPLOYEES}
        self.category = {code: cat for code, _n, cat, _p in md.PRODUCTS}
        self.list_price = {code: Decimal(price) for code, _n, _c, price in md.PRODUCTS}
        self.mat_unit = {code: unit for code, _n, unit, *_ in md.MATERIALS}
        self.mat_type = {code: t for code, _n, _u, t, *_ in md.MATERIALS}
        # per unit of product: (material, net quantity, waste rate)
        self.bom = {p: [(m, Decimal(str(net)), Decimal(str(md.WASTE[self.mat_type[m]]))) for m, net in lines]
                    for p, lines in md.BOM.items()}
        self.reserved = {k: Decimal(0) for k in self.stock}
        self.orders: list[dict] = []
        self.pos: list[dict] = []
        self.po_lines: list[dict] = []
        self.receipts: list[list] = []
        self.wos: list[dict] = []
        self.arrivals: dict[date, list] = {}      # date -> [(po_line, qty)]
        self.in_transit: dict[date, list] = {}    # date -> [(code, wh, qty, ref)]
        self.transit_qty: dict[tuple[str, str], Decimal] = {}
        self.demand: dict[str, list[tuple[int, Decimal]]] = {}      # product -> (day index, qty)
        self.demand_wh: dict[tuple[str, str], list[tuple[int, Decimal]]] = {}
        self.consumption: dict[str, list[tuple[int, Decimal]]] = {}  # material -> (day index, qty)
        self.transfer_shortfall: dict[str, Decimal] = {}
        # customer profiles
        for c in self.customer:
            if c["type"] == "INDIVIDUAL":
                c["segment"], c["discount"], c["weight"] = "INDIVIDUAL", Decimal(0), 0.2
            else:
                c["segment"] = next((s for s, kws in SEGMENT_KEYWORDS if any(k in c["name"] for k in kws)), "RETAIL")
                c["discount"] = Decimal(self.rng.choice(["0", "0", "0.05", "0.05", "0.10"]))
                c["weight"] = 0.0 if c["new"] else math.sqrt(float(c["limit"])) / math.sqrt(400000)
            c["wh"] = md.WAREHOUSE_BY_CITY[c["city"]]

    def price_on(self, code: str, d: date) -> Decimal:
        if d < PRICE_CHANGE_DAY and code in md.PRICE_CHANGES:
            return Decimal(md.PRICE_CHANGES[code])
        return self.list_price[code]

    def avg_daily(self, hist: list[tuple[int, Decimal]], today: int, window: int = 40) -> Decimal:
        total = sum((q for i, q in hist if today - window <= i < today), Decimal(0))
        return total / window

    def available(self, code: str, wh: str) -> Decimal:
        return self.stock[(code, wh)] - self.reserved[(code, wh)]

    def backlog(self, code: str, wh: str) -> Decimal:
        return sum((l[2] for o in self.orders if o["status"] == "DRAFT" and o["wh"] == wh
                    for l in o["lines"] if l[1] == code), Decimal(0))

    # ---------------------------------------------------------------- sales
    def new_orders(self, d: date) -> None:
        lam = ORDERS_PER_DAY * MONTH_FACTOR[d.month]
        n, p, limit = 0, 1.0, math.exp(-lam)
        while True:                       # Poisson(lam), Knuth
            p *= self.rng.random()
            if p <= limit:
                break
            n += 1
        cands = [c for c in self.customer if c["weight"] > 0 and c["created"] < d]
        for _ in range(n):
            c = self.rng.choices(cands, weights=[c["weight"] for c in cands])[0]
            self.create_order(c, d)

    def create_order(self, c: dict, d: date) -> dict:
        company = c["type"] == "COMPANY"
        seg = c["segment"]
        codes = [code for code, *_ in md.PRODUCTS if d <= LAST_SALE_DAY.get(code, d)]
        weights = []
        for code in codes:
            w = CATEGORY_WEIGHT[seg][self.category[code]] * (2.5 if code in FAVOURITES.get(seg, ()) else 1)
            weights.append(w * (0.5 if code in LAST_SALE_DAY else 1))
        k = self.rng.choices([1, 2, 3, 4, 5], weights=[8, 18, 32, 26, 16] if company else [35, 40, 25, 0, 0])[0]
        chosen: list[str] = []
        while len(chosen) < k:
            code = self.rng.choices(codes, weights=weights)[0]
            if code not in chosen:
                chosen.append(code)
        lines: list[list] = []
        for ln, code in enumerate(chosen, start=1):
            lo, hi = QTY_RANGE[self.category[code]][0 if company else 1]
            q = Decimal(self.rng.randint(lo, hi))
            price = (self.price_on(code, d) * (1 - c["discount"])).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
            lines.append([ln, code, q, price])
        # one order normally uses only a part (15-35 %) of the customer's credit limit
        cap = c["limit"] * Decimal(str(round(self.rng.uniform(0.15, 0.35), 2)))
        while sum(l[2] * l[3] for l in lines) * Decimal("1.2") > cap:
            big = max(lines, key=lambda l: l[2] * l[3])
            if big[2] <= 1:
                break
            big[2] -= 1
        o = {"id": len(self.orders) + 1, "cust": c, "wh": c["wh"], "rep": c["rep"], "date": d,
             "status": "DRAFT", "lines": lines, "confirmed": None, "shipped": None, "cancelled": None,
             "note": None, "confirm_from": self.wd(d, self.rng.choice([1, 1, 1, 2])), "ship_on": None,
             "cancel_on": None, "quote_only": self.rng.random() < 0.035}
        o["no"] = f"SO-2026-{o['id']:04d}"
        self.orders.append(o)
        for _ln, code, q, _p in lines:
            self.demand.setdefault(code, []).append((self.day_idx[d], q))
            self.demand_wh.setdefault((code, o["wh"]), []).append((self.day_idx[d], q))
        return o

    def order_net(self, o: dict) -> Decimal:
        return sum(((l[2] * l[3]).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP) for l in o["lines"]), Decimal(0))

    def cancel(self, o: dict, d: date, note: str) -> None:
        if o["status"] == "CONFIRMED":
            for _ln, code, q, _p in o["lines"]:
                self.reserved[(code, o["wh"])] -= q
        o["status"], o["cancelled"], o["note"] = "CANCELLED", self.tick(d), note

    def confirmations(self, d: date) -> None:
        di = self.day_idx[d]
        for o in self.orders:
            if o["status"] == "CONFIRMED" and o["cancel_on"] == d:
                self.cancel(o, d, "Cancelled by the customer after confirmation; reservation released")
                continue
            if o["status"] != "DRAFT" or o["confirm_from"] > d:
                continue
            waited = di - self.day_idx[o["date"]]
            if o["quote_only"]:
                if waited >= 8:
                    self.cancel(o, d, "Quotation not accepted by the customer")
                continue
            stock_ok = all(self.available(code, o["wh"]) >= q for _ln, code, q, _p in o["lines"])
            if stock_ok and self.credit_ok(o, d):
                for _ln, code, q, _p in o["lines"]:
                    self.reserved[(code, o["wh"])] += q
                o["status"], o["confirmed"] = "CONFIRMED", self.tick(d)
                o["confirm_day"] = d
                o["ship_on"] = self.wd(d, self.rng.choice([1, 1, 2, 2, 2, 3, 3, 4, 5]))
                if self.rng.random() < 0.025:
                    o["cancel_on"] = self.wd(d, 1)
                    o["ship_on"] = self.wd(d, 3)
            elif not stock_ok and waited > 20:
                self.cancel(o, d, "Cancelled by the customer: stock was not available in time")
            elif stock_ok and waited > 12:
                self.cancel(o, d, "Rejected: credit limit would be exceeded (BR5)")

    def shipments(self, d: date) -> None:
        for o in self.orders:
            if o["status"] != "CONFIRMED" or o["ship_on"] is None or o["ship_on"] > d:
                continue
            ts = self.tick(d, 5, 15)
            clerk = self.login[self.rng.choice(md.WAREHOUSE_CLERKS[o["wh"]])]
            for _ln, code, q, _p in o["lines"]:
                self.reserved[(code, o["wh"])] -= q
                self.move(code, o["wh"], "ISSUE", -q, ts, clerk, sales_order_id=o["id"])
            o["status"], o["shipped"], o["ship_day"] = "SHIPPED", ts, d
            self.after_shipment(o, d)

    # ------------------------------------------------------------ transfers
    def transfers_in(self, d: date) -> None:
        for code, wh, q, ref in self.in_transit.pop(d, []):
            ts = self.tick(d)
            self.move(code, wh, "TRANSFER_IN", q, ts, self.login[md.WAREHOUSE_CLERKS[wh][0]], transfer_ref=ref)
            self.transit_qty[(code, wh)] -= q

    def transfers_out(self, d: date) -> None:
        di = self.day_idx[d]
        self.transfer_shortfall = {}
        for code, *_ in md.PRODUCTS:
            ist_free = self.available(code, "IST") - self.backlog(code, "IST")
            for wh in ("ANK", "IZM"):
                rop = self.reorder[(code, wh)]
                position = self.available(code, wh) + self.transit_qty.get((code, wh), Decimal(0)) - self.backlog(code, wh)
                if position >= rop:
                    continue
                avg = self.avg_daily(self.demand_wh.get((code, wh), []), di)
                target = rop + max(rop, (avg * 12).to_integral_value(rounding=ROUND_CEILING))
                need = target - position
                q = min(need, max(ist_free, Decimal(0)))
                if need > q:
                    self.transfer_shortfall[code] = self.transfer_shortfall.get(code, Decimal(0)) + need - q
                if q < 1:
                    continue
                ref = str(uuid.UUID(int=self.rng.getrandbits(128), version=4))
                ts = self.tick(d)
                self.move(code, "IST", "TRANSFER_OUT", -q, ts, self.login["E-010"], transfer_ref=ref,
                          note=f"Replenishment of {wh}")
                arrive = self.wd(d, 1 if wh == "ANK" else 2)
                self.in_transit.setdefault(arrive, []).append((code, wh, q, ref))
                self.transit_qty[(code, wh)] = self.transit_qty.get((code, wh), Decimal(0)) + q
                ist_free -= q

    # ----------------------------------------------------------- production
    def wo_requirements(self, wo: dict) -> list[tuple[str, Decimal]]:
        # net_quantity x (1 + waste_rate) x quantity, rounded like the procedure does (BR7)
        return [(m, qty_dec(net * (1 + waste) * wo["qty"])) for m, net, waste in self.bom[wo["code"]]]

    def production(self, d: date) -> None:
        for wo in self.wos:
            if wo["status"] == "PLANNED" and wo["start"] <= d and not wo.get("hold"):
                wo["status"] = "RELEASED"
            if wo["status"] == "RELEASED" and wo["end"] <= d:
                req = self.wo_requirements(wo)
                if all(self.stock[(m, "IST")] >= q for m, q in req):
                    ts = self.tick(d, 10, 30)
                    who = self.login["E-017"]
                    for m, q in req:
                        self.move(m, "IST", "PRODUCTION_OUT", -q, ts, who, work_order_id=wo["id"])
                        self.consumption.setdefault(m, []).append((self.day_idx[d], q))
                    self.move(wo["code"], "IST", "PRODUCTION_IN", wo["qty"], ts, who, work_order_id=wo["id"])
                    wo["status"], wo["completed"] = "COMPLETED", ts
                else:
                    wo["blocked"] = True

    def plan_production(self, d: date) -> None:
        di = self.day_idx[d]
        for code, *_ in md.PRODUCTS:
            cat = self.category[code]
            open_qty = sum((w["qty"] for w in self.wos if w["code"] == code and w["status"] in ("PLANNED", "RELEASED")),
                           Decimal(0))
            avg = self.avg_daily(self.demand.get(code, []), di)
            rop = self.reorder[(code, "IST")]
            position = (self.available(code, "IST") + open_qty - self.backlog(code, "IST")
                        - self.transfer_shortfall.get(code, Decimal(0)))
            trigger = rop + (avg * 6).to_integral_value(rounding=ROUND_CEILING)
            if position >= trigger:
                continue
            need = trigger + (avg * 12).to_integral_value(rounding=ROUND_CEILING) - position
            q = max(Decimal(BATCH[cat]), ceil_to(need, Decimal(BATCH[cat] // 3)))
            self.add_work_order(code, q, d)

    def add_work_order(self, code: str, q: Decimal, d: date, start_in: int | None = None, hold: bool = False) -> dict:
        cat = self.category[code]
        start = self.wd(d, start_in if start_in is not None else self.rng.choice([1, 1, 2]))
        end = self.wd(start, WO_DAYS[cat] + self.rng.choice([-1, 0, 0, 1]))
        planner = "E-015" if cat in ("CHAIR", "TABLE") else "E-016"
        wo = {"id": len(self.wos) + 1, "code": code, "qty": q, "status": "PLANNED", "start": start, "end": end,
              "completed": None, "planner": planner, "created": d, "hold": hold}
        wo["no"] = f"WO-2026-{wo['id']:04d}"
        self.wos.append(wo)
        return wo

    # ----------------------------------------------------------- purchasing
    def outstanding(self, m: str) -> Decimal:
        return sum((pl["qty"] - pl["received"] for pl in self.po_lines
                    if pl["material"] == m and pl["po"]["status"] not in ("CANCELLED",) and not pl.get("closed")),
                   Decimal(0))

    def purchasing(self, d: date, urgent_only: bool = False) -> None:
        di = self.day_idx[d]
        open_req: dict[str, Decimal] = {}
        for wo in self.wos:
            if wo["status"] in ("PLANNED", "RELEASED"):
                for m, q in self.wo_requirements(wo):
                    open_req[m] = open_req.get(m, Decimal(0)) + q
        blocked = {m for wo in self.wos if wo["status"] == "RELEASED" and wo.get("blocked")
                   for m, q in self.wo_requirements(wo) if self.stock[(m, "IST")] < q}
        plan = {}
        for code, _n, unit, _t, _p, rop in md.MATERIALS:
            if urgent_only and code not in blocked:
                continue
            pref = next(o for o in self.offers[code] if o["preferred"])
            position = self.stock[(code, "IST")] + self.outstanding(code) - open_req.get(code, Decimal(0))
            avg = self.avg_daily(self.consumption.get(code, []), di)
            # the buyer orders a little late: stock often dips below the reorder point before the goods arrive
            trigger = Decimal(str(rop)) * Decimal("0.8") + avg * Decimal(pref["lead"]) * 5 / 7 * Decimal("0.4")
            q = ceil_to(trigger + avg * 12 + Decimal(str(rop)) - position, lot_step(unit, Decimal(str(rop))))
            plan[code] = (position, trigger, q, pref)
        triggered = {c for c, (pos, trig, _q, _o) in plan.items() if pos < trig}
        # the buyer also tops up other materials of the same supplier that are getting low,
        # so one purchase order usually has several lines
        suppliers = {plan[c][3]["supplier"] for c in triggered}
        by_supplier: dict[str, list] = {}
        for code, (position, trigger, q, pref) in plan.items():
            if code in triggered or (pref["supplier"] in suppliers and position < trigger * Decimal("1.5")):
                offers = self.offers[code]
                offer = pref if (code not in triggered or self.rng.random() < 0.85 or len(offers) == 1) \
                    else self.rng.choice([o for o in offers if not o["preferred"]])
                if q > 0:
                    by_supplier.setdefault(offer["supplier"], []).append((code, q, offer))
        for s in sorted(by_supplier):
            self.create_po(s, by_supplier[s], d)

    def create_po(self, s: str, lines: list, d: date) -> None:
        po = {"id": len(self.pos) + 1, "supplier": s, "date": d, "status": "ORDERED",
              "buyer": md.BUYERS[int(s[2:]) % 2]}
        po["no"] = f"PO-2026-{po['id']:04d}"
        lead = max(o["lead"] for _c, _q, o in lines)
        po["expected"] = d + timedelta(days=lead)
        cancelled = self.rng.random() < 0.035
        if cancelled:
            po["status"] = "CANCELLED"
        self.pos.append(po)
        inflation = Decimal(str(0.80 + 0.20 * (d.timetuple().tm_yday / 340)))
        for ln, (code, q, offer) in enumerate(lines, start=1):
            pl = {"id": len(self.po_lines) + 1, "po": po, "line_no": ln, "material": code, "qty": q,
                  "price": (offer["price"] * inflation).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP), "received": Decimal(0)}
            self.po_lines.append(pl)
            if cancelled:
                continue
            arrive = self.on_or_after(po["expected"] + timedelta(days=self.rng.choice([-1, 0, 0, 0, 1, 2, 3])))
            arrive = max(arrive, self.wd(d, 1))
            if self.rng.random() < 0.2:
                first = (q * Decimal(str(self.rng.uniform(0.5, 0.8))))
                first = first.to_integral_value() if self.mat_unit[code] in ("pcs", "set") else qty_dec(first)
                if 0 < first < q:
                    self.arrivals.setdefault(arrive, []).append((pl, first))
                    self.arrivals.setdefault(self.wd(arrive, self.rng.randint(3, 8)), []).append((pl, q - first))
                    continue
            self.arrivals.setdefault(arrive, []).append((pl, q))

    def goods_receipts(self, d: date) -> None:
        for pl, q in self.arrivals.pop(d, []):
            if pl["po"]["status"] == "CANCELLED":
                continue
            ts = self.tick(d, 4, 12)
            clerk = self.rng.choice(md.WAREHOUSE_CLERKS["IST"])
            rid = len(self.receipts) + 1
            self.receipts.append([rid, pl["id"], ts, q, self.emp_id[clerk]])
            pl["received"] += q
            self.move(pl["material"], "IST", "RECEIPT", q, ts, self.login[clerk], receipt_id=rid)

    # ------------------------------------------------------------- the year
    def simulate(self) -> None:
        self.setup_operations()
        self.setup_finance()            # Finance mixin (finance.py)
        for d in self.days:
            if d > SIM_END:
                break
            self.goods_receipts(d)
            self.transfers_in(d)
            self.production(d)
            self.daily_finance(d)       # payments received today
            self.confirmations(d)
            self.shipments(d)
            self.daily_finance(d)       # paid on delivery (individual customers)
            self.new_orders(d)
            self.transfers_out(d)
            self.plan_production(d)
            self.december_plans(d)      # History mixin (history.py)
            if self.is_month_end(d):
                self.cycle_count(d)
            if d.weekday() in (0, 3):
                self.purchasing(d)
            elif any(w.get("blocked") for w in self.wos if w["status"] == "RELEASED"):
                self.purchasing(d, urgent_only=True)
            for w in self.wos:
                w.pop("blocked", None)
        self.finish_year()

    def finish_year(self) -> None:
        # POs created on the last working day are still drafts (not sent yet)
        for po in self.pos:
            if po["status"] == "CANCELLED":
                continue
            lines = [pl for pl in self.po_lines if pl["po"] is po]
            if all(pl["received"] == pl["qty"] for pl in lines):
                po["status"] = "RECEIVED"
            elif any(pl["received"] > 0 for pl in lines):
                po["status"] = "PARTIALLY_RECEIVED"
            elif po["date"] == SIM_END:
                po["status"] = "DRAFT"

    # ---------------------------------------------------------------- output
    def operations_blocks(self) -> None:
        self.add("Sales orders (total_amount is set from the lines at the end of this file)", "sales_order",
                 ["order_id", "order_no", "customer_id", "sales_rep_id", "warehouse_id", "order_date", "status",
                  "total_amount", "confirmed_at", "shipped_at", "cancelled_at", "note"],
                 [[o["id"], o["no"], o["cust"]["id"], self.emp_id[o["rep"]], self.wh_id[o["wh"]], o["date"],
                   o["status"], Decimal(0), o["confirmed"], o["shipped"], o["cancelled"], o["note"]]
                  for o in self.orders])
        self.add("Sales order lines (unit price = list price on the order date, less the customer discount; BR4)",
                 "sales_order_line", ["order_id", "line_no", "product_id", "quantity", "unit_price"],
                 [[o["id"], ln, self.item_id[code], q, p] for o in self.orders for ln, code, q, p in o["lines"]])
        self.add("Purchase orders", "purchase_order",
                 ["po_id", "po_no", "supplier_id", "warehouse_id", "buyer_id", "order_date", "expected_date", "status"],
                 [[po["id"], po["no"], self.supplier_id[po["supplier"]], self.wh_id["IST"], self.emp_id[po["buyer"]],
                   po["date"], po["expected"], po["status"]] for po in self.pos])
        self.add("Purchase order lines (quantity_received = sum of the goods receipts; BR8)", "purchase_order_line",
                 ["po_line_id", "po_id", "line_no", "material_id", "quantity_ordered", "unit_price", "quantity_received"],
                 [[pl["id"], pl["po"]["id"], pl["line_no"], self.item_id[pl["material"]], qty_dec(pl["qty"]),
                   pl["price"], qty_dec(pl["received"])] for pl in self.po_lines])
        self.add("Goods receipts (partial deliveries allowed; BR8)", "goods_receipt",
                 ["receipt_id", "po_line_id", "received_at", "quantity", "received_by"], self.receipts)
        self.add("Work orders (production at the Istanbul factory)", "work_order",
                 ["work_order_id", "wo_no", "product_id", "warehouse_id", "planner_id", "quantity", "status",
                  "planned_start", "planned_end", "completed_at"],
                 [[w["id"], w["no"], self.item_id[w["code"]], self.wh_id["IST"], self.emp_id[w["planner"]], w["qty"],
                   w["status"], w["start"], w["end"], w["completed"]] for w in self.wos])


def slug(s: str) -> str:
    table = str.maketrans("çğıöşüÇĞİÖŞÜ", "cgiosuCGIOSU")
    return "".join(ch for ch in s.translate(table).lower() if ch.isalnum())


def qty_dec(x) -> Decimal:
    return Decimal(str(x)).quantize(Decimal("0.001"), rounding=ROUND_HALF_UP)   # like PostgreSQL round()


def lot_step(unit: str, rop: Decimal) -> Decimal:
    if unit in ("pcs", "set"):
        return Decimal(500) if rop >= 1000 else Decimal(50) if rop >= 100 else Decimal(5)
    return {"m3": Decimal("0.5"), "m2": Decimal(10), "m": Decimal(50), "kg": Decimal(5), "l": Decimal(5)}[unit]
