-- Monetization. PLAN.md section 10 is the source of truth for these rules.
--
-- Locking your own apps needs an entitlement (trial, subscription, lifetime).
-- Holding a key never does: nothing a keyholder calls reads these tables.
-- Entitlement is per user and is checked only inside the RPCs where that user
-- starts or tightens their own lock. A running lock is never ended for a
-- billing reason.

-- ---------------------------------------------------------------------------
-- Config: two switches, each changeable with one UPDATE.
-- ---------------------------------------------------------------------------
create table if not exists public.app_config (
  key         text primary key,
  value       text not null,
  updated_at  timestamptz not null default now(),
  -- 'keep_running' is the only lapse policy that exists. Another value has to
  -- be built (see _apply_lapse_policy) before this check is widened.
  constraint app_config_lapse_policy check (key <> 'lapse_policy' or value in ('keep_running')),
  constraint app_config_enforce check (key <> 'enforce_entitlements' or value in ('true', 'false'))
);
alter table public.app_config enable row level security;   -- no policies: service role only
grant all on public.app_config to service_role;

insert into public.app_config (key, value) values
  -- What happens to a running lock when its owner's entitlement ends.
  ('lapse_policy', 'keep_running'),
  -- false: everyone may lock (lets this migration ship before the paywall
  -- build). Set to 'true' at launch.
  ('enforce_entitlements', 'false')
on conflict (key) do nothing;

create or replace function public._config(p_key text)
returns text language sql stable set search_path = public as $$
  select value from public.app_config where key = p_key
$$;

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------
do $$ begin
  create type public.entitlement_status as enum
    ('none', 'trialing', 'active', 'lifetime', 'expired', 'billing_issue');
exception when duplicate_object then null; end $$;

create table if not exists public.entitlements (
  user_id                  uuid primary key references public.profiles (id) on delete cascade,
  status                   public.entitlement_status not null default 'none',
  product_id               text,
  expires_at               timestamptz,          -- null for lifetime and none
  original_transaction_id  text,
  environment              text check (environment in ('sandbox', 'production')),
  will_renew               boolean,              -- false once auto-renew is off
  last_event_at            timestamptz,          -- newest store event applied; orders late arrivals
  updated_at               timestamptz not null default now()
);
alter table public.entitlements enable row level security;
create policy entitlements_own on public.entitlements for select to authenticated using (user_id = auth.uid());
grant select on public.entitlements to authenticated;
grant all on public.entitlements to service_role;

-- Every store event received, applied or not. The primary key is what makes
-- the webhook idempotent. user_id has no foreign key so events for ids that
-- are not Keyholder users are still on record.
create table if not exists public.billing_events (
  event_id     text primary key,
  user_id      uuid,
  type         text not null,
  product_id   text,
  environment  text,
  event_at     timestamptz not null,
  applied      boolean not null default false,
  note         text,
  payload      jsonb not null default '{}'::jsonb,
  received_at  timestamptz not null default now()
);
create index if not exists billing_events_user_idx on public.billing_events (user_id, event_at desc);
alter table public.billing_events enable row level security;   -- service role only
grant all on public.billing_events to service_role;

-- Product analytics. Kept out of `events`, which keyholders can read.
create table if not exists public.analytics_events (
  id          bigserial primary key,
  user_id     uuid not null references public.profiles (id) on delete cascade,
  name        text not null,
  props       jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now()
);
create index if not exists analytics_events_name_idx on public.analytics_events (name, created_at desc);
alter table public.analytics_events enable row level security;   -- service role only
grant all on public.analytics_events to service_role;
grant usage, select on sequence public.analytics_events_id_seq to service_role;

-- The "Want a pact?" card: shown once to a keyholder, then never again.
create table if not exists public.pact_cta (
  user_id       uuid primary key references public.profiles (id) on delete cascade,
  shown_at      timestamptz,
  tapped_at     timestamptz,
  dismissed_at  timestamptz
);
alter table public.pact_cta enable row level security;
create policy pact_cta_own on public.pact_cta for select to authenticated using (user_id = auth.uid());
grant select on public.pact_cta to authenticated;
grant all on public.pact_cta to service_role;

