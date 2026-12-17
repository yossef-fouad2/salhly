# Salhly setup

Salhly runs with dummy credentials out of the box. Switch to Supabase only
when you have a real project.

## 1. Dependencies

Offer comparison requires the additive migration
`202611160001_offer_provider_details.sql` after the existing migrations. Its
batched RPC exposes only biography, declared service areas and current verification
status for providers who quoted the current customer's request. It grants no table
access and returns no phone, address, credential or storage paths. Historical
participants who no longer have the customer role cannot use this projection.
The additive `202611210001_offer_reputation.sql` extends this projection with a
consented public photo path and a genuine completed-booking rating average/count.
No private request photos or verification documents are used as profile photos.
The M8 matching weights are unchanged; these ratings are displayed on offers,
not used to manufacture a recommendation score.

### Customer offers and provider photos

Tapping **My requests** opens the request's offers directly. Its shared summary is
collapsed; **Open my request** still opens private details. Cards show the provider,
photo or initials, actual rating/count or an explicit unavailable/no-reviews state,
price, duration, and proposal, without hiding missing proposal text.

Providers choose a photo in **Provider setup > About** and separately agree to
publish it online. The app decodes and prepares a maximum-512px, at-most-1MiB PNG
without source-file metadata. Information visible in the image is not redacted.
The `provider-avatars` bucket is deliberately public: anyone with the public URL
can view it. Never upload private documents, household photos or another person's
information. Removing/replacing a photo clears its reference and attempts to
delete the old object; deletion can be deferred by Storage errors, and previously
downloaded/publicly cached copies cannot be recalled.

Only the current owning customer can rate a genuinely completed booking, from
1 to 5, after an explicit submission. A booking has at most one immutable rating;
retrying the same rating is idempotent. No customer contact data is exposed in
the offer's aggregate, and no synthetic ratings are pre-populated. Apply the
whole new migration after AI assistance, then run `offer_reputation_rls.sql`.

On November 21, 2026, this migration was applied to the linked synthetic test
project `uqhykebllzrwmjddbnlg`. An authenticated hosted smoke check passed 22 checks,
including actual PNG upload/public byte retrieval, photo consent and cross-owner
denials, offer projection, and review permissions. Its temporary neutral test
photo was removed and the previous avatar restored. It created no ratings or
job transitions; real customer work/reviews were not fabricated.

### Rule-based fraud screening

Apply `202611270001_fraud_detection.sql` after offer reputation. The `fraud-scan`
Edge Function calls a service-role-only SQL function. It evaluates three fixed
patterns against server-recorded activity; no data is sent to a model or Python service.

| Rule | What triggers a flag |
| --- | --- |
| `request_burst` | The same customer submits at least 5 distinct service requests within 10 minutes. |
| `repeated_extreme_reviews` | The same customer gives the same provider three 1-star ratings or three 5-star ratings on distinct completed jobs within 24 hours. Opposite ratings are not combined. |
| `rapid_five_star_job` | A 5-star review follows a job quoted at 60 minutes or more but recorded as completed within 5 minutes of acceptance. The timestamps measure app activity, not actual time on site. |

1. Set `FRAUD_SCAN_SECRET` in **Edge Functions > Secrets** to 32 cryptographically random bytes encoded as 64 lowercase hex digits (e.g. `openssl rand -hex 32`). Never put this or the service-role key in Flutter's `.env`. Deploy with `supabase functions deploy fraud-scan` from this repository. Supabase supplies `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` to the function.
2. Invoke `POST https://<project-ref>.supabase.co/functions/v1/fraud-scan` with `Authorization: Bearer <FRAUD_SCAN_SECRET>`. No body is required. The only success payload is `{"flags_created": N}`. A customer/provider JWT is not a scan credential.
3. To run automatically, enable Supabase Cron and `pg_net`, and store the same secret in **Vault** as `fraud_scan_secret`. Run the following once as `postgres`, replacing the project URL. The job stores a Vault reference, not a credential. Monitor the HTTP response status as well as the Cron execution; queuing a request does not mean the scan succeeded.

```sql
select cron.schedule('salahly-fraud-scan', '*/15 * * * *', $job$
  select net.http_post(
    url := 'https://<project-ref>.supabase.co/functions/v1/fraud-scan',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization',
      'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'fraud_scan_secret')),
    body := '{}'::jsonb, timeout_milliseconds := 20000
  );
$job$);
```

Each run checks events in the preceding 24 hours, including earlier context for
patterns that cross the scan boundary. A qualifying event creates at most one
flag per rule, even on retries. After a gap longer than 24 hours, run
`select public.scan_fraud_signals('<window-end UTC>'::timestamptz);` as `postgres`
for each missed 24-hour window. A timeout or `503` is not a zero-result scan:
the database may already have committed, and the same window is safe to retry.
The scan is not enabled by migration alone.

To review pending flags as a trusted database operator:

```sql
select rule_code, event_id, event_at, customer_id, provider_id, evidence
from salahly_private.fraud_flags where dismissed_at is null
order by detected_at desc, rule_code, event_id limit 50;
```

`event_id` identifies the request for `request_burst` and the reviewed job for
the other rules. Evidence contains measurements, not review text, addresses,
photos, or contact details. After investigating a false positive, an operator can
set `dismissed_at` on that rule/event; rescans preserve the dismissal. Set an
appropriate retention policy before using real accounts. Legitimate repeat work
can match, and unlisted patterns go undetected. Thresholds change only through
a SQL migration; the detector does not learn from dismissals. No flag changes a rating,
booking, matching result, or account status.

Local verification: `deno test supabase/functions/fraud-scan/handler_test.ts` and
`node supabase/tests/run_local.mjs --deps "<external PostgreSQL npm prefix>" --through fraud --suite fraud_detection_rls.sql`.

### Automatic repair estimates

Automatic estimates reuse `202611170001_grounded_estimates.sql` after
offer provider details. `preview_grounded_estimate` is an authenticated-customer,
read-only RPC with four inputs: the matched category ID, appliance type, city and
one repair scope. Photos, symptoms and street addresses never go to the pricing
RPC. No new database migration is required. A brief typing pause triggers the
lookup; changing the problem or city discards stale results. The matched work
does not silently reclassify or publish the customer's request.

