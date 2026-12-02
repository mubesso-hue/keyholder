# Keyholder

Block the apps that eat your time. Only a friend can give it back.

See `PLAN.md` for the product rules and architecture. This file is the setup checklist.

```
keyholder/
├── PLAN.md
├── supabase/
│   ├── migrations/                   schema, RPCs, RLS, cron  (tested: scripts/test_schema.sh)
│   ├── functions/device-event/       extensions → server, authenticated by device secret
│   ├── functions/send-push/          notifications outbox → APNs
│   ├── functions/revenuecat-webhook/ store events → entitlements
│   ├── functions/billing-sync/       app asks the server to re-read its plan
│   └── config.toml
├── scripts/
│   ├── test_schema.sh                runs the migration + scenario on a scratch Postgres
│   └── test_scenario.sql
└── ios/
    ├── project.yml                   XcodeGen spec: app + 3 extensions
    ├── Config.xcconfig               team, bundle id, Supabase URL/key
    ├── Keyholder/                    SwiftUI app
    ├── Shared/                       code compiled into the app and every extension
    ├── KeyholderMonitor/             DeviceActivityMonitor: re-shield / lift / heartbeat
    ├── KeyholderShield/              custom shield UI ("Blocked. Ask Sarah.")
    └── KeyholderShieldAction/        "Ask" button on the shield → unlock request
```

## 0. Preview

`preview/index.html` is a self-contained interactive mock of both phones with the
product rules simulated in JavaScript (same streak, request, Break Glass and
orphan logic as the SQL). Open it in any browser, speed up time, and click
through the flows. It is a UX preview, not the iOS build.

## 1. Supabase

The live backend is project `keyholder` (ref `apatxdwaozoozkigrgbt`, eu-west-1).
Already done there: all three migrations, the per-minute `cron_tick` job, both
edge functions, and the pg_net trigger that hands new `notifications` rows to
`send-push`. `ios/Config.xcconfig` already points at it.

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
   `PUSH_WEBHOOK_SECRET` is optional; the function only delivers rows that are
   already queued in the database, so there is nothing to forge.

To recreate the backend elsewhere:
```bash
supabase link --project-ref <ref>
supabase db push
supabase functions deploy device-event --no-verify-jwt
supabase functions deploy send-push --no-verify-jwt
```
Edit the project URL inside `supabase/migrations/0002_push_webhook.sql` first.

To re-run the schema test locally you need a Postgres 16 server:
```bash
PGHOST=localhost PGPORT=5432 PGUSER=postgres scripts/test_schema.sh
```

## 2. Apple

1. Apple Developer › Identifiers: create the app id with **Family Controls**,
   **App Groups**, **Push Notifications**, **Sign in with Apple**. Create ids for
   the three extensions (`.monitor`, `.shield`, `.shieldaction`) with Family
   Controls and the same App Group.
2. Request the **Family Controls (Distribution)** entitlement at
   developer.apple.com/contact/request/family-controls-distribution. Development
   builds work without it; TestFlight and the App Store do not.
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
(Actions › TestFlight › Run workflow). It needs six repository secrets, listed at
the top of that file: your team id, an App Store Connect API key (id, issuer,
.p8 contents) and an Apple Distribution certificate as a base64 .p12 with its
password. Provisioning profiles are created on the fly by Xcode through the API
key, so nothing else is stored. Family Controls (Distribution) must be enabled on
the app id and the three extension ids first.

## 5. Billing

Rules are in `PLAN.md` section 10. Locking your own apps needs a plan; holding
a key never does. RevenueCat sells the plan, Supabase decides who may lock.

```
App ── buys ──▶ App Store ──▶ RevenueCat ── webhook ──▶ revenuecat-webhook ──▶ entitlements
 │                                  ▲                                             ▲
 └── after a purchase: billing-sync ┴── reads the user's state ───────────────────┘
App ── start_block / update_block_apps / … ──▶ checks entitlements inside the RPC
```

**What was added**

