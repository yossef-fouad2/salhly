# Salahly SecureGuard - Testing

## Executed evidence

Last evidence collection used:

- Flutter SDK available in the workspace.
- Deno 2.2.7 (`deno-bin`) for Edge handler tests.
- Embedded PostgreSQL (test-only npm packages `embedded-postgres` and `pg`) for
  a disposable local cluster. No hosted project was modified.

| Command | Result |
| --- | --- |
| `flutter analyze --no-pub` | No issues found |
| `flutter test` / `flutter test --reporter json` | 1323 executed, 1323 passed, 0 failed |
| `flutter test test/security_guard_test.dart` | 10 executed, 10 passed |
| `deno test` on AI, fraud, security-ingest and security-detect handlers | 54 passed, 0 failed |
| `node supabase/tests/run_local.mjs --through security --suite security_guard_rls.sql --verbose` | 17 fresh migrations + 17 ordered reruns, 2 rollback suite runs, 186 PASS notices, 0 failures |
| `node supabase/tests/run_local.mjs --through security` | 17 fresh migrations + 17 ordered reruns, 14 suites, 6834 PASS notices, 0 failures |
| `node tools/secureguard/generate_report.mjs` | Report generated from the evidence files above |

The full evidence is reproducible with:

```powershell
$env:SALAH_DEPS = "<npm prefix containing embedded-postgres and pg>"
$env:DENO_BIN = "<path to deno executable>"
node tools/secureguard/collect_evidence.mjs
```

Artifacts are written to `build/secureguard/` (ignored build output). The tracked
summary is `docs/SECUREGUARD_REPORT.md`.

## Database suite coverage

`supabase/tests/security_guard_rls.sql` runs in one transaction and rolls back.
It proves, among other assertions:

- customers, providers and unauthenticated callers cannot read or write security
  tables;
- administrators can read through RLS but still cannot directly UPDATE/DELETE
  evidence;
- service role can record trusted events, while authenticated roles cannot;
- client telemetry is forced to `unverified`, rate-limited and sanitized;
- platform auth audit rows are ingested, deduplicated and evaluated by R01;
- BOLA/IDOR denials are recorded without leaking the resource, and R02/R03
  alerts are generated at their thresholds;
- privilege-escalation denials are recorded and R04 produces a critical alert;
- trusted request/quote burst counters and R06 AI events produce alerts;
- repeated detection cycles do not duplicate alerts;
- alert status transitions, notes and incident history are auditable;
- non-administrators cannot update alerts, add notes, change rules or read
  reports;
- overview/report/list RPCs return real stored values and controlled test
  evidence, not hardcoded numbers;
- event keyset pagination returns ordered pages with no duplicate rows;
- event and alert listings filter by event type and severity;
- replayed trusted ingestion with the same source event id stores one event;
- trusted ingestion rejects future and ancient timestamps, unknown event types
  and client trust downgrades;
- every `salahly_private` routine is postgres-owned SECURITY DEFINER with a
  locked search_path and no anon execute (the project definer invariant);
- SQL-injection and XSS indicators are stored literally and never execute, and
  injected RPC parameters are treated as bound values;
- four failures below the R01 threshold and failures outside the 300-second
  window produce no alert;
- an R01 alert references the exact trusted platform event that triggered it and
  its score, severity band and explanation agree.

The suite also emits the measured values consumed by the machine report.

## Controlled defensive scenarios

| Scenario | Where executed | Evidence |
| --- | --- | --- |
| T01 repeated authentication failures | Local PG suite with a GoTrue-shaped audit table | 5 platform failures -> R01 alert, risk 60, dedupe verified |
| T02 unauthorized resource access | Local PG suite with two customers and a real request row | 5 non-owner reads -> NULL responses, verified denials, R02 and R03 alerts |
| T03 role escalation | Local PG suite + admin RPC tests | denied grant/rule change -> R04 critical alert, no admin row created |
| T04 excessive request activity | Local PG suite with trusted insert trigger | 5th request -> SUSPICIOUS_REQUEST -> R05 alert |
| T05 suspicious AI input | Deno AI handler tests + local detection | pattern IDs only, no description/image, R06 alert |
| T06 security data authorization | Local PG suite | 6 denial assertions for reads/writes/rules/alerts/history |

All attack fixtures are synthetic rows in a disposable local database. No real
account, remote system or production record was attacked.

