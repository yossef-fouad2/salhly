# Salahly SecureGuard - Final Acceptance Audit

Audit date: 2026-12-12
Auditor role: independent acceptance review of the M0-M7 implementation
Evidence base: artifacts regenerated in this audit under `build/secureguard/`

## Verdict

**PARTIALLY VERIFIED - REMAINING GAPS**

Verified locally and against the hosted project: schema, RLS and grants, trusted
ingestion, deterministic
detection, alerting, incident audit trail, dashboard models/cubits/widgets,
pagination and filtering, injection inertness, scheduled detection, and
RLS-filtered Realtime delivery.

Not verified: R01 brute-force detection (the hosted `auth.audit_log_entries` stays
empty), Supabase Storage and PostgreSQL server logs, and the Flutter app running
on a device against the hosted project.

## 1. Architecture and implemented components

| Layer | Component | Location |
| --- | --- | --- |
| Schema | Security tables, RPCs, triggers, RLS | `supabase/migrations/202612120001_secureguard.sql` |
| Schema | Definer-invariant alignment for sanitizers | `supabase/migrations/202612120002_secureguard_invariants.sql` |
| Ingestion | Trusted secret + unverified client telemetry endpoint | `supabase/functions/security-ingest/` |
| Detection | Scheduler-secret and admin-JWT detection runner | `supabase/functions/security-detect/` |
| Detection | R01-R06 evaluation, scoring, dedupe | `salahly_private.security_evaluate_rules` |
| Instrumentation | BOLA denial in `get_service_request`, burst counters, role/profile triggers | migration 001, triggers `salahly_security_*` |
| Telemetry | AI input pattern signal (fixed pattern ids only) | `supabase/functions/ai-diagnose/handler.ts` |
| Delivery | RLS-filtered Realtime publication | migration 001, `supabase_realtime` |
| Client | Repository, models, cubits, 5-tab section, alert investigation | `lib/src/data/...`, `lib/src/ui/security/` |
| Evidence | Reproducible collector and report generator | `tools/secureguard/` |

Data flow:

```text
Auth audit / DB trigger / Edge function
        -> salahly_private.security_insert_event (validation, sanitization, bounds)
        -> public.security_events (RLS: admin read only, no client writes)
        -> salahly_private.security_evaluate_rules (trusted/platform only, windowed)
        -> public.security_alerts (unique rule+subject+window)
        -> supabase_realtime (RLS-filtered) -> Flutter dashboard
        -> public.incident_history (admin status/notes, append-only to clients)
```

## 2. Detection rule coverage

| Rule | Event type | Threshold / window | Trusted source | Verified scenario |
| --- | --- | --- | --- | --- |
| R01 | `AUTH_LOGIN_FAILURE` | 5 / 300s | `auth.audit` platform rows | 5 failures alert; 4 do not; out-of-window failure excluded |
| R02 | `UNAUTHORIZED_RESOURCE_ACCESS` | 3 / 600s | database verification | 5 non-owner reads -> risk 85 CRITICAL |
| R03 | `UNAUTHORIZED_RESOURCE_ACCESS` | 5 / 300s | database verification | same stream -> second alert at 5 |
| R04 | `ROLE_CHANGE_ATTEMPT` | 1 / 300s | admin-RPC denials | denied grant + denied rule change -> risk 92 CRITICAL |
| R05 | `SUSPICIOUS_REQUEST` | 1 / 300s | insert counters | 5th request / 10th quote -> alert |
| R06 | `AI_INPUT_FLAGGED` | 1 / 600s | AI edge function | pattern ids only, no content -> alert |

Scoring is `clamp(0..100, base + max(0, events - threshold) * step)`, with the
calculation stored on each alert and the severity band re-derived and asserted
against the score in the audit suite.

Unverified client telemetry is never evaluated by any rule, and rule
configuration rejects any attempt to enable that behaviour.

## 3. Security test matrix

### Pipeline trace (input -> expected -> actual)

