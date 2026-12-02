-- Monetization scenario (PLAN.md section 10). Runs after test_scenario.sql in
-- the same database, with its own users. Runs as a superuser; auth.uid() is
-- driven by a session setting so we can "be" different users.
\set ON_ERROR_STOP on
\set QUIET on
\pset tuples_only on
\pset format unaligned

create or replace function pg_temp.as_user(u uuid) returns void language sql as $$
  select set_config('request.jwt.claim.sub', u::text, false)
$$;
create or replace function pg_temp.as_nobody() returns void language sql as $$
  select set_config('request.jwt.claim.sub', '', false)
$$;
create or replace function pg_temp.ok(cond boolean, msg text) returns text language plpgsql as $$
begin
  if cond is distinct from true then raise exception 'ASSERTION FAILED: %', msg; end if;
  return 'ok: ' || msg;
end $$;
create or replace function pg_temp.assert_raises(sql text, expected text) returns text language plpgsql as $$
begin
  begin
    execute sql;
  exception when others then
    if position(expected in sqlerrm) = 0 then
      raise exception 'expected error containing "%" but got "%"', expected, sqlerrm;
    end if;
    return 'ok: raises "' || expected || '"';
  end;
  raise exception 'expected error containing "%" but statement succeeded: %', expected, sql;
end $$;
-- A store event, as the webhook function would hand it over.
create or replace function pg_temp.ev(
  p_id text, p_type text, p_user uuid, p_at timestamptz, p_product text default null,
  p_expires timestamptz default null, p_period text default 'NORMAL', p_cancel text default null,
  p_from uuid default null)
returns text language sql as $$
  select public.apply_billing_event(p_id, p_type, p_user, p_at, p_product, p_expires, p_period,
                                    'SANDBOX', 'otx-' || p_user, p_cancel, p_from) ->> 'reason'
$$;
create or replace function pg_temp.status(u uuid) returns text language sql as $$
  select status::text from public.entitlements where user_id = u
$$;

\set ana 'aaaaaaaa-0000-0000-0000-000000000001'
\set ben 'aaaaaaaa-0000-0000-0000-000000000002'
\set cy  'aaaaaaaa-0000-0000-0000-000000000003'
\set dee 'aaaaaaaa-0000-0000-0000-000000000004'
\set eve 'aaaaaaaa-0000-0000-0000-000000000005'
\set ghost 'aaaaaaaa-0000-0000-0000-00000000dead'
\set annual 'keyholder.plus.annual.a'
\set lifetime 'keyholder.lifetime.a'

insert into auth.users (id, raw_user_meta_data) values
  (:'ana', '{"full_name":"Ana"}'), (:'ben', '{"full_name":"Ben"}'), (:'cy', '{"full_name":"Cy"}'),
  (:'dee', '{"full_name":"Dee"}'), (:'eve', '{"full_name":"Eve"}');

select now() as t \gset

-- Ana and Ben hold each other's keys: one user in both roles, two one-way keys.
select pg_temp.as_user(:'ana');
select public.create_invite('mutual') as pact \gset
select pg_temp.as_user(:'ben');
select count(*) from public.accept_invite(:'pact');

-- The rollout switch --------------------------------------------------------------
select pg_temp.as_user(:'ana');
select pg_temp.ok((select (public.me_snapshot() -> 'entitlement' ->> 'can_start_lock')::boolean), 'switch off: anyone may lock');
select pg_temp.ok((select public.me_snapshot() -> 'entitlement' ->> 'status') = 'none', 'no plan reads as none');
update public.app_config set value = 'true' where key = 'enforce_entitlements';
select pg_temp.assert_raises($$update public.app_config set value = 'end_block' where key = 'lapse_policy'$$, 'app_config_lapse_policy');
select pg_temp.ok((select public.me_snapshot() -> 'entitlement' ->> 'lapse_policy') = 'keep_running', 'lapse policy is keep_running');

-- No entitlement, no lock ------------------------------------------------------------
select pg_temp.ok(not (select (public.me_snapshot() -> 'entitlement' ->> 'can_start_lock')::boolean), 'switch on: no plan cannot lock');
select pg_temp.assert_raises('select public.start_block(24, 3, 1)', 'needs_entitlement');
select pg_temp.assert_raises($$select public.start_block(24, 0, 0, 'all_except', 4)$$, 'needs_entitlement');
select pg_temp.ok((select count(*) from public.blocks where user_id = :'ana') = 0, 'no block was created');

