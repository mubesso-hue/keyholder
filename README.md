# Keyholder

Block the apps that eat your time. Only a friend can give it back.

See `PLAN.md` for the product rules and architecture. This file is the setup checklist.

```
keyholder/
├── PLAN.md
├── supabase/
│   ├── migrations/0001_init.sql      schema, RPCs, RLS, cron  (tested: scripts/test_schema.sh)
│   ├── functions/device-event/       extensions → server, authenticated by device secret
│   ├── functions/send-push/          notifications outbox → APNs
│   └── config.toml
├── scripts/
│   ├── test_schema.sh                runs the migration + scenario on a scratch Postgres
│   └── test_scenario.sql
├── site/                             website: home, help and legal pages, the invite page (/invite/CODE)
└── ios/
    ├── project.yml                   XcodeGen spec: app + 6 extensions
    ├── Config.xcconfig               team, bundle id, Supabase URL/key
    ├── Keyholder/                    SwiftUI app
    ├── Shared/                       code compiled into the app and every extension
    ├── KeyholderMonitor/             DeviceActivityMonitor: re-shield / lift / heartbeat
    ├── KeyholderShield/              custom shield UI ("Phone down. Look up. Ask Sarah.")
    ├── KeyholderShieldAction/        "Ask" button on the shield → unlock request
    ├── KeyholderNotification/        notes given time when its notification arrives, app running or not
    ├── KeyholderWidget/              the Home Screen and Lock Screen widgets
    ├── KeyholderReport/              draws the whole phone's screen time on the statistics page
    ├── Statistics/                   the statistics page's calendar, words and charts (app + report)
    ├── WidgetViews/                  what the widgets look like (also in the app, for pictures)
    └── WidgetRefresh/                tells iOS when a widget has something new to say
```

## 1. Supabase

The live backend is project `keyholder` (ref `apatxdwaozoozkigrgbt`, eu-west-1).
The migrations in `supabase/migrations`, the per-minute `cron_tick` and
`keyholder_given_time` jobs, the
edge functions in `supabase/functions` and the pg_net trigger that hands new
`notifications` rows to `send-push` run there. Check what is applied with
`supabase migration list` (or the dashboard) before a release: the repo can be
ahead of it. `ios/Config.xcconfig` already points at it.

Still needed, and only you can do these:

1. Auth › Providers › **Apple**: enable it and add the app's bundle id
   (`com.keyholder.app`) as an authorized client id. Native Sign in with Apple
   needs nothing else.
2. Edge Functions › Secrets, once you have an APNs key from Apple:
   ```
   APNS_TEAM_ID=XXXXXXXXXX
   APNS_KEY_ID=YYYYYYYYYY
   APNS_PRIVATE_KEY=-----BEGIN PRIVATE KEY----- ... -----END PRIVATE KEY-----
   APNS_BUNDLE_ID=com.keyholder.app
   APNS_ENV=sandbox            # production for TestFlight / App Store builds
   ```
   Until these exist, `send-push` leaves rows unsent (`sent_at` null) instead of failing.
   `send-push` and `delete-account` refuse calls that don't come from the
   database: the database sends `app_settings.push_webhook_secret` as
   `x-webhook-secret` and both functions read the same row (re-read at most once
   a minute), so the value lives in one place. It is set on the live project.
   A `PUSH_WEBHOOK_SECRET` function secret, if you ever add one, overrides the row.

To recreate the backend elsewhere:
```bash
supabase link --project-ref <ref>
supabase db push
supabase functions deploy device-event --no-verify-jwt
supabase functions deploy send-push --no-verify-jwt
supabase functions deploy revenuecat-webhook --no-verify-jwt
supabase functions deploy billing-sync apple-link delete-account
```
Edit the project URL inside `supabase/migrations/0002_push_webhook.sql` first.

To re-run the schema test locally you need a Postgres 16 server:
```bash
PGHOST=localhost PGPORT=5432 PGUSER=postgres scripts/test_schema.sh
```

## 2. Apple

