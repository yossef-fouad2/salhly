# Salahly SecureGuard - Progress

Last updated: 2026-12-13 (hosted deployment executed through the Supabase CLI)

## Status summary

| Milestone | Status |
| --- | --- |
| M0 Repository inspection | Complete |
| M1 Security schema, RLS, grants, indexes | Complete |
| M2 Trusted collection + instrumentation | Complete |
| M3 Detection engine R01-R06 + risk scoring | Complete |
| M4 Alert management + incident history | Complete |
| M5 Realtime + Flutter dashboard | Complete |
| M6 Controlled tests + automated tests | Complete |
| M7 Documentation + machine report | Complete |
| M8 Hosted deployment / live verification | Executed 2026-12-13; R01 telemetry gap documented |
| M9 Final acceptance audit | Complete |
| M10 Hosted CLI deployment + verification | Complete for backend; Flutter-on-device run not performed |
| M11 Trusted login gateway (R01 telemetry) | Complete; hosted R01 verified |

## Completed tasks

### M0 - Inspection

- Inspected Flutter architecture (`ui`, `data`, `routing`, `services`, theme,
  localization), bloc/session wiring, profile, request repository and router.
- Inspected existing migrations, RLS, roles, request ownership, AI diagnosis,
  fraud scan and local SQL test harness.
- Confirmed there is no existing administrator role in `profiles.role`; chose a
  separate server-verified `security_admins` table to avoid changing business
  roles.
- Confirmed Supabase CLI, Docker and a hosted project were not available locally;
  built a disposable PostgreSQL harness instead.

### M1 - Database

- Added `supabase/migrations/202612120001_secureguard.sql`.
- Added event taxonomy and private counters/sanitizer helpers.
- Added `security_events`, `security_alerts`, `detection_rules`,
  `incident_history`, `security_test_results`, `security_admins`.
- Added RLS, revokes/grants, indexes, Realtime publication, seeded rules and
  all read/write/incident/admin RPCs.
- Implemented aggregation through `security_overview()` and
  `security_report()` rather than duplicate statistics tables.

### M2 - Collection and instrumentation

- Added `supabase/functions/security-ingest/` with schema validation, trusted
  secret authentication, JWT-authenticated unverified client telemetry,
  credential/PII rejection, body bounds and safe errors.
- Added Auth audit ingestion from `auth.audit_log_entries` with deduplication.
- Instrumented `get_service_request` for verified BOLA denials without changing
  the `NULL` response.
- Added trusted burst triggers for service requests and provider quotes.
- Added a trusted profile-role change trigger.
- Added AI input pattern detection and fixed-pattern-only telemetry.

### M3 - Detection and scoring

- Added `supabase/functions/security-detect/` with scheduler-secret and verified
  administrator paths.
- Added deterministic R01-R06 evaluation, window alignment, advisory lock,
  unique-window deduplication, transparent scoring and severity bands.
- Added rule tuning RPC with server-side validation and audit event.

### M4 - Alerts and incidents

- Added list/detail RPCs with keyset pagination and filters.
- Added acknowledgement/investigation/resolution/false-positive RPCs with
  transition validation and history.
- Added investigation notes and evidence/related-event timelines.
- Denied non-admin actions are recorded as trusted denial events.

### M5 - Realtime and Flutter

- Added `SecurityRepository` (live + explicitly labeled demo), models, cubits,
  five-tab section and alert investigation screen.
- Added real Supabase RPC loading, filters, pagination, realtime subscriptions,
  reconnect/error notice, demo badge, report export and rule editing.
- Added profile entry (server-verified admin; customer demo preview only).
- Added router routes and live administrator guard.
- Added English/Arabic translations.

### M6 - Testing

- Added `supabase/tests/security_guard_rls.sql` (93 assertions, runs twice in the
  ordered rerun harness) and wired it into `run_local.mjs`.
- Added `test/security_guard_test.dart` (10 tests).
- Added `security-ingest` and `security-detect` Deno tests; extended AI tests.
- Added keyset pagination, severity/type filter and replayed-ingestion
  idempotency assertions to the rollback suite.
- Added a source-hygiene test that fails on double-encoded dashboard text.
- Fixed dead Realtime subscriptions after stream errors; retry now resubscribes
  once and successful events clear the offline state (2 new cubit tests).
- Executed:
  - `flutter analyze`: no issues.
  - `flutter test`: 1323/1323 passed.
  - Deno handler tests: 54/54 passed.
  - Local PG suite: 186 PASS notices in isolation, 0 failures, rerunnable.
  - Full regression (17 migrations, 14 suites, fresh + rerun): 6834 PASS, 0 failures.

### M9 - Final acceptance audit

