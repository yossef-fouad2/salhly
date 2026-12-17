# Salhly

Salhly is a local home-services platform that connects customers with
professionals such as plumbers, electricians, carpenters, and technicians.

It is built on a Flutter scaffold. See [MILESTONES.md](MILESTONES.md) for the
feature roadmap, [AGENTS.md](AGENTS.md) for architecture rules,
[DESIGN.md](DESIGN.md) for UI tokens, and [SETUP.md](SETUP.md) for setup.

## What works now

- Authentication: sign in, sign up with a customer/provider role, email
  confirmation, password recovery, session restore, and sign out.
- App shell with a three-destination bottom navigation: Home, Notifications,
  Profile. Icons are Material defaults and easy to replace later.
- Home: role-aware greeting, service-category browsing and search.
- Customer requests: a three-step form with a category, problem description,
  manual location or optional one-shot device autofill, an optional appliance link,
  preferred time, and up to three private photos. One **Post request** action saves
  private details and publishes the explicitly reviewed description/city, then opens
  Offers. Interrupted posting retries the original request without duplicate saves.
- Request history/details: owned, paginated requests, private on-demand photo
  viewing, and cancellation. **My requests** is available from Home and Profile.
- Quotes: explicitly publish a separate public summary/city, browse eligible
  requests as a provider, submit/update/withdraw EGP quotes, and compare offers.
  Acceptance checks the displayed revision and selects one provider atomically.
- Jobs: participant-only details, frozen accepted terms, recorded status history,
  provider progress updates, customer completion confirmation, and pre-work
  cancellation. Customers open **My bookings**; providers retain **My jobs**.
  Bookings include links back to their request and offers.
- Matching: opt-in provider discovery for an open published request, explainable
  rule-based recommendations, and all-eligible browsing. Optional coarse points,
  service-area wall-clock hours, and self-reported category experience contribute
  only when provided; unknown factors use an explicitly neutral prior.
- Appliance inventory: customers can add, edit and archive their own washing
  machines and ACs from **Manage my appliances** on Home. Unknown installation/service
  dates stay unknown; archiving retains the record rather than deleting history.
  Appliance activity connects linked requests, bookings and inspection records.
- Provider pricing: **Manage my rate cards** on Home supports private drafts, exact EGP
  inspection fees, optional repair ranges, and explicitly published 30-day rate
  snapshots. Editing a draft does not change published terms. Publication requires
  current verification, a relevant skill and a matching service-area label.
- Automatic repair estimates: describe the problem in English or Arabic. When the
  app recognizes supported work and knows the city, it shows the average of the
  matching providers' published repair-range midpoints, their range and their count.
  For example, in the seeded Cairo demo, **“My washing machine won't drain”** gives
  **EGP 362.50** from two ranges (EGP 250-450 and EGP 275-475). Inspection fees
  are separate. Unclear work or missing rates never produce a guessed price.
- Inspection dispatch: **Arrange an inspection** on customer Home and
  **Availability and inspection offers** on provider Home support consented manual
  points, ranked offer waves, expiring provisional reservations, exact-fee approval,
  and free pre-inspection cancellation. Ordinary jobs and inspections share one
  technician capacity guard. This phase ends at confirmation, not completed work.
