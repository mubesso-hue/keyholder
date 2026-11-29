-- Hardening for a public release.
--
--  1. Account deletion that works, and can't be used to slip out of a block.
--  2. Download my data.
--  3. Invite codes from a cryptographic source, with a limit on guessing.
--  4. A former keyholder stops seeing the person's data when the key ends.
--  5. The push webhook can carry a shared secret.
--  6. A nudge for requests left waiting, expiry for stale allowance requests,
--     cleanup of old device rows.
--  7. A demo keyholder, so App Review can try the app with one phone.
--  8. Nothing in the schema is callable without signing in.

-- ---------------------------------------------------------------------------
-- 1. Account deletion
-- ---------------------------------------------------------------------------
-- These two references had no ON DELETE, so deleting anyone who had ever held
-- a key or accepted an invite failed.
alter table public.blocks alter column key_id drop not null;
alter table public.blocks drop constraint if exists blocks_key_id_fkey;
alter table public.blocks add constraint blocks_key_id_fkey
  foreign key (key_id) references public.keys (id) on delete set null;

alter table public.invites drop constraint if exists invites_accepted_by_fkey;
alter table public.invites add constraint invites_accepted_by_fkey
  foreign key (accepted_by) references public.profiles (id) on delete set null;

-- Sign in with Apple refresh tokens, kept only so the delete-account function
-- can revoke them. Service role only.
create table if not exists public.apple_tokens (
  user_id        uuid primary key references public.profiles (id) on delete cascade,
  refresh_token  text not null,
  updated_at     timestamptz not null default now()
);
alter table public.apple_tokens enable row level security;
revoke all on public.apple_tokens from anon, authenticated;
grant all on public.apple_tokens to service_role;

-- Run by the delete-account edge function just before it deletes the auth
-- user. Refuses while the person is locked: the block has to end first
-- (their keyholder, or emergency unlock). People whose key they hold are
-- released and told, the same way as when a keyholder breaks glass.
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

  return jsonb_build_object('ok', true, 'released', released);
end $$;