| Stage | Input | Expected | Actual | Evidence |
| --- | --- | --- | --- | --- |
| Ingestion auth | `POST /security-ingest` with no bearer | 401 | 401 `unauthorized` | `security-ingest/handler_test.ts` |
| Ingestion auth | 64-hex ingest secret | trusted path, `verified:true` | 200 `{verified:true}` | same |
| Ingestion auth | valid user JWT | unverified path, server-derived actor | 200 `{verified:false}`, no `p_actor_id` sent | same |
| Ingestion auth | forged `actor_id`/`severity`/`source`/`trust_level` | 400 | 400 `invalid_schema` | same |
| Persistence | credential-like metadata | rejected before DB | 400 `credential_in_metadata` | same |
| Persistence | duplicate `source_event_id` | one row | same id returned, count 1 | `$pagination_and_filters$` |
| Persistence | future / ancient trusted timestamp | 22023 | 22023 | `$guards$` |
| Persistence | unknown event type, client trust downgrade | 22023 | 22023 | `$guards$` |
| Detection | 5 platform failures, 300s | R01 alert, HIGH 60 | 1 alert, risk 60, band HIGH | `$auth_bruteforce$` |
| Detection | 4 failures | no alert | no R01 alert | `$guards$` |
| Detection | 5 reads of a foreign request | R02 CRITICAL 85 + R03 | both alerts, exact risks | `$bola$` |
| Detection | denied admin grant + rule change | R04 CRITICAL | 1 alert, risk 92 | `$privilege_escalation$` |
| Detection | 5th request / trusted counter | R05 | 1 alert | `$resource_and_ai$` |
| Detection | AI pattern ids | R06, no content | 1 alert, pattern ids only | `$resource_and_ai$` |
| Detection | re-run same window | no duplicate | alert count unchanged | `$auth_bruteforce$` |
| Correlation | R01 alert | references triggering platform event | event matches type/actor/trust | `$guards$` |
| Realtime | stream error | offline state, retry resubscribes once | verified | `test/security_guard_test.dart` |
| Realtime | event delivered after error | banner cleared | verified | same |
| Dashboard | paged event list | no overlap, filters exact | verified | `$pagination_and_filters$` |
| Incident | NEW -> ACKNOWLEDGED -> INVESTIGATING -> RESOLVED | each step + history | 4 history rows, timestamps set | `$incident_management$` |
| Incident | NEW -> NEW via `NEW` status | rejected | `updated:false`, `invalid_status` | `$incident_management$`, `$guards$` |

Each column is reported independently. "Prevented" means the action was denied.
"Detected" means a rule matched trusted evidence. "Logged" means stored
evidence exists. "Alerted" means an alert row was produced.

| Scenario | Prevented | Detected | Logged | Alerted | Evidence |
| --- | --- | --- | --- | --- | --- |
| Repeated auth failures (T01) | n/a (credentials unchanged) | Yes (R01) | Yes, platform rows, no credentials/email | Yes, HIGH 60 | `$auth_bruteforce$` |
| 4 failures below threshold | n/a | No (correct) | Yes | No (correct) | `$guards$` |
| Failure outside 300s window | n/a | No (correct) | Yes | No (correct) | `$guards$` |
| Customer A reads customer B request (T02) | Yes, `NULL` and no owner data | Yes (R02/R03) | Yes, trusted denial, no request content | Yes, CRITICAL 85 | `$bola$` |
| Provider reads customer request | Yes, `42501` / zero rows | Not journaled | Platform logs only | No | `service_requests_rls.sql:967-1000` |
| Non-admin alert update/note | Yes, `updated/saved=false` | Yes (ACCESS_DENIED) | Yes | R03 when threshold met | `$incident_management$` |
| Non-admin rule change | Yes | Yes (R04) | Yes, ROLE_CHANGE_ATTEMPT | Yes, CRITICAL | `$privilege_escalation$` |
| Self-grant administrator (T03) | Yes, no admin row created | Yes (R04) | Yes | Yes, CRITICAL 92 | `$privilege_escalation$` |
| Request/quote burst (T04) | Business insert allowed (monitoring only) | Yes at counter threshold (R05) | Yes, trusted counter | Yes | `$resource_and_ai$` |
| Client telemetry flood | Yes, 30/hour bucket then `null` | n/a (unverified excluded) | Accepted rows only | No (by design) | `$client_telemetry$`, edge tests |
| SQL injection text | Yes, bound parameters, tables intact | No signature rule | Yes, stored literally | No | `$guards$` |
| XSS indicator in metadata | Yes, inert JSON string, text-only UI | No signature rule | Yes | No | `$guards$` |
| Suspicious AI input (T05) | Schema validation retained; request not blocked | Yes (R06) | Pattern ids only, no prompt/image | Yes, HIGH 55 | `$resource_and_ai$`, `ai-diagnose` tests |
| Private Storage read/download | Yes, storage RLS denies | No hook | Platform logs only | No | `provider_onboarding_rls.sql`, `request_photo_upload.sql` |
| Security table read/write/delete (T06) | Yes, GRANT + RLS + append-only | n/a | n/a | n/a | `$write_protection$` |
| Alert/incident manipulation | Yes, RPC-only, transitions validated | Yes for denials | Yes, history + denial events | R03/R04 as applicable | `$incident_management$` |
| Realtime channel authorization | RLS restricts rows (`security_is_admin`) | n/a | n/a | n/a | hosted websocket: admin received, customer received 0 |

