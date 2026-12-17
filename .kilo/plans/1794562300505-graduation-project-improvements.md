# Salahly Implementation Plan

Status: Phases 1-2 implemented and locally verified; Phases 3-7 remain pending.
Updated: 2026-11-15. No native changes, commits, or remote deployment.

## Implementation Record

- Completed ordered task 1: immutable appliance/rate contracts, owner inventory,
  versioned provider pricing and explicit offerings, labelled shared demo fixtures,
  customer/provider screens, central routes, localization and regression coverage.
- Added `202611130001_maintenance_foundation.sql` and extended the local runner.
  Phase 1 has no dispatch, GPS, AI integration, maintenance scheduler or payment flow.
- Validation: dependency resolution and localization generation succeeded; full
  static analysis is clean; all **716 Flutter tests pass** (144 new Phase 1 tests).
  PostgreSQL verification passed six fresh migrations/six reruns, 12 rollback
  suites, 5,515 assertion notices and 18 independent-connection race schedules.
- Fixed the existing matching RPC bearer-binding regression. Published-rate
  receipt checks now reject draft saves that invent or alter a publication.
- Hosted Supabase integration and physical-device acceptance/performance remain
  unverified. Only labelled sample data was used. Graph refresh was attempted but
  unavailable because `graphify` is not installed. See `MILESTONES.md`/`SETUP.md`.
- Next implementation task: **3. Foreground location and actionable alerts**.
  Retain the remaining agreed contracts below; confirmed inspections are not
  completed work, live GPS, estimates or preventive scheduling.
- Subsequent user-requested prototype seeding is complete: the standard demo
  customer has 4 appliances, 8 requests, 9 quotes and 3 ordinary-service jobs.
  Only the default demo composition opts in; new accounts and injected/default
  repository behavior remain isolated. Restart resets sample state. Added 22
  tests; that update's complete suite passed 738 tests with bounded concurrency,
  and static analysis was clean. Seeding itself completed no Phase 2-7 feature.
- Completed ordered task 2: transactional request/offer/visit/event RPCs, private
  latest manual presence, finite provisional claims, exact-fee approval, explicit
  find-another/cancellation, and global capacity guards in all two-party M7 writers.
  Added `202611140001_inspection_dispatch.sql`; raw and obsolete unordered writers
  fail closed while authorized nested quote/request/history writes remain intact.
- Customer/provider dispatch screens, typed repositories and the shared demo store
  are integrated through central routes/injection. Stable unresolved intents lock
  competing actions; original receipts survive same-owner role changes. Providers
  see sanitized offers before approval and private visit details only afterward.
  Sample activation/response controls are explicit and demo-only; busy seeded jobs
  remain unchanged. Visible deadline refreshes never renew a location or book work.
- Phase 2 deliberately stops at confirmed/cancelled visits. Input is text-only with
  separately consented manual precise points, not GPS or public discovery origins.
  Policy is versioned but its supported numeric tuple is fixed at 3 offers, 30-second
  waves, 3 maximum waves, 90-second fee leases and 60-second freshness. Trusted
  enable/disable advances revisions; nondefault numeric overrides are rejected.
- Final Phase 2 verification: dependency resolution/localization generation and
  whole-app analysis passed; all **856 Flutter tests passed** (101 additions over
  the preceding 755-test worktree). Coverage includes both locales, 320px/1200px,
  dark/large text, uncertainty/revocation, capacity races and the real shared demo flow.
  Native PostgreSQL 18.6 passed seven fresh migrations/seven ordered reruns,
  14 rollback-suite runs, **6,010 PASS notices** and **44 deterministic concurrent
  schedules** (10 M7, 8 maintenance, 26 dispatch). Older m6/m7/m8/m9 modes also passed.
  Installation preserved actual pre-existing overlaps/crossed-role jobs; populated
  visits/fees/receipts survived replay, late release retained newer claims, and
  hostile drift/partial obsolete M7 replay were rejected. Clusters were removed.
- No hosted Supabase deployment, genuine-data acceptance, device GPS/performance,
  background cleanup or payment verification was performed. The graph refresh was
  attempted but remains unavailable without the `graphify` executable. Native
  folders, secrets, commits and remote deployment remain untouched. See the new
  Phase 2 record in `MILESTONES.md` and migration/gate instructions in `SETUP.md`.