-- Trial start, then the same event again -----------------------------------------------
select pg_temp.ok(pg_temp.ev('e1', 'INITIAL_PURCHASE', :'ana', :'t'::timestamptz - interval '3 hours', :'annual',
                             :'t'::timestamptz + interval '7 days', 'TRIAL') = 'trialing', 'trial starts');
select pg_temp.ok(pg_temp.ev('e1', 'INITIAL_PURCHASE', :'ana', :'t'::timestamptz - interval '3 hours', :'annual',
                             :'t'::timestamptz + interval '7 days', 'TRIAL') = 'duplicate', 'a repeated event is a no-op');
select pg_temp.ok((select count(*) from public.billing_events where event_id = 'e1') = 1, 'recorded once');
select pg_temp.ok((select count(*) from public.analytics_events where user_id = :'ana' and name = 'trial_started') = 1, 'trial_started logged once');
select pg_temp.ok((select environment = 'sandbox' and original_transaction_id is not null and will_renew
                     from public.entitlements where user_id = :'ana'), 'environment and transaction kept');
select id as ana_block from public.start_block(24, 3, 1) \gset
select pg_temp.ok((select status = 'active' from public.blocks where id = :'ana_block'), 'on trial: lock starts');

-- Holding a key is free: Ben has no plan and does everything a keyholder does ------------
select id as ask1 from public.request_unlock(30) \gset
select pg_temp.as_user(:'ben');
select pg_temp.ok(pg_temp.status(:'ben') is null, 'ben has no entitlement row');
select pg_temp.ok((select status = 'approved' from public.decide_unlock(:'ask1', 'approved_timed', 30)), 'no plan: approves a request');
select pg_temp.ok((select credit_seconds >= 0 from public.give_credit(:'ana', 15)), 'no plan: gives time unasked');
select pg_temp.ok((select allowance_minutes = 20 from public.holder_set_allowance(:'ana', 20)), 'no plan: sets the allowance');
select pg_temp.as_user(:'ana');
select id as ask2 from public.request_unlock(15) \gset
select pg_temp.as_user(:'ben');
select pg_temp.ok((select status = 'denied' from public.decide_unlock(:'ask2', 'denied')), 'no plan: denies a request');
select pg_temp.assert_raises('select public.start_block(24, 2, 0)', 'needs_entitlement');

-- With a plan the lock can be made stricter -----------------------------------------------
select pg_temp.as_user(:'ana');
select pg_temp.ok((select app_count = 5 from public.update_block_apps(5, 1, 0)), 'on trial: blocks more apps');
select pg_temp.ok((select cooling_off_hours = 48 from public.lengthen_cooling_off(48)), 'on trial: lengthens the wait');
select pg_temp.ok((select allowance_minutes = 15 from public.set_block_allowance(15)), 'on trial: lowers the allowance');

-- Lapse: the running lock stays, nothing new or stricter ------------------------------------
select pg_temp.ok(pg_temp.ev('e2', 'EXPIRATION', :'ana', :'t'::timestamptz - interval '1 hour', :'annual',
                             :'t'::timestamptz - interval '1 hour') = 'expired', 'trial expires');
select pg_temp.ok((select public.me_snapshot() -> 'entitlement' ->> 'status') = 'expired', 'snapshot says expired');
select pg_temp.ok(not (select (public.me_snapshot() -> 'entitlement' ->> 'can_start_lock')::boolean), 'expired: cannot start a lock');
select pg_temp.ok((select count(*) from public.analytics_events where user_id = :'ana' and name = 'entitlement_lapsed') = 1, 'lapse logged');
select public.cron_tick();
select pg_temp.ok((select status = 'active' and ended_at is null from public.blocks where id = :'ana_block'), 'expired: the running lock persists');
select pg_temp.ok((public.me_snapshot() -> 'block' ->> 'id') = :'ana_block', 'expired: snapshot still shows the lock');
select pg_temp.assert_raises('select public.update_block_apps(6, 1, 0)', 'needs_entitlement');
select pg_temp.assert_raises('select public.lengthen_cooling_off(72)', 'needs_entitlement');
select pg_temp.assert_raises('select public.set_block_allowance(0)', 'needs_entitlement');
select pg_temp.ok((select app_count = 5 and cooling_off_hours = 48 and allowance_minutes = 15
                     from public.blocks where id = :'ana_block'), 'refused changes left nothing behind');
