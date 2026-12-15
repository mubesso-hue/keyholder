-- Given time ends at midnight.
--
-- Time the keyholder gives used to stay in the balance until it was used, so
-- an hour given on Wednesday could still be opening apps on Sunday. Now it
-- ends at midnight, in the locked person's own time zone, on the day it can
-- first be used: the day it's given, or the day a focus time running then
-- ends. Whatever isn't used by then is gone. The daily allowance is separate
-- and unchanged.
--
-- * blocks.credit_expires_at says when the balance ends. Time given on the
--   same day shares it.
-- * The time zone comes from the phone: register_device now records it
--   (devices.tz). Before a phone has sent one, the focus-time zone is used,
--   then UTC.
-- * Every function that reads or changes the balance drops it first once it
--   has ended, and expire_given_time() does the same every minute, so the
--   keyholder's screen and the locked phone see it go.
-- * Everything-except blocks: a clock started with given time stops at
--   midnight, and time saved with Lock again ends at midnight too.
-- * Fixed windows from older app builds (_apply_decision) are unchanged.

alter table public.devices
  add column if not exists tz text;

alter table public.blocks
  add column if not exists credit_expires_at timestamptz;

-- The phone's time zone ---------------------------------------------------------

-- Same function with a fourth, optional argument. Builds that send three
-- arguments still match it.
drop function if exists public.register_device(text, uuid, text);

create or replace function public.register_device(
  p_apns_token text default null,
  p_device_id uuid default null,
  p_lang text default null,
  p_tz text default null
)
returns public.devices language plpgsql security definer set search_path = public as $$
declare
  me uuid := public._require_user();
  d public.devices;
  v_lang text := case when p_lang in ('en', 'fr') then p_lang end;
  v_tz text;
begin
  -- An unknown zone is ignored rather than refused: registering must not fail.
  if p_tz is not null and length(p_tz) <= 64 then
    begin
      perform now() at time zone p_tz;
      v_tz := p_tz;
    exception when others then
      v_tz := null;
    end;
  end if;
  if p_device_id is not null then
    update public.devices
       set apns_token = coalesce(p_apns_token, apns_token),
           lang = coalesce(v_lang, lang),
           tz = coalesce(v_tz, tz),
           updated_at = now()
     where id = p_device_id and user_id = me returning * into d;
    if d.id is not null then return d; end if;
  end if;
  insert into public.devices (user_id, apns_token, lang, tz) values (me, p_apns_token, v_lang, v_tz) returning * into d;
  return d;
end $$;

revoke execute on function public.register_device(text, uuid, text, text) from public, anon;
grant execute on function public.register_device(text, uuid, text, text) to authenticated;

-- The person's time zone: their phone's, else their focus times', else UTC.
create or replace function public._user_tz(p_user uuid)
returns text language sql stable set search_path = public as $$
  select coalesce(
    (select d.tz from public.devices d
      where d.user_id = p_user and d.tz is not null
      order by d.updated_at desc limit 1),
    (select p.focus_tz from public.profiles p where p.id = p_user),
    'UTC')
$$;

-- The first midnight after p_at where the person lives.
create or replace function public._next_midnight(p_user uuid, p_at timestamptz)
returns timestamptz language sql stable set search_path = public as $$
  select ((p_at at time zone t.tz)::date + 1)::timestamp at time zone t.tz
    from (select public._user_tz(p_user) as tz) t
$$;

-- Drops a balance whose day is over. Returns the block as it is now.
create or replace function public._expire_credit(p_block_id uuid, p_now timestamptz default now())
returns public.blocks language plpgsql set search_path = public as $$
declare b public.blocks; v_lost int;
begin
  select * into b from public.blocks where id = p_block_id for update;
  if b.id is null or b.credit_expires_at is null or b.credit_expires_at > p_now then return b; end if;
  v_lost := b.credit_seconds;
  update public.blocks set credit_seconds = 0, credit_expires_at = null
   where id = b.id returning * into b;
  if v_lost > 0 then
    perform public._event(b.user_id, b.id, 'credit_expired', jsonb_build_object('seconds', v_lost));
  end if;
  return b;
end $$;

