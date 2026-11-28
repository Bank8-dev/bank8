#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
# SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
# SPDX-FileCopyrightText: Copyright Contributors to the Bank8 Group
# SPDX-License-Identifier: Apache-2.0
#
# Run a service's DB-backed test suites against the live bank8 database.
#
# Why this exists: pg_hba for the bank8 database is `hostssl`/`cert` only, so
# a DSN with a password cannot connect - the connection must present the
# service's own workload certificate. Because the DSNs also are not exported
# into a plain shell, the DB suites otherwise take their runtime-skip path and
# `cargo test` reports them as passing without ever touching PostgreSQL. That
# is a false green: several genuine schema defects were hidden by it.
#
# Usage: scripts/test-db.sh [bank8-<service> ...] [-- <cargo test args>]
# With no service argument, every service is run.
set -uo pipefail

ROOT="${SENTIN8_ROOT:-/home/hamid/dev/sentin8}"
BANK8="$ROOT/bank8"
CERTS="$ROOT/.run/secrets/m2m-credentials"
CA="$ROOT/.run/secrets/acme-ca/root-ca.crt"

if [ ! -d "$CERTS" ]; then
    echo "error: workload certificates not found at $CERTS" >&2
    echo "       start the platform once so captain issues them, then retry." >&2
    exit 2
fi

services=()
cargo_args=()
seen_sep=0
for arg in "$@"; do
    if [ "$arg" = "--" ]; then
        seen_sep=1
        continue
    fi
    if [ "$seen_sep" = 1 ]; then
        cargo_args+=("$arg")
    else
        services+=("$arg")
    fi
done

if [ ${#services[@]} -eq 0 ]; then
    services=(bank8-ledger bank8-payments bank8-reporting bank8-risk \
              bank8-compliance bank8-accounting bank8-lending bank8-branch)
fi

failed=0
for svc in "${services[@]}"; do
    short="${svc#bank8-}"
    role="bank8_${short}_service"
    cert="$CERTS/bank8_${short}.crt"
    key="$CERTS/bank8_${short}.key"

    if [ ! -f "$cert" ] || [ ! -f "$key" ]; then
        echo "── $svc: no workload certificate, skipping ──" >&2
        continue
    fi

    # pg_hba is hostssl/cert: the certificate CN must be the DB role.
    dsn="postgres://${role}@127.0.0.1:5432/bank8?sslcert=${cert}&sslkey=${key}&sslrootcert=${CA}&sslmode=verify-ca"
    var="BANK8_$(echo "$short" | tr '[:lower:]-' '[:upper:]_')_DATABASE_URL"

    # A few suites verify a *cross-service* contract and therefore read another
    # service's schema (e.g. lending's money-path test asserts the ledger's
    # seeded accounts). Export every service DSN so those suites can reach the
    # schema they are asserting against.
    extra_env=()
    for peer in ledger payments reporting risk compliance accounting lending branch; do
        peer_role="bank8_${peer}_service"
        peer_cert="$CERTS/bank8_${peer}.crt"
        peer_key="$CERTS/bank8_${peer}.key"
        [ -f "$peer_cert" ] || continue
        peer_var="BANK8_$(echo "$peer" | tr '[:lower:]' '[:upper:]')_DATABASE_URL"
        peer_dsn="postgres://${peer_role}@127.0.0.1:5432/bank8?sslcert=${peer_cert}&sslkey=${peer_key}&sslrootcert=${CA}&sslmode=verify-ca"
        extra_env+=("$peer_var=$peer_dsn")
    done

    echo "── $svc ──"
    ( cd "$BANK8/$svc" && env "$var=$dsn" DATABASE_URL="$dsn" "${extra_env[@]}" \
        cargo test --offline "${cargo_args[@]}" 2>&1 ) \
        | grep -E "^(test |test result|error|thread|running )" || true

    if ! ( cd "$BANK8/$svc" && env "$var=$dsn" DATABASE_URL="$dsn" "${extra_env[@]}" \
        cargo test --offline "${cargo_args[@]}" >/dev/null 2>&1 ); then
        echo "   FAILED: $svc" >&2
        failed=1
    fi
done

if [ "$failed" != 0 ]; then
    echo ""
    echo "One or more DB suites failed." >&2
    exit 1
fi

echo ""
echo "All DB-backed suites passed."