-- ---------------------------------------------------------------------------
-- The entitlement check
-- ---------------------------------------------------------------------------

-- Does this person hold a plan right now? The date is read on every call, so
-- a missed expiration event cannot leave access open.
create or replace function public._entitled(p_user uuid, p_now timestamptz default now())
returns boolean language sql stable set search_path = public as $$
  select exists (
    select 1 from public.entitlements e
     where e.user_id = p_user
       and (e.status = 'lifetime'
            or (e.status in ('trialing', 'active', 'billing_issue') and e.expires_at > p_now)))
$$;

-- May this person start or tighten their own lock?
create or replace function public._can_lock(p_user uuid, p_now timestamptz default now())
returns boolean language sql stable set search_path = public as $$
  select coalesce(public._config('enforce_entitlements'), 'false') <> 'true'
      or public._entitled(p_user, p_now)
$$;

-- The app looks for "needs_entitlement" and shows the paywall.
create or replace function public._require_can_lock(p_user uuid)
returns void language plpgsql stable set search_path = public as $$
begin
  if not public._can_lock(p_user) then
    raise exception 'needs_entitlement: a Keyholder+ plan is needed for this' using errcode = 'P0001';
  end if;
end $$;

-- Called when someone's entitlement ends. The one place a lapse policy acts.
-- keep_running: a running lock is left exactly as it is. It ends only the way
-- any lock ends (keyholder, Break Glass, revocation, orphaned). The person
-- cannot start or tighten a lock, which _can_lock already enforces.
create or replace function public._apply_lapse_policy(p_user uuid)
returns void language plpgsql set search_path = public as $$
begin
  if coalesce(public._config('lapse_policy'), 'keep_running') = 'keep_running' then
    return;
  end if;
  raise exception 'lapse policy % is not implemented', public._config('lapse_policy');
end $$;

-- ---------------------------------------------------------------------------
-- Writing entitlements (service role: the two billing edge functions)
-- ---------------------------------------------------------------------------

create or replace function public._analytics(p_user uuid, p_name text, p_props jsonb default '{}'::jsonb)
returns void language sql set search_path = public as $$
  insert into public.analytics_events (user_id, name, props) values (p_user, p_name, coalesce(p_props, '{}'::jsonb))
$$;

-- Side effects of a status change, whichever path made it.
create or replace function public._entitlement_changed(
  p_user uuid, p_old public.entitlement_status, p_new public.entitlement_status, p_product text)
returns void language plpgsql set search_path = public as $$
begin
  if p_new = 'trialing' and p_old <> 'trialing' then
    perform public._analytics(p_user, 'trial_started', jsonb_build_object('product_id', p_product));
  elsif (p_new = 'active' and p_old in ('none', 'trialing', 'expired'))
     or (p_new = 'lifetime' and p_old <> 'lifetime') then
    perform public._analytics(p_user, 'subscribed',
      jsonb_build_object('product_id', p_product, 'from', p_old, 'lifetime', p_new = 'lifetime'));
  elsif p_new in ('expired', 'none') and p_old in ('trialing', 'active', 'billing_issue', 'lifetime') then
    perform public._analytics(p_user, 'entitlement_lapsed', jsonb_build_object('product_id', p_product, 'from', p_old));
    perform public._apply_lapse_policy(p_user);
  end if;
end $$;

create or replace function public._billing_done(p_event_id text, p_applied boolean, p_note text)
returns jsonb language plpgsql set search_path = public as $$
begin
  update public.billing_events set applied = p_applied, note = p_note where event_id = p_event_id;
  return jsonb_build_object('applied', p_applied, 'reason', p_note);
end $$;