-- Every minute: balances whose day is over go, so every screen shows it.
create or replace function public.expire_given_time(p_now timestamptz default now())
returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in select id from public.blocks
            where status = 'active' and credit_expires_at is not null and credit_expires_at <= p_now loop
    perform public._expire_credit(r.id, p_now);
    n := n + 1;
  end loop;
  return n;
end $$;

-- Giving, using and counting -----------------------------------------------------

create or replace function public.give_credit(p_locked_id uuid, p_minutes int)
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks; r public.unlock_requests;
        v_now timestamptz := now(); v_running boolean; v_until timestamptz; v_body text;
        v_focus_end timestamptz; v_start timestamptz; v_expires timestamptz;
begin
  if p_minutes is null or p_minutes < 1 or p_minutes > 1440 then
    raise exception 'minutes must be between 1 and 1440';
  end if;
  select bl.* into b
    from public.blocks bl join public.keys k on k.id = bl.key_id
   where bl.user_id = p_locked_id and bl.status = 'active' and k.holder_id = me
   for update of bl;
  if b.id is null then raise exception 'you do not hold an active block for that person'; end if;
  -- Yesterday's leftovers don't add to today's time.
  b := public._expire_credit(b.id, v_now);

  -- Record it as an answer to their request, or as time given unasked.
  select * into r from public.unlock_requests
   where block_id = b.id and status = 'pending' and kind = 'time' limit 1 for update;
  if r.id is null then
    insert into public.unlock_requests (block_id, requester_id, holder_id, requested_minutes, kind,
                                        status, decision, approved_minutes, created_at, decided_at)
    values (b.id, p_locked_id, me, null, 'time', 'approved', 'approved_timed', p_minutes, v_now, v_now);
  else
    update public.unlock_requests
       set status = 'approved', decision = 'approved_timed', approved_minutes = p_minutes, decided_at = v_now
     where id = r.id;
  end if;

  v_focus_end := public._focus_end_at(p_locked_id, v_now);
  v_start := coalesce(v_focus_end, v_now);
  -- Midnight on the day it can first be used. Time from earlier today keeps
  -- the same end; time given during a focus that runs past midnight keeps
  -- the later one.
  v_expires := greatest(coalesce(b.credit_expires_at, '-infinity'), public._next_midnight(p_locked_id, v_start));
  v_running := b.unlock_until is not null and b.unlock_until > v_now;
  if b.mode = 'selected' then
    -- The phone opens the apps and counts the minutes spent in them.
    update public.blocks set credit_seconds = credit_seconds + p_minutes * 60, credit_expires_at = v_expires
     where id = b.id returning * into b;
    if v_focus_end is not null then
      v_body := 'It''s yours from ' || public._focus_clock(p_locked_id, v_focus_end)
             || ', after your focus time. It only counts down while you''re using your apps.';
    else
      v_body := 'Your apps are open until midnight. It only counts down while you''re using them.';
    end if;
  elsif v_running then
    -- Never shortens a window that was already open.
    v_until := greatest(b.unlock_until,
                        least(public._focus_shift(p_locked_id, b.unlock_until, p_minutes * 60), v_expires));
    update public.blocks set unlock_until = v_until, credit_expires_at = v_expires
     where id = b.id returning * into b;
    perform public._streak_pause(p_locked_id, b.unlock_until, v_now);
    v_body := 'Added to the time you''re using now.';
  else
    -- Starts now, or when focus ends, with anything saved from today.
    v_until := least(public._focus_shift(p_locked_id, v_start, b.credit_seconds + p_minutes * 60), v_expires);
    update public.blocks
       set unlock_until = v_until, credit_seconds = 0, credit_session_started_at = v_now,
           credit_expires_at = v_expires
     where id = b.id returning * into b;
    perform public._streak_pause(p_locked_id, v_until, v_now);
    if v_focus_end is not null then
      v_body := 'Your apps open at ' || public._focus_clock(p_locked_id, v_focus_end) || ', after your focus time.';
    else
      v_body := 'Your apps are open now. Lock again any time to keep the rest until midnight.';
    end if;
  end if;

  perform public._event(p_locked_id, b.id, 'credit_given',
    jsonb_build_object('minutes', p_minutes, 'running', v_running, 'mode', b.mode,
                       'focus_until', v_focus_end, 'expires_at', v_expires));
  perform public._notify(p_locked_id,
    public._name(me) || ' gave you ' || public._fmt_minutes(p_minutes), v_body,
    'CREDIT_GIVEN', jsonb_build_object('block_id', b.id, 'minutes', p_minutes));
  return b;