- Demo testing follow-up (2026-11-15): reproduced an unactivated sample search
  returning `no_match` at wave 1. Added the explicitly confirmed **Search with a
  sample response** shortcut, Cairo validation and a prominent current-request
  card. It uses the existing guarded demo commands and never auto-approves a fee,
  changes a deadline, clears busy work or revives a finished request. Interrupted
  activation retains unsent input; a committed submission stays frozen if its
  simulated response fails. Updated the manual guide. All **863 Flutter tests**
  passed, including 7 new recovery/isolation/consent/revocation cases; analysis and
  localization generation are clean. No backend schema or live behavior changed.

## Goal And Confirmed Scope

Build a coherent home-maintenance prototype: appliance history -> assisted problem
description -> grounded estimate -> live inspection dispatch -> separately approved
repair -> relevant preventive schedule. Dispatch is the main technical contribution.

| Decision | User-selected behavior |
| --- | --- |
| Pilot | Washing machines and ACs; existing `appliance_repair` / `air_conditioning` categories |
| Inspection | Provider-specific fee, explicitly approved before booking/travel |
| Payment | Directly to technician after completed inspection; not processed/verified by app |
| Repair | Separate quote and charge; no automatic inspection credit |
| Same visit | Allowed after separate repair approval and availability confirmation |
| Cancellation | No charge before inspection starts, including during travel |
| Delivery | Android, apps visible; background alerts/tracking and push deferred |
| Initial data | Labelled sample catalogs in demo; live output unavailable without applicable genuine data |

Preserve Flutter/BLoC/GoRouter/Supabase, demo/live separation, existing visual tokens,
English/Arabic, RTL, private photos, versioned quote acceptance, and immutable jobs.
Keep ordinary quote-based services working. Do not rewrite historical migrations,
alter secrets/native folders, deploy, or commit as part of planning.

## Workflow And Failure Rules

- Create a customer-owned inspection draft with appliance type, problem evidence,
  city/service area, private address, and separately consented location/AI inputs.
  Freeze its submitted revision; uncertain writes retain stable IDs and intent.
- Search qualified providers; the first valid response only provisionally reserves
  capacity. Show that provider's exact fee, inclusions and exclusions. Only explicit
  customer approval confirms the inspection and allows address disclosure/travel.
- Provider records travel, arrival, inspection start, and findings; customer confirms
  performed inspection before it becomes completed/fee due. Payment reports are
  participant statements, never evidence of gateway settlement.
- Physical inspection finish atomically releases the visit claim or converts it to
  the finite continuation hold. Pending customer confirmation alone retains no
  capacity; later confirmation cannot release or reacquire another commitment.
- Customer may accept the inspector's separate repair quote or compare other
  providers. Create an explicitly linked ordinary repair request from a reviewed
  draft; never overwrite inspection findings or fabricate an M7 quote acceptance.
- Provider may opt into a finite continuation hold after finishing inspection.
  Transfer that same capacity claim atomically only when the customer accepts the
  linked same-provider repair quote. Server guards require completed owned inspection,
  immutable linked request, matching inspector/quote/claim provider, exact quote
  revision and current unexpired claim token/generation. Transfer and ordinary
  acceptance commit together. Expiry requires fresh acquisition, not resurrection;
  immediate repair is not guaranteed. Preserve the separate fee and both histories.
- Declining a fee releases that reservation; offer an explicit "Find another"
  action excluding the declined provider for this search. Expiry/no match offers
  retry or ordinary quotes, not a hidden booking. A confirmed cancellation requires
  a fresh, customer-approved replacement request; never reassign from stale GPS.
- No-show before inspection uses free cancellation/reporting. Once inspection starts,
  use an issue/stop-work path rather than fake completion: hold busy capacity until
  the provider acknowledges stopped work or a trusted operator closes it with an
  audited reason. No automatic incomplete-work fee, penalty, refund, or monetary
  dispute resolution. Further inspection requires explicit customer retry/approval.
- Record inspection states separately: confirmed -> en_route -> arrived -> inspecting
  -> awaiting_customer_confirmation -> completed; early cancelled and stopped/aborted
  paths are terminal. Issue reports retain evidence and do not authorize new work.

