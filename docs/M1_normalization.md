# Milestone 1 — Normalization (Part B2 and Part B3)

**Scenario:** S1 — Furniture ERP · **Schema:** `erp`

Every step below is also checked by SQL that can be run:

- [`sql/m1/b2_legacy_sales.sql`](../sql/m1/b2_legacy_sales.sql) — B2 (24 checks, all `PASS`)
- [`sql/m1/b3_buyer_assignment.sql`](../sql/m1/b3_buyer_assignment.sql) — B3 (12 checks, all `PASS`)
- [`sql/m1/nf_tools.sql`](../sql/m1/nf_tools.sql) — shared helpers. They compute the attribute closure `X⁺` with the fixpoint algorithm, find **all** candidate keys by testing every subset of the attributes, and test BCNF/3NF of a relation by computing `X⁺` for every subset `X` of its attributes. Because they work on F⁺, projected FDs are covered too.

The scripts run in a scratch schema `erp_m1` and drop it at the end. The outputs
quoted below come from a run on PostgreSQL 16.16.

Notation: abbreviations used in the derivations

| Abbr. | Attribute | Abbr. | Attribute |
|---|---|---|---|
| O | order_no | P | product_code |
| D | order_date | PN | product_name |
| C | customer_no | LP | list_price |
| CN | customer_name | UP | unit_price |
| CC | customer_city | Q | quantity |
| PH | customer_phones | W | warehouse_code |
| R | rep_id | WC | warehouse_city |
| RN | rep_name | | |

---

## Part B2 — Normalizing the legacy sales export

```
legacy_sales(order_no, order_date, customer_no, customer_name, customer_city, customer_phones,
             rep_id, rep_name, product_code, product_name, list_price, unit_price, quantity,
             warehouse_code, warehouse_city)
```

Functional dependencies F (from the scenario):

| # | FD |
|---|---|
| FD1 | O → D, C, R, W |
| FD2 | C → CN, CC, PH |
| FD3 | R → RN |
| FD4 | P → PN, LP |
| FD5 | W → WC |
| FD6 | O, P → UP, Q |

Sample of the export (9 rows are loaded by the script):

| order_no | customer_no | customer_phones | product_code | list_price | unit_price | qty |
|---|---|---|---|---:|---:|---:|
| SO-1001 | C-017 | 0216 555 10 10, 0532 555 20 20 | P-CH-001 | 2450.00 | 2300.00 | 12 |
| SO-1001 | C-017 | 0216 555 10 10, 0532 555 20 20 | P-TB-004 | 11800.00 | 11800.00 | 3 |
| SO-1003 | C-022 | 0232 777 00 01, 0232 777 00 02, 0544 210 10 10 | P-CH-007 | 1350.00 | 1200.00 | 80 |
| SO-1005 | C-041 | 0505 444 33 22 | P-TB-004 | 11800.00 | 11500.00 | 1 |
| … | | | | | | |

### B2.1 Why the table is not in 1NF, and the fix

1NF requires every attribute value to be **atomic**, meaning one value from its
domain. `customer_phones` holds a **list** of phone numbers in one cell
(`"0216 555 10 10, 0532 555 20 20"`). It is a multivalued attribute (a repeating
group), and the script finds two customers with 2 and 3 phones in one cell.
The consequences:

- You cannot ask "which customer has phone 0532 555 20 20?" with `=`. You need string searching, which cannot use an ordinary index and is easy to get wrong.
- A phone cannot be added, removed or validated on its own. One customer's phones must be rewritten on every row of every order of that customer (3 rows for C-017 in the sample).
- Nothing stops two rows of the same customer from holding different lists.

**Fix:** move the repeating group into its own relation with one row per phone:

```
CUSTOMER_PHONE(customer_no, phone)       key: {customer_no, phone}
R1 = legacy_sales without customer_phones   (14 attributes, all atomic)
```

