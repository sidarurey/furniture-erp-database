#!/usr/bin/env bash
# Rebuilds docs/ER.pdf (page 1: Chen ER diagram, final; page 2: relational schema
# read from a database built by build.sh). Needs graphviz (dot) and macOS's PDF join tool.
#   docs/er/build_er.sh [database]      (default: cmpe351_build)
set -euo pipefail
cd "$(dirname "$0")/../.."
db="${1:-cmpe351_build}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
python3 docs/er/gen_er.py docs/er/er_final.dot final
python3 docs/er/gen_relational.py "$db" docs/er/relational.dot
dot -Tpdf docs/er/er_final.dot -o "$tmp/1.pdf"
dot -Tpdf docs/er/relational.dot -o "$tmp/2.pdf"
"/System/Library/Automator/Combine PDF Pages.action/Contents/MacOS/join" -o docs/ER.pdf "$tmp/1.pdf" "$tmp/2.pdf"
echo "docs/ER.pdf written"
