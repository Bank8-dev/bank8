#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
# SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
# SPDX-FileCopyrightText: Copyright Contributors to the Bank8 Group
# SPDX-License-Identifier: Apache-2.0
#
# Guard: every service's /v1/health must report the BINARY's version and build.
#
# Why this exists: Sentin8:Captain's monitor probes /v1/health and reads the two
# TOP-LEVEL keys `version` and `build` off the response body. A service that
# returns only `{status, service}` is perfectly healthy and serving traffic, so
# nothing fails - it just shows a blank VERSION in `make status`. Three services
# (accounting, branch, lending) shipped that way and were invisible.
#
# This is a static check on purpose: it needs no running fleet, so it can run in
# `make test` and in CI on every push.
set -uo pipefail

BANK8="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail=0
checked=0
for dir in "$BANK8"/bank8-*/; do
    [ -f "$dir/Cargo.toml" ] || continue
    # Only services that expose a health route.
    grep -rqs '"/v1/health"' "$dir/src" || continue
    checked=$((checked + 1))
    name="$(basename "$dir")"

    # Extract the health handler BODY and require both build-identity fields in
    # it. Matching by file is wrong: a service may have `fn health` in one file
    # and an unrelated `fn healthcheck_*` test in another, and the first file
    # found is not necessarily the handler.
    body="$(awk '/pub async fn health[[:space:]]*\(/{f=1} f{print} f&&/^}/{exit}' \
        "$(grep -rl 'pub async fn health[[:space:]]*(' "$dir/src" 2>/dev/null | head -1)" 2>/dev/null)"
    if [ -z "$body" ]; then
        echo "FAIL: $name has a /v1/health route but no pub async fn health" >&2
        fail=1
        continue
    fi
    if ! printf '%s' "$body" | grep -qs 'build_info::id()'; then
        echo "FAIL: $name health handler does not report a version" >&2
        fail=1
    fi
    if ! printf '%s' "$body" | grep -qs 'build_info::build_hash()'; then
        echo "FAIL: $name health handler does not report a build hash" >&2
        fail=1
    fi
done

if [ "$checked" -eq 0 ]; then
    echo "FAIL: no services with a /v1/health route were found" >&2
    exit 1
fi
if [ "$fail" -ne 0 ]; then
    echo "" >&2
    echo "Captain's VERSION column reads these keys; a service that omits them" >&2
    echo "shows blank in make status while looking healthy." >&2
    exit 1
fi
echo "health: all $checked services report version + build"
