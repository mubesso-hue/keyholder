-- 0029: a switch has a deadline, and says so.
--
-- A yes to the switch already lasted 7 days, but nothing said when they ended.
-- A key the keyholder handed back had no end at all: with a keyholder who wants
-- out and may not answer, the lock could go on for as long as nobody else was
-- found, and the only way out reset the streak.
--
-- Now both last 7 days, with a reminder when one is left, and a word when they
-- are over:
-- - They asked, and had their yes: the keyholder still has the key, the lock
--   goes on, and they can ask again.
-- - The keyholder wanted to stop: the key is let go of and the lock ends, as
--   when a keyholder deletes their account. The streak pauses, with 24 hours to
--   lock again with someone new.
-- A switch started while nothing was locked needs neither: nobody had to agree,
-- and another can start at once.

alter table public.key_switches add column if not exists reminded_at timestamptz;
comment on column public.key_switches.expires_at is
  '24 hours to answer, then 7 days to find someone, whoever wanted the switch.';

-- Handed back before this: 7 days from now.
update public.key_switches set expires_at = now() + interval '7 days'
 where status = 'approved' and expires_at is null;

-- ---------------------------------------------------------------------------
-- 1. The yes, and the key handed back: 7 days
-- ---------------------------------------------------------------------------
-- As in 0028, except for a key handed back whose 7 days have just ended.
create or replace function public.request_key_switch()
returns public.key_switches language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks; k public.keys; w public.key_switches;
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.break_glass_ends_at is not null then raise exception 'an emergency unlock is running'; end if;
  select * into k from public.keys where locked_id = me and status = 'active' for update;
  if k.id is null then raise exception 'nobody holds your key'; end if;

  select * into w from public.key_switches
   where key_id = k.id and status in ('pending', 'approved') for update;
  if w.id is not null then
    -- Handed back, and out of time: the next tick lets go of the key and ends
    -- the lock. Closing it here would leave both as they are.
    if w.expires_at is null or w.expires_at > now() or w.asked_by = 'holder' then return w; end if;
    update public.key_switches set status = 'expired', decided_at = coalesce(decided_at, now()), closed_at = now()
     where id = w.id;
  end if;

  if b.id is null then
    -- Nothing is locked: no answer to wait for, and nothing to tell yet.
    insert into public.key_switches (key_id, locked_id, holder_id, status, quiet, decided_at, expires_at)
    values (k.id, me, k.holder_id, 'approved', true, now(), now() + interval '7 days') returning * into w;
    return w;
  end if;

  -- Every ask is a notification on someone's phone.
  if (select count(*) from public.key_switches
       where locked_id = me and asked_by = 'locked' and not quiet and created_at > now() - interval '1 day') >= 5 then
    raise exception 'too many switch requests today';
  end if;
  insert into public.key_switches (key_id, locked_id, holder_id, expires_at)
  values (k.id, me, k.holder_id, now() + interval '24 hours') returning * into w;
  perform public._event(me, b.id, 'switch_requested');
  perform public._notify(k.holder_id, public._name(me) || ' would like to switch keyholders',
    'They''d choose someone new. You keep their key until then.',
    'KEY_SWITCH_REQUEST', jsonb_build_object('request_id', w.id, 'requester_id', me));
  return w;
end $$;

-- As in 0028, with the 7 days in the words.
create or replace function public.decide_key_switch(p_switch_id uuid, p_approve boolean)
returns public.key_switches language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); w public.key_switches; b public.blocks; v_name text;
begin
  select * into w from public.key_switches where id = p_switch_id for update;
  if w.id is null or w.quiet then raise exception 'request not found'; end if;
  if w.holder_id <> me then raise exception 'not your key'; end if;
  if w.status <> 'pending' or w.expires_at <= now() then raise exception 'request already decided'; end if;

  update public.key_switches
     set status = case when p_approve then 'approved' else 'denied' end, decided_at = now(),
         expires_at = case when p_approve then now() + interval '7 days' else expires_at end,
         closed_at = case when p_approve then null else now() end
   where id = w.id returning * into w;

  select * into b from public.blocks where user_id = w.locked_id and status = 'active';
  v_name := public._name(me);
  perform public._event(w.locked_id, b.id, case when p_approve then 'switch_approved' else 'switch_denied' end);
  perform public._notify(w.locked_id,
    v_name || case when p_approve then ' said yes to the switch' else ' said no to the switch' end,
    case when p_approve then 'You have 7 days to choose who''s next. ' || v_name || ' keeps your key until someone accepts.'
         else 'Ask again, or use the emergency unlock.' end,
    'KEY_SWITCH_DECIDED', jsonb_build_object('request_id', w.id, 'approved', p_approve));
  return w;