## 4. Findings and residual risks

Full machine list: `docs/secureguard_findings.json` (18 entries: 11 fixed, 7 accepted, 0 open).

### Fixed in this audit

| ID | Severity | Finding | Fix evidence |
| --- | --- | --- | --- |
| SG-F15 | medium | SecureGuard sanitizers were invoker routines, breaking the project-wide `salahly_private` definer invariant and failing `provider_onboarding_rls.sql` once the migration was applied | `202612120002_secureguard_invariants.sql` + invariant assertion in the SecureGuard suite; full regression green (6834 PASS at final run) |
| SG-F16 | low | Previous evidence ran the SecureGuard suite in isolation and never exercised the full suite with SecureGuard applied | Permanent invariant assertion plus executed fresh+rerun regressions (now 6834 PASS) |
| SG-F17 | high | Detection skipped events that arrived late in an aligned window; hosted verification showed a trusted AI event produced no R06 alert | 202612120003_secureguard_window_catchup.sql, a local catch-up assertion, and hosted alerts for the previous window from both manual and scheduled runs |

Earlier fixed findings SG-F01..SG-F06, SG-F13, SG-F14 remain covered by the
regenerated suite and Flutter tests (see `docs/SECUREGUARD_REPORT.md`).

### Accepted risks - independent review

| ID | Residual risk | Justification | Decision |
| --- | --- | --- | --- |
| SG-F07 Auth audit availability | R01 has no trusted failure telemetry if the hosted project hides `auth.audit_log_entries` | Platform-controlled; the function returns 0 rather than fabricating telemetry | **Accepted, deployment-gated**: must be re-checked at deployment; if absent, R01 coverage must be recorded as NOT ASSESSED in operations |
| SG-F08 Storage/Postgres logs | Storage denials and server logs are invisible to the dashboard | No client-safe hook exists; platform logs remain authoritative | Accepted; disclosed, not hidden |
| SG-F09 Raw `profiles.role` writes | A rejected raw column write is not journaled by this path | Column GRANTs deny before a trigger can run | Accepted (low) |
| SG-F10 Heuristic AI detection | Novel prompt injections may pass | Pattern matching is inherently incomplete; schema and output validation remain | Accepted (medium) |
| SG-F11 Metric under-count | Detection rate under-reports grouped alerts | Alert stores the latest contributing event | Accepted (low), definition documented |
| SG-F12 First admin bootstrap | Requires a trusted operator step | No self-grant path is allowed by design | Accepted (medium), operational |

No accepted risk is escalated to open: none of them is an unmitigated local
defect, and each is explicitly disclosed. SG-F07 and SG-F08 are conditional on
hosted verification and cannot be closed from this environment.

## 5. Local verification results

| Check | Result |
| --- | --- |
| `flutter analyze --no-pub` | No issues |
| `flutter test --reporter json` | 1323 executed, 1323 passed, 0 failed |
| `flutter test test/security_guard_test.dart` | 10 passed |
| Deno edge handler tests | 54 passed, 0 failed |
| SecureGuard suite (fresh + ordered rerun) | 93 assertions per run, 186 PASS, 0 failures |
| Full regression, 17 migrations + 14 suites, fresh + rerun | 6834 PASS, 0 failures |
| Report generation | Regenerated from artifacts, no hardcoded results |