The displayed estimate averages each distinct provider's published `(minimum +
maximum) / 2` for that work in that city, rounding only the final result to the
nearest piastre. It is neither the average amount paid for past repairs nor a
binding quote. Inspection fees are excluded. The rate envelope, provider count
and terms are shown separately. Supported work is washer drain service, washer
pump replacement, AC cleaning and AC fan repair. Ambiguous or conflicting
evidence, unsupported work and no valid local rates leave the price unavailable,
without blocking posting. Demo numbers are synthetic; live mode never uses them.

### Optional AI request assistance

On November 20, 2026, the additive AI quota migration was applied to the linked
test project `uqhykebllzrwmjddbnlg`, and `ai-diagnose` was deployed (ACTIVE, version 1).
The initial smoke check without Gemini secrets returned `503` / `ai.errors.unavailable`.
On November 28, 2026, `ai-diagnose` version 3 was deployed with both secrets present.
One authenticated test with a generated image reached Gemini and received a provider
server error (`503` / `ai.errors.provider_busy` from the Edge Function). No user
photo was sent and no successful live classification or automatic retry was recorded.
Version 4 was subsequently deployed and verified active without a live model call.
It requests `LOW` thinking for `gemini-3.8-flash` to reduce drafting latency;
other configured models keep their defaults. This does not guarantee a response time.
The hosted test project was later switched to `gemini-3.5-flash-lite` after repeated
provider server errors. This changes only the model used by the next explicit
analysis, not the API key, billing settings, or the need for consent.

The request form's problem section includes **About photo assistance**. After adding
one JPEG/PNG and 10-1,000 characters of symptoms, the customer explicitly consents
to sharing that selected photo and description with Google Gemini. The original
attachment is not changed. On Android and iOS, JPEGs are decoded to at most a
1024px edge and re-encoded from pixels as JPEG on a worker isolate; PNGs and
web photos use the bounded, pixel-only PNG path (1280px edge). Animated images
are not used for analysis. No source-file metadata is sent. Private information
visible in pixels or typed text is not automatically redacted. No address, city,
account fields, appliance record, or additional photo is sent by the client.

Choosing the photo alone never sends it. The informed sharing action requests
both the editable draft and a possible work match with one photo upload. The
updated app requests `ai-diagnose?pricing=1`: the updated function returns a
controlled `repair_scope` or `null`, never a model-generated price. Clients that
do not request pricing still receive the original eight fields. If the deployed
function is still v1, the app can conservatively match the factual text of its
consented medium/high-confidence suggestion; it does not infer a repair from
follow-up questions or override an explicit v2 abstention. Deploy the updated
function and configure its server secrets for structured photo matching. Text-only
estimates do not need Gemini or the Edge Function.

The response is an editable suggestion, not a confirmed diagnosis. **Use this draft**
updates the short summary, description and available suggested service; it never
posts a request, sets a price, or authorizes work. The normal posting consent remains
separate. Editing the problem, changing the selected photo, leaving this step or
changing accounts invalidates pending results. Demo mode does not invoke AI or
invent a diagnosis; manual requests work without the function or API key.

Apply `202611200001_ai_assistance.sql` after the existing migrations. It adds one
private quota row per participating profile and the service-only
`consume_ai_assistance_quota` RPC. Valid attempts are limited atomically to five per
one-minute window and twenty per 24-hour window, including provider failures.
Only counts and window start times persist; application code does not store the
photo, prompt, or result in this table. The limits are not a global spending cap:
set provider billing limits and review wider abuse controls before public use.

The Edge Function requires server-side **`GEMINI_API_KEY`** and **`GEMINI_MODEL`**.
`supabase/functions/ai-diagnose/.env.example` contains placeholders, not usable keys.
The model must support images and structured output; `gemini-3.5-flash-lite` is
the current hosted example. Never add a Gemini key or service-role key to Flutter's `.env`,
which is included in app assets. Supabase injects its own `SUPABASE_*` values into
the hosted function; the service role is used only on the server for profile,
catalog and quota operations.

For the linked test project, review pending migrations before applying them:

```powershell
npx.cmd --yes --offline supabase@2.75.0 db push --linked --dry-run
npx.cmd --yes --offline supabase@2.75.0 db push --linked
npx.cmd --yes --offline supabase@2.75.0 functions deploy ai-diagnose --use-api
```

Set your key and supported model in Supabase Dashboard **Edge Functions > Secrets**,
or use the CLI with a private server-only environment file:

```powershell
npx.cmd --yes --offline supabase@2.75.0 secrets set --env-file "<private Edge env file>"
```

Code deployment may precede key setup: without the two Gemini secrets the function
returns a controlled unavailable response and the manual form remains usable.
Gateway `verify_jwt` is disabled for handler-owned validation, including older CLI
gateways. Every configured request is validated using Supabase `auth.getUser(token)`
and the current database customer role; the anon key alone is not authentication.
Do not remove those handler checks or expose the quota RPC to client roles.

If AI is unavailable, distinguish the app limit (`rate_limited`) from Google's
`provider_quota` and `provider_no_quota` (HTTP 429). Only the latter means Google
explicitly reported a zero allowance; check the selected project's model quota
in AI Studio. `provider_busy` means Gemini returned a server error: retry manually
later, without changing the key. `provider_setup` indicates Google rejected the
provider request or configuration. The Edge returns only fixed reason codes,
never Google's raw message or project details. The manual draft remains usable.

A timeout ends that attempt: there is no suggestion waiting to appear later.
The client uses one 35-second deadline for session checks, photo preparation,
upload and response handling; the Edge has a 25-second limit on the provider
call. The client aborts the upload/response on expiry and ignores late results.
It never resends automatically. A new attempt requires the customer's explicit
resend action; continuing manually keeps the selected photo and typed description.
Cancellation cannot recall content already sent or undo an incurred provider charge.

An Android **“isn't responding”** dialog is different from this timeout: Android
was unable to dispatch input. On a memory-constrained development PC, close unused
apps or test on a physical Android device before repeatedly sending photos. An
emulator display override can be undone with `adb shell wm size reset` followed by
`adb shell wm density reset`; neither command clears app data.

Handler validation and failure tests need no API key:

```powershell
npx.cmd --yes deno test --no-lock supabase/functions/ai-diagnose/handler_test.ts
node supabase/tests/run_local.mjs --deps "<external PostgreSQL npm prefix>" --through ai --concurrency
```

Test the deployed function with authenticated synthetic customers after adding
the secrets. Check invalid/missing sessions, provider rejection, consent, unknown
categories, unclear images, Arabic/English output, quota errors and timeouts.
Inspect model factuality, safety and language quality separately from deterministic
schema tests. The handler only inspects image headers/dimensions; app decoding and
re-encoding provide the normal client path. Prompt instructions are not a proven
safety classifier. Explain the AI provider's processing/retention policy before
using real household photos; infrastructure/provider logs are not covered by the
application's no-persistence behavior.

```bash
flutter pub get
```

Localization keys are generated into `lib/src/core/i18n/`. Regenerate after
editing `assets/translations/*.json`:

```bash
flutter pub run easy_localization:generate -S assets/translations -O lib/src/core/i18n -o locale_keys.g.dart
```

## 2. Demo mode (default)

### Optional request location lookup

The request location button uses `geolocator` and the Android/iOS native
`geocoding` service only after an explicit tap. It also uses real device location
in demo mode, never sample coordinates. Native geocoding may need connectivity;
manual city/address entry is always available. Web/desktop report unsupported.
GPS and geocoding have bounded timeouts. There is no background tracking,
automatic settings launch, coordinate storage, or external API key.

Android already declares `ACCESS_FINE_LOCATION` and `ACCESS_COARSE_LOCATION`;
no background or foreground-service permission is needed for this one-shot call.
This checkout has no iOS project. When adding the iOS runner on macOS, set
`NSLocationWhenInUseUsageDescription` in `Runner/Info.plist` to explain the
user-requested city/address autofill, and set `BYPASS_PERMISSION_LOCATION_ALWAYS=1`
for the `geolocator_apple` pod build configurations. Do not add an always-location
permission or background location mode. Validate native permission dialogs on devices.

After installing these plugins, fully stop and rebuild/relaunch the application;
hot reload or hot restart does not register new native plugins.

`.env` ships with:

```dotenv
APP_MODE=demo
SUPABASE_URL=https://your-project.supabase.co
SUPABASE_ANON_KEY=your-public-anon-key
```

In demo mode these values are ignored, no Supabase call is made, and the app is
clearly labelled as demo. Sample accounts:

| Role | Email | Password |
|------|-------|----------|
| Customer | `customer@salahly.demo` | `Salahly123!` |
| Provider | `provider@salahly.demo` | `Salahly123!` |
| Sample marketplace provider | `marketplace-provider@salahly.demo` | `Salahly123!` |
| Sample washer provider 1 | `washer1@salahly.demo` | `Salahly123!` |
| Sample washer provider 2 | `washer2@salahly.demo` | `Salahly123!` |
| Sample AC provider 1 | `ac1@salahly.demo` | `Salahly123!` |
| Sample AC provider 2 | `ac2@salahly.demo` | `Salahly123!` |

Signup confirmation and password recovery use the code `123456` locally; no
email is sent.

The default demo customer starts with four appliances, eight requests, nine
pending/historical quotes and three jobs. There are open, private, assigned and
cancelled requests; jobs illustrate travel, awaiting customer confirmation and
completed work. These labelled records are synthetic ordinary-marketplace fixtures,
not evidence of real work, live dispatch, paid inspections or settled payments.
They have no fake photo manifests, reviews or credential submissions.

There is also a separate, clearly synthetic **confirmed AC inspection** linked to
`ac2@salahly.demo`. Open **Arrange an inspection** as the demo customer or
**Availability and inspection offers** as AC Two to see the same fee, booking
and event history without typing a request (EGP 275 in the offline sample).
AC Two's original offer remains
readable under **Previous inspection offers** even after offer deadlines pass.
This is not a completed visit or a payment, and does not keep technicians online.

Only the standard `demo-customer` owns this inventory/history. New customer accounts
start empty; ordinary providers remain pending/ineligible. The four sample appliance
technicians share applicable Cairo quotes, jobs, rate cards and declared matching
signals. Their prototype credentials are not real reviews of provider applications.

Use a **hot restart**, not hot reload, after this code update. The populated
`DemoMarketplaceStore.prototype()` is created once by demo app composition and
shared with the feature repositories. It is not recreated on reads, sign-in,
navigation or ordinary rebuilds. Restarting resets all demo changes to the sample
dataset. Direct constructors retain their empty-transaction defaults and injected
stores are left unchanged. Live mode never uses this prototype factory or writes
sample data to Supabase.

The separate marketplace provider is an explicitly synthetic eligibility fixture
for **Plumbing** in **Cairo**. It does not approve a credential or change an M5
submission: ordinary demo providers/new submissions remain ineligible/pending.
To exercise M7, create a plumbing request as the customer, review its non-sensitive
description and city `Cairo`, then choose **Post request**. In Offers, generate
labelled sample offers explicitly, or sign in as the sample marketplace provider
and submit a quote. The customer accepts through Offers, then uses **My bookings**;
the provider uses **My jobs** to progress the service before customer confirmation.
Do not restart between these steps: all demo requests, quotes, and jobs are
in-memory only. The initial sample history is visibly synthetic; new actions still
require their real role-specific interactions. Automatic provider responses,
live alerts and inspection dispatch are not implemented by the seed data.

For M8, open matching from an open plumbing request's quotes screen after
publication. Three explicitly synthetic discovery profiles illustrate ranking:
the sample marketplace account, a new provider without optional evidence, and
an experienced provider. The two extra candidates are discovery-only fixtures,
not sign-in accounts, credential reviews, submitted quotes, or completed jobs.
The sample marketplace profile declares 4 plumbing years, origin `30.04, 31.24`,
and Monday 09:00-17:00 hours; the experienced sample declares 10 years, origin
`30.12, 31.35`, and Monday 10:00-18:00. Try optional matching point `30.04, 31.24`
and Monday 10:00, then compare recommended with all eligible. Values are sample
assumptions, not measurements of real people. Ordinary demo providers can save
private settings but cannot enable discovery without actual eligibility.

## 3. Live mode (real Supabase)

### Prepared hosted test project

On November 18, 2026, project `salhly` (`uqhykebllzrwmjddbnlg`) was linked and
all ten migrations through `202611170001_grounded_estimates.sql` were applied.
The ignored local `.env` selects `APP_MODE=live` with this project's URL and
public anon key. Fully restart the app after changing mode. No admin key belongs
in Flutter assets.

The hosted fixtures are explicitly synthetic: two customers, five TEST-reviewed
providers, one unverified provider, two appliances, four published rate cards,
four service requests, six quotes, one ordinary booking awaiting customer
confirmation, and one confirmed inspection booking. Confirmation is not evidence
that an inspection happened. Provider names, bios, evidence, review notes and
service terms say TEST; the uploaded image says TEST ONLY and is not a real
qualification. No customer reviews, real work or payments are fabricated.

Sign in as `salahly-test-customer@example.test`, or a provider such as
`salahly-test-washer1@example.test` or `salahly-test-ac1@example.test`.
Unique generated passwords for all eight accounts are stored only in the ignored
local `supabase/.temp/hosted-test-accounts.json`. The synthetic accounts were
confirmed through the server Auth API without sending mail. Ordinary signup and
recovery email delivery still require separate SMTP/template checks.

Washer and AC rates apply to `Cairo` and expire 30 days after publication. The
washer drain average is EGP 362.50 (range EGP 250-475); AC cleaning is EGP 412.50
(range EGP 300-525). These are test
prices, not market evidence. Washer One's ordinary booking is physically free
while awaiting confirmation. AC Two holds the confirmed inspection capacity;
other eligible technicians can explicitly go online with a manual point to test
fresh dispatch. Presence expires after 60 seconds; it is never kept alive by the seed.

The repeatable fixture script is `supabase/scripts/seed_hosted_test.mjs`:

```powershell
node supabase/scripts/seed_hosted_test.mjs --help
```

It requires the exact project ref, explicit test-data confirmation and locally
provided `SUPABASE_SERVICE_ROLE_KEY` / `SUPABASE_ANON_KEY` process variables.
Never store the admin key in `.env`. Its `--verify` mode needs only the public
key and local test-account state; it signs in and checks existing fixtures,
owner access, cross-account privacy, private evidence, eligibility and estimates.
`--configure-app` writes only the public URL/key and live mode after checks pass.
It refuses account collisions and retains unrelated hosted data; it does not reset
data, change Auth settings, deploy functions, or bypass the application write guards.

#### Inspection walkthrough

No seeding command is required to view the existing hosted AC example. Sign in
with the matching role; passwords are in the ignored local test-account manifest.

| Role and login | Open from Home | Already prepared |
| --- | --- | --- |
| Client: `salahly-test-customer@example.test` | **Arrange an inspection**; **My requests** for ordinary repairs | Confirmed EGP 225 AC inspection with fee and event history; two pending quotes on the TEST washer drain request. |
| Technician: `salahly-test-ac2@example.test` | **Availability and inspection offers** | The same confirmed inspection and its accepted offer in **Previous inspection offers**. No need to go online. |
| Technician: `salahly-test-washer1@example.test` | **Browse requests** or **My jobs** | Own washer quote and ordinary booking; not the technician on the seeded AC inspection. |

Check the current records without creating an example. Node 20.6+ can load the
project's public app key from the existing local `.env`:

```powershell
node --env-file=.env supabase/scripts/seed_hosted_test.mjs --project-ref uqhykebllzrwmjddbnlg --walkthrough status
```

For an **isolated, provisioned test project only**, an operator can prepare a
washer walkthrough with one command instead of filling either role's form.
Supply `SUPABASE_SERVICE_ROLE_KEY` **only to the operator process**, never to
Flutter. The walkthrough uses it only to check that every Auth account has the
server-controlled fixture tag before dispatch; all actions use the two fixture
owners' normal sessions. It refuses mixed projects, busy accounts and expired
rates rather than forcing eligibility, changing deadlines or clearing other work.

```powershell
node --env-file=.env supabase/scripts/seed_hosted_test.mjs --project-ref uqhykebllzrwmjddbnlg --confirm-test-data --walkthrough history
```

`history` records a TEST offer, fee approval and cancellation **on its own sample**.
This leaves a visit and offer to inspect indefinitely without occupying Washer
One's slot. Rerunning reuses the same record, including its cancellation.
For interactive testing, replace `history` with `incoming` (refresh the open
technician screen for a real 30-second invitation) or `fee` (refresh the customer
screen for a fee awaiting approval for up to 90 seconds). There is no booking
or keepalive in either timed mode. Reuse the printed `--run-id` with the same
mode to see its current state without extending it. Finish or cancel any open
test search in the client before starting another one. The `privacy` customer
and unverified `pending` technician remain negative controls.

PowerShell execution policy can block `npx.ps1`; use `npx.cmd`. This machine's
working cached CLI is `npx.cmd --yes --offline supabase@2.75.0` (newer binary
downloads initially failed). Its supported migration commands are:

```powershell
npx.cmd --yes --offline supabase@2.75.0 migration list --linked
npx.cmd --yes --offline supabase@2.75.0 db push --linked --dry-run
```

Hosted verification passed through real Auth, PostgREST, Storage bytes and RPCs.
The local PostgreSQL suites below remain separate simulations. Device UI, SMTP,
full hosted concurrency, request-photo edge cases, payments and AI were not
validated by this setup. No Edge Function was deployed.

### Fresh project installation

1. Create a project at [supabase.com](https://supabase.com/).
2. Open **SQL Editor**, paste the entire contents of
   [`supabase/migrations/202610160001_salahly_foundation.sql`](supabase/migrations/202610160001_salahly_foundation.sql),
   and run it. It is safe to rerun and creates `profiles`,
   `service_categories`, and `notifications` with RLS and a signup trigger.
3. Then run the entire
   [`supabase/migrations/202610180001_provider_onboarding.sql`](supabase/migrations/202610180001_provider_onboarding.sql)
   as `postgres`. It adds provider setup tables, transactional RPCs, trusted
   review, and the private `provider-verification` Storage bucket.
4. Run the entire
   [`supabase/migrations/202610310001_service_requests.sql`](supabase/migrations/202610310001_service_requests.sql)
   as `postgres`. It adds owned service requests, immutable category snapshots,
   private photo metadata, transactional submit/cancel/read RPCs, and the private
   `request-photos` bucket.
5. Run the entire
   [`supabase/migrations/202611090001_quotes_and_jobs.sql`](supabase/migrations/202611090001_quotes_and_jobs.sql)
   as `postgres`. It adds separate consented marketplace listings, versioned
   quotes, unique assigned jobs, immutable history, and transactional RPCs.
   M6 request/photo table reads and Storage policies remain owner-only.
6. Run the entire
   [`supabase/migrations/202611110001_smart_matching.sql`](supabase/migrations/202611110001_smart_matching.sql)
   as `postgres`. It adds opt-in discovery settings and versioned matching rules,
   with owner-scoped and request-owner-scoped RPCs. Provider/request/photo and
   marketplace table policies remain private; matching does not publish old data.
7. Run the entire
   [`supabase/migrations/202611130001_maintenance_foundation.sql`](supabase/migrations/202611130001_maintenance_foundation.sql)
   as `postgres`. It adds RPC-only owner appliances, provider rate cards, immutable
   published versions and operation receipts. It seeds taxonomy, not real rates,
   customer appliances, approved accounts, or manufacturer advice.
8. Run the entire
   [`supabase/migrations/202611140001_inspection_dispatch.sql`](supabase/migrations/202611140001_inspection_dispatch.sql)
   as `postgres`. It adds transactional inspection dispatch and shared capacity
   guards to the ordinary job writers. It does not seed real presence, fees or visits.
9. Run the entire
   [`supabase/migrations/202611150001_customer_appliance_requests.sql`](supabase/migrations/202611150001_customer_appliance_requests.sql)
   as `postgres`. It adds a nullable, owner-checked private appliance reference to
   service requests and an appliance-history index. Existing requests remain
   unlinked; public listings and provider/job projections do not disclose appliance
   metadata. Both the existing submit RPC and the explicit appliance overload stay
   supported. Apply this migration before using appliance-linked service requests.
10. Run the entire
    [`supabase/migrations/202611160001_offer_provider_details.sql`](supabase/migrations/202611160001_offer_provider_details.sql)
    as `postgres`. It adds the request-owner-scoped professional projection described
    above. Its authorization checks are included in `quotes_and_jobs_rls.sql`.
11. Run the entire
    [`supabase/migrations/202611170001_grounded_estimates.sql`](supabase/migrations/202611170001_grounded_estimates.sql)
    as `postgres`. It adds only the secured preview RPC, with no seed prices.
    Follow it with `202611200001_ai_assistance.sql`, `202611210001_offer_reputation.sql`
    then `202611270001_fraud_detection.sql` and `202611280001_request_photo_upload.sql`
    in that order. For a replay, use a maintenance/test window
    and reapply the whole sequence. Partial older replay
   fails closed rather than silently restoring unguarded ordinary job acquisition.
   Existing jobs, including legacy physical overlaps, remain unchanged.
12. Verify database authorization by running
    [`supabase/tests/foundation_rls.sql`](supabase/tests/foundation_rls.sql).
   Also run
   [`supabase/tests/provider_onboarding_rls.sql`](supabase/tests/provider_onboarding_rls.sql).
   Then run
   [`supabase/tests/service_requests_rls.sql`](supabase/tests/service_requests_rls.sql).
   Then run
   [`supabase/tests/quotes_and_jobs_rls.sql`](supabase/tests/quotes_and_jobs_rls.sql).
   Then run
   [`supabase/tests/smart_matching_rls.sql`](supabase/tests/smart_matching_rls.sql).
   Then run
    [`supabase/tests/maintenance_foundation_rls.sql`](supabase/tests/maintenance_foundation_rls.sql).
   Then run
     [`supabase/tests/inspection_dispatch_rls.sql`](supabase/tests/inspection_dispatch_rls.sql).
   Then run
      [`supabase/tests/customer_appliance_requests_rls.sql`](supabase/tests/customer_appliance_requests_rls.sql).
   Then run
       [`supabase/tests/grounded_estimates_rls.sql`](supabase/tests/grounded_estimates_rls.sql).
   Finish with `ai_assistance_rls.sql`, `offer_reputation_rls.sql`, `fraud_detection_rls.sql`, and `request_photo_upload.sql`.
   All suites roll back their fixtures. Storage SQL fixtures do not upload real
   files or prove the hosted Storage API's behavior.
13. In **Project Settings > API**, copy the project URL and the public
    publishable/anon key.
14. Put them in `.env` and switch the mode:

   ```dotenv
   APP_MODE=live
   SUPABASE_URL=https://YOUR-PROJECT.supabase.co
   SUPABASE_ANON_KEY=YOUR-PUBLIC-KEY
   ```

15. In **Authentication > Email Templates**, make the confirmation and recovery
   templates include the numeric `{{ .Token }}` so the in-app email-code screens
   work. The app verifies email codes, not deep links.

Never put the service-role key or any AI key in `.env`; the app rejects them.

### Provider setup and trusted review

Use sample documents in the prototype. Before collecting real credentials,
the operator must publish a privacy/retention policy, assign authorized
reviewers, establish an appeal/contact process, and approve a deletion and
abandoned-upload cleanup procedure. The app does not invent these policies.

Provider setup saves self-reported details, up to 20 active service categories,
up to 10 area labels, and one start/end range per weekday. Hours are local
wall-clock availability for each area, not time-zone-converted appointment
slots. A complete submission requires a 20-1,000 character introduction and
at least one service, area, and available day.

**Skip certificate** saves complete professional details without uploading evidence
or requesting verification. It preserves the canonical review status and never
grants verified-only marketplace, discovery, rate-publication or dispatch eligibility.

The gallery picker accepts one JPEG/PNG image up to 5 MiB and asks for explicit
consent before upload/submission. It uses the existing system image picker,
without adding camera or broad photo-library permission requests. Files use
random names under the owning user ID in `provider-verification`. The bucket
must remain private, with `file_size_limit = 5242880` and allowed MIME types
`image/jpeg` and `image/png`. The client checks length and file signatures;
the submission RPC checks ownership and Storage metadata. Do not assume MIME
metadata alone is a complete content/malware inspection.

Only an authorized operator using SQL Editor as `postgres`, or a trusted
server using `service_role`, can review. There is no client admin role or
approval button. For the prototype, the operator can inspect pending records:

```sql
select id, user_id, submitted_at, submitted_profile, document_path
from public.provider_verifications
where status = 'pending'
order by submitted_at;
```

Inspect the corresponding private object in the trusted Storage dashboard or
through a server-side authenticated download. Do not publish a document URL,
paste credentials into the app, or log document contents. After actually
reviewing a record, use its ID and an internal reviewer handle:

```sql
select public.review_provider_verification(
  p_verification_id => 'REPLACE_WITH_VERIFICATION_UUID'::uuid,
  p_decision => 'rejected',
  p_review_note => 'Please submit a clearer image of your trade certificate.',
  p_reviewer => 'operator-reviewer-handle'
);
```

The only decisions are `verified` and `rejected`, and only a pending record can
be reviewed. A rejection needs a nonblank note of at most 500 characters; an
approval may pass `null` for the note. The function retains reviewer/time audit
fields. Providers use **Check review status** to refresh; no automatic polling
or realtime review notification is implemented in M5. Pending details are
locked. Rejection permits a new file/submission, keeping the prior evidence.
Verified providers can edit self-reported service details without changing the
reviewed credential snapshot. Verification alone does not grant access to every
request: M7 also checks the current active skill and matching service-area label.

Unsubmitted uploads are cleaned up best-effort after a confirmed failure. An
ambiguous submission is reconciled before cleanup; if session/status checks
fail, cleanup is deferred rather than risking submitted evidence or using a
replacement account. Referenced evidence cannot be overwritten or deleted,
including rejected evidence. Consequently deleting an account with submission
records requires an explicit trusted retention/deletion procedure. Do not
delete rows from `storage.objects` directly: that does not remove the underlying
blob. A scheduled server-side orphan sweep is not included in this milestone.

### Customer service requests

M6 adds customer-only **New request**, **My requests**, and request details.
The existing Home/Notifications/Profile tab structure is unchanged. M7 providers
browse only separately published listings, never the customer-only request API.

The form keeps its draft in memory and performs no backend writes on typing,
step changes, gallery selection, or preview. It requires an active service,
a 5-120 character summary, a 10-1,000 character public description, a 2-100 character
city/district, and 5-500 character private address. Location can be entered manually
or filled using the optional one-shot lookup described above. A preferred
date/time is optional, must be in the next 180 days, is stored as a UTC instant,
and is displayed in the device's local time. It is not a confirmed appointment.

Use synthetic addresses and sample photos until a privacy/retention and account
deletion process is approved. Explicit consent is required before submission.
The gallery accepts at most three JPEG/PNG images, each at most 5 MiB; the
signature/size checks do not constitute malware/content inspection or EXIF
removal. The picker does not request full metadata, but bytes may still contain
embedded metadata. No photo is sent to the existing AI experiment automatically.

The `request-photos` bucket must remain private, with a 5 MiB object limit and
JPEG/PNG MIME types. Objects use `customerUUID/requestUUID/photoUUID.jpg|png`,
not user-supplied filenames. Only the owning authenticated customer can read the
M6 request/photo APIs. Submitted details and photo references are immutable;
M6 cancellation is idempotent `open` to `cancelled`, while M7 acceptance changes
`open` to `assigned` transactionally. Cancellation
retains history/photos and does not claim to delete personal data.

**Photo upload fails but the draft remains:** apply the forward migration
[`202611280001_request_photo_upload.sql`](supabase/migrations/202611280001_request_photo_upload.sql)
to the affected database. Storage checks upload permission using the MIME type
before the final byte count exists. Only that preliminary check may omit size;
posting still requires finalized JPEG/PNG metadata and the matching measured size.
Retry **Post request** on the same open draft after applying the migration. To post
without the attachment instead, remove it under **Problem** and review/confirm
again. Do not restart the app to recover an in-memory draft, make the bucket
public, or turn off row-level security.

Submission uses stable request and photo IDs, sequential uploads, and one
transactional private-save RPC, followed by separate consented listing publication.
The single **Post request** action reviews both disclosures; it does not make the
two writes atomic. A saved request remains frozen if listing publication fails,
and retry reuses its original description/city without another private save.
During the app session, Offers can recover this staged publication after leaving
the form. Older private requests still use separate public fields in Offers.
After a lost response, the client reconciles the exact
request and attachment manifest before claiming success. An absent read alone
does not prove an in-flight publication will not commit: uncertain outcomes keep
the original draft frozen for retry. Users leaving that state are directed to
history before starting another request. Photo-free requests are idempotent too.

Cleanup is best-effort and only for the current attempt's unreferenced objects
after a definitive failure. Conflicting/existing uploads, committed references,
failed reconciliation, and replacement sessions never trigger destructive
cleanup. SQL guards and foreign keys separately protect referenced objects,
including cancelled requests. Abandoned private uploads may require a trusted
operator sweep; no scheduled cleanup or account-erasure workflow is implemented.
Use the Storage API for blob cleanup, not direct deletion of `storage.objects`.

Owned history uses bounded keyset pagination and stored category names, so old
requests remain readable when a category is deactivated. Photos are fetched only
when explicitly opened, streamed under the byte limit, decoded at up to 1200x1200
(draft thumbnails at 320x320), and evicted on close or authorization loss. These
are memory/race safeguards, not measured device frame-rate guarantees.

### Quotes and jobs

M7 does not silently publish old requests. New requests publish the reviewed
description/city after explicit consent in the request form. Older private requests
require a separate 10-1,000 character public summary and 2-100 character city label
with explicit consent in Offers. Do not include names, contact details, addresses,
or other sensitive text in those fields. Listings cannot be edited after
publication; cancelling an open request removes it from the eligible feed.

Feed visibility and new/updated quotes require a current provider role, a verified
credential, the request's currently active category in the provider's skills,
and an exact case-insensitive match between trimmed service-area and public-city
labels. These are self-reported labels, not geocoded distance or an availability
guarantee. Matching/ranking, time-zone scheduling, and bookable slots are not M7.
Providers with existing quotes may still read their own quote and its public
listing after it closes or they become ineligible; they cannot edit closed terms.

Each provider has at most one quote per request. Quotes contain integer EGP minor
units (1-100,000,000 piastres), an estimated duration (1-43,200 minutes), and up to
1,000 characters of notes. The provider's name is snapshotted with the quote;
email, phone, verification documents, and competing providers' offers are not
exposed through provider quote reads. Pending/withdrawn quotes may be revised
while eligible and the request is open. Revisions prevent accepting unseen price
changes; withdrawing a quote does not revive or modify accepted terms.

Acceptance explicitly discloses the original title, description, city, address,
and preferred time to the selected provider. It does **not** share request photos
or credential evidence. The original preferred time is still a preference, not
a confirmed appointment. In one database transaction, acceptance locks/rechecks
the request, provider eligibility, and expected quote revision, accepts that
quote, closes pending competing quotes, creates one job, marks the request
assigned, and records the first history event. A unique accepted-quote index and
unique request/job association independently prevent double selection.

Job access uses immutable participant IDs, even after a provider changes skills
or loses feed eligibility. Accepted price, currency, duration, notes, and quote
revision are frozen. The lifecycle is:

| Current state | Allowed actor and next state |
| --- | --- |
| Selected | Provider: on the way or in progress; either participant: cancelled |
| On the way | Provider: in progress; either participant: cancelled |
| In progress | Provider: awaiting customer confirmation |
| Awaiting confirmation | Customer: completed |
| Completed / cancelled | Terminal; no reopening |

Cancelling a job does not reopen its assigned request or delete evidence. No
payments, automatic extras, reviews, disputes, or live notifications are added.
History records actual transitions; duplicate retries do not invent extra events.

The app retains exact interrupted mutation parameters in session memory. If a
response is lost and a canonical read cannot resolve it, alternative actions and
editing stay frozen. **Retry original action** replays the original consented
intent, including after closing/reopening its page, and then reloads authoritative
data. An empty read is not treated as proof that a server transaction will never
commit. No requests run using a replacement account's credentials. Restarting
clears this local retry memory, so review canonical request/quote/job status
before making another choice after a restart.

Publication and acceptance consent timestamps, quotes, and job history are
retained. Use only synthetic text/locations until privacy, retention, account
deletion, and reviewer operations are established; M7 does not invent those policies.

### Smart matching and discovery

M8 is discovery, not an invitation, automatic quote, or provider selection.
Customers open matching for their own **open, published** request and can view
recommendations or every eligible participating provider. New discovery requires
current provider role, latest trusted verification, the active request-category
skill, matching published-city/service-area label, and separate discovery opt-in
with consent. Hours and ranking scores never bypass those hard filters.
Label matching trims surrounding whitespace and ignores case, but does not
translate arbitrary city names, geocode districts, or establish geographic coverage.
Demo providers explicitly declare both `Cairo` and `القاهرة` as service labels.
The optional request autofill normalizes Cairo placemark aliases to `Cairo`;
it does not turn live marketplace label matching into geographic coverage.

Providers open matching settings from Profile. Settings are separate from M5
credential submission: opting in publishes a consented name snapshot and allowed
matching evidence, not private bios, phone/email, credential paths, review notes,
or job/customer details. Ordinary pending providers may retain private drafts,
but cannot enable discovery. Disabling discovery removes future matching access
without withdrawing an M7 quote or revoking an assigned job. Pure opt-out is
allowed after skill or verification loss; new experience entries still require
current active selected skills. Changed publication settings need fresh consent.
Name/consent snapshots and revisions make exact interrupted-save retries
idempotent; a retry does not silently republish a later profile name.

Provider origin and customer matching point are optional manually entered
latitude/longitude pairs, at most two decimal places, with explicit consent.
Provider points must be broad **public service origins**, not homes or sensitive
locations. An origin can be inferred through repeated distance queries even
though its raw coordinates are not returned on candidate cards. Customer points
start blank, are not copied from M6 addresses/preferences, are sent only to the
matching RPC, and are not saved in application tables or published to providers.
Infrastructure request logging/retention is a separate operator responsibility;
the app does not promise those logs do not exist.

Distance uses a bounded Haversine calculation on a 6,371.0088km-radius sphere and
is displayed to 0.1km between the coarse declared points. It is not GPS tracking,
road distance, travel time, actual availability, or verified coverage. No maps,
geocoding, PostGIS dependency, or native location permission is added. M8's
prototype population does not justify a spatial index yet; profile query plans
and add PostGIS deliberately if measured production scale requires it.

An optional weekday/time is explicitly **service-area wall time**, not an instant
converted from device time or private M6 `preferred_at`. Declared hours compare
ISO weekday 1-7 and minute 0-1439 using `[start, end)`. A supplied preference
outside declared hours scores zero; no preference or no schedule is unknown.
This is not a booked appointment, capacity check, DST conversion, or promise that
the provider is available now. Self-reported years are optional per current skill,
0-60, and are not certified by credential verification.

Default ranking assumptions:

| Factor | Initial Weight | Normalization |
| --- | --- | --- |
| Distance | 35 | `max(0, 1 - straight_line_km / 50)`, capped at 100 |
| Rating | 25 | Unavailable in M8: no fabricated reviews/stars |
| Declared hours | 20 | 100 inside declared hours, 0 outside, unknown without evidence |
| Self-reported relevant years | 20 | `min(years / 10, 1)`, capped at 100 |

Each factor is represented as 0-10,000 basis points. Unknown factors contribute
a fixed neutral **50/100** and remain marked unavailable. The total divides by
the **entire configured weight sum**, not just each provider's known factors.
This avoids inflated perfect scores from one piece of evidence and automatic
zero-rating penalties for new providers. Unknown data can outrank a known poor
fit under this policy; neutral is an assumption, not measured merit. Evidence
coverage is the known-factor weight share, not statistical confidence or a
probability of successful work. Scores/weights are not proven optimal. No
completion/response-rate quality signal is inferred from insufficient policy/data.

Recommended order uses total score, then a deterministic request-specific tie
key; all-eligible ignores score order/cutoffs and uses that tie key. Registration
time, provider name, and platform job volume do not win ties. Both modes are
bounded/keyset paginated and retain the complete hard-filtered population,
including eligible providers with missing optional signals. Cursors bind the
request, mode, canonical matching inputs, and rules revision. Changed inputs or
rules require restart; mutable provider data still requires refresh between pages.
The app labels retained previous/stale results and does not claim a frozen roster.

Only `postgres` can configure rules using the private trusted function. This
does not create a client admin privilege. Inspect the current revision first in
a maintenance/test environment; use the expected revision rather than blindly
overwriting another operator's change:

```sql
select * from public.matching_rules;
select salahly_private.configure_matching_rules(
  p_expected_revision => 1,
  p_distance_weight => 35,
  p_rating_weight => 25,
  p_availability_weight => 20,
  p_experience_weight => 20,
  p_distance_scale_km => 50,
  p_experience_cap_years => 10
);
```

Weights may be 0-1,000, with a positive total; the distance scale is 1-500km and
experience cap 1-60 years. Neutral remains 50/100. Publication settings and rules
survive migration reruns; RPC-only table/column ACLs and strict schema/policy
integrity checks reject unsafe drift. Review real-world fairness, consent,
location/log retention, accuracy, abuse controls, and query plans before release.

### Maintenance foundation (enhancement Phase 1)

Customers use **Manage my appliances** on Home for their own washing machines and ACs.
Optional model, installation and last-service information remain empty until
entered. Dates are date-only values, bounded against the current UTC calendar
date; archiving hides the item from the active list but retains its record.
There is no invented service history, health score or maintenance schedule.

Providers use **Manage my rate cards** on Home. An appliance-type/service-area card is
an explicit offering, separate from broad category membership. Drafts require
a current relevant skill and area; publishing also rechecks the current provider
role, active category and latest trusted verification. Rates are self-declared,
not certified by credential review or by M8 discovery consent. Editing a draft
does not rewrite or withdraw its prior published version. Explicit publication
creates a new immutable 30-day snapshot, and withdrawal retains version history.

Inspection fees and repair ranges use integer EGP minor units. Blank repair ranges
mean unavailable, not free. The inspection fee is separate from repair; no rate
publication, saved appliance or demo action charges a customer or books a visit.
Live dispatch, estimates, prevention schedules and payment handling are not part
of this first implementation phase.

The new eight RPCs are `get_maintenance_catalog`, `get_customer_appliances`,
`save_customer_appliance`, `archive_customer_appliance`,
`get_provider_rate_profile`, `save_provider_rate_card`,
`publish_provider_rate_card` and `withdraw_provider_rate_card`. Raw tables have
closed grants and restrictive policies. Writes use owner-bound operation IDs,
expected revisions and retained original receipts. A lost or invalid response
locks editing until an explicit retry resolves that original operation; a list
reload alone is not evidence of success. Client retry intent is session-local,
so inspect current owned records before a new action after an app restart.

Demo sign-in includes four usable, labelled appliance-provider fixtures:
`washer1@salahly.demo`, `washer2@salahly.demo`, `ac1@salahly.demo`, and
`ac2@salahly.demo`, all with `Salahly123!`. They share the marketplace store and
carry synthetic editable rates, not market data. Their eligibility is explicitly
seeded test data; submitting ordinary demo credentials still leaves them pending.
No sample rate or sample rule is written into the live database.

### Transactional inspection dispatch (enhancement Phase 2)

The shared `/inspections` route exposes customer search/fee approval and provider
availability/incoming offers. It also retains immutable-participant history after
a profile-role change. New work still requires current role and eligibility.
This phase supports confirmed or cancelled visits only. It does not implement
travel tracking, inspection start/completion, findings, repair continuation,
payment processing, AI estimates, preventive scheduling or inspection-photo upload.

Customers select an owned active washer/AC, write a short public description and
separate private problem/address details, and explicitly consent to a current
manually entered point and scoped disclosure. Submitted input is frozen. Providers
report a consented manual point while visible and available; these reports expire
after 60 seconds and never renew automatically. Neither side uses device GPS or
the old public two-decimal discovery origin. Distances are approximate straight-line
distances, not routes, arrival guarantees or ratings.

The supported Phase 2 policy is fixed and versioned: three offers per 30-second
wave, at most three waves, a 90-second provisional fee-approval lease and a
60-second presence freshness limit. Numeric overrides are rejected in this phase;
only enable/disable revisions are supported by the trusted setter. A visible
customer screen advances pending waves at their server deadlines; manual refresh
reconciles state after reopening. No background location publishing occurs.

The first eligible provider response claims capacity provisionally. Only explicit
approval of that exact immutable fee/terms snapshot creates a confirmed visit.
Fee refusal, expiry, withdrawal or changed eligibility releases the exact lease;
another search requires explicit action after refusal/lease invalidation.
No-match starts no replacement booking. Cancellation before inspection starts is
free and never silently reassigns the customer. No inspection fee is marked due
or paid in this phase; repair still needs a separate approval in a later phase.

The eight actor-scoped RPCs are `get_inspection_dispatch_state`,
`set_inspection_availability`, `submit_inspection_request`,
`advance_inspection_dispatch`, `respond_inspection_offer`,
`approve_inspection_fee`, `decline_inspection_fee` and `cancel_inspection_request`.
Raw tables and internal command helpers are not client APIs. Do not directly
insert/update ordinary jobs, offers or capacity claims, even from trusted scripts:
their command guards require ordered participant locks and validated bindings.
Provider capacity is shared with ordinary `selected`, `on_the_way` and
`in_progress` jobs; `awaiting_confirmation` is physically free. Legacy overlaps
may progress, but block new acquisition until all physical work is released.
Late confirmations cannot free another source's newer claim.

Candidates receive only the sanitized summary, appliance type, city, approximate
distance and fee snapshot. Raw request coordinates are owner-only. The selected
provider sees private description/address only after fee approval, and loses that
projection after cancellation. Provider presence is latest-only; receipts retain
payload hashes and canonical effects, not historical provider points. The client
retains the original unresolved intent and pauses new actions until retry resolves
it. Retry intent is session-local; after a restart, refresh owned canonical state
before taking any new action. No live failure falls back to a fabricated demo result.

The installed runtime gate defaults to enabled after migration validation. As
`postgres`, inspect or pause new dispatch acquisition without editing raw rows:

```sql
select salahly_private.validate_inspection_integrity();
select salahly_private.assert_inspection_runtime(false);
select salahly_private.configure_inspection_dispatch(
  (select config_revision from public.inspection_dispatch_settings), false
);
```

Use the same setter with the current revision and `true` to re-enable after review.
Disabling blocks new online publication, search, reservation and fee approval,
but preserves read/reconcile, decline/cancel, original successful retries and
capacity-guarded ordinary jobs. Existing requests retain their frozen policy revision.
Do not deploy or enable genuine traffic without the dedicated hosted checks below.

In the local demo, use Cairo for the service city, review the filled form and both
consent statements, then choose **Search with a sample response**. Its explicit
confirmation activates eligible samples, submits that draft and attempts one
provisional response immediately; it never approves a fee or books a visit. The
current request is surfaced above the explanatory text. If a submission commits
but simulation fails, its details remain frozen and recovery never resubmits it.
Retrying an interrupted sample activation preserves the still-unsent draft.

The separate manual activation/search/response controls remain available. They
use the same fresh-presence and offer deadlines, with no automatic heartbeat,
resurrection of a no-match request or widened lease. Busy seeded technicians stay
excluded; no fixture job history is erased. All shortcuts are absent from live
mode, and ordinary live dispatch behavior is unchanged. Sample state resets on restart.

## 4. Native app name and package (manual)

`android/` and `ios/` are protected from tooling. To fully rebrand the launcher:

- `android/app/src/main/AndroidManifest.xml`: set `android:label="Salhly"`.
- `android/app/build.gradle.kts`: change `namespace` and `applicationId`
  (currently `com.example.nex_fit`), and move
  `android/app/src/main/kotlin/.../MainActivity.kt` to the matching package.
- iOS: update the display name and bundle identifier in Xcode.

Changing the Dart package name (`pubspec.yaml` -> `salahly`) does not rename
these native identifiers.

## 5. Splash screen (optional)

Place a logo at `assets/images/splash.png`, uncomment the `image:` paths in
`flutter_native_splash.yaml`, then run:

```bash
dart run flutter_native_splash:create --path=flutter_native_splash.yaml
```

## 6. Run

```bash
flutter run
```

### Try an automatic estimate

In a new request, enter **My washing machine won't drain the water.** If your
profile city is Cairo, the estimate appears on Problem after a short typing pause;
otherwise enter **Cairo** on Location. It remains visible on Review. No registered
appliance, repair selection, or price button is required. In live mode you can
also attach a photo, open **About photo assistance**, and explicitly agree to
send the selected photo and symptoms. A successful match can show a price before
you use the suggested draft. Posting is independent of estimates and AI consent.

The envelope is the minimum of applicable provider minima through the maximum of
their maxima for that same scope, in integer EGP minor units. These are alternatives,
not a sum or package. Expand sources for published inclusions/exclusions, separate
inspection fees, rate version/revision, publication time and expiry. No automatic
inspection credit, appointment or repair approval occurs. Parts/additional work
need a separately confirmed quote; no diagnosis is inferred from the description.

Demo Cairo washer drain service averages **EGP 362.50**, with a range of
EGP 250.00-475.00 across two synthetic providers,
with separate EGP 200.00 and 225.00 inspection fees. Washer pump replacement is
EGP 550.00-975.00; AC cleaning is EGP 300.00-525.00 and fan repair EGP 600.00-1025.00.
These fixtures are not market accuracy evidence. Exact case-insensitive city-label
matching is retained: a Cairo rate does not become an Arabic-city rate by aliasing.
Live mode never falls back to these prices. Missing/expired/withdrawn rates or no
eligible provider produce an unavailable result, while ordinary posting remains usable.

Preview inputs and results are draft-local snapshots. Changing the city,
category, appliance, description or photo invalidates them; late replies and revoked sessions
cannot restore them. Pricing sends no description, address, photos, appliance ID,
brand/model or private notes. No preview is saved as a quote or job.

## 7. Verify changes

```bash
flutter analyze
flutter test
```

### Disposable local PostgreSQL checks

The Node test runner starts its own authenticated, loopback-only native PostgreSQL
cluster. It accepts no remote DSN and never connects to an existing project. It
runs fresh migrations, rollback suites, populated ordered migration replay, and
optional independent-connection races. Every suite must emit its final PASS
notice and end in ROLLBACK; row digests also verify rollback/replay preservation.
The default run includes all fourteen migrations and thirteen suites through
the request photo upload fix (`--through photo-upload`). `--through fraud`
preserves the fraud detection prefix; `--through reputation` preserves the offer
reputation prefix; `--through ai` preserves the AI
assistance prefix; `--through m12` preserves grounded estimates.
`--through m11` retains the prior customer
appliance/offer details prefix. `--through m10` retains
inspection dispatch. `--through m9`, `--through m8`, `--through m7` and
`--through m6` retain the earlier prefixes. `--concurrency` runs the original ten M7
acceptance/lifecycle races, eight maintenance save/publication races and the
inspection dispatch/capacity/lock-order schedules, AI quota races from the AI
prefix onward, and overlapping fraud scans on the fraud prefix. Offer reputation's rollback suite tests completed-job
authorization, immutable/idempotent reviews, actual aggregates, and Storage
owner/path/type/size/consent rules; real hosted image-byte behavior is separate.
Replay checks retain active/archived appliances, immutable versions, withdrawn
cards, populated inspection records and original operation results, and reject
hostile schema/policy drift. The runner first installs dispatch over genuine
pre-existing overlapping jobs and verifies that their rows are preserved.

Test-only Node dependencies are installed outside the application. The runner
requires an existing `<OS temp>/kilo` parent directory. Example in PowerShell:

```powershell
$deps = Join-Path $env:TEMP 'kilo/salahly-pg-verification'
npm install --prefix "$deps" --ignore-scripts --no-audit --no-fund embedded-postgres@18.7.0-beta.19 pg@8.23.1
node supabase/tests/run_local.mjs --deps "$deps" --concurrency
```

The cluster and generated password are removed and PostgreSQL stops on exit;
diagnostic logs stay in the reported temporary run directory. The bootstrap
simulates Auth identity claims and Storage metadata, not the hosted Auth,
PostgREST, or Storage services. Database concurrency is real, but it is not
end-to-end HTTP/session verification. See `MILESTONES.md` for recorded outcomes.

### Live integration checklist

Run these checks against a dedicated Supabase test project configured in
section 3, using synthetic customer/provider accounts. Demo and fake-transport
tests do not verify hosted Auth, email delivery, or HTTP authorization.

1. Run the migrations in filename order and all rollback-only SQL suites. Confirm
   their final `PASS: all Salahly ...` notices, not just generic successful-query
   results. Repeat against the actual Storage schema before using real files.
2. Sign up both roles with email confirmation enabled. Protected tabs must stay
   inaccessible until a valid email code is entered. Check the generated
   profile role and exactly one welcome notification for each new user.
3. Verify confirmation/resend and recovery emails contain usable numeric codes.
   Invalid or expired codes must fail; a recovery session must remain on the
   password-update screen until the new password is accepted.
4. Restart the app while signed in, then verify SDK session restoration, token
   refresh, and logout. After recovery, confirm that the old password fails and
   the replacement password works.
5. Through the app, browse active categories, edit allowed profile fields, and
   mark an owned notification read. With each account's authenticated API
   session, verify that foreign profiles/notifications are inaccessible and
   role, ownership, catalog, and notification-content writes are rejected.
6. Delay a profile request, then sign out or switch accounts before releasing
   its response. The old response must not restore the previous account or
   clear a pending password-recovery requirement.
7. With two synthetic providers and a customer, save/reopen drafts and submit
   a sample JPEG/PNG. The customer and other provider must not access the
   provider's rows, RPCs, or private objects, even through direct HTTP requests.
   Anonymous/public document URLs must fail. Test both named route navigation
   and deep links.
8. Test real uploads at and above 5 MiB, wrong MIME/extension, corrupt content,
   foreign/traversal paths, and overwrite/delete attempts on submitted evidence.
   Confirm the Storage API enforces bucket size/type settings for actual bytes,
   not just the metadata-only SQL fixtures. Reviewers must reject invalid
   content; metadata is not content inspection.
9. Reject a pending submission through the trusted review function, refresh in
   the app, then resubmit a new file. Approve a pending record and verify the
   app shows the actual decision. Client calls cannot approve/reject or alter
   audit fields. Check simultaneous submission/review/delete races using
   independent HTTP sessions; SQL fixture runs are not concurrency tests.
10. Interrupt upload and submission responses, then reload status before retry.
    A committed submission must not lose its evidence. Confirm best-effort
    cleanup removes only unreferenced uploads; exercise deferred cleanup and
    logout/account-switch/recovery during an in-flight upload/download. Check
    private image viewing on target devices, including gallery cancellation and
     supported image formats, with no persistent disk cache added by this feature.
11. With two synthetic customers and a provider, submit requests with zero and
    three sample photos, browse history, open private photos, and cancel. Test
    direct HTTP reads/writes and public object URLs: other users and providers
    must not access the address, photos, rows, or customer-only RPCs. Verify
    PostgREST's embedded photo metadata and pagination against the real service.
12. Retry the same request ID after a lost response, after cancellation, and
    after the category is deactivated or the preferred time has passed. Identical
    retries return the original request; changed details/attachment manifests
    must be rejected. Cancellation must not delete referenced photos.
13. Interrupt individual photo uploads and final publication; include 409
    conflicts, failed reconciliation, cleanup failure, logout/recovery, and
    same-user sign-out/sign-in while work is pending. Exercise simultaneous
    publish/cancel/delete attempts from independent HTTP sessions. No uncertain
     outcome may delete referenced files or silently change the submitted draft.
14. Use two customers and two trusted-reviewed providers to test M7 over actual
    authenticated HTTP. Unpublished text, other customers' requests, original
    locations before acceptance, photos, credential records, and competing quotes
    must remain inaccessible. Verify current role/credential/skill/category/area
    eligibility and that customer comparison contains only the intended projection.
15. Race quote acceptance against another quote, cancellation, revision, and
    withdrawal from independent HTTP sessions. Exactly one provider/job may win,
    and a stale displayed revision must not select changed terms. Drop responses
    and test exact retry after page changes, logout, recovery, and app restart.
16. Verify selected-provider original-detail access only after explicit acceptance
    consent; request photos remain customer-only. Exercise both roles' job states,
    pre-work cancellation, terminal states, immutable terms/history, duplicate
    transition retries, and immediate old-account hiding during account switches.
17. Exercise M8 with two customers, reviewed/ordinary providers, optional and
    missing evidence, different service areas, inactive skills, and discovery
    opt-out. Through direct authenticated HTTP verify foreign/unpublished/closed
    requests and private matching/profile/request/photo/credential tables remain
    inaccessible. Only the consenting name and approved factor projection may
    appear; raw provider origins and customer query points must not enter feeds.
18. Compare cold-start, known-zero, near/far, and custom-weight scenarios over
    actual PostgREST. Test equal-score pagination, all-eligible completeness,
    config/query changes with old cursors, provider changes mid-page, and dropped
    settings responses followed by exact retry/opt-out after eligibility loss.
    Test account switches/recovery/relogin and phone RTL/large-text/keyboards.
    Verify logging/retention policy and public-origin consent before using real
     data; these local rules do not establish real-world fairness or accuracy.
19. Exercise appliance ownership, add/edit/archive, date boundaries and foreign
    RPC access through actual PostgREST. Test provider draft/publication/withdrawal
    after role, credential, skill and area changes. Pending providers must never
    self-publish; changing a draft must not change the retained published version.
20. Drop maintenance write replies, navigate away, retry the original operation
    and switch/recover accounts. Check actual authenticated HTTP concurrency for
    first saves, publication versus edits, and duplicate publication. Verify no
    raw tables, previous account state, synthetic rates or arbitrary server error
    details are exposed. Complete these checks before using genuine user data.
21. Exercise inspection dispatch through actual authenticated PostgREST sessions:
    concurrent responses, ordinary job versus inspection acquisition, fee approval
    versus cancellation/expiry/rate withdrawal, crossed participant roles, lost
    responses and exact replay. Verify only one compatible commitment is acquired
    and old completion cannot release a newer claim. Run the full ordered replay
    and fail-closed obsolete-writer checks against a disposable hosted test project.
22. Inspect incoming/confirmed/cancelled projections with different customer and
    provider accounts. Prove no pre-approval address/private evidence, no raw other
    participant point, and no residual private visit projection after cancellation.
    Exercise manual-point consent/freshness, foreground-only wave advancement,
    disabled dispatch, role changes, sign-out/recovery, RTL/large text, and genuine
    HTTP loss/reconnect. Approve retention and privacy operations before real data.

The SQL-only checks exercise migration, grants, triggers, RLS, and local database
races under simulated identity claims. They do not replace live integration checks.
Native branding remains the separate manual task in section 4. Realtime belongs
to a later functional milestone. Hosted Storage verification and on-device
performance profiling remain outstanding; SQL, fake-transport, and widget
results must not be described as measured device FPS or hosted acceptance.
