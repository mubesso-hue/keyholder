-- When Keyholder Plus ends during a lock, the lock ends too, after the
-- emergency unlock wait.
--
-- Until now a lock carried on with all its rules once access ended, so a free
-- trial was enough to stay locked for good: lock during the trial, cancel, and
-- never pay. Now, once billing is enforced, a lock whose owner has neither
-- Keyholder Plus nor a grant gets the emergency unlock wait they chose (12 to
-- 72 hours), started by cron_tick, and both sides are told. It is never a
-- quicker way out than an emergency unlock.
--
-- * Cancelling keeps access to the end of the trial or the period, so the
--   wait starts only once access is actually over. A refund ends access at
--   once, so the wait starts at once.
-- * Access coming back (renewing, a grant, billing switched off) stops the
--   wait at once: triggers on entitlements and access_grants, and cron_tick.
-- * Without access the wait can't be cancelled; that would reopen the gap.
-- * When the wait is over only this lock ends, with the new end reason
--   'plus_ended'. The keyholder keeps the key, so the two can lock again once
--   Plus is back, and a mutual-pact partner stays locked. The streak resets,
--   as with any lock that ends.
-- * An emergency unlock or an account deletion already waiting is left as it
--   is. If one is cancelled while access is over, the next tick starts this
--   wait instead.
--
-- blocks.plus_ended_wait marks the wait as this one, for the server and the
-- app (me_snapshot returns it with the block).

alter type public.block_end_reason add value if not exists 'plus_ended';

alter table public.blocks
  add column if not exists plus_ended_wait boolean not null default false;

-- ---------------------------------------------------------------------------
-- Start, stop and finish
-- ---------------------------------------------------------------------------
create or replace function public._start_plus_wait(p_block_id uuid, p_now timestamptz default now())
returns public.blocks language plpgsql set search_path = public as $$
declare b public.blocks; v_holder uuid;
begin
  select * into b from public.blocks where id = p_block_id and status = 'active' for update;
  if b.id is null or b.break_glass_ends_at is not null then return b; end if;
  update public.blocks
     set break_glass_started_at = p_now,
         break_glass_ends_at = p_now + make_interval(hours => b.cooling_off_hours),
         plus_ended_wait = true
   where id = b.id returning * into b;
  v_holder := public._holder_of_block(b);
  perform public._event(b.user_id, b.id, 'plus_ended_wait_started', jsonb_build_object('ends_at', b.break_glass_ends_at));
  perform public._notify(b.user_id, 'Keyholder Plus has ended',
    'Your lock ends in ' || b.cooling_off_hours || ' hours. Renew Keyholder Plus to keep it.',
    'PLUS_ENDED', jsonb_build_object('block_id', b.id, 'ends_at', b.break_glass_ends_at));
  perform public._notify(v_holder, public._name(b.user_id) || '''s lock is ending',
    'Their Keyholder Plus ended. Their lock ends in ' || b.cooling_off_hours || ' hours unless they renew it.',
    'BREAK_GLASS_STARTED', jsonb_build_object('user_id', b.user_id, 'block_id', b.id, 'ends_at', b.break_glass_ends_at));
  return b;
end $$;

-- Access is back: the wait stops and the lock carries on, streak and all.
create or replace function public._keep_after_renewal(p_block_id uuid, p_now timestamptz default now())
returns public.blocks language plpgsql set search_path = public as $$
declare b public.blocks;
begin
  select * into b from public.blocks where id = p_block_id and status = 'active' for update;
  if b.id is null or not b.plus_ended_wait or b.break_glass_ends_at is null then return b; end if;
  update public.blocks
     set break_glass_started_at = null, break_glass_ends_at = null, plus_ended_wait = false
   where id = b.id returning * into b;
  perform public._event(b.user_id, b.id, 'plus_ended_wait_stopped');
  -- Wakes the phone, which may have the end of the wait scheduled.
  perform public._notify(b.user_id, 'Your lock continues', 'Keyholder Plus is active again.',
    'PLUS_RENEWED', jsonb_build_object('block_id', b.id));
  perform public._notify(public._holder_of_block(b), public._name(b.user_id) || ' renewed Keyholder Plus',
    'Their lock continues, and so does their streak.',
    'BREAK_GLASS_CANCELLED', jsonb_build_object('user_id', b.user_id, 'block_id', b.id));
  return b;
end $$;

-- The wait is over: this lock ends. Keys and the partner's lock stay.
create or replace function public._end_for_plus(p_block_id uuid, p_now timestamptz default now())
returns public.blocks language plpgsql set search_path = public as $$
declare b public.blocks; v_holder uuid;
begin
  select * into b from public.blocks where id = p_block_id and status = 'active' for update;
  if b.id is null then raise exception 'block not active'; end if;
  if b.break_glass_ends_at is null or b.break_glass_ends_at > p_now then
    raise exception 'break glass not due';
  end if;
  v_holder := public._holder_of_block(b);
  b := public._end_block(b.id, 'plus_ended', p_now);
  perform public._streak_reset(b.user_id, p_now);
  perform public._notify(v_holder, public._name(b.user_id) || '''s lock has ended',
    'Their Keyholder Plus ended. You still hold their key.',
    'BREAK_GLASS_COMPLETED', jsonb_build_object('user_id', b.user_id, 'reason', 'plus_ended'));
  perform public._notify(b.user_id, 'Your lock has ended',
    'Your Keyholder Plus ended, so your lock did too. Renew it to lock again.',
    'BLOCK_ENDED', jsonb_build_object('reason', 'plus_ended', 'block_id', b.id));
  return b;
