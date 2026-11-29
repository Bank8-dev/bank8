#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
# SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
# SPDX-FileCopyrightText: Copyright Contributors to the Bank8 Group
# SPDX-License-Identifier: Apache-2.0
#
# Guard: every Rust repo must be rustfmt-clean BEFORE it is pushed.
#
# Why this exists: CI's `fmt` gate is blocking, but it runs `cargo fmt --check`
# on the COMMITTED tree. Running `cargo fmt` locally rewrites the working tree
# and leaves it dirty - so a commit that stages only some paths (`git add
# Cargo.toml Cargo.lock`) pushes the manifests and leaves the reflow behind,
# passing locally and failing on CI. That is exactly how a fmt failure reached
# main on bank8-payments.
#
# This checks two things a local `cargo fmt --check` alone cannot catch:
#   1. the committed tree is format-clean, and
#   2. there is no uncommitted formatting change waiting to be staged.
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
done

if [ "$fail" -ne 0 ]; then
    echo "" >&2
    echo "CI's fmt gate is blocking; push would fail." >&2
    exit 1
fi
echo "rustfmt: all Rust repos clean and committed"
