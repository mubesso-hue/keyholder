# Keyholder — Build Plan (v1)

Working name: **Keyholder**. Rename anywhere; nothing depends on it.

## 1. What v1 is

A phone-use limiter for iPhone where you cannot unblock yourself. You pick apps,
tap Lock, and from then on only your **keyholder** can give you time back. Your
keyholder is a friend running the same app on their own phone. Two people who
hold each other's keys are in a **mutual pact**.

Decisions already made:

| Decision | Choice |
| --- | --- |
| Platform | iOS first, native Swift / SwiftUI, iOS 17+ |
| Relationship | One-way keys. Mutual pact = two keys, one each direction |
| Keyholders per locked person | Exactly one in v1. A keyholder may hold many keys |
| Blocking scope | Apps and app categories only. No websites in v1 |
| Escape hatch | Break Glass with a cooling-off delay chosen at Lock time (12 h to 72 h, default 24 h). Keyholder cannot cancel it. No note required |
| Stat | One: current streak (live, "3d 14h") and personal record. Individual, never shared |
| Partner breaks glass in a pact | Your block lifts. Your streak pauses for a 24 h grace window; re-lock with a new keyholder inside it and the streak resumes |
| Backend | Supabase: Postgres + Auth (Sign in with Apple) + Realtime + Edge Functions. Push via APNs |

## 2. The core loop

1. Locked person taps a blocked app. The shield says "Blocked. Ask Sarah." with a
   **Request unlock** button. Or they open the app and tap Request.
2. Keyholder gets a push with quick actions: 15 min, 1 hour, deny. Or opens the
   app and picks 15 / 30 / 60 min, 2 hours, a custom amount, or ends the block.
   They can also give time without being asked.
3. Time given is a **balance**, not a window, and it starts on its own: the
   locked phone opens the apps as soon as the keyholder gives it (the push
   wakes the app). 30 minutes given at 3 pm can be 15 at 3 pm and 15 at 5 pm.
   - **Picked apps:** Screen Time counts only the minutes spent in the blocked
     apps. No buttons. When it's used up, shields return on their own.
   - **Everything except:** Screen Time can't count those minutes, so a clock
     starts when time is given. **Lock again** stops it and saves what's left;
     **Use my time** spends the saved time later. More time while the clock
     runs makes it longer.
   To get more they ask again.

## 3. Rules

**Keys**
- Invite link carries a mode: *hold my key*, *I'll hold yours*, or *mutual*.
- Lock is disabled until someone holds your key. Locking also needs a plan (section 10); holding a key never does.
- Tightening (blocking more apps) applies instantly, even while locked.
  Opening apps up while locked (*Change apps…* in the ··· menu) is sent to the
  keyholder as a request, like asking for time: they approve or say no, and see
  only counts ("keep 2 more apps open"), never which apps. One app change can
  wait at a time; a new one replaces it. Shortening cooling-off or removing your
  keyholder still needs an ended block.

**Daily allowance**
- Optional, chosen at Lock: N minutes a day on apps you pick. Screen Time counts
  the minutes on the phone; when they're used up those apps block until midnight.
- The keyholder can set it to any size at any time (key page → Change). The
  locked person can turn it down or off, and can ask for more; the keyholder
  approves or says no.
- A change mid-day keeps the minutes already used today.
- A keyholder may resign only when the person they guard has no active block.

**Time balance**
- Picked apps: the phone counts with a `DeviceActivity` (`credit`) whose events
  mark used time as a running total for the block. The monitor extension
  re-shields when it's used up and reports to the server every 5 minutes and at
  the end (`credit_used`); the app reports anything the extension missed.
  Totals only grow, so repeats and late reports are harmless. The count runs to
  the end of each day and starts again. If the phone can't count, the apps stay
  blocked rather than open uncounted.
- Minutes used come off the streak; unused open time doesn't.
- The balance belongs to the block: it's gone when the block ends.
- Builds before 6 use `holder_unlock` / `decide_unlock` and still open a window
  straight away.

**Streak** (continuous time with a live block)
- Time spent using the balance **pauses** the clock. Those minutes are subtracted.
- *End block* by keyholder, Break Glass completion, and detected revocation
  **reset** to zero. The record is kept.
- A missed heartbeat marks the streak *unverified*, not broken. On next launch
  the app checks Screen Time authorization; if revoked, reset and tell the keyholder.