- Re-ran the complete evidence pipeline and reproduced the checkpoint numbers
  (1323 Flutter, 54 edge, 152 DB assertions, 14 findings), then expanded the
evidence to 186 DB assertions and 18 findings after adding the audit guards and hosted run.
- Discovered that the full suite never ran with the SecureGuard migration
  applied; the M5 definer invariant then failed because three sanitizers were
  invoker routines.
- Added `202612120002_secureguard_invariants.sql` and a permanent definer
  invariant assertion in the SecureGuard suite.
- Added ingestion guards: trusted timestamp/allowlist enforcement, below-threshold
  and out-of-window behaviour, alert-to-event correlation, SQL-injection and XSS
  inertness, and injected RPC parameter rejection.
- Executed the full regression (17 migrations, 14 suites, fresh + rerun):
  6834 PASS, 0 failures.
- Wrote `docs/SECUREGUARD_FINAL_AUDIT.md` with the test matrix, finding
  register, observability gaps and the local verdict.

### M10 - Hosted CLI deployment and verification (2026-12-13)

Executed against project `uqhykebllzrwmjddbnlg` (`salhly`) with the Supabase CLI
3.4.0 from the local session:

- The project was `INACTIVE` (paused); restored through the Management API using
  the CLI's authenticated session. It reached `ACTIVE_HEALTHY` in about four
  minutes.
- `supabase config.toml` was updated from `[inbucket]` to `[local_smtp]`, which
  CLI 3.x requires; without it every project-aware command aborted.
- `supabase db push --include-all` applied `202611270001_fraud_detection`,
  `202612120001_secureguard` and `202612120002_secureguard_invariants`.
- Hosted verification found a real detection defect: events arriving late in an
  aligned window were never evaluated. Added
  `202612120003_secureguard_window_catchup.sql` (current + previous window with
  per-window dedupe). The pooler connection was timing out, so the migration was
  applied through the CLI management-query path and its version row recorded;
  `supabase migration list` shows local/remote parity.
- Set `SECURITY_INGEST_SECRET` and `SECURITY_DETECT_SECRET` (64 hex, generated
  locally, values never printed). Deployed `security-ingest`, `security-detect`
  and `ai-diagnose` with `--use-api` (no Docker required).
- Created a synthetic hosted identity `salahly-test-secadmin@example.test`
  (profile `617417b8-b244-4709-b7a1-d11fcddeaedd`) and bootstrapped it with
  `security_bootstrap_admin`.
- Verified hosted: definer invariant (0 offenders), RLS on all six tables,
  Realtime publication membership, six seeded rules, admin RPCs, non-admin
  denials (403/forbidden/0 rows), trusted vs unverified ingestion, BOLA alerts
  (R02 CRITICAL 85, R03 MEDIUM 45), incident lifecycle with history, R06 alert
  through a real websocket for the admin and no rows for a customer, and
  scheduled detection through `pg_cron` (job `secureguard-detect`, every five
  minutes) that caught a previous-window event.
- Confirmed the platform gap: `auth.audit_log_entries` exists but stayed empty
  after five real failed sign-ins and successful sign-ins, so R01 has no hosted
  telemetry (SG-F07 updated with this evidence).

### M11 - Trusted login gateway for R01

- Supabase Auth writes no audit rows on this project, so R01 had no hosted
  telemetry. Added a minimal uth-login Edge Function that forwards password
  sign-in to GoTrue and records AUTH_LOGIN_SUCCESS / AUTH_LOGIN_FAILURE as
  trusted events (success attributed to the user id; failure carries only a
  16-hex email hash and never the email or password).
- Flutter AuthService.login now signs in through the gateway and calls
  setSession with the returned tokens; if the function is missing or the
  upstream is unavailable it falls back to direct Supabase sign-in so the app
  keeps working (that fallback is SG-F19).
- Deployed uth-login to hosted and verified: successful login returns a
  session and logs an attributed success event; five failed gateway logins
  produced a hosted R01 HIGH 68 alert.
- 9 Deno handler tests added; analyzer clean; Flutter suite 1323/1323.

### M7 - Documentation and report


- Added architecture, detection, database, testing, assessment, deployment and
  progress docs.
- Added `tools/secureguard/collect_evidence.mjs` and
  `tools/secureguard/generate_report.mjs`.
- Generated `docs/SECUREGUARD_REPORT.md` from executed evidence and
  `docs/secureguard_findings.json`.

## Modified/added files

Database/backend:

