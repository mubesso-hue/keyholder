-- 1. A different daily allowance on different days.
-- 2. No more "phone has gone quiet" push to the keyholder.
--
-- The allowance can now be a week: seven amounts, Monday first. A block with
-- the same amount every day keeps allowance_days empty and works as before.
-- With a week, allowance_minutes holds its biggest day. Which day it is gets
-- decided on the locked phone, by its own calendar.
--
-- Who decides is unchanged, day by day: the keyholder sets any amount; the
-- locked person can lower any day or turn it off, and asks for anything bigger.

alter table public.blocks add column if not exists allowance_days int[];
alter table public.blocks drop constraint if exists blocks_allowance_days_check;
alter table public.blocks add constraint blocks_allowance_days_check check (
  allowance_days is null
  or (cardinality(allowance_days) = 7 and array_position(allowance_days, null) is null
      and 0 <= all (allowance_days) and 240 >= all (allowance_days)));

alter table public.allowance_requests add column if not exists days int[];

-- The week as seven amounts, whichever way it is stored.
create or replace function public._allowance_days(p_minutes int, p_days int[])
returns int[] language sql immutable set search_path = public as $$
  select coalesce(p_days, array_fill(coalesce(p_minutes, 0), array[7]))
$$;

-- Empty when every day is the same.
create or replace function public._allowance_norm(p_days int[])
returns int[] language sql immutable set search_path = public as $$
  select case when p_days[1] = all (p_days) then null else p_days end
$$;

create or replace function public._allowance_check(p_days int[])
returns void language plpgsql immutable set search_path = public as $$
begin
  if p_days is null or cardinality(p_days) <> 7 or array_position(p_days, null) is not null
     or 0 > any (p_days) or 240 < any (p_days) then
    raise exception 'allowance must be seven amounts between 0 and 240 minutes';
  end if;
end $$;

-- "45 min a day", "30 min on weekdays, 2 h at weekends", "up to 2 h a day, by day".
create or replace function public._fmt_allowance(p_minutes int, p_days int[])
returns text language plpgsql immutable set search_path = public as $$
declare d int[] := public._allowance_days(p_minutes, p_days); v_max int;
begin
  if d[1] = all (d) then
    return case when d[1] = 0 then 'off' else public._fmt_minutes(d[1]) || ' a day' end;
  end if;
  if d[1] = all (d[1:5]) and d[6] = d[7] then
    return case when d[1] = 0 then 'none' else public._fmt_minutes(d[1]) end || ' on weekdays, '
        || case when d[6] = 0 then 'none' else public._fmt_minutes(d[6]) end || ' at weekends';
  end if;
  select max(x) into v_max from unnest(d) x;
  return 'up to ' || public._fmt_minutes(v_max) || ' a day, set day by day';
end $$;

-- The locked person: any day down or off. Up only in the first minutes of a block.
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
  update public.blocks
     set allowance_minutes = (select max(x) from unnest(p_days) x),
         allowance_days = public._allowance_norm(p_days), allowance_set_at = now()
   where id = b.id returning * into b;
  perform public._event(me, b.id, 'allowance_set', jsonb_build_object('minutes', b.allowance_minutes, 'days', b.allowance_days));
  return b;
end $$;

create or replace function public.set_block_allowance(p_minutes int)
returns public.blocks language plpgsql security definer set search_path = public as $$
begin
  if p_minutes is null or p_minutes < 0 or p_minutes > 240 then
    raise exception 'allowance must be between 0 and 240 minutes';
  end if;
  return public.set_block_allowance_days(array_fill(p_minutes, array[7]));
end $$;

-- The keyholder sets any week.
create or replace function public.holder_set_allowance_days(p_locked_id uuid, p_days int[])
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks;
begin
  perform public._allowance_check(p_days);
  select bl.* into b
    from public.blocks bl join public.keys k on k.id = bl.key_id
   where bl.user_id = p_locked_id and bl.status = 'active' and k.holder_id = me
   for update of bl;
  if b.id is null then raise exception 'you do not hold an active block for that person'; end if;

  update public.blocks
     set allowance_minutes = (select max(x) from unnest(p_days) x),
         allowance_days = public._allowance_norm(p_days), allowance_set_at = now()
   where id = b.id returning * into b;
  -- A setting from the keyholder answers any open request: yes if it gives
  -- at least what was asked on every day.
  update public.allowance_requests a
     set status = case when not exists (
                         select 1 from generate_series(1, 7) i
                          where p_days[i] < (public._allowance_days(a.minutes, a.days))[i])
                       then 'approved'::public.request_status
                       else 'cancelled'::public.request_status end,
         decided_at = now()
   where a.block_id = b.id and a.status = 'pending';

  perform public._event(p_locked_id, b.id, 'allowance_set_by_holder',
    jsonb_build_object('minutes', b.allowance_minutes, 'days', b.allowance_days));
  perform public._notify(p_locked_id,
    public._name(me) || ' changed your daily allowance',
    case when b.allowance_minutes = 0 then 'Your daily allowance is off.'
         else 'It''s now ' || public._fmt_allowance(b.allowance_minutes, b.allowance_days) || '.' end,
    'ALLOWANCE_CHANGED', jsonb_build_object('block_id', b.id, 'minutes', b.allowance_minutes));
  return b;
end $$;

create or replace function public.holder_set_allowance(p_locked_id uuid, p_minutes int)
returns public.blocks language plpgsql security definer set search_path = public as $$
begin
  if p_minutes is null or p_minutes < 0 or p_minutes > 240 then
    raise exception 'allowance must be between 0 and 240 minutes';
  end if;
  return public.holder_set_allowance_days(p_locked_id, array_fill(p_minutes, array[7]));
