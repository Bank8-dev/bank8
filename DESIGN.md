# bank8 - Detailed Design Document (Vertical)

> Secure Post-Quantum-Safe Core Banking, ISO 20022 Payments Secure Post-Quantum-Safe Core Banking & ISO 20022 Payment Platform That Heals and Scales Itself. Open Banking Platform That Heals and Scales Itself.
Per-unit DDDs live beside each service/crate
(`services/{svc}/DESIGN.md`, `crates/*/contracts/README.md`,
`sdk/rust/bank8/README.md`). This document covers what is only visible
at the vertical level: cross-service flows, the vertical database, the
deployment lifecycle, and the vertical registration contract.

## 1. Scope & Context

The vertical owns: the `bank8` PostgreSQL **database** (created by
`sentin8-cli vertical init`), the four services, three contract
crates, the SDK facade, the four apps, and the runtime registrations
(services, admin scopes, event triggers, apps) installed by
`vertical enroll`. It owns no platform infrastructure.

```mermaid
graph TD
    subgraph repo["repo root"]
        ROOT["start-platform.sh"]
        subgraph sentin8["sentin8/ platform"]
            CLI["sentin8-cli<br/>vertical init · enroll"]
            CAPT["Sentin8:Captain"]
            SVC["18 platform services"]
        end
        subgraph bank8["bank8/ (this vertical)"]
            LEDGER["Bank8:Ledger"]
            PAY["Bank8:Payments<br/>(incl. embedded re-drive worker)"]
            LND["Bank8:Lending<br/>(incl. embedded cycle worker)"]
            ACC["Bank8:Accounting<br/>(incl. embedded projection worker)"]
            BRN["Bank8:Branch"]
            FDX["OpenFin8"]
            RPT["Bank8:Reporting<br/>(filing executor + embedded filing worker)"]
            RSK["Bank8:Risk<br/>(measurement + embedded measure worker)"]
            CMP["Bank8:Compliance<br/>(AML/CTF + embedded screening worker)"]
            APPS["3 Flutter apps"]
            SDK["bank8-sdk facade +<br/>crates/*/contracts"]
            PG[("bank8 database<br/>schemas: ledger · payments · lending ·<br/>accounting · branch · open_ca ·<br/>reporting · risk · compliance")]
        end
    end
    ROOT --> CAPT --> SVC
    CLI -->|"creates database + applies init.sql"| PG
    CLI -->|"registers services/scopes/triggers/apps"| SVC
    CAPT -->|"spawns + health-probes + upgrades"| LEDGER
    CAPT --> PAY
    CAPT --> LND
    CAPT --> ACC
    CAPT --> BRN
    CAPT --> FDX
    CAPT --> RPT
    CAPT --> RSK
    CAPT --> CMP
    LEDGER & PAY & LND & ACC & BRN & FDX & RPT & RSK & CMP <--> PG
    APPS -->|"BFF proxy"| SVC
```

## 2. Runtime Architecture

