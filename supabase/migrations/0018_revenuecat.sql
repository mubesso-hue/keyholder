-- Keyholder Plus, through RevenueCat.
--
-- Holding someone's key is free. Locking your own phone needs Keyholder Plus:
-- the RevenueCat entitlement `plus`, from a monthly or yearly subscription or
-- a one-time lifetime purchase. RevenueCat is the source of truth. It tells
-- the revenuecat-webhook edge function about every change, and billing-sync
-- reads a customer from RevenueCat's REST API after a purchase or restore.
-- Both write here with the service role; nothing here trusts the phone.
--
-- Without access you can't start a block, make a running one stricter (more
-- apps, fewer apps kept open, a longer cooling off, a smaller allowance).
-- Loosening, asking, ending and holding keys never need it. When access ends
-- during a block, the block carries on with all its rules.
--
-- One switch, as in 0014: app_settings.billing_enforced. While it is false
-- everyone has access. access_grants (testers, the App Review demo) still
-- give access without paying.
--
-- Replaces the StoreKit tables of 0014: record_subscription and subscriptions
-- are dropped at the end.

-- ---------------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------------
-- One row per person: their `plus` entitlement as RevenueCat last told us.
-- Kept after it ends, so the app can say it ended.
create table if not exists public.entitlements (
  user_id         uuid primary key references public.profiles (id) on delete cascade,
  -- 'subscription' (renews), 'lifetime' (one-time purchase), 'promotional'
  -- (granted in the RevenueCat dashboard).
  source          text not null check (source in ('subscription', 'lifetime', 'promotional')),
  -- 'trial', 'active' and 'billing_issue' (the store is retrying a payment,
  -- within its grace period) give access until expires_at. 'expired' and
  -- 'refunded' don't.
  status          text not null check (status in ('trial', 'active', 'billing_issue', 'expired', 'refunded')),
  product_id      text,
  store           text,
  environment     text,                 -- 'sandbox' or 'production'. Both count: App Review buys in the sandbox.
  period_type     text,
  expires_at      timestamptz,          -- null: never (lifetime)
  will_renew      boolean not null default false,
  management_url  text,
  -- RevenueCat's time for the newest news applied: an event's
  -- event_timestamp_ms or a REST read's request_date. Older news is ignored.
  last_event_at   timestamptz not null,
  updated_at      timestamptz not null default now()
);
alter table public.entitlements enable row level security;
revoke all on public.entitlements from anon, authenticated;
grant all on public.entitlements to service_role;

-- Every webhook delivery, once. RevenueCat retries with the same event id.
create table if not exists public.billing_events (
  event_id     text primary key,
  user_id      uuid,                    -- no foreign key: events also come for unknown or deleted accounts
  type         text not null,
  product_id   text,
  environment  text,
  event_at     timestamptz,
  applied      boolean not null default false,
  note         text,
  payload      jsonb,                   -- the event without subscriber attributes; only for known accounts
  received_at  timestamptz not null default now()
);
create index if not exists billing_events_user_idx on public.billing_events (user_id, received_at desc);
alter table public.billing_events enable row level security;
revoke all on public.billing_events from anon, authenticated;
grant all on public.billing_events to service_role;

-- The StoreKit table had no rows when this was written; carry any over anyway.
do $$
begin
  if to_regclass('public.subscriptions') is not null then
    insert into public.entitlements (user_id, source, status, product_id, store, environment,
                                     expires_at, will_renew, last_event_at, updated_at)
    select s.user_id, 'subscription',
           case s.status when 'grace' then 'billing_issue' when 'revoked' then 'refunded' else s.status end,
           s.product_id, 'APP_STORE', lower(s.environment), s.expires_at, s.auto_renew, s.updated_at, s.updated_at
      from public.subscriptions s
    on conflict (user_id) do nothing;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 2. Who has access
-- ---------------------------------------------------------------------------
create or replace function public._plus_active(p_user uuid, p_now timestamptz default now())
returns boolean language sql stable set search_path = public as $$
  select exists (select 1 from public.entitlements e
                  where e.user_id = p_user and e.status in ('trial', 'active', 'billing_issue')
                    and (e.expires_at is null or e.expires_at > p_now))
$$;

