-- Focus times: daily windows when every blocked app stays shut, whatever
-- allowance or given time is left.
--
-- The phone enforces them: it knows the windows and keeps its own clock. The
-- server keeps a copy so that they survive a new phone, so the keyholder can
-- see that someone is in focus, and so that time given during focus starts
-- when focus ends. A clock of given time that runs into a focus time pauses
-- through it: the time comes back after.
--
-- They belong to the person, not to one block: set once, they apply to every
-- lock. The locked person changes them freely, on or off, at any time.
--
-- A window is {"days": [0..6, Monday first], "start": minute, "end": minute},
-- minutes after midnight in the phone's time zone. An end at or before the
-- start runs past midnight; the days are the days it starts on.

alter table public.profiles
  add column if not exists focus_on boolean not null default false,
  add column if not exists focus_windows jsonb not null default '[]'::jsonb,
  add column if not exists focus_tz text;

-- Checked and tidied windows, or an error a person can read.
create or replace function public._focus_check(p_windows jsonb)
returns jsonb language plpgsql immutable set search_path = public as $$
declare w jsonb; v_out jsonb := '[]'::jsonb; v_days int[]; v_start int; v_end int; v_len int;
begin
  if p_windows is null or p_windows = 'null'::jsonb then return v_out; end if;
  if jsonb_typeof(p_windows) <> 'array' then raise exception 'focus times are not valid'; end if;
  if jsonb_array_length(p_windows) > 6 then raise exception 'at most 6 focus times'; end if;
  for w in select value from jsonb_array_elements(p_windows) loop
    if jsonb_typeof(w) <> 'object' or jsonb_typeof(w->'days') <> 'array'
       or jsonb_typeof(w->'start') <> 'number' or jsonb_typeof(w->'end') <> 'number' then
      raise exception 'focus times are not valid';
    end if;
    v_start := (w->>'start')::numeric::int;
    v_end := (w->>'end')::numeric::int;
    if v_start not between 0 and 1439 or v_end not between 0 and 1439 then
      raise exception 'focus times are not valid';
    end if;
    if exists (select 1 from jsonb_array_elements(w->'days') x where jsonb_typeof(x.value) <> 'number') then
      raise exception 'focus times are not valid';
    end if;
    select array_agg(distinct d order by d) into v_days
      from (select (value #>> '{}')::numeric::int as d from jsonb_array_elements(w->'days')) x;
    if v_days is null or exists (select 1 from unnest(v_days) d where d not between 0 and 6) then
      raise exception 'pick at least one day for each focus time';
    end if;
    v_len := (v_end - v_start + 1440) % 1440;
    if v_len < 15 then raise exception 'a focus time lasts at least 15 minutes'; end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('days', to_jsonb(v_days), 'start', v_start, 'end', v_end));
  end loop;
  return v_out;
end $$;

-- The person's focus times, from the app's settings. Free at any time.
-- Returns them as stored; the app reads the block again afterwards, since a
-- clock of given time can move.
create or replace function public.set_focus_times(p_on boolean, p_windows jsonb, p_tz text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); v_windows jsonb := public._focus_check(p_windows);
        p public.profiles; b public.blocks; v_now timestamptz := now(); v_left numeric; v_until timestamptz;
begin
  if coalesce(p_on, false) and jsonb_array_length(v_windows) = 0 then
    raise exception 'add a focus time first';
  end if;
  if p_tz is not null then
    begin
      perform now() at time zone p_tz;
    exception when others then
      raise exception 'unknown time zone';
    end;
  end if;

  -- A clock of given time that's running, or waiting for focus to end, keeps
  -- the same open time under the new focus times: what's left of it now,
  -- less the focus it was going to pause through, laid out again.
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is not null and b.unlock_until > v_now then
    v_left := extract(epoch from b.unlock_until - v_now) - public._focus_overlap(me, v_now, b.unlock_until);
  end if;

  update public.profiles
     set focus_on = coalesce(p_on, false), focus_windows = v_windows, focus_tz = coalesce(p_tz, focus_tz)
   where id = me returning * into p;

  if v_left is not null then
    v_until := public._focus_shift(me, v_now, greatest(v_left, 0));
    if v_until is distinct from b.unlock_until then
      update public.blocks set unlock_until = v_until where id = b.id;
      perform public._streak_pause(me, v_until, v_now);
    end if;
  end if;
  if b.id is not null then
    perform public._event(me, b.id, 'focus_changed',
      jsonb_build_object('on', p.focus_on, 'windows', jsonb_array_length(v_windows), 'unlock_until', v_until));
  end if;
  return jsonb_build_object('focus_on', p.focus_on, 'focus_windows', p.focus_windows, 'focus_tz', p.focus_tz);
end $$;

-- Every focus time of the person that overlaps [p_from, p_to), whole, joined
-- where they touch. Empty when focus times are off.
create or replace function public._focus_ranges(p_user uuid, p_from timestamptz, p_to timestamptz)
returns tstzmultirange language sql stable set search_path = public as $$
  select coalesce(range_agg(r), '{}'::tstzmultirange)
    from (
      select tstzrange(
               (d + make_interval(mins => (w->>'start')::int)) at time zone p.focus_tz,
               (d + make_interval(mins => (w->>'end')::int)
                  + case when (w->>'end')::int <= (w->>'start')::int then interval '1 day' else interval '0' end)
                 at time zone p.focus_tz) as r
        from public.profiles p
       cross join lateral jsonb_array_elements(p.focus_windows) w
       cross join lateral generate_series(((p_from at time zone p.focus_tz)::date - 1)::timestamp,
                                          ((p_to at time zone p.focus_tz)::date + 1)::timestamp,
                                          interval '1 day') d
       where p.id = p_user and p.focus_on and p.focus_tz is not null
         and (extract(isodow from d)::int - 1) in
             (select (value #>> '{}')::int from jsonb_array_elements(w->'days'))
    ) x
   where r && tstzrange(p_from, p_to)
$$;

-- When the focus time going on at p_at ends; null when there is none.
create or replace function public._focus_end_at(p_user uuid, p_at timestamptz default now())
returns timestamptz language sql stable set search_path = public as $$
  select upper(r) from unnest(public._focus_ranges(p_user, p_at, p_at + interval '2 days')) r
   where r @> p_at
$$;

-- When p_seconds of open time starting at p_start end, if the clock pauses
-- through every focus time on the way.
create or replace function public._focus_shift(p_user uuid, p_start timestamptz, p_seconds numeric)
returns timestamptz language plpgsql stable set search_path = public as $$
declare t timestamptz := p_start; v_left numeric := greatest(p_seconds, 0); r tstzrange;
begin
  for r in select x from unnest(public._focus_ranges(p_user, p_start,
                     p_start + make_interval(secs => v_left) + interval '8 days')) x order by lower(x) loop
    if upper(r) <= t then continue; end if;
    if lower(r) > t then
      exit when lower(r) >= t + make_interval(secs => v_left);
      v_left := v_left - extract(epoch from lower(r) - t);
    end if;
    t := upper(r);
  end loop;
  return t + make_interval(secs => v_left);
end $$;

-- Seconds of focus time between p_from and p_to.
create or replace function public._focus_overlap(p_user uuid, p_from timestamptz, p_to timestamptz)
returns int language sql stable set search_path = public as $$
  select case when p_to <= p_from then 0 else
    coalesce((select sum(extract(epoch from upper(x) - lower(x)))
                from unnest(public._focus_ranges(p_user, p_from, p_to)
                            * tstzmultirange(tstzrange(p_from, p_to))) x), 0)::int end
$$;

-- "17:00" in the person's own time zone.
create or replace function public._focus_clock(p_user uuid, p_at timestamptz)
returns text language sql stable set search_path = public as $$
  select to_char(p_at at time zone coalesce(p.focus_tz, 'UTC'), 'HH24:MI')
    from public.profiles p where p.id = p_user
$$;

-- ---------------------------------------------------------------------------
-- Given time and focus
-- ---------------------------------------------------------------------------

-- As in 0013. On a block of picked apps the phone counts the minutes used, and
-- shut apps aren't used, so nothing changes there but the message. A running
-- clock (every app but a few) starts when focus ends and pauses through focus.
create or replace function public.give_credit(p_locked_id uuid, p_minutes int)
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks; r public.unlock_requests;
        v_now timestamptz := now(); v_running boolean; v_until timestamptz; v_body text;
        v_focus_end timestamptz; v_start timestamptz;
begin
  if p_minutes is null or p_minutes < 1 or p_minutes > 1440 then
    raise exception 'minutes must be between 1 and 1440';
  end if;
  select bl.* into b
    from public.blocks bl join public.keys k on k.id = bl.key_id
   where bl.user_id = p_locked_id and bl.status = 'active' and k.holder_id = me
   for update of bl;
  if b.id is null then raise exception 'you do not hold an active block for that person'; end if;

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
  v_running := b.unlock_until is not null and b.unlock_until > v_now;
  if b.mode = 'selected' then
    -- The phone opens the apps and counts the minutes spent in them.
    update public.blocks set credit_seconds = credit_seconds + p_minutes * 60
     where id = b.id returning * into b;
    if v_focus_end is not null then
      v_body := 'It''s yours from ' || public._focus_clock(p_locked_id, v_focus_end)
             || ', after your focus time. It only counts down while you''re using your apps.';
    else
      v_body := 'Your apps are open. It only counts down while you''re using them.';
    end if;
  elsif v_running then
    v_until := public._focus_shift(p_locked_id, b.unlock_until, p_minutes * 60);
    update public.blocks set unlock_until = v_until
     where id = b.id returning * into b;
    perform public._streak_pause(p_locked_id, b.unlock_until, v_now);
    v_body := 'Added to the time you''re using now.';
  else
    -- Starts now, or when focus ends, with anything saved from before.
    v_start := coalesce(v_focus_end, v_now);
    v_until := public._focus_shift(p_locked_id, v_start, b.credit_seconds + p_minutes * 60);
    update public.blocks
       set unlock_until = v_until, credit_seconds = 0, credit_session_started_at = v_now
     where id = b.id returning * into b;
    perform public._streak_pause(p_locked_id, v_until, v_now);
    if v_focus_end is not null then
      v_body := 'Your apps open at ' || public._focus_clock(p_locked_id, v_focus_end) || ', after your focus time.';
    else
      v_body := 'Your apps are open now. Lock again any time to keep the rest for later.';
    end if;
  end if;

  perform public._event(p_locked_id, b.id, 'credit_given',
    jsonb_build_object('minutes', p_minutes, 'running', v_running, 'mode', b.mode,
                       'focus_until', v_focus_end));
  perform public._notify(p_locked_id,
    public._name(me) || ' gave you ' || public._fmt_minutes(p_minutes), v_body,
    'CREDIT_GIVEN', jsonb_build_object('block_id', b.id, 'minutes', p_minutes));
  return b;
end $$;

-- As in 0012: the locked person starts their saved time. Not during focus; a
-- focus time later on pauses the clock.
create or replace function public.use_credit()
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks; v_now timestamptz := now(); v_until timestamptz;
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  if b.unlock_until is not null and b.unlock_until > v_now then raise exception 'already using time'; end if;
  if b.credit_seconds <= 0 then raise exception 'no time to use'; end if;
  if public._focus_end_at(me, v_now) is not null then raise exception 'focus time'; end if;

  v_until := public._focus_shift(me, v_now, b.credit_seconds);
  update public.blocks
     set unlock_until = v_until, credit_seconds = 0, credit_session_started_at = v_now
   where id = b.id returning * into b;
  perform public._streak_pause(me, v_until, v_now);
  perform public._event(me, b.id, 'credit_started', jsonb_build_object('until', v_until));
  return b;
end $$;

-- As in 0012: what's left goes back to saved time, less any focus time still
-- ahead before the clock's end (that part was never open time).
create or replace function public.stop_credit()
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks; v_now timestamptz := now(); v_left int;
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  if b.unlock_until is null or b.unlock_until <= v_now then return b; end if;

  v_left := floor(extract(epoch from (b.unlock_until - v_now)))::int
            - public._focus_overlap(me, v_now, b.unlock_until);
  update public.blocks
     set credit_seconds = credit_seconds + greatest(v_left, 0), unlock_until = null, credit_session_started_at = null
   where id = b.id returning * into b;
  -- The streak pause ends now instead of at the old end time.
  update public.streaks set pause_until = v_now, updated_at = v_now
   where user_id = me and pause_started_at is not null and pause_until > v_now;
  perform public._streak_settle(me, v_now);
  perform public._event(me, b.id, 'credit_stopped', jsonb_build_object('seconds_left', v_left));
  return b;
end $$;

-- As in 0005, for apps that still answer with decide_unlock or holder_unlock:
-- time approved during focus starts when it ends, and pauses through focus.
create or replace function public._apply_decision(p_request_id uuid, p_decision public.request_decision, p_minutes int, p_now timestamptz default now())
returns public.unlock_requests language plpgsql set search_path = public as $$
declare r public.unlock_requests; b public.blocks; v_until timestamptz; v_holder_name text;
        v_focus_end timestamptz;
begin
  select * into r from public.unlock_requests where id = p_request_id for update;
  select * into b from public.blocks where id = r.block_id for update;
  v_holder_name := public._name(r.holder_id);

  if p_decision = 'denied' then
    update public.unlock_requests set status = 'denied', decision = 'denied', decided_at = p_now
     where id = r.id returning * into r;
    perform public._event(r.requester_id, b.id, 'unlock_denied', jsonb_build_object('request_id', r.id));
    perform public._notify(r.requester_id, v_holder_name || ' said no', 'Your block stays on.',
      'UNLOCK_DECIDED', jsonb_build_object('request_id', r.id, 'decision', 'denied'));

  elsif p_decision = 'approved_timed' then
    if p_minutes is null or p_minutes < 15 or p_minutes > 1440 then
      raise exception 'minutes must be between 15 and 1440';
    end if;
    v_focus_end := public._focus_end_at(r.requester_id, p_now);
    v_until := public._focus_shift(r.requester_id, coalesce(v_focus_end, p_now), p_minutes * 60);
    update public.unlock_requests
       set status = 'approved', decision = 'approved_timed', approved_minutes = p_minutes,
           unlock_until = v_until, decided_at = p_now
     where id = r.id returning * into r;
    update public.blocks set unlock_until = v_until where id = b.id;
    perform public._streak_pause(r.requester_id, v_until, p_now);
    perform public._event(r.requester_id, b.id, 'unlock_approved', jsonb_build_object('request_id', r.id, 'minutes', p_minutes, 'until', v_until));
    perform public._notify(r.requester_id, v_holder_name || ' unlocked you',
      case when v_focus_end is null
           then 'You have ' || public._fmt_minutes(p_minutes) || '. The block comes back on its own.'
           else 'You have ' || public._fmt_minutes(p_minutes) || ' from '
                || public._focus_clock(r.requester_id, v_focus_end) || ', after your focus time.' end,
      'UNLOCK_DECIDED', jsonb_build_object('request_id', r.id, 'decision', 'approved_timed', 'unlock_until', v_until, 'block_id', b.id));

  elsif p_decision = 'approved_end' then
    update public.unlock_requests
       set status = 'approved', decision = 'approved_end', decided_at = p_now
     where id = r.id returning * into r;
    perform public._end_block(b.id, 'holder_ended', p_now);
    perform public._streak_reset(r.requester_id, p_now);
    perform public._notify(r.requester_id, v_holder_name || ' ended your block', 'Your streak reset. Lock again whenever you want.',
      'BLOCK_ENDED', jsonb_build_object('reason', 'holder_ended', 'block_id', b.id));
  end if;

  return r;
end $$;

-- The keyholder sees whether someone is in a focus time ("focus_until" in the
-- snapshot), never their focus times. As in 0008, without them.
create or replace function public._profile_for(p_viewer uuid, p_profile public.profiles)
returns jsonb language sql stable set search_path = public as $$
  select (to_jsonb(p_profile) - 'focus_on' - 'focus_windows' - 'focus_tz') || jsonb_build_object(
    'display_name', coalesce((select n.name from public.nicknames n
                               where n.owner_id = p_viewer and n.target_id = p_profile.id), p_profile.display_name),
    'real_name', p_profile.display_name)
$$;

-- Read straight from the table (RLS lets people tied by a key read each
-- other's row), the focus columns stay out of reach. The app reads its own
-- through me_snapshot.
revoke select on public.profiles from anon, authenticated;
grant select (id, display_name, created_at, deletion_requested_at, deletion_started_wait, deletion_attempted_at)
  on public.profiles to authenticated;

-- ---------------------------------------------------------------------------
-- me_snapshot, as in 0014, plus when a focus time going on now ends: for the
-- person ("focus_until") and for each key held ("focus_until" on the item).
-- ---------------------------------------------------------------------------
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
                                 and u.created_at > v_now - interval '7 days'),
      'focus_until', public._focus_end_at(k.locked_id, v_now)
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
    'access', public._access_state(me, v_now),
    'focus_until', public._focus_end_at(me, v_now)
  );
end $$;

revoke execute on function
  public._focus_check(jsonb), public._focus_ranges(uuid, timestamptz, timestamptz),
  public._focus_end_at(uuid, timestamptz), public._focus_shift(uuid, timestamptz, numeric),
  public._focus_overlap(uuid, timestamptz, timestamptz), public._focus_clock(uuid, timestamptz),
  public._apply_decision(uuid, public.request_decision, int, timestamptz),
  public.set_focus_times(boolean, jsonb, text)
from public, anon, authenticated;
grant execute on function public.set_focus_times(boolean, jsonb, text) to authenticated;
revoke execute on function public.give_credit(uuid, int), public.use_credit(), public.stop_credit(),
  public.me_snapshot()
from public, anon;
grant execute on function public.give_credit(uuid, int), public.use_credit(), public.stop_credit(),
  public.me_snapshot()
to authenticated;
