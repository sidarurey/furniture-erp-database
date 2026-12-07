/*
 * bonus/client/erp_client.c — BONUS: a small client program that calls the
 * ERP procedures with PARAMETERIZED queries (libpq, PQexecParams).
 *
 * Build (libpq comes with PostgreSQL, nothing else is needed):
 *   cc -Wall -o bonus/client/erp_client bonus/client/erp_client.c \
 *      -I"$(pg_config --includedir)" -L"$(pg_config --libdir)" -lpq
 *
 * Connection: the usual libpq environment (PGDATABASE, PGUSER, PGHOST …),
 * or "-d <conninfo>" as the first argument. Log in as a demo employee and
 * the database's own rules apply to the program: the grants of the role,
 * row-level security (a sales clerk sees only the own customers' orders)
 * and the checks inside the procedures.
 *
 *   PGUSER=mert.kaya erp_client -d cmpe351 orders C-003
 *   PGUSER=mert.kaya erp_client -d cmpe351 new-order SO-2026-9901 C-003 IST P-CH-001 2
 *   PGUSER=mert.kaya erp_client -d cmpe351 confirm SO-2026-9901
 *   PGUSER=emre.kurt erp_client -d cmpe351 ship SO-2026-9901
 *   PGUSER=emre.kurt erp_client -d cmpe351 receive 12 5
 *   PGUSER=mert.kaya erp_client -d cmpe351 injection-demo "C-003' OR '1'='1"
 *
 * WHY PARAMETERS (SQL injection)
 * Every value typed by the user goes into the query as a PARAMETER ($1,
 * $2 …): PQexecParams sends the SQL text and the values in separate
 * fields of the protocol message. The server parses and plans the SQL
 * text BEFORE it sees the values, so a value can never change the
 * statement — "C-003' OR '1'='1" is just a customer number that does not
 * exist. If the program instead glued the value into the SQL text
 * ("... WHERE customer_no = '" + input + "'"), the quote in the input
 * would end the string literal and the rest would become SQL: the
 * condition becomes always true and every customer is returned, and with
 * PQexec (which accepts several statements) "x'; DROP TABLE ...; --"
 * would even run a second statement. PQexecParams also accepts only ONE
 * statement per call. The command "injection-demo" shows both side by
 * side; the unsafe version runs only inside a READ ONLY transaction that
 * is rolled back, and input with ';' is only printed, never run.
 * Parameters protect VALUES. Identifiers (table or column names) cannot be
 * parameters; this program never builds them from user input.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libpq-fe.h>

static PGconn *conn;

/* print a failed result with SQLSTATE, message, detail and hint */
static void print_error(const PGresult *res)
{
    const char *state  = PQresultErrorField(res, PG_DIAG_SQLSTATE);
    const char *msg    = PQresultErrorField(res, PG_DIAG_MESSAGE_PRIMARY);
    const char *detail = PQresultErrorField(res, PG_DIAG_MESSAGE_DETAIL);
    const char *hint   = PQresultErrorField(res, PG_DIAG_MESSAGE_HINT);
    fprintf(stderr, "ERROR [%s]: %s\n", state ? state : "?", msg ? msg : PQerrorMessage(conn));
    if (detail && *detail) fprintf(stderr, "  DETAIL: %s\n", detail);
    if (hint && *hint)     fprintf(stderr, "  HINT:   %s\n", hint);
}

/* the server's NOTICE messages (the procedures report what they did) */
static void on_notice(void *arg, const PGresult *res)
{
    (void) arg;
    printf("NOTICE: %s", PQresultErrorField(res, PG_DIAG_MESSAGE_PRIMARY));
    printf("\n");
}

/* run one parameterized statement; returns the result or NULL on error */
static PGresult *run(const char *sql, int n, const char *const *values)
{
    PGresult *res = PQexecParams(conn, sql, n, NULL, values, NULL, NULL, 0);
    ExecStatusType st = PQresultStatus(res);
    if (st != PGRES_COMMAND_OK && st != PGRES_TUPLES_OK) {
        print_error(res);
        PQclear(res);
        return NULL;
    }
    return res;
}

static void print_rows(const PGresult *res)
{
    int rows = PQntuples(res), cols = PQnfields(res);
    for (int c = 0; c < cols; c++) printf("%s%s", c ? " | " : "", PQfname(res, c));
    printf("\n");
    for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++)
            printf("%s%s", c ? " | " : "", PQgetisnull(res, r, c) ? "NULL" : PQgetvalue(res, r, c));
        printf("\n");
    }
    printf("(%d row%s)\n", rows, rows == 1 ? "" : "s");
}

