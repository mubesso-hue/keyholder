-- Deleting your account while locked, and "emergency unlock" in every push.
--
-- 1. While locked, Delete account no longer just refuses. It starts the
--    emergency unlock wait (or uses the one already running), tells the
--    keyholder, and the account is deleted once the lock is over: when the
--    wait ends, or sooner if the keyholder unlocks. Until then it can be
--    cancelled; cancelling the emergency unlock cancels it too. cron_tick
--    asks delete-account to do the deleting, so the Sign in with Apple token
--    is revoked as with any deletion.
-- 2. The pushes about an emergency unlock said "broke the glass" and "Break
--    Glass completed". The app has called it Emergency unlock for weeks.

alter table public.profiles
  add column if not exists deletion_requested_at timestamptz,
  add column if not exists deletion_started_wait boolean not null default false,
  add column if not exists deletion_attempted_at timestamptz;

-- A deleted account can still hold a valid access token for up to an hour.
-- Its calls now fail with "account deleted", which the app takes as its cue
-- to sign out (the deletion may have happened while it was closed).
create or replace function public._require_user()
returns uuid language plpgsql stable set search_path = public as $$
declare v uuid := auth.uid();
begin
  if v is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  if not exists (select 1 from public.profiles where id = v) then
    raise exception 'account deleted' using errcode = '42501';
  end if;
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- 2. Emergency unlock, worded as the app words it
-- ---------------------------------------------------------------------------
create or replace function public.start_break_glass()
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks; v_holder uuid; v_now timestamptz := now();
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  if b.break_glass_ends_at is not null then return b; end if;  -- idempotent

  update public.blocks
     set break_glass_started_at = v_now,
         break_glass_ends_at = v_now + make_interval(hours => b.cooling_off_hours)
   where id = b.id returning * into b;

  v_holder := public._holder_of_block(b);
  perform public._event(me, b.id, 'break_glass_started', jsonb_build_object('ends_at', b.break_glass_ends_at));
  perform public._notify(v_holder, public._name(me) || ' started an emergency unlock',
    'Their lock ends in ' || b.cooling_off_hours || ' hours unless you unlock them sooner.',
    'BREAK_GLASS_STARTED', jsonb_build_object('user_id', me, 'block_id', b.id, 'ends_at', b.break_glass_ends_at));
  return b;
end $$;

-- Cancelling the wait also keeps the account, if deleting it was waiting on it.
create or replace function public.cancel_break_glass()
returns public.blocks language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks; v_holder uuid; v_deleting boolean;
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  if b.break_glass_ends_at is null then return b; end if;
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
-- 1. Delete when the lock is over
-- ---------------------------------------------------------------------------
-- While locked: start (or reuse) the emergency unlock wait and mark the
-- account for deletion. Not locked: the app calls delete-account directly.
create or replace function public.request_account_deletion()
returns public.profiles language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); b public.blocks; p public.profiles; v_holder uuid;
        v_now timestamptz := now(); v_started boolean := false;
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  select * into p from public.profiles where id = me for update;
  if p.deletion_requested_at is not null then return p; end if;

  if b.break_glass_ends_at is null then
    update public.blocks
       set break_glass_started_at = v_now,
           break_glass_ends_at = v_now + make_interval(hours => b.cooling_off_hours)
     where id = b.id returning * into b;
    v_started := true;
    perform public._event(me, b.id, 'break_glass_started', jsonb_build_object('ends_at', b.break_glass_ends_at));
  end if;
  update public.profiles
     set deletion_requested_at = v_now, deletion_started_wait = v_started, deletion_attempted_at = null
   where id = me returning * into p;
  perform public._event(me, b.id, 'deletion_requested', jsonb_build_object('ends_at', b.break_glass_ends_at));

  v_holder := public._holder_of_block(b);
  perform public._notify(v_holder, public._name(me) || ' is deleting their account',
    'Their lock ends ' || case when v_started then 'in ' || b.cooling_off_hours || ' hours'
                               else 'when their emergency unlock finishes' end
      || ', then their account is deleted. You can unlock them sooner.',
    'BREAK_GLASS_STARTED', jsonb_build_object('user_id', me, 'block_id', b.id, 'ends_at', b.break_glass_ends_at));
  return p;
end $$;

-- Keeps the account. If deleting started the wait, the wait stops too.
create or replace function public.cancel_account_deletion()
returns public.profiles language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); p public.profiles; b public.blocks;
begin
  select * into p from public.profiles where id = me for update;
  if p.deletion_requested_at is null then return p; end if;
  if p.deletion_started_wait then
    select * into b from public.blocks where user_id = me and status = 'active';
    if b.id is not null and b.break_glass_ends_at is not null then
      perform public.cancel_break_glass();  -- clears the request and tells the keyholder
      select * into p from public.profiles where id = me;
      return p;
    end if;
  end if;
  update public.profiles set deletion_requested_at = null, deletion_started_wait = false
   where id = me returning * into p;
  perform public._event(me, null, 'deletion_cancelled');
  return p;
end $$;

-- Asks delete-account to delete one account whose deletion is due.
create or replace function public._run_account_deletion(p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_secret text;
begin
  if not exists (select 1 from pg_extension where extname = 'pg_net') then return; end if;
  select value #>> '{}' into v_secret from public.app_settings where key = 'push_webhook_secret';
  perform net.http_post(
    url := 'https://apatxdwaozoozkigrgbt.supabase.co/functions/v1/delete-account',
    headers := jsonb_strip_nulls(jsonb_build_object(
      'Content-Type', 'application/json', 'x-webhook-secret', v_secret)),
    body := jsonb_build_object('due', jsonb_build_object('user_id', p_user)),
    timeout_milliseconds := 5000
  );
end $$;

-- ---------------------------------------------------------------------------
-- cron_tick, as in 0017, plus the deletions that are due.
create or replace function public.cron_tick()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_now timestamptz := now(); r record; completed int := 0; flagged int := 0; expired int := 0;
        nudged int := 0; probed int := 0; deleting int := 0; v_demo uuid := public._demo_holder();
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
                            'probed', probed, 'deleting', deleting);
end $$;

grant execute on function public.cron_tick() to service_role;

grant execute on function public.request_account_deletion(), public.cancel_account_deletion() to authenticated;
revoke execute on function public._run_account_deletion(uuid) from public, anon, authenticated;
