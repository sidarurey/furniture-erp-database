-- =====================================================================
-- bonus/b3_window_analytics.sql — BONUS (S1): month-over-month growth and
-- 3-month moving average of sales, with window functions
--
-- NOT part of build.sh. Needs the materialized view of
-- bonus/b2_monthly_sales_mv.sql:
--   psql -X -v ON_ERROR_STOP=1 -d cmpe351 -f bonus/b2_monthly_sales_mv.sql
--   psql -X -v ON_ERROR_STOP=1 -d cmpe351 -f bonus/b3_window_analytics.sql
-- Saved output: bonus/output/b3_window_analytics.out
--
-- Definitions (net sales = invoiced, VAT excluded):
--   MoM growth %      = (this month - previous month) / previous month × 100
--                       LAG(net_sales) OVER (ORDER BY month)
--   3-month moving avg = average of this month and the two before
--                       AVG(net_sales) OVER (ORDER BY month
--                                            ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)
--
-- Two details that make the numbers right:
--   * Gaps. LAG and ROWS count ROWS, not months. If a category sold nothing
--     in a month there is no row, and LAG would compare with an older month
--     and the "3-month" window would span 4 or more months. So the months
--     are generated first (generate_series) and crossed with the categories;
--     a month without sales is a row with 0. (In the 2026 data every
--     category sold in every month, so today the grid changes no number;
--     it keeps the results right as soon as a category has an empty month.)
--   * Start of the year. January has no previous month (growth NULL), and
--     the windows of January and February hold only 1 and 2 months. The
--     column months_in_avg shows this, and the moving average is only
--     printed when the window is full (3 months).
--   * Growth from 0 is undefined: NULLIF(prev, 0) gives NULL, not an error.
-- =====================================================================
\set ON_ERROR_STOP on
\pset pager off
SET search_path = erp, public;

DO $$
BEGIN
    IF to_regclass('erp.mv_monthly_sales') IS NULL THEN
        RAISE EXCEPTION 'erp.mv_monthly_sales is missing: run bonus/b2_monthly_sales_mv.sql first';
    END IF;
END $$;

\echo '== W1: whole company: net sales per month, MoM growth and 3-month moving average'
WITH months AS (
    SELECT generate_series(min(month), max(month), interval '1 month')::date AS month
    FROM erp.mv_monthly_sales
), monthly AS (
    SELECT m.month, coalesce(sum(s.net_sales), 0) AS net_sales
    FROM months m
    LEFT JOIN erp.mv_monthly_sales s ON s.month = m.month
    GROUP BY m.month
)
SELECT to_char(month, 'YYYY-MM')                                                 AS month,
       net_sales,
       lag(net_sales) OVER w                                                     AS prev_month,
       round(100 * (net_sales - lag(net_sales) OVER w)
                 / NULLIF(lag(net_sales) OVER w, 0), 1)                          AS mom_growth_pct,
       count(*)   OVER w3                                                        AS months_in_avg,
       CASE WHEN count(*) OVER w3 = 3
            THEN round(avg(net_sales) OVER w3, 2) END                            AS moving_avg_3m,
       round(100 * (net_sales - avg(net_sales) OVER w3)
                 / NULLIF(avg(net_sales) OVER w3, 0), 1)                         AS vs_moving_avg_pct
FROM monthly
WINDOW w  AS (ORDER BY month),
       w3 AS (ORDER BY month ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)
ORDER BY month;

\echo '== W2: per product category (PARTITION BY category): every category has its own'
\echo '        previous month and its own 3-month window; months without sales count as 0'
WITH months AS (
    SELECT generate_series(min(month), max(month), interval '1 month')::date AS month
    FROM erp.mv_monthly_sales
), grid AS (                                  -- every month × every category
    SELECT m.month, c.category
    FROM months m
    CROSS JOIN (SELECT unnest(enum_range(NULL::erp.product_category)) AS category) c
), monthly AS (
    SELECT g.month, g.category, coalesce(s.net_sales, 0) AS net_sales
    FROM grid g
    LEFT JOIN erp.mv_monthly_sales s ON s.month = g.month AND s.category = g.category
)
SELECT category,
       to_char(month, 'YYYY-MM')                                                 AS month,
       net_sales,
       round(100 * (net_sales - lag(net_sales) OVER w)
                 / NULLIF(lag(net_sales) OVER w, 0), 1)                          AS mom_growth_pct,
       CASE WHEN count(*) OVER w3 = 3
            THEN round(avg(net_sales) OVER w3, 2) END                            AS moving_avg_3m
FROM monthly
WINDOW w  AS (PARTITION BY category ORDER BY month),
       w3 AS (PARTITION BY category ORDER BY month ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)
ORDER BY category, month;

\echo '== W3: for each category, the month with the strongest growth over the previous month'
\echo '        (only months where the previous month sold at least 100,000 TL, so a jump from'
\echo '        a nearly empty month does not win)'
WITH months AS (
    SELECT generate_series(min(month), max(month), interval '1 month')::date AS month
    FROM erp.mv_monthly_sales
), monthly AS (
    SELECT m.month, c.category, coalesce(s.net_sales, 0) AS net_sales
    FROM months m
    CROSS JOIN (SELECT unnest(enum_range(NULL::erp.product_category)) AS category) c
    LEFT JOIN erp.mv_monthly_sales s ON s.month = m.month AND s.category = c.category
), growth AS (
    SELECT category, month, net_sales,
           lag(net_sales) OVER (PARTITION BY category ORDER BY month) AS prev
    FROM monthly
), ranked AS (
    SELECT category, month, prev, net_sales,
           round(100 * (net_sales - prev) / prev, 1) AS mom_growth_pct,
           row_number() OVER (PARTITION BY category ORDER BY (net_sales - prev) / prev DESC) AS rn
    FROM growth
    WHERE prev >= 100000
)
SELECT category, to_char(month, 'YYYY-MM') AS best_month, prev AS prev_month_net, net_sales, mom_growth_pct
FROM ranked
WHERE rn = 1
ORDER BY mom_growth_pct DESC;

\echo '== W4: check — the window results agree with a plain self-join for the company totals'
WITH monthly AS (
    SELECT month, sum(net_sales) AS net_sales FROM erp.mv_monthly_sales GROUP BY month
), win AS (
    SELECT month,
           lag(net_sales) OVER (ORDER BY month) AS prev,
           avg(net_sales) OVER (ORDER BY month ROWS BETWEEN 2 PRECEDING AND CURRENT ROW) AS ma3
    FROM monthly
), joined AS (
    SELECT a.month,
           (SELECT b.net_sales FROM monthly b WHERE b.month = (a.month - interval '1 month')::date) AS prev,
           (SELECT avg(b.net_sales) FROM monthly b
            WHERE b.month BETWEEN (a.month - interval '2 months')::date AND a.month) AS ma3
    FROM monthly a
)
SELECT CASE WHEN count(*) = 0 THEN 'PASS LAG and the moving average equal the self-join in every month'
            ELSE 'FAIL ' || count(*) || ' months differ' END AS check_result
FROM win JOIN joined USING (month)
WHERE win.prev IS DISTINCT FROM joined.prev OR round(win.ma3, 2) <> round(joined.ma3, 2);
