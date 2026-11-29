#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
# SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
# SPDX-FileCopyrightText: Copyright Contributors to the Bank8 Group
# SPDX-License-Identifier: Apache-2.0
#
# Guard: a DB-backed test suite must NEVER report success without connecting.
#
# Every `db_invariants`/`db_handlers` suite takes a runtime-skip path when the
# DSN is absent. That is convenient on a bare checkout and dangerous in CI: it
# reported 7 broken tests as passing for months. The skip path is now gated on
# an explicit opt-in (`BANK8_TEST_ALLOW_DB_SKIP=1`), so:
#
#   * CI (no opt-in)                    → a missing DSN FAILS the suite
#   * local dev on a bare checkout      → export BANK8_TEST_ALLOW_DB_SKIP=1
#
# This script proves the guard actually bites, so the guard itself cannot rot.
set -uo pipefail

BANK8="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
failed=0

say() { printf '  %s\n' "$1"; }

echo "── DB-skip guard ──"

# 1. Every DB suite must consult the opt-in, not merely print and return.
#
# Selected by CONTENT (any test file that builds a pool), not by filename: the
# suites are not all called db_*.rs - money_path.rs and core_forwarding.rs are
# just as database-backed, and selecting by name missed them when the CI rule
# was introduced.
suites=()
while IFS= read -r f; do
    suites+=("$f")
done < <(grep -rl 'fn required_dsn' "$BANK8"/bank8-*/tests/*.rs 2>/dev/null | sort)

if [ ${#suites[@]} -eq 0 ]; then
    echo "  FAIL: no DB test suites found (expected tests with required_dsn)" >&2
    exit 1
fi

for f in "${suites[@]}"; do
    rel="${f#"$BANK8"/}"
    if ! grep -q 'BANK8_TEST_ALLOW_DB_SKIP' "$f"; then
        say "FAIL $rel does not honour BANK8_TEST_ALLOW_DB_SKIP"
        failed=1
    elif ! grep -q 'var("CI")' "$f"; then
        # CI has no database by construction, so the suite must recognise it
        # there. Without this the suite fails closed on every push.
        say "FAIL $rel does not recognise CI as a database-free context"
        failed=1
    else
        say "ok   $rel"
    fi
done

# 2. With the DSN cleared and no opt-in, a DB suite must FAIL. This is the
#    behaviour the guard exists for, so it is asserted rather than assumed.
echo "── guard behaviour ──"
probe="$BANK8/bank8-accounting"
if [ -d "$probe" ]; then
    out="$(
        cd "$probe" \
        && env -u BANK8_ACCOUNTING_DATABASE_URL -u DATABASE_URL \
               -u BANK8_TEST_ALLOW_DB_SKIP -u CI \
               cargo test --offline --test db_invariants 2>&1
    )"
    if printf '%s' "$out" | grep -q 'test result: ok'; then
        echo "  FAIL: db_invariants passed without a database and without the opt-in" >&2
        failed=1
    else
        say "ok   db_invariants refuses to pass without a database"
    fi

    # 3. With the explicit opt-in, the skip path is allowed (bare checkout).
    out="$(
        cd "$probe" \
        && env -u BANK8_ACCOUNTING_DATABASE_URL -u DATABASE_URL \
               BANK8_TEST_ALLOW_DB_SKIP=1 \
               cargo test --offline --test db_invariants 2>&1
    )"
    if printf '%s' "$out" | grep -q 'test result: ok'; then
        say "ok   db_invariants skips on demand when explicitly allowed"
    else
        echo "  FAIL: the opt-in did not allow a bare-checkout skip" >&2
        failed=1
    fi
else
    echo "  FAIL: probe service bank8-accounting not found" >&2
    failed=1
fi

echo ""
if [ "$failed" != 0 ]; then
    echo "DB-skip guard FAILED." >&2
    exit 1
fi
echo "DB-skip guard passed: a missing database can never be silently green."
