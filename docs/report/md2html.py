"""Minimal Markdown -> HTML converter for docs/report/REPORT.md (no extra packages needed).

Supports what the report uses: # headings, paragraphs, - / 1. lists, pipe tables,
``` code blocks, **bold**, *italic*, `code`, ![alt](img){width}, and raw HTML lines
(lines starting with '<' are copied as they are, e.g. page breaks).
The HTML is written for LibreOffice's HTML import (tables get border/cellpadding
attributes because the importer ignores most CSS).

  python3 md2html.py REPORT.md REPORT.html
"""
import html
import re
import sys

src, dst = sys.argv[1], sys.argv[2]
lines = open(src, encoding="utf-8").read().split("\n")


def inline(t):
    t = html.escape(t, quote=False)
    t = re.sub(r"!\[([^\]]*)\]\(([^)]+)\)\{(\d+)\}", r'<img src="\2" alt="\1" width="\3">', t)
    t = re.sub(r"`([^`]+)`", r'<font face="Liberation Mono" style="font-size:8.5pt">\1</font>', t)
    t = re.sub(r"\*\*([^*]+)\*\*", r"<b>\1</b>", t)
    t = re.sub(r"(?<![\w*])\*([^*\s][^*]*)\*(?![\w*])", r"<i>\1</i>", t)
    return t


def cells(row):
    row = row.strip()
    if row.startswith("|"):
        row = row[1:]
    if row.endswith("|"):
        row = row[:-1]
    return [c.strip() for c in row.split("|")]


out = ['<!DOCTYPE html><html><head><meta charset="utf-8"><title>CMPE351 Project 03 Report</title>',
       '<style>body{font-family:"Liberation Sans",Helvetica,Arial,sans-serif;font-size:10pt}'
       'h1{font-size:17pt} h2{font-size:14pt;margin-top:14pt} h3{font-size:11.5pt}'
       'td,th{font-size:8.5pt;vertical-align:top} pre{font-size:7.5pt}</style></head><body>']
i = 0
para = []


def flush():
    global para
    if para:
        out.append("<p>" + inline(" ".join(para)) + "</p>")
        para = []


while i < len(lines):
    ln = lines[i]
    if ln.startswith("```"):
        flush()
        i += 1
        code = []
        while i < len(lines) and not lines[i].startswith("```"):
            code.append(html.escape(lines[i], quote=False))
            i += 1
        out.append('<pre><font face="Liberation Mono" size="1">' + "\n".join(code) + "</font></pre>")
        i += 1
        continue
    m = re.match(r"^(#{1,4}) (.*)", ln)
    if m:
        flush()
        n = len(m.group(1))
        out.append(f"<h{n}>{inline(m.group(2))}</h{n}>")
        i += 1
        continue
    if ln.startswith("|") and i + 1 < len(lines) and re.match(r"^\|[\s:|-]+\|?\s*$", lines[i + 1]):
        flush()
        head = cells(ln)
        aligns = ["right" if c.strip().endswith(":") and not c.strip().startswith(":") else "left"
                  for c in cells(lines[i + 1])]
        t = ['<table border="1" cellspacing="0" cellpadding="3" width="100%"><thead><tr>']
        t += [f'<th align="left" bgcolor="#dde7f3">{inline(h)}</th>' for h in head]
        t.append("</tr></thead><tbody>")
        i += 2
        while i < len(lines) and lines[i].startswith("|"):
            cs = cells(lines[i])
            t.append("<tr>" + "".join(f'<td align="{aligns[k] if k < len(aligns) else "left"}">{inline(c)}</td>'
                                       for k, c in enumerate(cs)) + "</tr>")
            i += 1
        t.append("</tbody></table>")
        out.append("".join(t))
        continue
    if re.match(r"^(\s*)([-*]|\d+\.) ", ln):
        flush()
        ordered = bool(re.match(r"^\s*\d+\.", ln))
        tag = "ol" if ordered else "ul"
        out.append(f"<{tag}>")
        while i < len(lines) and re.match(r"^(\s*)([-*]|\d+\.) ", lines[i]):
            item = re.sub(r"^\s*([-*]|\d+\.) ", "", lines[i])
            i += 1
            while i < len(lines) and lines[i].startswith("  ") and not re.match(r"^\s*([-*]|\d+\.) ", lines[i]):
                item += " " + lines[i].strip()
                i += 1
            out.append(f"<li>{inline(item)}</li>")
        out.append(f"</{tag}>")
        continue
    if ln.startswith("<"):
        flush()
        out.append(ln)
        i += 1
        continue
    if not ln.strip():
        flush()
        i += 1
        continue
    para.append(ln.strip())
    i += 1
flush()
out.append("</body></html>")
open(dst, "w", encoding="utf-8").write("\n".join(out) + "\n")
