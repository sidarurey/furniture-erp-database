"""Finance part of the 2026 simulation: credit check, invoices and payments.

* Credit check at confirmation (BR5): the customer's open balance (invoice
  totals - payments) + the totals of the customer's other CONFIRMED orders +
  this order's total must not exceed the credit limit. Orders are counted with
  20 % VAT (round(total_amount * 1.2, 2)), because that is what the customer
  will owe once the order is invoiced.
* Every shipped order is invoiced on its shipping day (status INVOICED), with
  20 % VAT; due date = invoice date + the customer's payment terms (BR9).
* Payments: individuals pay when the goods are delivered (card or cash);
  companies pay on time, late or very late, sometimes in two parts. The sum of
  the payments of an invoice never exceeds its total (BR9). Payments planned
  after the scenario's "today" are not in the data, so some invoices are open.
"""
from __future__ import annotations

from datetime import date, timedelta
from decimal import Decimal, ROUND_HALF_UP

from simulation import SIM_END

VAT = Decimal("0.200")
# Small customers that pay very late (they show up in queries 12 and 20)
VERY_LATE_PAYERS = ("Kaleiçi Butik Pansiyon", "Atakum Sahil Kafe", "Odunpazarı Sanat Kafe",
                    "Gaziantep Pastane Zinciri", "Fethiye Yat Kulübü")


def cents(x: Decimal) -> Decimal:
    return x.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


class Finance:
    """Mixin for Seed: invoices, payments and the credit check."""

    def setup_finance(self) -> None:
        self.invoices: list[dict] = []
        self.payments: list[list] = []
        self.planned_payments: dict[date, list] = {}
        for c in self.customer:
            if c["type"] == "INDIVIDUAL":
                c["pay"] = "ON_DELIVERY"
            elif c["name"].startswith(VERY_LATE_PAYERS):
                c["pay"] = "VERY_LATE"
            else:
                c["pay"] = self.rng.choices(["ON_TIME", "LATE", "VERY_LATE"], weights=[68, 26, 6])[0]
            c["open"] = Decimal(0)             # invoice totals - payments

    # --------------------------------------------------------- credit (BR5)
    def credit_ok(self, o: dict, d: date) -> bool:
        c = o["cust"]
        committed = sum((self.order_gross(x) for x in self.orders
                         if x["cust"] is c and x["status"] == "CONFIRMED" and x is not o), Decimal(0))
        return c["open"] + committed + self.order_gross(o) <= c["limit"]

    def order_gross(self, o: dict) -> Decimal:
        return cents(self.order_net(o) * (1 + VAT))

    # ------------------------------------------------------------- invoices
    def after_shipment(self, o: dict, d: date) -> None:
        c = o["cust"]
        subtotal = self.order_net(o)
        vat = cents(subtotal * VAT)
        inv = {"id": len(self.invoices) + 1, "order": o, "date": d, "due": d + timedelta(days=c["terms"]),
               "subtotal": subtotal, "vat": vat, "total": subtotal + vat}
        inv["no"] = f"INV-2026-{inv['id']:04d}"
        self.invoices.append(inv)
        o["status"] = "INVOICED"
        c["open"] += inv["total"]
        self.plan_payments(inv)

    def plan_payments(self, inv: dict) -> None:
        c = inv["order"]["cust"]
        if c["pay"] == "ON_DELIVERY":
            method = self.rng.choices(["CREDIT_CARD", "CASH"], weights=[75, 25])[0]
            self.planned_payments.setdefault(inv["date"], []).append((inv, inv["total"], method))
            return
        if c["pay"] == "ON_TIME":
            pay = inv["due"] - timedelta(days=self.rng.randint(0, 7))
        elif c["pay"] == "LATE":
            pay = inv["due"] + timedelta(days=self.rng.choice([0, 0, 2, 5, 9, 14, 21, 30]))
        else:
            pay = inv["due"] + timedelta(days=self.rng.randint(25, 80))
        pay = self.on_or_after(max(pay, inv["date"]))
        method = self.rng.choices(["BANK_TRANSFER", "CHEQUE"], weights=[85, 15])[0]
        if self.rng.random() < 0.25:                        # paid in two parts
            first = cents(inv["total"] * Decimal(str(self.rng.choice([0.4, 0.5, 0.6, 0.7]))))
            self.planned_payments.setdefault(pay, []).append((inv, first, method))
            second = self.on_or_after(pay + timedelta(days=self.rng.randint(10, 35)))
            self.planned_payments.setdefault(second, []).append((inv, inv["total"] - first, method))
        else:
            self.planned_payments.setdefault(pay, []).append((inv, inv["total"], method))

    # ------------------------------------------------------------- payments
    def daily_finance(self, d: date) -> None:
        for inv, amount, method in self.planned_payments.pop(d, []):
            pid = len(self.payments) + 1
            prefix = {"BANK_TRANSFER": "EFT", "CHEQUE": "CHQ", "CREDIT_CARD": "POS", "CASH": "RCPT"}[method]
            self.payments.append([pid, inv["id"], d, amount, method, f"{prefix}-{d:%Y%m%d}-{pid:05d}"])
            inv["order"]["cust"]["open"] -= amount

    def finance_blocks(self) -> None:
        self.add("Invoices: one per shipped order, 20 % VAT (BR9)", "invoice",
                 ["invoice_id", "invoice_no", "order_id", "invoice_date", "due_date", "subtotal", "vat_rate",
                  "vat_amount", "total"],
                 [[i["id"], i["no"], i["order"]["id"], i["date"], i["due"], i["subtotal"], VAT, i["vat"], i["total"]]
                  for i in self.invoices])
        self.add("Invoice lines: every line of the order, billed once", "invoice_line",
                 ["invoice_id", "line_no", "order_id", "order_line_no", "quantity", "unit_price"],
                 [[i["id"], ln, i["order"]["id"], ln, q, p] for i in self.invoices for ln, _c, q, p in i["order"]["lines"]])
        self.add(f"Payments up to {SIM_END} (never more than the invoice total; BR9)", "payment",
                 ["payment_id", "invoice_id", "payment_date", "amount", "method", "reference"], self.payments)
