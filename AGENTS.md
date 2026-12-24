# AGENTS.md - Bank8 Operating Rules

> Binding for all AI agent work opened in the `bank8/` repo. Inherits the
> platform rules from the aggregation root `../AGENTS.md` (the canonical
> file); this file carries the shared digest below plus the bank8-specific
> facts and invariants. Nothing here loosens a platform rule.


## Identity and kind

- Domain unit: **vertical**. GitHub org: `Bank8-dev`.
- Group version: `VERSION` = `1.0.0` (carried by group `CHANGELOG.md`).
- Platform facade: `sentin8` git tag `sdk-v1.0.10`. Group facade: `bank8-sdk`,
  current tag `bank8-v1.0.1`.
- Registry: `catalog.json` (group root, captain catalog via
  `SENTIN8_CAPTAIN_CATALOG_PATHS`). No group `vertical-registry.json` -
  scopes/triggers/schedules/SQL/roles come from each binary's
  `--print-registration`.

## Repository map

| Repo | Role |
|---|---|
| `bank8-sdk/` | Facade SDK workspace (`bank8::…` namespace) + shared test harness |
| `bank8-policy-harness/` | Policy test harness (dev-dependency, pinned by tag) |
| `bank8-ledger/` `bank8-payments/` `bank8-accounting/` `bank8-branch/` `bank8-compliance/` `bank8-lending/` `bank8-reporting/` `bank8-risk/` | Service repos (one git repo each, `bank8:{service}` in `catalog.json`) |
| `bank8-ebank/` `bank8-eteller/` `bank8-admin/` | Flutter apps (registered as `apps` fragments) |
| `bank8-site/` | Public site (site-engine harvested) |
| `bank8-e2e/` | Playwright suite: web + Android/Patrol legs |
| `scripts/` | CI-gate scripts (blocking): `check-ci-gates.sh`, `check-db-skip-guard.sh`, `check-health-version.sh`, `check-service-actions.sh`, `test-db.sh` |

## Build, run, and enroll

- Group make targets: `make build` (DAG: `build-sdk` -> `build-services`),
  `make build-apps` / `make build-flutter`, `make test` / `make test-db`,
  `make test-openapi`, `make enroll`, `make status` / `start` / `stop`,
  `make clean`.
- Compile only via make targets; builds are stamped
  (`SENTIN8_BUILD_PROFILE`, `SENTIN8_GIT_SHA`). Fleet-profile wrappers take
  `-release`/`-debug` suffixes.
- Per-service repos wrap their own lifecycle: `build`/`test`/`lint`,
  `start`/`stop`/`restart`/`upgrade` (Sentin8:Captain under the hood),
  `status`, `enroll`.
- Dependencies: `sentin8 = git = "https://github.com/Sentin8/sentin8-sdk", tag = "sdk-v1.0.10",
  `bank8 = git = "https://github.com/Bank8-dev/bank8-sdk", tag = "bank8-v1.0.1"
  - tags only, no path deps, no `[patch]` overrides.

## Registration contract

- `catalog.json` entry per service: `service_type` (`bank8:{service}`),
  `binary`, `database_env_vars` (`BANK8_{SERVICE}_DATABASE_URL`).
- Each service repo carries `service-registration.json` (identity/metadata);
  scopes, event triggers, schedules, SQL, M2M grants, PostgreSQL roles and
  `cross_schema_grants`, policy sets, relations, admin UI, and OpenAPI are
  emitted by the binary's `--print-registration --section=...` and applied
  by `sentin8-cli vertical init` then `vertical enroll`.
- PostgreSQL roles: one per service (`bank8_{service}_service`, `bypass_rls: false`,
  database `bank8`), cross-schema reads declared per table, never blanket.

## Testing

- `bank8/bank8-e2e/` (Playwright + TypeScript):
  `make install` (pnpm frozen + Chromium), `make lint`, `make test`
  (web leg then Android leg), `make test-web`, `make test-android`,
  `make test-android-patrol/-journey/-ciba/-all`,
  `make test-lifecycle/-protocol/-ciba/-backoffice/-payments/-lending/-branch/-accounting`,
  `make report`, `make clean`.
- Android is a first-class leg here (Patrol drives native UI outside
  Flutter; CIBA approval happens on the device). Keep both legs green when
  touching auth/consent surfaces.
- The bank8 CI gate scripts under `scripts/` are blocking; do not weaken
  their checks to make a build pass.
- E2E is UI-only per the digest: browser + BFF proxy, never direct SQL or
  backend calls.

## Group invariants

1. Bank8:Ledger delegates scheduling to Sentin8:Cron and contract hooks to
   Sentin8:Func - it runs no scheduler and compiles no WASM
   (`bank8-ledger/DESIGN.md`).
2. Bank8:Payments delegates step execution to Sentin8:Flow and calls
   Bank8:Ledger for financial movement - never shadow-writes ledger
   balances (`bank8-payments/DESIGN.md`).
