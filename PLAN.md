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
| Stat | One on the home page: current streak (live, "3d 14h") and personal record. Individual, never shared |
| Statistics page | "Your time" (tap the streak on the home page, or Settings): by day, week or month, the time used in the blocked apps (allowance and given time), requests and answers, and the whole phone's screen time, with what it amounts to over a week or month ("3 whole days", "1 hour in 5 you were awake", counting 8 h of sleep a night; "48 whole days a year" from 7 finished days of a month) and a picture of it. Compared with the same stretch of the week or month before ("less than last week at this point"), never scored and never called "time saved". Only for the person themselves: the keyholder's "This week" is unchanged. Requests and given time are read from the server; the allowance is written down day by day on the phone only, from the first version with the page (`AllowanceLog`); the whole phone's screen time is drawn by iOS in `KeyholderReport` and never reaches the app. iOS takes seconds to bring a report up, so one report draws seven days (two weeks, two months) side by side and the page slides along it |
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
- Lock is disabled until someone holds your key.
- Tightening (blocking more apps) applies instantly, even while locked.
  Opening apps up while locked (*Change apps…* in the ··· menu) is sent to the
  keyholder as a request, like asking for time: they approve or say no, and see
  only counts ("keep 2 more apps open"), never which apps. One app change can
  wait at a time; a new one replaces it. Shortening cooling-off or removing your
  keyholder still needs an ended block.

**Daily allowance**
- Optional, chosen at Lock: N minutes a day. Screen Time counts the minutes on
  the phone; when they're used up the apps block until midnight.
- **Picked apps:** it covers every blocked app, shared between them, with
  nothing to choose. An app blocked later joins it at once (the phone keeps
  what Screen Time counts in step with the blocked apps, keeping the minutes
  used today). The allowance is spent first: given time waits, uncounted, and
  takes over when today's allowance is used up.
- **Everything except:** Screen Time can't be handed "everything" to count, so
  the allowance covers apps picked for it (Daily allowance → Apps it covers).
- It belongs to the locked person. They can turn it down or off alone, and can
  ask for more (tap the allowance on the home screen, or Settings → Daily
  allowance, then Change your allowance). The keyholder can't change it: they
  approve what's asked or say no (migration 0031). A week with more on any day
  says in red that it's a request, and its button says Ask instead of Save.
- A change mid-day keeps the minutes already used today.
- It can differ by day: the same every day, one amount for weekdays and one for
  the weekend, or each day by itself (`blocks.allowance_days`, Monday first;
  empty when every day is alike). The same rule holds day by day: the locked
  person lowers any day alone and asks for anything bigger. The locked phone picks today's amount by its own calendar, at midnight
  or the next time the app or the monitor extension wakes.
- A keyholder may resign only when the person they guard has no active block.

**Focus times** (migration 0021)
- Settings → Your block → Focus times. The person's own, kept on their profile
  for every lock, locked or not: on/off, moments of the day in one tap
  (morning 8–12, afternoon 13–18, evening 19–22, night 22–7, every day) or
  their own hours and days, up to six, each at least 15 minutes. Free to
  change or turn off at any time, without the keyholder.
- During one, every blocked app stays shut, allowance and given time
  included. Nothing opens: not "Use my time", not the locked-app page. The
  keyholder can still end the block and the emergency unlock still runs.