end $$;

-- The locked person asks for a week with more in it. One open request at a time.
create or replace function public.request_allowance_days(p_days int[])
returns public.allowance_requests language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks; r public.allowance_requests; v_holder uuid;
        cur int[]; v_max int;
begin
  perform public._allowance_check(p_days);
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  cur := public._allowance_days(b.allowance_minutes, b.allowance_days);
  if not exists (select 1 from generate_series(1, 7) i where p_days[i] > cur[i]) then
    raise exception 'ask for more than you have now';
  end if;
  select max(x) into v_max from unnest(p_days) x;

  update public.allowance_requests set status = 'cancelled', decided_at = now()
   where block_id = b.id and status = 'pending';

  v_holder := public._holder_of_block(b);
  insert into public.allowance_requests (block_id, requester_id, holder_id, minutes, days)
  values (b.id, me, v_holder, v_max, public._allowance_norm(p_days)) returning * into r;

  perform public._event(me, b.id, 'allowance_requested',
    jsonb_build_object('minutes', v_max, 'days', r.days, 'from', b.allowance_minutes, 'from_days', b.allowance_days));
  perform public._notify(v_holder,
    public._name(me) || ' wants a bigger daily allowance',
    case when b.allowance_minutes = 0 then 'They are asking for ' || public._fmt_allowance(v_max, r.days) || '.'
         when b.allowance_days is null and r.days is null
           then 'From ' || public._fmt_minutes(b.allowance_minutes) || ' to ' || public._fmt_minutes(v_max) || ' a day.'
         else 'They are asking for ' || public._fmt_allowance(v_max, r.days) || '. Now: '
              || public._fmt_allowance(b.allowance_minutes, b.allowance_days) || '.' end,
    'ALLOWANCE_REQUEST', jsonb_build_object('request_id', r.id, 'requester_id', me));
  return r;
end $$;

create or replace function public.request_allowance(p_minutes int)
returns public.allowance_requests language plpgsql security definer set search_path = public as $$
begin
  if p_minutes is null or p_minutes < 1 or p_minutes > 240 then
    raise exception 'allowance must be between 1 and 240 minutes';
  end if;
  return public.request_allowance_days(array_fill(p_minutes, array[7]));
end $$;

create or replace function public.decide_allowance(p_request_id uuid, p_approve boolean)
returns public.allowance_requests language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); r public.allowance_requests; b public.blocks; v_now timestamptz := now();
begin
  select * into r from public.allowance_requests where id = p_request_id for update;
  if r.id is null then raise exception 'request not found'; end if;
  if r.holder_id <> me then raise exception 'not your key'; end if;
  if r.status <> 'pending' then raise exception 'request already decided'; end if;

  select * into b from public.blocks where id = r.block_id for update;
  if b.status <> 'active' then
    update public.allowance_requests set status = 'cancelled', decided_at = v_now where id = r.id;
    raise exception 'block already ended';
  end if;

  update public.allowance_requests
     set status = case when p_approve then 'approved'::public.request_status else 'denied'::public.request_status end,
         decided_at = v_now
   where id = r.id returning * into r;

  if p_approve then
    update public.blocks set allowance_minutes = r.minutes, allowance_days = r.days, allowance_set_at = v_now
     where id = b.id;
    perform public._event(r.requester_id, b.id, 'allowance_approved', jsonb_build_object('minutes', r.minutes, 'days', r.days));
    perform public._notify(r.requester_id, public._name(me) || ' approved your allowance',
      'It''s now ' || public._fmt_allowance(r.minutes, r.days) || '.',
      'ALLOWANCE_CHANGED', jsonb_build_object('block_id', b.id, 'minutes', r.minutes));
  else
    perform public._event(r.requester_id, b.id, 'allowance_denied', jsonb_build_object('minutes', r.minutes, 'days', r.days));
    perform public._notify(r.requester_id, public._name(me) || ' said no to more allowance',
      case when b.allowance_minutes = 0 then 'You have no daily allowance.'
           else 'It stays at ' || public._fmt_allowance(b.allowance_minutes, b.allowance_days) || '.' end,
      'ALLOWANCE_DECIDED', jsonb_build_object('request_id', r.id, 'approved', false));
  end if;
  return r;
end $$;

revoke execute on function
  public._allowance_days(int, int[]), public._allowance_norm(int[]), public._allowance_check(int[]),
  public._fmt_allowance(int, int[]),
  public.set_block_allowance_days(int[]), public.holder_set_allowance_days(uuid, int[]),
  public.request_allowance_days(int[])
from public, anon, authenticated;
grant execute on function
  public.set_block_allowance_days(int[]), public.holder_set_allowance_days(uuid, int[]),
  public.request_allowance_days(int[])
to authenticated;

-- ---------------------------------------------------------------------------
-- cron_tick, as in 0015, without the push to the keyholder when a locked
-- phone hasn't checked in for 12 hours. The block is still marked unverified,
-- which the keyholder sees on the key's page.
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

  -- Missed heartbeat: mark unverified. Nobody is notified.
  for r in select b.*, public._holder_of_block(b) as holder_id
             from public.blocks b
            where b.status = 'active' and b.last_heartbeat_at < v_now - interval '12 hours' and not b.heartbeat_alerted loop
    update public.blocks set verified = false, heartbeat_alerted = true where id = r.id;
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

grant execute on function public.cron_tick() to service_role;