end $$;

-- Everything-except: time saved with Lock again opens the apps, until midnight at most.
create or replace function public.use_credit()
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks; v_now timestamptz := now(); v_until timestamptz;
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  b := public._expire_credit(b.id, v_now);
  if b.unlock_until is not null and b.unlock_until > v_now then raise exception 'already using time'; end if;
  if b.credit_seconds <= 0 then raise exception 'no time to use'; end if;
  if public._focus_end_at(me, v_now) is not null then raise exception 'focus time'; end if;

  v_until := public._focus_shift(me, v_now, b.credit_seconds);
  if b.credit_expires_at is not null then v_until := least(v_until, b.credit_expires_at); end if;
  update public.blocks
     set unlock_until = v_until, credit_seconds = 0, credit_session_started_at = v_now
   where id = b.id returning * into b;
  perform public._streak_pause(me, v_until, v_now);
  perform public._event(me, b.id, 'credit_started', jsonb_build_object('until', v_until));
  return b;
end $$;

-- Picked apps: the phone reports the running total of given time it counted.
-- Once the day's balance is gone, late reports take nothing more off.
create or replace function public._credit_used(p_user uuid, p_block_id uuid, p_used_seconds int,
                                               p_now timestamptz default now())
returns public.blocks language plpgsql set search_path = public as $$
declare b public.blocks; v_delta int;
begin
  select * into b from public.blocks where user_id = p_user and status = 'active' for update;
  if b.id is null or b.id is distinct from p_block_id then return b; end if;
  b := public._expire_credit(b.id, p_now);
  if p_used_seconds is null or p_used_seconds <= b.credit_used_seconds then return b; end if;

  v_delta := least(p_used_seconds - b.credit_used_seconds, b.credit_seconds);
  update public.blocks
     set credit_used_seconds = p_used_seconds, credit_seconds = credit_seconds - v_delta
   where id = b.id returning * into b;
  if v_delta > 0 then
    update public.streaks set paused_seconds = paused_seconds + v_delta, updated_at = p_now
     where user_id = p_user and started_at is not null;
    perform public._event(p_user, b.id, 'credit_used',
      jsonb_build_object('seconds', v_delta, 'left', b.credit_seconds));
  end if;
  return b;
end $$;

-- The locked phone's own channel now also says when given time ends.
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
    if v_block is not null then
      b := public._expire_credit(v_block, now());
    end if;
    return jsonb_build_object(
      'ok', true, 'active', v_block is not null, 'server_time', now(),
      'block_id', b.id, 'mode', b.mode,
      'credit_seconds', b.credit_seconds, 'credit_used_seconds', b.credit_used_seconds,
      'credit_expires_at', extract(epoch from b.credit_expires_at),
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

-- What is already given ends tonight -----------------------------------------------
-- Balances from before this change get until the coming midnight, so nobody
-- loses time the moment it ships.
update public.blocks b
   set credit_expires_at = public._next_midnight(b.user_id, now())
 where b.status = 'active' and b.credit_seconds > 0 and b.credit_expires_at is null;

-- Privileges ---------------------------------------------------------------------
revoke execute on function
  public._user_tz(uuid), public._next_midnight(uuid, timestamptz),
  public._expire_credit(uuid, timestamptz), public.expire_given_time(timestamptz)
from public, anon, authenticated;
grant execute on function public.expire_given_time(timestamptz) to service_role;

-- Every minute, beside keyholder_tick.
do $$
begin
  perform cron.unschedule('keyholder_given_time')
    where exists (select 1 from cron.job where jobname = 'keyholder_given_time');
  perform cron.schedule('keyholder_given_time', '* * * * *', 'select public.expire_given_time()');
exception when others then
  raise notice 'pg_cron not available here (%). On Supabase run: select cron.schedule(''keyholder_given_time'', ''* * * * *'', ''select public.expire_given_time()'');', sqlerrm;
end $$;