1. Apple Developer › Identifiers: create the app id with **Family Controls**,
   **App Groups**, **Push Notifications**, **Sign in with Apple**. Create ids for
   the three Screen Time extensions (`.monitor`, `.shield`, `.shieldaction`)
   with Family Controls and the same App Group, one for the screen time report
   (`.report`) with Family Controls only, and one each for the widgets
   (`.widget`) and the notification helper (`.notification`) with the App Group
   only. Automatic signing can create a missing
   id, but only when Xcode is signed in to the Apple account: the archive of
   build 33, with the App Store Connect key, was refused ("Authentication
   failed") until the widget's id existed. For a new extension, archive once
   with `-allowProvisioningUpdates` and no `-authenticationKey…` options.
2. Request the **Family Controls (Distribution)** entitlement at
   developer.apple.com/contact/request/family-controls-distribution. Development
   builds work without it; TestFlight and the App Store do not. Each id with
   Family Controls needs its own request, `.report` included. While that one is
   awaited, a build can go out without it: take the `KeyholderReport` dependency
   (two lines) out of the app target in `ios/project.yml`, and the statistics
   page leaves out the whole phone's screen time.
3. Keys: create an **APNs auth key** (.p8). Put its id, your team id and the file
   contents in the Supabase function secrets above.

## 3. Xcode

1. `brew install xcodegen`
2. Edit `ios/Config.xcconfig`: team id, bundle id, app group, Supabase URL and anon key.
   Keep the `https:$(SLASH)$(SLASH)` form, since `//` starts a comment in xcconfig.
3. ```bash
   cd ios && xcodegen generate && open Keyholder.xcodeproj
   ```
4. Run on a **physical device**. Screen Time APIs do not work in the simulator.
5. Two phones, two Apple IDs, one invite. Lock one, request from the shield,
   approve from the other's lock screen.

## 4. TestFlight

`.github/workflows/testflight.yml` archives, signs and uploads on demand
(Actions › TestFlight › Run workflow). It needs one App Store Connect API key,
stored as three repository secrets:

1. App Store Connect › Users and Access › Integrations › App Store Connect API:
   create a **team key** with **Admin** access and download its `.p8` file
   (Apple lets you download it once).
2. GitHub › Settings › Secrets and variables › Actions, add `ASC_KEY_ID` (the
   key's id), `ASC_ISSUER_ID` (shown above the list of keys) and `ASC_KEY_P8`
   (the whole contents of the `.p8` file).

With that key Xcode creates the provisioning profiles on the fly and signs the
upload with a certificate Apple keeps, so nothing else is stored. The team id
comes from `ios/Config.xcconfig`. A distribution certificate can still be
supplied as a `.p12` if the key cannot have Admin access; the optional secrets
are listed at the top of the workflow file.

The app must already exist in App Store Connect, and Family Controls
(Distribution) must be enabled on the app id and the three extension ids. The
workflow checks the key and the app record first and says plainly what is missing.

## 5. Invite links

An invite is one link, `https://<your site>/invite/CODE`. On an iPhone with
Keyholder it opens the app on the accept screen; without the app it opens the
site's invite page, which shows the code and where to get the app. Until the
steps below are done, invites are shared by code (and a `keyholder://` link),
exactly as before.

1. Deploy the `site/` folder on Cloudflare Pages (connect the repo, no build
   command, output directory `site`) and attach `keyholderlock.com`. The
   Pages project ("keyholder", `keyholder-7kn.pages.dev`) publishes the branch
   `claude/adoring-planck-11vcsa`: every push there goes live. Check that
   `https://<your site>/.well-known/apple-app-site-association` loads; iOS reads
   it to know the links belong to the app. It names team `JSHZXWR2B4` and bundle
   id `com.keyholder.app`: edit it if either changes.
2. `INVITE_HOST` in `ios/Config.xcconfig` is that domain (no `https://`);
   it is already set to `keyholderlock.com`.
3. Apple Developer › Identifiers › the app id: enable **Associated Domains**.
4. When the app is public, put its App Store address in `site/config.js`
   (`appStoreUrl`). Until then the pages say "Coming soon to the App Store".

### The website

The home page (`site/index.html`, `site/fr/index.html`) is the app's night
scene: `home.css` for the look, `home.js` for the movement (typed slogan, the
hero phone's screens, the "How it works" story, the "Pause animations" button,
which is remembered), and `scene.js`, which paints the pixel art on `<canvas>`
from `sprites.js` (a copy of `store/design/sprites.js`). With reduced motion
(the system setting), everything holds still. Help and legal pages (privacy, terms,
support, legal notice, invite) use `night.css`.

- The phone screens and the cards lifted from them (`site/img/en`, `site/img/fr`)
  come from the store captures: `python3 scripts/site_images.py` makes them again
  from `store/screenshots/raw/`.
- `site/og.png` and `site/og-fr.png` are the link previews (the hero, without
  the store line, so they stay true before and after launch).
- `_headers` keeps a strict Content-Security-Policy: no inline script or style,
  no `style=` attribute; everything lives in the `.js` and `.css` files.
- To look at it locally with the real headers: `npx wrangler pages dev site`.
- Browsers may keep `.js` and `.css` files for 4 hours (Cloudflare's browser
  cache), so pages link them as `/scene.js?v=<hash>`. After changing any of
  them, run `python3 scripts/site_versions.py` before committing (`--check`
  only reports stale links).

- Apple's official badges are `site/badges/app-store-en.svg` and
  `app-store-fr.svg`, unchanged. They show only once `appStoreUrl` is set.
- The Legal notice shows no postal address, on purpose: the publisher does
  not want it public, and the site and this repository are public. Leave
  `publisherAddress` empty.

**Changing the site:** pushing to `claude/adoring-planck-11vcsa` publishes on
keyholderlock.com at once. Site changes go first to the branch
`claude/site-preview`; Cloudflare builds other branches at
`https://claude-site-preview.keyholder-7kn.pages.dev` (if preview builds are on
for the project). They are merged into the live branch only after the
publisher's OK.

Before launch (account owner): **Smart App Banner.** Once the app has its
numeric Apple ID (App Store Connect › App Information), add
`<meta name="apple-itunes-app" content="app-id=…">` to both home pages.

## 6. Releasing on the App Store

What has to exist before the paid app can ship. The code for all of it is in
the repo; these are the steps only the account owner can do.

Status on 20 Dec 2026. **Done:** migrations through 0025 (feedback from Settings),
`send-push` (pushes in French) and `delete-account` (also deletes the
RevenueCat customer) as in the repo, `revenuecat-webhook`
and `billing-sync` on the live project (the StoreKit functions deleted),
`REVENUECAT_API_KEY` and `REVENUECAT_WEBHOOK_SECRET` set, the push webhook
secret set; the three App Store products and the In-App Purchase key;
RevenueCat (project "Keyholder Lock Apps": App Store app, `plus` entitlement,
`default` offering, webhook "Supabase" answering 200) with its public key in
`ios/Config.xcconfig`; App Store Server Notifications pointed at RevenueCat;
the site live on keyholderlock.com (Cloudflare Pages project
`keyholder-7kn.pages.dev`); the Paid Apps agreement, bank account and tax
forms submitted; the App Review demo keyholder (below); the store screenshots
in English and French (`store/screenshots/`, redone and uploaded 27 Dec 2026
as seven pictures from night to night); the paywall screenshot for the
three products' review; `billing_enforced` on (19 Dec 2026). Version 1.0 in
App Store Connect (20 Dec 2026): build 22, the screenshots, App Review details,
manual release, 174 territories (no China mainland), and App Privacy published
with six data types (Customer Support added for the feedback page). A sandbox
purchase tested end to end, and the prices fixed (20 Dec 2026): euros set by
hand, Yearly at 19,99 € / $19.99, Lifetime at 49,99 € / $49.99; the three
products' review screenshot replaced with the new plan rows; TestFlight build
23 (d0c8673, the new plan rows) in Testers and Friends (21 Dec 2026); test
build 24 (2797465) with a TestFlight-only "Website test" page in Settings:
a typed address in Apple's website filter is blocked in Safari and Chrome
alike (22 Dec 2026). Website blocking built from it: a Lock step and a
Settings row, Keyholder's own list of 159 sites plus any typed address
(`ios/Keyholder/WebsiteCatalog.swift`, `Views/WebsiteViews.swift`); the test
page removed. `0026_websites.sql` applied and `send-push` deployed with the
French wording for website requests (22 Dec 2026). TestFlight builds 25 and
26 came from `build25-local` (Follow the sun, the Reduce Motion setting);
build 27 (a523dc0) merges that with website blocking, in Testers and
Friends (beta review approved). Build 28 (4ab44ea, 23 Dec 2026) adds a
card saying websites stay blocked through the allowance and given time,
and the French for the Sky settings; in Testers. Build 29 (26cbcde) brings
in `claude/festive-shannon-jhezn7`, which 27 and 28 lacked: the key and gear
on the header pill stay light by day, Settings › Sky can hold one time of
day, and the feedback page reads on a day sky; in Testers and Friends (beta
review approved). Build 30 (a8a01b9) puts "Only the apps I pick" first in
Lock as the recommended way (phones that never locked start on it), adds a
skippable Focus times step after Websites, saved at Lock, has the tour's
Settings bubble name websites and focus times, and adds a "Plan your
allowance" tour step (locked: it opens the Daily allowance page; not locked
yet: a bubble in Settings); in Testers and Friends (beta review approved).
Build 31 adds the habit test, a TestFlight-only page (Settings, last row)
that is off until it's turned on: Screen Time counts every app picked, apart
from the lock (`ios/Shared/HabitWatch.swift`, its own activity and folder),
and a notification says when one passes 20 minutes on 4 of the last 7 days.
Build 32 replaces that rule with the full one: regular use (20 minutes on 4 of
the last 7 days) and at least two signs out of four (opened again at least 8
times a day, used after 22:00, climbing, rising after a lock), with the
categories to count recommended above Apple's picker, a page that shows which
app and why, and a list of useful apps it never mentions. It still blocks
nothing. It uses two Screen Time activities (iOS allows 20, locks use 18 at
most) and at most 500 signals.
Taken out for the App Store on 27 Dec 2026, so build 36 is the last one with
it. Where it was on, the app and the monitor stop its two activities and the app
deletes its folder (`clearHabitTest`, `MonitorScheduler.retired`). To bring it
back, revert the commit "Take the habit test out for the App Store".
Switching keyholders: `0028_switch_keyholder.sql` applied and `send-push`
deployed with its French (version 21, 25 Dec 2026). Build 33 (d735181, Testers
only) has the app side of it, the widgets and the "said no" note on the home
page, with the habit test still in. Not yet tried on a phone.
Build 35 (6f2c13e, Testers only) adds the statistics page and its Screen Time
report extension, and keeps long names from breaking the buttons.
Both switches last 7 days: `0029_switch_deadline.sql` applied and `send-push`
deployed with its French (version 22, 26 Dec 2026), with a reminder one day
before. If nobody accepts, a keyholder who said yes keeps the key and the lock
goes on; one who wanted to stop is let go and the lock ends, the streak paused
for 24 hours. The dates are on the home page from build 36 (9871eb1, Testers
only, 27 Dec 2026). Not yet tried on a phone.
Build 37 (77a443f, Testers and Friends, 27 Dec 2026) is build 36 without the
habit test: the one meant for version 1.0, which still has build 22.
**After build 37, for build 38:** given time ends by itself. In builds up to
37 the last minute stopped the count first and put the shields back second; on
a phone with build 30 (27 Dec 2026) all 30 minutes were recorded and the apps
stayed open until Keyholder was opened. Now the shields come first and the
count stops last. A second check goes by the clock (`creditCheck`,
`GivenTime.atCheck`), because iOS can hand Screen Time's marks over late: at
the first moment the time could all be used, plus a minute, the apps shut
unless marks are coming in. After a long pause that can shut them with time
left; "Use my time" on the page over the app opens them again. Not yet proven
on a phone.

**For the next build:** "Use my time" doesn't outlive the time. iOS draws the
page over a locked app when the app opens or its button is pressed, and shows
that same drawing again when the apps shut while one is open; nothing makes it
draw a new one. So a page drawn with "You have 30 min" came back once they were
used, and pressing it sent the keyholder a request (on 1 Jan 2027 the server
had one 30 seconds after the last of 30 minutes). The page now notes whether it offered time
(`shieldPageOfferedTime`), and a press on such an old drawing sends nothing: the
page is drawn again and says the time is over, and the next press asks. On
everything-except, time saved and then used was still offered after its clock
ended; that is gone too. Not yet proven on a phone.

**After build 39, for build 40:** given time is known at once, and 5 minutes
can be asked for and given. A push doesn't start an app that was swiped away,
and iOS may leave one in the background asleep: on 27 Dec 2026 a phone given 30
minutes heard of them only when Keyholder was opened, a minute later.
`KeyholderNotification` runs for every notification about given time
(`mutable-content` in `send-push`) and writes the time down (`GivenTimeNews`),
so the page over a locked app says "You have 30 min" and its button opens the
apps. Once Apple grants its id Family Controls (Distribution), it can open them
itself: the text to send is in `store/family-controls-request.md`, and the
steps after that are in `ios/project.yml`. That part is not yet proven on a
phone. Migration 0030 lowers the shortest request from 15 minutes to 5. The
allowance on the home screen opens its page, where "Change your allowance" is
now the main button; a bigger amount says "Ask Sam for 1 h a day" in place of
"Save". 0030 and `send-push` (version 23) are live.

**Builds 38 to 41 on TestFlight (27 and 28 Dec 2026):**

| Build | Commit | Build id | Groups | Habit test |
|---|---|---|---|---|
| 38 | 03285cb | fcf14e5c-916f-4fea-861c-d34d25de303a | Testers | no |
| 39 | 7626a9b, `testflight/build39-habit` | 1f10817d-bb69-4156-a78d-5d69e65d1ceb | Testers, Friends | yes |
| 40 | 780e1c3 | b7d62aaf-ca31-42b2-b22e-af8f04402863 | Testers | no |
| 41 | c7eefd5, `testflight/build41-habit` | b190973d-97ae-4447-8e41-e9c24de9557e | Testers, Friends | yes |

After them, for the next build:
- The month's calendar in the statistics goes from green to light green, yellow
  and red, in place of four golds that looked alike.
- A keyholder can't change the locked person's daily allowance any more, only
  answer a request for more. Their page has Give time where the allowance and
  Change were. Migration 0031 refuses the change on the server too. It's **not
  live yet**: put it live with the build, because Change in older builds then
  only shows an error.

40 is the one for version 1.0. A build without the habit test deletes its
results the first time it opens. Archiving 40 through the Apple account created
the id `com.keyholder.app.notification`, so Apple's permission for it can be
requested now.

**Left:** build 40 on version 1.0 once it's checked on a phone, the DAC7
form, then the submission of version 1.0 with the subscription group and the
three products.

Holding a key is free. Locking your own phone needs **Keyholder Plus**, one
RevenueCat entitlement (`plus`) unlocked by any of three App Store products.
RevenueCat sells it; Supabase decides who may lock:

```
App ── buys ──▶ App Store ──▶ RevenueCat ── webhook ──▶ revenuecat-webhook ──▶ apply_billing_event ──▶ entitlements
App ── after a purchase or restore ──▶ billing-sync ── GET /v1/subscribers/{id} ──▶ apply_billing_snapshot
App ── start_block, update_block_apps, … ──▶ the RPC checks _has_access()
```

The RevenueCat app user id is the Supabase user id (lowercase). The app never
grants access itself: it reads `me_snapshot().access`.

**Supabase (once, before the build with RevenueCat reaches anyone)**

1. Apply the migrations through `0018_revenuecat.sql` (`supabase db push`;
   done on the live project).
   0018 creates `entitlements` and `billing_events`, moves any rows of the old
   `subscriptions` table across, and drops `subscriptions` and
   `record_subscription`. `access_grants` is untouched.
2. Function secrets (Edge Functions › Secrets):
   - `REVENUECAT_WEBHOOK_SECRET`: a long random string you make up
     (`openssl rand -hex 32`). The same value goes in RevenueCat's webhook
     Authorization header (below).
   - `REVENUECAT_API_KEY`: a RevenueCat **secret** API key for API v1
     (`sk_…`, RevenueCat › Project settings › API keys), used by `billing-sync`,
     and by the webhook to read each customer back after an event. Never put
     it in the app.
   - Already there, keep them: `APP_BUNDLE_ID`, and for revoking Sign in with
     Apple on account deletion `APPLE_SIWA_KEY_ID` and `APPLE_SIWA_PRIVATE_KEY`.
3. Deploy the billing functions and remove the StoreKit ones (they call
   `record_subscription`, which 0018 drops). Done on the live project:
   ```bash
   supabase functions deploy revenuecat-webhook --no-verify-jwt
   supabase functions deploy billing-sync
   supabase functions delete verify-subscription
   supabase functions delete appstore-notifications
   ```
   `revenuecat-webhook` checks the Authorization header itself; `billing-sync`
   needs the person's own JWT and only ever reads that person from RevenueCat.
4. Give current testers free access, so nothing changes for them:
   `insert into public.access_grants (user_id, note) select id, 'tester' from public.profiles on conflict do nothing;`
5. Push webhook secret (done on the live project). Elsewhere, make it in the
   database so nobody has to copy it; `send-push` and `delete-account` read it there:
   `insert into public.app_settings (key, value) values ('push_webhook_secret', to_jsonb(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''))) on conflict (key) do update set value = excluded.value;`

**App Store Connect**

1. Agreements, Tax and Banking: accept the Paid Apps agreement and fill in bank
   and tax details. Nothing can be sold or tested in TestFlight without it.
2. In-App Purchases, with these exact product ids:
   - Subscription group "Keyholder Plus" with two auto-renewable subscriptions:
     `keyholder.plus.monthly.a` ($1.99 / 1,99 € a month) and
     `keyholder.plus.annual.a` ($19.99 / 19,99 € a year). Each has a **7-day
     free trial** (an introductory offer); Apple gives one per Apple ID across
     the group, and the paywall shows it only to people who are still eligible.
   - Non-consumable `keyholder.lifetime.a` ($49.99 / 49,99 €, once).
   - Euro prices are set by hand, not converted from dollars. Apple's
     conversion made Yearly 22,99 € (4% under twelve months of Monthly), so
     Yearly is set by hand wherever it saved under 10%: 19,99 € in euro
     stores, $19.99 in dollar stores, about ten months of Monthly elsewhere.
     Lifetime has manual prices in the US and every euro store; the others
     follow Apple's conversion of $49.99. Subscriptions are never repriced by
     Apple, so check them by hand if taxes or exchange rates move a lot.
   Each needs a display name, a description and a review screenshot (the
   paywall), and goes to review with the app version.
3. Users and Access › Integrations › **In-App Purchase**: generate a key and
   download its `.p8` (once). RevenueCat needs it with its Key ID and your
   Issuer ID.
4. App Information › App Store Server Notifications, Production and Sandbox:
   the URL RevenueCat shows on its App Store app page (it replaces the old
   `appstore-notifications` URL). Version 2.
5. App Privacy: data linked to the person, none used for tracking, all for
   App Functionality: name, user id, device id, purchase history, product
   interaction, customer support (what people send from Settings › Report a
   bug or suggest an idea, with the app and iOS versions and iPhone model). Matches
   `ios/Shared/PrivacyInfo.xcprivacy`; the RevenueCat SDK ships its own manifest.
6. Privacy Policy URL, Terms of Use (EULA) URL and Support URL: the site's
   `/privacy`, `/terms` and `/support`. The paywall links
   `https://keyholderlock.com/terms` and `/privacy`, so the site has to be live
   there first (section 5), with `publisher` and `supportEmail` filled in
   `site/config.js` and `SUPPORT_EMAIL` in `ios/Config.xcconfig`.

**RevenueCat dashboard**

1. Create a project, then add an **App Store** app with bundle id
   `com.keyholder.app` and upload the In-App Purchase key from above (`.p8`,
   Key ID, Issuer ID). If RevenueCat also asks for the App-Specific Shared
   Secret (App Store Connect › the app › App Information), add it.
2. Products: add the three product ids above.
3. Entitlements: create one with identifier exactly `plus` and attach all three
   products.
4. Offerings: the `default` offering, marked current, with the packages
   Monthly (`$rc_monthly` → `keyholder.plus.monthly.a`), Annual (`$rc_annual`
   → `keyholder.plus.annual.a`) and Lifetime (`$rc_lifetime` →
   `keyholder.lifetime.a`). The paywall shows whatever the current offering
   holds (yearly, monthly, lifetime, in that order) at the App Store's
   localized prices; nothing is hard-coded in the app.
5. API keys: the App Store app's **public** SDK key (`appl_…`) goes in
   `REVENUECAT_PUBLIC_KEY` in `ios/Config.xcconfig`. It is public by design,
   like the anon key, so commit it. While it is empty the app runs normally
   and nothing can be bought. Create the secret v1 key for
   `REVENUECAT_API_KEY` here too.
6. Integrations › **Webhooks**: add one with URL
   `https://apatxdwaozoozkigrgbt.supabase.co/functions/v1/revenuecat-webhook`
   and Authorization header value = `REVENUECAT_WEBHOOK_SECRET` (the function
   accepts it bare or as `Bearer <secret>`). Send production and sandbox
   events, all event types. Press **Send test event**: it should get a 200, and
   the function's logs show "RevenueCat test event" (TEST events are only
   logged, never stored). A 401 means the header value doesn't match. Check that
   your RevenueCat plan includes webhooks; without them renewals and
   expirations only reach Supabase when the app calls `billing-sync`.