- Orphaned by a partner's Break Glass: block lifts, streak pauses with a 24 h grace.

**Break Glass**
- Cooling-off length chosen at Lock. Can be lengthened any time. Shortening is a request.
- Tap → one honest screen → confirm. Keyholder is pushed immediately.
- During the wait nothing changes on the phone. Card shows countdown + Cancel.
- Cancel keeps the streak. Completion ends the block, ends the key(s) between the
  two people, resets the streak, logs a `break_glass` event, pushes the keyholder.
- In a mutual pact, completion also ends the partner's block as *orphaned*.
- Revoking Screen Time access in iOS Settings is a separate, instant exit the app
  cannot stop. It is logged as `revoked`, resets the streak, and pushes the keyholder.

## 4. Architecture

```
iPhone (locked person)                     Supabase
┌────────────────────────────┐             ┌──────────────────────────────┐
│ Keyholder app (SwiftUI)    │──RPC/REST──▶│ Postgres: profiles, keys,    │
│  - Sign in with Apple      │◀─Realtime───│  blocks, streaks, requests,  │
│  - FamilyActivityPicker    │             │  events, notifications       │
│  - ManagedSettingsStore    │             │  (all writes via SQL RPCs)   │
│  - reconcile(block)        │             │                              │
│                            │             │ pg_cron: cron_tick() 1/min   │
│ Extensions (same App Group)│             │  - complete due Break Glass  │
│  - DeviceActivityMonitor:  │──device-──▶ │  - settle streak pauses      │
│    re-shield when unlock   │  event fn   │  - flag missed heartbeats    │
│    ends; lift on BG done   │             │                              │
│  - ShieldConfiguration:    │             │ Edge fns:                    │
│    "Blocked. Ask Sarah."   │             │  - device-event (secret auth)│
│  - ShieldAction: request   │             │  - send-push (APNs, webhook  │
│    unlock from the shield  │             │    on notifications insert)  │
└────────────────────────────┘             └──────────────┬───────────────┘
                                                          │ APNs
iPhone (keyholder) ◀──────────────────────────────────────┘
  push with actions: Approve 15m / Approve 1h / Deny
```

**Device enforcement (iOS Screen Time API)**
- `AuthorizationCenter.requestAuthorization(for: .individual)` once.
- Lock: `store.shield.applications`, `store.shield.applicationCategories`,
  `store.application.denyAppRemoval = true`. Selection persisted in the App Group.
- Temporary unlock: clear shields, start a `DeviceActivity` schedule ending at
  `unlock_until`. The monitor extension's `intervalDidEnd` re-applies shields even
  if the app is dead. iOS wants schedules of at least 15 min, so a shorter balance
  starts its schedule in the past so it still ends on time (padded only if iOS refuses).
- Break Glass: same mechanism with a schedule ending at `break_glass_ends_at`;
  `intervalDidEnd` clears everything. Server cron completes it independently.
- Heartbeat: on foreground, on background refresh, and from the monitor extension,
  posted to `device-event` with a per-device secret (extensions have no user JWT).
- Revocation check: `authorizationStatus != .approved` while a block is active →
  `report_revocation()`.

**Server is the source of truth.** The phone reconciles its shields to the
server's `blocks` row on every launch, push, realtime change, and extension callback.

## 5. Data model

| Table | Purpose |
| --- | --- |
| `profiles` | id = auth user, display name. Auto-created on sign-up |
| `devices` | APNs token + `device_secret` used by extensions |
| `invites` | code, inviter, mode, expiry, accepted_by |
| `keys` | holder_id → locked_id, status. Unique active key per locked_id |
| `blocks` | one active per user: cooling_off_hours, app/category counts, unlock_until, break_glass_ends_at, heartbeat, verified |
| `streaks` | per user: started_at, paused_seconds, pause window, best_seconds, grace_until |
| `unlock_requests` | requester, holder, requested/approved minutes, decision |
| `events` | append-only history (lock, request, approve, break_glass_*, revoked, …) |
| `notifications` | outbox; insert → webhook → `send-push` |
| `entitlements`, `billing_events`, `analytics_events`, `app_config` | billing, see section 10 |