end $$;

-- As in 0028, with 7 days to find someone.
create or replace function public.hand_back_key(p_key_id uuid)
returns public.key_switches language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); k public.keys; b public.blocks; w public.key_switches; v_name text;
begin
  select * into k from public.keys where id = p_key_id and status = 'active';
  if k.id is null then raise exception 'key not active'; end if;
  if k.holder_id <> me then raise exception 'not your key'; end if;
  select * into b from public.blocks where key_id = k.id and status = 'active' for update;
  -- Not locked: end_key lets go of it at once.
  if b.id is null then raise exception 'block not active'; end if;
  if b.break_glass_ends_at is not null then raise exception 'an emergency unlock is running'; end if;
  -- It may have moved, or ended, while the lock's row was awaited.
  select * into k from public.keys where id = p_key_id and status = 'active' for update;
  if k.id is null then raise exception 'key not active'; end if;

  select * into w from public.key_switches
   where key_id = k.id and status in ('pending', 'approved') for update;
  if w.id is null then
    insert into public.key_switches (key_id, locked_id, holder_id, asked_by, status, decided_at, expires_at)
    values (k.id, k.locked_id, me, 'holder', 'approved', now(), now() + interval '7 days') returning * into w;
  elsif w.asked_by = 'holder' then
    return w;
  else
    -- They had asked to switch, or had their yes: 7 days from now, and as long
    -- for the invite they may have sent.
    update public.key_switches
       set asked_by = 'holder', status = 'approved', decided_at = coalesce(decided_at, now()),
           expires_at = now() + interval '7 days', reminded_at = null
     where id = w.id returning * into w;
    update public.invites set expires_at = w.expires_at
     where switch_id = w.id and accepted_at is null and expires_at > now();
  end if;

  v_name := public._name(me);
  perform public._event(k.locked_id, b.id, 'key_handed_back');
  perform public._notify(k.locked_id, v_name || ' wants to stop holding your key',
    'Choose who''s next within 7 days, or your lock ends. ' || v_name || ' keeps it until someone accepts.',
    'KEY_SWITCH_DECIDED', jsonb_build_object('request_id', w.id, 'approved', true));
  return w;
end $$;

-- ---------------------------------------------------------------------------
-- 2. One day left, then the end
-- ---------------------------------------------------------------------------
create or replace function public._remind_switch(p_switch_id uuid, p_now timestamptz)
returns void language plpgsql set search_path = public as $$
declare w public.key_switches; v_name text; v_sent boolean;
begin
  update public.key_switches set reminded_at = p_now
   where id = p_switch_id and status = 'approved' and reminded_at is null returning * into w;
  if w.id is null then return; end if;
  v_name := public._name(w.holder_id);
  -- The invite is with someone already: there is nobody left to choose.
  v_sent := exists (select 1 from public.invites v
                     where v.switch_id = w.id and v.accepted_at is null and v.expires_at > p_now);
  if w.asked_by = 'holder' then
    perform public._notify(w.locked_id, 'Your lock ends tomorrow',
      v_name || ' is letting go of your key. ' ||
        case when v_sent then 'Nobody has accepted your invite yet.' else 'Choose who''s next to stay locked.' end,
      'KEY_SWITCH_DECIDED', jsonb_build_object('request_id', w.id, 'approved', true));
  else
    perform public._notify(w.locked_id, 'One day left to switch',
      case when v_sent then 'Nobody has accepted your invite yet. If nobody does by tomorrow, you''ll have to ask ' || v_name || ' again.'
           else 'Choose who''s next by tomorrow, or you''ll have to ask ' || v_name || ' again.' end,
      'KEY_SWITCH_DECIDED', jsonb_build_object('request_id', w.id, 'approved', true));
  end if;
end $$;