7. Project settings › Restore behavior: keep RevenueCat's default, which moves
   a purchase to the account that restores it. The webhook's `TRANSFER` event
   moves Keyholder Plus in `entitlements` the same way.

Sandbox purchases are free, and TestFlight testers and App Review buy in the
sandbox. They count for 14 days from the account's first one (migration 0027),
so a free "lifetime" from TestFlight is not Keyholder Plus for good. An account
whose key the demo keyholder holds (App Review) is not limited, a real purchase
always wins over a test one, and friends who should keep free access get an
`access_grants` row. Every event is in `billing_events` with its environment.

A renewal can reach us a little after the old period ends, so a subscription
set to renew counts for 3 more hours (0027). A cancellation, an expiry, a
refund or a payment problem still counts at once.

**Testing a purchase before switching it on**

Purchases work while `billing_enforced` is false; they just don't change who
may lock. With a Sandbox Apple account (App Store Connect › Users and Access ›
Sandbox) or TestFlight: buy a plan, then check Settings › Account › Keyholder
Plus in the app, a row in `entitlements`, and `INITIAL_PURCHASE` in
`billing_events`. Restore on a second Keyholder account: the first loses it
(`TRANSFER`). `ios/Keyholder.storekit` has the three products for Xcode's local
StoreKit testing; RevenueCat only accepts those Xcode-signed purchases once set
up for it (see "StoreKit Configuration file" testing in RevenueCat's docs), so
a sandbox account is the simpler test.

**Switching Keyholder Plus on**

The server only asks for Keyholder Plus once this is set, so everyone keeps
locking for free until then. Set it before submitting for review, so App Review
meets the paywall; accounts with an `access_grants` row (the testers) are not
affected:

`update public.app_settings set value = 'true' where key = 'billing_enforced';`

From then on, without Keyholder Plus or an access grant: Lock (the last step of
the lock flow) shows the paywall and locks once the purchase goes through;
adding apps, keeping fewer apps open, lengthening the cooling off and lowering
the allowance are refused. Asking for time, loosening, ending and holding keys
never are. A lock never outlives Keyholder Plus for free (migration 0023):
once Plus is over (the trial or the paid period ran out, or a refund), the
next tick starts the person's emergency unlock wait, the 12 to 72 hours they
chose, and tells them and their keyholder. Renewing before it is over stops
it, and so does any access coming back; without access it can't be cancelled.
When it runs out only that lock ends (reason `plus_ended`): keys stay, and a
mutual-pact partner stays locked. Cancelling a subscription changes nothing
until its period ends. A phone that no push reaches asks once a day whether its
lock is still on, and lets go if the server says it ended.

**App Review**

Reviewers have one phone and no friend to hold their key. A demo keyholder,
"Keyholder Bear", stands in: an account nobody can sign in to (no password,
no Apple ID, banned from signing in), made in the database, with a code that
pairs with it. Live since 14 Dec 2026, code `APPREVIEW`:

```sql
with u as (
  insert into auth.users (instance_id, id, aud, role, raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, recovery_token, email_change_token_new, email_change, banned_until)
  values ('00000000-0000-0000-0000-000000000000', gen_random_uuid(), 'authenticated', 'authenticated',
          '{"provider":"demo","providers":[]}', '{"full_name":"Keyholder Bear"}', now(), now(),
          '', '', '', '', '2999-12-31')
  returning id)
insert into public.app_settings (key, value)
select 'demo_holder_id', to_jsonb(id::text) from u
union all select 'demo_code', '"APPREVIEW"'
on conflict (key) do update set value = excluded.value;
```

Anyone who enters that code under "Enter a code" gets this keyholder, which
answers every request within a minute (`cron_tick`). Invite codes are 8
characters without I or O, so `APPREVIEW` can never be one. Since 0022 the
code gives no Keyholder Plus: the reviewer meets the paywall on Lock and buys
in Apple's sandbox, which is how Apple finds the in-app purchases. For that,
**`billing_enforced` must be on before the app is submitted for review**, not
only at release. The reviewer then sees the 7-day free trial like anyone
else. As a fallback, `demo_gives_plus = true` in `app_settings` makes the code
also grant free access (an `access_grants` row for 30 days, separate from the
App Store trial), should a review need it. The steps for the reviewer are in
`store/app-store.md`. After approval, a new code (or none) can replace this one.

## The widgets

Two of them, drawn over the same sky as the home page: **Time left** (Home
Screen small and medium, Lock Screen) and **Streak** (Home Screen small and
medium).

- The app and the Screen Time extensions write to the App Group; the widget only
  reads it (`Shared/WidgetStore.swift`). It has no Family Controls entitlement,
  so it compiles none of the files that use Screen Time's types.
- `Shared/LockStatus.swift` holds the rules, with no iOS types in them. From what
  is stored now they give the status at any later moment, so each widget is
  handed its next 12 hours at once: focus times, midnight, each minute of a
  running clock, the sky. Only time counted by use needs a new drawing.
- `WidgetRefresh` asks for one when what a widget shows is no longer true. iOS
  allows a few dozen a day, so the background count asks in about fifteen steps,
  and by the minute for the last three. It always runs last, after the lock.
- To see every state: launch a Debug build with `-WidgetBoard small` (or
  `medium`, `states`, `streak`, `lock`).

## 7. Languages

English and French; the device's language picks one.

- **App:** every string is in `ios/Shared/Localizable.xcstrings`, one catalog
  compiled into the app and all four extensions, with the English text as the
  key. SwiftUI literals are looked up on their own; text built in code goes
  through `String(localized:)`. A new string needs its French in the catalog:
  the `iOS build` workflow lists every string without French under "French
  strings" in `ios-build.log` on the `ci-logs` branch.
- **Pushes:** the database writes them in English (`_notify`); `send-push`
  translates each one for the device's language
  (`supabase/functions/_shared/push_i18n.ts`, tested by `push_i18n_test.ts`).
  The app sends its language whenever it registers the device (`devices.lang`,
  migration 0020). A new push sentence needs a rule there, otherwise French
  phones get it in English.
- **Server errors:** the ones a person can meet are mapped to translated
  sentences in `SupabaseService.swift` (`plain`). Any other shows a translated
  "Something went wrong" with the server's words in brackets.
- **Site:** `site/` and `site/fr/`. **Store listing:** `store/app-store.md`,
  checked by `scripts/check_store_text.py`.
- French style: *vous*, ’ apostrophes, a no-break space before : ; ? !, and
  the words of the French site (verrouillage, quota quotidien, temps accordé,
  série, Temps d’écran).

## What has and has not been verified

- The SQL schema, every RPC, RLS and the cron tick are exercised end to end by
  `scripts/test_schema.sh` against Postgres 16, locally and in CI.
- The edge functions type-check and their tests pass (CI).
- Keyholder Plus: the mapping from RevenueCat's webhook and REST JSON is unit
  tested (`deno test supabase/functions/_shared/`), and the SQL it feeds is
  covered by `scripts/test_scenario.sql`. `revenuecat-webhook` and
  `billing-sync` have not yet run against a live RevenueCat project.
- The iOS app, all four extensions and the unit tests **compile** on the
  `iOS build` workflow (device SDK, unsigned). The unit tests are not run there.
  The same workflow checks that every app string has French. Run with `pages`
  on, it photographs every page and widget on a simulated iPhone SE, in English
  and French, at the usual text size and a large one; the French has been read
  there, not yet on a phone. It also builds and runs
  `ios/Checks/FocusCheck` (focus-time arithmetic: overnight windows, clocks
  changing, the wake-up intervals) with `swiftc`.
- The widgets have run on the simulator's Home Screen. Whether iOS redraws one
  while a blocked app is in use is still to be seen on a phone.
- Builds have run on real iPhones through TestFlight. Screen Time, the shield,
  push and Sign in with Apple only work on a device signed with your team, so
  every release needs a pass on two phones (see PLAN.md).

## Known limits of v1

- iOS lets a user revoke Screen Time access in Settings at any time. The app
  detects it on next launch or heartbeat, ends the block, resets the streak and
  tells the keyholder. It cannot prevent it.
- Deleting Keyholder lifts the shields unless "Also stop deleting apps" was on
  at Lock (Apple's switch covers every app, so it is off by default). The
  server learns of it from Apple's push service, usually within a few hours
  of the deletion (sooner if anything is sent to that phone), then ends the
  lock and tells the keyholder (migration 0017).
- Changing the date or time in Settings pauses the daily allowance until the
  clock is right again; the app tells the day from the server's time
  (`TrustedClock`, no server change).
- Focus times (migration 0021) follow the phone's time zone; the server keeps
  a copy of the zone to start given time after a focus time ends, updated
  when the app next opens after travelling. Screen Time wakes the monitor at
  each boundary with one daily 15-minute interval, so up to 12 of the ~20
  activities iOS allows can be focus wake-ups. If iOS is late to wake it, the
  next app launch, heartbeat or repair puts the shields right.
- Given time (migration 0024) ends at midnight in the locked person's time
  zone, on the day it is given (or the day a focus time running then ends);
  whatever is unused is gone. The phone sends its zone with
  `register_device`; until it has, the focus-time zone, then UTC, is used.
  The `keyholder_given_time` job clears ended balances every minute, and the
  phone treats time past `credit_expires_at` as gone even offline. Credit
  counting that started within about 15 minutes of midnight can leave the
  apps open a few minutes past it, until the next Screen Time mark.
- A force-quit app does not receive background pushes; shields drop when the
  user next opens the app or taps the notification.
- Rest-of-day is computed in the keyholder's timezone when they choose it.
