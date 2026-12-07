#!/usr/bin/env bash
# Builds docs/REPORT.pdf from docs/report/REPORT.md.
# Needs LibreOffice (HTML -> PDF) and macOS's PDF join tool; docs/ER.pdf (built by
# docs/er/build_er.sh) is appended as Appendix A (ER diagram) and B (relational schema).
#   docs/report/build_report.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
soffice="${SOFFICE:-/Applications/LibreOffice.app/Contents/MacOS/soffice}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
python3 docs/report/md2html.py docs/report/REPORT.md "$tmp/REPORT.html"
"$soffice" --headless --convert-to pdf:writer_pdf_Export --infilter="HTML (StarWriter)" \
    "$tmp/REPORT.html" --outdir "$tmp" > /dev/null 2>&1
"/System/Library/Automator/Combine PDF Pages.action/Contents/MacOS/join" -o docs/REPORT.pdf "$tmp/REPORT.pdf" docs/ER.pdf
echo "docs/REPORT.pdf written"