3. Every service keeps its own PostgreSQL role and schema in the `bank8`
   database; RLS on every tenant table per the digest.
4. The Android e2e leg is not optional; a change that breaks Patrol/CIBA
   specs is a defect, not a known failure.

## Documentation map

- Group level: `README.md` (overview), `DESIGN.md` (vertical DDD:
  cross-service flows, the `bank8` database, registration contract),
  `BUSINESS.md`, `CHANGELOG.md`, `VERSION`.
- Per service/app: `README.md` + `DESIGN.md` + `BUSINESS.md` +
  `PRODUCT.md` + `SECURITY.md`, refreshed in the same change as code
  (see `documents.md` at the aggregation root).
- Code comments reference the relevant service `DESIGN.md` section.

<!-- AGENTS-DIGEST-START -->
## Platform Rules Digest

The binding rule set, restated compactly. This block is the embeddable
source of truth: every domain-unit group (`{group}/AGENTS.md` in each
vertical and extension repo) carries it verbatim - verified by
`scripts/check-agents-md.sh`. The sections below the digest expand these
rules; when the digest and a long section disagree, the long section wins
and the digest is repaired.

- **English only** in all communication and all written artifacts.
- **No em/en-dash** (U+2014/U+2013) in any repo artifact - use a spaced
  plain hyphen. Range and compound hyphens keep plain `-`.
- **No machine-absolute paths** (`/home/...`, `/Users/...`, drive letters)
  in any artifact - repo-relative or runtime-resolved references only;
  dependency pins by git tag, never local path deps or `[patch]` shims.
- **Scratch files only under `/tmp/`** (system temp, never tracked); never
  pipe raw output into the transcript - redirect to a `/tmp/` file, then
  read a small window.
- **Terminal discipline**: no `!` inside double quotes; check every
  command's result before continuing; chain defensively.
- **Design-first**: no implementation without a design-doc update + a
  `backlog.md` story + the service `README.md`/`DESIGN.md`/`BUSINESS.md`
  refresh, in the same change as the code. Comments reference `DESIGN.md`.
- **Documentation follows `documents.md`**: greenfield, reality over plans,
  no migrations/history/dates in docs, rustdoc standard for public items.
- **No service counts and no implementation-language names** in doc/site
  prose ("eleven services", "Rust service", "Built with Rust" badges are
  banned); literal make targets, file names, and code-fence hints are fine.
- **Target state only** - no phases, waves, transitional defaults, or
  partial ships.
- **SDK version discipline**: platform SDK is `1.0.x`; only the patch
  component changes without owner approval; pins propagate by git tag.
- **Event names**: `vertical:service:resource:operation`, colon-separated,
  no dots. Scope names follow the same shape.
- **Zero vertical references in the platform group**; verticals never touch
  the platform database; every cross-service edge rides one of the four
  planes (`acme`/`auth`/`sys`/`bus`), one-way, never on the request path.
- **Restarts/deploys only via the group Makefile wrappers** (Sentin8:Captain
  under the hood); no `pkill`/`kill`/direct CLI when a make target exists.
- **Compile only via make targets** (`make build` at group root, the
  service repo's `make build`); never run `cargo build/check/clippy`
  directly; a warning-emitting build is not acceptable.
- **No migration code** - greenfield; change the `CREATE TABLE` schema and
  structs, re-run init; `sqlx::query!` caches are committed per repo.
- **E2E is UI-only** through the browser + BFF proxy; no direct SQL, no
  direct backend calls, no auth bypass in tests.
- **Tenant isolation is mandatory**: RLS + `FORCE ROW LEVEL SECURITY` on
  every tenant table, `set_tenant_context` awaited on the same connection,
  explicit `env_id` filters, Shield (`sentin8-policy`) decides authorization
  from live-resolved roles, `scope` only pre-filters.
- **Persistence via Sentin8:DB / Sentin8:Storage only**; secrets as
  references; capped connection pools; each service its own schema, its own
  PostgreSQL role - cross-schema reads declared `cross_schema_grants`,
  never blanket.
- **Service data access order**: membus refresh → Bus event → owner HTTP
  API; never another service's tables; events self-contained in payload;
  triggers declared in `vertical-registry.json`, registered at enroll.
- **Domains derive from `SENTIN8_DOMAIN`** - nothing hardcoded; Sentin8:Proxy
  is the single ingress; post-quantum TLS exclusive via `sentin8-tls`.
- **Flutter**: one shared package (`sentin8/sentin8-flutter`); apps never
  call backends directly - always `Bff8ApiClient` through Sentin8:BFF.
- **Group repos**: services/apps are sibling child repos, facade SDKs are
  separate tag-pinned git repos; registration via `catalog.json` +
  `service-registration.json` + the binary's `--print-registration`, applied
  by `sentin8-cli vertical init` / `vertical enroll`.
<!-- AGENTS-DIGEST-END -->