/* order_no -> order_id (through RLS: a clerk finds only the own orders) */
static int find_order(const char *order_no, char *id_out, size_t size)
{
    const char *p[1] = { order_no };
    PGresult *res = run("SELECT order_id FROM erp.sales_order WHERE order_no = $1", 1, p);
    if (!res) return 0;
    if (PQntuples(res) == 0) {
        fprintf(stderr, "ERROR: sales order %s not found (or not visible to %s)\n", order_no, PQuser(conn));
        PQclear(res);
        return 0;
    }
    snprintf(id_out, size, "%s", PQgetvalue(res, 0, 0));
    PQclear(res);
    return 1;
}

static int cmd_orders(const char *customer_no)
{
    const char *p[1] = { customer_no };
    PGresult *res = run(
        "SELECT o.order_no, o.order_date, o.status, o.total_amount "
        "FROM erp.sales_order o JOIN erp.customer c ON c.customer_id = o.customer_id "
        "WHERE c.customer_no = $1 "
        "ORDER BY o.order_date DESC, o.order_no DESC LIMIT 10", 1, p);
    if (!res) return 1;
    print_rows(res);
    PQclear(res);
    return 0;
}

/* a DRAFT order with one line, in ONE transaction: both rows or none */
static int cmd_new_order(const char *order_no, const char *customer_no, const char *wh,
                         const char *product_code, const char *qty)
{
    PGresult *res;
    const char *p_order[3] = { order_no, customer_no, wh };
    const char *p_line[3]  = { order_no, product_code, qty };

    PQclear(PQexec(conn, "BEGIN"));
    res = run("INSERT INTO erp.sales_order (order_no, customer_id, sales_rep_id, warehouse_id) "
              "SELECT $1, c.customer_id, c.sales_rep_id, w.warehouse_id "
              "FROM erp.customer c, erp.warehouse w "
              "WHERE c.customer_no = $2 AND w.code = $3", 3, p_order);
    if (res && strcmp(PQcmdTuples(res), "1") != 0) {
        fprintf(stderr, "ERROR: unknown customer %s or warehouse %s\n", customer_no, wh);
        PQclear(res);
        res = NULL;
    }
    if (res) {
        PQclear(res);
        /* unit_price is filled from the list price by trigger 4 (BR4) */
        res = run("INSERT INTO erp.sales_order_line (order_id, line_no, product_id, quantity) "
                  "SELECT o.order_id, 1, i.item_id, $3::numeric "
                  "FROM erp.sales_order o, erp.item i "
                  "WHERE o.order_no = $1 AND i.item_code = $2", 3, p_line);
        if (res && strcmp(PQcmdTuples(res), "1") != 0) {
            fprintf(stderr, "ERROR: unknown product %s\n", product_code);
            PQclear(res);
            res = NULL;
        }
    }
    if (!res) {
        PQclear(PQexec(conn, "ROLLBACK"));
        fprintf(stderr, "rolled back: no order was created\n");
        return 1;
    }
    PQclear(res);
    PQclear(PQexec(conn, "COMMIT"));
    printf("draft order %s created for %s: %s x %s from %s\n", order_no, customer_no, qty, product_code, wh);
    return cmd_orders(customer_no);
}

/* CALL a procedure that takes the order id */
static int cmd_call_order(const char *proc_sql, const char *order_no)
{
    char id[32];
    if (!find_order(order_no, id, sizeof id)) return 1;
    const char *p[1] = { id };
    PGresult *res = run(proc_sql, 1, p);
    if (!res) return 1;
    PQclear(res);
    const char *q[1] = { order_no };
    res = run("SELECT order_no, status, total_amount, confirmed_at, shipped_at "
              "FROM erp.sales_order WHERE order_no = $1", 1, q);
    if (!res) return 1;
    print_rows(res);
    PQclear(res);
    return 0;
}

static int cmd_receive(const char *po_line_id, const char *qty)
{
    const char *p[2] = { po_line_id, qty };
    PGresult *res = run("CALL erp.receive_purchase_order_line($1::integer, $2::numeric)", 2, p);
    if (!res) return 1;
    PQclear(res);
    return 0;
}