**Cross-service regulatory flow** (reporting/risk/compliance - the
membus → bus → API order on every hop, principles §4.7; no service
touches another's tables):

```mermaid
sequenceDiagram
    participant P as Bank8:Payments
    participant B as Sentin8:Bus
    participant RSK as Bank8:Risk (embedded worker)
    participant CMP as Bank8:Compliance (embedded worker)
    participant RPT as Bank8:Reporting (embedded worker)
    P->>B: instruction:created (full snapshot, outbox → relay)
    B-->>RSK: SSE consume (ledger/payments families)
    B-->>CMP: SSE consume (ledger/payments families)
    RSK->>B: limit:breached (risk.outbox → relay)
    B-->>CMP: breach alert (screening family)
    CMP->>B: suspicious:detected (compliance.outbox → relay)
    B-->>RPT: SSE consume (reporting family)
    RPT->>RPT: create STR/SAR/CTR filing run (idempotent per case+kind)
```

**Cross-service money-movement flow** (the vertical's main
end-to-end path - no service touches another's tables):

```mermaid
sequenceDiagram
    participant U as User (app/BFF)
    participant P as Bank8:Payments
    participant F as Sentin8:Flow
    participant W as payments embedded worker
    participant L as Bank8:Ledger
    participant B as Sentin8:Bus
    U->>P: POST /v1/instructions
    P->>P: Shield gate + idempotency
    P->>F: create workflow (correlation = instruction id)
    P->>B: instruction:created (payments.outbox → relay)
    B-->>W: SSE push
    W->>F: resume workflow
    F->>P: POST /v1/internal/steps/execute (M2M)
    P->>L: POST /v1/postings (public API - never tables)
    L->>B: posting:created (ledger.outbox → relay)
    L-->>P: posting id
    P->>P: step results + guarded state transition
    P->>B: instruction:updated
    P-->>U: instruction completed
```

**Cross-service consent flow (OpenFin8 ↔ Ledger)**:

```mermaid
sequenceDiagram
    participant R as Data recipient
    participant F as OpenFin8
    participant A as Sentin8:Auth
    participant L as Bank8:Ledger
    R->>F: consent start (PAR/PKCE)
    F->>A: certificate identity + authorization (hosted consent SDUI)
    A-->>R: consent grant (openfin8:ca:consent:created event)
    R->>F: GET /fdx/v6/accounts (recipient token)
    F->>F: consent middleware + CSDF
    F->>L: account read (public API, provider env)
    L-->>F: account row
    F-->>R: minimized payload (CSDF)
```

**Env-init (event-driven per-tenant seeding)**:

```mermaid
sequenceDiagram
    participant S as Sentin8:Sys
    participant B as Sentin8:Bus (sys family)
    participant L as Bank8:Ledger
    participant F as OpenFin8
    S->>B: sentin8:sys:service:updated {enabled}
    B-->>L: SSE consumer (group bank8-ledger-envinit)
    L->>L: seed internal accounts (idempotent)
    B-->>F: SSE consumer (group openfin8-ca-envinit)
    F->>F: auto-register provider profile
    Note over L,F: platform emits, verticals self-init -<br/>zero vertical knowledge in sentin8
```

**Cross-service lending flow** (the contract moves money through the
ledger's public posting API - Lending never writes balances):

```mermaid
sequenceDiagram
    participant O as eTeller / eBank
    participant LND as Bank8:Lending
    participant F as Sentin8:Flow
    participant L as Bank8:Ledger
    participant B as Sentin8:Bus
    participant R as Bank8:Risk
    participant A as Bank8:Accounting
    O->>LND: POST /v1/loans/{id}/disburse
    LND->>LND: guard (opened, not disbursed, within commitment)
    LND->>F: create workflow (correlation = loan id)
    F->>LND: POST /v1/internal/steps/execute (M2M)
    LND->>L: POST /v1/postings (WITHDRAWAL DDA → loan acct)
    L->>B: posting:created (ledger.outbox → relay)
    B-->>A: SSE consume → journal projection
    L-->>LND: posting id
    LND->>LND: loan_transaction + guarded transition
    LND->>B: loan:disbursed (lending.outbox → relay)
    B-->>R: exposure / accrual input
```

**Cross-service book-of-account flow** (Accounting is a deterministic
projection of committed postings - it holds no lock on the money path):

```mermaid
sequenceDiagram
    participant L as Bank8:Ledger
    participant B as Sentin8:Bus
    participant W as accounting projection worker
    participant P as accounting schema
    participant C as Bank8:Compliance
    L->>B: posting:created
    B-->>W: SSE consume (env + posting_id)
    W->>W: resolve mapping (product_type, instruction_type)
    alt mapping resolves
        W->>P: journal_entry + lines + balance deltas (idempotent per posting_id)
        W->>B: journalentry:posted (accounting.outbox → relay)
    else mapping missing
        W->>P: park as unmapped (no guessed side)
        W->>B: gl:imbalance (accounting.outbox → relay)
        B-->>C: alert
    end
```

**Cross-service branch cash flow** (drawer and vault cash are ledger
positions; the shift summary is computed from recorded movements):

```mermaid
sequenceDiagram
    participant T as eTeller
    participant BRN as Bank8:Branch
    participant L as Bank8:Ledger
    participant B as Sentin8:Bus
    T->>BRN: POST /v1/cashiers/{id}/open
    T->>BRN: POST /v1/cash-transactions (counter deposit)
    BRN->>L: POST /v1/postings (WITHDRAWAL drawer → customer)
    L-->>BRN: posting id
    T->>BRN: POST /v1/cashiers/{id}/close {counted}
    BRN->>BRN: expected = sum(recorded); variance = counted - expected
    BRN->>B: cashier:closed + cash:variance (branch.outbox → relay)
    BRN-->>T: server-generated shift summary (immutable)
```

## 3. Data Model

One database (`bank8`), one schema per service (schema-per-service):

```mermaid
erDiagram
    BANK8_DB["bank8 database"]
    BANK8_DB ||--|| SCHEMA_LEDGER : "schema ledger"
    BANK8_DB ||--|| SCHEMA_PAYMENTS : "schema payments"
    BANK8_DB ||--|| SCHEMA_LENDING : "schema lending"
    BANK8_DB ||--|| SCHEMA_ACCOUNTING : "schema accounting"
    BANK8_DB ||--|| SCHEMA_BRANCH : "schema branch"
    BANK8_DB ||--|| SCHEMA_OPEN_CA : "schema open_ca"
    BANK8_DB ||--|| SCHEMA_REPORTING : "schema reporting"
    BANK8_DB ||--|| SCHEMA_RISK : "schema risk"
    BANK8_DB ||--|| SCHEMA_COMPLIANCE : "schema compliance"
    SCHEMA_LEDGER ||--|{ TBL_LEDGER : "domain tables (47, unprefixed)"
    SCHEMA_LEDGER ||--|{ PROD1 : "ledger.outbox + ledger.audit_journal"
    SCHEMA_PAYMENTS ||--|{ TBL_PAYMENTS : "domain tables (55, unprefixed)"
    SCHEMA_PAYMENTS ||--|{ PROD2 : "payments.outbox + payments.audit_journal"
    SCHEMA_LENDING ||--|{ TBL_LENDING : "domain tables (15, unprefixed)"
    SCHEMA_LENDING ||--|{ PROD4 : "lending.outbox + lending.audit_journal"
    SCHEMA_ACCOUNTING ||--|{ TBL_ACCOUNTING : "domain tables (10, unprefixed)"
    SCHEMA_ACCOUNTING ||--|{ PROD5 : "accounting.outbox + accounting.audit_journal"
    SCHEMA_BRANCH ||--|{ TBL_BRANCH : "domain tables (11, unprefixed)"
    SCHEMA_BRANCH ||--|{ PROD6 : "branch.outbox + branch.audit_journal"
    SCHEMA_OPEN_CA ||--|{ TBL_OPEN_CA : "domain tables (15, unprefixed)"
    SCHEMA_OPEN_CA ||--|{ PROD3 : "outbox + audit journal (openfin8_ca schema)"
    SCHEMA_REPORTING ||--|{ TBL_REPORTING : "domain tables (10, unprefixed)"
    SCHEMA_RISK ||--|{ TBL_RISK : "domain tables (10, unprefixed)"
    SCHEMA_COMPLIANCE ||--|{ TBL_COMPLIANCE : "domain tables (11, unprefixed)"
```

- **Schema-per-service**: each service's schema is its primary domain
  schema - `ledger.accounts`, `payments.instructions`, `lending.loans`,
  `accounting.journal_entries`, `branch.cashier_sessions`, the openfin8
  consent tables, … - and also carries the producer tables
  (`{leaf}.outbox`, `{leaf}.audit_journal`). Table names carry NO
  `{svc}_` prefix - the schema itself namespaces them (a table name must
  never start with its schema name). Queries qualify explicitly
  (`ledger.accounts`) or resolve via the role search_path; no shared
  vertical-wide schema exists.
- **Ownership**: ledger owns `ledger`, payments owns `payments`,
  lending owns `lending`, accounting owns `accounting`, branch owns
  `branch`; open banking belongs to the OpenFin8 vertical's own
  database. Cross-service reads go through public APIs, never table
  grants (a cross-service grant is a defect); each role is granted
  exactly its own schema.
- **Roles**: `bank8_ledger_service`, `bank8_payments_service` (shared
  by payments + worker), `bank8_lending_service`,
  `bank8_accounting_service`, `bank8_branch_service`, and the
  regulatory roles; the OpenFin8 services hold their own NOBYPASSRLS
  roles and DSNs `postgres://{role}@…/bank8`, search_path
  `{leaf}, public` (the `vertical enroll` default - no vertical-wide
  schema segment).
- **Producer tables**: `{leaf}.outbox` (NOTIFY `{leaf}_outbox_changed`)
  + `{leaf}.audit_journal` per service - drained by the shell's relay
  (step 8b) and journal pusher (step 8c).
- Per-table catalogs: `services/ledger/DESIGN.md` §3,
  `services/payments/DESIGN.md` §3, `services/lending/DESIGN.md` §3,
  `services/accounting/DESIGN.md` §3, `services/branch/DESIGN.md` §3,
  `../openfin8/openfin8-ca/DESIGN.md` §3 (the OpenFin8 vertical).

### What a posting batch can and cannot validate

Worth stating at the vertical level, because the wrong answer was implemented
once and rejected legitimate money.

Every posting instruction carries its own two legs: the engine debits
`debit_account` and credits `credit_account` by the same amount,
**unconditionally**. Conservation is therefore a property of each instruction, not
of a batch, and the sum of all leg deltas across any batch is zero by
construction.

An earlier batch check did not accept that. It summed a debit-direction column and
a credit-direction column across the batch, using `instruction_type` to choose the
column, and required the totals to match. Two consequences:

- **It refused legitimate batches.** Paying N shareholders is N `TRANSFER_OUT`
  instructions; a fee run charging N accounts is N `FEE_APPLICATION`s; a batch of N
  deposits is N credit-typed ones. All conserve on their own legs, all landed in
  one column, and all were rejected. No multi-holder dividend could be posted.
- **It was satisfied by relabelling.** Two same-direction payouts, one labelled
  `DEPOSIT`, passed the sum. A check a caller can pass by renaming an instruction
  enforces nothing.

What a batch *can* prove, and what is now checked, is that no instruction's two
legs are the same position: that books a transaction and a debit/credit pair while
moving no money - present in every report, absent from the balances.

**The practical rule that follows.** A single instruction has exactly one credit
leg, so "debit the customer 100, credit income A 60, credit income B 40" cannot be
written as two instructions - the second would debit the customer again. A split
across two destinations must route through a clearing account, and each
instruction then conserves on its own legs. Multi-participant movements (a
dividend, a syndicated drawdown) are N whole instructions, each with its own
counterparty, posted in one atomic batch.

### Pro-rata allocation (interest, distributions, fee splits)

Three capabilities now divide a fixed sum between parties: deposit interest by
balance, equity distributions by share-days, and fee allocation. They must all
obey the same rule, so it is stated once at the vertical level rather than
repeated per service.

**The rule: allocate by remainder, never by independent rounding.**

Rounding each party's share independently loses or creates money. Three holders
of a 100.00 distribution are each owed 33.333; rounding gives 33.33 three times,
so 99.99 is distributed and a cent is stranded - every period, forever. Rounding
up instead pays 100.02, more than was declared. The correct construction floors
each share, then distributes the leftover currency units to the largest
fractional parts (largest-remainder / Hamilton), with a deterministic tie-break
so a rerun over the same inputs allocates identically.

Two implementation notes that are easy to get wrong:

- A true floor means `RoundingStrategy::ToZero`, not `round_dp`. `round_dp` is
  half-up and can round a share UP; clamping that with `.min(exact)` returns the
  unrounded value and leaves a party with more decimal places than the currency
  has.
- The leftover must be quantised to the currency step before it is handed out,
  and the distribution loop bounded. A caller passing more precision than the
  scale must not leave a leftover that is not a whole number of steps - inside
  COB that is a hang, not an error.

**What the reference implementation does, and why we do not copy it.** Apache
Fineract's dividend payout (`ShareProductDividendAssembler.calculateDividends`)
computes `amountPerShareDay` as a `double` and multiplies per account:

```java
double amountPerShareDay = amount.doubleValue() / numberOfShareDays;
double amountForAccount = numberOfShareDaysPerAccount * amountPerShareDay;
```

That is floating-point money, which bank8 forbids outright (invariant 10), and
it does not guarantee the per-account amounts sum to the declared `amount` - the
stranded-cent problem arrives through the double division instead of being
solved. We take Fineract's *entitlement basis* (see below) and reject its
*arithmetic*.

**Syndication: allocation per movement, by effective-dated shares**

No open-source reference models this. Apache Fineract's `fineract-investor`
module is *whole-loan sale to an external asset owner* (0% or 100%, with a
`purchase_price_ratio` and a BUYBACK state), not syndication: there is no
per-loan share, and therefore no allocation of a repayment across owners. So the
design below is reasoned rather than copied, and is recorded here for review
before it is built.

The model has three facts:

| Table | What it is |
|---|---|
| `lending.syndication_shares` | `(loan_id, participant_account_id, share_fraction, effective_from, effective_to)`. Effective-dated, because a participant can sell down mid-loan without rewriting history |
| `lending.syndication_allocations` | One row per `(movement, participant)` - the exact split of a drawdown, repayment, interest, fee or write-off. The idempotency spine |
| participant registry | An external lender is an account like any other; the bank's own lead share is an ordinary participant row, never an implicit remainder |

The rules that make it correct:

- **The shares in force on the movement's date are the ones that allocate it.**
  Not today's shares. A movement allocated under a stale register is the defect
  this effective-dating exists to prevent.
- **Allocate by remainder, exactly as distributions do.** A 1000.00 repayment
  across three equal shares is 333.33 each and one cent short; the leftover goes
  to the largest fractional part. This is not two implementations that agree: it
  is **one** - `bank8::money::allocate` in the SDK, consumed by both
  `bank8-ledger`'s equity module and `bank8-lending`'s syndication module. A
  copy in each service is how one gets fixed and the other does not, with money
  as the failure mode, and a service-to-service crate dependency is forbidden.
- **The bank's own share is a participant row.** Treating it as "the remainder"
  works until a participant is added mid-loan and silently changes it.
- **Disbursement is funded, not created.** A syndicated drawdown debits each
  participant's funding account and credits the borrower. Summing the debits to
  the credit keeps the money path conserved; generating the borrower's principal
  from nothing would not.
- **Allocation rows are the record.** A repayment can be re-explained after the
  fact from `syndication_allocations` without reconstructing a register that may
  since have changed - the same reason equity stores `share_days`.

**Scope for the first pass, deliberately narrow.** Shares and allocation only.
Not in scope: participant onboarding, a trading/marketplace surface, or the
buy/sell of a participation as a tradeable instrument. Those are a product line,
and building them before the allocation is proven would put surface ahead of
substance - the same judgement that kept share issuance out of equity.

**Entitlement basis: share-days, not a snapshot.** For distributions, the
quantity a holder is entitled to is the days-held within the declared period,
not the units held on the record date. Fineract is right about this: it walks
each account's purchase/redeem transactions and accumulates
`days_between(segments) * shares_held`, clipped at the period start so a new
purchase cannot earn the whole period. Paying an end-of-period snapshot pays a
holder who bought the day before the record date as if they had held from the
start. bank8 computes entitlement the same way - from the holding span clipped
into the period - and documents the limitation that top-ups inside a period are
weighted by the holding's open date rather than by each individual purchase
until an equity transaction ledger exists.

## 4. API Surface

### Function hooks (Sentin8:Func integration)

| Direction | Route / mechanism | Semantics |
|---|---|---|
| ledger → Func | product-version `sentin8_func_version_id`, schedule contracts, supervisor-contract `func_module_id` | the ledger invokes hooks (`pre_posting`/`post_posting`/`scheduled_event`/`activation`/`deactivation`) with a self-contained context envelope |
| Func → ledger | `POST /v1/internal/func-host` (M2M, env cross-checked) | host functions the sandbox may call: `get_account`, `get_balance`, `set_flag`, `create_posting` (money moves only by re-entering the posting pipeline) |
| payments → Func | `POST /v1/logics/{id}/migrate-wasm` | converts an instruction logic's inline `BasicStep` hooks into Func WASM modules (per-step results) |
| simulate | `POST /v1/contracts/simulate` | dry-run a module against synthetic account state; journaled, no domain rows written |
| registry | `ledger.product_versions` (`wasm_hash`, `wasm_language` in {rust, typescript}, `hooks`, per-version parameters; `pending_…_version_id` flip) | per-product-version WASM registry; activation is a pointer swap, no restart |

Module lifecycle lives on the platform side (draft → active → deprecated
on Sentin8:Func; fuel/memory/epoch sandbox, WASI rejected at upload);
the vertical owns only the hook contract and the registry above.

No vertical-level API of its own - every endpoint belongs to a
service (see each DESIGN.md §4). The vertical's external contract is:

| Surface | Path prefix | Consumers |
|---|---|---|
| Ledger API | `/proxy/ledger/v1/*` | ebank, eteller, admin, open banking (OpenFin8 internal), payments/branch/lending/accounting (posting steps) |
| Payments API | `/proxy/payments/v1/*` (+`v1beta`) | ebank, eteller, admin |
| Lending API | `/proxy/lending/v1/*` | ebank (borrower), eteller (officer/collections), admin |
| Accounting API | `/proxy/accounting/v1/*` | admin (SDUI), reporting (statement/period reads), eteller (FX rates) |
| Branch API | `/proxy/branch/v1/*` | eteller (shifts, cash, vault), admin |
| Reporting API | `/proxy/reporting/v1/*` | admin, eteller |
| Risk API | `/proxy/risk/v1/*` | admin, reporting |
| Compliance API | `/proxy/compliance/v1/*` | eteller (alerts/cases), admin |
| Open-banking provider API (OpenFin8 vertical) | `/fdx/v6/*` (served by `openfin8-ca/us/uk/eu`) | external data recipients |
| Open-banking recipient/consent | `/proxy/openfin8-ca/v1/*`, `/v1/recipient/*`, `/v1/auth/consent/*` | openfin8-eopenca (recipient app), auth-ui consent host |

**Event families** (the vertical's complete Bus surface):

| Family | Service | Stream | Key consumers |
|---|---|---|---|
| `ledger` | ledger | `bus:{env}:ledger` | payments (posting callbacks), accounting (journal projection), AI fraud-scan trigger (registered), e2e |
| `payments` | payments | `bus:{env}:payments` | embedded worker (instruction re-drive) |
| `lending` | lending | `bus:{env}:lending` | risk (exposure/arrears input), compliance (delinquency), accounting (loan postings) |
| `accounting` | accounting | `bus:{env}:accounting` | compliance (`gl:imbalance` alerts), reporting (statement/period inputs) |
| `branch` | branch | `bus:{env}:branch` | accounting (cash postings), branch reporting |
| `reporting` | reporting | `bus:{env}:reporting` | e2e, regulator-endpoint operators |
| `risk` | risk | `bus:{env}:risk` | compliance (breach alerts), reporting (filing inputs) |
| `compliance` | compliance | `bus:{env}:compliance` | reporting (suspicious-activity filing) |

| `sys` (platform) | consumed | `bus:{env}:sys` | ledger and the OpenFin8 services' env-init consumers |

**Vertical registration** (`vertical-registry.json` +
`--print-registration`): **8 services** (ledger, payments, lending,
accounting, branch, reporting, risk, compliance - the re-drive worker is
embedded in payments, the cycle worker in lending, the projection worker
in accounting) with declarative `event_triggers`, **3 apps** (ebank,
eteller, admin), and per-service
`admin_scopes`/`policies`/`m2m_grants`/`pg_roles`/`sql_migrations`
emitted by each service's `--print-registration`.

**Service dependency order** (each depends only on services above it):

| Tier | Services | Depends on |
|---|---|---|
| 1 | ledger | - |
| 2 | payments, branch | ledger |
| 3 | lending | ledger, payments |
| 4 | accounting | ledger (journal read + posting API) |
| 5 | risk, compliance | ledger, payments, lending events |
| 6 | reporting | compliance, risk, accounting events |

## 5. Cross-Cutting Concerns

- **Authorization**: every service embeds the Shield engine
  (shell-booted); step 5 is the only gate; scope-mirror sets seed
  enforced at enroll.
- **Tenant isolation**: `env_id` RLS everywhere + explicit
  `WHERE env_id` clauses; holder scoping on customer-held tables.
- **M2M**: certificate identity per workload (`ledger`,
  `payments-worker` + `payments-worker-flow` (the embedded worker's
  consume/re-drive sources), `{leaf}-policy`, `{leaf}-audit`) -
  declared grants in each service's `m2m_grants` section (the OpenFin8
  services declare their own workloads in the openfin8 vertical).
- **Audit**: local journal → Sys pusher; domain audit tables per
  service.
- **Idempotency**: posting/instruction `(env_id, idempotency_key)`
  unique; outbox row id = Bus produce key; worker terminal-state
  guards.
- **TLS**: in-process PQ-TLS; `X-Sentin8-*` headers are the only
  tenant source; service ports are auto-assigned (proxy is the single
  ingress).
- **Product edge functions (WASM on Sentin8:Func)**: tenant logic never runs
  inside a vertical service - the ledger calls Sentin8:Func around its
  atomic commit and serves only the proxy-back host-function endpoint;
  the Func sandbox (fuel, memory, epoch deadline, import allowlist)
  contains any module failure, and even hook-initiated postings re-enter
  the standard validation pipeline.

## 6. Failure Modes & Recovery

```mermaid
flowchart TD
    FLOW_FAIL["Flow create fails"] -->|"at instruction create"| NB["nothing committed - 5xx, idempotent retry"]
    RELAY_FAIL["Bus outage"] -->|"producer"| OUTBOX["rows persist in {leaf}.outbox<br/>relay retries ≤10 → manual replay"]
    WKR_FAIL["worker dies"] -->|"Bus consumer group"| RED["messages pending - redelivered on restart"]
    CRASH["crash mid-transaction"] -->|"atomic"| RB["domain + outbox + audit roll back together"]
    DLQ["poison event"] -->|"max_retries"| BUSDLQ["Bus DLQ → manual replay"]
    DRAIN["upgrade-instance"] -->|"health gauge drain"| ZERO["zero-downtime swap"]
```

Recovery ownership: Bus owns redelivery + DLQ; the shell owns relay
retry budgets; services own only guarded state transitions and
idempotent seeds.

## 7. Concurrency & Performance Model

- Pool cap 3 per service (platform `pg_pool::connect`); the worker
  adds its own capped pool on the same database.
- SSE push (no polling) on every consume loop; NOTIFY + 5s safety poll
  on the relays.
- Captain auto-scale gates per service (busy 60s / idle 300s), rolling
  upgrades with drain.

## 8. Invariants, Insecure-Defaults Rejected, Unsafe Rationale

- No bank8 service ever writes another service's tables - cross-flow
  goes through public APIs or Bus events.
- Each service's role is granted exactly its own schema - one schema
  per service (`ledger`, `payments`); no shared vertical-wide
  schema exists.
- No bank8 table exists outside the `bank8` database; no platform
  table outside `db sentin8` (except the registry reads granted at
  enroll).
- Every domain transaction that emits an event writes the outbox row
  in the same transaction (outbox-first), or the write is
  best-effort by explicit design (non-posting entities).
- `#![forbid(unsafe_code)]` posture in the SDK; no `unsafe` in any
  service.
- Rejected defaults: shared `bank8` superuser DSN for services;
  blanket schema grants; per-handler scope checks.

## 8.1 Fleet-run scope (group operations,)

The group Makefile's `make start` boots ONLY the platform base
(`sentin8:acme, sentin8:auth, sentin8:proxy, sentin8:bus, sentin8:sys,
sentin8:bff, sentin8:web`) plus this group's services - the
`SENTIN8_SERVICES` boot pin when captain is down, the idempotent
`captain start <types>` API form when it is up. `make stop` stops only
this group's instance rows (the captain and platform stay up). The
full rule (service / group / tree-root scopes and the platform-scoped
dev reset): `design/sentin8-repository-split-design.md` §4.5.2.

## 9. Testing Strategy

```mermaid
graph TD
    U["Unit - per service<br/>modules/state machines/ISO parsing/<br/>CSDF/configs (bank8 total ~800)"] --> I["Integration - per service<br/>policy suites, handler tests,<br/>registration output checks"]
    I --> E["E2E - bank8-e2e<br/>UI + BFF proxy only<br/>(no direct DB/psql)"]
```

- **Unit**: money/path logic is pure and covered in each service
  suite.
- **Integration**: DB-backed suites per service against scratch
  databases; `--print-registration` output shape verified.
- **E2E**: the vertical's flows exercised exactly as a user
  (sign-up → org → env → enable services → app flows); per
  AGENTS.md, e2e never touches the DB directly.
- Not covered here: platform transport layers, Flutter widget tests
  (per-app suites).

## 10. Open Questions

- Live scheme-gateway certification (Visa DPS/MDES/SWIFT) is tenant-driven
  by design - the vertical ships a runbook, not the certification
  (payments DESIGN.md §10).
- Cross-request caches are scoped by caller: the ledger posting money
  path stays transactional; `viewEffective` and the open-banking
  certification metrics serve from bounded TTL caches (ledger
  DESIGN.md §10; the open-banking caches live in the OpenFin8 vertical).
- The worker's stream env binding - its workload identity defaults to the system
  env while producer events land on per-tenant streams - stays open with
  the platform Bus team (payments DESIGN.md §10 - embedded worker). Its
  in-process fixes (per-event tenant context, correlation-filtered lookup,
  M2M Flow token source) are implemented - BACKLOG WKR-ST1/WKR-TX1.
- The open-banking mutation handlers' same-transaction tenant-context
  discipline is landed in the (OpenFin8) core consent/integration
  paths.
- The business-feature catalogs of the historical functional designs inform
  the per-unit `BUSINESS.md`s; implemented-vs-functional deltas are tracked
  as open stories in `BACKLOG.md` (e.g. eTeller page set 2, ETA-5).

---

**Architecture & Design:** bank8 and its underlying concepts were designed by [Hamid Jahanzad](https://www.linkedin.com/in/hamidjahanzad/).