FD2 then becomes C → CN, CC in R1. The fact "C has phone x" is a row of
CUSTOMER_PHONE, which has only the trivial FDs (all-key relation, so already
BCNF). The alternative was one row per phone inside the big table, which
"flattens" the list. It was rejected because it multiplies every order line by
the number of phones and puts `phone` into the key of the order line.

`customer_phone` produced by the script (6 rows):

| customer_no | phone |
|---|---|
| C-017 | 0216 555 10 10 |
| C-017 | 0532 555 20 20 |
| C-022 | 0232 777 00 01 |
| C-022 | 0232 777 00 02 |
| C-022 | 0544 210 10 10 |
| C-041 | 0505 444 33 22 |

### B2.2 Candidate keys with attribute closures

**Step 1 — attributes that must be in every key.** O and P appear on the
left-hand side of FDs but on **no right-hand side**. Nothing determines them,
so every superkey must contain both O and P.

**Step 2 — closure of {O, P}.**

```
start:            {O, P}
FD1 (O ⊆ X):      + D, C, R, W          → {O, P, D, C, R, W}
FD2 (C ⊆ X):      + CN, CC, PH          → {O, P, D, C, R, W, CN, CC, PH}
FD3 (R ⊆ X):      + RN                  → {…, RN}
FD4 (P ⊆ X):      + PN, LP              → {…, PN, LP}
FD5 (W ⊆ X):      + WC                  → {…, WC}
FD6 (O,P ⊆ X):    + UP, Q               → all 15 attributes
```

{O, P}⁺ = all attributes, so {O, P} is a superkey.

**Step 3 — minimality.**

| X | X⁺ | superkey? |
|---|---|---|
| {O} | {O, D, C, R, W, CN, CC, PH, RN, WC} | no (misses P, PN, LP, UP, Q) |
| {P} | {P, PN, LP} | no |
| {C} | {C, CN, CC, PH} | no |
| {O, P} | all 15 attributes | **yes** |

Neither {O} nor {P} alone is a superkey, so {O, P} is minimal: it is a
candidate key. Every superkey contains {O, P} (step 1), so **{order_no,
product_code} is the only candidate key**. The script confirms this by
testing all 2¹⁵ − 1 subsets:

```
=== 2. All candidate keys of legacy_sales (minimal superkeys over all subsets) ===
      candidate_key
-------------------------
 {order_no,product_code}
(1 row)
```

Prime attributes: O, P. All the others are non-prime.

### B2.3 Decomposition 1NF → 2NF → 3NF → BCNF

The script first checks that the six FDs hold on the sample data (FD1…FD6: `PASS`).

#### 1NF → 2NF

2NF: no non-prime attribute depends on a **proper subset** of a candidate key.

| Violating FD | Why |
|---|---|
| **FD1** O → D, C, R, W (and by transitivity CN, CC, RN, WC) | O is only part of the key {O, P} |
| **FD4** P → PN, LP | P is only part of the key {O, P} |

Decompose R1 on these partial dependencies:

```
ORDER_2NF (O, D, C, CN, CC, R, RN, W, WC)     key O         (from O⁺)
PRODUCT   (P, PN, LP)                          key P         (from P⁺)
ORDER_LINE(O, P, UP, Q)                         key {O, P}    (FD6)
```

All three are in 2NF. PRODUCT and ORDER_LINE have only full-key dependencies.
ORDER_2NF has a single-attribute key, so it cannot have partial dependencies.

#### 2NF → 3NF

3NF: for every non-trivial X → A, X is a superkey **or** A is prime. Put
differently, no non-prime attribute depends transitively on a key.
ORDER_2NF violates this. The script lists the single-attribute violations it
finds (`bcnf_violations('nf2_order')`):

```
   determinant    |          determines
------------------+-------------------------------
 {customer_no}    | {customer_city,customer_name}
 {rep_id}         | {rep_name}
 {warehouse_code} | {warehouse_city}
```