| Where | What |
| --- | --- |
| `supabase/migrations/0014_entitlements.sql` | `entitlements`, `billing_events`, `analytics_events`, `pact_cta`, `app_config`; the check inside the four own-lock RPCs |
| `supabase/functions/revenuecat-webhook` | RevenueCat events → `apply_billing_event` |
| `supabase/functions/billing-sync` | the signed-in app asks the server to re-read its plan |
| `scripts/test_billing.sql` | the billing scenario, run by `scripts/test_schema.sh` and CI |
| `ios/Keyholder/EntitlementManager.swift`, `Views/PaywallView.swift` | plan state, purchase, restore, paywall |
| `ios/Keyholder.storekit` | set A products for testing in the simulator |

**Secrets and config** (none are committed)

| Name | Where it goes | What it is |
| --- | --- | --- |
| `REVENUECAT_WEBHOOK_SECRET` | Supabase › Edge Functions › Secrets | A long random string you make up. The same value goes in RevenueCat's webhook "Authorization header value" |
| `REVENUECAT_API_KEY` | Supabase › Edge Functions › Secrets | RevenueCat **secret** API key (`sk_…`), used by `billing-sync` |
| `REVENUECAT_ENTITLEMENT_ID` | Supabase › Edge Functions › Secrets, optional | Only if the entitlement is not called `plus` |
| `REVENUECAT_PUBLIC_KEY` | `ios/Config.xcconfig` | RevenueCat **public** iOS SDK key (`appl_…`). Safe to commit, like the anon key |
| `PRIVACY_URL` | `ios/Config.xcconfig` | Public address of `site/privacy.html`. The paywall hides the link while this is empty, and App Review requires it |
| `TERMS_URL` | `ios/Config.xcconfig` | Preset to Apple's standard licence agreement |

Generate the webhook secret with `openssl rand -hex 32`.

**Deploy**

```bash
supabase db push
```
```bash
supabase functions deploy revenuecat-webhook --no-verify-jwt
```
```bash
supabase functions deploy billing-sync
```

The migration changes nothing for users until you turn enforcement on. Do
that when the paywall build is live:

```sql
update app_config set value = 'true' where key = 'enforce_entitlements';
```

Until then every build can lock as before and the app shows no paywall and no
plan section. To switch it back off, set it to `'false'`.

**Changing prices without an update**

The app shows whatever RevenueCat's *current* offering contains. `default`
holds set A; create `set_b` with the B products. Make `set_b` current, or run a
RevenueCat Experiment between the two, and the paywall follows.

**Testing**

- Server: `scripts/test_schema.sh` covers no plan, trial, lapse with a running
  lock, lifetime, duplicate and late events, transfers, and a partner's lapse.
- Mapping from RevenueCat's JSON: `node --test supabase/functions/_shared/revenuecat_test.ts` (Node 22.18+).
- Simulator: the Keyholder scheme runs with `ios/Keyholder.storekit`, so the
  paywall shows prices and the purchase sheet without App Store Connect.
  RevenueCat still has to know the same three product ids, and may need the
  StoreKit Configuration certificate (Xcode › open the `.storekit` file ›
  Editor › Save Public Certificate); see "StoreKit testing" in RevenueCat's
  docs for where to upload it. Screen Time itself still needs a
  real phone, so in the simulator test the paywall from Settings › See plans
  after setting enforcement on in a test project.
- Real purchases: a TestFlight build with a sandbox tester.

**Manual steps, only you can do these**

1. **Paid Apps agreement**: App Store Connect › Business. Sign it and add bank
   and tax details. Products cannot be sold or tested in sandbox until it is active.
2. **Small Business Program**: enrol at developer.apple.com/app-store/small-business-program
   for the 15% commission. Do it before the first sale; it is not retroactive.