end $$;

-- Stops the wait if this person's access is back. Called by the triggers.
create or replace function public._plus_recheck(p_user uuid)
returns void language plpgsql set search_path = public as $$
declare v_block uuid;
begin
  select id into v_block from public.blocks
   where user_id = p_user and status = 'active' and plus_ended_wait and break_glass_ends_at is not null;
  if v_block is not null and public._has_access(p_user) then
    perform public._keep_after_renewal(v_block);
  end if;
end $$;

create or replace function public._plus_recheck_trigger()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public._plus_recheck(new.user_id);
  return null;
end $$;

-- A purchase, a restore or a renewal (webhook or billing-sync) and a new
-- grant: the app sees the lock carry on as soon as it refreshes.
drop trigger if exists entitlements_plus_recheck on public.entitlements;
create trigger entitlements_plus_recheck after insert or update on public.entitlements
  for each row execute function public._plus_recheck_trigger();
drop trigger if exists access_grants_plus_recheck on public.access_grants;
create trigger access_grants_plus_recheck after insert or update on public.access_grants
  for each row execute function public._plus_recheck_trigger();

-- ---------------------------------------------------------------------------
-- Emergency unlock, as in 0019, knowing about this wait
-- ---------------------------------------------------------------------------
-- Cancelling: a wait started because Plus ended stops only with Plus back.
create or replace function public.cancel_break_glass()
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks; v_holder uuid; v_deleting boolean;
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  if b.break_glass_ends_at is null then return b; end if;
  if b.plus_ended_wait then
    if not public._has_access(me) then raise exception 'subscription required to keep your lock'; end if;
    return public._keep_after_renewal(b.id);
  end if;
  update public.blocks set break_glass_started_at = null, break_glass_ends_at = null
   where id = b.id returning * into b;
  update public.profiles set deletion_requested_at = null, deletion_started_wait = false
   where id = me and deletion_requested_at is not null
  returning true into v_deleting;
  v_holder := public._holder_of_block(b);
  perform public._event(me, b.id, 'break_glass_cancelled');
  perform public._notify(v_holder,
    public._name(me) || case when v_deleting then ' is keeping their account' else ' cancelled their emergency unlock' end,
    'Their lock continues, and so does their streak.',
    'BREAK_GLASS_CANCELLED', jsonb_build_object('user_id', me, 'block_id', b.id));
  return b;