| Violating FD | Transitive chain |
|---|---|
| **FD2** C → CN, CC | O → C → CN, CC (C is not a superkey of ORDER_2NF; CN, CC non-prime) |
| **FD3** R → RN | O → R → RN |
| **FD5** W → WC | O → W → WC |

Decompose ORDER_2NF on each of them:

```
CUSTOMER   (C, CN, CC)           key C
SALES_REP  (R, RN)               key R
WAREHOUSE  (W, WC)               key W
SALES_ORDER(O, D, C, R, W)       key O,  FKs C → CUSTOMER, R → SALES_REP, W → WAREHOUSE
```

#### 3NF → BCNF

BCNF: for every non-trivial X → A that holds in the relation, X is a superkey.
After the 3NF step, the determinant of **every** FD is the key of the relation
it lives in (O in SALES_ORDER, C in CUSTOMER, R in SALES_REP, P in PRODUCT, W in
WAREHOUSE, {O, P} in SALES_ORDER_LINE), and CUSTOMER_PHONE is all-key. No
dependency violates BCNF, so **this step needs no further decomposition**.
Here 3NF and BCNF coincide because every relation has a single candidate key,
and with one key there is no overlap of keys, which is what makes a 3NF-but-not-BCNF
case possible (see B3).

The script tests BCNF on every final relation. For each subset X of the
relation's attributes it computes X⁺ under F and reports X if X determines a
new attribute of the relation without being a superkey:

```
=== 3. Final relations: BCNF test (0 violations = PASS) ===
     relation     |                        attributes                         | violations | bcnf
------------------+-----------------------------------------------------------+------------+------
 customer         | customer_no, customer_name, customer_city                 |          0 | PASS
 customer_phone   | customer_no, phone                                        |          0 | PASS
 sales_rep        | rep_id, rep_name                                          |          0 | PASS
 warehouse        | warehouse_code, warehouse_city                            |          0 | PASS
 product          | product_code, product_name, list_price                    |          0 | PASS
 sales_order      | order_no, order_date, customer_no, rep_id, warehouse_code |          0 | PASS
 sales_order_line | order_no, product_code, unit_price, quantity              |          0 | PASS
```

#### Final BCNF schema

| Relation | Attributes (key underlined) | FDs in it |
|---|---|---|
| CUSTOMER | <u>customer_no</u>, customer_name, customer_city | FD2 (without PH) |
| CUSTOMER_PHONE | <u>customer_no, phone</u> | trivial only (replaces PH of FD2) |
| SALES_REP | <u>rep_id</u>, rep_name | FD3 |
| WAREHOUSE | <u>warehouse_code</u>, warehouse_city | FD5 |
| PRODUCT | <u>product_code</u>, product_name, list_price | FD4 |
| SALES_ORDER | <u>order_no</u>, order_date, customer_no→CUSTOMER, rep_id→SALES_REP, warehouse_code→WAREHOUSE | FD1 |
| SALES_ORDER_LINE | <u>order_no</u>→SALES_ORDER, <u>product_code</u>→PRODUCT, unit_price, quantity | FD6 |

This matches the ER design: `erp.customer` (+ `customer_phone`),
`erp.employee` (rep), `erp.warehouse`, `erp.product`, `erp.sales_order`,
`erp.sales_order_line`.

### B2.4 Lossless join and dependency preservation

**Lossless (argument).** Each step split one relation R into R₁, R₂ whose
common attributes form a key of one of them. By Heath's theorem
(R₁ ∩ R₂ → R₁ or R₁ ∩ R₂ → R₂), each such binary split is lossless, and a
sequence of lossless binary splits is lossless.

