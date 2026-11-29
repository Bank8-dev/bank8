#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
# SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
# SPDX-FileCopyrightText: Copyright Contributors to the Bank8 Group
# SPDX-License-Identifier: Apache-2.0
#
# Guard: every Rust repo must pass CI's BLOCKING gates before it is pushed.
#
# CI runs three gates that a plain local `cargo build`/`cargo test` does not
# reproduce, so each has silently passed locally and failed on main:
#
#   fmt    - blocking, runs `cargo fmt --check` on the COMMITTED tree. Running
#            `cargo fmt` locally rewrites the working tree; a commit that
#            stages only some paths (`git add Cargo.toml Cargo.lock`) then
#            pushes the manifests and leaves the reflow behind.
#   build  - blocking, runs with SQLX_OFFLINE=true and CARGO_BUILD_WARNINGS=deny.
#            A `never used` warning in a module the binary only partly reaches
#            is invisible to a normal local build and fatal on CI.
#
# This checks all of them plus the uncommitted-change case.
set -uo pipefail

BANK8="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPOS=(bank8-sdk bank8-policy-harness
       bank8-ledger bank8-payments bank8-reporting bank8-risk
       bank8-compliance bank8-accounting bank8-lending bank8-branch)

fail=0
for repo in "${REPOS[@]}"; do
    [ -f "$BANK8/$repo/Cargo.toml" ] || continue

    if ! (cd "$BANK8/$repo" && cargo fmt --check >/dev/null 2>&1); then
        echo "FAIL: $repo is not rustfmt-clean (run: cd $repo && cargo fmt)" >&2
        fail=1
    fi

    # A dirty Rust file under git means formatting (or a fix) is not committed.
    dirty="$(cd "$BANK8/$repo" && git status --porcelain -- '*.rs' 2>/dev/null)"
    if [ -n "$dirty" ]; then
        echo "FAIL: $repo has uncommitted Rust changes:" >&2
        echo "$dirty" | sed 's/^/        /' >&2
        fail=1
    fi

    # CI's build gate: offline sqlx and warnings denied.
    if ! (cd "$BANK8/$repo" && SQLX_OFFLINE=true CARGO_BUILD_WARNINGS=deny \
            cargo build --workspace --locked >/tmp/ci-gate-$repo.log 2>&1); then
        echo "FAIL: $repo does not pass CI's build gate (warnings denied)" >&2
        grep -E "^(error|warning)" /tmp/ci-gate-$repo.log | head -6 | sed 's/^/        /' >&2
        fail=1
    fi

    # ...and the same for TEST targets, which CI compiles separately. An unused
    # import or a needless `mut` inside tests/ fails the gate while the library
    # build stays clean - caught only by building the test targets.
    # ACTUALLY RUN the tests, not just compile them. Compiling caught missing
    # imports; it does not catch a test whose ASSERTION is stale. One such test
    # passed here and failed on CI because it asserted the OLD batch-validation
    # semantics that had just been corrected - the local guard never ran it.
    if ! (cd "$BANK8/$repo" && SQLX_OFFLINE=true CI=true CARGO_BUILD_WARNINGS=deny \
            cargo test --workspace --locked \
            >/tmp/ci-gate-test-$repo.log 2>&1); then
        echo "FAIL: $repo tests do not pass" >&2
        grep -E "^(error|warning)" /tmp/ci-gate-test-$repo.log | head -6 | sed 's/^/        /' >&2
        fail=1
    fi
done

if [ "$fail" -ne 0 ]; then
    echo "" >&2
    echo "CI's blocking gates would fail on push." >&2
    exit 1
fi
echo "ci gates: all Rust repos fmt-clean, committed, and warning-free"