-- ---------------------------------------------------------------------------
-- 2. Download my data
-- ---------------------------------------------------------------------------
create or replace function public.export_my_data()
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user();
begin
  return jsonb_build_object(
    'exported_at', now(),
    'profile', (select to_jsonb(p) from public.profiles p where p.id = me),
    'streak', (select to_jsonb(s) from public.streaks s where s.user_id = me),
    'subscription', (select to_jsonb(s) - 'original_transaction_id' from public.subscriptions s where s.user_id = me),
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

-- ---------------------------------------------------------------------------
-- 3. Invites
-- ---------------------------------------------------------------------------
-- Wrong codes, counted per person. Kept for an hour.
create table if not exists public.invite_attempts (
  user_id  uuid not null references public.profiles (id) on delete cascade,
  at       timestamptz not null default now()
);
create index if not exists invite_attempts_user_idx on public.invite_attempts (user_id, at);
alter table public.invite_attempts enable row level security;
revoke all on public.invite_attempts from anon, authenticated;
grant all on public.invite_attempts to service_role;

create or replace function public._invite_guard(p_user uuid)
returns void language plpgsql set search_path = public as $$
begin
  if (select count(*) from public.invite_attempts where user_id = p_user and at > now() - interval '1 hour') >= 10 then
    raise exception 'too many wrong codes, try again in an hour';
  end if;
end $$;

create or replace function public.create_invite(p_mode public.invite_mode)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare me uuid := public._require_user(); v_code text; i int := 0; v_bytes bytea;
begin
  if (select count(*) from public.invites where inviter_id = me and created_at > now() - interval '1 day') >= 30 then
    raise exception 'too many invites today';
  end if;
  loop
    -- 8 characters from a 32-letter alphabet: 5 bits each, so no modulo bias.
    v_bytes := gen_random_bytes(8);
    select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', (get_byte(v_bytes, n) & 31) + 1, 1), '')
      into v_code from generate_series(0, 7) n;
    begin
      insert into public.invites (code, inviter_id, mode) values (v_code, me, p_mode);
      return v_code;
    exception when unique_violation then
      i := i + 1;
      if i > 10 then raise exception 'could not allocate invite code'; end if;
    end;
  end loop;
end $$;

-- Preview for the accept screen. Unknown, used and expired codes all look the
-- same (null), and each one counts as a wrong guess. (A raise would roll the
-- count back, so "not found" is a value here, not an error.)
create or replace function public.get_invite(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); v public.invites; v_code text := upper(trim(p_code));
begin
  perform public._invite_guard(me);
  if v_code = public._demo_code() then
    return jsonb_build_object('code', v_code, 'mode', 'i_hold_yours', 'inviter_id', public._demo_holder(),
                              'inviter_name', public._name(public._demo_holder()), 'usable', true);
  end if;
  select * into v from public.invites where code = v_code;
  if v.code is null or v.accepted_at is not null or v.expires_at <= now() then
    insert into public.invite_attempts (user_id) values (me);
    return null;
  end if;
  return jsonb_build_object(
    'code', v.code,
    'mode', v.mode,
    'inviter_id', v.inviter_id,
    'inviter_name', public._name(v.inviter_id),
    'usable', v.inviter_id <> me
  );
end $$;

create or replace function public.accept_invite(p_code text)
returns setof public.keys language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); v public.invites; k public.keys; v_code text := upper(trim(p_code));
begin
  perform public._invite_guard(me);

  -- The demo keyholder (section 7).
  if v_code = public._demo_code() then
    begin
      insert into public.keys (holder_id, locked_id) values (public._demo_holder(), me) returning * into k;
    exception when unique_violation then
      raise exception 'someone already holds that key';
    end;
    insert into public.access_grants (user_id, until, note) values (me, now() + interval '30 days', 'demo')
    on conflict (user_id) do nothing;
    return next k;
    return;
  end if;

  select * into v from public.invites where code = v_code for update;
  if v.code is null then
    -- Returns no keys instead of raising, so the wrong guess stays counted.
    insert into public.invite_attempts (user_id) values (me);
    return;
  end if;
  if v.accepted_at is not null then raise exception 'invite already used'; end if;
  if v.expires_at <= now() then raise exception 'invite expired'; end if;
  if v.inviter_id = me then raise exception 'cannot accept your own invite'; end if;

  begin
    if v.mode in ('hold_mine', 'mutual') then
      insert into public.keys (holder_id, locked_id) values (me, v.inviter_id) returning * into k;
      return next k;
    end if;
    if v.mode in ('i_hold_yours', 'mutual') then
      insert into public.keys (holder_id, locked_id) values (v.inviter_id, me) returning * into k;
      return next k;
    end if;
  exception when unique_violation then
    raise exception 'someone already holds that key';
  end;

  update public.invites set accepted_by = me, accepted_at = now() where code = v.code;
  perform public._event(me, null, 'invite_accepted', jsonb_build_object('inviter_id', v.inviter_id, 'mode', v.mode));
  perform public._notify(v.inviter_id, public._name(me) || ' accepted your invite',
    case v.mode
      when 'hold_mine' then 'They now hold your key.'
      when 'i_hold_yours' then 'You now hold their key.'
      else 'You are in a mutual pact.' end,
    'INVITE_ACCEPTED', jsonb_build_object('user_id', me, 'mode', v.mode));
  return;
end $$;

-- ---------------------------------------------------------------------------
-- 4. A key that has ended no longer opens anything
-- ---------------------------------------------------------------------------
create or replace function public.is_holder_of(p_locked uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.keys
                  where holder_id = auth.uid() and locked_id = p_locked and status = 'active')
$$;