- Notifications: per-user inbox with read state.
- Fraud screening: a server-only Supabase Edge Function runs fixed SQL rules for request bursts and suspicious completed-job ratings. Flags are private leads for human review, not automatic penalties. No Python service or hosted model is required. See [setup and thresholds](SETUP.md#rule-based-fraud-screening).
- Optional photo assistance: explicitly share one prepared photo and your symptoms
  with Gemini to help identify the work and suggest an editable draft. Prices still
  come only from published local rates, not from AI. Applying the draft and posting
  are separate actions. Without cloud photo assistance, description-based matching
  still works; offline demo prices are labelled synthetic.
- Profile: editable name, phone, and city, plus a language switch (English/Arabic).
- Provider setup: saved professional details, service skills/areas, weekly
  availability, private credential submission, and trusted-review status.
  Providers may finish setup without a certificate; this saves details without
  submitting for review or granting verified-provider eligibility.
  Open **Manage provider setup** from a provider's Home or Profile tab.
- Interaction polish: reduced-motion-aware transitions, retained tab input,
  Material press feedback, and lazy notification rows that stay visible on refresh.
- UI follows the supplied `ui design/` references with Salhly branding, pale-blue
  surfaces, dark primary actions, amber accents, and matching light/dark themes.
- Credential submission is not approval. Demo submissions stay pending with
  no real review. Use sample documents until a privacy/retention policy and
  operational reviewer process are established.

## Two backends, one codebase

The app runs in one of two modes selected by `APP_MODE` in `.env`:

- `demo` (default): clearly labelled local sample data. No Supabase connection
  and no real email. Demo accounts, edits, and passwords reset on restart.
- `live`: real Supabase Auth and RLS-protected repositories. Requires a real
  project URL and a public (publishable/anon) key.

The app never ships or accepts a service-role, secret, or AI key.

## Getting started

```bash
flutter pub get
flutter run
```

Demo mode works immediately. To use Supabase, follow [SETUP.md](SETUP.md):
create a project, apply the migrations in filename order, and put your public
URL/key in `.env`. The setup
guide also covers private Storage, request consent/retention, and trusted review.

For a complete local marketplace walkthrough, use the customer account and the
separate `marketplace-provider@salahly.demo` account, both with `Salahly123!`.
That provider is an explicitly synthetic plumbing/Cairo eligibility fixture,
not a reviewed M5 submission. Ordinary demo provider submissions still remain
pending. The default demo now starts with clearly labelled prototype records;
you can act on these examples or create your own requests and quotes.
Use **Generate sample offers** in Offers for an explicit single-device demo.
It preserves existing offers and only uses matching, available sample technicians.
Offer cards show initials and available professional details. The fraud scanner
only reads Supabase records; it does not use these local demo fixtures.

Sign in as `customer@salahly.demo` to explore **4 appliances, 8 service requests,
9 pending/historical quotes, and 3 jobs**. Examples include a private request,
two competing washer quotes, an active washer job, a completed AC job, and a
plumbing job awaiting customer confirmation. These are synthetic ordinary-service
records, not real dispatch, payment, or AI results. New customer signups remain empty.

After updating the code, **hot restart the app (not just hot reload)** to load
the populated demo. Changes persist while the app runs, including account switches;
restarting restores the initial sample dataset. Starting the app never seeds live Supabase data.

Open matching from a published request's quotes screen. The demo includes two
additional, explicitly synthetic discovery-only candidates to illustrate missing
data and different experience; they cannot sign in or submit quotes. Matching
settings are separate from M5 credential review and never approve an ordinary
provider. See `SETUP.md` for optional sample points and service-area hours.

For the maintenance foundation, expand **Synthetic appliance providers (demo only)** on
the demo sign-in screen. `washer1@salahly.demo`, `washer2@salahly.demo`,
`ac1@salahly.demo` and `ac2@salahly.demo` use the same `Salahly123!` demo password.
These four explicitly synthetic accounts share the marketplace store and each
has an editable sample pricing card. Prices are not market evidence or real
provider offers, and sample maintenance rules are not manufacturer guidance.
Ordinary signups and credential submissions still cannot self-approve.
The washer and AC samples also have declared matching signals in the populated
prototype, so their open requests can demonstrate existing recommendations.

**To inspect an existing booking without creating anything:** in demo mode use
`customer@salahly.demo` and `ac2@salahly.demo` (both `Salahly123!`). On the customer
Home screen open **Arrange an inspection**. On the technician Home screen open
**Availability and inspection offers**. Both accounts see the same synthetic,
confirmed AC visit; the technician can inspect its original offer under
**Previous inspection offers**. No device needs to stay online for this example.
In the hosted test project, the corresponding logins are `salahly-test-customer@example.test`
and `salahly-test-ac2@example.test`; see the [hosted walkthrough](SETUP.md#inspection-walkthrough).

To try a **new** single-device inspection demonstration, sign in as the demo customer and
open **Arrange an inspection**, then **New inspection search**. Select a sample
appliance (an AC is a useful first test), enter a short shareable description and
separate fake private problem/address details, and set the service city to **Cairo**.
Use **Use labelled sample point**, check both consent statements, then choose
**Search with a sample response** and confirm the labelled demo action. This
activates eligible sample technicians, submits the reviewed details and attempts
one provisional response immediately. It never approves a fee or confirms a visit.
The current request and exact fee are shown at the top of the page. Review the
terms, then explicitly approve, decline, or cancel. A declined fee requires a
separate **Find another technician** action. An old **No match** request is finished;
create a new request rather than trying to respond to the old one.

The ordinary **Search, without booking** path remains available. For a manual
sample-response test, first **Activate labelled sample technicians**, then submit
and press **Simulate a sample provider response** in the current request card within
the 30-second offer window. Sample points expire after 60 seconds and fee leases
after 90 seconds; there is no automatic heartbeat or deadline bypass. Sample rates
cover Cairo only. The sample washer already on an ordinary job stays busy; existing
work is never erased or cancelled to force a match. These shortcuts are demo-only.

Live and demo inspection forms use manually reported coordinates, not device GPS
or public matching origins. Provider points are private and latest-only. Candidates
see only the shared summary, appliance type, area and approximate distance; only
the explicitly approved technician receives the visit address and private details.
This text-only phase does not upload inspection photos or charge a customer.

## Not built yet

GPS-based technician tracking, inspection travel/completion and repair handoff,
realtime/push notifications,
preventive scheduling, trained failure prediction, ratings, complaints, warranties,
and independently evaluated AI diagnostic quality are
future milestones described in [MILESTONES.md](MILESTONES.md). The UI says so
where relevant instead of showing dead buttons.
The inventory/pricing foundation and transactional dispatch are not
the entire dispatch/estimate/maintenance plan. Hosted inspection acceptance is
still unverified, and confirmed visits cannot yet record inspection start or
completion. Rate publication does not itself
book an inspection, collect payment, or authorize repair work.

New requests publish only the reviewed description, city label and category after
explicit posting consent. Older private requests still require separate publication
from Offers. The address and preferred time are disclosed only to the selected
provider after acceptance consent. Appliance metadata and request photos stay
customer-only even after acceptance.
A preferred time is not a booked appointment; cancellation does not delete photos.
Demo requests/photos stay in memory and reset on restart. Interrupted submissions
retain a stable request ID; uncertain outcomes lock editing until reconciled.
M7 retains the original interrupted action for explicit retry across page changes.

Provider discovery requires a separate opt-in to sharing the consented name and
matching signals. Optional coarse work origins are inferable/public through
distance queries; never use a private home location. Customer matching points
are not saved in application tables or sent to providers. Distance is spherical
straight-line, hours are self-reported, experience is not certified, and scores
are configurable assumptions rather than probabilities of quality or success.
No rating is invented for missing reviews, and missing-factor neutral scores are
shown separately from actual evidence.

## Verification

```bash
flutter analyze
flutter test
```

Local checks cover demo flows, offline client behavior, responsive/RTL layouts,
and motion/rendering regressions. The local SQL runner checks migrations, grants,
triggers, RLS, and independent-connection quote/job, pricing and dispatch races on disposable native
PostgreSQL. See the verification record in [MILESTONES.md](MILESTONES.md) for
actual results. These are not hosted Supabase checks. Real Auth, OTP email delivery,
SDK session lifecycle, hosted private Storage, and HTTP authorization still require the dedicated test
project checks in [SETUP.md](SETUP.md#live-integration-checklist). Device frame-rate
and raster performance have not been measured.

No native platform folders were modified; the Android application ID and
launcher label still need a manual change (see SETUP.md).
