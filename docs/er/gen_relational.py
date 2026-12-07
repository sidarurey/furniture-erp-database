"""Generates the relational schema diagram (page 2 of docs/ER.pdf) from a built database.

  python3 docs/er/gen_relational.py <database> docs/er/relational.dot

It reads the catalog of schema erp (tables built by build.sh only: the bonus
objects mv_* are left out), so the picture always matches sql/01_schema.sql.
PK columns are underlined, FK columns are marked FK, every foreign key is an arrow
from the referencing table to the referenced table, labelled with its ON DELETE rule.
"""
import subprocess
import sys

db, out_path = sys.argv[1], sys.argv[2]


def q(sql):
    r = subprocess.run(["psql", "-X", "-d", db, "-At", "-F", "\t", "-c", sql],
                       check=True, capture_output=True, text=True)
    return [line.split("\t") for line in r.stdout.splitlines() if line]


TABLES = "SELECT c.oid FROM pg_class c WHERE c.relnamespace = 'erp'::regnamespace AND c.relkind IN ('r','p') AND c.relname NOT LIKE 'mv\\_%' AND NOT c.relispartition"

cols = q(f"""
SELECT c.relname, a.attname, format_type(a.atttypid, a.atttypmod), a.attnotnull,
       EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = c.oid AND k.contype = 'p' AND a.attnum = ANY (k.conkey)),
       EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = c.oid AND k.contype = 'f' AND a.attnum = ANY (k.conkey))
FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
WHERE c.oid IN ({TABLES})
ORDER BY c.relname, a.attnum""")

fks = q(f"""
SELECT c.relname, f.relname,
       (SELECT string_agg(a.attname, ', ' ORDER BY u.n) FROM unnest(k.conkey) WITH ORDINALITY u(attnum, n)
          JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = u.attnum),
       CASE k.confdeltype WHEN 'c' THEN 'CASCADE' WHEN 'n' THEN 'SET NULL' WHEN 'r' THEN 'RESTRICT'
                          WHEN 'd' THEN 'SET DEFAULT' ELSE 'NO ACTION' END
FROM pg_constraint k JOIN pg_class c ON c.oid = k.conrelid JOIN pg_class f ON f.oid = k.confrelid
WHERE k.contype = 'f' AND c.oid IN ({TABLES})
ORDER BY 1, 2, 3""")


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def short(t):
    return (t.replace("character varying", "varchar").replace("timestamp with time zone", "timestamptz")
             .replace("erp.", ""))


tables = {}
for t, name, typ, notnull, pk, fk in cols:
    tables.setdefault(t, []).append((name, short(typ), notnull == "t", pk == "t", fk == "t"))

o = []
w = o.append
w("// Relational schema of erp, generated from the catalog by docs/er/gen_relational.py")
w("digraph REL {")
w('  graph [rankdir=LR, splines=true, overlap=false, nodesep=0.25, ranksep=0.9, fontname="Helvetica", fontsize=22, labelloc=t,')
w(f'         label=<<B>Çınar Furniture Works — relational schema (ER mapped to {len(tables)} tables)</B><BR/>'
  '<FONT POINT-SIZE="13">generated from the database built by build.sh · <U>underlined</U> = primary key · FK = foreign key · '
  'arrow = FK to the referenced table, label = ON DELETE rule (NO ACTION = default) · * = NOT NULL</FONT>>];')
w('  node [shape=plaintext, fontname="Helvetica", fontsize=10];')
w('  edge [fontname="Helvetica", fontsize=9, color="#555555", fontcolor="#b00000", arrowsize=0.7];')
for t, cs in tables.items():
    rows = []
    for name, typ, nn, pk, fk in cs:
        n = f"<U>{esc(name)}</U>" if pk else esc(name)
        tag = '<FONT COLOR="#b00000"> FK</FONT>' if fk else ""
        rows.append(f'<TR><TD ALIGN="LEFT" PORT="{name}">{n}{"*" if nn and not pk else ""}{tag}</TD>'
                    f'<TD ALIGN="LEFT"><FONT COLOR="#555555">{esc(typ)}</FONT></TD></TR>')
    w(f'  {t} [label=<<TABLE BORDER="1" CELLBORDER="0" CELLSPACING="0" CELLPADDING="2">'
      f'<TR><TD COLSPAN="2" BGCOLOR="#d9e8fb"><B>{t}</B></TD></TR>{"".join(rows)}</TABLE>>];')
for child, parent, ccols, rule in fks:
    first = ccols.split(", ")[0]
    w(f'  {child}:{first} -> {parent} [label="{esc(ccols)}\\n{rule}"];')
w("}")
open(out_path, "w").write("\n".join(o) + "\n")
print(f"{len(tables)} tables, {len(fks)} foreign keys")