-- True when a key was let go of.
create or replace function public._switch_ran_out(p_switch_id uuid, p_now timestamptz)
returns boolean language plpgsql set search_path = public as $$
declare w public.key_switches; b public.blocks; k public.keys; v_name text; v_holder text;
begin
  select * into w from public.key_switches where id = p_switch_id;
  -- The same order as _move_key: someone may be accepting right now.
  select * into b from public.blocks where user_id = w.locked_id and status = 'active' for update;
  select * into k from public.keys where id = w.key_id and status = 'active' for update;
  select * into w from public.key_switches where id = p_switch_id for update;
  if w.id is null or w.status <> 'approved' or w.expires_at is null or w.expires_at > p_now then return false; end if;

  -- Closed before the key ends, or _switches_follow_key would cancel it.
  update public.key_switches set status = 'expired', closed_at = p_now where id = w.id;
  if w.quiet or k.id is null then return false; end if;

  v_holder := public._name(w.holder_id);
  if w.asked_by = 'locked' then
    -- Not locked anymore: nobody has to agree now, so there is nothing to say.
    if b.id is not null then
      perform public._event(w.locked_id, b.id, 'switch_ran_out');
      perform public._notify(w.locked_id, 'The switch ran out',
        'Nobody accepted in 7 days. ' || v_holder || ' still has your key.',
        'KEY_SWITCH_DECIDED', jsonb_build_object('request_id', w.id, 'approved', false));
    end if;
    return false;
  end if;

  v_name := public._name(w.locked_id);
  update public.keys set status = 'ended', ended_at = p_now, ended_reason = 'handed_back' where id = k.id;
  if b.id is not null and b.key_id = k.id then
    perform public._end_block(b.id, 'orphaned', p_now);
    perform public._streak_orphan(w.locked_id, p_now);
    perform public._notify(w.locked_id, 'Your lock has ended',
      'Nobody took your key in 7 days. Lock again within 24 hours to keep your streak.',
      'BLOCK_ENDED', jsonb_build_object('reason', 'orphaned'));
    perform public._notify(w.holder_id, 'You no longer hold ' || v_name || '''s key',
      'Nobody else took it in 7 days, so their lock has ended.',
      'KEY_ENDED', jsonb_build_object('key_id', k.id));
  else
    perform public._notify(w.locked_id, v_holder || ' no longer holds your key',
      'Nothing is blocked right now.', 'KEY_ENDED', jsonb_build_object('key_id', k.id));
    perform public._notify(w.holder_id, 'You no longer hold ' || v_name || '''s key',
      'Nobody else took it in 7 days.', 'KEY_ENDED', jsonb_build_object('key_id', k.id));
  end if;
  return true;
end $$;

-- As in 0028, plus the end of the 7 days, for a day.
create or replace function public._my_switch(p_user uuid, p_now timestamptz)
returns jsonb language plpgsql stable set search_path = public as $$
declare w public.key_switches; k public.keys;
begin
  select * into k from public.keys where locked_id = p_user and status = 'active';
  if k.id is null then return null; end if;
  select * into w from public.key_switches where locked_id = p_user order by created_at desc limit 1;
  if w.id is null then return null; end if;
  if w.status = 'done' then
    -- The key it brought has to be the one held now.
    if k.created_at <> w.closed_at or w.closed_at < p_now - interval '1 day' then return null; end if;
    return to_jsonb(w);
  end if;
  if w.key_id <> k.id then return null; end if;
  if w.status in ('pending', 'approved') then
    return to_jsonb(w) || jsonb_build_object('invite', (
      select jsonb_build_object('code', v.code, 'expires_at', v.expires_at) from public.invites v
       where v.switch_id = w.id and v.accepted_at is null and v.expires_at > p_now
       order by v.created_at desc limit 1));
  end if;
  if w.status = 'denied' or (w.status = 'expired' and w.closed_at = w.decided_at) then
    return case when w.closed_at >= p_now - interval '1 day' then to_jsonb(w) end;
  end if;
  -- They had their yes, and nobody accepted in 7 days. A word of its own: apps
  -- from before 0029 read 'expired' as a question nobody answered.
  if w.status = 'expired' and not w.quiet and w.closed_at >= p_now - interval '1 day' then
    return to_jsonb(w) || '{"status": "ran_out"}'::jsonb;
  end if;
  return null;
end $$;

-- As in 0028, plus the reminder and the end of the 7 days.
create or replace function public.cron_tick()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_now timestamptz := now(); r record; completed int := 0; flagged int := 0; expired int := 0;
        nudged int := 0; probed int := 0; deleting int := 0; v_demo uuid := public._demo_holder();
        plus_started int := 0; plus_kept int := 0; reminded int := 0; released int := 0;
