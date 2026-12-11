-- Keyholder removed from a locked phone.
--
-- Locking used to turn on Screen Time's "deny app removal", but Apple's switch
-- covers every app on the phone: a locked person couldn't delete any app. It
-- is now an opt-in at Lock, kept on the phone. Without it, deleting Keyholder
-- lifts the shields, so the server has to notice.
--
-- Apple's push service does: once an app is deleted, a push to its device
-- token comes back 410 Unregistered (usually from the second push after the
-- deletion). Every push send-push makes can carry that news; for a locked
-- phone that has been quiet for 6 hours, cron_tick also sends a silent probe
-- every 6 hours. When the locked phone's token is gone, the lock ends as
-- revoked, the streak resets and the keyholder is told.
--
-- Also: delivered notifications are deleted after 90 days.

alter table public.blocks add column if not exists last_probe_at timestamptz;

-- send-push reports a token Apple says is gone. Service role only.
create or replace function public.device_gone(p_device_id uuid, p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = public as $$
declare d public.devices; b public.blocks; v_holder uuid; v_seen timestamptz;
begin
  select * into d from public.devices where id = p_device_id for update;
  if d.id is null then return jsonb_build_object('ok', false); end if;
  v_seen := greatest(coalesce(d.last_heartbeat_at, '-infinity'), d.updated_at);
  -- updated_at stays: it is when the app was last seen, which matters below.
  update public.devices set apns_token = null where id = d.id;

  select * into b from public.blocks where user_id = d.user_id and status = 'active' for update;
  if b.id is null then return jsonb_build_object('ok', true, 'ended', false); end if;
  -- Only the phone that is locked counts: the one of theirs seen last. An
  -- old install that never got cleaned up says nothing about the lock.
  if exists (select 1 from public.devices o
              where o.user_id = d.user_id and o.id <> d.id
                and greatest(coalesce(o.last_heartbeat_at, '-infinity'), o.updated_at) > v_seen) then
    return jsonb_build_object('ok', true, 'ended', false);
  end if;

  v_holder := public._holder_of_block(b);
  perform public._end_block(b.id, 'revoked', p_now);
  perform public._streak_reset(d.user_id, p_now);
  perform public._event(d.user_id, b.id, 'app_removed');
  perform public._notify(v_holder,
    'Keyholder was removed from ' || public._name(d.user_id) || '''s phone',
    'Their lock has ended and their streak was reset. You held their key.',
    'REVOKED', jsonb_build_object('user_id', d.user_id));
  return jsonb_build_object('ok', true, 'ended', true);
end $$;

-- Asks send-push for a silent push to one device.
create or replace function public._probe_device(p_device_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_secret text;
begin
  if not exists (select 1 from pg_extension where extname = 'pg_net') then return; end if;
  select value #>> '{}' into v_secret from public.app_settings where key = 'push_webhook_secret';
  perform net.http_post(
    url := 'https://apatxdwaozoozkigrgbt.supabase.co/functions/v1/send-push',
    headers := jsonb_strip_nulls(jsonb_build_object(
      'Content-Type', 'application/json', 'x-webhook-secret', v_secret)),
    body := jsonb_build_object('probe', jsonb_build_object('device_id', p_device_id)),
    timeout_milliseconds := 5000
  );
end $$;

-- ---------------------------------------------------------------------------
-- cron_tick, as in 0016, plus the probe and the notification cleanup.
create or replace function public.cron_tick()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_now timestamptz := now(); r record; completed int := 0; flagged int := 0; expired int := 0;
        nudged int := 0; probed int := 0; v_demo uuid := public._demo_holder();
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
                            'probed', probed);
end $$;

grant execute on function public.cron_tick() to service_role;

revoke execute on function public.device_gone(uuid, timestamptz) from public, anon, authenticated;
revoke execute on function public._probe_device(uuid) from public, anon, authenticated;
grant execute on function public.device_gone(uuid, timestamptz) to service_role;