## Dispatch Defaults And Invariants

- One technician account is one worker, not a crew. Hard eligibility: current provider
  role/credential policy, active category and appliance specialization, declared area,
  published fee, dispatch consent, fresh online/location signal, and free capacity.
- Send simultaneous offers to ranked groups of 3, initially 30-second provider offer
  windows and 90-second customer-confirmation leases; at most 3 waves per search.
  Initial continuation hold: 180 seconds. Heartbeats: 15 seconds, stale after 60.
  Version these trusted configuration defaults; validate/tune through simulations.
- Reuse M8 factor normalization/missing-data principles and explain assumptions;
  use live distance, explicit availability and category experience. Workload is a
  hard capacity guard; use deterministic ties/idle-history fairness. Ratings remain
  explicitly unavailable until genuine review data exists, not invented stars.
- At most one active search per customer, one provisional candidate per search,
  and one incompatible work commitment per provider across inspection/repair/M7.
  M7 selected/on_the_way/in_progress jobs occupy capacity; awaiting_confirmation
  means physical work finished and does not occupy it by itself.
- Check server time after obtaining locks. Revalidate eligibility/fee/reservation at
  acquisition and approval; offer snapshots are immutable. Expiry/duplicate events
  never determine ownership. Active clients invoke idempotent advancement; sweeper
  timing is not required for correctness. Resume/retry reads canonical server state.
- Authorize caller/ownership, then resolve any already-successful canonical operation
  before applying new-acquisition eligibility, expiry or busy checks. Preserve the
  original actor-specific accept/transition retries. Capacity release matches source
  identity/token, never provider ID alone; late legacy confirmation cannot free a
  newer claim, and overlapping old jobs need not each own the singleton slot.
- Standardize all two-party writers on sorted participant-profile UUID locks before
  consistent case/request, category, capacity and quote/offer/job locks. Do not mix
  legacy customer-first writers with the new order. Expiring another case's lease
  under provider capacity must not lock that old case in reverse order. Cover
  `save_provider_quote`, `withdraw_provider_quote`, `accept_provider_quote`,
  `transition_service_job`, inspection commands and supported trusted writes.
- Existing participants retain history/progress/stop/retry rights even after role
  changes or other legacy busy jobs; new acquisitions require current eligibility.
  Trusted writes must use the ordered command path or be rejected. Job triggers
  validate already-held capacity bindings; never take earlier locks after the job
  tuple is locked. Permit authorized nested quote closure, request assignment and
  history writes from `finish_service_job_write` / `finish_request_marketplace_status`
  inside the parent command; reject unrelated direct writes. Retain existing
  populated jobs without invented cancellations.

## Data And Security Boundaries

| Additive aggregate | Required contract |
| --- | --- |
| Provider rate versions/items | Owner-only draft/publish; immutable fee/repair scope, applicability, revision, EGP minor units, source and effective dates |
| Inspection requests/photos | Customer ownership, appliance link/type, frozen problem/location/consent revision, private owner-scoped media manifest |
| Offers/visits/events | Recipient-scoped offers; unique reservation/claim token; provider/fee/terms snapshots; deadlines; actor/action/idempotency history |
| Provider presence/capacity | Private latest location and server freshness; unique provider slot with case/job binding and expiring provisional/continuation leases |
| Repair request origin | Owner-checked immutable inspection/appliance link; one ordinary repair job per request remains unchanged |
| Estimate sessions | Owner/draft/input revision, AI consent, validated suggestions, confirmed scopes, rate-version calculation snapshots |
| Appliances/rules/tasks | Owner-controlled appliance/history; trusted rule versions with applicability/source; deduplicated tasks and completion provenance |

All client data access goes through repositories/RPCs with RLS and closed grants.
New acquisition checks cannot be bypassed by hiding buttons or trusting client roles.
Recheck auth/owner after async work; hide private results and dispose subscriptions
on logout/recovery/account changes. Expose only sanitized summary/type/area and
approximate distance before fee approval, not household address/photos or credentials.

Use a separate private inspection-input bucket with explicit owner/path/manifest
checks; reuse existing photo validation, bounded decoding and reconciliation patterns,
not M6 request-bound object IDs as if they belonged to a new inspection. Cancellation
does not promise media deletion; clean only safely unreferenced draft uploads.

