# Course deliverables

Where each milestone's work lives in the repository.

## Milestone 1 (tag `m1`)

| Deliverable | File |
|---|---|
| Requirements document (actors, tasks, assumptions, BR1–BR12 and where each will be enforced) | [`docs/M1_requirements.md`](M1_requirements.md) |
| ER diagram v1 | [`docs/ER_v1.pdf`](ER_v1.pdf) (PNG: [`docs/ER_v1.png`](ER_v1.png), source: [`docs/er/er_v1.dot`](er/er_v1.dot)) |
| ER diagram notes (entities, relationships, modelling cases, specialization decision) | [`docs/M1_ER_notes.md`](M1_ER_notes.md) |
| Part B2 — normalizing the legacy export | [`docs/M1_normalization.md`](M1_normalization.md#part-b2--normalizing-the-legacy-sales-export) + [`sql/m1/b2_legacy_sales.sql`](../sql/m1/b2_legacy_sales.sql) |
| Part B3 — 3NF but not BCNF | [`docs/M1_normalization.md`](M1_normalization.md#part-b3--a-3nf-but-not-bcnf-case-buyer_assignment) + [`sql/m1/b3_buyer_assignment.sql`](../sql/m1/b3_buyer_assignment.sql) |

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

## Milestone 2 (tag `m2`)

| Deliverable | File |
|---|---|
| Schema with all constraints (23 tables) | [`sql/01_schema.sql`](../sql/01_schema.sql) |
| Mapping (B1), keys, referential actions, BR enforcement, B4 | [`docs/M2_schema.md`](M2_schema.md) |
| Build script | [`build.sh`](../build.sh), [`sql/00_reset.sql`](../sql/00_reset.sql) |
| Sample data: the 2026 business year, generated deterministically | [`sql/06_seed.sql`](../sql/06_seed.sql), generator [`seed/`](../seed/generate_seed.py), description in [`docs/M2_schema.md`](M2_schema.md#7-sample-data-sql06_seedsql) |
| Checks of the sample data (volumes, consistency) | [`seed/check_seed.sql`](../seed/check_seed.sql) |
| The 20 queries (business question and expected rows above each) | [`sql/10_queries.sql`](../sql/10_queries.sql) |
| The five required views + updatable view `v_active_customers` WITH CHECK OPTION | [`sql/04_views.sql`](../sql/04_views.sql) (rejected update demonstrated in [`sql/20_tests.sql`](../sql/20_tests.sql)) |

## Final (tag `v1.0`)

| Deliverable | File |
|---|---|
| Functions `material_requirements` (table function), `order_total`, `customer_open_balance` | [`sql/02_functions.sql`](../sql/02_functions.sql) |
| Triggers 1–4 of the scenario + guards for BR6, BR9, BR10, BR11 | [`sql/03_triggers.sql`](../sql/03_triggers.sql) |
| Procedures `confirm_sales_order`, `ship_sales_order`, `receive_purchase_order_line`, `complete_work_order` | [`sql/02_functions.sql`](../sql/02_functions.sql) |
| Tests: a breaking test for every BR (prints PASS), valid operations, G1 rollbacks | [`sql/20_tests.sql`](../sql/20_tests.sql) |
| Roles, least-privilege grants, row-level security (bonus): demo logins `mert.kaya` (sales_clerk), `emre.kurt` (warehouse_clerk) | [`sql/05_security.sql`](../sql/05_security.sql) |
| Security tests: allowed and denied actions of every role (SET ROLE / SET SESSION AUTHORIZATION) | [`sql/21_security_tests.sql`](../sql/21_security_tests.sql) |
| Performance data: 300,000 extra rows in the stock ledger | [`perf/generate_perf_data.sql`](../perf/generate_perf_data.sql) |
| Indexes (composite, FK, partial, expression) and EXPLAIN (ANALYZE, BUFFERS) before/after | [`sql/07_indexes.sql`](../sql/07_indexes.sql), [`perf/explain_results.txt`](../perf/explain_results.txt) |
| Concurrency: lost update, repeatable read, deadlock, write skew (two sessions each) | [`concurrency/`](../concurrency/), real output in [`concurrency/output/`](../concurrency/output/) |
| Lecturer issue #4: in the fixed G2.3 scenario both sessions commit, a query checks final = start + 2 | [`concurrency/g2_3_session_a.sql`](../concurrency/g2_3_session_a.sql) |
| Bonus: the stock ledger partitioned by month in place, EXPLAIN with partition pruning (static, runtime, a case without pruning); tests pass on it | [`bonus/b1_partitioning.sql`](../bonus/b1_partitioning.sql), [output](../bonus/output/b1_partitioning.out) |
| Bonus (S1): monthly sales materialized view, refresh strategy (nightly + on demand, CONCURRENTLY, staleness check, refresh log) | [`bonus/b2_monthly_sales_mv.sql`](../bonus/b2_monthly_sales_mv.sql), [output](../bonus/output/b2_monthly_sales_mv.out) |
| Bonus (S1): month-over-month growth and 3-month moving average (window functions) | [`bonus/b3_window_analytics.sql`](../bonus/b3_window_analytics.sql), [output](../bonus/output/b3_window_analytics.out) |
| Bonus: pg_dump / pg_restore round trip, restored copy identical (data, code, policies, grants) | [`bonus/b4_backup_restore.sh`](../bonus/b4_backup_restore.sh), [`bonus/b4_fingerprint.sql`](../bonus/b4_fingerprint.sql), [output](../bonus/output/b4_backup_restore.out) |
| Bonus: client program calling the procedures with parameterized queries, SQL injection note | [`bonus/client/erp_client.c`](../bonus/client/erp_client.c), [output](../bonus/output/client_demo.out) |
| Lecturer issue #5: BR12 test with a fresh salary and a fresh list-price audit row; the auditor sees only the second | [`sql/21_security_tests.sql`](../sql/21_security_tests.sql) |
| ER diagram (final, page 1) and relational schema from the catalog (page 2) | [`docs/ER.pdf`](ER.pdf), rebuilt by [`docs/er/build_er.sh`](er/build_er.sh) |
| Report (PDF, ER as appendix) | [`docs/REPORT.pdf`](REPORT.pdf), source [`docs/report/REPORT.md`](report/REPORT.md), rebuilt by [`docs/report/build_report.sh`](report/build_report.sh) |
| Lecturer issue #6: the demo checks stock, ledger, invoice and order status after shipping against the expected values (PASS, or the run stops) | [`docs/demo/video_demo.sql`](demo/video_demo.sql) step 2b |
| Demo walkthrough for the demo/oral session (no video: agreed with the lecturer) | [`docs/demo/DEMO.md`](demo/DEMO.md), [`docs/demo/video_demo.sql`](demo/video_demo.sql) |

(Since 1 December 2026, the entries have no fixed deadlines: each can be
submitted until the end of the term.)

Tools: PostgreSQL 16, psql, Graphviz (ER diagram).