3. **Subscription group and products** in App Store Connect › your app ›
   Monetization:
   - Subscriptions › group **Keyholder+**: `keyholder.plus.monthly.a` ($1.99,
     1 month) and `keyholder.plus.annual.a` ($19.99, 1 year). On each, add an
     Introductory Offer: Free, 1 week, new subscribers, all territories.
   - In-App Purchases › Non-Consumable: `keyholder.lifetime.a` at $39 if that
     price point is offered, otherwise $39.99.
   - Later, for set B: `keyholder.plus.monthly.b` ($3.99), `keyholder.plus.annual.b`
     ($24.99) in the same group, and `keyholder.lifetime.b` ($59.99).
   - Each product needs a display name, description and a review screenshot of
     the paywall. Submit the products with the first build that has the paywall.
   - Turn on **Billing Grace Period** (App Store Connect › your app › App
     Information) so a failed renewal keeps access while Apple retries.
4. **Family Controls (Distribution)** for the app id and the three extension
   ids, if not already granted (section 2). Without it there is no TestFlight build.
5. **RevenueCat**:
   - Create a project and an App Store app with bundle id `com.keyholder.app`.
     Add the App Store Connect in-app purchase key (.p8) so it can validate
     purchases, and the App Store Server Notifications URL RevenueCat gives you
     (paste it in App Store Connect › App Information, for production and sandbox).
   - Entitlement `plus`; attach all products to it.
   - Offering `default` with packages Monthly, Annual and Lifetime pointing at
     the set A products. Use the standard package types, the app finds plans by type.
   - Integrations › Webhooks: URL
     `https://apatxdwaozoozkigrgbt.supabase.co/functions/v1/revenuecat-webhook`,
     Authorization header value = `REVENUECAT_WEBHOOK_SECRET`. Send for both
     sandbox and production. Use "Send test event": it should answer 200 and
     appear in `billing_events` with note `ignored type` or `unknown user`.
   - Restore behaviour: keep "Transfer to new App User ID" (check it is
     selected in the project's settings). The server moves the plan on a transfer.
   - Copy the public SDK key into `ios/Config.xcconfig` and the secret key
     into the Supabase function secrets.
6. **Sandbox testers**: App Store Connect › Users and Access › Sandbox. Create
   at least two (one per phone). On each test phone sign in under Settings ›
   Developer › Sandbox Apple Account. Sandbox renews a monthly plan every 5
   minutes and a 1-week trial lasts 3 minutes, so trial, renewal and lapse can
   all be watched in one sitting.
7. **App Review**: add the subscription terms to the App Store description
   (price, period, auto-renewal, links to Terms and Privacy), set `PRIVACY_URL`,
   and update `site/privacy.html` to say that purchases are processed by Apple
   and RevenueCat and tied to your account id.
8. **Launch**: run the `enforce_entitlements` update above.

## What has and has not been verified

- The SQL schema, every RPC, RLS and the cron tick are exercised end to end by
  `scripts/test_schema.sh` against Postgres 16, locally and in CI.
- The two edge functions type-check (CI) and are deployed; probed live.
- The iOS app and all three extensions **compile cleanly** with Xcode 16 on the
  `iOS build` workflow (simulator SDK, unsigned).
- Billing: the SQL rules are covered by `scripts/test_billing.sql`, and the
  RevenueCat JSON mapping by a Node test. **Not verified:** the two billing edge
  functions against a live RevenueCat project (its documentation was not
  reachable when they were written, so the event and REST field names are from
  memory: check one real sandbox purchase end to end), and any purchase flow
  on a device or simulator.
- Not yet verified: running on a physical iPhone. Screen Time, the shield,
  push and Sign in with Apple only work on a device signed with your team.

## Known limits of v1

- iOS lets a user revoke Screen Time access in Settings at any time. The app
  detects it on next launch or heartbeat, ends the block, resets the streak and
  tells the keyholder. It cannot prevent it.
- A force-quit app does not receive background pushes; shields drop when the
  user next opens the app or taps the notification.
- Approved unlocks are at least 15 minutes because DeviceActivity schedules
  cannot be shorter.
- Rest-of-day is computed in the keyholder's timezone when they choose it.