-- Everything that is not "stricter" still works.
select pg_temp.ok((select app_count = 4 from public.update_block_apps(4, 1, 0)), 'expired: an approved opening still applies');
select public.heartbeat(true, true);
select id as ask3 from public.request_unlock(20) \gset
select pg_temp.ok((select status = 'pending' from public.request_allowance(45)), 'expired: can ask for more allowance');
select pg_temp.ok((select break_glass_ends_at is not null from public.start_break_glass()), 'expired: Break Glass still works');
select pg_temp.ok((select break_glass_ends_at is null from public.cancel_break_glass()), 'expired: Break Glass can be cancelled');
select pg_temp.as_user(:'ben');
select pg_temp.ok((select status = 'approved' from public.decide_unlock(:'ask3', 'approved_timed', 20)), 'keyholder still approves a lapsed person');
select pg_temp.ok((select count(*) from public.events where user_id = :'ana' and type ilike any (array['%entitle%', '%billing%', '%lapse%'])) = 0,
  'billing writes nothing the keyholder can read');

-- Late and out-of-order events ----------------------------------------------------------------
select pg_temp.ok(pg_temp.ev('e3', 'RENEWAL', :'ana', :'t'::timestamptz - interval '2 hours', :'annual',
                             :'t'::timestamptz + interval '1 year') = 'stale', 'an older event arriving late is not applied');
select pg_temp.ok(pg_temp.status(:'ana') = 'expired', 'state unchanged by the late event');
select pg_temp.ok((select not applied and note = 'stale' from public.billing_events where event_id = 'e3'), 'late event is on record');
select pg_temp.ok(pg_temp.ev('e2', 'EXPIRATION', :'ana', :'t'::timestamptz - interval '1 hour') = 'duplicate', 'duplicate expiration is harmless');
select pg_temp.ok(pg_temp.ev('e4', 'TEST', :'ana', :'t'::timestamptz) = 'ignored type', 'unknown event types are ignored');
select pg_temp.ok(pg_temp.ev('e5', 'RENEWAL', :'ghost', :'t'::timestamptz, :'annual', :'t'::timestamptz + interval '1 year') = 'unknown user',
  'an id that is not a user is ignored');
select pg_temp.ok((select count(*) from public.entitlements where user_id = :'ghost') = 0, 'and creates no row');
-- Auto-renew turned off, delivered before the purchase it belongs to.
select pg_temp.ok(pg_temp.ev('c2', 'CANCELLATION', :'cy', :'t'::timestamptz - interval '10 minutes', :'annual',
                             :'t'::timestamptz + interval '6 days', 'TRIAL', 'UNSUBSCRIBE') = 'trialing', 'cancellation first still grants the paid period');
select pg_temp.ok(pg_temp.ev('c1', 'INITIAL_PURCHASE', :'cy', :'t'::timestamptz - interval '20 minutes', :'annual',
                             :'t'::timestamptz + interval '6 days', 'TRIAL') = 'stale', 'then the purchase is the late one');
select pg_temp.ok((select status = 'trialing' and not will_renew from public.entitlements where user_id = :'cy'), 'cancelled trial runs to its end');
select pg_temp.ok(public._can_lock(:'cy') and not public._can_lock(:'cy', :'t'::timestamptz + interval '7 days'),
  'the date ends access even if no expiration event ever arrives');

-- Ben ends the lapsed lock; Ana cannot start another until she has a plan ------------------------
select pg_temp.as_user(:'ben');
select count(*) from public.holder_unlock(:'ana', 'approved_end');
select pg_temp.as_user(:'ana');
select pg_temp.ok((select status = 'ended' and ended_reason = 'holder_ended' from public.blocks where id = :'ana_block'), 'only the keyholder ended it');
select pg_temp.assert_raises('select public.start_block(24, 3, 1)', 'needs_entitlement');
select pg_temp.ok(pg_temp.ev('e6', 'INITIAL_PURCHASE', :'ana', :'t'::timestamptz - interval '30 minutes', :'annual',
                             :'t'::timestamptz + interval '1 year') = 'active', 'subscribes');