Live GPS has a new typed model: M8's two-decimal `MatchingQuery` is not suitable.
Publish only with runtime consent while visible/available or travelling. Customer
tracking is restricted to their confirmed en-route visit; stop at arrival/cancellation.
Keep only the latest point, label stale/unavailable data, and purge offline/terminal
points through trusted cleanup. Never reuse public discovery origins or retain routes.
Before real-user operation, configure/test cleanup and approve retention procedures.

## Ordered Implementation Tasks

1. **Contracts, rates and demo foundation (completed).** Add typed immutable models and injected
   repositories, provider-owned versioned pricing/specializations, owner appliances,
   and a shared labelled demo store. Use existing IDs/money/validation conventions.
   Add sample rates/rules and two usable synthetic providers for each pilot type;
   do not fabricate real reviews or approve ordinary demo credential submissions.

2. **Transactional inspection dispatch (completed locally).** Add request/offer/visit/event and private
   capacity RPCs for submit, advance, respond, approve, decline, cancel and reconcile.
   Implement the invariants above and global capacity guards in existing M7 writer
   entry points. Separate provisional response from confirmed customer selection.
   Add provider availability/incoming offers and customer search/fee-confirmation UI.

3. **Foreground location and actionable alerts.** Deliberately add compatible
   `geolocator` and `flutter_map` dependencies. Use a replaceable tile configuration
   with approved OpenStreetMap demo usage/attribution; no routing/ETA guarantee.
   Existing Android foreground permissions are declared; preserve native files.
   Permission, tile or GPS failure shows a clear manual/ordinary-request fallback.
   Persist deduplicated recipient events and extend inbox resource navigation with
   nullable targeting for historical welcome rows. Realtime signals refresh owned
   state, never assign work or leak raw location through broad channels.

4. **Inspection completion and repair handoff.** Add findings, issue/stop-work and
   customer confirmation, immutable fee display, and optional reported settlement.
   Implement the bounded continuation hold and same-provider capacity transfer at
   actual expected-revision M7 acceptance. Customer-reviewed repair publication and
   separate disclosure remain explicit; existing quote/job terms/statuses stay intact.

5. **Guarded AI and grounded estimates.** Harden the existing `ai-diagnose` Edge
   function: independently authenticate customer/ownership/consent, bound request and
   private JPEG/PNG byte/pixel inputs, enforce server quotas/idempotency, and validate
   complete output types plus allowed category/scope IDs. Accept no arbitrary URLs.
   Send only consented problem evidence, never account/address data. Questions and
   suggestions remain editable; edits invalidate stale results/consent. Timeout,
   refusal, malformed output or missing rates leaves manual drafting available.
   A server-side deterministic calculator uses confirmed scopes and immutable rate
   cards: show alternative scenarios separately, source/date, range, missing items,
   exclusions and distinct inspection cost. AI never invents prices or authorizes work.

6. **Preventive schedules and service history.** Import reviewed source/applicability
   and versioned calendar/usage rules; owner RPCs create deduplicated date-based tasks.
   Missing model/baseline dates remain unknown. Mark manual completion self-reported;
   job-linked completion requires owned asset, eligible completed job and explicit
   confirmation of the tasks actually performed. An inspection or unrelated repair
   never resets all appliance schedules. Persist in-app due events; no background push.
   Rules refresh future tasks without rewriting completed history. Call this preventive
   maintenance, not a trained prediction or an unexplained appliance health score.

7. **Integrate and release behind gates.** Put feature cubits/pages in
   `lib/src/ui/dispatch/`, `estimates/`, `appliances/` and provider pricing areas;
   models/repos in `lib/src/data/`, platform/AI boundaries in `lib/src/services/`.
   Keep routes/guards centralized in `app_router.dart`, repository injection in
   `state_wrapper.dart`, and generated localization consistent. Use current cards,
   fields, motion, RTL/dark/responsive patterns; no second state/router framework.
   Enable new searches only after the full schema/contracts pass; do not leave
   partially migrated live functions or break existing jobs while gating the feature.

## Migration, Validation And Demo

