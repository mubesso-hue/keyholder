#!/usr/bin/env bash
# The checks for whatever changed since the base branch. --all runs every one.
# Prints PASS, FAIL or SKIPPED for each. Exit 1 if anything failed.
set -u
cd "$(git rev-parse --show-toplevel)" || exit 1
. agent-team/config.sh
export PATH="$HOME/.local/bin:/opt/homebrew/bin:$HOME/.homebrew/bin:/usr/local/bin:$PATH"

LOGS="${TMPDIR:-/tmp}/keyholder-checks"; mkdir -p "$LOGS"
FAILED=0; SUMMARY=""
note() { SUMMARY="$SUMMARY$1
"; echo "$1"; }
run() { # name, command...
  local name="$1" log; shift
  log="$LOGS/$(echo "$name" | tr ' ' '-').log"
  if "$@" >"$log" 2>&1; then note "PASS     $name"
  else FAILED=1; note "FAIL     $name  (log: $log)"
    grep -E "error:|ERROR|failed|FAILED" "$log" | sort -u | head -15; tail -5 "$log"; fi
}
have() { command -v "$1" >/dev/null 2>&1; }

if [ "${1:-}" = "--all" ]; then CHANGED="ios/ supabase/ site/ store/ scripts/"
else CHANGED="$(git diff --name-only "origin/$BASE_BRANCH"; git ls-files --others --exclude-standard)"; fi
touched() { echo "$CHANGED" | tr ' ' '\n' | grep -qE "^($1)"; }

simulator() { # newest iOS, any iPhone
  xcrun simctl list devices available -j | python3 -c '
import json, re, sys
best = None
for runtime, items in json.load(sys.stdin)["devices"].items():
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    for d in items if m else []:
        if d["name"].startswith("iPhone"):
            key = (int(m[1]), int(m[2]), d["name"])
            best = max(best or (key, d["udid"]), (key, d["udid"]))
print(best[1] if best else "")'
}
ios_tests() { # test bundle
  xcodebuild test -project ios/Keyholder.xcodeproj -scheme Keyholder \
    -destination "id=$SIM" "-only-testing:$1" -derivedDataPath ios/DerivedData \
    CODE_SIGNING_ALLOWED=NO
}
focus_check() {
  swiftc -o "$LOGS/focus-check" ios/Shared/FocusSchedule.swift ios/Shared/AllowanceSchedule.swift \
    ios/Shared/GivenTime.swift ios/Shared/UsageMarks.swift ios/Checks/FocusCheck/main.swift && "$LOGS/focus-check"
}
database() { # a throwaway local Postgres, never the live one
  local dir port=54329 status
  dir="$(mktemp -d /tmp/khpg.XXXXXX)"
  initdb -D "$dir/data" -U postgres -A trust || return 1
  pg_ctl -D "$dir/data" -o "-p $port -k $dir -c listen_addresses=" -w start -l "$dir/log" || return 1
  env -u DATABASE_URL PGHOST="$dir" PGPORT="$port" PGUSER=postgres scripts/test_schema.sh; status=$?
  pg_ctl -D "$dir/data" -m immediate stop; rm -rf "$dir"
  return $status
}

if touched 'ios/'; then
  if have xcodebuild && have xcodegen; then
    run "Xcode project" sh -c 'cd ios && xcodegen generate'
    run "focus time rules" focus_check
    SIM="$(simulator)"
    if [ -n "$SIM" ]; then
      run "unit tests" ios_tests KeyholderTests
      run "UI tests" ios_tests KeyholderUITests
    else note "SKIPPED  unit and UI tests (no iPhone simulator installed in Xcode)"; fi
  else note "SKIPPED  iOS checks (needs Xcode and: brew install xcodegen)"; fi
fi
if touched 'supabase/|scripts/test_'; then
  if have initdb && have psql; then run "database rules" database
  else note "SKIPPED  database rules (needs: brew install postgresql@16; GitHub runs them too)"; fi
  if have deno; then
    run "server functions types" sh -c 'deno check supabase/functions/*/index.ts'
    run "server functions tests" deno test supabase/functions/_shared/
  else note "SKIPPED  server functions (needs: brew install deno; GitHub runs them too)"; fi
fi
if touched 'site/'; then run "site file versions" python3 scripts/site_versions.py --check; fi
if touched 'store/'; then run "store text" python3 scripts/check_store_text.py; fi

echo; echo "=== CHECK SUMMARY ==="
if [ -n "$SUMMARY" ]; then printf '%s' "$SUMMARY"; else echo "Nothing to check: no app, server, site or store file changed."; fi
exit $FAILED