begin
  -- Keyholder Plus is back (renewed, a grant, or billing no longer enforced):
  -- the wait it started stops. The triggers below usually got there first.
  for r in select id, user_id from public.blocks
            where status = 'active' and plus_ended_wait and break_glass_ends_at is not null loop
    if public._has_access(r.user_id, v_now) then
      perform public._keep_after_renewal(r.id, v_now);
      plus_kept := plus_kept + 1;
    end if;
  end loop;

  for r in select id from public.blocks where status = 'active' and break_glass_ends_at is not null and break_glass_ends_at <= v_now loop
    begin
      perform public._complete_break_glass(r.id, v_now);
      completed := completed + 1;
    exception when others then
      perform public._event((select user_id from public.blocks where id = r.id), r.id, 'cron_error', jsonb_build_object('message', sqlerrm));
    end;
  end loop;

  -- Keyholder Plus is over for someone who is locked: their emergency unlock
  -- wait starts. Only once billing is enforced; grants count as access.
  if public._billing_enforced() then
    for r in select id, user_id from public.blocks
              where status = 'active' and break_glass_ends_at is null loop
      if not public._has_access(r.user_id, v_now) then
        begin
          perform public._start_plus_wait(r.id, v_now);
          plus_started := plus_started + 1;
        exception when others then
          perform public._event(r.user_id, r.id, 'cron_error', jsonb_build_object('message', sqlerrm));
        end;
      end if;
    end loop;
  end if;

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
    for r in select id from public.key_switches where holder_id = v_demo and status = 'pending' loop
      begin
        perform public.decide_key_switch(r.id, true);
      exception when others then null;
      end;
    end loop;
    perform set_config('request.jwt.claim.sub', '', true);
  end if;

  -- A locked phone quiet for 6 hours: a silent push, every 6 hours, to the
  -- device it was last seen on. If Keyholder was deleted, Apple answers that
  -- the token is gone and send-push calls device_gone (above).
  for r in select b.id as block_id, d.id as device_id
             from public.blocks b
             cross join lateral (
               select dv.id from public.devices dv
                where dv.user_id = b.user_id and dv.apns_token is not null
                order by greatest(coalesce(dv.last_heartbeat_at, '-infinity'), dv.updated_at) desc
                limit 1) d
            where b.status = 'active'
              and coalesce(b.last_heartbeat_at, b.started_at) < v_now - interval '6 hours'
              and (b.last_probe_at is null or b.last_probe_at < v_now - interval '6 hours') loop
    update public.blocks set last_probe_at = v_now where id = r.block_id;
    perform public._probe_device(r.device_id);
    probed := probed + 1;
  end loop;

  -- Accounts waiting to be deleted whose lock is over (the wait ended, or the
  -- keyholder unlocked them): delete-account deletes them. Retried every 15 minutes.
  for r in select p.id from public.profiles p
            where p.deletion_requested_at is not null
              and not exists (select 1 from public.blocks b where b.user_id = p.id and b.status = 'active')
              and (p.deletion_attempted_at is null or p.deletion_attempted_at < v_now - interval '15 minutes') loop
    update public.profiles set deletion_attempted_at = v_now where id = r.id;
    perform public._run_account_deletion(r.id);
    deleting := deleting + 1;
  end loop;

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

  -- A switch nobody answered in a day (0028).
  update public.key_switches set status = 'expired', decided_at = coalesce(decided_at, v_now), closed_at = v_now
   where status = 'pending' and expires_at <= v_now;

  -- One that nobody accepted in seven: over, and a key that was handed back is
  -- let go of (0029).
  for r in select id, locked_id from public.key_switches where status = 'approved' and expires_at <= v_now loop
    begin
      if public._switch_ran_out(r.id, v_now) then released := released + 1; end if;
    exception when others then
      perform public._event(r.locked_id, null, 'cron_error', jsonb_build_object('message', sqlerrm));
    end;
  end loop;

  -- One day left. Not later than that: the words say tomorrow.
  for r in select w.id from public.key_switches w
             join public.blocks b on b.user_id = w.locked_id and b.status = 'active' and b.key_id = w.key_id
            where w.status = 'approved' and not w.quiet and w.reminded_at is null
              and w.expires_at > v_now + interval '20 hours' and w.expires_at <= v_now + interval '24 hours' loop
    perform public._remind_switch(r.id, v_now);
    reminded := reminded + 1;
  end loop;

  -- Housekeeping, once an hour.
  if extract(minute from v_now)::int = 7 then
    delete from public.invite_attempts where at < v_now - interval '1 hour';
    -- Delivered notifications are kept 90 days.
    delete from public.notifications where sent_at is not null and created_at < v_now - interval '90 days';
    delete from public.devices d
     where d.updated_at < v_now - interval '180 days'
       and not exists (select 1 from public.blocks b where b.user_id = d.user_id and b.status = 'active');
  end if;

  return jsonb_build_object('completed_break_glass', completed, 'flagged_heartbeats', flagged,
                            'expired_requests', expired, 'nudged', nudged,
                            'probed', probed, 'deleting', deleting,
                            'plus_waits_started', plus_started, 'plus_waits_stopped', plus_kept,
                            'switches_reminded', reminded, 'keys_released', released);
end $$;

-- ---------------------------------------------------------------------------
-- 3. Privileges
-- ---------------------------------------------------------------------------
-- New functions start closed. Redefined ones keep their grants.
revoke execute on function
  public._remind_switch(uuid, timestamptz), public._switch_ran_out(uuid, timestamptz)
from public, anon, authenticated;