-- One store event (RevenueCat's event types). Safe to call any number of
-- times and in any order:
--   * an event id is applied once;
--   * an event older than the newest one applied is recorded, not applied;
--   * lifetime is only ever removed by a refund of the lifetime purchase;
--   * a transfer moves the entitlement to the new user.
-- Anything these rules drop is repaired by apply_billing_snapshot.
create or replace function public.apply_billing_event(
  p_event_id                 text,
  p_type                     text,
  p_user_id                  uuid,
  p_event_at                 timestamptz,
  p_product_id               text default null,
  p_expires_at               timestamptz default null,
  p_period_type              text default null,     -- TRIAL, INTRO, NORMAL, ...
  p_environment              text default null,     -- SANDBOX or PRODUCTION
  p_original_transaction_id  text default null,
  p_cancel_reason            text default null,     -- CUSTOMER_SUPPORT means refunded
  p_transferred_from         uuid default null,
  p_payload                  jsonb default '{}'::jsonb
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  e public.entitlements; src public.entitlements;
  v_env text := case lower(coalesce(p_environment, ''))
                  when 'production' then 'production' when 'sandbox' then 'sandbox' end;
  v_old public.entitlement_status;
  v_status public.entitlement_status;
  v_product text; v_expires timestamptz; v_renew boolean;
  v_refund boolean := p_type = 'CANCELLATION' and upper(coalesce(p_cancel_reason, '')) = 'CUSTOMER_SUPPORT';
  v_trial boolean := upper(coalesce(p_period_type, '')) = 'TRIAL';
begin
  if p_event_id is null or p_type is null or p_event_at is null then
    raise exception 'event id, type and time are required';
  end if;

  insert into public.billing_events (event_id, user_id, type, product_id, environment, event_at, payload)
  values (p_event_id, p_user_id, p_type, p_product_id, v_env, p_event_at, coalesce(p_payload, '{}'::jsonb))
  on conflict (event_id) do nothing;
  if not found then
    return jsonb_build_object('applied', false, 'reason', 'duplicate');
  end if;

  if p_user_id is null or not exists (select 1 from public.profiles where id = p_user_id) then
    return public._billing_done(p_event_id, false, 'unknown user');
  end if;

  insert into public.entitlements (user_id) values (p_user_id) on conflict (user_id) do nothing;
  select * into e from public.entitlements where user_id = p_user_id for update;
  v_old := e.status;

  -- Account transfer: the purchase now belongs to p_user_id.
  if p_type = 'TRANSFER' then
    if p_transferred_from is null or p_transferred_from = p_user_id then
      return public._billing_done(p_event_id, false, 'nothing to move');
    end if;
    select * into src from public.entitlements where user_id = p_transferred_from for update;
    if src.user_id is null or src.status = 'none' then
      return public._billing_done(p_event_id, false, 'nothing to move');
    end if;
    if src.last_event_at is not null and p_event_at < src.last_event_at then
      return public._billing_done(p_event_id, false, 'stale');
    end if;

    if not (e.status = 'lifetime' and src.status <> 'lifetime') then
      update public.entitlements
         set status = src.status, product_id = src.product_id, expires_at = src.expires_at,
             original_transaction_id = src.original_transaction_id, environment = src.environment,
             will_renew = src.will_renew,
             last_event_at = greatest(coalesce(last_event_at, p_event_at), p_event_at), updated_at = now()
       where user_id = p_user_id;
      perform public._entitlement_changed(p_user_id, v_old, src.status, src.product_id);
    end if;
    update public.entitlements
       set status = 'none', product_id = null, expires_at = null, original_transaction_id = null,
           will_renew = null, last_event_at = p_event_at, updated_at = now()
     where user_id = p_transferred_from;
    perform public._entitlement_changed(p_transferred_from, src.status, 'none', src.product_id);
    return public._billing_done(p_event_id, true, 'moved');
  end if;

  -- Lifetime outlives every subscription event. Only its own refund ends it.
  if e.status = 'lifetime' and not (v_refund and p_product_id is not distinct from e.product_id) then
    return public._billing_done(p_event_id, false, 'lifetime kept');
  end if;

  -- Late arrival. A lifetime purchase is exempt: it is true whenever it lands.
  if p_type <> 'NON_RENEWING_PURCHASE' and e.last_event_at is not null and p_event_at < e.last_event_at then
    return public._billing_done(p_event_id, false, 'stale');
  end if;

  v_status := e.status; v_product := coalesce(p_product_id, e.product_id);
  v_expires := e.expires_at; v_renew := e.will_renew;

  if p_type in ('INITIAL_PURCHASE', 'RENEWAL', 'UNCANCELLATION', 'SUBSCRIPTION_EXTENDED', 'TEMPORARY_ENTITLEMENT_GRANT') then
    -- Purchase, trial start, renewal, re-enabled auto-renew.
    v_status  := case when v_trial then 'trialing' else 'active' end;
    v_expires := coalesce(p_expires_at, e.expires_at);
    v_renew   := p_type <> 'TEMPORARY_ENTITLEMENT_GRANT';

  elsif p_type = 'NON_RENEWING_PURCHASE' then
    v_status := 'lifetime'; v_expires := null; v_renew := null;

  elsif v_refund then
    v_status := 'expired'; v_expires := p_event_at; v_renew := false;

  elsif p_type = 'CANCELLATION' then
    -- Auto-renew turned off. Access runs to the end of the paid period. If this
    -- lands before the purchase it belongs to, it still says what was bought.
    v_renew   := false;
    v_expires := coalesce(p_expires_at, e.expires_at);
    if e.status not in ('trialing', 'active', 'billing_issue') and p_expires_at > p_event_at then
      v_status := case when v_trial then 'trialing' else 'active' end;
    end if;

  elsif p_type = 'EXPIRATION' then
    v_status := 'expired'; v_expires := coalesce(p_expires_at, p_event_at); v_renew := false;

  elsif p_type = 'BILLING_ISSUE' then
    -- p_expires_at is the end of the store's grace period when there is one.
    v_status := 'billing_issue'; v_expires := coalesce(p_expires_at, e.expires_at);

  else
    return public._billing_done(p_event_id, false, 'ignored type');
  end if;

  update public.entitlements
     set status = v_status, product_id = v_product, expires_at = v_expires, will_renew = v_renew,
         original_transaction_id = coalesce(p_original_transaction_id, original_transaction_id),
         environment = coalesce(v_env, environment),
         last_event_at = greatest(coalesce(last_event_at, p_event_at), p_event_at),
         updated_at = now()
   where user_id = p_user_id;

  perform public._entitlement_changed(p_user_id, v_old, v_status, v_product);
  return public._billing_done(p_event_id, true, v_status::text);
end $$;

-- The whole current state for one user, read from the store by billing-sync.
-- p_as_of is when it was read; anything applied later than that wins.
create or replace function public.apply_billing_snapshot(
  p_user_id                  uuid,
  p_status                   public.entitlement_status,
  p_as_of                    timestamptz,
  p_product_id               text default null,
  p_expires_at               timestamptz default null,
  p_will_renew               boolean default null,
  p_environment              text default null,
  p_original_transaction_id  text default null
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  e public.entitlements;
  v_env text := case lower(coalesce(p_environment, ''))
                  when 'production' then 'production' when 'sandbox' then 'sandbox' end;
begin
  if p_user_id is null or p_status is null or p_as_of is null then
    raise exception 'user, status and time are required';
  end if;
  if not exists (select 1 from public.profiles where id = p_user_id) then
    return jsonb_build_object('applied', false, 'reason', 'unknown user');
  end if;

  insert into public.entitlements (user_id) values (p_user_id) on conflict (user_id) do nothing;
  select * into e from public.entitlements where user_id = p_user_id for update;
  if e.last_event_at is not null and p_as_of < e.last_event_at then
    return jsonb_build_object('applied', false, 'reason', 'stale');
  end if;

  update public.entitlements
     set status = p_status,
         product_id = p_product_id,
         expires_at = case when p_status in ('lifetime', 'none') then null else p_expires_at end,
         will_renew = case when p_status in ('lifetime', 'none') then null else p_will_renew end,
         original_transaction_id = coalesce(p_original_transaction_id, original_transaction_id),
         environment = coalesce(v_env, environment),
         last_event_at = p_as_of,
         updated_at = now()
   where user_id = p_user_id;

  perform public._entitlement_changed(p_user_id, e.status, p_status, p_product_id);
  return jsonb_build_object('applied', true, 'reason', p_status::text);
end $$;

-- ---------------------------------------------------------------------------
-- Enforcement: the four RPCs where a person starts or tightens their own lock.
-- Bodies are otherwise unchanged from 0004, 0005, 0001 and 0010.
-- ---------------------------------------------------------------------------

create or replace function public.start_block(
  p_cooling_off_hours int,
  p_app_count int,
  p_category_count int,
  p_mode text,
  p_allowed_count int
)
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); k public.keys; b public.blocks; v_summary text;
begin
  select * into k from public.keys where locked_id = me and status = 'active';
  if k.id is null then raise exception 'nobody holds your key'; end if;
  if p_mode not in ('selected', 'all_except') then
    raise exception 'unknown block mode';
  end if;
  if exists (select 1 from public.blocks where user_id = me and status = 'active') then
    raise exception 'already locked';
  end if;
  if p_mode = 'selected' and coalesce(p_app_count, 0) + coalesce(p_category_count, 0) <= 0 then
    raise exception 'nothing selected';
  end if;
  if p_cooling_off_hours not between 12 and 72 then
    raise exception 'cooling off must be between 12 and 72 hours';
  end if;
  perform public._require_can_lock(me);

  insert into public.blocks (user_id, key_id, cooling_off_hours, app_count, category_count, mode, allowed_count)
  values (me, k.id, p_cooling_off_hours, coalesce(p_app_count, 0), coalesce(p_category_count, 0),
          p_mode, greatest(coalesce(p_allowed_count, 0), 0))
  returning * into b;

  v_summary := case
    when p_mode = 'all_except' then
      'Everything is blocked except ' || b.allowed_count || case when b.allowed_count = 1 then ' app.' else ' apps.' end
    else
      coalesce(p_app_count, 0) || ' apps, ' || coalesce(p_category_count, 0) || ' categories.'
  end;

  perform public._streak_start(me);
  perform public._event(me, b.id, 'block_started', jsonb_build_object(
    'cooling_off_hours', p_cooling_off_hours, 'mode', p_mode,
    'app_count', p_app_count, 'category_count', p_category_count, 'allowed_count', b.allowed_count));
  perform public._notify(k.holder_id, public._name(me) || ' locked their phone',
    'You hold the key. ' || v_summary,
    'BLOCK_STARTED', jsonb_build_object('user_id', me, 'block_id', b.id));
  return b;
end $$;
-- The three-argument start_block calls the one above, so it is covered too.

-- Blocking more needs a plan. Reporting a change that opens apps up (one the
-- keyholder approved) never does.
create or replace function public.update_block_apps(p_app_count int, p_category_count int, p_allowed_count int)
returns public.blocks language plpgsql security definer set search_path = public as $$
declare
  me uuid := public._require_user(); b public.blocks;
  v_apps int := greatest(coalesce(p_app_count, 0), 0);
  v_categories int := greatest(coalesce(p_category_count, 0), 0);
  v_allowed int := greatest(coalesce(p_allowed_count, 0), 0);
  v_stricter boolean;
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;

  v_stricter := (b.mode = 'all_except' and v_allowed < b.allowed_count)
             or (b.mode <> 'all_except' and v_apps + v_categories > b.app_count + b.category_count);
  if v_stricter then
    perform public._require_can_lock(me);
  end if;

  update public.blocks
     set app_count = v_apps, category_count = v_categories, allowed_count = v_allowed
   where id = b.id
   returning * into b;
  perform public._event(me, b.id, 'apps_changed', jsonb_build_object(
    'app_count', b.app_count, 'category_count', b.category_count, 'allowed_count', b.allowed_count));
  return b;
end $$;

create or replace function public.lengthen_cooling_off(p_hours int)
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks;
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  if p_hours <= b.cooling_off_hours then raise exception 'can only lengthen cooling off'; end if;
  if p_hours > 72 then raise exception 'maximum is 72 hours'; end if;
  perform public._require_can_lock(me);
  update public.blocks set cooling_off_hours = p_hours where id = b.id returning * into b;
  perform public._event(me, b.id, 'cooling_off_lengthened', jsonb_build_object('hours', p_hours));
  return b;
end $$;

-- The locked person: choose it at Lock, then only down or off. Down or off
-- makes the lock stricter, so it needs a plan.
create or replace function public.set_block_allowance(p_minutes int)
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks;
begin
  if p_minutes is null or p_minutes < 0 or p_minutes > 240 then
    raise exception 'allowance must be between 0 and 240 minutes';
  end if;
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  if p_minutes > b.allowance_minutes and now() - b.started_at > interval '5 minutes' then
    raise exception 'only your keyholder can give you more time';
  end if;
  if p_minutes < b.allowance_minutes then
    perform public._require_can_lock(me);
  end if;
  update public.blocks set allowance_minutes = p_minutes, allowance_set_at = now()
   where id = b.id returning * into b;
  perform public._event(me, b.id, 'allowance_set', jsonb_build_object('minutes', p_minutes));
  return b;
end $$;

-- ---------------------------------------------------------------------------
-- Client RPCs
-- ---------------------------------------------------------------------------

-- Analytics the app reports itself. Purchases are logged by the server.
create or replace function public.log_event(p_name text, p_props jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user();
begin
  if p_name not in ('paywall_viewed', 'restore') then
    raise exception 'unknown event';
  end if;
  if pg_column_size(coalesce(p_props, '{}'::jsonb)) > 2000 then
    raise exception 'event is too large';
  end if;
  perform public._analytics(me, p_name, p_props);
end $$;

-- The pact card was shown, tapped or dismissed. Each is recorded once.
create or replace function public.pact_cta_event(p_action text)
returns void language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); v_first boolean;
begin
  if p_action not in ('shown', 'tapped', 'dismissed') then
    raise exception 'unknown action';
  end if;
  insert into public.pact_cta (user_id) values (me) on conflict (user_id) do nothing;

  if p_action = 'shown' then
    update public.pact_cta set shown_at = now() where user_id = me and shown_at is null;
  elsif p_action = 'tapped' then
    update public.pact_cta set tapped_at = now(), shown_at = coalesce(shown_at, now())
     where user_id = me and tapped_at is null;
  else
    update public.pact_cta set dismissed_at = now(), shown_at = coalesce(shown_at, now())
     where user_id = me and dismissed_at is null;
  end if;
  v_first := found;
  if v_first then
    perform public._analytics(me, 'keyholder_cta_' || p_action);
  end if;
end $$;

-- Who the pact card names: the person whose request this keyholder approved
-- first, among the keys they still hold. Null when the card should not show:
-- nothing approved yet, already tapped or dismissed, or someone already holds
-- this person's own key.
create or replace function public._pact_cta_for(p_user uuid)
returns jsonb language sql stable set search_path = public as $$
  select jsonb_build_object('friend', public._profile_for(p_user, p))
    from public.unlock_requests u
    join public.keys k on k.holder_id = p_user and k.locked_id = u.requester_id and k.status = 'active'
    join public.profiles p on p.id = u.requester_id
   where u.holder_id = p_user and u.status = 'approved'
     and not exists (select 1 from public.pact_cta c
                      where c.user_id = p_user and (c.tapped_at is not null or c.dismissed_at is not null))
     and not exists (select 1 from public.keys mine where mine.locked_id = p_user and mine.status = 'active')
   order by u.decided_at
   limit 1
$$;

-- Snapshot: adds the caller's own entitlement and the pact card. Otherwise as in 0010.
create or replace function public.me_snapshot()
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); v_now timestamptz := now(); held jsonb; r record; v_block_id uuid;
        ent public.entitlements;
begin
  perform public._streak_settle(me, v_now);
  for r in select locked_id from public.keys where holder_id = me and status = 'active' loop
    perform public._streak_settle(r.locked_id, v_now);
  end loop;

  select coalesce(jsonb_agg(jsonb_build_object(
      'key', to_jsonb(k),
      'profile', public._profile_for(me, p),
      'block', (select to_jsonb(b) from public.blocks b where b.user_id = k.locked_id and b.status = 'active'),
      'streak', (select to_jsonb(s) from public.streaks s where s.user_id = k.locked_id),
      'pending_request', (select to_jsonb(u) from public.unlock_requests u
                            where u.holder_id = me and u.requester_id = k.locked_id
                              and u.status = 'pending' and u.kind = 'time'
                            order by u.created_at desc limit 1),
      'pending_app_change', (select to_jsonb(u) from public.unlock_requests u
                               where u.holder_id = me and u.requester_id = k.locked_id
                                 and u.status = 'pending' and u.kind = 'apps'
                               order by u.created_at desc limit 1),
      'pending_allowance', (select to_jsonb(a) from public.allowance_requests a
                              join public.blocks b on b.id = a.block_id and b.status = 'active'
                             where a.holder_id = me and a.requester_id = k.locked_id and a.status = 'pending'
                             order by a.created_at desc limit 1),
      'requests_this_week', (select count(*) from public.unlock_requests u
                               where u.requester_id = k.locked_id and u.kind = 'time'
                                 and u.created_at > v_now - interval '7 days')
    ) order by k.created_at), '[]'::jsonb)
    into held
    from public.keys k join public.profiles p on p.id = k.locked_id
   where k.holder_id = me and k.status = 'active';

  select id into v_block_id from public.blocks where user_id = me and status = 'active';
  select * into ent from public.entitlements where user_id = me;

  return jsonb_build_object(
    'server_time', v_now,
    'me', (select to_jsonb(p) from public.profiles p where p.id = me),
    'streak', (select to_jsonb(s) from public.streaks s where s.user_id = me),
    'block', (select to_jsonb(b) from public.blocks b where b.id = v_block_id),
    'keyholder', (select jsonb_build_object('key', to_jsonb(k), 'profile', public._profile_for(me, p))
                    from public.keys k join public.profiles p on p.id = k.holder_id
                   where k.locked_id = me and k.status = 'active'),
    'my_pending_request', (select to_jsonb(u) from public.unlock_requests u
                             where u.requester_id = me and u.status = 'pending' and u.kind = 'time'
                             order by u.created_at desc limit 1),
    'my_app_change', (select to_jsonb(u) from public.unlock_requests u
                        where u.requester_id = me and u.kind = 'apps' and u.block_id = v_block_id
                        order by u.created_at desc limit 1),
    'my_allowance_request', (select to_jsonb(a) from public.allowance_requests a
                               where a.requester_id = me and a.status = 'pending' and a.block_id = v_block_id
                               order by a.created_at desc limit 1),
    'held', held,
    -- The caller's own plan, for their own Lock button and Settings.
    'entitlement', jsonb_build_object(
      -- A plan whose date has passed reads as expired even before the store says so.
      'status', case when ent.status in ('trialing', 'active', 'billing_issue') and ent.expires_at <= v_now
                     then 'expired' else coalesce(ent.status, 'none') end,
      'product_id', ent.product_id,
      'expires_at', ent.expires_at,
      'will_renew', ent.will_renew,
      'can_start_lock', public._can_lock(me, v_now),
      'enforced', coalesce(public._config('enforce_entitlements'), 'false') = 'true',
      'lapse_policy', coalesce(public._config('lapse_policy'), 'keep_running')),
    'pact_cta', public._pact_cta_for(me)
  );
end $$;

-- ---------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------
revoke execute on function
  public._config(text),
  public._entitled(uuid, timestamptz),
  public._can_lock(uuid, timestamptz),
  public._require_can_lock(uuid),
  public._apply_lapse_policy(uuid),
  public._analytics(uuid, text, jsonb),
  public._entitlement_changed(uuid, public.entitlement_status, public.entitlement_status, text),
  public._billing_done(text, boolean, text),
  public._pact_cta_for(uuid),
  public.apply_billing_event(text, text, uuid, timestamptz, text, timestamptz, text, text, text, text, uuid, jsonb),
  public.apply_billing_snapshot(uuid, public.entitlement_status, timestamptz, text, timestamptz, boolean, text, text),
  public.log_event(text, jsonb),
  public.pact_cta_event(text)
from public, anon, authenticated;

grant execute on function public.log_event(text, jsonb), public.pact_cta_event(text) to authenticated;

grant execute on function
  public.apply_billing_event(text, text, uuid, timestamptz, text, timestamptz, text, text, text, text, uuid, jsonb),
  public.apply_billing_snapshot(uuid, public.entitlement_status, timestamptz, text, timestamptz, boolean, text, text)
to service_role;

-- The app refreshes when its own entitlement row changes.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.entitlements;
  end if;
exception when duplicate_object then null;
end $$;
