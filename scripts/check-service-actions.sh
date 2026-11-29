#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
# SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
# SPDX-FileCopyrightText: Copyright Contributors to the Bank8 Group
# SPDX-License-Identifier: Apache-2.0
#
# Guard: every registered service action must address a route the service serves.
#
# Why this exists. `SERVICE_ACTIONS` in `src/registration.rs` is what the BFF
# action proxy and Sentin8:AI's http_action tool dispatch call. It is separate
# from the router, so nothing ever checked the two agreed, and two live defects
# survived review:
#
#   * bank8-reporting advertised `POST /v1/runs`, but `/v1/runs` is GET-only
#     (list). The write action pointed at an endpoint that would have rejected
#     it with 405.
#   * bank8-compliance advertised `POST /v1/cases`, which is not a route at all -
#     the real one is `/v1/cases/{id}/conclude`.
#
# Both were invisible because a wrong endpoint is only discovered by calling it,
# and these are called by an agent, not by a test.
#
# What is checked:
#   1. Method and route shape match a route declared in `src/server.rs`, with
#      `{placeholder}` segments compared as wildcards - the ROUTE is axum's, the
#      ENDPOINT is a URL template.
#   2. A path placeholder is named identically to the route's, because the caller
#      expands it from the request's path parameters. `{id}` against a `{run_id}`
#      route never substitutes and 404s at runtime while looking correct here.
set -uo pipefail

BANK8="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail=0
checked=0

# Extract (method, endpoint) pairs from a registration.rs SERVICE_ACTIONS block.
# The entries are plain struct literals, so field order is stable in this repo;
# both `method:` and `endpoint:` are read per entry to keep them paired.
pairs_for() {
    awk '
        /ServiceActionEntry[[:space:]]*\{/ { inentry = 1; method = ""; endpoint = ""; next }
        inentry && /method:[[:space:]]*"/ {
            match($0, /method:[[:space:]]*"[A-Z]+"/)
            method = substr($0, RSTART, RLENGTH)
            gsub(/method:[[:space:]]*"|"/, "", method)
        }
        inentry && /endpoint:[[:space:]]*"/ {
            match($0, /endpoint:[[:space:]]*"[^"]*"/)
            endpoint = substr($0, RSTART, RLENGTH)
            gsub(/endpoint:[[:space:]]*"|"/, "", endpoint)
        }
        inentry && /^[[:space:]]*\}[,;]/ {
            if (method != "" && endpoint != "") print method " " endpoint
            inentry = 0
        }
    ' "$1"
}

# Route shapes from server.rs as "METHOD PATH" with placeholders kept.
routes_for() {
    # Join `.route("path", get(..))` / `post(..)` chains, possibly multi-line.
    tr -d '\n' < "$1" \
        | grep -o '\.route([[:space:]]*"[^"]*"[[:space:]]*,[[:space:]]*[a-z_]*' \
        | sed -E 's/\.route\([[:space:]]*"([^"]*)"[[:space:]]*,[[:space:]]*([a-z_]*)/\2 \1/' \
        | sed -E 's/^(get|post|put|delete|patch)$/\U\1/'
}

placeholders() {
    grep -oE '\{[a-zA-Z_][a-zA-Z0-9_]*\}' <<<"$1" | tr -d '{}' | sort | tr '\n' ',' | sed 's/,$//'
}

for dir in "$BANK8"/bank8-*/; do
    [ -f "$dir/Cargo.toml" ] || continue
    reg="$dir/src/registration.rs"
    server="$dir/src/server.rs"
    [ -f "$reg" ] && [ -f "$server" ] || continue

    pairs="$(pairs_for "$reg")"
    [ -n "$pairs" ] || continue

    name="$(basename "$dir")"
    routes="$(routes_for "$server")"

    while IFS=' ' read -r method endpoint; do
        [ -n "${method:-}" ] || continue
        checked=$((checked + 1))

        # Compare paths with every placeholder normalised to a wildcard, but keep
        # the placeholder NAMES for the second check.
        norm_endpoint="$(sed -E 's/\{[a-zA-Z_][a-zA-Z0-9_]*\}/{}/g' <<<"$endpoint")"

        matched=""
        while IFS=' ' read -r rmethod rpath; do
            [ -n "${rmethod:-}" ] || continue
            norm_route="$(sed -E 's/\{[a-zA-Z_][a-zA-Z0-9_]*\}/{}/g' <<<"$rpath")"
            if [ "${rmethod^^}" = "${method^^}" ] && [ "$norm_route" = "$norm_endpoint" ]; then
                matched="$rpath"
                break
            fi
        done <<<"$routes"

        if [ -z "$matched" ]; then
            echo "FAIL: $name registers $method $endpoint but serves no such route" >&2
            # Point at the closest same-method route to make the fix obvious.
            near="$(grep -iE "^${method}\b" <<<"$routes" | head -3 | sed 's/^/        served: /')"
            [ -n "$near" ] && printf '%s\n' "$near" >&2
            fail=1
            continue
        fi

        # Placeholder names must agree, or the caller cannot substitute them.
        pe="$(placeholders "$endpoint")"
        pr="$(placeholders "$matched")"
        if [ "$pe" != "$pr" ]; then
            echo "FAIL: $name $method $endpoint placeholder names {$pe} do not match the route's {$pr}" >&2
            echo "        a caller expands these from path parameters, so a renamed one 404s at runtime" >&2
            fail=1
        fi
    done <<<"$pairs"
done

if [ "$checked" -eq 0 ]; then
    echo "FAIL: no registered service actions were found to check" >&2
    exit 1
fi
if [ "$fail" -ne 0 ]; then
    echo "" >&2
    echo "A registered action is what an agent or the BFF proxy calls; a wrong" >&2
    echo "endpoint is only discovered at runtime, by a caller, against production." >&2
    exit 1
fi
echo "service actions: all $checked registered actions match a served route"