All client writes go through `security definer` RPCs so invariants hold:
`create_invite`, `get_invite`, `accept_invite`, `start_block`, `request_unlock`, `decide_unlock`,
`holder_unlock` (keyholder gives time unasked, e.g. to cut a Break Glass wait short),
`give_credit`, `use_credit`, `stop_credit`, `report_credit_used` (the time balance, migrations 0012–0013),
`start_break_glass`, `cancel_break_glass`, `complete_break_glass`, `report_revocation`, `end_key`,
`lengthen_cooling_off`, `heartbeat`, `register_device`, `update_display_name`, `me_snapshot`,
`log_event`, `pact_cta_event` (section 10),
plus `device_event`, `apply_billing_event`, `apply_billing_snapshot` (service role) and `cron_tick`.

## 6. Screens

1. **Sign in** — Sign in with Apple.
2. **Permission** — explain Screen Time access, request it. Skippable for keyholder-only users.
3. **Home** — your card (status, streak, record, Lock / Request / Break Glass) and
   a "Keys you hold" list, each with streak, record, pending request, break-glass countdown.
4. **Lock flow** — pick apps (Apple's picker) → choose cooling-off → confirm.
5. **Request unlock** sheet — 15 / 30 / 60 min, 2 hours, custom.
6. **Decide** sheet (keyholder) — 15 / 30 / 60 min, 2 hours, custom, end block, deny.
7. **Break Glass** — warning screen; countdown with Cancel while pending.
8. **Invite** — choose mode, share link / code. **Accept** — paste code.
9. **Settings** — name, cooling-off (lengthen only), resign a key, sign out.

## 7. Build order

1. Supabase schema + RPCs + RLS (this repo: `supabase/migrations/0001_init.sql`). Tested locally against Postgres 16.
2. Edge functions `device-event` and `send-push`.
3. iOS project via XcodeGen (`ios/project.yml`): app + 3 extensions + shared code.
4. Sign in, invite, accept, home.
5. Lock flow + shields + monitor extension.
6. Requests + decisions + realtime + push.
7. Break Glass + cron completion.
8. Heartbeat + revocation.
9. TestFlight with two phones.

## 8. Things that need a human

- Apply for the **Family Controls (distribution)** entitlement in the Apple
  developer portal on day one. Development builds work without it, App Store does not.
- Create an **APNs key** (.p8) and put key id / team id / key contents in the
  Supabase function secrets.
- Configure **Sign in with Apple** in Supabase Auth.
- Add a **Database Webhook** on `notifications` insert → `send-push`.
- Enable **pg_cron** and schedule `cron_tick()` every minute (in the migration, needs the extension enabled on the project).

## 9. Not in v1

Websites, multiple keyholders, key transfer, standing auto-approve rules, shared
pact streak, escalating cooling-off, Android.

## 10. Monetization

This section is the single source of truth for billing. Code and tests follow it.

**Who pays**
- **Holding a key is always free.** A keyholder never sees a paywall. No
  keyholder-side action (receiving, approving, denying, giving time, changing an
  allowance, ending a block, resigning) checks entitlement, on the phone or on
  the server. CI asserts that the keyholder RPCs never mention it.
- **Locking your own apps needs an entitlement:** a trial, a paid subscription,
  or the lifetime purchase.
- **Entitlement is per user.** There is no pact billing. A mutual pact is two
  one-way keys, so each person's plan is checked only when *they* start or
  tighten *their own* lock. One partner's plan ending never changes what the
  other can do, as keyholder or as locked person.

**When the trial starts**
- Sign-in, pairing and choosing apps are free. The paywall appears when a paired
  person taps the final Lock button without an entitlement.
- The 7-day trial is the store's introductory offer on both subscriptions, so it
  starts at that first lock, once per Apple ID. Lifetime has no trial.

**What needs an entitlement** (server-enforced, in the RPC itself)

| Action | RPC | Rule |
| --- | --- | --- |
| Start a lock | `start_block` | Refused without entitlement |
| Block more apps while locked | `update_block_apps` | Refused only when the change is stricter. Applying an opening the keyholder approved always works |
| Lengthen the Break Glass wait | `lengthen_cooling_off` | Refused |
| Turn your own allowance down or off | `set_block_allowance` | Refused only when lowering |

Everything else is free for everyone, entitled or not: asking for time, asking
for an app change or more allowance, using given time, Break Glass, heartbeats,
revocation reports, and every keyholder action.

**Lapse policy** (`app_config.lapse_policy`, default and only value `keep_running`)
- When entitlement ends, a lock that is already running **keeps running**. It
  ends the way any lock ends: the keyholder ends it, Break Glass completes,
  Screen Time access is revoked, or it is orphaned. There are no scheduled locks.
- The person cannot start a new lock or make the running one stricter until
  they have a plan again. The app says so plainly, once, without urgency.
- A lock never drops because of billing. Nothing in cron, the webhook or the app
  ends a block for a billing reason.
- Consequence, accepted: someone can start a trial, lock, cancel, and stay
  locked for as long as their keyholder keeps the key.
- Orphan grace is unchanged: after a partner's Break Glass you have 24 h to
  re-lock and keep your streak. Re-locking needs an entitlement like any lock,
  so a lapsed person keeps the streak only by renewing inside those 24 h.

**Rollout switch** (`app_config.enforce_entitlements`, default `false`)
- While `false` the server lets everyone lock, so the migration can go live
  before the paywall build. Set it to `true` at launch:
  `update app_config set value = 'true' where key = 'enforce_entitlements';`

**Products** (created in App Store Connect; ids are placeholders)

| | Set A (launch, offering `default`) | Set B (offering `set_b`) |
| --- | --- | --- |
| Monthly, 7-day trial | `keyholder.plus.monthly.a` $1.99 | `keyholder.plus.monthly.b` $3.99 |
| Annual, 7-day trial | `keyholder.plus.annual.a` $19.99 | `keyholder.plus.annual.b` $24.99 |
| Lifetime, non-consumable | `keyholder.lifetime.a` $39 (nearest price point) | `keyholder.lifetime.b` $59.99 |

- All four subscriptions are in one group, **Keyholder+**. Every product unlocks
  the one RevenueCat entitlement, `plus`.
- The app never names a product or a price. It shows whatever the current
  RevenueCat offering contains, with the store's localized price strings, and
  computes "save X%" as `1 − annual / (12 × monthly)` from live prices. Changing
  which offering is current, or running an experiment, needs no app update.
- Paywall: annual emphasized, monthly secondary, lifetime a quiet line. Price,
  period, trial length, auto-renew terms, Restore Purchases, Terms and Privacy
  are always visible. No countdowns, no urgency, no guilt.

**Server**
- RevenueCat is the billing provider. Its app user id is the Supabase auth user
  id, set at sign-in and cleared at sign-out, so purchases never attach to an
  anonymous id. Events for ids that are not a Keyholder user are logged and ignored.
- `entitlements` (one row per user): `status` (`none`, `trialing`, `active`,
  `lifetime`, `expired`, `billing_issue`), `product_id`, `expires_at`,
  `original_transaction_id`, `environment`, `will_renew`, `last_event_at`,
  `updated_at`. A user reads only their own row; only the service role writes.
- A user may lock when the row is `lifetime`, or `trialing` / `active` /
  `billing_issue` with `expires_at` in the future. The date is checked on every
  call, so a missed expiration event cannot grant access.
- `revenuecat-webhook` (edge function) checks the shared secret and hands each
  event to `apply_billing_event` (SQL). Rules: an event id is applied once;
  an event older than the last one applied is recorded but not applied; lifetime
  is never downgraded by a subscription event, only by its own refund; a
  transfer moves the row to the new user.
- `billing-sync` (edge function, user JWT) reads the caller's current state from
  RevenueCat and writes it, so a purchase unlocks at once instead of waiting for
  the webhook. It is also the repair path for any event the rules above drop.
- Sandbox and production events are both honoured (App Review and TestFlight
  buy in sandbox); `environment` records which.
- `billing_events` keeps every event received. `analytics_events` holds
  `paywall_viewed`, `trial_started`, `subscribed`, `restore`,
  `keyholder_cta_shown / tapped / dismissed`. Neither is readable by clients,
  and billing never writes to `events`, which keyholders can read.

**Keyholder → pact card**
- After a keyholder has approved a request, and while nobody holds their own
  key, Home shows one card: "Want a pact? Lock your own apps and *Sarah* holds
  your key." Dismiss hides it for good; so does tapping it.
- Tapping opens the normal invite, preset to *hold my key*. From there it is the
  ordinary path: pair, pick apps, Lock, paywall. No new pairing mechanics.
- State lives on the server (`pact_cta`: shown, tapped, dismissed), so it
  survives a reinstall.

**Not built**
- Any lapse policy other than `keep_running`. Family Sharing of the plan.
  Promo codes and offer codes. Win-back offers. A one-tap "ask this friend to
  hold my key".