create or replace function public._granted(p_user uuid, p_now timestamptz default now())
returns boolean language sql stable set search_path = public as $$
  select exists (select 1 from public.access_grants g
                  where g.user_id = p_user and (g.until is null or g.until > p_now))
$$;

-- Whether this person may lock, or make a lock stricter, right now.
create or replace function public._has_access(p_user uuid, p_now timestamptz default now())
returns boolean language sql stable set search_path = public as $$
  select not public._billing_enforced() or public._plus_active(p_user, p_now) or public._granted(p_user, p_now)
$$;

create or replace function public._require_access(p_user uuid, p_message text default 'subscription required')
returns void language plpgsql stable set search_path = public as $$
begin
  if not public._has_access(p_user) then raise exception '%', p_message; end if;
end $$;

-- What the app shows (me_snapshot's `access`).
--   enforced        billing_enforced
--   has_access      may lock now
--   active          Keyholder Plus or a grant is live (whether or not enforced)
--   source          'subscription' | 'lifetime' | 'grant' | 'none'
--   status          the entitlement's status, while it is what's shown
--   product_id, expires_at, will_renew, management_url
--   kind, auto_renew  the 0014 shape, for app builds from before this file
create or replace function public._access_state(p_user uuid, p_now timestamptz default now())
returns jsonb language plpgsql stable set search_path = public as $$
declare
  e public.entitlements; g public.access_grants;
  v_enforced boolean := public._billing_enforced();
  v_plus boolean; v_grant boolean; v_show_plus boolean;
begin
  select * into e from public.entitlements where user_id = p_user;
  select * into g from public.access_grants where user_id = p_user and (until is null or until > p_now);
  v_plus := e.user_id is not null and e.status in ('trial', 'active', 'billing_issue')
            and (e.expires_at is null or e.expires_at > p_now);
  v_grant := g.user_id is not null;
  -- A live entitlement wins over a grant; an ended one only shows without a grant.
  v_show_plus := v_plus or (e.user_id is not null and not v_grant);
  return jsonb_build_object(
    'enforced', v_enforced,
    'has_access', not v_enforced or v_plus or v_grant,
    'active', v_plus or v_grant,
    'source', case when v_plus and e.source = 'promotional' then 'grant'
                   when v_plus then e.source
                   when v_grant then 'grant'
                   else 'none' end,
    'status', case when v_show_plus then e.status end,
    'product_id', case when v_show_plus then e.product_id end,
    'expires_at', case when v_show_plus then e.expires_at else g.until end,
    'will_renew', v_plus and e.will_renew,
    'management_url', e.management_url,
    'kind', case when v_plus and e.status = 'trial' then 'trial'
                 when v_plus and e.status = 'billing_issue' then 'grace'
                 when v_plus and e.source = 'promotional' then 'grant'
                 when v_plus then 'active'
                 when v_grant then 'grant'
                 when e.user_id is not null then 'ended'
                 else 'none' end,
    'auto_renew', v_plus and e.will_renew
  );
end $$;

-- ---------------------------------------------------------------------------
-- 3. Writing what RevenueCat says
-- ---------------------------------------------------------------------------
create or replace function public._put_entitlement(
  p_user uuid, p_source text, p_status text, p_product_id text, p_store text, p_environment text,
  p_period_type text, p_expires_at timestamptz, p_will_renew boolean, p_at timestamptz
)
returns void language sql set search_path = public as $$
  insert into public.entitlements as e
    (user_id, source, status, product_id, store, environment, period_type, expires_at, will_renew,
     last_event_at, updated_at)
  values (p_user, p_source, p_status, p_product_id, upper(p_store), lower(p_environment), upper(p_period_type),
          p_expires_at, coalesce(p_will_renew, false), p_at, now())
  on conflict (user_id) do update
     set source = excluded.source, status = excluded.status, product_id = excluded.product_id,
         store = coalesce(excluded.store, e.store), environment = coalesce(excluded.environment, e.environment),
         period_type = coalesce(excluded.period_type, e.period_type), expires_at = excluded.expires_at,
         will_renew = excluded.will_renew, last_event_at = greatest(e.last_event_at, excluded.last_event_at),
         updated_at = now()
$$;

-- Called by revenuecat-webhook for each event, with the fields it maps from
-- RevenueCat's JSON (supabase/functions/_shared/revenuecat.ts).
--   p_user_id           the account the event is about (for TRANSFER, where
--                       the purchases went)
--   p_entitled          whether the event's entitlement_ids include `plus`;
--                       null when the event doesn't say
--   p_reason            cancel_reason or expiration_reason
--   p_transferred_from  TRANSFER only: the accounts the purchases left
-- Each event id is applied once. News older than what the row already holds
-- is recorded but not applied, except a one-time purchase, which only adds.
create or replace function public.apply_billing_event(
  p_event_id text,
  p_type text,
  p_user_id uuid,
  p_event_at timestamptz,
  p_product_id text default null,
  p_expires_at timestamptz default null,
  p_grace_expires_at timestamptz default null,
  p_period_type text default null,
  p_store text default null,
  p_environment text default null,
  p_reason text default null,
  p_entitled boolean default null,
  p_transferred_from uuid[] default null,
  p_payload jsonb default null
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_type text := upper(coalesce(p_type, ''));
  v_at timestamptz := coalesce(p_event_at, now());
  v_known boolean := p_user_id is not null and exists (select 1 from public.profiles where id = p_user_id);
  v_promo boolean := upper(coalesce(p_store, '')) = 'PROMOTIONAL';
  e public.entitlements; f public.entitlements;
  v_live boolean; v_other boolean; v_until timestamptz;
  v_note text; v_applied boolean := false; v_from uuid; v_moved int := 0;
begin
  if coalesce(p_event_id, '') = '' then raise exception 'event id required'; end if;

  insert into public.billing_events (event_id, user_id, type, product_id, environment, event_at, payload)
  values (p_event_id, p_user_id, v_type, p_product_id, lower(p_environment), p_event_at,
          case when v_known then p_payload end)
  on conflict (event_id) do nothing;
  if not found then
    return jsonb_build_object('applied', false, 'note', 'duplicate');
  end if;

  if v_type = 'TEST' then
    v_note := 'test event';

  elsif v_type = 'TRANSFER' then
    -- The purchases moved from one or more accounts to p_user_id.
    for v_from in select distinct x from unnest(coalesce(p_transferred_from, '{}')) x
                   where x is not null and x is distinct from p_user_id loop
      select * into f from public.entitlements where user_id = v_from for update;
      continue when f.user_id is null or v_at < f.last_event_at;
      if v_known then
        select * into e from public.entitlements where user_id = p_user_id for update;
        v_live := e.user_id is not null and e.status in ('trial', 'active', 'billing_issue')
                  and (e.expires_at is null or e.expires_at > v_at);
        -- Unless what they already have lasts longer.
        if not v_live or (e.expires_at is not null
                          and (f.expires_at is null or f.expires_at > e.expires_at)) then
          perform public._put_entitlement(p_user_id, f.source, f.status, f.product_id, f.store, f.environment,
                                          f.period_type, f.expires_at, f.will_renew, v_at);
        end if;
      end if;
      update public.entitlements
         set status = case when status in ('trial', 'active', 'billing_issue') then 'expired' else status end,
             expires_at = case when expires_at is null or expires_at > v_at then v_at else expires_at end,
             will_renew = false, last_event_at = v_at, updated_at = now()
       where user_id = v_from;
      perform public._event(v_from, null, 'plus', jsonb_build_object('status', 'transferred'));
      v_moved := v_moved + 1;
    end loop;
    v_applied := v_moved > 0;
    v_note := case when v_moved > 0 then 'moved from ' || v_moved || ' account(s)' else 'nothing to move' end;

  elsif not v_known then
    v_note := 'unknown account';

  elsif p_entitled is false then
    v_note := 'not the plus entitlement';

  else
    select * into e from public.entitlements where user_id = p_user_id for update;
    v_live := e.user_id is not null and e.status in ('trial', 'active', 'billing_issue')
              and (e.expires_at is null or e.expires_at > v_at);
    -- An event about another product than the one held (an old plan, a
    -- subscription next to a lifetime purchase).
    v_other := e.user_id is not null and p_product_id is not null and e.product_id is distinct from p_product_id;

    if e.user_id is not null and v_at < e.last_event_at and v_type <> 'NON_RENEWING_PURCHASE' then
      v_note := 'older than what we have';

    elsif v_type in ('INITIAL_PURCHASE', 'RENEWAL') then
      if v_live and e.expires_at is null and v_other then
        v_note := 'lifetime kept';
      else
        perform public._put_entitlement(p_user_id, case when v_promo then 'promotional' else 'subscription' end,
          case when upper(p_period_type) = 'TRIAL' then 'trial' else 'active' end,
          p_product_id, p_store, p_environment, p_period_type, p_expires_at, not v_promo, v_at);
        v_applied := true;
      end if;

    elsif v_type in ('NON_RENEWING_PURCHASE', 'TEMPORARY_ENTITLEMENT_GRANT') then
      v_until := case when v_type = 'TEMPORARY_ENTITLEMENT_GRANT'
                      then coalesce(p_expires_at, v_at + interval '24 hours') else p_expires_at end;
      -- Only adds: something live that lasts at least as long stays.
      if v_live and (e.expires_at is null or (v_until is not null and e.expires_at >= v_until)) then
        v_note := 'already covered';
      else
        perform public._put_entitlement(p_user_id,
          case when v_promo then 'promotional'
               when v_type = 'NON_RENEWING_PURCHASE' then 'lifetime'
               else coalesce(e.source, 'subscription') end,
          'active', coalesce(p_product_id, e.product_id), p_store, p_environment, p_period_type,
          v_until, false, v_at);
        v_applied := true;
      end if;

    elsif e.user_id is null then
      v_note := 'nothing on record';

    elsif v_other then
      v_note := 'about another product';

    elsif v_type = 'CANCELLATION' and upper(coalesce(p_reason, '')) = 'CUSTOMER_SUPPORT' then
      -- A refund: access ends now.
      update public.entitlements
         set status = 'refunded', will_renew = false,
             expires_at = least(v_at, coalesce(p_expires_at, v_at)), last_event_at = v_at, updated_at = now()
       where user_id = p_user_id;
      v_applied := true;

    elsif v_type = 'CANCELLATION' then
      -- Renewal turned off (or a billing error): access lasts to the end of the period.
      update public.entitlements set will_renew = false, last_event_at = v_at, updated_at = now()
       where user_id = p_user_id;
      v_applied := true;

    elsif v_type = 'UNCANCELLATION' then
      update public.entitlements set will_renew = true, last_event_at = v_at, updated_at = now()
       where user_id = p_user_id;
      v_applied := true;

    elsif v_type = 'EXPIRATION' then
      update public.entitlements
         set status = case when status = 'refunded' then status else 'expired' end, will_renew = false,
             expires_at = least(v_at, coalesce(p_expires_at, v_at)), last_event_at = v_at, updated_at = now()
       where user_id = p_user_id;
      v_applied := true;

    elsif v_type = 'BILLING_ISSUE' then
      -- Access carries on through the store's grace period, if there is one.
      update public.entitlements
         set status = 'billing_issue',
             expires_at = coalesce(greatest(p_grace_expires_at, p_expires_at), expires_at),
             last_event_at = v_at, updated_at = now()
       where user_id = p_user_id;
      v_applied := true;

    elsif v_type = 'SUBSCRIPTION_EXTENDED' then
      update public.entitlements
         set status = case when status in ('expired', 'refunded') then 'active' else status end,
             expires_at = case when expires_at is null then null
                               else greatest(expires_at, coalesce(p_expires_at, expires_at)) end,
             last_event_at = v_at, updated_at = now()
       where user_id = p_user_id;
      v_applied := true;

    elsif v_type = 'REFUND_REVERSED' then
      update public.entitlements
         set status = 'active',
             expires_at = case when source = 'lifetime' then null else coalesce(p_expires_at, expires_at) end,
             last_event_at = v_at, updated_at = now()
       where user_id = p_user_id;
      v_applied := true;

    else
      -- PRODUCT_CHANGE (the RENEWAL that follows carries the new product),
      -- SUBSCRIPTION_PAUSED, PURCHASE_REDEEMED, price-increase consent,
      -- virtual currency, invoices, experiments, and types added later.
      v_note := 'no change';
    end if;

    if v_applied then
      select * into e from public.entitlements where user_id = p_user_id;
      perform public._event(p_user_id, null, 'plus', jsonb_build_object(
        'event', v_type, 'status', e.status, 'source', e.source, 'product_id', e.product_id,
        'expires_at', e.expires_at));
    end if;
  end if;

  update public.billing_events set applied = v_applied, note = v_note where event_id = p_event_id;
  return jsonb_build_object('applied', v_applied, 'note', v_note);
end $$;

-- Called by billing-sync (and revenuecat-webhook after a TRANSFER) with a
-- customer as RevenueCat's REST API reports it at p_as_of (request_date).
--   p_status  'trial' | 'active' | 'billing_issue' | 'expired' | 'refunded',
--             or 'none' when the customer has no `plus` entitlement at all
create or replace function public.apply_billing_snapshot(
  p_user_id uuid,
  p_as_of timestamptz,
  p_status text,
  p_source text default null,
  p_product_id text default null,
  p_expires_at timestamptz default null,
  p_will_renew boolean default false,
  p_store text default null,
  p_environment text default null,
  p_period_type text default null,
  p_management_url text default null
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.entitlements; n public.entitlements; v_at timestamptz := coalesce(p_as_of, now());
begin
  if p_status is null or p_status not in ('trial', 'active', 'billing_issue', 'expired', 'refunded', 'none') then
    raise exception 'unknown status %', p_status;
  end if;
  if p_status <> 'none' and (p_source is null or p_source not in ('subscription', 'lifetime', 'promotional')) then
    raise exception 'unknown source %', p_source;
  end if;
  if p_user_id is null or not exists (select 1 from public.profiles where id = p_user_id) then
    return jsonb_build_object('applied', false, 'note', 'unknown account');
  end if;

  select * into e from public.entitlements where user_id = p_user_id for update;
  if e.user_id is not null and v_at < e.last_event_at then
    return jsonb_build_object('applied', false, 'note', 'older than what we have',
                              'access', public._access_state(p_user_id));
  end if;

  if p_status = 'none' then
    if e.user_id is null then
      return jsonb_build_object('applied', false, 'note', 'nothing on record',
                                'access', public._access_state(p_user_id));
    end if;
    -- Gone from RevenueCat (moved to another account, or removed).
    update public.entitlements
       set status = case when status in ('trial', 'active', 'billing_issue') then 'expired' else status end,
           expires_at = case when expires_at is null or expires_at > v_at then v_at else expires_at end,
           will_renew = false, management_url = p_management_url, last_event_at = v_at, updated_at = now()
     where user_id = p_user_id;
  else
    perform public._put_entitlement(p_user_id, p_source, p_status, p_product_id, p_store, p_environment,
                                    p_period_type, p_expires_at, p_will_renew, v_at);
    update public.entitlements set management_url = p_management_url where user_id = p_user_id;
  end if;

  select * into n from public.entitlements where user_id = p_user_id;
  if (e.status, e.source, e.product_id, e.expires_at, e.will_renew)
     is distinct from (n.status, n.source, n.product_id, n.expires_at, n.will_renew) then
    perform public._event(p_user_id, null, 'plus', jsonb_build_object(
      'event', 'SYNC', 'status', n.status, 'source', n.source, 'product_id', n.product_id,
      'expires_at', n.expires_at));
  end if;
  return jsonb_build_object('applied', true, 'access', public._access_state(p_user_id));
end $$;

-- ---------------------------------------------------------------------------
-- 4. Making a running lock stricter needs access too
-- ---------------------------------------------------------------------------
-- start_block already checks (0014), through _has_access.

-- As in 0005, plus: more apps blocked (or fewer kept open) needs access.
-- Changes the keyholder approved only open apps up, so they pass.
create or replace function public.update_block_apps(p_app_count int, p_category_count int, p_allowed_count int)
returns public.blocks language plpgsql security definer set search_path = public as $$
declare
  me uuid := public._require_user(); b public.blocks;
  v_apps int := greatest(coalesce(p_app_count, 0), 0);
  v_categories int := greatest(coalesce(p_category_count, 0), 0);
  v_allowed int := greatest(coalesce(p_allowed_count, 0), 0);
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  if (b.mode = 'all_except' and v_allowed < b.allowed_count)
     or (b.mode <> 'all_except' and (v_apps > b.app_count or v_categories > b.category_count)) then
    perform public._require_access(me, 'subscription required to make your lock stricter');
  end if;
  update public.blocks
     set app_count = v_apps, category_count = v_categories, allowed_count = v_allowed
   where id = b.id
   returning * into b;
  perform public._event(me, b.id, 'apps_changed', jsonb_build_object(
    'app_count', b.app_count, 'category_count', b.category_count, 'allowed_count', b.allowed_count));
  return b;
end $$;

-- As in 0001, plus the access check.
create or replace function public.lengthen_cooling_off(p_hours int)
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks;
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  if p_hours <= b.cooling_off_hours then raise exception 'can only lengthen cooling off'; end if;
  if p_hours > 72 then raise exception 'maximum is 72 hours'; end if;
  perform public._require_access(me, 'subscription required to make your lock stricter');
  update public.blocks set cooling_off_hours = p_hours where id = b.id returning * into b;
  perform public._event(me, b.id, 'cooling_off_lengthened', jsonb_build_object('hours', p_hours));
  return b;
end $$;

-- As in 0016, plus: lowering any day needs access. (set_block_allowance
-- calls this.)
create or replace function public.set_block_allowance_days(p_days int[])
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks; cur int[];
begin
  perform public._allowance_check(p_days);
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  cur := public._allowance_days(b.allowance_minutes, b.allowance_days);
  if now() - b.started_at > interval '5 minutes'
     and exists (select 1 from generate_series(1, 7) i where p_days[i] > cur[i]) then
    raise exception 'only your keyholder can give you more time';
  end if;
  if exists (select 1 from generate_series(1, 7) i where p_days[i] < cur[i]) then
    perform public._require_access(me, 'subscription required to make your lock stricter');
  end if;
  update public.blocks
     set allowance_minutes = (select max(x) from unnest(p_days) x),
         allowance_days = public._allowance_norm(p_days), allowance_set_at = now()
   where id = b.id returning * into b;
  perform public._event(me, b.id, 'allowance_set', jsonb_build_object('minutes', b.allowance_minutes, 'days', b.allowance_days));
  return b;
end $$;

-- ---------------------------------------------------------------------------
-- 5. Download my data, delete my account
-- ---------------------------------------------------------------------------
-- As in 0015, with Keyholder Plus in place of the StoreKit subscription. Store
-- transaction ids stay out, as before.
create or replace function public.export_my_data()
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user();
begin
  return jsonb_build_object(
    'exported_at', now(),
    'profile', (select to_jsonb(p) from public.profiles p where p.id = me),
    'streak', (select to_jsonb(s) from public.streaks s where s.user_id = me),
    'keyholder_plus', (select to_jsonb(e) from public.entitlements e where e.user_id = me),
    'billing_events', (select coalesce(jsonb_agg(jsonb_build_object(
                         'type', b.type, 'product_id', b.product_id, 'environment', b.environment,
                         'event_at', b.event_at, 'received_at', b.received_at, 'applied', b.applied,
                         'event', b.payload - 'transaction_id' - 'original_transaction_id')
                         order by b.received_at), '[]'::jsonb)
                         from public.billing_events b where b.user_id = me),
    'devices', (select coalesce(jsonb_agg(jsonb_build_object(
                  'id', d.id, 'created_at', d.created_at, 'last_heartbeat_at', d.last_heartbeat_at,
                  'has_push_token', d.apns_token is not null)), '[]'::jsonb)
                  from public.devices d where d.user_id = me),
    'keys', (select coalesce(jsonb_agg(to_jsonb(k) order by k.created_at), '[]'::jsonb)
               from public.keys k where k.holder_id = me or k.locked_id = me),
    'invites', (select coalesce(jsonb_agg(to_jsonb(i) - 'accepted_by' order by i.created_at), '[]'::jsonb)
                  from public.invites i where i.inviter_id = me),
    'blocks', (select coalesce(jsonb_agg(to_jsonb(b) order by b.started_at), '[]'::jsonb)
                 from public.blocks b where b.user_id = me),
    'requests', (select coalesce(jsonb_agg(to_jsonb(u) order by u.created_at), '[]'::jsonb)
                   from public.unlock_requests u where u.requester_id = me),
    'allowance_requests', (select coalesce(jsonb_agg(to_jsonb(a) order by a.created_at), '[]'::jsonb)
                             from public.allowance_requests a where a.requester_id = me),
    'nicknames', (select coalesce(jsonb_agg(to_jsonb(n)), '[]'::jsonb) from public.nicknames n where n.owner_id = me),
    'events', (select coalesce(jsonb_agg(to_jsonb(e) order by e.created_at), '[]'::jsonb)
                 from public.events e where e.user_id = me),
    'notifications', (select coalesce(jsonb_agg(to_jsonb(n) order by n.created_at), '[]'::jsonb)
                        from public.notifications n where n.user_id = me)
  );
end $$;

-- As in 0015, plus the billing log goes too. (The entitlement row goes with
-- the profile.) A subscription with the store keeps billing until it is
-- cancelled there; the app says so before deleting.
create or replace function public.prepare_account_deletion(p_user uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_now timestamptz := now(); v_name text := public._name(p_user); r record; released int := 0;
begin
  if v_name is null then raise exception 'unknown account'; end if;
  if exists (select 1 from public.blocks where user_id = p_user and status = 'active') then
    raise exception 'cannot delete your account while locked';
  end if;

  for r in select k.id as key_id, k.locked_id,
                  (select b.id from public.blocks b where b.user_id = k.locked_id and b.status = 'active' and b.key_id = k.id) as block_id
             from public.keys k where k.holder_id = p_user and k.status = 'active' loop
    if r.block_id is not null then
      perform public._end_block(r.block_id, 'orphaned', v_now);
      perform public._streak_orphan(r.locked_id, v_now);
      perform public._notify(r.locked_id, 'Your block was lifted',
        v_name || ' deleted their account, so nobody holds your key. Lock again with a new keyholder within 24 hours to keep your streak.',
        'BLOCK_ENDED', jsonb_build_object('reason', 'orphaned'));
      released := released + 1;
    else
      perform public._notify(r.locked_id, v_name || ' no longer holds your key',
        'They deleted their account. Invite someone else to hold your key.',
        'KEY_ENDED', jsonb_build_object('key_id', r.key_id));
    end if;
  end loop;

  for r in select k.id as key_id, k.holder_id from public.keys k where k.locked_id = p_user and k.status = 'active' loop
    perform public._notify(r.holder_id, v_name || ' deleted their account',
      'You no longer hold their key.', 'KEY_ENDED', jsonb_build_object('key_id', r.key_id));
  end loop;

  update public.keys set status = 'ended', ended_at = v_now, ended_reason = 'account_deleted'
   where status = 'active' and (holder_id = p_user or locked_id = p_user);

  delete from public.billing_events where user_id = p_user;

  return jsonb_build_object('ok', true, 'released', released);
end $$;

-- ---------------------------------------------------------------------------
-- 6. StoreKit leftovers
-- ---------------------------------------------------------------------------
drop function if exists public.record_subscription(uuid, text, text, text, timestamptz, boolean, text);
drop table if exists public.subscriptions;

-- ---------------------------------------------------------------------------
-- 7. Who may call what
-- ---------------------------------------------------------------------------
-- New functions start closed (0015). The two writers are for the edge
-- functions only; the helpers stay closed. Redefined functions keep their
-- grants.
revoke execute on function
  public._plus_active(uuid, timestamptz),
  public._granted(uuid, timestamptz),
  public._require_access(uuid, text),
  public._put_entitlement(uuid, text, text, text, text, text, text, timestamptz, boolean, timestamptz),
  public.apply_billing_event(text, text, uuid, timestamptz, text, timestamptz, timestamptz, text, text, text,
                             text, boolean, uuid[], jsonb),
  public.apply_billing_snapshot(uuid, timestamptz, text, text, text, timestamptz, boolean, text, text, text, text)
  from public, anon, authenticated;
grant execute on function
  public.apply_billing_event(text, text, uuid, timestamptz, text, timestamptz, timestamptz, text, text, text,
                             text, boolean, uuid[], jsonb),
  public.apply_billing_snapshot(uuid, timestamptz, text, text, text, timestamptz, boolean, text, text, text, text)
  to service_role;
