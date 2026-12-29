# Changelog - bank8

## [Unreleased] - REL: every service stays alive on the certificate-authenticated ACME contract

- **Every bank8 service crash-looped under captain.** Sentin8:Acme removed the
  standalone account route and made issuance certificate-authenticated (the
  caller's workload client certificate is the identity). The platform SDK tag
  the group was pinned to still registered an ACME account before ordering, so
  the on-demand leaf mint returned 404, the HTTPS health probe failed, and
  captain killed and restarted each service every ~30 seconds.
- **All eight services moved to `sdk-v1.0.14`** (and the `bank8-sdk` facade to
  `bank8-v1.0.2`, the policy harness to `harness-v1.0.4`): the new TLS client
  presents the `{service}-tls` workload certificate and skips the account step.
- **The Flow client is built from the workload identity paths.** The Flow SDK
  pins its own platform SDK generation, so a `sentin8-middleware` transport
  value cannot cross between the two. Ledger, Payments and Reporting each build
  their Flow client from the certificate paths instead of handing over a shared
  transport.
- **Reporting and Risk declare their `-tls` workload grant.** The embedded
  DomainResolver's resolve-hostname call needs `sentin8:sys:instances:read`;
  without it every non-health route answers 421 while `/v1/health` still
  answers 200.

## [Unreleased] - LEDG: the posting-batch check was validating the wrong thing

- **A multi-holder dividend could not be posted.** Every instruction carries its
  own two legs, so conservation holds *per instruction* whatever the
  `instruction_type` says. The batch check nevertheless summed a debit-direction
  column against a credit-direction column and required them to match. Paying N
  shareholders is N `TRANSFER_OUT` instructions: all debit-typed, so the columns
  were `N x amount` against zero and the whole batch was refused. A fee run
  charging many accounts and a batch of N deposits failed the same way, in the
  opposite direction.
- **The check was also satisfiable by relabelling.** Two same-direction payouts,
  one mislabelled `DEPOSIT`, passed the sum - while under the type-directed rule
  the asynchronous path would have credited that instruction's own *source*
  account. A validation a caller satisfies by renaming enforces nothing.
- **Now it checks what a batch can prove**: that no instruction debits and credits
  the same position, which books a transaction and a debit/credit pair while
  moving no money - visible in every report, invisible in the balances.
- **Documented consequence.** A single instruction has one credit leg, so a split
  across two destinations must route through a clearing account rather than be
  written as two instructions against the same source.
- **Syndication now posts one atomic batch.** A syndicated drawdown or repayment
  previously made one ledger call per participant, so a failure part-way through
  left the movement half-applied with nothing to retry against. Both paths now
  submit a single `instructions` array, which the ledger commits all-or-nothing.

## [Unreleased] - LND: syndication shares and movement allocation

- **Every money movement on a syndicated loan is allocated across its lenders.**
  `lending/src/syndication.rs` splits a drawdown, repayment, interest, fee or
  write-off by the participants' shares - including the bank's own lead share,
  which is an ordinary participant row and never "the remainder". A write-off is
  shared in proportion rather than falling entirely on the lead bank.
- **Shares are effective-dated and a movement allocates by the shares in force
  on its own date**, not today's register. `[effective_from, effective_to)` with
  the end exclusive, so a sell-down dated X and its replacement starting X do not
  both apply on X - that boundary is asserted by test. A participant who joined
  later is not credited for an earlier repayment; one who left still is.
- **One implementation, not two.** The largest-remainder split is now
  `bank8::money::allocate` in the SDK, consumed by both ledger's equity module and
  lending's syndication. Extracted because the two live in different services: the
  alternatives were a service-to-service crate dependency (forbidden) or a copy in
  each - and a copy is how one gets fixed and the other does not, with money as
  the failure mode. Equity was refactored to delegate, behaviour-preserving.
- **Schema.** `lending.syndication_shares` and `lending.syndication_allocations`,
  both FORCE-RLS, with `UNIQUE (loan_transaction_id, participant_account_id)` as
  the idempotency spine so a replayed movement cannot pay a participant twice,
  plus window and fraction CHECK constraints.
- **No reference implementation exists.** Fineract's `fineract-investor` is
  whole-loan *sale* to one external owner (0% or 100%), so there is no per-loan
  share and no allocation to copy; the design was reasoned and recorded before any
  code, which is what surfaced the sell-down/date questions early.
- **Wired into the money path.** A syndicated **drawdown is funded by its
  lenders**: each participant posts its share from its own account into the loan
  account and the borrower receives the sum. The naive alternative - the borrower
  draws from one account while the allocation sits in a table - leaves the ledger
  internally balanced and economically wrong, because the other participants
  never contributed and the bank silently carries the whole position. A
  **repayment** pays each participant its recorded share out of the loan account;
  those are transfers of existing funds, so no money is created. Every participant
  posting is keyed on `(loan, reference, participant)` so a retry is absorbed by
  the ledger's idempotency.
- **Still open:** participant onboarding and a per-participant position view.

## [Unreleased] - CAPT: services report their version again

- **Three services returned no version.** `bank8-accounting`, `bank8-branch`
  and `bank8-lending` answered `GET /v1/health` with only `{status, service}`.
  Sentin8:Captain's monitor reads the top-level `version` and `build` keys off
  that response to fill the VERSION column in `make status`, so all three showed
  blank - while being healthy and serving traffic, which is why nothing failed
  and it went unnoticed. All three now return the SDK's canonical `LiveHealth`
  (the shape `bank8-ledger` already used), so the fields are type-checked rather
  than assembled by hand.
- **Guarded.** `scripts/check-health-version.sh` asserts every health handler
  reports both `build_info::id()` and `build_info::build_hash()`, is wired into
  `make test`, and was proven to fail by removing `version` from one service. It
  inspects the handler *body* rather than the file, because a file-level grep
  matched an unrelated `healthcheck_*` test and produced a false failure.
- **Syndication designed, not built.** No open-source reference models true
  syndication: Apache Fineract's `fineract-investor` is whole-loan sale to an
  external asset owner (0% or 100%), with no per-loan share and therefore no
  allocation to copy. The design - allocation per movement by effective-dated
  shares, the bank's lead share as an explicit participant - is recorded in
  `DESIGN.md` and `BUSINESS.md` for review before implementation.

## [Unreleased] - LEDG: equity holdings and profit distribution

- **Equity can now be distributed, not just represented.** The ledger already
  carried equity as a balance-sheet account type, so it could show capital; what
  it could not express is who holds it and how a declared dividend reaches them.
  `ledger.equity_holdings` records the register (one live row per account+class,
  units as a weight rather than money), `ledger.equity_distributions` records the
  declaration, and `ledger.equity_distribution_lines` records the immutable
  per-holder split.
- **Entitlement is share-days, not a snapshot.** A holder is entitled to the
  portion of the period they actually held, measured in share-days
  (`units x days held`) clipped into an explicit `period_start`/`period_end`.
  A holder present for one day of ninety receives one ninetieth; a holder who
  bought the day before the record date earns that day only. This follows the
  reference implementation's entitlement basis - the common error it avoids is
  paying an end-of-period snapshot, which over-pays the recent buyer.
- **The split is exact, and deliberately not the reference's arithmetic.** The
  reference divides with a `double`, which is floating-point money and does not
  guarantee the per-account amounts sum to the declared amount. `src/equity.rs`
  splits exact decimals by largest remainder, so the parts sum to the declared
  amount to the last cent, with a deterministic tie-break so a rerun allocates
  identically. A property sweep asserts this across unit weightings *and*
  staggered entry dates.
- **Declared once per class per period.** The declaration is claimed by an INSERT
  under `UNIQUE (env_id, class, period)`, so a Cron retry, a concurrent run or a
  manual replay collides and pays nothing further. This matters because the
  scheduled loop reaches the branch once per account in scope.
- **A distribution is not an expense.** Payout debits Retained Earnings (profit
  leaving equity), not a cost account.
- **Withholding at source reuses the tax module** and posts to Tax Payable, never
  income. `TaxableBase::Dividends` is a distinct base, and the two are kept
  apart: configuring dividend withholding does not start taxing interest, and
  vice versa. Both directions are asserted.
- **Backlog corrected.** The "still open" line claimed equity was not attempted;
  it now records the remaining equity work, true syndication, and the
  origination stub (the sharper gap) in priority order.

## [Unreleased] - LEDG: fee recognition and withholding tax

- **Fee amortisation.** A fee charged before the service is delivered
  is no longer booked as income at the moment cash moves. It is held
  on the *Unearned Fee Income* liability and released into fee income
  over the service period, straight-line or by the effective-interest
  method, one immutable row per recognised period. Recognition is
  idempotent at the database - `UNIQUE (deferred_fee_id, period_no)` -
  so a Cron retry, a raced schedule or a manual replay collides rather
  than releasing the same period twice, and the final period absorbs
  the rounding residual so the releases sum exactly and the liability
  always clears. The default (`immediate`) reproduces the previous
  behaviour, so no existing product changes.
- **Withholding tax.** Where a jurisdiction taxes interest, the tax is
  deducted when the customer is **paid** - from the settled
  `INTEREST_APPLICATION` postings, not from the accrual - and held as
  the *Tax Payable* liability, one row per account, jurisdiction and
  tax period. It is never recognised as revenue. A product with no
  withholding rule applies no tax, the domestic-deposit default.
- **Both are new schedule types** (`deferred_fee_release`,
  `withholding_tax`) dispatched by the same COB runner as every other
  schedule, so a scheduled batch is still held to the batch-level
  double-entry check before any row is written.
- **Fixed: a snapshot could be rewritten.** `balance_snapshots` is
  immutable by design, but the schema's `GRANT SELECT, INSERT` does not
  revoke privileges granted earlier - so on a database where UPDATE or
  DELETE had once been granted they survived every re-apply, and a
  statement a customer had already received could be back-dated. The
  grant now `REVOKE ALL` first, and a test asserts the refusal rather
  than a zero-row match.

## [Unreleased] - EXT: edge-function extensibility documented

- **Extensibility documented as a first-class capability**: product
  logic ships as sandboxed WASM edge functions on Sentin8:Func - a new
  site page (`docs/extensibility`), a landing section, an added
  business capability block (§3.2 in `BUSINESS.md`), and the
  wire-level contract in `DESIGN.md` §4: ledger hooks
  (`pre_posting`/`post_posting`/`scheduled_event`/`activation`/`deactivation`),
  the `POST /v1/internal/func-host` proxy-back host functions,
  `POST /v1/contracts/simulate`, the per-product-version WASM registry
  (pending → active pointer swap, no restart), and Payments'
  `POST /v1/logics/{id}/migrate-wasm`. Zero core restarts; the
  sandbox (fuel/memory/epoch, WASI rejected) keeps a failed module
  out of the ledger's blast radius.

## [Unreleased] - OBVERT: open banking split into the OpenFin8 vertical

- **openfin8** is a new vertical (GitHub org
  [OpenFin8](https://github.com/OpenFin8)): the open-finance layer -
  consent ledger, recipient registry, CSDF minimization,
  notifications - extracted from bank8 because the standards moved
  from open banking to open finance (FDX payroll/agentic AI, UK
  Future Entity, BR phases 4-5, EU openFinance API Framework, AU
  sector-agnostic CDR); banking is its first sector, not its
  container.
- **Renames**: bank8-open-core -> openfin8-core (crate
  openfin8_core, tag openfin8-v0.1.0); bank8-open-{ca,us,uk} ->
  openfin8-{ca,us,uk}; service types openfin8:{ca,us,uk}; env
  prefixes OPENFIN8_{CA,US}_*; scopes openfin8:{xx}:*; event
  families openfin8:{xx}:*; schemas openfin8_{ca,us}; database
  openfin8 (DBX §6.6); PG roles openfin8_{xx}_service.
- **bank8** now composes the provider role: enable openfin8:ca in
  the bank's environment; Ledger/Payments are consumed by OpenFin8
  via public APIs + the bank8:: SDK contracts only (the OBVERT
  invariant).
- ebank/efintech retarget: serviceName openfin8-ca, scopes
  openfin8:ca:*.

## [Unreleased] - OBARCH: the open-banking kernel + the OpenFin8 split

- **openfin8-core**: the jurisdiction-agnostic open-banking kernel -
  consent ledger, recipient registry, CSDF, notifications, provider
  wire - shared byte-for-byte by the country adapters (shipped in the
  openfin8 vertical).
- **openfin8-ca**: the Canadian open-banking adapter over the FDX
  v6.x wire; the Canadian open banking that bank8 environments compose
  (`serviceName: openfin8-ca`, scopes `openfin8:ca:*`).
- **openfin8-us**: the US FDX adapter over the same kernel
  (`OPENFIN8_US_VERSION`).
- **Spec publication **: the FDX API specification is licensed
  (FDX API License Agreement, distributed exclusively by FDX) and is
  never published - each adapter's published spec carries bank8-owned
  routes only, enforced by the CI drift guard; customers supply the
  licensed spec under gitignored `specs/fdx/{version}/`.
- **Version configurability**: `OPENFIN8_{US,CA}_VERSION` (default 6.5)
  drives the `/fdx/v{major}` route mounts, capability announcements,
  admin selectors, and the provider-profile seed.

## v0.3.0 - 2026-09-26

- **Platform re-sync (cert-bound M2M + DBX outbox + Registration v2)**:
  all 4 services migrated to the 2026-09-26 platform API -
  certificate-bound mTLS DCR (RFC 8705: `persist_cert_files`,
  `/mtls/oauth/token`, `platform_ca_path()`; `ClientKeys`/
  `private_key_jwt` deleted), the DBX producer path (per-service
  `{leaf}.outbox` + `{leaf}.audit_journal` in leaf schemas, role
  search_paths `{leaf}, bank8, public`, all `sentin8.bus_inbox` writes
  retired, `-audit` M2M grants for the shell journal pusher), and
  `Registration` v2 (`PgRole.database`/`cross_schema_grants`,
  `schemas` field dropped, worker scope vocabulary prefixed). Ledger
  stream family unified to `ledger`. Build 0 errors/0 warnings; 24
  test suites green; DDL validated on a scratch database with roles.
- **Documentation restructure (documents.md applied)**: per-unit
  README.md (§3 overview template) + DESIGN.md (§4.1 DDD with the §4.2
  diagram set) for all 4 services, 3 contract crates, and the SDK
  facade; implementation-complete catalogs (ledger 91 endpoints/44
  tables/30 events; payments 90/55/25 resource types; the open-banking
  surface (now the OpenFin8 vertical) 71 routes/15 tables/16 events); full rustdoc on every bank8-owned
  public item; ~460 ticket/phase references purged from comments
  (Reference Rule: comments cite DESIGN.md only); single-backlog
  consolidation (per-unit BACKLOG.md files retired, open stories
  moved to the root BACKLOG.md); root README.md/DESIGN.md rewritten
  as the vertical overview/DDD; historical functional designs moved
  to `../old-docs/bank8/` and their references repointed.

## v0.2.2 - 2026-09-04

- **Rust test coverage hardening ()**: Unique test count 510 → 594
  (+84), all green, zero new compiler warnings (baseline 54 pre-existing in
  payments unchanged). Ledger `modules.rs` - the money-math core with
  ~22 previously untested pure functions - now carries 64 unit tests
  covering all 14 built-in modules: creation/posting validators, tiered-rate
  selection (inclusive `min_balance` boundary), daily accrual rounding at
  0.01 precision, overdraft protection + sweep thresholds, fee/dormancy
  schedules, dispatcher short-circuit order, derived parameters (credit
  clamp, remaining term, redraw %), and product-type parameter schemas.
  Tests exposed and documented a `param_dec` quirk: parameters are parsed
  via `as_str()`, so integer JSON values silently fall back to defaults -
  string params are the calling convention. `payments-worker` (previously 0
  tests) gained 15: terminal-state idempotency predicate, event payload
  parsing, SSE data-line extraction (extracted as pure seams from
  `worker.rs`, behavior preserved), and `WorkerConfig::from_env` defaults +
  overrides with a poison-tolerant env-var mutex. Contract crate
  `ledger-contracts` gained serde roundtrip tests matching the existing
  `payments-contracts` suite. Root Makefile
  `test-rust` aggregate no longer swallows vertical test failures with
  `|| true`. Design: `old-docs/bank8/sentin8-bank8-ledger-technical-design.md` §8.6,
  `old-docs/bank8/sentin8-bank8-payments-technical-design.md` §8.5. Stories.

## v0.2.1 - 2026-08-29

- **Native `Decimal` money handling**: Enabled sqlx's `rust_decimal` feature (workspace + service Cargo.toml) and utoipa's `decimal` feature. All monetary columns (`DECIMAL`/`NUMERIC`) now decode natively as `rust_decimal::Decimal` and bind `Decimal` values directly - every `amount::text`/`balance::text` read-cast and `$N::numeric`/`$N::text::numeric`/string-bind write-cast is removed (ledger balances/transactions/statements/posting instructions, payments payments/mandates, T140 `SUM` aggregate, card LVT accumulator which also drops its `::float8` cast). Response DTO money fields (`currentBalance`, `BalanceResponse.amount`, `TransactionResponse.amount`, `StatementResponse` balances, `PaymentResponse.amount`, `MandateResponse.amount_limit`) changed `String` → `Decimal` - serde still emits JSON strings and OpenAPI still types them `string`, so the wire format is unchanged for clients, Flutter apps, and E2E suites. Request DTOs keep string input and now parse once with a 400 on invalid amounts before any DB work. Design: `old-docs/bank8/sentin8-bank8-ledger-technical-design.md` §8.3/§8.3a, `old-docs/bank8/sentin8-bank8-payments-technical-design.md` §8.4. Stories 11.1.57, 11.2.213.
- **Mandate insert bug fix**: `POST /v1/mandates` had a broken INSERT (13 VALUES for 12 columns, 12 placeholders for 11 binds) that could never execute; now fixed with the native `Decimal` bind.

## v0.2.0 - 2026-08-13

- **Module-prefixed scopes**: OAuth scopes namespaced per module (`bank8:ledger:*`, `bank8:payments:*`, open-banking scopes under their vertical) to prevent clashes across modules.
- **Dynamic admin scopes**: Vertical admin scopes declared in `vertical-registry.json` under `admin_scopes`, stored in `sentin8_vertical_admin_scopes` table during enrollment, and dynamically loaded by sys during org/env creation - platform never hardcodes bank8 scopes.
- **Bank8:Admin app**: New staff-only admin dashboard app (`apps/admin/`) with SSO via shared BFF session cookie domain. Manages ledger products, accounts, postings, payments rules, open-banking providers, and consents.
- **Removed from Sentin8:Dash**: All bank8 feature pages, service clients, sidebar entries, router routes, scope selectors, and health checks removed from the platform dashboard - Dash is now a pure platform admin tool.
- **Backlog**: Added `apps/admin/BACKLOG.md` with 6-phase implementation plan.
- **Design doc**: Added `old-docs/bank8/sentin8-bank8-admin-app-technical-design.md` (18 sections, implemented).
- **Eteller design doc**: Updated all scope references to module-prefixed form.

## v0.1.0 - 2026-08-10

- Initial domain split from the monolithic sentin8 workspace.
- Contains: ledger, payments, payments-worker.
- Contains contracts: ledger-contracts, payments-contracts.
- Contains Flutter apps: ebank, efintech, eteller.
- Depends on sentin8 via relative path dependencies.