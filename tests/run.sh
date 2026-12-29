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
"$py" tests/windows.py "$tmp/windows.lua" "$tmp/ext/spell_fixes.xml"
for t in "comparison|tests/sheet_refresh.lua" "window|tests/window_test.lua $tmp/ext $tmp/windows.lua" "cases|tests/cases_test.lua $tmp/ext $tmp/windows.lua"; do
  # shellcheck disable=SC2086
  lua ${t#*|} > "$tmp/lua.log" 2>&1 || { grep -v '^ok' "$tmp/lua.log"; exit 1; }
  echo "${t%%|*}: $(grep -c '^ok' "$tmp/lua.log") checks passed"
done
"$py" tests/test_tools.py
