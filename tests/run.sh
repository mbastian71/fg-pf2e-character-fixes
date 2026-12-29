#!/usr/bin/env bash
# All tests: the extension with a stub database, and the two tools with made-up characters. Needs lua and the .venv.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
py=.venv/bin/python; [ -x "$py" ] || py=python3
"$py" build.py --known --dist "$tmp" >/dev/null
"$py" -m zipfile -e "$tmp/character-fixes.ext" "$tmp/ext"
lua tests/runtime_test.lua "$tmp/ext/scripts/" > "$tmp/lua.log" || { cat "$tmp/lua.log"; exit 1; }
if grep '^FAIL' "$tmp/lua.log" || ! grep -q '^ALL OK' "$tmp/lua.log"; then tail -5 "$tmp/lua.log"; exit 1; fi
echo "extension: $(grep -c '^ok' "$tmp/lua.log") checks passed"
"$py" tests/test_tools.py
