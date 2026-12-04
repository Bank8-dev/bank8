# bank8 - Business Requirements & Functionality

> Autonomous, Quantum-Safe, Ultra-Low-Latency Core Banking

> Product extensibility in one line: banking behavior ships as
> sandboxed WASM edge functions on Sentin8:Func - isolated from the
> core ledger's atomic commit, polyglot (Rust/TypeScript first-class),
> and deployed with zero downtime.

> Audience: product owners, business analysts, and anyone evaluating what the
> bank8 vertical **does for the business**. For the overview read `README.md`;
> for wire-level detail read `DESIGN.md`. Per-unit BRDs live beside each
> service and app (`services/*/BUSINESS.md`, `apps/*/BUSINESS.md`) - this
> document is the vertical rollup; per-unit docs state the functionality, this
> one states the business.

---

## 1. Business Purpose

- **A complete retail bank on platform rails** - deposit and lending accounts,
  card issuing, domestic and cross-border payments; FDX v6.5 open banking
  is the OpenFin8 vertical (openfin8-ca), composed into bank8 environments
  delivered as one installable vertical, composed entirely on Sentin8
  platform services (identity, events, workflows, scheduling, storage).
- **Provable money invariants** - double-entry atomicity, idempotent money
  movement, immutable terminal states, and tenant isolation on every row are
  enforced by the platform's data plane, not by app conventions.
- **Consent-first data sharing** - customer financial data leaves the bank
  only under an explicit, revocable consent, with field-level minimization
  applied structurally before serialization.
- **Delegated counter banking** - branch staff operate on customer accounts
  through customer-approved, time-boxed, audited delegation instead of
  credential sharing.
- **Zero per-vertical infrastructure** - the vertical ships banking logic
  only; every cross-cutting concern is inherited from the platform, so a new
  tenant gets the full stack by enabling three services in an environment.

## 2. Business Scope (What the Vertical Provides)

