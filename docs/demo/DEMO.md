# Demo — walkthrough for the demo/oral session

No video is submitted (agreed with the lecturer); these are the steps for the live demo.

Run in a terminal in the repository folder, PostgreSQL 16 running.
Every command below has been run and checked; the times are a guide.

| Time | What to show | Command |
|---|---|---|
| 0:00–0:30 | Scenario S1 Çınar Furniture Works, schema `erp`, repository and tag `v1.0` | `head -1 README.md` |
| 0:30–1:30 | Build from an **empty** database, every script ok in about one second | `dropdb --if-exists cmpe351 && ./build.sh cmpe351` |
| 1:30–2:15 | Tests are part of the build; count the PASS lines | `psql -X -d cmpe351 -f sql/20_tests.sql 2>&1 \| grep -c PASS` (45) · `psql -X -d cmpe351 -f sql/21_security_tests.sql 2>&1 \| grep -c PASS` (34) |
| 2:15–2:45 | ER diagram (page 1) and the relational schema from the catalog (page 2) | open `docs/ER.pdf` |
| 2:45–4:15 | Two procedures: a new order is confirmed (credit check BR5, reservation BR2) and shipped (ledger movement, stock 112 → 109, invoice); step 2b checks stock, ledger, invoice and status together against the expected values (PASS); shipping it again is refused (BR3) | `psql -X -d cmpe351 -f docs/demo/video_demo.sql` (steps 1–3) |
| 4:15–5:45 | One concurrency experiment: G2.3 deadlock, then the fixed version where both sessions commit and the check says final = start + 2 | `concurrency/run.sh 3` then `paste concurrency/output/g2_3_session_a.out concurrency/output/g2_3_session_b.out \| less` |
| 5:45–6:30 | A denied permission: the sales clerk and the auditor cannot read salaries (BR12); the auditor sees no salary rows in the audit log | step 4 of the same `video_demo.sql` output |
| 6:30–7:30 | EXPLAIN before/after for the composite index (8.57 ms → 0.07 ms) and the bonuses in one sentence each | `less perf/explain_results.txt`, `README.md` Final table |
| 7:30–8:00 | Where everything is: README, `docs/REPORT.pdf` | — |

`video_demo.sql` runs in one transaction that is rolled back, so it can be
shown again without rebuilding.