create or replace function public.is_related_to(p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select p_user = auth.uid() or exists (
    select 1 from public.keys
     where status = 'active'
       and ((holder_id = auth.uid() and locked_id = p_user) or (locked_id = auth.uid() and holder_id = p_user)))
$$;

-- key_history, as in 0009, for the current keyholder only. The body is reused
-- by renaming the old function and checking the key first.
alter function public.key_history(uuid) rename to _key_history_any;
revoke execute on function public._key_history_any(uuid) from public, anon, authenticated;

create or replace function public.key_history(p_locked_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user();
begin
  if not exists (select 1 from public.keys
                  where holder_id = me and locked_id = p_locked_id and status = 'active') then
    raise exception 'you do not hold that key';
  end if;
  return public._key_history_any(p_locked_id);
end $$;

-- ---------------------------------------------------------------------------
-- 5. Push webhook secret
-- ---------------------------------------------------------------------------
-- Set the same value as the function's PUSH_WEBHOOK_SECRET:
--   insert into public.app_settings (key, value) values ('push_webhook_secret', '"<value>"')
--   on conflict (key) do update set value = excluded.value;
create or replace function public.notify_send_push()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_secret text;
begin
  -- Outside Supabase (local tests) pg_net is absent; deliver nothing.
  if not exists (select 1 from pg_extension where extname = 'pg_net') then
    return new;
  end if;
  select value #>> '{}' into v_secret from public.app_settings where key = 'push_webhook_secret';
  perform net.http_post(
    url := 'https://apatxdwaozoozkigrgbt.supabase.co/functions/v1/send-push',
    headers := jsonb_strip_nulls(jsonb_build_object(
      'Content-Type', 'application/json', 'x-webhook-secret', v_secret)),
    body := jsonb_build_object('type', 'INSERT', 'table', 'notifications',
                               'record', jsonb_build_object('id', new.id)),
    timeout_milliseconds := 5000
  );
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- 6 and 7. The minute tick: nudges, expiry, cleanup, and the demo keyholder
-- ---------------------------------------------------------------------------
alter table public.unlock_requests add column if not exists nudged_at timestamptz;

-- The demo keyholder is an ordinary account named in app_settings:
--   'demo_holder_id' : its user id        'demo_code' : the code that pairs with it
-- Entering that code under "Enter a code" gives you the demo keyholder and
-- 30 days of access. It answers every request by itself (see cron_tick).
-- Unset (the default), none of this does anything.
create or replace function public._demo_holder()
returns uuid language sql stable set search_path = public as $$
  select (value #>> '{}')::uuid from public.app_settings where key = 'demo_holder_id'
$$;

create or replace function public._demo_code()
returns text language sql stable set search_path = public as $$
  select case when public._demo_holder() is null then null
              else upper(nullif(value #>> '{}', '')) end
    from public.app_settings where key = 'demo_code'
$$;

create or replace function public.cron_tick()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_now timestamptz := now(); r record; completed int := 0; flagged int := 0; expired int := 0;
        nudged int := 0; v_demo uuid := public._demo_holder();
begin
  for r in select id from public.blocks where status = 'active' and break_glass_ends_at is not null and break_glass_ends_at <= v_now loop
    begin
      perform public._complete_break_glass(r.id, v_now);
      completed := completed + 1;
    exception when others then
      perform public._event((select user_id from public.blocks where id = r.id), r.id, 'cron_error', jsonb_build_object('message', sqlerrm));
    end;
  end loop;

  -- Missed heartbeat: mark unverified and tell the keyholder once.
  for r in select b.*, public._holder_of_block(b) as holder_id
             from public.blocks b
            where b.status = 'active' and b.last_heartbeat_at < v_now - interval '12 hours' and not b.heartbeat_alerted loop
    update public.blocks set verified = false, heartbeat_alerted = true where id = r.id;
    perform public._notify(r.holder_id, public._name(r.user_id) || '''s phone has gone quiet',
      'No check-in for 12 hours. Their streak is unverified until the app opens again.',
      'HEARTBEAT_MISSED', jsonb_build_object('user_id', r.user_id, 'block_id', r.id));
    flagged := flagged + 1;
  end loop;

  -- The demo keyholder answers what it is asked, as the keyholder would.
  if v_demo is not null then
    perform set_config('request.jwt.claim.sub', v_demo::text, true);
    for r in select id, kind, coalesce(requested_minutes, 15) as minutes from public.unlock_requests
              where holder_id = v_demo and status = 'pending' loop
      begin
        if r.kind = 'apps' then
          perform public.decide_app_change(r.id, true);
        else
          perform public.decide_unlock(r.id, 'approved_timed', r.minutes);
        end if;
      exception when others then null;
      end;
    end loop;
    for r in select id from public.allowance_requests where holder_id = v_demo and status = 'pending' loop
      begin
        perform public.decide_allowance(r.id, true);
      exception when others then null;
      end;
    end loop;
    perform set_config('request.jwt.claim.sub', '', true);
  end if;

  -- A request that has waited an hour: one more nudge to the keyholder.
  for r in select u.id, u.holder_id, u.requester_id from public.unlock_requests u
            where u.status = 'pending' and u.kind = 'time' and u.nudged_at is null
              and u.created_at < v_now - interval '1 hour' loop
    update public.unlock_requests set nudged_at = v_now where id = r.id;
    perform public._notify(r.holder_id, public._name(r.requester_id) || ' is still waiting',
      'They asked for time an hour ago. Open Keyholder to answer.',
      'UNLOCK_REQUEST', jsonb_build_object('request_id', r.id, 'user_id', r.requester_id));
    nudged := nudged + 1;
  end loop;

  update public.unlock_requests set status = 'expired', decided_at = v_now
   where status = 'pending' and created_at < v_now - interval '24 hours';
  get diagnostics expired = row_count;

  update public.allowance_requests set status = 'cancelled', decided_at = v_now
   where status = 'pending' and created_at < v_now - interval '7 days';

  -- Housekeeping, once an hour.
  if extract(minute from v_now)::int = 7 then
    delete from public.invite_attempts where at < v_now - interval '1 hour';
    delete from public.devices d
     where d.updated_at < v_now - interval '180 days'
       and not exists (select 1 from public.blocks b where b.user_id = d.user_id and b.status = 'active');
  end if;

  return jsonb_build_object('completed_break_glass', completed, 'flagged_heartbeats', flagged,
                            'expired_requests', expired, 'nudged', nudged);
end $$;

-- device_event, as in 0013, with two changes for the monitor extension:
--   * 'break_glass_done' when the block is already over (the minute tick got
--     there first) answers ok instead of failing, so the phone lifts its
--     shields. A block that is on and not yet due still refuses.
--   * 'status' says whether the device's account has a block on, and what
--     time the keyholder has given, so the locked-app page can open the apps
--     itself instead of sending people to the app first.
--   * 'use_time' starts time saved earlier (everything-except blocks), from
--     the button on the locked-app page.
create or replace function public.device_event(p_secret text, p_type text, p_payload jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare d public.devices; r public.unlock_requests; v_block uuid; b public.blocks;
begin
  select * into d from public.devices where device_secret = p_secret;
  if d.id is null then raise exception 'unknown device' using errcode = '42501'; end if;
  update public.devices set last_heartbeat_at = now(), updated_at = now() where id = d.id;
  select id into v_block from public.blocks where user_id = d.user_id and status = 'active';

  if p_type = 'use_time' then
    if v_block is null then raise exception 'not locked'; end if;
    perform set_config('request.jwt.claim.sub', d.user_id::text, true);
    perform public.use_credit();
    perform set_config('request.jwt.claim.sub', '', true);
  end if;
  if p_type in ('status', 'use_time') then
    select * into b from public.blocks where id = v_block;
    return jsonb_build_object(
      'ok', true, 'active', v_block is not null, 'server_time', now(),
      'block_id', b.id, 'mode', b.mode,
      'credit_seconds', b.credit_seconds, 'credit_used_seconds', b.credit_used_seconds,
      'unlock_until', extract(epoch from b.unlock_until),
      'waiting', exists (select 1 from public.unlock_requests u
                          where u.requester_id = d.user_id and u.status = 'pending' and u.kind = 'time'));
  elsif p_type = 'heartbeat' then
    perform public._event(d.user_id, v_block, 'extension_heartbeat', p_payload);
    perform public._heartbeat(d.user_id, true, coalesce((p_payload ->> 'shielded')::boolean, true));
    return jsonb_build_object('ok', true);
  elsif p_type = 'request_unlock' then
    r := public._request_unlock(d.user_id, (p_payload ->> 'minutes')::int, 'shield');
    return jsonb_build_object('ok', true, 'request_id', r.id);
  elsif p_type = 'revoked' then
    perform public._report_revocation(d.user_id);
    return jsonb_build_object('ok', true);
  elsif p_type = 'break_glass_done' then
    if v_block is null then
      return jsonb_build_object('ok', true, 'already_ended', true);
    end if;
    perform public._complete_break_glass(v_block);
    return jsonb_build_object('ok', true);
  elsif p_type = 'credit_used' then
    perform public._credit_used(d.user_id, (p_payload ->> 'block_id')::uuid, (p_payload ->> 'used_seconds')::int);
    return jsonb_build_object('ok', true);
  end if;
  raise exception 'unknown event type %', p_type;
end $$;

-- ---------------------------------------------------------------------------
-- 8. Who may call what
-- ---------------------------------------------------------------------------
-- Nothing is callable by anonymous or by default. Signed-in users get the
-- public RPCs (every one starts with _require_user); helpers whose names start
-- with an underscore, triggers and the service-role entry points stay closed.
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, p.proname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.prokind = 'f'
              and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e') loop
    execute format('revoke execute on function %s from public, anon', f.sig);
    if f.proname like '\_%' or f.proname in
       ('cron_tick', 'device_event', 'notify_send_push', 'handle_new_user',
        'record_subscription', 'prepare_account_deletion') then
      execute format('revoke execute on function %s from authenticated', f.sig);
    else
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
  end loop;
end $$;

grant execute on function public.prepare_account_deletion(uuid), public.cron_tick(),
  public.device_event(text, text, jsonb) to service_role;

-- Functions added later start closed too. (Without IN SCHEMA: a per-schema
-- rule can't take away PostgreSQL's built-in grant to PUBLIC.)
alter default privileges revoke execute on functions from public;
alter default privileges in schema public revoke execute on functions from anon;