| # | Capability block | What the business gets | Delivered by |
|---|---|---|---|
| 1 | Core banking | Customer registry; customer + internal accounts; an open product factory - any financial product is creatable as data (a free-form type + parameters + validation modules, no fixed catalog); double-entry postings; 3-D balances; scheduled jobs; statements; checksum-chained journal | Bank8:Ledger |
| 2 | Payment orchestration | Instructions, scheme flows (B8 on-us, SEPA, TIPS, SWIFT AGI on ISO 20022), card issuing/lifecycle/3DS, mandates, payees, routing catalogue, versioned rules, payment files, manual decisions, recurring payments, sandbox simulators | Bank8:Payments |
| 3 | Open banking | FDX v6.5 provider APIs, consent lifecycle + enforcement, CSDF data minimization, recipient registration (DDCR/DDPM), HMAC-signed notifications, certification metrics | OpenFin8 |
| 4 | Regulatory reporting | Jurisdiction registry as runtime data; filing calendar; return generation + XBRL/CSV packaging; submission/amendment lifecycle; AML/CTF filing (STR/SAR/CTR/EFTR/LCTR) - the vertical's single filing executor | Bank8:Reporting |
| 5 | Prudential risk | Continuous exposure measurement from posting/payment events; Basel capital, LCR/NSFR liquidity, IFRS 9 ECL staging; limit monitoring with breach events; declarative stress scenarios | Bank8:Risk |
| 6 | AML/CTF compliance | KYC/CDD, beneficial ownership, PEP determination, customer risk rating; real-time sanctions screening + transaction monitoring; alert/case lifecycle - detection only, filing via Reporting | Bank8:Compliance |
| 7 | **Lending** | Loan products with versioned, simulatable amortization templates; origination (apply/approve/reject); disbursement (full and tranche); repayment with rule-driven allocation; daily accrual; delinquency ageing and collections queue; restructure, re-age, write-off, charge-off; collateral and guarantors; participant syndication; the borrowing base for collateral-backed credit lines (daily certificate, point-of-spend authorization, repayment sweeps) | Bank8:Lending |
| 8 | **Book of account** | Governed chart of accounts; declarative product→GL activity mapping; replayable double-entry journal projected from committed postings; trial balance; profit & loss and balance sheet; period close with retained earnings; FX catalogue and period-end revaluation | Bank8:Accounting |
| 9 | **Branch operations** | Office hierarchy and staff; tellers with cash limits; cashier sessions with server-generated shift summaries and recorded variance; cash allocation and settlement; vault position; denominational counts; cash in transit | Bank8:Branch |
| 10 | Product extensibility | Tenant-authored banking behavior (fee hooks, tiered interest, velocity limits, sweeps) compiled to WASM and executed in Sentin8:Func - sandboxed edge functions around the ledger's atomic commit; product changes deploy as data operations, zero core restart | Sentin8:Func + ledger/hooks |
| 11 | Customer banking app | Sign-up/sign-in, account opening, balances/transactions, transfers, statements, notifications, consent review/revocation; **lending** - apply, track, repay, view loan schedule and loan statement | apps/ebank |
| 12 | Open-banking recipient app | Provider discovery, consent journeys, consented account/transaction data - **owned by the openfin8 vertical as eOpenCA** (openfin8-eopenca) | - |
| 13 | Branch teller terminal | Customer search/onboarding, CIBA-delegated counter operations (cash/cheque deposits, withdrawals, transfers), receipts, ops cockpit (batches, DLQ, decisions, tasks); **lending** - officer queue, approve/disburse, collections; **branch** - shift open/close, drawer counts | apps/eteller |
| 14 | Vertical admin console | Single staff console rendering the services' SDUI admin pages; service health + per-environment service enablement | apps/admin |
| 15 | Shared contracts & SDK | Typed wire DTOs and a unified Rust SDK facade (`bank8::{service}`) for internal and third-party integrators | crates/*/contracts, sdk/rust/bank8 |
| 16 | Quality & delivery gates | UI-only Playwright E2E lifecycle; Debian packaging (.deb with binaries + SQL + registry + app assets) | bank8-e2e, packaging/debian |

**What the vertical does NOT own (business boundary):**

| Out of scope | Owned by |
|---|---|
| Identity, sign-in, consent/authorization UI, CIBA approval journeys | Sentin8:Auth |
| Client session custody, token attach, proxy, delegation gateway | Sentin8:BFF |
| Event transport/durability, consumer DLQ, relay delivery | Sentin8:Bus |
| Multi-step workflow execution, retries, wait states | Sentin8:Flow |
| Schedule timing (recurring jobs, statement runs) | Sentin8:Cron |
| Tenant-authored executable hooks (WASM) | Sentin8:Func |
| Statement/document bytes | Sentin8:Storage |
| Business metrics aggregation | Sentin8:Stat |
| Org/env/app store lifecycle, service enablement | Sentin8:Sys / Sentin8:App |
| Ingress, TLS, hostname→instance resolution | Sentin8:Proxy / Sentin8:TLS |

## 3. Business Capabilities

### 3.2 Product extensibility (Edge functions on Sentin8:Func)

The ledger decouples money movement from product logic: custom banking
behavior compiles to WASM and executes in the platform's isolated
edge-function service, reacting to ledger events through typed hooks.
Product changes are deployments of data, not engineering releases.

| Capability | Business rule |
|---|---|
| Hook points | The ledger fires `pre_posting` (before an instruction commits), `post_posting` (after the batch commits), `scheduled_event` (interest/fee timing), and account `activation`/`deactivation` hooks; supervisor contracts (sweeps) bind a module id directly. |
| Blast radius | Executing a broken or malicious module cannot corrupt the core: linear-memory sandbox + fuel cap + wall-clock deadline, WASI refused at upload, imports restricted to declared host functions - a module failure is a structured error, never a ledger defect. |
| Polyglot authoring | First-class targets are Rust and TypeScript; any language producing standard WASM works - no proprietary scripting language, no vendor lock-in. |
| Product versioning | Every product version owns a WASM registry entry (sha256 hash, size, language, declared hooks, per-version parameters) with a pending → active pointer - activating a new version needs no core restart. |
| Safe rollout | Modules pass upload validation, then a synthetic-state simulation (`POST /v1/contracts/simulate`, journaled, no domain writes) before activation - payment logics can migrate inline hooks to Func modules in one call (`POST /v1/logics/{id}/migrate-wasm`). |
| Edge-function discipline | A hook moves money only by re-entering the posting pipeline via the proxy-back endpoint - unbalanced batches are still rejected, idempotency keys still dedupe; an edge function never relaxes a core invariant. |
| Zero-downtime | Module lifecycle is draft → active → deprecated; activating supersedes the running version with no service restart, so fee/pricing updates are mid-day data operations, not change windows. |

### 3.3 Core banking (Bank8:Ledger)

| Capability | Business rule |
|---|---|
| Customers | Every banking customer is registered with at most one platform identity linkage. |
| Accounts | A customer account must reference an active product and a customer; internal accounts belong to the bank's own `institution` customer and are invisible to bank customers. |
| Product factory | Products are data: typed parameter sets compose validation modules; parameters resolve global → product → account; launching/changing products needs no engineering. |
| Postings | A posting batch must net to zero per denomination or it is rejected before anything is written; every movement is idempotent; original postings are never mutated - corrections are adjustments. |
| Balances | Three-dimensional balances (denomination, address, phase) with end-of-day history; concurrent postings serialize on the balance row. A hold reserves balance without moving it (card authorisations, pending cheques, disputes): availability is the balance less the active holds, a release is final history with a mandatory reason, and a retried authorisation returns the existing hold instead of stacking. |
| Time-driven movement | Schedules generate posting batches through the same engine; Cron owns timing, the ledger owns correctness (schedule retries are idempotent per schedule+date). |
| Statements | Statement documents are generated per account/period into Storage and regenerate idempotently on demand. |
| Trail | Every change lands in a checksum-chained, replayable journal plus a fail-closed audit trail. |
| Bulk & control | Account migrations/update batches with per-item retry; processing groups pause/resume batch windows. |
| Seeded plumbing | Internal counterparty accounts (interest, fee, penalty, teller cash/cheque/clearing/suspense) are seeded per denomination when the ledger is enabled - every booked amount has a real counterparty account. |
| Equity & distributions | Equity is held in classes (ordinary/preference) and registered per holder account - one live holding per account+class. A declared distribution pays each holder **pro rata to share-days held within the period**, not to a snapshot: a holder present for 1 day of 90 is entitled to 1/90. The split is exact in decimal, so the parts sum to the declared amount to the last cent. One declaration per class per period. Payout debits retained earnings (profit leaving equity, not an expense); withheld tax posts to a liability, never income. |
| Deferred & withheld amounts | Revenue received before the service is delivered is held as unearned income and recognised over the service period; tax withheld from a customer posts to a liability the bank holds for the revenue authority. Neither is recognised as revenue on receipt. |

### 3.5 Payment orchestration (Bank8:Payments)

| Capability | Business rule |
|---|---|
| Instructions | Every instruction is idempotent and guarded by a state machine: `pending → processing → completed/failed/cancelled`, with `waiting` for manual decisions and async scheme callbacks; terminal states never regress. |
| Scheme flows | B8 on-us, SEPA, TIPS and SWIFT AGI run over a typed ISO 20022 catalogue with UETR tracking and ISO 8583 decline mapping; every money movement is posted through Bank8:Ledger's public API - payments never balance directly. |
| Cards | Card issuing, 5-state lifecycle, PIN management, velocity controls, and 3-D Secure run as first-class business objects. |
| Mandates & payees | pain.009 mandates and the payee registry bind payment initiation to approved counterparties and amount limits. |
| Rules & routing | Versioned rule-set drafts never execute until published; the routing catalogue binds instruments to routes and rules. |
| Files | Payment files are ingested, submitted, and debatched per-file with a dedicated Flow workflow per step. |
| Decisions & tasks | Manual decisions and approval tasks require an audited actor claim; availability (503) is never conflated with authorization (403). |
| Recurring | Recurring/scheduled payments register with Sentin8:Cron; timing is platform-owned, execution re-enters the same instruction pipeline. |
| Sandbox | Scheme simulators (cards, credit transfers, FedNow, SWIFT AGI) exercise production-parity paths for integration testing without live schemes. |

### 3.6 Open banking (OpenFin8)

| Capability | Business rule |
|---|---|
| Consent control | No consent, no data: every provider route passes consent middleware (valid, unexpired, scope-covered) on top of RLS - a route cannot bypass it; revocation stops serving on the very next call. |
| Consent lifecycle | `ACTIVE → REVOKED` (reason + initiator recorded) or `ACTIVE → EXPIRED` via the consent's duration window (`ONE_TIME` / `PERSISTENT` / `TIME_BOUND` + lookback); expiry is introspection-driven, never cached. |
| Data minimization | Responses are projected to the granted CSDF clusters before serialization, narrowed by scope, product category, and requested fields; unknown scopes grant nothing. |
| Recipient onboarding | External recipients register dynamically (RFC 7591/7592 DCR proxy) with DPoP sender-constrained tokens; no static recipient list exists. |
| Data serving | Consented accounts, transactions, statements, and customer info are served through `/fdx/v6/*`; unimplemented FDX families (rewards, tax forms, investments) return the standard FDX unsupported response. |
| Money movement | Recipient-initiated transfers/payments are consent-checked by open banking (OpenFin8) and executed by Bank8:Payments - one executor for money movement. |
| Notifications | Delivery pushes HMAC-signed webhook notifications per subscription with retry backoff; exhausted deliveries are marked failed for admin triage, never silently dropped. |
| Certification | `/fdx/v6/certification-metrics` derives data-call and consent-transition evidence from audited traffic for FDX certification review. |

### 3.7 Lending (Bank8:Lending)

Lending is a product line on the same ledger, not a separate book.

| Capability | Business rule |
|---|---|
| Loan products | A lending product declares a versioned schedule template, interest method, day-count convention, allocation order, fee set, and term bounds. A change creates a new version; live loans keep their opening version until explicitly migrated. |
| Schedule templates | Templates are versioned and simulatable - a preview writes nothing and is journaled, so a product decision has evidence before it reaches a customer. |
| Origination | Application moves draft → submitted → approved or rejected. Approval requires an audited actor; a loan opens only from an approved application and binds its ledger account in the same flow. |
| Schedule generation | A schedule must amortize exactly: principal installments sum to the disbursed principal, and the final period absorbs the residual so the balance closes to zero within currency scale. A non-closing schedule is rejected, never plugged. |
| Disbursement | Full or tranche disbursement posts through the ledger; a tranche cannot exceed remaining commitment. |
| Repayment | Repayments apply in the product's declared precedence (penalty → fee → interest → principal) and the split is persisted, so every repayment is explainable after the fact. Overpayment becomes a refundable credit balance. |
| Accrual | Interest accrues daily to an accrual address and is applied at the cycle boundary. Accrual is idempotent per (loan, date) - a cron retry never double-accrues. |
| Delinquency | A loan is delinquent when an installment is unpaid past due date plus grace. State transitions emit one event each, never one per day, and surface on the collections queue. |
| Restructure | Rescheduling replaces future unpaid periods; re-ageing resets the delinquency clock. Both are audited and additive - prior schedules remain readable. |
| Write-off | Write-off posts outstanding principal and interest to the bank's write-off accounts and moves the loan to a terminal state. It is not a delete. |
| Collateral | Coverage is advisory per product; a shortfall is recorded rather than silently allowed or silently blocked. |
| Syndication | A loan can be funded by more than one lender: each participant, **including the bank's own lead share**, holds an effective-dated percentage of the loan. Every money movement - drawdown, repayment, interest, fee, write-off - is allocated across participants in force **on the movement's date**, and the parts sum to the movement exactly. A participant selling down mid-loan changes the shares from a date forward and never rewrites movements already allocated. Disbursement is *funded* by the participants, not created: a syndicated drawdown draws on each participant's funding account, so the money path stays conserved. |
| Borrowing base | A collateral-backed credit line gets a daily **certificate**: the line's collateral readings, valued at the authored LTV ladder with confidence-low used in place of point estimates, produce the day's limit. One certificate per (line, day), immutable after issue - intraday collateral swings never re-price a settled day. Every point-of-spend authorization is a sub-second decision that names the certificate it enforced; a retry lands on the original decision, never a second. The limit is always the tighter of the certificate and the ledger's own product-level availability. Sweep-based repayment is opt-in per source and idempotent per day. The LTV ladder itself ships as a **draft** the operator authors - the bank never ships someone else's risk appetite as a default. |

### 3.8 Book of account (Bank8:Accounting)

| Capability | Business rule |
|---|---|
| Chart of accounts | A governed tree of GL accounts (asset, liability, equity, income, expense) declaring normal balance. An account with posted lines cannot be deactivated - history stays interpretable. |
| Activity mapping | Declarative rules bind `(product_type, instruction_type)` to a debit and a credit GL account. A product cannot be activated unless its mappings resolve to active accounts - misconfiguration is caught at launch, not at a customer's posting. |
| Journal projection | Each committed posting projects to exactly one journal entry per environment; the projection is idempotent per ledger posting id, so replay and re-projection never double-count. |
| Balance proof | Debits equal credits per entry. A violation raises `gl:imbalance` and fails the trial balance rather than presenting a plausible wrong number. |
| Statements | Trial balance per period; profit & loss for a period; balance sheet as of a date. A non-balancing trial balance is a `409`, not a tolerated state. |
| Period close | Closing rolls the period result into retained earnings and locks the period. A re-run does not double-roll; reopening is audited. |
| FX catalogue | Rates are effective-dated and append-only - a historical rate is never rewritten, because prior statements must reproduce exactly. |
| Revaluation | Period-end unrealized revaluation posts through the ledger's public API, idempotently per (period, account, currency). Accounting never writes money directly. |

The service is a **deterministic projection of the ledger's committed
journal**, not a co-writer of the posting transaction. The ledger keeps
atomicity; Accounting derives the financial interpretation - which means
the book can be rebuilt from genesis at any time, and an accounting
outage can never block a payment.

### 3.9 Branch operations (Bank8:Branch)

| Capability | Business rule |
|---|---|
| Office hierarchy | Offices form a tree with a dot-path, so a subtree is a prefix query. An office with open sessions or assigned staff cannot be deactivated. |
| Staff | A staff record belongs to one office; a transfer is audited. Staff are business records, not credentials - identity stays with the platform. |
| Tellers | A teller carries per-transaction and per-shift cash limits, enforced before a posting rather than reported afterwards. |
| Cashier sessions | Cash cannot move without an open session at the source. A close records a counted figure per denomination; the variance is stored, never adjusted away. |
| Shift summary | Generated server-side from recorded movements and immutable once the session closes; a correction is a new audited adjustment. |
| Cash allocation | Every allocation is a ledger posting between drawer, vault, and clearing accounts, and cannot exceed available cash or the teller's limit. |
| Vault position | Derived from allocation and settlement movements - never typed in. |
| Cash in transit | Funds move to a suspense position and land at the destination only on receipt, so an unreceived transfer is visible and aged rather than lost. |

### 3.10 Experiences (apps)

| App | Persona | Capability rules |
|---|---|---|
| ebank | Retail customer | Self-service onboarding, account opening (any active ledger product - the catalog is data, not an enum), transfers (idempotent by construction), statements via signed URLs, consent view/revoke; **lending** - apply for a product, track the decision, view the schedule, repay, download a loan statement; no credential ever reaches the client. |
| eteller | Branch teller | Customer search/onboarding run on the staff token; all customer operations ride customer-approved CIBA delegation (`act` = teller), time-boxed and audited; internal accounts resolve staff-only; **lending** - officer queue, approve, disburse, capture repayments, collections worklist; **branch** - shift open/close, drawer counts, shift summary. |
| admin | Bank staff | One console for the whole vertical: services' SDUI admin pages, service health, per-environment service enablement; every mutation admin-scoped and audited upstream. |

## 4. Business Events (Outbound)

The vertical's complete event surface is three Bus families plus one inbound
platform trigger (event naming: `bank8:{service}:{resource}:{operation}`):

| Family | Producer | Volume | Business meaning |
|---|---|---|---|
| `bank8:ledger:*` | Bank8:Ledger | 30 resource types | every account/product/posting/schedule/adjustment lifecycle change - downstream recon, statement triggers, AI fraud-scan hook |
| `bank8:payments:*` | Bank8:Payments | 25 resource types (+ specific flows: retried/cancelled/repaired/wasm-migrated) | instruction lifecycle, card/cardholder lifecycle, rules publishing, files, decisions - drive the embedded re-drive worker and downstream consumers |
| `bank8:lending:*` | Bank8:Lending | 11 resource types | application decisions, loan open/disburse/repay/accrue, delinquency transitions, restructure, write-off - drive Risk, Compliance, and Accounting |
| `bank8:accounting:*` | Bank8:Accounting | 9 resource types | GL account and mapping changes, journal projection, period close/reopen, FX rates, revaluation, `gl:imbalance` - drive Compliance alerting and Reporting inputs |
| `bank8:branch:*` | Bank8:Branch | 8 resource types | office/staff/teller changes, cashier open/close, cash allocated/settled, variance, vault transfers - drive Accounting and branch reporting |
| `bank8:open-ca:*` | OpenFin8 | 16 resource types | consent granted/revoked/expired, recipient registrations, PIP parties, notification subscriptions - drive recipient-side reconciliation |

**Inbound (consumed):**

| Event | Consumer | Reaction |
|---|---|---|
| `sentin8:sys:service:updated {enabled}` | ledger env-init consumer (the OpenFin8 services register their own) | idempotent per-tenant seeding - internal counterparty accounts; provider profile + recipient-client registration |
| `bank8:payments:instruction:*` | payments embedded worker | guarded re-drive of stalled/failed instructions via Flow |
| `bank8:payments:instruction:completed` | ledger trigger (registered) | posting callback reconciliation |

## 5. Business Rules & Invariants

1. **Books never drift** - a posting batch that does not balance per
   denomination is rejected before any row is written.
2. **Money movement has one executor** - all movement, from app transfers to
   open-banking-initiated payments, realizes as Bank8:Ledger postings via the
   public
   API; no service ever writes another's balances or tables.
3. **Retries are safe by construction** - posting/instruction idempotency keys
   are unique per tenant; teller retries, payment instruction replays, and
   schedule re-runs can never double-post.
4. **Terminal states are final** - completed/cancelled/revoked/closed states
   never regress; every state transition is a guarded update.
5. **No consent, no data** - external data access exists only inside an
   explicit customer consent; revocation takes effect immediately.
6. **Minimization is structural** - only CSDF-granted clusters are ever
   serialized; scope, product category, and requested fields can only narrow.
7. **The teller never holds customer credentials** - counter operations ride
   customer-approved, time-boxed delegation, attributable to the teller.
8. **The bank's plumbing is not the customer's business** - internal accounts
   are seeded, owned by the institution customer, and visible only to staff
   surfaces.
9. **Every row is tenant-isolated** - FORCE-RLS on `env_id` across all 114
   domain tables, with holder-scoping on customer-held records.
10. **Money is exact** - `rust_decimal` end to end; the JSON wire format is a
    decimal string. Exactness has consequences beyond storage: any operation that
    DIVIDES a fixed sum between parties must allocate by remainder so the parts
    sum to the whole. Rounding each party independently either strands a residual
    that never clears or pays out more than was declared, and floating-point
    division makes it worse - a `double` split of a declared amount does not
    reliably reproduce that amount. Pro-rata splits (interest, distributions,
    fee allocation) use exact decimal arithmetic and a largest-remainder
    distribution of the leftover.
11. **Secrets are referenced, never stored** - provider tokens, recipient
    keys, and notification secrets live as secret references (including the
    sealed DPoP key reference).
12. **Drafts never execute** - unpublished rule versions cannot affect
    payment outcomes; simulators are explicit, production-parity paths.
13. **Edge-function code stays outside the core's blast radius** - tenant
    hooks run as sandboxed WASM on Sentin8:Func, never in the ledger's
    transaction loop; a hook can only act on money through the same
    validated posting pipeline every internal caller uses.

## 6. Target-User Roles & Use Cases

| Persona | What they do with the vertical |
|---|---|
| Retail customer | Banks end-to-end from the eBank app: sign-up, open products, monitor balances/transactions, transfer, download statements, grant/revoke open-banking data sharing. |
| Fintech customer | Uses the recipient app (eOpenCA, openfin8 vertical) to discover the bank as a provider, consent, and view consented account/transaction data. |
| Branch teller | Serves walk-in customers from eTeller: onboarding, customer-approved counter operations, receipts. |
| Branch operations staff | Administers batches, DLQ replay, manual decisions, approval tasks from the admin console. |
| Bank administrator | Manages products, the open-banking provider profile, recipient registrations, service enablement, and monitors health from the admin console. |
| External open-banking recipient (machine persona) | Registers dynamically, consumes consented data under CSDF minimization, receives signed notifications. |
| Platform operator | Installs the vertical once per tenant environment (enable three services); everything else is vertical-owned and automated. |
| Integrator | Builds against the unified Rust SDK facade and typed contracts. |

## 7. KPIs / Success Criteria

- **Financial correctness:** zero unbalanced batches committed; zero
  double-posted instructions across all retry paths.
- **Reliability:** all vertical journeys pass the UI-only E2E lifecycle
  (sign-up → products → teller delegation → deposit → consent → recipient
  data) without direct backend access.
- **Latency:** synchronous posting path completes within interactive budget
  (single Flow hop for orchestration; atomic ledger commit); open-banking reads served
 (by OpenFin8)
  from consent-checked single-pass middleware.
- **Security:** zero token/credential exposure incidents; every M2M
  credential certificate-bound; every cross-tenant probe denied and audited.
- **Compliance:** every domain mutation journaled (checksum-chained) and
  audited; open-banking certification evidence produced from real traffic.
- **Operability:** tenant enablement is one toggle per service; upgrades are
  rolling and zero-downtime (drain-gauged).

## 8. Dependencies & Reliance on Other Services

| Dependency | Why the business relies on it |
|---|---|
| Sentin8:Auth | Identity plane, hosted sign-in/consent UI, CIBA, DCR for every workload and recipient |
| Sentin8:BFF | Token custody, scope gating, proxy, delegation gateway (teller CIBA) |
| Sentin8:Bus | Event durability, consumer groups, DLQ, SSE consume for the payments worker and env-init consumers |
| Sentin8:Flow | Payment orchestration engine (step execution, retries, wait states, file debatch, statement regeneration) |
| Sentin8:Cron | Timing for schedules and recurring payments |
| Sentin8:Func | Tenant-authored hooks (the vertical composes, Func executes) |
| Sentin8:Storage | Statement and document byte custody |
| Sentin8:Stat | Business metrics aggregation |
| Sentin8:Sys / Sentin8:App | Org/env lifecycle, service enablement events, app store listings |
| Sentin8:Proxy / Sentin8:TLS | Ingress, post-quantum TLS, hostname→instance resolution |

## 9. Acceptance Criteria

1. A tenant environment can be brought from zero to full banking by enabling
   the three services - internal accounts, provider profile, and recipient
   registration self-seed from the platform's service-updated event.
2. A customer can open a product and transfer money in the eBank app; a
   retried transfer never double-posts.
3. A teller can serve a customer with the customer's remote approval only;
   no teller path executes customer operations on staff authority.
4. An external recipient can register dynamically, obtain consent, and
   retrieve only the consented, minimized data; revocation cuts access on the
   next call.
5. Every instruction reaches a terminal state through the Flow engine with
   audited steps; stalled instructions re-drive via the embedded worker.
6. All 114 domain tables are FORCE-RLS'd; cross-tenant access is denied and
   audited.
7. The UI-only E2E lifecycle passes end to end through real user journeys.
8. The vertical installs as a Debian package (`bank8` depending on
   `sentin8` + `sentin8-common`) and enrolls declaratively (
   `vertical enroll`).
9. Open-banking certification evidence (contract, security, CSDF, operational tests +
   metrics) is produced and reviewable.
10. Every capability in this document is covered by its unit's
    `BUSINESS.md` and exercised by tests or the E2E suite.

## 10. Open Business Questions

- **Live scheme certification** (Visa DPS/MDES, SWIFT AGI) is tenant-driven
  by design - the vertical ships the runbook and simulators; when does a
  tenant need production scheme accreditation to go live?
- **Recurring payments** operate behind the `v1beta` surface until the
  recurring E2E spec is exercised - what is the promotion bar?
- **eTeller page set 2** (card management, payment instructions, file
  upload, simulator, mandates, standing orders, closure/freeze) extends the
  counter surface - where does counter scope end and admin-console scope
  begin? (BACKLOG ETA-5)
- **Open-banking certification daily-rollup table + evidence admin page** are deferred
  until poll-volume scale demands them - what review volume triggers the
  build? (openfin8-core DESIGN.md §10)

---

**Architecture & Design:** bank8 and its underlying concepts were designed by [Hamid Jahanzad](https://www.linkedin.com/in/hamidjahanzad/).