| Split | Common attributes | Key of |
|---|---|---|
| legacy_sales → R1 + CUSTOMER_PHONE | {C} | determines PH (FD2), so the list is rebuilt from C |
| R1 → ORDER_2NF + rest | {O} | ORDER_2NF (O → all of ORDER_2NF) |
| rest → PRODUCT + ORDER_LINE | {P} | PRODUCT |
| ORDER_2NF → CUSTOMER + … | {C} | CUSTOMER |
| … → SALES_REP + … | {R} | SALES_REP |
| … → WAREHOUSE + SALES_ORDER | {W} | WAREHOUSE |

**Lossless (check on sample data).** The script joins all seven relations
back together, rebuilds `customer_phones` from `customer_phone`, and compares
the result with the original in both directions with `EXCEPT ALL`, so
duplicates count too. The phone list is a set, so both sides compare it in
sorted form.

```
=== 4. Lossless join (EXCEPT ALL in both directions) ===
          check_name          | rows | result
------------------------------+------+--------
 original EXCEPT ALL rejoined |    0 | PASS
 rejoined EXCEPT ALL original |    0 | PASS
 row counts equal (9 = 9)     |    0 | PASS
```

No row is lost (first line) and no spurious row is created (second line).

**Dependency preservation.** Every FD of F fits completely inside one final
relation, so the union of the projected FDs equals F (and thus F⁺). Each FD is
enforced by that relation's primary key alone, with no join needed.

```
=== 4. Dependency preservation (each FD inside one relation) ===
 fd_no |           lhs           |                      rhs                       |   enforced_in    | preserved
-------+-------------------------+------------------------------------------------+------------------+-----------
     1 | {order_no}              | {order_date,customer_no,rep_id,warehouse_code} | sales_order      | PASS
     2 | {customer_no}           | {customer_name,customer_city}                  | customer         | PASS
     3 | {rep_id}                | {rep_name}                                     | sales_rep        | PASS
     4 | {product_code}          | {product_name,list_price}                      | product          | PASS
     5 | {warehouse_code}        | {warehouse_city}                               | warehouse        | PASS
     6 | {order_no,product_code} | {unit_price,quantity}                          | sales_order_line | PASS
```

(FD2's part C → PH is represented by the relation CUSTOMER_PHONE itself: the
set of phones of C is exactly its rows there.)

### B2.5 Extra question — why are `list_price` and `unit_price` different attributes? (BR4)

They describe **different facts with different determinants**:

- `list_price` is a property of the **product**: P → LP (FD4). It is the price
  in today's catalogue and changes whenever management changes prices. It
  belongs in PRODUCT, stored once.
- `unit_price` is a property of an **order line**: {O, P} → UP (FD6). It is
  the price agreed and charged in that order. It can differ from the list price
  because of a discount or negotiation (the sample has
  SO-1003 at 1200 vs list 1350, and SO-1005 at 11500 vs list 11800), and it must
  **never change afterwards**, because invoices, sales statistics and
  customer balances are based on it.

If the schema kept only `list_price` and computed line values from the
product, a later price change would silently rewrite the value of every old
order and invoice. That breaks **BR4**: "An order line stores the unit price
at the time of sale. Changing a product's list price later never changes old
orders." Normalization agrees: `unit_price` is not redundant, because P does
not determine it (the same product has different unit prices on different
orders):

```
 product_code | list_price | order_no | unit_price | difference
--------------+------------+----------+------------+------------
 P-CH-007     |    1350.00 | SO-1003  |    1200.00 |    -150.00
 P-CH-007     |    1350.00 | SO-1004  |    1350.00 |       0.00
 P-TB-004     |   11800.00 | SO-1001  |   11800.00 |       0.00
 P-TB-004     |   11800.00 | SO-1005  |   11500.00 |    -300.00
```

The script also changes the list price of P-TB-004 in a rolled-back
transaction. Exactly one PRODUCT row changes and the old order lines keep
11800 and 11500 (`PASS`). In the real schema, trigger 3 copies `list_price`
into `unit_price` when a line is inserted without a price. The audit trigger
logs list-price changes (BR11), so the price history is kept as well.

---