- `supabase/migrations/202612120001_secureguard.sql`
- `supabase/migrations/202612120002_secureguard_invariants.sql`
- `supabase/tests/security_guard_rls.sql`
- `supabase/tests/run_local.mjs` (additive suite/migration registration)
- `supabase/functions/security-ingest/{index.ts,handler.ts,handler_test.ts}`
- `supabase/functions/security-detect/{index.ts,handler.ts,handler_test.ts}`
- `supabase/functions/ai-diagnose/{index.ts,handler.ts,handler_test.ts}`
- `supabase/config.toml` (function registration)

Flutter:

- `lib/src/data/models/security_guard.dart`
- `lib/src/data/repositories/security_repository.dart`
- `lib/src/data/models/user_model.dart` (admin flag)
- `lib/src/services/auth_service.dart` (admin-status lookup with graceful
  fallback)
- `lib/src/shared/wrappers/state_wrapper.dart`
- `lib/src/ui/security/*` (models-driven cubits, widgets, five screens, alert
  detail)
- `lib/src/ui/profile/profile_page.dart` (admin entry)
- `lib/src/routing/app_routes.dart`, `lib/src/routing/app_router.dart`
- `assets/translations/en.json`, `assets/translations/ar.json`
- `test/security_guard_test.dart`

Docs/tools:

- `docs/SECUREGUARD_ARCHITECTURE.md`
- `docs/SECUREGUARD_DETECTION_RULES.md`
- `docs/SECUREGUARD_DATABASE.md`
- `docs/SECUREGUARD_TESTING.md`
- `docs/SECUREGUARD_SECURITY_ASSESSMENT.md`
- `docs/SECUREGUARD_DEPLOYMENT.md`
- `docs/SECUREGUARD_REPORT.md`
- `docs/secureguard_findings.json`
- `tools/secureguard/collect_evidence.mjs`
- `tools/secureguard/generate_report.mjs`

## Tests executed and results

See `docs/SECUREGUARD_TESTING.md` and `docs/SECUREGUARD_REPORT.md` for the
authoritative, generated evidence. Summary from the last collection:

- Flutter: 1323 executed, 1323 passed, 0 failed.
- SecureGuard Flutter: 10/10 passed.
- Database suite: 186 PASS notices across fresh + rerun, 0 failures.
- Full regression with SecureGuard applied: 6834 PASS, 0 failures.
- Findings: 19 recorded, 12 fixed, 7 accepted, 0 open.
- Edge handlers: 63 passed, 0 failed (includes 9 auth-login tests).
- Analyzer: clean.
- Metrics from the local controlled run: detection rate 19.35%, false-positive
  rate 0.00%, prevention rate 84.62%, latency 13.05s. These are test-environment
  values with documented metric semantics, not production claims.

## Remaining tasks / external configuration

Done on the hosted project on 2026-12-13: restore, migrations 001-003 plus the
previously unapplied fraud migration, both function secrets, three function
deploys, first administrator bootstrap, Realtime delivery test, and a five-minute
`pg_cron` detection schedule.

Still open:

1. R01 works for app sign-ins through the `auth-login` gateway; direct GoTrue calls and the app's offline fallback bypass it (SG-F19). Re-check `auth.audit_log_entries` after any Auth logging or plan change.


2. Run the Flutter app on a device/emulator against the hosted project and sign
   in as the security administrator (the dashboard was verified through the same
   RPCs, not through the running app).
3. Optional: record staging/hosted T01-T06 rows in `security_test_results` if the
   release process requires them (T01 cannot pass without Auth audit).
4. Review the synthetic hosted verification records (BOLA reads, AI probes,
   realtime probes) and delete them with the documented SQL if the demo database
   should start clean.
5. Approve retention/archival policy before any evidence deletion.
6. Re-run `supabase db push` once the pooler connection is healthy to confirm the
   CLI path (SG-F18); the management-query path is already recorded.
7. Rotate both function secrets on the normal rotation schedule; they were
   generated locally and never stored in the repository.

## Known limitations

- Hosted Auth audit is confirmed empty on this project: five real failed
  sign-ins and successful sign-ins produced zero `auth.audit_log_entries` rows,
  so R01 has no hosted telemetry (SG-F07).
- Storage denials and PostgreSQL server logs are not captured by the custom
  dashboard.
- Direct client `profiles.role` column-write rejections cannot be journaled by a
  trigger; trusted role changes and administrator-RPC denials are journaled.
- Non-customer `get_service_request` denial raises and rolls back an attempted
  evidence insert; it relies on platform logs. The BOLA customer path is
  instrumented and tested.
- AI prompt-injection detection is pattern-based and incomplete by definition.
- Detection-rate metrics under-count grouped events.
- No ML detector; no labelled dataset.
- No automated evidence retention/deletion.
- No hosted deployment was performed in this environment.
- Demo mode uses synthetic records and must never be cited as production
  telemetry.
