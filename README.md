Scenario: S1 — Furniture ERP

# CMPE351 Project 03 — Çınar Furniture Works ERP (PostgreSQL, schema `erp`)

Individual term project for CMPE351 Database Systems: the database of
**Çınar Furniture Works**, a furniture factory with three warehouses
(Istanbul, Ankara, Izmir) that makes chairs, tables and cabinets.

## Milestone 1 (tag `m1`)

| Deliverable | File |
|---|---|
| Requirements document (actors, tasks, assumptions, BR1–BR12 and where each will be enforced) | [`docs/M1_requirements.md`](docs/M1_requirements.md) |
| ER diagram v1 | [`docs/ER_v1.pdf`](docs/ER_v1.pdf) (PNG: [`docs/ER_v1.png`](docs/ER_v1.png), source: [`docs/er/er_v1.dot`](docs/er/er_v1.dot)) |
| ER diagram notes (entities, relationships, modelling cases, specialization decision) | [`docs/M1_ER_notes.md`](docs/M1_ER_notes.md) |
| Part B2 — normalizing the legacy export | [`docs/M1_normalization.md`](docs/M1_normalization.md#part-b2--normalizing-the-legacy-sales-export) + [`sql/m1/b2_legacy_sales.sql`](sql/m1/b2_legacy_sales.sql) |
| Part B3 — 3NF but not BCNF | [`docs/M1_normalization.md`](docs/M1_normalization.md#part-b3--a-3nf-but-not-bcnf-case-buyer_assignment) + [`sql/m1/b3_buyer_assignment.sql`](sql/m1/b3_buyer_assignment.sql) |

### Running the normalization checks

The M1 scripts use their own scratch schema `erp_m1` (not the project
schema `erp`) and clean up after themselves.

```bash
createdb cmpe351_m1            # any empty database
psql -v ON_ERROR_STOP=1 -d cmpe351_m1 -f sql/m1/b2_legacy_sales.sql
psql -v ON_ERROR_STOP=1 -d cmpe351_m1 -f sql/m1/b3_buyer_assignment.sql
```

Each script prints `PASS` lines for its checks (lossless join with
`EXCEPT ALL` in both directions, dependency checks, rejected inserts).

### Regenerating the ER diagram

```bash
dot -Tpdf docs/er/er_v1.dot -o docs/ER_v1.pdf
dot -Tpng -Gdpi=110 docs/er/er_v1.dot -o docs/ER_v1.png
```

## Later milestones

- **M2 (13 Dec 2026):** schema with all constraints, sample data, `build.sh`, queries 1–20, views.
- **Final (27 Dec 2026):** functions, procedures, triggers, indexes and EXPLAIN, concurrency, security, tests, report, video, tag `v1.0`.

Tools: PostgreSQL 16, psql, Graphviz (ER diagram).