- Time given during a focus time starts when it ends ("Your apps open at
  12:00, after your focus time."). A running everything-except clock pauses
  through any focus time it crosses (`_focus_shift`); saving focus times
  recomputes it, so turning them off can't add open time.
- The phone enforces it by the trusted clock: the monitor is woken at each
  start and end by a daily 15-minute interval per boundary minute
  (`focus.HHMM`), and every reconcile or repair re-judges it.
- The keyholder sees "In a focus time · until 12:00" (`focus_until` in the
  snapshot), not the schedule itself.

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
- A missed heartbeat (12 hours without one) marks the streak *unverified*, not
  broken. The keyholder sees that on the key's page; no notification is sent.
  On next launch the app checks Screen Time authorization; if revoked, reset
  and tell the keyholder.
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
- Deleting Keyholder is the same kind of exit unless "Also stop deleting apps" was
  switched on at Lock. Apple can stop deletion only for every app on the phone at
  once, so it is off by default. With it off, deleting Keyholder lifts the shields;
  the server learns it from Apple (a push answered 410 Unregistered, with a silent
  probe every 6 hours for a quiet locked phone), ends the lock as `revoked`, resets
  the streak and pushes the keyholder.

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
- Lock: `store.shield.applications`, `store.shield.applicationCategories`.
  `store.application.denyAppRemoval = true` only if "Also stop deleting apps" was
  chosen at Lock (it covers every app on the phone). Selection persisted in the
  App Group.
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

All client writes go through `security definer` RPCs so invariants hold:
`create_invite`, `get_invite`, `accept_invite`, `start_block`, `request_unlock`, `decide_unlock`,
`holder_unlock` (keyholder gives time unasked, e.g. to cut a Break Glass wait short),
`give_credit`, `use_credit`, `stop_credit`, `report_credit_used` (the time balance, migrations 0012–0013),
`start_break_glass`, `cancel_break_glass`, `complete_break_glass`, `report_revocation`, `end_key`,
`lengthen_cooling_off`, `heartbeat`, `register_device`, `update_display_name`, `me_snapshot`,
plus `device_event` (service role) and `cron_tick`.

## 6. Screens

1. **Sign in** — Sign in with Apple.
2. **Permission** — explain Screen Time access, request it. Skippable for keyholder-only users.
3. **Home** — title for your state, then **every request waiting for your answer**
   (time, allowance, app changes) as cards with their answer buttons. Requests are
   answered here and nowhere else. Below: your allowance bar, the one main action
   (Lock / Ask for time / Use my time / Lock again), keys in your hand, how long
   you've been locked, and the emergency unlock sign.
4. **Keys in your hand** (key icon in the header) — one card per held key, status
   only, plus Invite someone / Enter a code.
5. **Profile** (a held key) — their block, what's left of the time given with
   Give time beside it, this week's history, Stop holding, End their block. The ⋯
   menu has Give time, Rename and Stop holding. Their daily allowance is on the
   card in Keys in your hand.
6. **Lock flow** — how to lock → apps (Apple's picker) → daily allowance → emergency
   unlock wait → confirm.
7. **Request unlock** sheet — 15 / 30 / 60 min, 2 hours, custom.
8. **Decide** sheet (keyholder, "Other" on a request card or Give time) — 15 / 30 /
   60 min, 2 hours, custom, end block, deny.
9. **Emergency unlock** (called Break Glass in the code and database) — warning
   screen; countdown with Cancel while pending.
10. **Invite** — choose mode, send one link: `https://<site>/invite/CODE` opens the
    app, or the site's invite page for someone without it (see README § 5).
    **Accept** — opened by the link, or type the code.
11. **Settings** (gear icon in the header) — your block (choose your apps, daily
    allowance), name, Screen Time access, emergency unlock wait (lengthen only),
    your keyholder, keys in your hand, sign out, diagnostics.

The look is "night pixel": flat night colours, Instrument Serif italic titles,
DM Sans text, pixel-art icons and bear. Tokens live in `ios/Keyholder/Views/Theme.swift`.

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

## 8b. Release rules (added for the App Store)

- **Who pays.** Holding a key is always free. Locking your own phone needs
  **Keyholder Plus**: the RevenueCat entitlement `plus`, from
  `keyholder.plus.monthly.a` ($1.99 a month), `keyholder.plus.annual.a`
  ($19.99 a year) or `keyholder.lifetime.a` ($49.99 once); in euros 1,99 €,
  19,99 € and 49,99 €, set by hand. Prices and any free
  trial come from the App Store through RevenueCat's current offering; the app
  hard-codes none. In a mutual pact both lock, so both need it.
- **What it gates.** Without access: `start_block`, and making a running block
  stricter: `update_block_apps` adding apps or keeping fewer open,
  `lengthen_cooling_off`, and lowering the allowance
  (`set_block_allowance_days`, which `set_block_allowance` calls). Loosening,
  asking for time, ending, emergency unlock and everything a keyholder does are
  never gated.
- **When it ends while locked (migration 0023).** The lock keeps its rules and
  can still be loosened or ended, but it no longer runs for free: cron_tick
  starts the emergency unlock wait the person chose (12 to 72 hours, marked
  `blocks.plus_ended_wait`) and tells both sides. Access coming back stops it
  at once (triggers on `entitlements` and `access_grants`); without access it
  can't be cancelled. When it runs out, only that lock ends (`plus_ended`):
  keys stay and a pact partner stays locked. It is never a quicker way out than
  an emergency unlock. Home shows the countdown with Renew.
- **Who has access.** `_has_access`: billing not enforced, or a live `plus`
  entitlement (trial, active, or a billing issue within the store's grace
  period, until `expires_at`; lifetime never expires), or an unexpired
  `access_grants` row (testers, the App Review demo). A refund ends it at once.
- **The server decides.** RevenueCat is the source of truth and the RevenueCat
  app user id is the Supabase user id. Its webhook (`revenuecat-webhook`,
  Authorization header checked in constant time) feeds `apply_billing_event`,
  which stores every event id once in `billing_events`, ignores duplicates and
  events older than the last one applied, and moves access on `TRANSFER`.
  After a purchase or restore the app calls `billing-sync`, which reads the
  person from RevenueCat's REST API into `apply_billing_snapshot`, so access
  opens at once. The app only reads `me_snapshot().access`. One switch:
  `app_settings.billing_enforced` (false until submission for review).
- **Where it's sold.** Only at the last step of the lock flow: tapping Lock
  without access shows the paywall (plans, price and period, trial terms when
  eligible, auto-renew terms, Restore purchases, Terms and Privacy, Close), and
  locking carries on once the purchase or restore goes through. The only other
  place is Renew, shown while a lock is ending because Plus ended (Home, the
  emergency unlock sheet, and Settings › Account). Settings › Account ›
  Keyholder Plus shows the plan, Restore purchases and Manage subscription.
- **Not in 1.0.** Analytics events, the "Want a pact?" card (`pact_cta`) and
  the Set B price experiment from the monetization branch.
- **First run.** A welcome in nine short beats that follow the bear sideways
  across the night sky (one headline, one line and a small scene each; Next,
  swipe or Skip), then sign up, then a tour of the real screens. Someone
  arriving by invite link skips the welcome. With Reduce Motion on, the beats
  are stills that cross-fade, unless the person has let the scenes move in
  Keyholder (a note on Home, then Settings › Animations).
- **Permissions when they matter.** Screen Time is asked in the lock flow;
  notifications once there is someone to hear from.
- **Account.** Settings › Account: Keyholder Plus, download my data, delete
  account. Deletion is refused while locked; people whose key you hold are
  released and told. Signing out or deleting also logs out of RevenueCat.
- **One phone, one block owner.** A block started by one account is not lifted
  by signing in as another. The emergency unlock wait is measured on a clock
  the Settings app can't move, or confirmed by the server.
- **A key that has ended opens nothing.** A former keyholder no longer sees the
  person's blocks, streak or history.
- **Switching keyholders.** The key passes to someone new while the lock, the
  streak, the allowance and given time stay as they are (migration 0028).
  Locked, the keyholder has to agree, or stops holding it; then the locked
  person sends an invite, and the key moves when it's accepted. Until then the
  keyholder has it. A no changes nothing, and no answer in 24 hours ends the
  request: there is no switch by waiting. The way out without the keyholder is
  the emergency unlock. Cancelling that unlock doesn't undo a key handed back: it
  stays handed back, with the same deadline (migration 0030). The old keyholder
  never sees who is next, and the new
  one never sees who was before, or any earlier request. Not locked, nobody has
  to agree, and locking drops an invite still out.

## 9. Not in v1

Multiple keyholders, lending a key for a few days, standing auto-approve rules, shared
pact streak, escalating cooling-off, Android.