## Part B3 — A 3NF-but-not-BCNF case: `buyer_assignment`

```
buyer_assignment(material_code, supplier_no, buyer_id)
```

"For a given material and supplier there is exactly one buyer, and each buyer
works with exactly one supplier." A buyer is a purchasing officer who buys
some materials from one supplier.

### B3.1 Functional dependencies

| # | FD | Meaning |
|---|---|---|
| FD1 | material_code, supplier_no → buyer_id | one buyer per (material, supplier) |
| FD2 | buyer_id → supplier_no | each buyer works with exactly one supplier |

(Abbreviations: M = material_code, S = supplier_no, B = buyer_id.)

### B3.2 Candidate keys

M is on no right-hand side, so it is in every key. M alone is not enough:
{M}⁺ = {M}.

| X | X⁺ | superkey? |
|---|---|---|
| {M} | {M} | no |
| {S} | {S} | no |
| {B} | {B, S} | no |
| **{M, S}** | {M, S} → B by FD1 → **{M, S, B}** | **yes** |
| **{M, B}** | {M, B} → S by FD2 → **{M, B, S}** | **yes** |
| {S, B} | {S, B} | no (no M) |

{M, S} and {M, B} are both minimal (none of their single attributes is a key).
So there are **two overlapping candidate keys: {material_code, supplier_no}
and {material_code, buyer_id}**. The script confirms them by brute force.
**Prime attributes:** M, S, B, i.e. all three.

### B3.3 It is in 3NF …

3NF: for every non-trivial X → A, X is a superkey **or** A is prime.

- FD1 {M, S} → B: {M, S} is a candidate key ✔
- FD2 B → S: B is **not** a superkey, but **S is prime** (part of the key {M, S}) ✔

So every FD satisfies 3NF, and `buyer_assignment` **is in 3NF**.

### B3.4 … but not in BCNF

BCNF drops the "or A is prime" escape. FD2 B → S has a determinant B that is
not a superkey ({B}⁺ = {B, S} ≠ all attributes), so **FD2 violates BCNF**.

```
=== 1. 3NF test (no violations expected) and BCNF test (buyer_id -> supplier_no expected) ===
 normal_form | violations |             result
-------------+------------+---------------------------------
 3NF         |          0 | PASS: in 3NF
 BCNF        |          1 | PASS: NOT in BCNF (as expected)

 determinant | determines (not a superkey!)
-------------+------------------------------
 {buyer_id}  | {supplier_no}
```

The anomalies this causes, shown on the sample data:

- **Redundancy:** "B-01 Hakan works with SUP-01" is stored once per material Hakan buys (2×; B-03 and B-04 also 2×).
- **Update anomaly:** if a buyer moves to another supplier, every one of their rows must be changed. If one row is missed, the buyer has two suppliers. The keys of the 3NF table do **not** prevent this. The script inserts `(M-031, SUP-01, B-03)` and B-03 then has two suppliers (`PASS: anomaly shown`).
- **Insertion anomaly:** a new buyer who is assigned to a supplier but does not buy any material yet cannot be stored, because M is part of every key.
- **Deletion anomaly:** deleting a buyer's last material also deletes the fact that the buyer works with that supplier.

### B3.5 BCNF decomposition

Decompose on the violating FD B → S:

```
BUYER         (buyer_id, supplier_no)         key buyer_id                  -- FD2
BUYER_MATERIAL(material_code, buyer_id)       key {material_code, buyer_id}, FK buyer_id → BUYER
```

Both fragments are in BCNF (script: 0 violations each). The split is
**lossless**: the common attribute `buyer_id` is the key of BUYER (Heath).
The script checks it on the data:

```
=== 3. Lossless join (EXCEPT ALL in both directions) ===
          check_name          | rows | result
------------------------------+------+--------
 original EXCEPT ALL rejoined |    0 | PASS
 rejoined EXCEPT ALL original |    0 | PASS
```