## Flutter tests

`test/security_guard_test.dart` covers:

- overview, alert detail, rule and report JSON parsing;
- risk-band boundaries;
- overview failure handling and cubit state;
- alert status action through the repository contract;
- rule tuning through the repository contract;
- dashboard rendering with an explicit `DEMO / TEST DATA` badge;
- alert investigation evidence, score explanation and action rendering;
- localization theme setup and scroll-safe lazy list assertions;
- separator glyphs render correctly (`·`) in alert and rule cards;
- a source-hygiene guard fails if double-encoded text returns to
  `lib/src/ui/security/`;
- a Realtime stream error is surfaced as an offline state, the retry action
  resubscribes exactly once, reloads do not duplicate subscriptions, and the
  first successful event clears the offline banner.

The existing 1313 non-SecureGuard Flutter tests continue to pass. Two profile
composition tests initially failed when the new entry was a `ListTile`/extra
`Card`; the entry was changed to a non-`ListTile` inline surface and is hidden
for demo providers, restoring the original composition expectations without
removing the real administrator entry.

## Edge tests

- `security-ingest`: 10 tests covering trusted secrets, source impersonation,
  credential rejection, schema validation, client telemetry, rate-limit markers,
  body bounds and fail-closed errors.
- `security-detect`: 5 tests covering scheduler secret, admin JWT path,
  non-admin rejection, invalid tokens and dependency failures.
- `ai-diagnose`: existing tests plus 4 security tests for pattern classification,
  no content logging, failure isolation and Arabic patterns.
- `fraud-scan`: existing 9 tests still pass.

## Hosted verification (2026-12-13)

Executed through Supabase CLI 3.4.0 against `uqhykebllzrwmjddbnlg` after
restoring the paused project. Function secret values were generated locally and
never printed; only SHA-256 digests appear in `secrets list`.

| Check | Result |
| --- | --- |
| `supabase db push --include-all` | Applied fraud, `202612120001`, `202612120002` |
| `202612120003` window catch-up | Applied via management query; version recorded |
| `supabase migration list` | Local and remote agree for 202612120001-003 |
| Definer invariant query | 0 offenders |
| RLS flags (six tables) | RLS enabled on all |
| Publication membership | `security_events`, `security_alerts`, `incident_history` |
| `security_bootstrap_admin` | `granted: true` for synthetic test admin |
| `security_admin_status` (admin) | `true` |
| `security_overview` / rules (admin) | 14 activity days, 6 rules |
| `security_overview` (customer) | HTTP 403 |
| `security_update_detection_rule` (customer) | `updated:false`, `forbidden` |
| Direct table read (customer) | 0 rows |
| Ingest, no bearer | 401 |
| Ingest, customer JWT | 200 `verified:false` |
| Ingest, ingest secret | 200 `verified:true` |
| Ingest, anon key as bearer | 401 |
| Detect function, no auth | 401 |
| Detect function, detect secret | 200 `trusted:true` |
| BOLA, five foreign reads | `null` each, 6 trusted denials, R02 CRITICAL 85 + R03 MEDIUM 45 |
| Incident lifecycle | ACK -> INVESTIGATING -> RESOLVED + note; 4 history rows |
| Realtime websocket | Admin received R06 alert; customer received 0 rows |
| `pg_cron` schedule | Job `secureguard-detect` every 5 min; fired alert in 03:20 window |
| Auth audit after 5 failed logins | `auth.audit_log_entries` remains 0 rows |

Hosted detection defect found and fixed during this run: events late in a window
were skipped. `202612120003_secureguard_window_catchup.sql` evaluates the current
and previous window; the R06 alert above was produced by that catch-up, both via
manual and scheduled detection.

## Not executed / unavailable

- R01 hosted telemetry: the platform table exists but is empty, so brute-force
  detection cannot be exercised against hosted Auth. Accepted and documented.
- The Flutter application was not run on a device/emulator against the hosted
  project; its dashboard was exercised through the identical RPCs and a widget
  test suite.
- No storage-denial or PostgreSQL-server-log ingestion was tested because no
  client-safe hook is available.
- The detection-rate metric under-counts grouped events by definition; see
  `docs/SECUREGUARD_SECURITY_ASSESSMENT.md`.

## Regression commands

```powershell
flutter pub get
flutter analyze
flutter test
node tools/secureguard/collect_evidence.mjs
```