Suite metrics measured after all controlled mutations: 30 events, 6 alerts,
detection rate 19.35%, false-positive rate 0.00%, prevention rate 84.62%,
detection latency 13.05s. These are local test-environment values. The detection
rate fell from 33.33% because the audit added below-threshold and out-of-window
failure scenarios that are suspicious but correctly do not alert - an explicit
demonstration of the SG-F11 under-count.

## 6. Hosted verification results

Executed 2026-12-13 on `uqhykebllzrwmjddbnlg` after restoring the paused project.

| Check | Result |
| --- | --- |
| Migrations 001-003 (+ out-of-order fraud migration) | APPLIED; local/remote list parity |
| Function secrets | SET (values never printed) |
| `security-ingest` / `security-detect` / `ai-diagnose` | DEPLOYED via `--use-api` |
| First administrator | BOOTSTRAPPED (synthetic test identity) |
| Definer invariant | 0 offenders |
| RLS / publication | six tables protected; three tables published |
| Non-admin denials | 403 / forbidden / zero rows |
| Trusted vs unverified ingestion | 200 verified:true / 200 verified:false / 401 |
| Detection | BOLA R02 CRITICAL 85 + R03 MEDIUM 45; AI R06 HIGH 55 |
| Incident lifecycle | ACK/INVESTIGATING/RESOLVED + note; 4 history rows |
| Realtime | admin received R06; customer received 0 rows |
| Scheduled detection | `pg_cron` every 5 min; alert created for the previous window |
| `auth.audit_log_entries` after 5 failed logins | 0 rows - R01 unavailable |

The Flutter app was not run on a device against the hosted project; its exact
RPCs and widget suite were verified instead.

## 7. Monitoring coverage gaps

| Telemetry source | Coverage |
| --- | --- |
| Application DB triggers/RPCs | HOSTED VERIFIED |
| Edge function telemetry | HOSTED VERIFIED |
| Supabase Auth audit | HOSTED VERIFIED EMPTY - R01 unavailable |
| PostgreSQL server logs | NOT ASSESSED - platform only |
| Supabase Storage logs | NOT ASSESSED - platform only |
| Edge function platform logs | NOT ASSESSED - handlers avoid body logging |
| Direct RLS-filtered denials | NOT CAPTURED - only instrumented RPC denials journaled |
| Detection scheduling | HOSTED VERIFIED - pg_cron every 5 min |
| Hosted Realtime delivery | HOSTED VERIFIED - admin receives, customer does not |

## 8. Deployment blockers

No infrastructure blocker remains for the backend. Open items are platform and
process only:

1. This project's Auth audit table is empty, so R01 is inoperative until the
   platform exposes auth audit records.
2. Storage/PostgreSQL logs are outside the custom dashboard.
3. The Flutter UI has not been run on a device against the hosted project.
4. Retention policy and synthetic-data cleanup need owner approval.

## 9. Exact remaining work

1. Re-check `auth.audit_log_entries` after any Auth logging or plan change; if
   it stays empty, keep R01 recorded as unassessed.
2. Run the Flutter app on a device, sign in as the security administrator, and
   confirm the live dashboard shows hosted data.
3. Approve the retention policy and decide whether to remove the synthetic
   hosted verification records using the SQL in `SECUREGUARD_DEPLOYMENT.md`.
4. Repeat the deployment procedure on staging with real sign-in traffic, then
   apply the migrations to production.
5. Re-run `supabase db push` once the pooler is healthy to confirm the CLI path
   (SG-F18).

## 10. Final completion verdict

**PARTIALLY VERIFIED - REMAINING GAPS.**

Schema, RLS/grants, append-only evidence, trusted vs unverified ingestion,
R01-R06 rule logic, risk scoring, deduplication, incident lifecycle, pagination,
filtering, injection inertness, Realtime delivery, and scheduled detection are
implemented, reproducible, and verified both locally and against the hosted
project. The gaps are concrete: R01 has no hosted Auth telemetry on this project,
platform infrastructure logs are not ingested, and the Flutter UI has not been
run on a device. Nothing in the hosted run is inferred - every result above came
from an executed CLI call, REST/RPC response, SQL query, or websocket message.
