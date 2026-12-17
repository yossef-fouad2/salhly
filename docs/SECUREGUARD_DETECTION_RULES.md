# Salahly SecureGuard - Detection Rules

## Evaluation model

Rules are rows in `public.detection_rules`. The evaluator writes one alert per
`(rule, subject, fixed time window)` at most. A subject is the event `actor_id`,
or `global` when the event has no actor (for example an unknown-email auth
failure). The window start is aligned to `time_window_seconds`.

Each cycle evaluates the current aligned window and the immediately preceding
window. The previous-window pass catches events that arrived just before a
boundary, which would otherwise never be evaluated. Because `window_start` is part
of the unique alert key, the catch-up cannot duplicate an alert. Operational
limit: the scheduler must run at least once per rule window (300 seconds for
R01/R03/R04/R05, 600 seconds for R02/R06); a longer outage can still skip a
window, and that is documented rather than hidden.

Only `trusted` and `platform` events are evaluated. Client-submitted
`unverified` telemetry is excluded by design.

### Risk scoring

```text
risk = clamp(0, 100, base_risk_score + max(0, events - threshold) * score_per_excess)
```

| Score | Severity band |
| --- | --- |
| 0-24 | LOW |
| 25-49 | MEDIUM |
| 50-74 | HIGH |
| 75-100 | CRITICAL |

These bands are project-defined classifications. Every alert stores
`score_explanation` with the base, excess events and per-event step used.

The evaluator is deterministic. It does not use Isolation Forest, embedding
similarity or any other model because Salahly does not have a representative
labelled security-event dataset. Collection and evaluation are prioritized over
premature ML.

## R01 - Repeated authentication failures

- Event type: `AUTH_LOGIN_FAILURE`
- Default threshold: 5 events
- Window: 300 seconds
- Base score: 60, +8 per excess event
- Source: `auth.audit`, trust `platform`, mapped from GoTrue `login_failed`
- Alert type: `BRUTE_FORCE`

The rule identifies repeated failures, not confirmed account compromise. If the
hosted Supabase project does not expose `auth.audit_log_entries`, the function
returns 0 instead of fabricating telemetry. Client-side failure reports are
accepted only as unverified telemetry and cannot trigger R01. Unknown-email
failures are grouped as `global`; admins must investigate whether the failures
target one identity or many.

## R02 - BOLA / IDOR attempts

- Event type: `UNAUTHORIZED_RESOURCE_ACCESS`
- Default threshold: 3 events
- Window: 600 seconds
- Base score: 65, +10 per excess event
- Source: `database`, trust `trusted`
- Alert type: `BOLA_ATTEMPT`

Instrumentation: `public.get_service_request` first verifies the caller is a
customer. If the request exists but is owned by another customer, it records a
trusted denial and still returns `NULL` exactly as before. No owner identity or
private content is written into the event. Non-customer callers still receive the
existing `42501` denial; that path is not journaled because raising would roll
the evidence insert back. This is documented as a limitation and platform auth
logs remain the fallback.

## R03 - Repeated permission abuse

- Event type: `UNAUTHORIZED_RESOURCE_ACCESS`
- Default threshold: 5 events
- Window: 300 seconds
- Base score: 45, +7 per excess event
- Alert type: `PERMISSION_ABUSE`

R03 intentionally watches the same verified denial stream as R02 with a higher
threshold. R02 answers "did someone try to cross an object boundary?" R03 answers
"did the same subject keep probing after the first signal?" Both alerts can exist
for the same underlying events. `ACCESS_DENIED` remains in the taxonomy for
future trusted integrations such as storage.

## R04 - Privilege escalation attempt

- Event type: `ROLE_CHANGE_ATTEMPT`
- Default threshold: 1
- Window: 300 seconds
- Base score: 90, +2 per excess event
- Alert type: `PRIVILEGE_ESCALATION`

Verified attempts include a non-administrator calling
`security_grant_admin`/`security_revoke_admin` or
`security_update_detection_rule`. Those RPCs record the denial and return
`forbidden` instead of raising, so the evidence is not rolled back. Existing
`profiles.role` writes by clients are rejected by column grants before a trigger
can run; trusted role changes do fire an audit trigger and are stored as
`ROLE_CHANGE_SUCCESS`. A direct client column-grant rejection cannot be journaled
by this database path, which is an accepted limitation.

## R05 - Resource abuse

- Event type: `SUSPICIOUS_REQUEST`
- Default threshold: 1 event (the trusted counter is itself the signal)
- Window: 300 seconds
- Base score: 40, +5 per excess event
- Alert type: `RESOURCE_ABUSE`

Trusted `AFTER INSERT` triggers count service-request creation by a customer in a
10-minute window and provider-quote creation by a provider. A trusted event is
recorded at the 5th request (and every 5th after that) and at the 10th quote (and
every 10th after that). Monitoring failures are logged as warnings and never
block the business insert. Rate limiting is not implemented only in Flutter.
The AI function keeps its existing per-user quota.

## R06 - Suspicious AI input

- Event type: `AI_INPUT_FLAGGED`
- Default threshold: 1
- Window: 600 seconds
- Base score: 55, +5 per excess event
- Alert type: `SUSPICIOUS_AI_INPUT`

The AI Edge function evaluates the submitted description against fixed patterns:

- instruction override (`ignore previous instructions`, etc.)
- system-prompt exfiltration requests
- role override / developer-mode / jailbreak wording
- requests for secrets, environment variables or shell commands
- common Arabic instruction-override and prompt-exfiltration phrases

Only fixed pattern IDs are written to security metadata. The description, image
and model output are never copied into SecureGuard. Detection is heuristic and
does not claim complete prompt-injection coverage. Input validation, output
schema validation and provider error handling are unchanged; a security logging
failure never blocks a valid AI response.

## Alert deduplication and state

- Unique window constraint: `(rule_id, dedupe_key, window_start)`.
- `ON CONFLICT DO NOTHING` plus an advisory lock prevents duplicate alerts during
  concurrent or repeated detection cycles.
- Allowed alert transitions:
  - NEW -> ACKNOWLEDGED | INVESTIGATING | RESOLVED | FALSE_POSITIVE
  - ACKNOWLEDGED -> INVESTIGATING | RESOLVED | FALSE_POSITIVE
  - INVESTIGATING -> RESOLVED | FALSE_POSITIVE
  - RESOLVED and FALSE_POSITIVE are terminal.
- Every accepted status change and every note is appended to
  `incident_history` with the authenticated administrator identity.

## Tuning

Authorized administrators may change `enabled`, `threshold`,
`time_window_seconds`, `severity` and the supported risk configuration
(`base_risk_score` 0-100, `score_per_excess` 0-50, `title`). Unsupported keys,
`include_unverified`, invalid ranges and non-administrators are rejected by the
backend. Changes are recorded as `SECURITY_CONFIG_CHANGE` events.
