# Çınar Furniture Works ERP — a PostgreSQL database (schema `erp`)

[![build](https://github.com/sidarurey/furniture-erp-database/actions/workflows/ci.yml/badge.svg)](https://github.com/sidarurey/furniture-erp-database/actions/workflows/ci.yml)

The database of **Çınar Furniture Works**, a fictional furniture factory with three warehouses
(Istanbul, Ankara, Izmir) that makes chairs, tables and cabinets.

![Relational schema: 23 tables with keys, foreign keys and ON DELETE rules](docs/relational.png)
<sub>Generated from the built database by <code>docs/er/gen_relational.py</code>.</sub>

## Highlights

- **23 tables** with a generated, deterministic sample business year and 20 business queries
- **Business rules enforced in the database** by constraints, triggers and procedures, with a breaking test for every rule
- **Security:** least-privilege roles and row-level security, with tests for allowed and denied actions
- **Concurrency:** lost update, repeatable read, deadlock and write skew, each reproduced with two sessions
- **Performance:** indexes compared before and after with `EXPLAIN (ANALYZE, BUFFERS)` on 300,000 extra rows

**Quick start:** `./build.sh erp` builds everything from empty and runs the tests (needs a running PostgreSQL and `psql`).
Full write-up: [report (PDF)](docs/REPORT.pdf).

## Building the database

```bash
./build.sh erp          # creates the database if needed, then runs sql/00…21 in order
```

`build.sh` runs every script with `psql -v ON_ERROR_STOP=1` on an empty
database: `sql/00_reset.sql` (drops only schema `erp` and the project roles),
`01_schema.sql`, `02_functions.sql`, `03_triggers.sql`, `04_views.sql`,
`05_security.sql`, `06_seed.sql`, `07_indexes.sql`, `10_queries.sql`,
`20_tests.sql`, `21_security_tests.sql`. Performance data
(`perf/generate_perf_data.sql`) is loaded separately.

```bash
psql -X -d erp -f sql/10_queries.sql     # the 20 queries with their results
psql -X -d erp -f sql/20_tests.sql       # tests; every line says PASS (changes are rolled back)
psql -X -d erp -f seed/check_seed.sql   # every row must say PASS
python3 seed/generate_seed.py               # only to regenerate sql/06_seed.sql (same output every time)
```

Index experiments need the performance data, so they use a second
database; the project roles are shared by both databases of the cluster:

```bash
./build.sh cmpe351_perf
psql -X -v ON_ERROR_STOP=1 -d cmpe351_perf -f perf/generate_perf_data.sql   # +300,000 ledger rows, ~45 s
psql -X -v ON_ERROR_STOP=1 -d cmpe351_perf -f sql/07_indexes.sql            # ANALYZE + EXPLAIN before/after
```

Concurrency experiments run two psql sessions at the same time in a
lab copy (`cmpe351_conc`, rebuilt for every experiment):

```bash
concurrency/run.sh all      # or 1, 2, 3, 4; real output goes to concurrency/output/
```

### Extras (not part of `build.sh`, run on a built database)

Every extra is a separate script, so none of them can break the build.
Their real output is saved in [`bonus/output/`](bonus/output/).

```bash
# partition the large table by month (best on the perf database; it is converted in place)
psql -X -v ON_ERROR_STOP=1 -d cmpe351_perf -f bonus/b1_partitioning.sql
# monthly sales materialized view + refresh strategy, then the window analysis on it
psql -X -v ON_ERROR_STOP=1 -d erp -f bonus/b2_monthly_sales_mv.sql
psql -X -v ON_ERROR_STOP=1 -d erp -f bonus/b3_window_analytics.sql
# pg_dump / pg_restore round trip into cmpe351_restored, compared object by object
bonus/b4_backup_restore.sh erp
# the client program (C + libpq), run as the demo logins on a copy of the database
bonus/client/demo.sh erp
```

## Repository layout

| Path | Contents |
|---|---|
| [`sql/`](sql/) | Schema, functions and procedures, triggers, views, security, seed data, indexes, queries and tests, in build order |
| [`seed/`](seed/) | Deterministic generator for the sample business year, and its consistency checks |
| [`concurrency/`](concurrency/) | Two-session experiments and their real output |
| [`perf/`](perf/) | 300,000-row data generator and `EXPLAIN` results |
| [`bonus/`](bonus/) | Monthly partitioning, materialized view, window analytics, backup and restore, C client |
| [`docs/`](docs/) | [Report](docs/REPORT.pdf), [requirements](docs/M1_requirements.md), [normalization](docs/M1_normalization.md), [schema notes](docs/M2_schema.md), [ER diagram](docs/ER.pdf) |

Tools: PostgreSQL 16 or 17, psql, Graphviz (diagrams only).

## Background

Built as an individual term project for a Database Systems course at İstanbul Bilgi University.
[`docs/DELIVERABLES.md`](docs/DELIVERABLES.md) maps each milestone to its files.