static int cmd_injection_demo(const char *input)
{
    const char *safe_sql = "SELECT customer_no, name, city FROM erp.customer WHERE customer_no = $1";
    const char *p[1] = { input };
    PGresult *res;

    printf("input: %s\n\n", input);

    printf("1. PARAMETERIZED (what every command of this program does)\n");
    printf("   SQL text : %s\n   $1       : %s\n", safe_sql, input);
    res = run(safe_sql, 1, p);
    if (res) { print_rows(res); PQclear(res); }

    size_t len = strlen(input) + 200;
    char *unsafe_sql = malloc(len);
    snprintf(unsafe_sql, len,
             "SELECT customer_no, name, city FROM erp.customer WHERE customer_no = '%s'", input);
    printf("\n2. UNSAFE string concatenation (shown for comparison only)\n");
    printf("   SQL text : %s\n", unsafe_sql);
    if (strchr(input, ';')) {
        printf("   NOT RUN: the input contains ';' and would run a second statement through PQexec.\n");
    } else {
        /* read only and rolled back: the demonstration can never change data */
        PQclear(PQexec(conn, "BEGIN TRANSACTION READ ONLY"));
        res = PQexec(conn, unsafe_sql);
        if (PQresultStatus(res) == PGRES_TUPLES_OK) {
            int n = PQntuples(res);
            printf("   returned %d row%s, e.g. %s %s\n", n, n == 1 ? "" : "s",
                   n ? PQgetvalue(res, 0, 0) : "", n ? PQgetvalue(res, 0, 1) : "");
        } else {
            print_error(res);
        }
        PQclear(res);
        PQclear(PQexec(conn, "ROLLBACK"));
    }
    free(unsafe_sql);
    return 0;
}

static int usage(void)
{
    fprintf(stderr,
        "usage: erp_client [-d conninfo] <command> ...\n"
        "  orders <customer_no>\n"
        "  new-order <order_no> <customer_no> <warehouse_code> <product_code> <qty>\n"
        "  confirm <order_no>          CALL erp.confirm_sales_order\n"
        "  ship <order_no>             CALL erp.ship_sales_order\n"
        "  receive <po_line_id> <qty>  CALL erp.receive_purchase_order_line\n"
        "  injection-demo <text>       parameterized vs concatenated query\n");
    return 2;
}

int main(int argc, char **argv)
{
    const char *conninfo = "";
    int a = 1;
    setvbuf(stdout, NULL, _IOLBF, 0);     /* keep stdout and stderr lines in order */
    if (argc > 2 && strcmp(argv[1], "-d") == 0) { conninfo = argv[2]; a = 3; }
    if (argc - a < 1) return usage();

    /* like psql -d: a database name or a full conninfo string / URI */
    const char *keys[] = { "dbname", NULL };
    const char *vals[] = { conninfo, NULL };
    conn = PQconnectdbParams(keys, vals, 1);
    if (PQstatus(conn) != CONNECTION_OK) {
        fprintf(stderr, "connection failed: %s", PQerrorMessage(conn));
        PQfinish(conn);
        return 1;
    }
    PQsetNoticeReceiver(conn, on_notice, NULL);
    /* never depend on the caller's search_path */
    PQclear(PQexec(conn, "SET search_path = pg_catalog"));
    printf("connected to %s as %s\n", PQdb(conn), PQuser(conn));

    const char *cmd = argv[a];
    int n = argc - a - 1;
    char **arg = argv + a + 1;
    int rc;
    if      (!strcmp(cmd, "orders") && n == 1)         rc = cmd_orders(arg[0]);
    else if (!strcmp(cmd, "new-order") && n == 5)      rc = cmd_new_order(arg[0], arg[1], arg[2], arg[3], arg[4]);
    else if (!strcmp(cmd, "confirm") && n == 1)        rc = cmd_call_order("CALL erp.confirm_sales_order($1::integer)", arg[0]);
    else if (!strcmp(cmd, "ship") && n == 1)           rc = cmd_call_order("CALL erp.ship_sales_order($1::integer)", arg[0]);
    else if (!strcmp(cmd, "receive") && n == 2)        rc = cmd_receive(arg[0], arg[1]);
    else if (!strcmp(cmd, "injection-demo") && n == 1) rc = cmd_injection_demo(arg[0]);
    else                                               rc = usage();

    PQfinish(conn);
    return rc;
}