### B3.6 The FD that is lost, and what we do about it

**FD1 {material_code, supplier_no} → buyer_id is no longer enforceable
inside one table.** Its attributes are spread over the two fragments (M and B
in BUYER_MATERIAL, S only in BUYER), so neither fragment has a key or
UNIQUE constraint that covers it. The decomposition is **not dependency
preserving**. This is unavoidable: no BCNF decomposition of this relation
preserves FD1, because any relation containing M, S and B also contains
B → S with B not a key.

```
=== 3. Dependency preservation: FD1 {material_code, supplier_no} -> buyer_id fits in no fragment ===
 fd_no |             lhs             |      rhs      | enforced_in
-------+-----------------------------+---------------+-------------
     1 | {material_code,supplier_no} | {buyer_id}    | -- none --
     2 | {buyer_id}                  | {supplier_no} | buyer
```

The consequence is real. Both fragments accept the row (M-001, B-02 Seda),
because Seda also works with SUP-01, and after the join (M-001, SUP-01)
then has **two** buyers, Hakan and Seda (`PASS: anomaly shown`).

**What we would do.** There are three options:

1. **Keep the 3NF table** `buyer_assignment` with both keys
   (`PRIMARY KEY (M, S)`, `UNIQUE (M, B)`). FD1 is enforced by a key, but FD2 is not,
   which is the update anomaly above. This is the textbook reason why 3NF is
   sometimes preferred: it always allows a dependency-preserving decomposition.
2. **BCNF + a trigger:** BUYER and BUYER_MATERIAL, plus a trigger on
   BUYER_MATERIAL (and on updates of `buyer.supplier_no`) that rejects a row
   when another buyer of the same supplier already has the material. This
   needs a lock on the BUYER rows to be safe under concurrency.
3. **Chosen: BCNF for the buyer fact + a controlled, FK-guarded copy.** Keep
   `BUYER(buyer_id PK, supplier_no)` as the only place where FD2 lives, and
   carry `supplier_no` into the assignment table **only through a composite
   foreign key**:

   ```sql
   ALTER TABLE buyer ADD UNIQUE (buyer_id, supplier_no);
   CREATE TABLE buyer_material_v2 (
       material_code text NOT NULL,
       buyer_id      text NOT NULL,
       supplier_no   text NOT NULL,
       PRIMARY KEY (material_code, buyer_id),
       UNIQUE (material_code, supplier_no),                       -- FD1
       FOREIGN KEY (buyer_id, supplier_no)
           REFERENCES buyer (buyer_id, supplier_no) ON UPDATE CASCADE -- FD2
   );
   ```

   The copy of `supplier_no` can never disagree with BUYER (FK), so FD2 is
   enforced. Moving a buyer to another supplier is **one** update in BUYER that
   cascades. FD1 becomes a plain `UNIQUE (material_code, supplier_no)`. Both
   rules are declarative, with no trigger, and safe under concurrency. The
   test output:

   ```
   NOTICE:  PASS: FD1 enforced (duplicate key value violates unique constraint "buyer_material_v2_material_code_supplier_no_key").
   NOTICE:  PASS: FD2 enforced (insert or update on table "buyer_material_v2" violates foreign key constraint "buyer_material_v2_buyer_id_supplier_no_fkey").
   NOTICE:  PASS: valid assignment accepted.
   NOTICE:  PASS: supplier change of B-04 cascaded to all of the buyer's materials.
   ```

   Strictly speaking, `buyer_material_v2` is again the 3NF relation with an extra
   FK. The redundancy is still there but can no longer cause an anomaly,
   because the database itself keeps the copies equal. Insertion and deletion
   anomalies are solved by BUYER, which holds buyers without materials.

**In the ERP:** the `OFFERS` relationship (supplier–material) already identifies a
supplier per material offer. If buyers are added to the project in M2, they will
follow option 3, with `employee` playing the role of BUYER.