select pg_temp.ok((select count(*) from public.analytics_events where user_id = :'ana' and name = 'subscribed') = 1, 'subscribed logged');
select pg_temp.ok(pg_temp.ev('e7', 'RENEWAL', :'ana', :'t'::timestamptz - interval '20 minutes', :'annual',
                             :'t'::timestamptz + interval '2 years') = 'active', 'renews');
select pg_temp.ok((select count(*) from public.analytics_events where user_id = :'ana' and name = 'subscribed') = 1, 'a renewal is not a new subscription');
select id as ana_block2 from public.start_block(24, 3, 1) \gset

-- A partner's lapse changes nothing for the other partner -----------------------------------------
select pg_temp.ok(pg_temp.ev('b1', 'INITIAL_PURCHASE', :'ben', :'t'::timestamptz - interval '3 hours', :'annual',
                             :'t'::timestamptz + interval '7 days', 'TRIAL') = 'trialing', 'ben starts a trial');
select pg_temp.as_user(:'ben');
select id as ben_block from public.start_block(24, 2, 0) \gset
select pg_temp.ok(pg_temp.ev('b2', 'EXPIRATION', :'ben', :'t'::timestamptz - interval '1 hour', :'annual') = 'expired', 'ben lapses');
select pg_temp.ok((select count(*) from public.blocks where id in (:'ana_block2', :'ben_block') and status = 'active') = 2, 'both locks stay on');
select pg_temp.as_user(:'ana');
select pg_temp.ok((select (public.me_snapshot() -> 'entitlement' ->> 'can_start_lock')::boolean), 'ana is still entitled');
select pg_temp.ok((select app_count = 6 from public.update_block_apps(6, 1, 0)), 'ana can still tighten her own lock');
select id as ask4 from public.request_unlock(15) \gset
select pg_temp.as_user(:'ben');
select pg_temp.ok((select status = 'approved' from public.decide_unlock(:'ask4', 'approved_timed', 15)), 'lapsed ben still approves ana');
select id as ask5 from public.request_unlock(15) \gset
select pg_temp.assert_raises('select public.update_block_apps(3, 0, 0)', 'needs_entitlement');
select pg_temp.as_user(:'ana');
select pg_temp.ok((select status = 'approved' from public.decide_unlock(:'ask5', 'approved_timed', 15)), 'ana still approves lapsed ben');
select pg_temp.ok((select count(*) from public.blocks where id in (:'ana_block2', :'ben_block') and status = 'active') = 2, 'both locks still on');

-- Billing issue: access through the store's grace period, then none ----------------------------------
select pg_temp.ok(pg_temp.ev('e8', 'BILLING_ISSUE', :'ana', :'t'::timestamptz - interval '10 minutes', :'annual',
                             :'t'::timestamptz + interval '3 days') = 'billing_issue', 'billing issue');
select pg_temp.ok(public._can_lock(:'ana') and not public._can_lock(:'ana', :'t'::timestamptz + interval '4 days'),
  'billing issue: locks until the grace period ends');
select pg_temp.ok(pg_temp.ev('e9', 'RENEWAL', :'ana', :'t'::timestamptz - interval '5 minutes', :'annual',
                             :'t'::timestamptz + interval '1 year') = 'active', 'payment recovers');

-- Lifetime never expires --------------------------------------------------------------------------
select pg_temp.ok(pg_temp.ev('d1', 'RENEWAL', :'dee', :'t'::timestamptz - interval '1 hour', :'annual',
                             :'t'::timestamptz + interval '1 month') = 'active', 'dee has a subscription');
select pg_temp.ok(pg_temp.ev('d2', 'NON_RENEWING_PURCHASE', :'dee', :'t'::timestamptz - interval '2 hours', :'lifetime') = 'lifetime',
  'a lifetime purchase applies even when it arrives late');
select pg_temp.ok((select status = 'lifetime' and expires_at is null from public.entitlements where user_id = :'dee'), 'lifetime has no end date');
select pg_temp.ok(pg_temp.ev('d3', 'EXPIRATION', :'dee', :'t'::timestamptz, :'annual', :'t'::timestamptz) = 'lifetime kept',
  'the old subscription expiring does not touch lifetime');
