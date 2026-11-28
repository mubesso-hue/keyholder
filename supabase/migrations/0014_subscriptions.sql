-- Subscriptions.
--
-- Only locking your own apps needs a subscription (or its free week); holding
-- someone's key is free. The App Store is the source of truth: the app sends
-- each signed transaction to the verify-subscription edge function, Apple
-- sends renewals and expiries to appstore-notifications, and both write here
-- with the service role. Nothing in this file trusts the phone.
--
-- When a subscription ends during a block, the block carries on with all its
-- rules. Only starting a new one is refused.

-- Server-side switches, readable and writable only with the service role.
create table if not exists public.app_settings (
  key    text primary key,
  value  jsonb not null
);
alter table public.app_settings enable row level security;

-- Off until the paid build is in people's hands, so builds without a paywall
-- can still lock. Turn on with:
--   update public.app_settings set value = 'true' where key = 'billing_enforced';
insert into public.app_settings (key, value) values ('billing_enforced', 'false')
on conflict (key) do nothing;

create table if not exists public.subscriptions (
  user_id                  uuid primary key references public.profiles (id) on delete cascade,
  product_id               text not null,
  original_transaction_id  text not null unique,
  -- 'trial' and 'active' give access until expires_at; so does 'grace' (Apple
  -- is retrying a failed payment). 'expired' and 'revoked' (refunded) do not.
  status                   text not null check (status in ('trial', 'active', 'grace', 'expired', 'revoked')),
  expires_at               timestamptz,
  auto_renew               boolean not null default true,
  environment              text not null default 'Production',
  updated_at               timestamptz not null default now()
);
alter table public.subscriptions enable row level security;
create policy subscriptions_own on public.subscriptions for select to authenticated using (user_id = auth.uid());

-- Free access: testers, friends, the App Review account.
create table if not exists public.access_grants (
  user_id     uuid primary key references public.profiles (id) on delete cascade,
  until       timestamptz,            -- null = no end
  note        text,
  created_at  timestamptz not null default now()
);
alter table public.access_grants enable row level security;
create policy access_grants_own on public.access_grants for select to authenticated using (user_id = auth.uid());

grant select on public.subscriptions, public.access_grants to authenticated;
grant all on public.app_settings, public.subscriptions, public.access_grants to service_role;

create or replace function public._billing_enforced()
returns boolean language sql stable set search_path = public as $$
  select coalesce((select value = 'true'::jsonb from public.app_settings where key = 'billing_enforced'), false)
$$;

create or replace function public._has_access(p_user uuid, p_now timestamptz default now())
returns boolean language sql stable set search_path = public as $$
  select exists (select 1 from public.access_grants g
                  where g.user_id = p_user and (g.until is null or g.until > p_now))
      or exists (select 1 from public.subscriptions s
                  where s.user_id = p_user and s.status in ('trial', 'active', 'grace')
                    and s.expires_at > p_now)
$$;

-- What the app shows: whether locking is open to this account, and why.
create or replace function public._access_state(p_user uuid, p_now timestamptz default now())
returns jsonb language plpgsql stable set search_path = public as $$
declare s public.subscriptions; g public.access_grants; v_live boolean;
begin
  select * into s from public.subscriptions where user_id = p_user;
  select * into g from public.access_grants where user_id = p_user and (until is null or until > p_now);
  v_live := s.user_id is not null and s.status in ('trial', 'active', 'grace') and s.expires_at > p_now;
  return jsonb_build_object(
    'enforced', public._billing_enforced(),
    'has_access', v_live or g.user_id is not null,
    'kind', case when v_live then s.status
                 when g.user_id is not null then 'grant'
                 when s.user_id is not null then 'ended'
                 else 'none' end,
    'product_id', s.product_id,
    'expires_at', case when v_live or g.user_id is null then s.expires_at else g.until end,
    'auto_renew', coalesce(s.auto_renew, false)
  );
end $$;

-- Written by the edge functions after Apple's signature has been checked.
-- p_user is the account the purchase was made for (the transaction's account
-- token); Apple's notifications may omit it, and then the transaction is
-- matched to the account that already has it.
create or replace function public.record_subscription(
  p_user uuid,
  p_product_id text,
  p_original_transaction_id text,
  p_status text,
  p_expires_at timestamptz,
  p_auto_renew boolean,
  p_environment text
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_user uuid := p_user; v_owner uuid;
begin
  select user_id into v_owner from public.subscriptions where original_transaction_id = p_original_transaction_id;
  if v_user is null then v_user := v_owner; end if;
  if v_user is null then return jsonb_build_object('ok', false, 'reason', 'unknown subscription'); end if;
  if v_owner is not null and v_owner <> v_user then
    raise exception 'this purchase belongs to another account';
  end if;
  if not exists (select 1 from public.profiles where id = v_user) then
    return jsonb_build_object('ok', false, 'reason', 'unknown account');
  end if;

  insert into public.subscriptions as s
    (user_id, product_id, original_transaction_id, status, expires_at, auto_renew, environment, updated_at)
  values (v_user, p_product_id, p_original_transaction_id, p_status, p_expires_at,
          coalesce(p_auto_renew, true), coalesce(p_environment, 'Production'), now())
  on conflict (user_id) do update
     set product_id = excluded.product_id,
         original_transaction_id = excluded.original_transaction_id,
         status = excluded.status,
         expires_at = excluded.expires_at,
         auto_renew = excluded.auto_renew,
         environment = excluded.environment,
         updated_at = now()
   -- A live subscription is never replaced by an older, ended one (restoring
   -- on a phone that still remembers a lapsed purchase).
   where not (s.original_transaction_id <> excluded.original_transaction_id
              and s.status in ('trial', 'active', 'grace') and s.expires_at > now()
              and excluded.status in ('expired', 'revoked'))
     -- For the same subscription, older signed data never replaces newer: a
     -- transaction from before a refund can't undo the refund, and a late
     -- copy of an earlier period can't shorten the current one.
     and not (s.original_transaction_id = excluded.original_transaction_id
              and excluded.status <> 'revoked'
              and (coalesce(excluded.expires_at, '-infinity') < coalesce(s.expires_at, '-infinity')
                   or (s.status = 'revoked'
                       and coalesce(excluded.expires_at, '-infinity') <= coalesce(s.expires_at, '-infinity'))));

  perform public._event(v_user, null, 'subscription', jsonb_build_object(
    'status', p_status, 'product_id', p_product_id, 'expires_at', p_expires_at));
  return jsonb_build_object('ok', true, 'access', public._access_state(v_user));
end $$;

revoke execute on function public.record_subscription(uuid, text, text, text, timestamptz, boolean, text)
  from public, anon, authenticated;
grant execute on function public.record_subscription(uuid, text, text, text, timestamptz, boolean, text)
  to service_role;
revoke execute on function public._billing_enforced(), public._has_access(uuid, timestamptz),
  public._access_state(uuid, timestamptz) from public, anon, authenticated;

-- start_block: as in 0004, plus the subscription check.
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
  if public._billing_enforced() and not public._has_access(me) then
    raise exception 'subscription required';
  end if;
  if p_mode = 'selected' and coalesce(p_app_count, 0) + coalesce(p_category_count, 0) <= 0 then
    raise exception 'nothing selected';
  end if;
  if p_cooling_off_hours not between 12 and 72 then
    raise exception 'cooling off must be between 12 and 72 hours';
  end if;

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

-- Snapshot: as in 0010, plus `access`.
create or replace function public.me_snapshot()
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); v_now timestamptz := now(); held jsonb; r record; v_block_id uuid;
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
    'access', public._access_state(me, v_now)
  );
end $$;