end $$;

-- Finishing: a wait started because Plus ended ends only this lock.
create or replace function public._complete_break_glass(p_block_id uuid, p_now timestamptz default now())
returns public.blocks language plpgsql set search_path = public as $$
declare b public.blocks; v_holder uuid; partner_block public.blocks; v_name text; v_deleting boolean;
begin
  select * into b from public.blocks where id = p_block_id and status = 'active' for update;
  if b.id is null then raise exception 'block not active'; end if;
  if b.break_glass_ends_at is null or b.break_glass_ends_at > p_now then
    raise exception 'break glass not due';
  end if;

  v_holder := public._holder_of_block(b);
  v_name := public._name(b.user_id);
  select deletion_requested_at is not null into v_deleting from public.profiles where id = b.user_id;

  if b.plus_ended_wait and not coalesce(v_deleting, false) then
    if public._has_access(b.user_id, p_now) then
      return public._keep_after_renewal(b.id, p_now);   -- renewed at the last moment
    end if;
    return public._end_for_plus(b.id, p_now);
  end if;

  b := public._end_block(b.id, 'break_glass', p_now);
  perform public._streak_reset(b.user_id, p_now);
  perform public._event(b.user_id, b.id, 'break_glass_completed');

  -- Dissolve the relationship in both directions.
  update public.keys
     set status = 'ended', ended_at = p_now, ended_reason = 'break_glass'
   where status = 'active'
     and ((holder_id = v_holder and locked_id = b.user_id) or (holder_id = b.user_id and locked_id = v_holder));

  -- Mutual pact: the partner is left without a keyholder. Lift their block, keep their streak on grace.
  select bl.* into partner_block
    from public.blocks bl join public.keys k on k.id = bl.key_id
   where bl.user_id = v_holder and bl.status = 'active' and k.holder_id = b.user_id
   for update;
  if partner_block.id is not null then
    perform public._end_block(partner_block.id, 'orphaned', p_now);
    perform public._streak_orphan(v_holder, p_now);
    perform public._notify(v_holder, 'Your lock was lifted',
      v_name || ' used an emergency unlock, so nobody holds your key. Lock again with a keyholder within 24 hours to keep your streak.',
      'BLOCK_ENDED', jsonb_build_object('reason', 'orphaned'));
  end if;

  perform public._notify(v_holder, v_name || '''s lock has ended',
    case when v_deleting then 'Their emergency unlock finished and their account is being deleted. You no longer hold their key.'
         else 'Their emergency unlock finished. You no longer hold their key.' end,
    'BREAK_GLASS_COMPLETED', jsonb_build_object('user_id', b.user_id));
  if not v_deleting then
    perform public._notify(b.user_id, 'Your lock has ended', 'Your emergency unlock finished. Your streak was reset.',
      'BLOCK_ENDED', jsonb_build_object('reason', 'break_glass'));
  end if;
  return b;
end $$;

-- ---------------------------------------------------------------------------
-- cron_tick, as in 0019, plus the waits Keyholder Plus starts and stops.
create or replace function public.cron_tick()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_now timestamptz := now(); r record; completed int := 0; flagged int := 0; expired int := 0;
        nudged int := 0; probed int := 0; deleting int := 0; v_demo uuid := public._demo_holder();
        plus_started int := 0; plus_kept int := 0;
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
                            'plus_waits_started', plus_started, 'plus_waits_stopped', plus_kept);
end $$;

grant execute on function public.cron_tick() to service_role;
revoke execute on function
  public._start_plus_wait(uuid, timestamptz), public._keep_after_renewal(uuid, timestamptz),
  public._end_for_plus(uuid, timestamptz), public._plus_recheck(uuid), public._plus_recheck_trigger()
from public, anon, authenticated;