select pg_temp.ok(pg_temp.ev('d4', 'CANCELLATION', :'dee', :'t'::timestamptz, :'annual', null, 'NORMAL', 'CUSTOMER_SUPPORT') = 'lifetime kept',
  'nor does a refund of the subscription');
select pg_temp.ok(public._can_lock(:'dee', :'t'::timestamptz + interval '80 years'), 'lifetime still locks in 80 years');
select pg_temp.ok((select count(*) from public.analytics_events where user_id = :'dee' and name = 'subscribed') = 2, 'subscription and lifetime each logged');

-- Account transfer ----------------------------------------------------------------------------------
select pg_temp.ok(pg_temp.ev('x1', 'TRANSFER', :'eve', :'t'::timestamptz + interval '1 minute', null, null, null, null, :'dee') = 'moved', 'transfer');
select pg_temp.ok(pg_temp.status(:'eve') = 'lifetime' and pg_temp.status(:'dee') = 'none', 'the purchase moved to the new user');
select pg_temp.ok(public._can_lock(:'eve') and not public._can_lock(:'dee'), 'and so did the right to lock');
select pg_temp.ok(pg_temp.ev('x1', 'TRANSFER', :'eve', :'t'::timestamptz + interval '1 minute', null, null, null, null, :'dee') = 'duplicate', 'a repeated transfer is a no-op');
select pg_temp.ok(pg_temp.ev('x2', 'TRANSFER', :'ana', :'t'::timestamptz + interval '2 minutes', null, null, null, null, :'dee') = 'nothing to move',
  'a transfer from someone with nothing changes nothing');
select pg_temp.ok(pg_temp.status(:'ana') = 'active', 'ana untouched');
-- A refund of the lifetime purchase is the one thing that ends it.
select pg_temp.ok(pg_temp.ev('x3', 'CANCELLATION', :'eve', :'t'::timestamptz + interval '3 minutes', :'lifetime', null, 'NORMAL', 'CUSTOMER_SUPPORT') = 'expired',
  'lifetime refunded');
select pg_temp.ok(not public._can_lock(:'eve'), 'refunded lifetime no longer locks');

-- billing-sync snapshot --------------------------------------------------------------------------------
select pg_temp.ok((public.apply_billing_snapshot(:'eve', 'active', :'t'::timestamptz, :'annual', :'t'::timestamptz + interval '1 month', true, 'PRODUCTION') ->> 'reason') = 'stale',
  'a snapshot older than the last event is not applied');
select pg_temp.ok((public.apply_billing_snapshot(:'eve', 'active', :'t'::timestamptz + interval '5 minutes', :'annual', :'t'::timestamptz + interval '1 month', true, 'PRODUCTION') ->> 'reason') = 'active',
  'a current snapshot is applied');
select pg_temp.ok((select environment = 'production' and will_renew from public.entitlements where user_id = :'eve') and public._can_lock(:'eve'), 'snapshot written');
select pg_temp.ok(pg_temp.ev('x4', 'EXPIRATION', :'eve', :'t'::timestamptz + interval '4 minutes', :'annual') = 'stale', 'an event from before the snapshot is not applied');

-- The pact card -----------------------------------------------------------------------------------------
-- Cy holds Dee's key and nobody holds Cy's.
select pg_temp.as_user(:'dee');
select public.create_invite('hold_mine') as dee_invite \gset
select pg_temp.as_user(:'cy');
select count(*) from public.accept_invite(:'dee_invite');
select pg_temp.ok((public.me_snapshot() -> 'pact_cta') = 'null'::jsonb, 'no card before anything is approved');
select pg_temp.ok(pg_temp.ev('d5', 'NON_RENEWING_PURCHASE', :'dee', :'t'::timestamptz + interval '10 minutes', :'lifetime') = 'lifetime', 'dee buys lifetime again');
select pg_temp.as_user(:'dee');
select id as dee_block from public.start_block(24, 1, 0) \gset
select id as ask6 from public.request_unlock(15) \gset
select pg_temp.as_user(:'cy');
select count(*) from public.decide_unlock(:'ask6', 'approved_timed', 15);
select pg_temp.ok((public.me_snapshot() -> 'pact_cta' -> 'friend' ->> 'display_name') = 'Dee', 'card names the friend after the first approval');
select public.pact_cta_event('shown');
select public.pact_cta_event('shown');
select pg_temp.ok((select count(*) from public.analytics_events where user_id = :'cy' and name = 'keyholder_cta_shown') = 1, 'shown logged once');
select pg_temp.ok((public.me_snapshot() -> 'pact_cta') <> 'null'::jsonb, 'still there until tapped or dismissed');
select public.pact_cta_event('dismissed');
select public.pact_cta_event('dismissed');
select pg_temp.ok((public.me_snapshot() -> 'pact_cta') = 'null'::jsonb, 'dismissed for good');
select pg_temp.ok((select count(*) from public.analytics_events where user_id = :'cy' and name = 'keyholder_cta_dismissed') = 1, 'dismissed logged once');
select pg_temp.assert_raises($$select public.pact_cta_event('nagged')$$, 'unknown action');
-- Ben approved requests too, but Ana already holds his key: no card.
select pg_temp.as_user(:'ben');
select pg_temp.ok((public.me_snapshot() -> 'pact_cta') = 'null'::jsonb, 'no card for someone already in a pact');