- Add ordered migrations after M8: catalog/assets, inspection dispatch/capacity,
  then estimates/preventive rules. Update the local SQL runner to include them.
  Apply in a dedicated test/maintenance window; test fresh, populated and rerun
  schemas. Extend setup replay ordering and integrity checks: rerunning old M7
  alone restores its RPCs/triggers and must not silently remove the new guards.
  Verify the installed writer/trigger contracts after the complete migration sequence.
  Legacy overlapping jobs remain unchanged and block new work until
  physical commitments end. Rollback means disable new searches, keep existing
  contracts/progress working, expire provisional holds; do not drop accepted data.
- Retain every existing auth/privacy/revision/race assertion. Adapt fixtures that
  currently give one provider many simultaneous jobs to the new capacity rule;
  separately test legacy overlaps seeded before migration. Add independent-connection
  races for same/different requests, M7 versus inspection, expiry/approval/cancel,
  continuation transfer, late confirmations versus newer claims, authorized nested
  writes and crossed-role/profile locking. Require zero duplicate
  assignments, mutated terms, leaked data or stranded expired leases.
- Test cross-user rates/photos/GPS/asset access, wrong roles, revoked eligibility,
  trusted direct-write rejection, retries/account switches, notification deduplication,
  malformed/oversized/prompt-injected AI inputs, stale revisions, absent prices,
  arithmetic/unit/overflow errors and calendar/unknown-date/rule supersession cases.
- Run `flutter pub get`, localization generation when translations change,
  `flutter analyze`, `flutter test`, and the extended documented local PostgreSQL
  runner with concurrency. Verify Android permissions/lifecycle and rendering on
  real devices; hosted Auth/Realtime/Storage checks need an authorized test project.
  Planning ran none of these checks; past M7 results are not this feature's results.
- Demo both appliance types: sample scope/range -> competing provider responses ->
  customer accepts exact fee -> one confirmed visit -> labelled real/simulated
  tracking -> completed inspection/direct-payment wording -> separately approved
  same-visit repair -> only relevant next maintenance tasks. Include fee decline,
  offline provider, stale tracking and competing repair/inspection acceptance.
- Compare ranked waves with nearest-only/broadcast on identical labelled simulations;
  report assignment time, no-match rate, workload distribution and invariant failures.
  Real estimate quality needs held-out technician-reviewed scope/cost cases; report
  range coverage AND width. Synthetic success is not market accuracy, professional
  fault diagnosis, reduced failure rates or proven fairness.

## Explicit Exclusions And Prerequisites

Background services/push, iOS/native setup, payments/escrow/credits/automatic penalties,
route ETAs, emergency dispatch, trained predictive ML, warranties, automated dispute
judgments, ratings and fake-review detection are outside these enhancement milestones.
Separate proposal outcomes remain separate; this plan does not claim to satisfy an
unconfirmed academic rubric or delete their existing roadmap entries.

Live data outputs require applicable provider rates and reviewed manufacturer rules;
otherwise show unavailable. Live AI requires operator-supplied verified model/service
configuration and server-only secrets. Hosted testing/deployment, actual user data,
retention policy and any native changes need separate authorization/setup. No guessed
model IDs, secret values, fictional manufacturer citations or unlabelled sample data.

## Source Anchors

- `lib/src/data/models/marketplace.dart:369-519`; `supabase/migrations/202611090001_quotes_and_jobs.sql:53-107,209-243,412-565,832-970`.
- `lib/src/data/models/matching.dart:31-49,156-214`; `supabase/migrations/202610160001_salahly_foundation.sql:275-309`.
- `supabase/functions/ai-diagnose/index.ts:47-112`; `lib/src/data/repositories/service_request_repository.dart:164-172,211-324,374-432`.
- `lib/src/shared/wrappers/state_wrapper.dart:17-38,80-115`; `lib/src/routing/app_router.dart:43-75,167-178`.
- `supabase/tests/quotes_and_jobs_concurrency.mjs:200-210`; `supabase/tests/quotes_and_jobs_rls.sql:1001-1007`; `supabase/tests/run_local.mjs:33-35,292-338`.
- `pubspec.yaml:9-74`; `android/app/src/main/AndroidManifest.xml:1-5` (read only).