-- Client analytics -----------------------------------------------------------------------------------------
select public.log_event('paywall_viewed', '{"source":"lock"}');
select public.log_event('restore');
select pg_temp.assert_raises($$select public.log_event('subscribed')$$, 'unknown event');
select pg_temp.ok((select count(*) from public.analytics_events where user_id = :'ben' and name in ('paywall_viewed', 'restore')) = 2, 'client events stored');

-- Keyholder-side code never looks at billing ------------------------------------------------------------------
select pg_temp.ok((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('decide_unlock', 'holder_unlock', '_apply_decision', 'give_credit', 'decide_app_change',
                       'holder_set_allowance', 'decide_allowance', 'end_key', 'accept_invite', 'create_invite',
                       'key_history', 'set_nickname', '_end_block', '_request_unlock', 'request_unlock',
                       'start_break_glass', 'cancel_break_glass', '_complete_break_glass', '_report_revocation',
                       '_heartbeat', 'device_event', 'cron_tick', 'use_credit', 'stop_credit', '_credit_used')
     and p.prosrc ~* '(entitle|_can_lock|app_config|_config|billing)') = 0,
  'keyholder, request, Break Glass, heartbeat and cron functions never mention entitlements');
select pg_temp.ok((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.prosrc ~ '_require_can_lock\('
     and p.proname not in ('start_block', 'update_block_apps', 'lengthen_cooling_off', 'set_block_allowance')) = 0,
  'only the four own-lock functions are gated');

-- RLS and grants ------------------------------------------------------------------------------------------------
set role authenticated;
select pg_temp.as_user(:'ben');
select pg_temp.ok((select count(*) from public.entitlements) = 1 and (select user_id from public.entitlements) = :'ben',
  'rls: a user reads only their own entitlement');
select pg_temp.ok((select count(*) from public.pact_cta) = 0, 'rls: pact card state is private');
select pg_temp.assert_raises($$update public.entitlements set status = 'lifetime'$$, 'permission denied');
select pg_temp.assert_raises($$insert into public.entitlements (user_id, status) values ('aaaaaaaa-0000-0000-0000-000000000002', 'lifetime')$$, 'permission denied');
select pg_temp.assert_raises('select count(*) from public.billing_events', 'permission denied');
select pg_temp.assert_raises('select count(*) from public.analytics_events', 'permission denied');
select pg_temp.assert_raises('select count(*) from public.app_config', 'permission denied');
select pg_temp.assert_raises($$select public.apply_billing_event('z', 'RENEWAL', 'aaaaaaaa-0000-0000-0000-000000000002', now())$$, 'permission denied');
select pg_temp.assert_raises($$select public.apply_billing_snapshot('aaaaaaaa-0000-0000-0000-000000000002', 'lifetime', now())$$, 'permission denied');
select pg_temp.assert_raises($$select public._can_lock('aaaaaaaa-0000-0000-0000-000000000002')$$, 'permission denied');
select pg_temp.ok((select (public.me_snapshot() -> 'entitlement' ->> 'status')) = 'expired', 'the snapshot works for a signed-in user');
reset role;
set role anon;
select pg_temp.assert_raises('select count(*) from public.entitlements', 'permission denied');
select pg_temp.assert_raises($$select public.log_event('restore')$$, 'permission denied');
reset role;

select 'billing scenario ok';
