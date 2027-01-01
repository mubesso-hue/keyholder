-- End-to-end scenario against the schema. Runs as a superuser; auth.uid() is
-- driven by a session setting so we can "be" different users.
\set ON_ERROR_STOP on
\set QUIET on
\pset tuples_only on
\pset format unaligned

create or replace function pg_temp.as_user(u uuid) returns void language sql as $$
  select set_config('request.jwt.claim.sub', u::text, false)
$$;
create or replace function pg_temp.as_nobody() returns void language sql as $$
  select set_config('request.jwt.claim.sub', '', false)
$$;
create or replace function pg_temp.ok(cond boolean, msg text) returns text language plpgsql as $$
begin
  if cond is distinct from true then raise exception 'ASSERTION FAILED: %', msg; end if;
  return 'ok: ' || msg;
end $$;
create or replace function pg_temp.assert_raises(sql text, expected text) returns text language plpgsql as $$
begin
  begin
    execute sql;
  exception when others then
    if position(expected in sqlerrm) = 0 then
      raise exception 'expected error containing "%" but got "%"', expected, sqlerrm;
    end if;
    return 'ok: raises "' || expected || '"';
  end;
  raise exception 'expected error containing "%" but statement succeeded: %', expected, sql;
end $$;
-- A fixed-offset zone where the local hour is `local_hour` right now, so tests
-- of given time (which ends at local midnight) don't depend on when they run.
create or replace function pg_temp.zone_at(local_hour int) returns text language plpgsql as $$
declare x int := (((local_hour - extract(hour from now() at time zone 'UTC')::int) % 24) + 24) % 24;
begin
  if x > 14 then x := x - 24; end if;
  return case when x = 0 then 'Etc/GMT' when x > 0 then 'Etc/GMT-' || x else 'Etc/GMT+' || (-x) end;
end $$;

-- New functions start closed to everyone but their owner (migration 0015);
-- the helpers above are used under `set role` too.
grant execute on all functions in schema pg_temp to public;

\set marc  '11111111-1111-1111-1111-111111111111'
\set sarah '22222222-2222-2222-2222-222222222222'
\set tom   '33333333-3333-3333-3333-333333333333'

-- Users -----------------------------------------------------------------------
insert into auth.users (id, raw_user_meta_data) values
  (:'marc',  '{"full_name":"Marc"}'),
  (:'sarah', '{"full_name":"Sarah"}'),
  (:'tom',   '{}');

select pg_temp.ok((select count(*) from public.profiles) = 3, 'profiles auto-created');
select pg_temp.ok((select display_name from public.profiles where id = :'tom') = 'Someone', 'fallback name');
select pg_temp.ok((select count(*) from public.streaks) = 3, 'streak rows auto-created');

-- Mutual pact via invite ------------------------------------------------------
select pg_temp.as_user(:'marc');
select public.create_invite('mutual') as code \gset
select pg_temp.assert_raises($$select public.accept_invite('$$ || :'code' || $$')$$, 'own invite');

select pg_temp.as_user(:'sarah');
select count(*) as accepted_keys from public.accept_invite(:'code') \gset
select pg_temp.ok(:accepted_keys = 2, 'mutual invite creates two keys');
select pg_temp.ok((select count(*) from public.keys where status = 'active') = 2, 'two active keys');
select pg_temp.ok((select count(*) from public.notifications where category = 'INVITE_ACCEPTED') = 1, 'inviter notified');
select pg_temp.assert_raises($$select public.accept_invite('$$ || :'code' || $$')$$, 'already used');

-- A third person cannot also hold Marc's key.
select pg_temp.as_user(:'marc');
select public.create_invite('hold_mine') as code2 \gset
select pg_temp.as_user(:'tom');
select pg_temp.assert_raises($$select public.accept_invite('$$ || :'code2' || $$')$$, 'already holds');

-- Lock --------------------------------------------------------------------------
select pg_temp.as_user(:'tom');
select pg_temp.assert_raises('select public.start_block(24, 3, 0)', 'nobody holds your key');

select pg_temp.as_user(:'marc');
select pg_temp.assert_raises('select public.start_block(24, 0, 0)', 'nothing selected');
select pg_temp.assert_raises('select public.start_block(6, 3, 0)', 'between 12 and 72');
select id as marc_block from public.start_block(24, 5, 1) \gset
select pg_temp.assert_raises('select public.start_block(24, 5, 1)', 'already locked');

select pg_temp.as_user(:'sarah');
select id as sarah_block from public.start_block(48, 3, 0) \gset

select pg_temp.ok((select count(*) from public.blocks where status = 'active') = 2, 'two active blocks');
select pg_temp.ok((select started_at is not null from public.streaks where user_id = :'marc'), 'marc streak started');
select pg_temp.ok((select count(*) from public.notifications where category = 'BLOCK_STARTED') = 2, 'holders notified');

-- Cannot end a key while locked.
select pg_temp.as_user(:'marc');
select pg_temp.assert_raises(
  $$select public.end_key((select key_id from public.blocks where id = '$$ || :'marc_block' || $$'))$$,
  'while a block is active');

-- Request + decide ---------------------------------------------------------------
select pg_temp.assert_raises('select public.request_unlock(4)', 'between 5 and 1440');
select id as req1 from public.request_unlock(30) \gset
select id as req1_again from public.request_unlock(60) \gset
select pg_temp.ok(:'req1' = :'req1_again', 'second request while pending is idempotent');
select pg_temp.ok((select count(*) from public.notifications where category = 'UNLOCK_REQUEST') = 1, 'one push to holder');

-- Sarah's phone sees the pending request in her snapshot.
select pg_temp.as_user(:'sarah');
select public.me_snapshot() as snap \gset
select pg_temp.ok((:'snap'::jsonb) -> 'block' ->> 'id' = :'sarah_block', 'snapshot: own block');
select pg_temp.ok(jsonb_array_length((:'snap'::jsonb) -> 'held') = 1, 'snapshot: holds one key');
select pg_temp.ok((:'snap'::jsonb) -> 'held' -> 0 -> 'pending_request' ->> 'id' = :'req1', 'snapshot: pending request visible');
select pg_temp.ok((:'snap'::jsonb) -> 'held' -> 0 -> 'profile' ->> 'display_name' = 'Marc', 'snapshot: held profile');
select pg_temp.ok((:'snap'::jsonb) -> 'keyholder' -> 'profile' ->> 'display_name' = 'Marc', 'snapshot: my keyholder');
select pg_temp.ok(((:'snap'::jsonb) -> 'held' -> 0 ->> 'requests_this_week')::int = 1, 'snapshot: weekly request count');

-- Wrong holder cannot decide.
select pg_temp.as_user(:'tom');
select pg_temp.assert_raises($$select public.decide_unlock('$$ || :'req1' || $$', 'approved_timed', 15)$$, 'not your key');

select pg_temp.as_user(:'sarah');
select pg_temp.assert_raises($$select public.decide_unlock('$$ || :'req1' || $$', 'approved_timed', 4)$$, 'between 5 and 1440');
select status as req1_status from public.decide_unlock(:'req1', 'approved_timed', 15) \gset
select pg_temp.ok(:'req1_status' = 'approved', 'approved');
select pg_temp.ok((select unlock_until is not null from public.blocks where id = :'marc_block'), 'block carries unlock window');
select pg_temp.ok((select pause_until is not null from public.streaks where user_id = :'marc'), 'streak paused');
select pg_temp.ok((select count(*) from public.notifications where category = 'UNLOCK_DECIDED') = 1, 'requester notified');
select pg_temp.assert_raises($$select public.decide_unlock('$$ || :'req1' || $$', 'denied')$$, 'already decided');

-- Keyholder gives time without a request --------------------------------------------
select pg_temp.as_user(:'tom');
select pg_temp.assert_raises($$select public.holder_unlock('$$ || :'marc' || $$', 'approved_timed', 30)$$, 'do not hold');
select pg_temp.as_user(:'sarah');
select pg_temp.assert_raises($$select public.holder_unlock('$$ || :'marc' || $$', 'denied')$$, 'nothing to deny');
select unlock_until as hu_until from public.blocks where id = :'marc_block' \gset
select status as hu_status, coalesce(requested_minutes::text, 'null') as hu_requested from public.holder_unlock(:'marc', 'approved_timed', 60) \gset
select pg_temp.ok(:'hu_status' = 'approved' and :'hu_requested' = 'null', 'holder-initiated unlock is auto-approved with no requested minutes');
select pg_temp.ok((select unlock_until > :'hu_until'::timestamptz from public.blocks where id = :'marc_block'), 'unlock window extended');
select pg_temp.ok((select pause_until = unlock_until from public.streaks s, public.blocks b where s.user_id = :'marc' and b.id = :'marc_block'), 'streak pause follows the longer window');
select pg_temp.ok((select count(*) from public.unlock_requests where block_id = :'marc_block') = 2, 'two request rows');

-- Streak arithmetic with explicit clocks ------------------------------------------
do $$
declare u uuid := '44444444-4444-4444-4444-444444444444'; s public.streaks; t0 timestamptz := '2026-01-01 00:00+00';
begin
  insert into auth.users (id, raw_user_meta_data) values (u, '{"full_name":"Clock"}');
  perform public._streak_start(u, t0);
  select * into s from public.streaks where user_id = u;
  assert public.streak_seconds(s, t0 + interval '10 hours') = 36000, 'ten hours in';

  -- a 1h approved unlock at hour 10
  perform public._streak_pause(u, t0 + interval '11 hours', t0 + interval '10 hours');
  select * into s from public.streaks where user_id = u;
  assert public.streak_seconds(s, t0 + interval '10 hours 30 minutes') = 36000, 'clock frozen mid-pause';
  assert public.streak_seconds(s, t0 + interval '12 hours') = 39600, 'eleven hours counted after a one hour pause';

  -- settle folds the finished pause
  perform public._streak_settle(u, t0 + interval '12 hours');
  select * into s from public.streaks where user_id = u;
  assert s.pause_until is null and s.paused_seconds = 3600, 'pause folded';

  -- orphan at hour 20, re-lock inside grace => resume minus gap
  perform public._streak_orphan(u, t0 + interval '20 hours');
  select * into s from public.streaks where user_id = u;
  assert s.best_seconds = 68400, 'best recorded at orphan time (19h)';
  assert public.streak_seconds(s, t0 + interval '30 hours') = 68400, 'frozen during grace';
  perform public._streak_start(u, t0 + interval '28 hours');
  select * into s from public.streaks where user_id = u;
  assert s.grace_until is null and s.started_at = t0, 'resumed same streak';
  assert public.streak_seconds(s, t0 + interval '30 hours') = 68400 + 7200, 'resumed, gap excluded';

  -- orphan again and let grace lapse => zero on read, reset on next settle
  perform public._streak_orphan(u, t0 + interval '40 hours');
  select * into s from public.streaks where user_id = u;
  assert public.streak_seconds(s, t0 + interval '70 hours') = 0, 'expired grace reads as zero';
  perform public._streak_settle(u, t0 + interval '70 hours');
  select * into s from public.streaks where user_id = u;
  assert s.started_at is null and s.best_seconds > 0, 'reset after grace, record kept';

  -- reset records the best
  perform public._streak_start(u, t0 + interval '100 hours');
  perform public._streak_reset(u, t0 + interval '300 hours');
  select * into s from public.streaks where user_id = u;
  assert s.best_seconds = 720000, 'new record 200h';
end $$;
select 'ok: streak arithmetic';

-- Break Glass ------------------------------------------------------------------
select pg_temp.as_user(:'marc');
select break_glass_ends_at as bg_ends from public.start_break_glass() \gset
select pg_temp.ok((:'bg_ends'::timestamptz - now()) between interval '23 hours 59 minutes' and interval '24 hours 1 minute', 'ends in 24h');
select pg_temp.ok((select count(*) from public.notifications where category = 'BREAK_GLASS_STARTED') = 1, 'holder pushed');
select break_glass_ends_at as bg_ends2 from public.start_break_glass() \gset
select pg_temp.ok(:'bg_ends' = :'bg_ends2', 'starting twice is idempotent');

select public.cancel_break_glass();
select pg_temp.ok((select break_glass_ends_at is null from public.blocks where id = :'marc_block'), 'cancelled');
select pg_temp.ok((select started_at is not null from public.streaks where user_id = :'marc'), 'streak intact after cancel');

select pg_temp.assert_raises('select public.complete_break_glass()', 'not due');
select public.start_break_glass();
select pg_temp.assert_raises('select public.complete_break_glass()', 'not due');

-- Lengthen only.
select pg_temp.assert_raises('select public.lengthen_cooling_off(12)', 'only lengthen');
select cooling_off_hours as coh from public.lengthen_cooling_off(48) \gset
select pg_temp.ok(:coh = 48, 'lengthened to 48');

-- Simulate the clock: make it due, then let cron complete it.
update public.blocks set break_glass_ends_at = now() - interval '1 minute' where id = :'marc_block';
select pg_temp.as_nobody();
select public.cron_tick() as tick \gset
select pg_temp.ok(((:'tick'::jsonb) ->> 'completed_break_glass')::int = 1, 'cron completed one break glass');
select pg_temp.ok((select status = 'ended' and ended_reason = 'break_glass' from public.blocks where id = :'marc_block'), 'marc block ended by break glass');
select pg_temp.ok((select started_at is null from public.streaks where user_id = :'marc'), 'marc streak reset');
select pg_temp.ok((select count(*) from public.keys where status = 'active') = 0, 'pact dissolved both ways');
select pg_temp.ok((select status = 'ended' and ended_reason = 'orphaned' from public.blocks where id = :'sarah_block'), 'sarah orphaned');
select pg_temp.ok((select grace_until is not null and started_at is not null from public.streaks where user_id = :'sarah'), 'sarah on grace');
select pg_temp.ok((select count(*) from public.notifications where category = 'BREAK_GLASS_COMPLETED') = 1, 'holder told of completion');
select pg_temp.ok((select count(*) from public.notifications where category = 'BLOCK_ENDED' and data ->> 'reason' = 'orphaned') = 1, 'sarah told she is orphaned');

-- Sarah re-locks inside grace with a new keyholder and keeps her streak ------------
select pg_temp.as_user(:'sarah');
select public.create_invite('hold_mine') as code3 \gset
select pg_temp.as_user(:'tom');
select count(*) from public.accept_invite(:'code3');
select pg_temp.as_user(:'sarah');
select started_at as sarah_started_before from public.streaks where user_id = :'sarah' \gset
select id as sarah_block2 from public.start_block(24, 2, 0) \gset
select pg_temp.ok((select started_at = :'sarah_started_before'::timestamptz and grace_until is null and pause_started_at is null
                     from public.streaks where user_id = :'sarah'), 'streak resumed after re-lock');

-- Block modes -------------------------------------------------------------------
select pg_temp.assert_raises($$select public.start_block(24, 0, 0, 'weird', 0)$$, 'unknown block mode');

-- A "no access" heartbeat no longer ends a block: it only marks it unverified.
select public.heartbeat(false, true);
select pg_temp.ok((select status = 'active' and not verified from public.blocks where id = :'sarah_block2'), 'unauthorized heartbeat keeps the block');
select pg_temp.ok((select count(*) from public.events where block_id = :'sarah_block2' and type = 'heartbeat_unauthorized') = 1, 'unauthorized heartbeat is logged');

-- Heartbeat + revocation --------------------------------------------------------
select public.heartbeat(true, true);
select pg_temp.ok((select verified from public.blocks where id = :'sarah_block2'), 'verified after heartbeat');
-- A second heartbeat right away writes nothing, so it can't set off a refresh loop.
update public.blocks set last_heartbeat_at = now() - interval '1 minute' where id = :'sarah_block2';
select last_heartbeat_at as hb_before from public.blocks where id = :'sarah_block2' \gset
select public.heartbeat(true, true);
select pg_temp.ok((select last_heartbeat_at = :'hb_before'::timestamptz from public.blocks where id = :'sarah_block2'), 'repeat heartbeat writes nothing');

-- Cron flags a quiet phone once.
update public.blocks set last_heartbeat_at = now() - interval '13 hours' where id = :'sarah_block2';
select pg_temp.as_nobody();
select public.cron_tick() as tick2 \gset
select public.cron_tick() as tick3 \gset
select pg_temp.ok(((:'tick2'::jsonb) ->> 'flagged_heartbeats')::int = 1, 'quiet phone flagged');
select pg_temp.ok(((:'tick3'::jsonb) ->> 'flagged_heartbeats')::int = 0, 'alerted only once');
select pg_temp.ok((select not verified from public.blocks where id = :'sarah_block2'), 'block unverified');
select pg_temp.ok(not exists (select 1 from public.notifications where category = 'HEARTBEAT_MISSED'), 'nobody is notified of a quiet phone');

-- Device secret path (extensions) ----------------------------------------------
select pg_temp.as_user(:'sarah');
select id as dev_id, device_secret as dev_secret from public.register_device('abc123') \gset
select id as dev_id2 from public.register_device('def456', :'dev_id') \gset
select pg_temp.ok(:'dev_id' = :'dev_id2', 'register_device updates in place');
select pg_temp.ok((select lang from public.devices where id = :'dev_id') is null, 'a device starts with no language');
select pg_temp.ok((public.register_device(null, :'dev_id', 'fr')).lang = 'fr', 'register_device records French');
select pg_temp.ok((public.register_device('ghi789', :'dev_id')).lang = 'fr', 'an update without a language keeps it');
select pg_temp.ok((public.register_device(null, :'dev_id', 'de')).lang = 'fr', 'an unsupported language is ignored');
select pg_temp.ok((public.register_device(null, :'dev_id', null, 'Europe/Paris')).tz = 'Europe/Paris', 'register_device records the time zone');
select pg_temp.ok((public.register_device(null, :'dev_id', 'fr', 'Mars/Olympus')).tz = 'Europe/Paris', 'an unknown time zone is ignored');
select pg_temp.ok((public.register_device('jkl012', :'dev_id')).tz = 'Europe/Paris', 'an update without a time zone keeps it');
select pg_temp.ok(public._next_midnight(:'sarah', '2026-12-15 22:30+00') = '2026-12-15 23:00+00', 'midnight where they live: Paris in winter');
select pg_temp.ok(public._next_midnight(:'sarah', '2027-07-12 21:30+00') = '2027-07-12 22:00+00', 'and in summer');
select pg_temp.ok(public._next_midnight(:'sarah', '2026-12-15 23:30+00') = '2026-12-16 23:00+00', 'just after midnight it is the next one');

select pg_temp.as_nobody();
select public.device_event(:'dev_secret', 'heartbeat', '{"authorized": true, "shielded": true}');
select pg_temp.ok((select verified from public.blocks where id = :'sarah_block2'), 'device heartbeat re-verifies');
select pg_temp.assert_raises($$select public.device_event('nope', 'heartbeat', '{}')$$, 'unknown device');

-- The midnight heartbeat from the extension can wrongly say "not authorized".
-- It must not end the block or mark it unverified.
update public.blocks set started_at = now() - interval '6 hours' where id = :'sarah_block2';
select public.device_event(:'dev_secret', 'heartbeat', '{"authorized": false, "shielded": true}');
select pg_temp.ok((select status = 'active' and verified from public.blocks where id = :'sarah_block2'), 'extension heartbeat saying not authorized is ignored');
select pg_temp.ok((select count(*) from public.events where block_id = :'sarah_block2' and type = 'extension_heartbeat') = 2, 'extension heartbeats are logged');
update public.blocks set started_at = now() where id = :'sarah_block2';

select public.device_event(:'dev_secret', 'request_unlock', '{"minutes": 15}');
select pg_temp.ok((select count(*) from public.unlock_requests where block_id = :'sarah_block2' and status = 'pending') = 1, 'shield button creates a request');

-- A revocation report in the first two minutes of a block is ignored.
select public.device_event(:'dev_secret', 'revoked', '{}');
select pg_temp.ok((select status = 'active' from public.blocks where id = :'sarah_block2'), 'early revocation ignored');
update public.blocks set started_at = now() - interval '10 minutes' where id = :'sarah_block2';

-- Revocation ends the block, resets the streak, keeps the key.
select public.device_event(:'dev_secret', 'revoked', '{}');
select pg_temp.ok((select status = 'ended' and ended_reason = 'revoked' from public.blocks where id = :'sarah_block2'), 'revoked block ended');
select pg_temp.ok((select started_at is null from public.streaks where user_id = :'sarah'), 'revoked streak reset');
select pg_temp.ok((select count(*) from public.keys where status = 'active' and locked_id = :'sarah') = 1, 'key survives revocation');
select pg_temp.ok((select count(*) from public.unlock_requests where block_id = :'sarah_block2' and status = 'cancelled') = 1, 'pending request cancelled');
select pg_temp.ok((select count(*) from public.notifications where category = 'REVOKED') = 1, 'holder told of revocation');

-- Keyholder may resign once nothing is locked.
select pg_temp.as_user(:'tom');
select ended_reason as resign_reason from public.end_key((select id from public.keys where status = 'active' and holder_id = :'tom')) \gset
select pg_temp.ok(:'resign_reason' = 'holder_resigned', 'holder resigned');

-- all_except mode: lock with zero picked apps is allowed, counts recorded.
select pg_temp.as_user(:'tom');
select public.create_invite('hold_mine') as code4 \gset
select pg_temp.as_user(:'marc');
select count(*) from public.accept_invite(:'code4');
select pg_temp.as_user(:'tom');
select mode as tom_mode, allowed_count as tom_allowed from public.start_block(24, 0, 0, 'all_except', 5) \gset
select pg_temp.ok(:'tom_mode' = 'all_except' and :tom_allowed = 5, 'all_except block stores mode and allowed count');
select pg_temp.ok((select body like '%Everything is blocked except 5 apps.%' from public.notifications where category = 'BLOCK_STARTED' order by id desc limit 1), 'holder told everything except 5 apps');
select pg_temp.assert_raises('select public.start_block(24, 0, 0)', 'already locked');
select id as tom_block from public.blocks where user_id = :'tom' and status = 'active' \gset

-- Nicknames ------------------------------------------------------------------------
select pg_temp.as_user(:'marc');
select public.set_nickname(:'tom', '  Tommy  ');
select public.me_snapshot() as marc_nick_snap \gset
select pg_temp.ok((select h -> 'profile' ->> 'display_name' = 'Tommy' and h -> 'profile' ->> 'real_name' = 'Someone'
                     from jsonb_array_elements((:'marc_nick_snap'::jsonb) -> 'held') h
                    where h -> 'profile' ->> 'id' = :'tom'), 'holder sees their nickname, real name kept');
select pg_temp.assert_raises($$select public.set_nickname('99999999-9999-9999-9999-999999999999', 'x')$$, 'not connected');
select pg_temp.assert_raises($$select public.set_nickname('$$ || :'marc' || $$', 'me')$$, 'own name');
select public._notify(:'marc', 'Someone is asking for time', 'Someone wants 15 min.', 'TEST');
select pg_temp.ok((select title = 'Tommy is asking for time' and body = 'Tommy wants 15 min.'
                     from public.notifications where category = 'TEST' order by id desc limit 1), 'pushes use the nickname');
select pg_temp.as_user(:'tom');
select pg_temp.ok((public.me_snapshot() -> 'keyholder' -> 'profile' ->> 'display_name') = 'Marc', 'nicknames are per person');
select pg_temp.as_user(:'marc');
select public.set_nickname(:'tom', '');
select pg_temp.ok((select h -> 'profile' ->> 'display_name' = 'Someone'
                     from jsonb_array_elements(public.me_snapshot() -> 'held') h
                    where h -> 'profile' ->> 'id' = :'tom'), 'clearing a nickname shows the real name');
select public.set_nickname(:'tom', 'Tommy');

-- Daily allowance -------------------------------------------------------------------
select pg_temp.as_user(:'tom');
select allowance_minutes as tom_allow from public.set_block_allowance(30) \gset
select pg_temp.ok(:tom_allow = 30, 'allowance chosen at lock');
select pg_temp.ok(((public.me_snapshot() -> 'block' ->> 'allowance_minutes')::int) = 30, 'snapshot shows the allowance');
update public.blocks set started_at = now() - interval '10 minutes' where id = :'tom_block';
select pg_temp.assert_raises('select public.set_block_allowance(60)', 'only your keyholder');
select allowance_minutes as tom_allow2 from public.set_block_allowance(15) \gset
select pg_temp.ok(:tom_allow2 = 15, 'allowance can go down any time');
select pg_temp.assert_raises('select public.set_block_allowance(500)', 'between 0 and 240');
select allowance_minutes as tom_allow3 from public.set_block_allowance(0) \gset
select pg_temp.ok(:tom_allow3 = 0, 'allowance can be turned off');

-- Changing apps while locked -----------------------------------------------------
-- Stricter changes are reported straight away.
select allowed_count as tom_allowed2 from public.update_block_apps(0, 0, 4) \gset
select pg_temp.ok(:tom_allowed2 = 4, 'stricter change updates the block size');
select pg_temp.ok((select count(*) from public.events where block_id = :'tom_block' and type = 'apps_changed') = 1, 'stricter change logged');

-- Opening apps up is a request to the keyholder.
select pg_temp.assert_raises('select public.request_app_change(0, 0, 0, 0, 4)', 'nothing to open up');
select id as change1, kind as change1_kind from public.request_app_change(2, 0, 0, 0, 6) \gset
select pg_temp.ok(:'change1_kind' = 'apps', 'app change stored as kind apps');
select pg_temp.ok((select (change ->> 'opened_apps')::int = 2 and change ->> 'mode' = 'all_except' from public.unlock_requests where id = :'change1'), 'app change records what opens');
select pg_temp.ok((select user_id = :'marc' and body = 'They are asking to keep 2 more apps open.'
                     from public.notifications where category = 'APP_CHANGE_REQUEST' order by id desc limit 1), 'holder asked to keep 2 more apps open');
select pg_temp.ok(public._fmt_opened('selected', 1, 1) = 'unblock 1 app and 1 category', 'selected-mode wording');
select pg_temp.ok(public._fmt_opened('selected', 0, 3) = 'unblock 3 categories', 'selected-mode wording, categories only');
select pg_temp.ok(public._fmt_opened('all_except', 1, 1) = 'keep 1 more app and 1 more category open', 'all-except wording with a category');
-- 0026: websites.
select pg_temp.ok(public._fmt_opened('selected', 0, 0, 1) = 'unblock 1 website', 'one website');
select pg_temp.ok(public._fmt_opened('selected', 2, 0, 3) = 'unblock 2 apps and 3 websites', 'apps and websites');
select pg_temp.ok(public._fmt_opened('selected', 3, 1, 2) = 'unblock 3 apps, 1 category and 2 websites', 'three kinds');
select pg_temp.ok(public._fmt_opened('all_except', 1, 0, 2) = 'keep 1 more app open and unblock 2 websites', 'all-except with websites');
select pg_temp.ok(public._fmt_opened('all_except', 0, 0, 1) = 'unblock 1 website', 'all-except, websites only');

-- A request for time is separate and not swallowed by the app change.
select id as tom_time_req from public.request_unlock(80) \gset
select pg_temp.ok(:'tom_time_req' <> :'change1', 'time request is separate from the app change');
select pg_temp.ok((select body = 'They are asking for 1 h 20 min.' from public.notifications where category = 'UNLOCK_REQUEST' order by id desc limit 1), 'time request reads 1 h 20 min');
select public.me_snapshot() as tom_snap \gset
select pg_temp.ok((:'tom_snap'::jsonb) -> 'my_pending_request' ->> 'id' = :'tom_time_req', 'snapshot: pending time request');
select pg_temp.ok((:'tom_snap'::jsonb) -> 'my_app_change' ->> 'status' = 'pending', 'snapshot: pending app change');

select pg_temp.as_user(:'marc');
select public.me_snapshot() as marc_snap \gset
select pg_temp.ok((select (h -> 'pending_app_change' ->> 'id') = :'change1' and (h -> 'pending_request' ->> 'id') = :'tom_time_req'
                     from jsonb_array_elements((:'marc_snap'::jsonb) -> 'held') h
                    where h -> 'profile' ->> 'id' = :'tom'), 'holder snapshot shows both requests');
select pg_temp.assert_raises($$select public.decide_unlock('$$ || :'change1' || $$', 'approved_timed', 30)$$, 'not a request for time');

select pg_temp.as_user(:'sarah');
select pg_temp.assert_raises($$select public.decide_app_change('$$ || :'change1' || $$', true)$$, 'not your key');

select pg_temp.as_user(:'marc');
select status as change1_status from public.decide_app_change(:'change1', true) \gset
select pg_temp.ok(:'change1_status' = 'approved', 'holder approves the app change');
select pg_temp.ok((select user_id = :'tom' and (data ->> 'approved')::boolean
                     from public.notifications where category = 'APP_CHANGE_DECIDED' order by id desc limit 1), 'locked person told it was approved');
select pg_temp.ok((select status = 'pending' from public.unlock_requests where id = :'tom_time_req'), 'time request still waiting');
select pg_temp.assert_raises($$select public.decide_app_change('$$ || :'change1' || $$', false)$$, 'already decided');
select pg_temp.assert_raises($$select public.decide_app_change('$$ || :'tom_time_req' || $$', true)$$, 'not an app change');

-- Giving time folds the time request, never an app change.
select id as folded from public.holder_unlock(:'tom', 'approved_timed', 60) \gset
select pg_temp.ok(:'folded' = :'tom_time_req', 'holder_unlock folds the time request');
select pg_temp.ok((select body = 'You have 1 h. The block comes back on its own.' from public.notifications where category = 'UNLOCK_DECIDED' order by id desc limit 1), 'approval reads 1 h');

-- A new app change replaces the previous one; withdrawing cancels it.
select pg_temp.as_user(:'tom');
select id as change2 from public.request_app_change(1, 0, 0, 0, 5) \gset
select id as change3 from public.request_app_change(3, 0, 0, 0, 7) \gset
select pg_temp.ok((select status = 'cancelled' from public.unlock_requests where id = :'change2'), 'newer app change replaces the older one');
select public.cancel_app_change();
select pg_temp.ok((select status = 'cancelled' from public.unlock_requests where id = :'change3'), 'withdrawn app change is cancelled');
select pg_temp.ok((public.me_snapshot() -> 'my_app_change' ->> 'id') = :'change3', 'snapshot reports the latest app change');

select pg_temp.as_user(:'marc');
select pg_temp.assert_raises($$select public.decide_app_change('$$ || :'change3' || $$', true)$$, 'already decided');

-- 0026: websites. The count only: which ones stays on the phone.
select pg_temp.as_user(:'tom');
select website_count as tom_sites from public.update_block_apps(0, 0, 7, 3) \gset
select pg_temp.ok(:tom_sites = 3, 'website count stored');
select pg_temp.ok((select website_count = 3 from public.update_block_apps(0, 0, 7)), 'no count keeps it');
select pg_temp.ok((public.me_snapshot() -> 'block' ->> 'website_count')::int = 3, 'snapshot: website count');
select id as change4 from public.request_app_change(0, 0, 0, 0, 7, 1) \gset
select pg_temp.ok((select (change ->> 'opened_websites')::int = 1 and (change ->> 'website_count')::int = 2
                     from public.unlock_requests where id = :'change4'), 'website request records what opens');
select pg_temp.ok((select title = 'Tommy wants to change their blocked websites' and body = 'They are asking to unblock 1 website.'
                     from public.notifications where category = 'APP_CHANGE_REQUEST' order by id desc limit 1), 'holder asked to unblock a website');
select id as change5 from public.request_app_change(p_opened_apps => 1, p_opened_categories => 0, p_app_count => 0,
  p_category_count => 0, p_allowed_count => 8, p_opened_websites => 2, p_website_count => 1) \gset
select pg_temp.ok((select status = 'cancelled' from public.unlock_requests where id = :'change4'), 'one request at a time, websites too');
select pg_temp.ok((select title = 'Tommy wants to change their blocked apps and websites'
                          and body = 'They are asking to keep 1 more app open and unblock 2 websites.'
                     from public.notifications where category = 'APP_CHANGE_REQUEST' order by id desc limit 1), 'apps and websites together');
select pg_temp.as_user(:'marc');
select public.decide_app_change(:'change5', false);
select pg_temp.ok((select title = 'Marc said no to your app and website change' and body = 'Your blocked apps and websites stay as they were.'
                     from public.notifications where category = 'APP_CHANGE_DECIDED' order by id desc limit 1), 'mixed decision wording');
select pg_temp.as_user(:'tom');
select id as change6 from public.request_app_change(0, 0, 0, 0, 7, 1) \gset
select pg_temp.as_user(:'marc');
select public.decide_app_change(:'change6', true);
select pg_temp.ok((select title = 'Marc approved your website change' and body = 'Your websites are updated.'
                     from public.notifications where category = 'APP_CHANGE_DECIDED' order by id desc limit 1), 'website decision wording');
select pg_temp.as_user(:'tom');
select pg_temp.ok((select website_count = 2 from public.update_block_apps(0, 0, 7, 2)), 'fewer websites after approval');
select pg_temp.as_user(:'marc');
select pg_temp.assert_raises('select public.request_app_change(1, 0, 0, 0, 1)', 'not locked');
select pg_temp.assert_raises('select public.update_block_apps(0, 0, 1)', 'not locked');

-- Key history for the detail page --------------------------------------------------
select public.key_history(:'tom') as tom_hist \gset
select pg_temp.ok(((:'tom_hist'::jsonb) ->> 'requests')::int = 1, 'history: one request for time from tom');
select pg_temp.ok(((:'tom_hist'::jsonb) ->> 'given')::int = 1 and ((:'tom_hist'::jsonb) ->> 'unlocked_minutes')::int = 60, 'history: one hour given');
select pg_temp.ok(jsonb_array_length((:'tom_hist'::jsonb) -> 'requests_list') = 7, 'history: time and app requests listed (3 about websites)');
select pg_temp.ok(jsonb_array_length((:'tom_hist'::jsonb) -> 'blocks') = 1, 'history: the current block');
select pg_temp.as_user(:'sarah');
select pg_temp.assert_raises($$select public.key_history('$$ || :'tom' || $$')$$, 'do not hold');
select pg_temp.as_user(:'marc');

-- The allowance is the locked person's: the keyholder only answers -------------------
select allowance_minutes as before_try from public.blocks where id = :'tom_block' \gset
select pg_temp.assert_raises($$select public.holder_set_allowance('$$ || :'tom' || $$', 45)$$, 'only they can change their allowance');
select pg_temp.assert_raises($$select public.holder_set_allowance('$$ || :'tom' || $$', 0)$$, 'only they can change their allowance');
select pg_temp.assert_raises($$select public.holder_set_allowance_days('$$ || :'tom' || $$', array[30,30,30,30,30,120,120])$$, 'only they can change their allowance');
select pg_temp.ok((select allowance_minutes = :before_try and allowance_days is null from public.blocks where id = :'tom_block'), 'a keyholder can''t change the allowance');

select pg_temp.as_user(:'tom');
select id as allow_req0 from public.request_allowance(45) \gset
select pg_temp.as_user(:'marc');
select public.decide_allowance(:'allow_req0', true);
select pg_temp.ok((select allowance_minutes = 45 and allowance_set_at is not null from public.blocks where id = :'tom_block'), 'the keyholder''s yes sets it, time-stamped');
select pg_temp.ok((select user_id = :'tom' and body = 'It''s now 45 min a day.' from public.notifications
                    where category = 'ALLOWANCE_CHANGED' order by id desc limit 1), 'locked person told of the new allowance');

select pg_temp.as_user(:'tom');
select pg_temp.assert_raises('select public.request_allowance(30)', 'more than you have now');
select id as allow_req1 from public.request_allowance(60) \gset
select pg_temp.ok(((public.me_snapshot() -> 'my_allowance_request' ->> 'minutes')::int) = 60, 'snapshot shows my allowance request');
select pg_temp.ok((select user_id = :'marc' and title = 'Tommy wants a bigger daily allowance' and body = 'From 45 min to 1 h a day.'
                     from public.notifications where category = 'ALLOWANCE_REQUEST' order by id desc limit 1), 'keyholder asked for more allowance');
select pg_temp.as_user(:'marc');
select pg_temp.ok((select (h -> 'pending_allowance' ->> 'minutes')::int = 60
                     from jsonb_array_elements(public.me_snapshot() -> 'held') h
                    where h -> 'profile' ->> 'id' = :'tom'), 'keyholder sees the allowance request');
select status as allow_dec1 from public.decide_allowance(:'allow_req1', false) \gset
select pg_temp.ok(:'allow_dec1' = 'denied', 'keyholder can say no');
select pg_temp.ok((select allowance_minutes = 45 from public.blocks where id = :'tom_block'), 'a no keeps the allowance');
select pg_temp.ok((select body = 'It stays at 45 min a day.' from public.notifications
                    where category = 'ALLOWANCE_DECIDED' order by id desc limit 1), 'locked person told it stays');

select pg_temp.as_user(:'tom');
select id as allow_req2 from public.request_allowance(60) \gset
select pg_temp.as_user(:'marc');
select public.decide_allowance(:'allow_req2', true);
select pg_temp.ok((select allowance_minutes = 60 from public.blocks where id = :'tom_block'), 'approval raises the allowance');
select pg_temp.assert_raises($$select public.decide_allowance('$$ || :'allow_req2' || $$', true)$$, 'already decided');

select pg_temp.as_user(:'tom');
select allowance_minutes as tom_down from public.set_block_allowance(30) \gset
select pg_temp.ok(:tom_down = 30, 'locked person can turn it down');
select pg_temp.assert_raises('select public.set_block_allowance(60)', 'only your keyholder');

-- Turned off alone, it comes back only by asking.
select public.set_block_allowance(0);
select pg_temp.ok((select allowance_minutes = 0 from public.blocks where id = :'tom_block'), 'locked person can turn it off');
select pg_temp.assert_raises('select public.set_block_allowance(30)', 'only your keyholder');
select id as allow_back from public.request_allowance(30) \gset
select pg_temp.as_user(:'marc');
select public.decide_allowance(:'allow_back', true);
select pg_temp.ok((select allowance_minutes = 30 from public.blocks where id = :'tom_block'), 'and have it back once the keyholder approves');

-- A different allowance on different days (Monday first) ------------------------------
select pg_temp.as_user(:'tom');
select pg_temp.assert_raises('select public.request_allowance_days(array[30,30])', 'seven amounts');
select pg_temp.assert_raises('select public.request_allowance_days(array[30,30,30,30,30,30,500])', 'seven amounts');
select id as week_req0 from public.request_allowance_days(array[30,30,30,30,30,120,120]) \gset
select pg_temp.as_user(:'marc');
select public.decide_allowance(:'week_req0', true);
select pg_temp.ok((select allowance_days = array[30,30,30,30,30,120,120] and allowance_minutes = 120
                     from public.blocks where id = :'tom_block'), 'a week is approved; minutes holds the biggest day');
select pg_temp.ok((select body = 'It''s now 30 min on weekdays, 2 h at weekends.' from public.notifications
                    where category = 'ALLOWANCE_CHANGED' order by id desc limit 1), 'locked person told of the week');

select pg_temp.as_user(:'tom');
select pg_temp.ok((public.me_snapshot() -> 'block' -> 'allowance_days') = '[30,30,30,30,30,120,120]'::jsonb, 'snapshot shows the week');
select pg_temp.assert_raises('select public.set_block_allowance_days(array[45,30,30,30,30,120,120])', 'only your keyholder');
select pg_temp.assert_raises('select public.set_block_allowance(60)', 'only your keyholder');
select public.set_block_allowance_days(array[30,30,30,30,30,60,120]);
select pg_temp.ok((select allowance_days = array[30,30,30,30,30,60,120] from public.blocks where id = :'tom_block'), 'locked person lowers one day');
select pg_temp.assert_raises('select public.request_allowance_days(array[30,30,30,30,30,60,60])', 'more than you have now');
select id as week_req1 from public.request_allowance_days(array[30,30,30,30,30,90,120]) \gset
select pg_temp.ok((select body = 'They are asking for up to 2 h a day, set day by day. Now: up to 2 h a day, set day by day.'
                     from public.notifications where category = 'ALLOWANCE_REQUEST' order by id desc limit 1), 'keyholder asked for a bigger week');
select pg_temp.as_user(:'marc');
select public.decide_allowance(:'week_req1', true);
select pg_temp.ok((select allowance_days = array[30,30,30,30,30,90,120] from public.blocks where id = :'tom_block'), 'approval applies the week asked for');

select pg_temp.as_user(:'tom');
select public.set_block_allowance_days(array[30,30,30,30,30,30,30]);
select pg_temp.ok((select allowance_days is null and allowance_minutes = 30 from public.blocks where id = :'tom_block'), 'the same every day is stored as one amount');
select pg_temp.as_user(:'marc');

-- Time is a balance ------------------------------------------------------------------
select pg_temp.zone_at(12) as noon_tz \gset
insert into public.devices (user_id, tz) values (:'tom', :'noon_tz'), (:'marc', :'noon_tz');
-- Tom is in the middle of an hour Marc gave him earlier. More time extends it.
select extract(epoch from unlock_until)::int as until_before from public.blocks where id = :'tom_block' \gset
select public.give_credit(:'tom', 30);
select pg_temp.ok((select extract(epoch from unlock_until)::int - :until_before = 1800 from public.blocks where id = :'tom_block'), 'time given while using it extends it');
select pg_temp.ok((select body = 'Added to the time you''re using now.' from public.notifications where category = 'CREDIT_GIVEN' order by id desc limit 1), 'told it was added');

-- Locking again early keeps the rest.
select pg_temp.as_user(:'tom');
select credit_seconds as left1 from public.stop_credit() \gset
select pg_temp.ok(:left1 between 5300 and 5400, 'locking again keeps what is left (about 90 min)');
select pg_temp.ok((select unlock_until is null from public.blocks where id = :'tom_block'), 'apps lock again');
select pg_temp.ok((select pause_started_at is null and pause_until is null from public.streaks where user_id = :'tom'), 'streak runs again');

-- Using it opens the apps until the balance runs out.
select extract(epoch from (unlock_until - now()))::int as session_len from public.use_credit() \gset
select pg_temp.ok(:session_len = :left1, 'use my time opens the apps for the whole balance');
select pg_temp.ok((select credit_seconds = 0 from public.blocks where id = :'tom_block'), 'balance is in use');
select pg_temp.assert_raises('select public.use_credit()', 'already using time');
select credit_seconds as left2 from public.stop_credit() \gset

-- The locked-app page can do the same through the phone's own channel.
select device_secret as tom_secret from public.register_device(null, null) \gset
select pg_temp.ok((public.device_event(:'tom_secret', 'status') ->> 'credit_seconds')::int = :left2
                  and public.device_event(:'tom_secret', 'status') ->> 'unlock_until' is null,
                  'status tells the phone what time is saved');
select pg_temp.ok((public.device_event(:'tom_secret', 'use_time') ->> 'unlock_until') is not null, 'use_time from the locked page starts the saved time');
select pg_temp.ok((select unlock_until > now() and credit_seconds = 0 from public.blocks where id = :'tom_block'), 'and the apps are open');
select pg_temp.as_user(:'tom');
select credit_seconds as left2 from public.stop_credit() \gset

-- Time given while locked starts by itself, with what was saved, and answers a request.
select id as tom_ask from public.request_unlock(30) \gset
select pg_temp.as_user(:'marc');
select extract(epoch from (unlock_until - now()))::int as started_len, credit_seconds as left3
  from public.give_credit(:'tom', 20) \gset
select pg_temp.ok(:started_len between :left2 + 1190 and :left2 + 1200 and :left3 = 0, 'everything-except: time given starts at once, with what was saved');
select pg_temp.ok((select pause_until is not null from public.streaks where user_id = :'tom'), 'streak pauses while it runs');
select pg_temp.ok((select status = 'approved' and approved_minutes = 20 from public.unlock_requests where id = :'tom_ask'), 'it answers the request');
select pg_temp.ok((select body like 'Your apps are open now.%' from public.notifications where category = 'CREDIT_GIVEN' order by id desc limit 1), 'told the apps are open');
select pg_temp.ok((select body = 'Your apps are open now. Lock again any time to keep the rest until midnight.' from public.notifications where category = 'CREDIT_GIVEN' order by id desc limit 1), 'and that the rest keeps until midnight');

-- Given time ends at midnight (0024): an everything-except clock stops then.
select pg_temp.zone_at(23) as late_tz \gset
update public.devices set tz = :'late_tz' where user_id = :'tom' and tz is not null;
select pg_temp.as_user(:'tom');
select public.stop_credit();
-- (Its end was worked out in the noon zone; phones don't move zones mid-test.)
update public.blocks set credit_expires_at = null where id = :'tom_block';
select pg_temp.as_user(:'marc');
select unlock_until as tom_until, credit_expires_at as tom_expires from public.give_credit(:'tom', 120) \gset
select pg_temp.ok(:'tom_expires'::timestamptz = ((now() at time zone :'late_tz')::date + 1)::timestamp at time zone :'late_tz', 'time given ends at the next midnight where they live');
select pg_temp.ok(:'tom_until'::timestamptz = :'tom_expires'::timestamptz, 'late in the evening the clock stops at midnight');
select pg_temp.as_user(:'tom');
select credit_seconds as tom_saved from public.stop_credit() \gset
select pg_temp.ok(:tom_saved <= 3600, 'locking again keeps only what is left before midnight');
update public.blocks set credit_expires_at = now() - interval '1 second' where id = :'tom_block';
select pg_temp.assert_raises('select public.use_credit()', 'no time to use');
select public.expire_given_time();
select pg_temp.ok((select credit_seconds = 0 and credit_expires_at is null from public.blocks where id = :'tom_block'), 'saved time is gone after midnight');
select pg_temp.ok((select (payload ->> 'seconds')::int = :tom_saved from public.events where block_id = :'tom_block' and type = 'credit_expired' order by id desc limit 1), 'and what went is logged');
update public.devices set tz = :'noon_tz' where user_id = :'tom' and tz is not null;
select pg_temp.as_user(:'marc');
select pg_temp.as_user(:'sarah');
select pg_temp.assert_raises($$select public.give_credit('$$ || :'tom' || $$', 10)$$, 'do not hold an active block');

-- Picked apps: given time opens them at once, and only minutes used count -----------
select pg_temp.as_user(:'marc');
select public.create_invite('hold_mine') as code5 \gset
select pg_temp.as_user(:'sarah');
select count(*) from public.accept_invite(:'code5');
select pg_temp.as_user(:'marc');
select id as marc_block2 from public.start_block(24, 3, 0) \gset
select device_secret as marc_secret from public.register_device('marc-token') \gset
select paused_seconds as marc_paused0 from public.streaks where user_id = :'marc' \gset
select pg_temp.as_user(:'sarah');
select credit_seconds as m1, (unlock_until is null)::text as m1_closed from public.give_credit(:'marc', 30) \gset
select pg_temp.ok(:m1 = 1800 and :'m1_closed' = 'true', 'picked apps: time goes into the balance, no clock');
select pg_temp.ok((select body like 'Your apps are open until midnight. It only counts down%' from public.notifications where category = 'CREDIT_GIVEN' order by id desc limit 1), 'told it counts only while used, until midnight');

select pg_temp.as_nobody();
select public.device_event(:'marc_secret', 'credit_used', jsonb_build_object('block_id', :'marc_block2', 'used_seconds', 900));
select pg_temp.ok((select credit_seconds = 900 and credit_used_seconds = 900 from public.blocks where id = :'marc_block2'), 'minutes used come off the balance');
select public.device_event(:'marc_secret', 'credit_used', jsonb_build_object('block_id', :'marc_block2', 'used_seconds', 900));
select public.device_event(:'marc_secret', 'credit_used', jsonb_build_object('block_id', :'marc_block2', 'used_seconds', 600));
select pg_temp.ok((select credit_seconds = 900 from public.blocks where id = :'marc_block2'), 'repeat and late reports change nothing');
select public.device_event(:'marc_secret', 'credit_used', jsonb_build_object('block_id', :'tom_block', 'used_seconds', 1500));
select pg_temp.ok((select credit_seconds = 900 from public.blocks where id = :'marc_block2'), 'a report for another block is ignored');

select pg_temp.as_user(:'sarah');
select credit_seconds as m2 from public.give_credit(:'marc', 15) \gset
select pg_temp.ok(:m2 = 1800, 'more time adds to what is left');
select pg_temp.as_user(:'marc');
select credit_seconds as m3 from public.report_credit_used(:'marc_block2', 3600) \gset
select pg_temp.ok(:m3 = 0, 'the balance stops at zero');
select pg_temp.ok((select paused_seconds - :marc_paused0 = 2700 from public.streaks where user_id = :'marc'), 'minutes used do not count toward the streak');

-- Given time ends at midnight (0024): picked apps ----------------------------------
select pg_temp.as_user(:'sarah');
select credit_seconds as e1, credit_expires_at as e1_at from public.give_credit(:'marc', 30) \gset
select pg_temp.ok(:e1 = 1800 and :'e1_at'::timestamptz = ((now() at time zone :'noon_tz')::date + 1)::timestamp at time zone :'noon_tz', 'picked apps: the balance ends at midnight where they live');
select credit_expires_at as e2_at from public.give_credit(:'marc', 15) \gset
select pg_temp.ok(:'e2_at'::timestamptz = :'e1_at'::timestamptz, 'more time the same day ends at the same midnight');
select pg_temp.as_nobody();
select pg_temp.ok((public.device_event(:'marc_secret', 'status') ->> 'credit_expires_at')::numeric = extract(epoch from :'e1_at'::timestamptz), 'the phone is told when it ends');
-- Midnight passes: the minute job drops it.
update public.blocks set credit_expires_at = now() - interval '1 second' where id = :'marc_block2';
select pg_temp.ok(public.expire_given_time() = 1, 'the minute job finds it');
select pg_temp.ok((select credit_seconds = 0 and credit_expires_at is null from public.blocks where id = :'marc_block2'), 'given time is gone at midnight');
select pg_temp.ok((select (payload ->> 'seconds')::int = 2700 from public.events where block_id = :'marc_block2' and type = 'credit_expired' order by id desc limit 1), 'and the lost minutes are logged');
select pg_temp.ok(public.expire_given_time() = 0, 'nothing left to drop');
-- A report counted before midnight but sent after takes nothing more.
select credit_used_seconds as used_before from public.blocks where id = :'marc_block2' \gset
select public.device_event(:'marc_secret', 'credit_used', jsonb_build_object('block_id', :'marc_block2', 'used_seconds', :used_before + 300));
select pg_temp.ok((select credit_seconds = 0 and credit_used_seconds = :used_before + 300 from public.blocks where id = :'marc_block2'), 'a late report takes nothing off');
-- Yesterday's leftovers don't add to today's time, even before the job runs.
update public.blocks set credit_seconds = 600, credit_expires_at = now() - interval '1 second' where id = :'marc_block2';
select pg_temp.as_user(:'sarah');
select credit_seconds as e3 from public.give_credit(:'marc', 15) \gset
select pg_temp.ok(:e3 = 900, 'a new day starts from what is given today');
-- The phone asking after midnight sees it gone too.
update public.blocks set credit_expires_at = now() - interval '1 second' where id = :'marc_block2';
select pg_temp.as_nobody();
select pg_temp.ok((public.device_event(:'marc_secret', 'status') ->> 'credit_seconds')::int = 0
                  and public.device_event(:'marc_secret', 'status') ->> 'credit_expires_at' is null, 'status says nothing is left');
select pg_temp.as_user(:'marc');
select pg_temp.as_user(:'marc');

-- Unauthenticated callers are rejected.
select pg_temp.as_nobody();
select pg_temp.assert_raises('select public.me_snapshot()', 'not authenticated');
select pg_temp.assert_raises('select public.start_break_glass()', 'not authenticated');

-- RLS: a stranger sees nothing, a holder sees their person --------------------------
set role authenticated;
select pg_temp.as_user(:'tom');
select pg_temp.ok((select count(*) from public.blocks where user_id = :'marc') = 0, 'rls: stranger cannot read marc');
select pg_temp.ok((select count(*) from public.blocks where user_id = :'sarah') = 0, 'rls: a former holder no longer sees sarah');
select pg_temp.ok((select count(*) from public.profiles) = 2, 'rls: self plus people tied to you now (marc)');
select pg_temp.assert_raises($$select public.key_history('$$ || :'sarah' || $$')$$, 'do not hold that key');
select pg_temp.assert_raises($$select public.apply_billing_event('x', 'TEST', null, now())$$, 'permission denied');
select pg_temp.assert_raises($$select public.apply_billing_snapshot(null, now(), 'none')$$, 'permission denied');
select pg_temp.assert_raises('select count(*) from public.entitlements', 'permission denied');
select pg_temp.assert_raises('select count(*) from public.billing_events', 'permission denied');
select pg_temp.assert_raises($$select public.prepare_account_deletion('$$ || :'tom' || $$')$$, 'permission denied');
select pg_temp.assert_raises($$select public._has_access('$$ || :'tom' || $$')$$, 'permission denied');
select pg_temp.ok((select count(*) from public.nicknames) = 0, 'rls: nicknames are private to who set them');
select pg_temp.assert_raises('select public.cron_tick()', 'permission denied');
select pg_temp.assert_raises($$select public.device_event('x', 'heartbeat', '{}')$$, 'permission denied');
select pg_temp.assert_raises('select public.notify_send_push()', 'permission denied');
select pg_temp.assert_raises($$select public._fmt_opened('selected', 1, 0)$$, 'permission denied');
select pg_temp.assert_raises($$select public._fmt_opened('selected', 1, 0, 0)$$, 'permission denied');
select pg_temp.assert_raises($$select public._change_noun('{}', true)$$, 'permission denied');
select pg_temp.as_user(:'marc');
select pg_temp.ok((select count(*) from public.unlock_requests where kind = 'apps' and requester_id = :'tom') = 6, 'rls: holder reads app changes');
select public.cancel_app_change();
reset role;

-- =============================================================================
-- Release hardening (0014, 0015) and Keyholder Plus (0018)
-- =============================================================================
\set ann  'a4444444-4444-4444-4444-444444444444'
\set ben  'a5555555-5555-5555-5555-555555555555'
\set cleo 'a6666666-6666-6666-6666-666666666666'
\set demo 'a7777777-7777-7777-7777-777777777777'
insert into auth.users (id, raw_user_meta_data) values
  (:'ann', '{"full_name":"Ann"}'), (:'ben', '{"full_name":"Ben"}'),
  (:'cleo', '{"full_name":"Cleo"}'), (:'demo', '{"full_name":"Keyholder Bear"}');

-- Invites: strong codes, wrong guesses counted, used codes say nothing.
select pg_temp.as_user(:'ann');
select public.create_invite('mutual') as acode \gset
select pg_temp.ok(:'acode' ~ '^[A-HJ-NP-Z2-9]{8}$', 'invite code is 8 characters from the alphabet');
select pg_temp.as_user(:'ben');
select pg_temp.ok(public.get_invite('NOPE2222') is null, 'unknown code previews as nothing');
select pg_temp.ok((select count(*) from public.accept_invite('NOPE2222')) = 0, 'unknown code accepts nothing');
select pg_temp.ok((select count(*) from public.invite_attempts where user_id = :'ben') = 2, 'wrong guesses are counted');
select pg_temp.ok((public.get_invite(:'acode') ->> 'usable')::boolean, 'a good code previews');
select count(*) as n from public.accept_invite(:'acode') \gset
select pg_temp.ok(:n = 2, 'ann and ben hold each other''s keys');
select pg_temp.ok(public.get_invite(:'acode') is null, 'a used code previews as nothing');
insert into public.invite_attempts (user_id) select :'ben' from generate_series(1, 8);
select pg_temp.assert_raises($$select public.get_invite('NOPE3333')$$, 'too many wrong codes');
select pg_temp.assert_raises($$select public.accept_invite('NOPE3333')$$, 'too many wrong codes');
delete from public.invite_attempts;

-- Keyholder Plus gate: off by default, then on.
select pg_temp.as_user(:'ann');
select pg_temp.ok((public.me_snapshot() -> 'access' ->> 'enforced') = 'false', 'billing is not enforced by default');
select pg_temp.ok((public.me_snapshot() -> 'access' ->> 'has_access')::boolean, 'while it is off, everyone may lock');
select id as ann_block from public.start_block(24, 3, 0, 'selected', 0) \gset
select pg_temp.ok((select cooling_off_hours = 30 from public.lengthen_cooling_off(30)), 'and make a lock stricter');
select pg_temp.as_user(:'ben');
select public.holder_unlock(:'ann', 'approved_end', null);
update public.app_settings set value = 'true' where key = 'billing_enforced';
select pg_temp.as_user(:'ann');
select pg_temp.ok((public.me_snapshot() -> 'access' ->> 'has_access') = 'false', 'no access without Keyholder Plus');
select pg_temp.ok((public.me_snapshot() -> 'access' ->> 'source') = 'none', 'nothing to show');
select pg_temp.ok((public.me_snapshot() -> 'access' ->> 'kind') = 'none', 'builds from before 0018 read the same');
select pg_temp.assert_raises($$select public.start_block(24, 3, 0, 'selected', 0)$$, 'subscription required');

-- What the revenuecat-webhook function sends, in RevenueCat's order.
select (now() - interval '1 hour')::text as t0, (now() + interval '7 days')::text as t7d,
       gen_random_uuid()::text as stranger \gset
-- The free week starts.
select pg_temp.ok((public.apply_billing_event('ev-1', 'INITIAL_PURCHASE', :'ann', :'t0'::timestamptz + interval '1 minute',
  'keyholder.plus.monthly.a', :'t7d'::timestamptz, null, 'TRIAL', 'APP_STORE', 'SANDBOX', null, true, null,
  '{"id": "ev-1", "transaction_id": "tx-ann"}') ->> 'applied')::boolean, 'a trial is applied');
select pg_temp.ok((public.me_snapshot() -> 'access') @> '{"has_access": true, "active": true, "source": "subscription", "status": "trial", "will_renew": true, "kind": "trial", "auto_renew": true}',
  'the free week gives access');
select pg_temp.ok((public.me_snapshot() -> 'access' ->> 'product_id') = 'keyholder.plus.monthly.a', 'the app sees the product');
select pg_temp.ok((public.apply_billing_event('ev-1', 'INITIAL_PURCHASE', :'ann', :'t0'::timestamptz + interval '1 minute',
  'keyholder.plus.monthly.a', :'t7d'::timestamptz) ->> 'note') = 'duplicate', 'a retried delivery is ignored');
select pg_temp.ok((select count(*) = 1 from public.billing_events where event_id = 'ev-1'), 'and stored once');
select id as ann_block from public.start_block(24, 3, 0, 'selected', 0) \gset
select pg_temp.ok((select app_count = 4 from public.update_block_apps(4, 0, 0)), 'with access, a lock can get stricter');
-- Renewal turned off: access lasts to the end of the week.
select public.apply_billing_event('ev-2', 'CANCELLATION', :'ann', :'t0'::timestamptz + interval '2 minutes',
  'keyholder.plus.monthly.a', :'t7d'::timestamptz, null, 'TRIAL', 'APP_STORE', 'SANDBOX', 'UNSUBSCRIBE', true);
select pg_temp.ok((public.me_snapshot() -> 'access') @> '{"has_access": true, "will_renew": false, "auto_renew": false}', 'cancelling keeps access to the end');
select pg_temp.ok((public.apply_billing_event('ev-old', 'RENEWAL', :'ann', :'t0'::timestamptz,
  'keyholder.plus.monthly.a', :'t7d'::timestamptz, null, 'NORMAL', 'APP_STORE', 'SANDBOX', null, true) ->> 'note') = 'older than what we have',
  'an event older than the last one applied changes nothing');
select pg_temp.ok((select status = 'trial' and not will_renew from public.entitlements where user_id = :'ann'), 'still the cancelled trial');
-- It expires while locked: the block keeps its rules, and only making it
-- stricter is refused. The next tick starts its end (0023, below).
select public.apply_billing_event('ev-3', 'EXPIRATION', :'ann', :'t0'::timestamptz + interval '3 minutes',
  'keyholder.plus.monthly.a', :'t0'::timestamptz + interval '3 minutes', null, 'TRIAL', 'APP_STORE', 'SANDBOX', 'UNSUBSCRIBE', true);
select pg_temp.ok((select status = 'active' from public.blocks where id = :'ann_block'), 'the block outlives Keyholder Plus');
select pg_temp.ok((public.me_snapshot() -> 'access') @> '{"has_access": false, "active": false, "source": "none", "status": "expired", "kind": "ended"}',
  'the app is told it ended');
select pg_temp.assert_raises('select public.update_block_apps(5, 0, 0)', 'make your lock stricter');
select pg_temp.assert_raises('select public.update_block_apps(3, 0, 0, 2)', 'make your lock stricter');
select pg_temp.assert_raises('select public.lengthen_cooling_off(48)', 'make your lock stricter');
select pg_temp.ok((select allowance_minutes = 30 from public.set_block_allowance(30)), 'more time in the first minutes needs nothing');
select pg_temp.assert_raises('select public.set_block_allowance(10)', 'make your lock stricter');
select pg_temp.assert_raises('select public.set_block_allowance_days(array[30,30,30,30,30,30,0])', 'make your lock stricter');
select pg_temp.ok((select app_count = 3 from public.update_block_apps(3, 0, 0)), 'loosening needs nothing');
-- 0023: with access over, the tick starts the emergency unlock wait she chose.
select pg_temp.ok((select break_glass_ends_at is null from public.blocks where id = :'ann_block'), 'nothing starts before the tick');
select public.cron_tick();
select pg_temp.ok((select plus_ended_wait and break_glass_ends_at between now() + interval '23 hours 59 minutes' and now() + interval '24 hours 1 minute'
  from public.blocks where id = :'ann_block'), 'the tick starts her 24 hour wait');
select pg_temp.ok((select count(*) from public.notifications where user_id = :'ann' and category = 'PLUS_ENDED'
  and title = 'Keyholder Plus has ended' and body = 'Your lock ends in 24 hours. Renew Keyholder Plus to keep it.') = 1, 'she is told');
select pg_temp.ok((select count(*) from public.notifications where user_id = :'ben' and title = 'Ann''s lock is ending'
  and body = 'Their Keyholder Plus ended. Their lock ends in 24 hours unless they renew it.') = 1, 'and so is her keyholder');
select public.cron_tick();
select pg_temp.ok((select count(*) from public.notifications where user_id = :'ann' and category = 'PLUS_ENDED') = 1, 'once');
select pg_temp.ok((public.me_snapshot() -> 'block' ->> 'plus_ended_wait')::boolean, 'the app sees why the wait runs');
select pg_temp.assert_raises('select public.cancel_break_glass()', 'keep your lock');
select pg_temp.ok((select plus_ended_wait from public.start_break_glass()), 'an emergency unlock now is the same wait');
-- A lifetime purchase.
select public.apply_billing_event('ev-4', 'NON_RENEWING_PURCHASE', :'ann', :'t0'::timestamptz + interval '4 minutes',
  'keyholder.lifetime.a', null, null, 'NORMAL', 'APP_STORE', 'SANDBOX', null, true);
select pg_temp.ok((public.me_snapshot() -> 'access') @> '{"has_access": true, "source": "lifetime", "expires_at": null, "kind": "active"}', 'lifetime gives access for good');
select pg_temp.ok((select not plus_ended_wait and break_glass_ends_at is null from public.blocks where id = :'ann_block'), 'buying stops the wait at once');
select pg_temp.ok((select count(*) from public.notifications where user_id = :'ann' and category = 'PLUS_RENEWED' and title = 'Your lock continues') = 1, 'her phone is told');
select pg_temp.ok((select count(*) from public.notifications where user_id = :'ben' and title = 'Ann renewed Keyholder Plus'
  and body = 'Their lock continues, and so does their streak.') = 1, 'and so is her keyholder');
select pg_temp.ok((public.apply_billing_event('ev-5', 'EXPIRATION', :'ann', :'t0'::timestamptz + interval '5 minutes',
  'keyholder.plus.monthly.a', :'t0'::timestamptz + interval '5 minutes', null, 'NORMAL', 'APP_STORE', 'SANDBOX', 'UNSUBSCRIBE', true) ->> 'note') = 'about another product',
  'an old plan expiring leaves lifetime alone');
select pg_temp.ok((public.apply_billing_event('ev-6', 'RENEWAL', :'ann', :'t0'::timestamptz + interval '6 minutes',
  'keyholder.plus.monthly.a', :'t7d'::timestamptz, null, 'NORMAL', 'APP_STORE', 'SANDBOX', null, true) ->> 'note') = 'lifetime kept',
  'and a subscription next to it does not replace it');
select pg_temp.ok((select source = 'lifetime' from public.entitlements where user_id = :'ann'), 'still lifetime');
-- Refunded.
select public.apply_billing_event('ev-7', 'CANCELLATION', :'ann', :'t0'::timestamptz + interval '7 minutes',
  'keyholder.lifetime.a', null, null, 'NORMAL', 'APP_STORE', 'SANDBOX', 'CUSTOMER_SUPPORT', true);
select pg_temp.ok((public.me_snapshot() -> 'access') @> '{"has_access": false, "status": "refunded"}', 'a refund ends access at once');
select public.cron_tick();
select pg_temp.ok((select plus_ended_wait from public.blocks where id = :'ann_block'), 'and the wait starts at the next tick');
-- Yearly, then a failed payment inside the grace period.
select public.apply_billing_event('ev-8', 'RENEWAL', :'ann', :'t0'::timestamptz + interval '8 minutes',
  'keyholder.plus.annual.a', now() + interval '1 year', null, 'NORMAL', 'APP_STORE', 'PRODUCTION', null, true);
select pg_temp.ok((public.me_snapshot() -> 'access') @> '{"has_access": true, "source": "subscription", "status": "active", "will_renew": true, "product_id": "keyholder.plus.annual.a"}',
  'a resubscription gives access again');
select pg_temp.ok((select not plus_ended_wait and break_glass_ends_at is null from public.blocks where id = :'ann_block'), 'and stops the wait');
select public.apply_billing_event('ev-9', 'BILLING_ISSUE', :'ann', :'t0'::timestamptz + interval '9 minutes',
  'keyholder.plus.annual.a', :'t0'::timestamptz + interval '9 minutes', now() + interval '16 days', 'NORMAL', 'APP_STORE', 'PRODUCTION', null, true);
select pg_temp.ok((public.me_snapshot() -> 'access') @> '{"has_access": true, "status": "billing_issue", "kind": "grace"}', 'a payment problem keeps access through the grace period');
-- billing-sync: RevenueCat's REST view, newer than any event.
select pg_temp.ok((public.apply_billing_snapshot(:'ann', :'t0'::timestamptz + interval '5 minutes', 'none') ->> 'note') = 'older than what we have',
  'a read older than the last event changes nothing');
select pg_temp.ok((public.apply_billing_snapshot(:'ann', clock_timestamp(), 'active', 'subscription', 'keyholder.plus.annual.a',
  now() + interval '1 year', true, 'APP_STORE', 'production', 'NORMAL', 'https://apps.apple.com/account/subscriptions') ->> 'applied')::boolean,
  'a newer read is applied');
select pg_temp.ok((public.me_snapshot() -> 'access') @> '{"has_access": true, "status": "active", "management_url": "https://apps.apple.com/account/subscriptions"}',
  'the app gets where to manage it');
-- Events that change nothing.
select pg_temp.ok((public.apply_billing_event('ev-10', 'CANCELLATION', :'ann', clock_timestamp(),
  'keyholder.plus.annual.a', null, null, null, 'APP_STORE', 'PRODUCTION', 'UNSUBSCRIBE', false) ->> 'note') = 'not the plus entitlement',
  'another entitlement is not ours');
select pg_temp.ok((public.apply_billing_event('ev-11', 'INITIAL_PURCHASE', :'stranger', clock_timestamp(),
  'keyholder.plus.monthly.a', :'t7d'::timestamptz, null, 'NORMAL', 'APP_STORE', 'PRODUCTION', null, true, null, '{"id": "ev-11"}') ->> 'note') = 'unknown account',
  'an unknown account is recorded, not applied');
select pg_temp.ok((select payload is null from public.billing_events where event_id = 'ev-11'), 'without its payload');
select pg_temp.ok((public.apply_billing_event('ev-12', 'TEST', null, clock_timestamp()) ->> 'note') = 'test event', 'a dashboard test changes nothing');
select pg_temp.ok((public.apply_billing_event('ev-13', 'PRODUCT_CHANGE', :'ann', clock_timestamp(),
  'keyholder.plus.annual.a', null, null, 'NORMAL', 'APP_STORE', 'PRODUCTION', null, true) ->> 'note') = 'no change', 'a plan change waits for its renewal');
select pg_temp.ok((select status = 'active' and will_renew from public.entitlements where user_id = :'ann'), 'still active and renewing');
-- Restoring on another account moves the purchases there.
select pg_temp.ok((public.apply_billing_event('ev-14', 'TRANSFER', :'cleo', clock_timestamp(), null, null, null, null, 'APP_STORE', null, null, null,
  array[:'ann'::uuid, :'stranger'::uuid]) ->> 'applied')::boolean, 'a transfer is applied');
select pg_temp.ok((public.me_snapshot() -> 'access') @> '{"has_access": false, "status": "expired"}', 'the old account lost it');
select pg_temp.ok((select status = 'active' and product_id = 'keyholder.plus.annual.a' from public.entitlements where user_id = :'cleo'), 'the new one has it');
select pg_temp.ok((select status = 'active' from public.blocks where id = :'ann_block'), 'ann''s block still runs');

-- The phone's own channel: status, and break glass that the tick already finished.
select device_secret as ann_secret from public.register_device(null, null) \gset
select pg_temp.ok((public.device_event(:'ann_secret', 'status') ->> 'active')::boolean, 'status: ann has a block on');
select pg_temp.assert_raises($$select public.device_event('$$ || :'ann_secret' || $$', 'break_glass_done')$$, 'not due');
select pg_temp.ok((public.device_event((select device_secret from public.devices where user_id = :'marc' limit 1), 'status') ->> 'ok')::boolean, 'status answers for any known device');

-- A grant works like Keyholder Plus.
insert into public.access_grants (user_id, note) values (:'ben', 'tester');
select pg_temp.as_user(:'ben');
select pg_temp.ok((public.me_snapshot() -> 'access') @> '{"has_access": true, "active": true, "source": "grant", "kind": "grant"}', 'a grant gives access');
select id as ben_block from public.start_block(24, 1, 0, 'selected', 0) \gset

-- A request left for an hour gets one nudge.
select pg_temp.as_user(:'ann');
select id as ann_req from public.request_unlock(30) \gset
update public.unlock_requests set created_at = now() - interval '2 hours' where id = :'ann_req';
select public.cron_tick();
select public.cron_tick();
select pg_temp.ok((select count(*) from public.notifications where user_id = :'ben' and title like '%still waiting%') = 1, 'one nudge, not two');

-- Download my data.
select pg_temp.ok(jsonb_array_length(public.export_my_data() -> 'blocks') = 2, 'export has my blocks');
select pg_temp.ok(public.export_my_data() -> 'keyholder_plus' ->> 'status' = 'expired', 'export has my Keyholder Plus');
select pg_temp.ok(jsonb_array_length(public.export_my_data() -> 'billing_events') >= 10, 'and the billing events about me');
select pg_temp.ok(public.export_my_data()::text not like '%tx-ann%', 'but not the store transaction id');

-- Deleting an account: refused while locked; otherwise the people tied to you are released and told.
select pg_temp.assert_raises($$select public.prepare_account_deletion('$$ || :'ann' || $$')$$, 'while locked');
select pg_temp.ok((public.prepare_account_deletion(:'cleo') ->> 'ok')::boolean, 'someone with no ties can go');
delete from auth.users where id = :'cleo';
select pg_temp.ok((select count(*) from public.entitlements where user_id = :'cleo') = 0, 'her Keyholder Plus went with her');
select pg_temp.as_user(:'ben');
select public.holder_unlock(:'ann', 'approved_end', null);
select pg_temp.ok((public.prepare_account_deletion(:'ann') ->> 'released')::int = 1, 'ben, whose key ann holds, is released');
select pg_temp.ok((select status = 'ended' and ended_reason = 'orphaned' from public.blocks where id = :'ben_block'), 'his block was lifted');
select pg_temp.ok((select count(*) from public.notifications where user_id = :'ben' and body like '%deleted their account%') = 1, 'and he was told');
delete from auth.users where id = :'ann';
select pg_temp.ok((select count(*) from public.profiles where id = :'ann') = 0, 'the account is gone');
select pg_temp.ok((select key_id is null from public.blocks where id = :'ben_block'), 'his history stays, without the key');
select pg_temp.ok((select count(*) from public.entitlements where user_id = :'ann') = 0, 'her Keyholder Plus row went with her');
select pg_temp.ok((select count(*) from public.billing_events where user_id = :'ann') = 0, 'and so did her billing events');

-- Demo keyholder: a code pairs you with it, and it answers by itself.
insert into public.app_settings (key, value) values ('demo_holder_id', to_jsonb(:'demo'::text)), ('demo_code', '"REVIEW22"');
delete from public.access_grants where user_id = :'ben';
select pg_temp.as_user(:'ben');
select pg_temp.ok((public.get_invite('review22') ->> 'inviter_name') = 'Keyholder Bear', 'the demo code previews the demo keyholder');
select pg_temp.ok((select count(*) from public.accept_invite('REVIEW22')) = 1, 'the demo keyholder takes the key');
select pg_temp.ok((select count(*) from public.access_grants where user_id = :'ben') = 0, 'the demo code gives no Keyholder Plus (0022)');
select pg_temp.assert_raises($$select public.start_block(24, 1, 0, 'selected', 0)$$, 'subscription required');
-- App Review buys it in the sandbox.
insert into public.access_grants (user_id, note) values (:'ben', 'sandbox purchase');
select id as ben_block2 from public.start_block(24, 1, 0, 'selected', 0) \gset
select public.request_unlock(15);
select public.request_allowance(30);
select public.cron_tick();
select pg_temp.as_user(:'ben');
select pg_temp.ok((select unlock_until > now() from public.blocks where id = :'ben_block2'), 'the demo keyholder gave the time');
select pg_temp.ok((select allowance_minutes = 30 from public.blocks where id = :'ben_block2'), 'and approved the allowance');
-- demo_gives_plus brings back the 30 free days.
\set gil 'a8888888-8888-8888-8888-888888888888'
insert into auth.users (id, raw_user_meta_data) values (:'gil', '{"full_name":"Gil"}');
insert into public.app_settings (key, value) values ('demo_gives_plus', 'true');
select pg_temp.as_user(:'gil');
select pg_temp.ok((select count(*) from public.accept_invite('REVIEW22')) = 1, 'the demo keyholder takes another key');
select pg_temp.ok((select until > now() + interval '29 days' from public.access_grants where user_id = :'gil' and note = 'demo'), 'with demo_gives_plus, 30 days of Keyholder Plus');
delete from public.app_settings where key = 'demo_gives_plus';
update public.app_settings set value = 'false' where key = 'billing_enforced';

-- Keyholder deleted from a locked phone: Apple reports its token gone.
select pg_temp.as_user(:'ben');
select id as ben_old_device from public.register_device('tok-old', null) \gset
update public.devices set updated_at = now() - interval '30 days' where id = :'ben_old_device';
select id as ben_device from public.register_device('tok-new', null) \gset
select pg_temp.as_nobody();
select pg_temp.ok(not (public.device_gone(:'ben_old_device') ->> 'ended')::boolean, 'an old install going away leaves the lock alone');
select pg_temp.ok((select status = 'active' from public.blocks where id = :'ben_block2'), 'still locked');
select pg_temp.ok((public.device_gone(:'ben_device') ->> 'ended')::boolean, 'the locked phone going away ends the lock');
select pg_temp.ok((select status = 'ended' and ended_reason = 'revoked' from public.blocks where id = :'ben_block2'), 'as revoked');
select pg_temp.ok((select apns_token is null from public.devices where id = :'ben_device'), 'and its token is forgotten');
select pg_temp.ok((select count(*) from public.notifications where user_id = :'demo' and title like 'Keyholder was removed from%') = 1, 'the keyholder is told');
set role authenticated;
select pg_temp.assert_raises($$select public.device_gone('$$ || :'ben_device' || $$')$$, 'permission denied');
reset role;

-- Deleting your account while locked waits for the emergency unlock -------------
\set dan '6d000000-0000-0000-0000-000000000001'
\set eve '6d000000-0000-0000-0000-000000000002'
insert into auth.users (id, raw_user_meta_data) values (:'dan', '{"full_name":"Dan"}'), (:'eve', '{"full_name":"Eve"}');
select pg_temp.as_user(:'dan');
select public.create_invite('hold_mine') as dan_code \gset
select pg_temp.as_user(:'eve');
select public.accept_invite(:'dan_code');
select pg_temp.as_user(:'dan');
select id as dan_block from public.start_block(12, 2, 0, 'selected', 0) \gset
select public.request_account_deletion();
select pg_temp.ok((select break_glass_ends_at is not null from public.blocks where id = :'dan_block'), 'deleting while locked starts the wait');
select pg_temp.ok((select deletion_requested_at is not null and deletion_started_wait from public.profiles where id = :'dan'), 'and marks the account');
select pg_temp.ok((select count(*) from public.notifications where user_id = :'eve' and title = 'Dan is deleting their account') = 1, 'the keyholder is told');
select pg_temp.ok((public.me_snapshot() -> 'me' ->> 'deletion_requested_at') is not null, 'the app sees it in the snapshot');
select public.cancel_account_deletion();
select pg_temp.ok((select break_glass_ends_at is null from public.blocks where id = :'dan_block'), 'keeping the account stops the wait it started');
select pg_temp.ok((select deletion_requested_at is null from public.profiles where id = :'dan'), 'and unmarks it');
select pg_temp.ok((select count(*) from public.notifications where user_id = :'eve' and title = 'Dan is keeping their account') = 1, 'the keyholder hears that too');
-- With an emergency unlock already running, deleting waits for it; cancelling it keeps the account.
select public.start_break_glass();
select pg_temp.ok((select count(*) from public.notifications where user_id = :'eve' and title = 'Dan started an emergency unlock') = 1, 'pushes say emergency unlock');
select public.request_account_deletion();
select pg_temp.ok((select not deletion_started_wait from public.profiles where id = :'dan'), 'the running wait is reused');
select public.cancel_break_glass();
select pg_temp.ok((select deletion_requested_at is null from public.profiles where id = :'dan'), 'cancelling the wait keeps the account');
-- The wait runs out: the lock ends and the deletion is due.
select public.request_account_deletion();
update public.blocks set break_glass_ends_at = now() - interval '1 minute' where id = :'dan_block';
select pg_temp.as_nobody();
select public.cron_tick();
select pg_temp.ok((select status = 'ended' and ended_reason = 'break_glass' from public.blocks where id = :'dan_block'), 'the lock ends when the wait is over');
select pg_temp.ok((select deletion_attempted_at is not null from public.profiles where id = :'dan'), 'then the deletion is asked for');
select pg_temp.ok((select count(*) from public.notifications where user_id = :'dan' and title = 'Your lock has ended') = 0, 'no push to an account being deleted');
select pg_temp.ok((select count(*) from public.notifications where user_id = :'eve' and body like '%account is being deleted%') = 1, 'the keyholder is told it is going');
select pg_temp.ok((public.prepare_account_deletion(:'dan') ->> 'ok')::boolean, 'and nothing stops it');
delete from auth.users where id = :'dan';
select pg_temp.as_user(:'dan');
select pg_temp.assert_raises('select public.me_snapshot()', 'account deleted');
select pg_temp.as_user(:'eve');
select pg_temp.assert_raises('select public.request_account_deletion()', 'not locked');
select pg_temp.as_nobody();

-- Focus times -------------------------------------------------------------------
\set fay 'f0000000-0000-0000-0000-000000000001'
\set gus 'f0000000-0000-0000-0000-000000000002'
insert into auth.users (id, raw_user_meta_data) values (:'fay', '{"full_name":"Fay"}'), (:'gus', '{"full_name":"Gus"}');
select pg_temp.as_user(:'fay');
select public.create_invite('hold_mine') as fay_code \gset
select pg_temp.as_user(:'gus');
select public.accept_invite(:'fay_code');
select pg_temp.as_user(:'fay');

-- Settings are checked.
select pg_temp.assert_raises($$select public.set_focus_times(true, '[]', 'UTC')$$, 'add a focus time first');
select pg_temp.assert_raises($$select public.set_focus_times(true, '[{"days":[0],"start":600,"end":610}]', 'UTC')$$, 'at least 15 minutes');
select pg_temp.assert_raises($$select public.set_focus_times(true, '[{"days":[],"start":600,"end":700}]', 'UTC')$$, 'at least one day');
select pg_temp.assert_raises($$select public.set_focus_times(true, '[{"days":[7],"start":600,"end":700}]', 'UTC')$$, 'at least one day');
select pg_temp.assert_raises($$select public.set_focus_times(true, '[{"days":["x"],"start":600,"end":700}]', 'UTC')$$, 'not valid');
select pg_temp.assert_raises($$select public.set_focus_times(true, '[{"days":[0],"start":600,"end":1440}]', 'UTC')$$, 'not valid');
select pg_temp.assert_raises($$select public.set_focus_times(true, '[{"days":[0],"start":0,"end":60},{"days":[0],"start":0,"end":60},{"days":[0],"start":0,"end":60},{"days":[0],"start":0,"end":60},{"days":[0],"start":0,"end":60},{"days":[0],"start":0,"end":60},{"days":[0],"start":0,"end":60}]', 'UTC')$$, 'at most 6');
select pg_temp.assert_raises($$select public.set_focus_times(true, '[{"days":[0],"start":600,"end":700}]', 'Mars/Olympus')$$, 'unknown time zone');
select pg_temp.ok((public.set_focus_times(false, '[{"days":[4,0,0],"start":540,"end":720}]', 'Europe/Paris') -> 'focus_windows') = '[{"days":[0,4],"start":540,"end":720}]'::jsonb, 'focus days are tidied');
select pg_temp.ok((public.me_snapshot() -> 'me' ->> 'focus_tz') = 'Europe/Paris', 'the app reads its focus times back');
select pg_temp.ok(public._focus_end_at(:'fay', now()) is null, 'off: never in focus');

-- An overnight window on Mondays, 22:00 to 07:00 in Paris (UTC+1 in December).
select public.set_focus_times(true, '[{"days":[0],"start":1320,"end":420}]', 'Europe/Paris');
select pg_temp.ok(public._focus_ranges(:'fay', '2026-12-14 12:00+00', '2026-12-15 12:00+00')
  = '{["2026-12-14 21:00:00+00","2026-12-15 06:00:00+00")}'::tstzmultirange, 'an overnight window runs into Tuesday');
select pg_temp.ok(public._focus_ranges(:'fay', '2026-12-15 12:00+00', '2026-12-16 12:00+00') = '{}'::tstzmultirange, 'and not on Tuesday night');
select pg_temp.ok(public._focus_end_at(:'fay', '2026-12-15 02:00+00') = '2026-12-15 06:00+00', 'in focus after midnight');
select pg_temp.ok(public._focus_end_at(:'fay', '2026-12-15 06:00+00') is null, 'out of focus at the end');
select pg_temp.ok(public._focus_shift(:'fay', '2026-12-14 20:30+00', 3600) = '2026-12-15 06:30+00', 'a clock pauses through focus');
select pg_temp.ok(public._focus_shift(:'fay', '2026-12-14 19:00+00', 3600) = '2026-12-14 20:00+00', 'and runs as usual before it');
select pg_temp.ok(public._focus_shift(:'fay', '2026-12-15 02:00+00', 600) = '2026-12-15 06:10+00', 'from inside focus it starts at the end');
select pg_temp.ok(public._focus_overlap(:'fay', '2026-12-14 20:00+00', '2026-12-15 08:00+00') = 32400, 'nine hours of focus overlap');
-- Summer time: 22:00 to 07:00 on a Monday in July is 20:00 to 05:00 UTC.
select pg_temp.ok(public._focus_end_at(:'fay', '2027-07-12 21:00+00') = '2027-07-13 05:00+00', 'windows follow the time zone through summer time');
-- Windows that touch join up.
select public.set_focus_times(true, '[{"days":[0],"start":540,"end":720},{"days":[0],"start":720,"end":780}]', 'UTC');
select pg_temp.ok(public._focus_end_at(:'fay', '2026-12-14 10:00+00') = '2026-12-14 13:00+00', 'touching windows make one focus time');

-- Focus now, for the next hour: a window around the current minute, every day.
select ((extract(hour from now() at time zone 'UTC') * 60 + extract(minute from now() at time zone 'UTC'))::int) as now_min \gset
select (date_trunc('minute', now() at time zone 'UTC') + interval '60 minutes') at time zone 'UTC' as focus_end \gset
select public.set_focus_times(true, jsonb_build_array(jsonb_build_object('days', '[0,1,2,3,4,5,6]'::jsonb,
  'start', (:now_min - 30 + 1440) % 1440, 'end', (:now_min + 60) % 1440)), 'UTC');
select pg_temp.ok(public._focus_end_at(:'fay', now()) = :'focus_end'::timestamptz, 'in focus now');
select pg_temp.ok((public.me_snapshot() ->> 'focus_until')::timestamptz = :'focus_end'::timestamptz, 'the snapshot says until when');
select id as fay_block from public.start_block(24, 0, 0, 'all_except', 3) \gset
select pg_temp.as_user(:'gus');
select pg_temp.ok((select (h ->> 'focus_until')::timestamptz = :'focus_end'::timestamptz
                     from jsonb_array_elements(public.me_snapshot() -> 'held') h
                    where h -> 'key' ->> 'locked_id' = :'fay'), 'the keyholder sees the focus time');
select pg_temp.ok((select not (h -> 'profile' ? 'focus_windows') and not (h -> 'profile' ? 'focus_on')
                            and not (h -> 'profile' ? 'focus_tz')
                     from jsonb_array_elements(public.me_snapshot() -> 'held') h
                    where h -> 'key' ->> 'locked_id' = :'fay'), 'but not their focus times');
set role authenticated;
select pg_temp.assert_raises('select focus_windows from public.profiles', 'permission denied');
select pg_temp.ok((select display_name from public.profiles where id = :'fay') is not null, 'their name stays readable');
reset role;

-- Time given during focus starts when it ends.
insert into public.devices (user_id, tz) values (:'fay', :'noon_tz');
select unlock_until as fay_until from public.give_credit(:'fay', 30) \gset
select pg_temp.ok(:'fay_until'::timestamptz = :'focus_end'::timestamptz + interval '30 minutes', 'given time starts after focus');
select pg_temp.ok((select body from public.notifications where user_id = :'fay' order by id desc limit 1)
  = 'Your apps open at ' || to_char(:'focus_end'::timestamptz at time zone 'UTC', 'HH24:MI') || ', after your focus time.', 'and the push says when');
select pg_temp.as_user(:'fay');
select credit_seconds as fay_saved from public.stop_credit() \gset
select pg_temp.ok(:fay_saved between 1795 and 1800, 'stopping keeps the time not yet open, not the focus time');
select pg_temp.assert_raises('select public.use_credit()', 'focus time');
select pg_temp.as_user(:'gus');
select unlock_until as fay_until2 from public.holder_unlock(:'fay', 'approved_timed', 15) \gset
select pg_temp.ok(:'fay_until2'::timestamptz = :'focus_end'::timestamptz + interval '15 minutes', 'an approved unlock starts after focus too');
select pg_temp.ok((select body from public.notifications where user_id = :'fay' order by id desc limit 1)
  like 'You have 15 min from %, after your focus time.', 'and says so');

-- A focus time ahead pauses a clock that runs into it.
select pg_temp.as_user(:'fay');
select public.stop_credit();
select public.set_focus_times(true, jsonb_build_array(jsonb_build_object('days', '[0,1,2,3,4,5,6]'::jsonb,
  'start', (:now_min + 10) % 1440, 'end', (:now_min + 40) % 1440)), 'UTC');
select pg_temp.ok(public._focus_end_at(:'fay', now()) is null, 'out of focus now');
-- 30 min given during focus + 15 min approved = 45 min saved, plus 30 min of focus ahead.
select extract(epoch from (unlock_until - now()))::int as fay_span from public.use_credit() \gset
select pg_temp.ok(:fay_span between 4500 - 120 and 4500 + 120, 'saved time pauses through the focus time ahead');
-- Turning focus off doesn't turn the paused part into open time.
select public.set_focus_times(false, '[]');
select pg_temp.ok((select extract(epoch from (unlock_until - now()))::int from public.blocks where id = :'fay_block')
  between 2700 - 120 and 2700 + 120, 'with focus off the clock is the time given, no more');
-- And turning it on again pauses the clock again.
select public.set_focus_times(true, jsonb_build_array(jsonb_build_object('days', '[0,1,2,3,4,5,6]'::jsonb,
  'start', (:now_min + 10) % 1440, 'end', (:now_min + 40) % 1440)), 'UTC');
select pg_temp.ok((select extract(epoch from (unlock_until - now()))::int from public.blocks where id = :'fay_block')
  between 4500 - 120 and 4500 + 120, 'focus on again pauses it again');
select pg_temp.ok((select (payload ->> 'on')::boolean from public.events where block_id = :'fay_block' and type = 'focus_changed' order by id desc limit 1), 'focus changes are logged');
select pg_temp.as_nobody();
set role anon;
select pg_temp.assert_raises($$select public.set_focus_times(false, '[]')$$, 'permission denied');
reset role;

-- =============================================================================
-- Keyholder Plus ends during a lock (0023)
-- =============================================================================
\set ida 'c0000000-0000-0000-0000-000000000001'
\set jon 'c0000000-0000-0000-0000-000000000002'
insert into auth.users (id, raw_user_meta_data) values (:'ida', '{"full_name":"Ida"}'), (:'jon', '{"full_name":"Jon"}');
select pg_temp.as_user(:'ida');
select public.create_invite('mutual') as icode \gset
select pg_temp.as_user(:'jon');
select count(*) from public.accept_invite(:'icode');
-- Both lock while it's free, then billing is switched on; Jon has a grant.
select id as jon_block from public.start_block(24, 2, 0, 'selected', 0) \gset
select pg_temp.as_user(:'ida');
select id as ida_block from public.start_block(12, 2, 0, 'selected', 0) \gset
insert into public.access_grants (user_id, note) values (:'jon', 'tester');
update public.app_settings set value = 'true' where key = 'billing_enforced';
select public.cron_tick();
select pg_temp.ok((select plus_ended_wait from public.blocks where id = :'ida_block'), 'ida has no access: her wait starts');
select pg_temp.ok((select break_glass_ends_at is null from public.blocks where id = :'jon_block'), 'jon has a grant: his lock is left alone');
-- Switching billing off stops the waits.
update public.app_settings set value = 'false' where key = 'billing_enforced';
select public.cron_tick();
select pg_temp.ok((select not plus_ended_wait and break_glass_ends_at is null from public.blocks where id = :'ida_block'), 'with billing off, the wait stops');
update public.app_settings set value = 'true' where key = 'billing_enforced';
-- An emergency unlock she started stays one; cancelling it while access is
-- over brings this wait back at the next tick.
select public.start_break_glass();
select public.cron_tick();
select pg_temp.ok((select not plus_ended_wait and break_glass_ends_at is not null from public.blocks where id = :'ida_block'), 'her own emergency unlock is left as it is');
select public.cancel_break_glass();
select public.cron_tick();
select pg_temp.ok((select plus_ended_wait from public.blocks where id = :'ida_block'), 'cancelled without access: the wait starts again');
-- A grant arriving stops it at once (trigger), without waiting for the tick.
insert into public.access_grants (user_id, note) values (:'ida', 'tester');
select pg_temp.ok((select not plus_ended_wait and break_glass_ends_at is null from public.blocks where id = :'ida_block'), 'a grant stops it at once');
delete from public.access_grants where user_id = :'ida';
select public.cron_tick();
-- The phone's timer can't end it early.
select device_secret as ida_secret from public.register_device(null, null) \gset
select pg_temp.assert_raises($$select public.device_event('$$ || :'ida_secret' || $$', 'break_glass_done')$$, 'not due');
-- The wait is over: only her lock ends. Jon stays locked, the keys stay.
update public.blocks set break_glass_ends_at = now() - interval '1 second' where id = :'ida_block';
select pg_temp.ok((public.device_event(:'ida_secret', 'break_glass_done') ->> 'ok')::boolean, 'her phone reports the end');
select pg_temp.ok((select status = 'ended' and ended_reason = 'plus_ended' from public.blocks where id = :'ida_block'), 'her lock ended: Keyholder Plus');
select pg_temp.ok((select status = 'active' from public.blocks where id = :'jon_block'), 'jon, in a pact with her, stays locked');
select pg_temp.ok((select count(*) = 2 from public.keys where status = 'active'
  and holder_id in (:'ida', :'jon') and locked_id in (:'ida', :'jon')), 'both keys stay');
select pg_temp.ok((select started_at is null from public.streaks where user_id = :'ida'), 'her streak resets');
select pg_temp.ok((select count(*) from public.notifications where user_id = :'ida' and title = 'Your lock has ended'
  and body = 'Your Keyholder Plus ended, so your lock did too. Renew it to lock again.') = 1, 'she is told');
select pg_temp.ok((select count(*) from public.notifications where user_id = :'jon' and title = 'Ida''s lock has ended'
  and body = 'Their Keyholder Plus ended. You still hold their key.') = 1, 'and so is jon');
select pg_temp.assert_raises($$select public.start_block(12, 2, 0, 'selected', 0)$$, 'subscription required');
-- Deleting the account while this wait runs ends like an emergency unlock (0019).
select pg_temp.as_user(:'jon');
delete from public.access_grants where user_id = :'jon';
select public.cron_tick();
select pg_temp.ok((select plus_ended_wait from public.blocks where id = :'jon_block'), 'jon''s grant is gone: his wait starts');
select public.request_account_deletion();
select pg_temp.ok((select deletion_requested_at is not null and not deletion_started_wait from public.profiles where id = :'jon'), 'deleting uses the wait already running');
update public.blocks set break_glass_ends_at = now() - interval '1 second' where id = :'jon_block';
select public.cron_tick();
select pg_temp.ok((select status = 'ended' and ended_reason = 'break_glass' from public.blocks where id = :'jon_block'), 'and ends as an emergency unlock');
select pg_temp.ok((select count(*) = 0 from public.keys where status = 'active' and :'jon' in (holder_id, locked_id)), 'his keys are released');
update public.app_settings set value = 'false' where key = 'billing_enforced';
select pg_temp.as_nobody();

-- =============================================================================
-- Late renewals and free test purchases (0027)
-- =============================================================================
\set kim 'd0000000-0000-0000-0000-000000000001'
\set lou 'd0000000-0000-0000-0000-000000000002'
insert into auth.users (id, raw_user_meta_data) values (:'kim', '{"full_name":"Kim"}'), (:'lou', '{"full_name":"Lou"}');
insert into public.keys (holder_id, locked_id) values (:'lou', :'kim');
update public.app_settings set value = 'true' where key = 'billing_enforced';
select pg_temp.as_user(:'kim');

-- A paying person whose renewal is a little late is not told anything ended.
select public.apply_billing_event('kim-1', 'INITIAL_PURCHASE', :'kim', now() - interval '30 days',
  'keyholder.plus.monthly.a', now() + interval '1 hour', null, 'NORMAL', 'APP_STORE', 'PRODUCTION', null, true);
select id as kim_block from public.start_block(24, 2, 0, 'selected', 0) \gset
update public.entitlements set expires_at = now() - interval '2 minutes' where user_id = :'kim';
select public.cron_tick();
select pg_temp.ok((select break_glass_ends_at is null from public.blocks where id = :'kim_block'), 'a renewal two minutes late starts no wait');
select pg_temp.ok((select count(*) = 0 from public.notifications where user_id in (:'kim', :'lou') and category in ('PLUS_ENDED', 'BREAK_GLASS_STARTED')), 'and nobody is told it ended');
select pg_temp.ok((public.me_snapshot() -> 'access') @> '{"has_access": true, "active": true, "status": "active"}', 'the app sees Keyholder Plus');
-- Nothing after 3 hours: it is over.
update public.entitlements set expires_at = now() - interval '181 minutes' where user_id = :'kim';
select public.cron_tick();
select pg_temp.ok((select plus_ended_wait from public.blocks where id = :'kim_block'), 'after 3 hours without news the wait starts');
select public.apply_billing_event('kim-2', 'RENEWAL', :'kim', now() - interval '1 minute',
  'keyholder.plus.monthly.a', now() + interval '30 days', null, 'NORMAL', 'APP_STORE', 'PRODUCTION', null, true);
select pg_temp.ok((select break_glass_ends_at is null from public.blocks where id = :'kim_block'), 'the renewal stops it');
-- Real news counts at once: renewal turned off, a payment problem, an expiry.
update public.entitlements set expires_at = now() - interval '1 minute', will_renew = false where user_id = :'kim';
select pg_temp.ok((public.me_snapshot() -> 'access' ->> 'has_access') = 'false', 'cancelled: no extra time');
update public.entitlements set status = 'billing_issue', will_renew = true where user_id = :'kim';
select pg_temp.ok((public.me_snapshot() -> 'access' ->> 'has_access') = 'false', 'a payment problem past its grace: no extra time');
update public.entitlements set status = 'expired' where user_id = :'kim';
select pg_temp.ok((public.me_snapshot() -> 'access' ->> 'has_access') = 'false', 'expired: no extra time');

-- A free test purchase (TestFlight) counts for 14 days, not for good.
select public.apply_billing_snapshot(:'kim', clock_timestamp(), 'active', 'lifetime', 'keyholder.lifetime.a', null, false, 'app_store', 'sandbox');
select pg_temp.ok((public.me_snapshot() -> 'access') @> '{"has_access": true, "source": "lifetime"}', 'a test purchase can be tested');
update public.entitlements set sandbox_since = now() - interval '15 days' where user_id = :'kim';
select public.cron_tick();
select pg_temp.ok((select plus_ended_wait from public.blocks where id = :'kim_block'), 'after 14 days it no longer keeps a lock');
select public.apply_billing_snapshot(:'kim', clock_timestamp(), 'active', 'subscription', 'keyholder.plus.monthly.a', now() + interval '1 day', true, 'app_store', 'sandbox');
select pg_temp.ok((public.me_snapshot() -> 'access' ->> 'has_access') = 'false', 'buying another test one starts no new 14 days');
select pg_temp.assert_raises($$select public.cancel_break_glass()$$, 'subscription required');
-- Real money does.
select public.apply_billing_snapshot(:'kim', clock_timestamp(), 'active', 'subscription', 'keyholder.plus.monthly.a', now() + interval '30 days', true, 'app_store', 'production');
select pg_temp.ok((select break_glass_ends_at is null from public.blocks where id = :'kim_block'), 'a real purchase keeps the lock');
-- App Review, months after its first test purchase: the demo keyholder's code is enough.
select public.apply_billing_snapshot(:'kim', clock_timestamp(), 'active', 'subscription', 'keyholder.plus.monthly.a', now() + interval '1 day', true, 'app_store', 'sandbox');
select pg_temp.ok(not public._has_access(:'kim'), 'back on an old test purchase: no');
insert into public.app_settings (key, value) values ('demo_holder_id', to_jsonb(:'lou'::text))
  on conflict (key) do update set value = excluded.value;
select pg_temp.ok(public._has_access(:'kim'), 'held by the demo keyholder: yes');

-- Nobody signed in can write these tables, whatever the policies say.
set role authenticated;
select pg_temp.assert_raises($$insert into public.access_grants (user_id) values ('d0000000-0000-0000-0000-000000000001')$$, 'permission denied');
select pg_temp.assert_raises($$update public.app_settings set value = 'false'$$, 'permission denied');
select pg_temp.assert_raises($$update public.blocks set status = 'ended'$$, 'permission denied');
select pg_temp.assert_raises($$delete from public.keys$$, 'permission denied');
reset role;
delete from public.app_settings where key = 'demo_holder_id';
update public.app_settings set value = 'false' where key = 'billing_enforced';
select pg_temp.as_nobody();

-- Feedback (0025): saved trimmed, checked, in the person's data, and not
-- readable through the API.
select pg_temp.as_user(:'ida');
select public.send_feedback('bug', '  The shield stayed on.  ', '1.0 (22)', '26.2', 'iPhone17,2', 'en');
select pg_temp.ok((select count(*) = 1 and min(message) = 'The shield stayed on.' and min(kind) = 'bug'
  from public.feedback where user_id = :'ida'), 'feedback is saved, trimmed');
select public.send_feedback('idea', 'Dark mode for the shield');
select pg_temp.assert_raises($$select public.send_feedback('bug', '   ')$$, 'empty message');
select pg_temp.assert_raises($$select public.send_feedback('rant', 'x')$$, 'unknown kind');
select pg_temp.assert_raises($$select public.send_feedback('idea', repeat('x', 4001))$$, 'message too long');
select pg_temp.ok((select jsonb_array_length(public.export_my_data() -> 'feedback') = 2), 'and is in her data');
insert into public.feedback (user_id, kind, message, created_at)
  select :'ida', 'idea', 'old ' || g, now() - interval '2 days' from generate_series(1, 30) g;
insert into public.feedback (user_id, kind, message) select :'ida', 'idea', 'today ' || g from generate_series(1, 18) g;
select pg_temp.assert_raises($$select public.send_feedback('idea', 'one more')$$, 'too many messages today');
set role authenticated;
select pg_temp.assert_raises('select count(*) from public.feedback', 'permission denied');
reset role;
select pg_temp.as_nobody();
select pg_temp.assert_raises($$select public.send_feedback('bug', 'x')$$, 'not authenticated');

-- Switching keyholders (0028) -------------------------------------------------
-- Mia is locked, Sol has the key, and Ari is who Mia wants next.
\set mia 'e0000000-0000-0000-0000-000000000001'
\set sol 'e0000000-0000-0000-0000-000000000002'
\set ari 'e0000000-0000-0000-0000-000000000003'
insert into auth.users (id, raw_user_meta_data) values
  (:'mia', '{"full_name":"Mia"}'), (:'sol', '{"full_name":"Sol"}'), (:'ari', '{"full_name":"Ari"}');
select pg_temp.as_user(:'mia');
select pg_temp.assert_raises($$select public.request_key_switch()$$, 'nobody holds your key');
select pg_temp.assert_raises($$select public.create_switch_invite()$$, 'switch not open');
-- A pact: Sol holds Mia's key, and Mia holds Sol's.
insert into public.keys (holder_id, locked_id) values (:'sol', :'mia') returning id as solkey \gset
insert into public.keys (holder_id, locked_id) values (:'mia', :'sol');
select id as mia_block from public.start_block(24, 3, 1, 'selected', 0) \gset
select pg_temp.as_user(:'sol');
select id as sol_block from public.start_block(24, 1, 0, 'selected', 0) \gset
select public.give_credit(:'mia', 30);
select pg_temp.as_user(:'mia');
update public.streaks set started_at = now() - interval '9 days' where user_id = :'mia';
select to_jsonb(s) - 'updated_at' as mia_streak from public.streaks s where user_id = :'mia' \gset
select to_jsonb(b) - 'key_id' as mia_lock from public.blocks b where id = :'mia_block' \gset

-- Asking: Sol is told, not who is next; the lock and the key stay put.
select id as sw1 from public.request_key_switch() \gset
select pg_temp.ok((select id = :'sw1' from public.request_key_switch()), 'asking twice is asking once');
select pg_temp.ok((select count(*) = 1 from public.notifications where user_id = :'sol' and category = 'KEY_SWITCH_REQUEST'), 'the keyholder is told once');
select pg_temp.ok((select title = 'Mia would like to switch keyholders' from public.notifications where user_id = :'sol' and category = 'KEY_SWITCH_REQUEST'), 'in these words');
select pg_temp.ok((public.me_snapshot() -> 'my_switch') @> '{"status": "pending", "asked_by": "locked", "quiet": false, "invite": null}', 'the app shows it waiting');
select pg_temp.assert_raises($$select public.create_switch_invite()$$, 'switch not open');
select pg_temp.assert_raises($$select public.decide_key_switch('$$ || :'sw1' || $$', true)$$, 'not your key');
-- An ordinary invite is no way around the answer.
select public.create_invite('hold_mine') as sneak \gset
select pg_temp.as_user(:'ari');
select pg_temp.assert_raises($$select public.accept_invite('$$ || :'sneak' || $$')$$, 'already holds');
select pg_temp.assert_raises($$select public.decide_key_switch('$$ || :'sw1' || $$', true)$$, 'not your key');
select pg_temp.assert_raises($$select public.hand_back_key('$$ || :'solkey' || $$')$$, 'not your key');

-- No: nothing changes, and the app says so for a day.
select pg_temp.as_user(:'sol');
select pg_temp.ok((public.me_snapshot() -> 'held' -> 0 -> 'key_switch') @> '{"status": "pending"}', 'the keyholder has it to answer');
select status from public.decide_key_switch(:'sw1', false);
select pg_temp.assert_raises($$select public.decide_key_switch('$$ || :'sw1' || $$', true)$$, 'already decided');
select pg_temp.as_user(:'mia');
select pg_temp.ok((public.me_snapshot() -> 'my_switch' ->> 'status') = 'denied', 'the app shows the no');
select pg_temp.ok((select title = 'Sol said no to the switch' and body = 'Ask again, or use the emergency unlock.' from public.notifications where user_id = :'mia' and category = 'KEY_SWITCH_DECIDED'), 'and a notification says it');
select pg_temp.assert_raises($$select public.create_switch_invite()$$, 'switch not open');
select pg_temp.ok((select key_id = :'solkey' and status = 'active' from public.blocks where id = :'mia_block'), 'the lock is as it was');
update public.key_switches set created_at = created_at - interval '26 hours', closed_at = closed_at - interval '25 hours',
  decided_at = decided_at - interval '25 hours' where id = :'sw1';
select pg_temp.ok(jsonb_typeof(public.me_snapshot() -> 'my_switch') = 'null', 'gone after a day');

-- No answer: it ends after 24 hours, and never switches by itself.
select id as sw2 from public.request_key_switch() \gset
update public.key_switches set expires_at = now() - interval '1 minute', created_at = now() - interval '24 hours' where id = :'sw2';
select pg_temp.as_user(:'sol');
select pg_temp.assert_raises($$select public.decide_key_switch('$$ || :'sw2' || $$', true)$$, 'already decided');
select public.cron_tick();
select pg_temp.ok((select status = 'expired' from public.key_switches where id = :'sw2'), 'silence is not a yes');
select pg_temp.as_user(:'mia');
select pg_temp.ok((public.me_snapshot() -> 'my_switch' ->> 'status') = 'expired', 'the app shows nobody answered');
select pg_temp.ok((select holder_id = :'sol' from public.keys where locked_id = :'mia' and status = 'active'), 'the key has not moved');

-- Five asks a day at most: each one is a notification.
insert into public.key_switches (key_id, locked_id, holder_id, status, closed_at)
  select :'solkey', :'mia', :'sol', 'cancelled', now() from generate_series(1, 5);
select pg_temp.assert_raises($$select public.request_key_switch()$$, 'too many switch requests');
delete from public.key_switches where locked_id = :'mia' and status = 'cancelled';

-- Withdrawn, then asked again.
select id as sw3 from public.request_key_switch() \gset
select public.cancel_key_switch();
select pg_temp.ok((select status = 'cancelled' from public.key_switches where id = :'sw3'), 'withdrawn');
select pg_temp.ok(jsonb_typeof(public.me_snapshot() -> 'my_switch') = 'null', 'nothing left to show');
select id as sw4 from public.request_key_switch() \gset

-- Yes: an invite can be made, the same one each time.
select pg_temp.as_user(:'sol');
select status from public.decide_key_switch(:'sw4', true);
select pg_temp.as_user(:'mia');
select pg_temp.ok((public.me_snapshot() -> 'my_switch') @> '{"status": "approved"}', 'the app shows the yes');
select public.create_switch_invite() ->> 'code' as swcode \gset
select pg_temp.ok((public.create_switch_invite() ->> 'code') = :'swcode', 'one invite per switch');
select pg_temp.ok((public.me_snapshot() -> 'my_switch' -> 'invite' ->> 'code') = :'swcode', 'the app can show it again');
select pg_temp.ok((select i.expires_at = w.expires_at from public.invites i join public.key_switches w on w.id = i.switch_id where i.code = :'swcode'), 'it lasts as long as the yes');
-- Until someone accepts, Sol has the key and can still give time.
select public.request_unlock(20);
select public.request_allowance(60);
select public.request_app_change(1, 0, 2, 1, 0);
select pg_temp.as_user(:'sol');
select pg_temp.ok((public.me_snapshot() -> 'held' -> 0 -> 'pending_request') @> '{"requested_minutes": 20}', 'requests still go to the keyholder');
select pg_temp.ok((public.me_snapshot() -> 'held' -> 0 -> 'key_switch' ->> 'status') = 'approved', 'who sees the switch going on');
select pg_temp.ok((public.me_snapshot() -> 'held' -> 0 -> 'key_switch' -> 'invite') is null, 'but not the invite');
select pg_temp.assert_raises($$select public.accept_invite('$$ || :'swcode' || $$')$$, 'already hold that key');
select pg_temp.assert_raises($$select public.end_key('$$ || :'solkey' || $$')$$, 'while a block is active');

-- Ari opens the link and accepts: the key moves, nothing else does.
select pg_temp.as_user(:'ari');
select pg_temp.ok(public.get_invite(:'swcode') @> '{"mode": "hold_mine", "inviter_name": "Mia", "usable": true, "already_locked": true}', 'the invite says they are locked');
select pg_temp.ok(position('Sol' in public.get_invite(:'swcode')::text) = 0 and position(:'sol' in public.get_invite(:'swcode')::text) = 0, 'and not who has the key');
select id as arikey, holder_id = :'ari' as ari_holds from public.accept_invite(:'swcode') \gset
select pg_temp.ok(:'ari_holds', 'the new person has the key');
select pg_temp.ok((select count(*) = 1 from public.keys where locked_id = :'mia' and status = 'active'), 'and nobody else');
select pg_temp.ok((select status = 'ended' and ended_reason = 'switched' from public.keys where id = :'solkey'), 'the old key is over');
select pg_temp.ok((select key_id = :'arikey' from public.blocks where id = :'mia_block'), 'the lock follows the key');
select pg_temp.ok((select to_jsonb(b) - 'key_id' = :'mia_lock'::jsonb from public.blocks b where id = :'mia_block'), 'and is otherwise untouched, given time included');
select pg_temp.ok((select to_jsonb(s) - 'updated_at' = :'mia_streak'::jsonb from public.streaks s where user_id = :'mia'), 'the streak continues');
select pg_temp.ok((select status = 'active' from public.blocks where id = :'sol_block')
  and exists (select 1 from public.keys where locked_id = :'sol' and holder_id = :'mia' and status = 'active'), 'in a pact, the other key stays');
select pg_temp.ok((select count(*) = 0 from public.unlock_requests where block_id = :'mia_block' and status = 'pending')
  and (select count(*) = 0 from public.allowance_requests where block_id = :'mia_block' and status = 'pending'), 'what was asked of Sol is dropped');
select pg_temp.assert_raises($$select public.accept_invite('$$ || :'swcode' || $$')$$, 'already used');
-- A fresh start for Ari.
select pg_temp.ok((public.me_snapshot() -> 'held' -> 0) @> '{"requests_this_week": 0, "pending_request": null, "key_switch": null}', 'no old requests for the new person');
select pg_temp.ok(public.key_history(:'mia') @> '{"requests": 0, "given": 0, "requests_list": []}', 'and no old history');
select pg_temp.ok(position('Sol' in public.me_snapshot()::text) = 0 and position(:'sol' in public.me_snapshot()::text) = 0, 'nor a trace of who had it');
select pg_temp.ok(position(:'sol' in public.export_my_data()::text) = 0 and position('Sol' in public.export_my_data()::text) = 0, 'nor in their data');
select public.give_credit(:'mia', 10);
-- Mia.
select pg_temp.as_user(:'mia');
select pg_temp.ok((public.me_snapshot() -> 'my_switch' ->> 'status') = 'done' and (public.me_snapshot() -> 'keyholder' -> 'profile' ->> 'display_name') = 'Ari', 'the app shows who has it now');
select pg_temp.ok((select title = 'Ari has your key now' and body = 'Your lock and your streak continue.' from public.notifications where user_id = :'mia' and category = 'KEY_SWITCHED'), 'and a notification says it');
-- Sol: told that it moved, and nothing about whom to.
select pg_temp.as_user(:'sol');
select pg_temp.ok((select title = 'You no longer hold Mia''s key' and body = 'Someone new has it now. Thank you for keeping it safe.' from public.notifications where user_id = :'sol' and category = 'KEY_ENDED'), 'the old keyholder is told');
select pg_temp.ok(position('Ari' in public.me_snapshot()::text) = 0 and position(:'ari' in public.me_snapshot()::text) = 0, 'not who has it');
select pg_temp.ok(position('Ari' in public.export_my_data()::text) = 0 and position(:'ari' in public.export_my_data()::text) = 0, 'nor in their data');
select pg_temp.assert_raises($$select public.give_credit('$$ || :'mia' || $$', 10)$$, 'not hold');
select pg_temp.assert_raises($$select public.key_history('$$ || :'mia' || $$')$$, 'do not hold');
set role authenticated;
select pg_temp.ok((select count(*) = 0 from public.keys where holder_id = :'ari'), 'nor by reading the tables');
select pg_temp.ok((select count(*) = 0 from public.invites), 'the invite least of all');
select pg_temp.ok((select count(*) = 0 from public.profiles where id = :'ari'), 'or the profile');
select pg_temp.ok((select count(*) = 0 from public.events where payload::text like '%' || :'ari' || '%'), 'or the events');
select pg_temp.assert_raises($$update public.key_switches set status = 'approved'$$, 'permission denied');
reset role;
select pg_temp.as_user(:'ari');
set role authenticated;
select pg_temp.ok((select count(*) = 0 from public.key_switches), 'the new person cannot read the switch');
select pg_temp.ok((select count(*) = 1 and bool_and(type = 'keyholder_switched') from public.events
                    where user_id = :'mia' and type in ('switch_requested', 'switch_approved', 'keyholder_switched')), 'nor what happened before');
select pg_temp.ok((select count(*) = 0 from public.profiles where id = :'sol'), 'or who was there before');
reset role;

-- Handed back: no asking, 7 days to find someone (0029), and no way to refuse it.
select id as sw5, status = 'approved' and asked_by = 'holder' and expires_at = now() + interval '7 days' as handed from public.hand_back_key(:'arikey') \gset
select pg_temp.ok(:'handed', 'the keyholder hands the key back');
select pg_temp.ok((select id = :'sw5' from public.hand_back_key(:'arikey')), 'once');
select pg_temp.ok((select holder_id = :'ari' from public.keys where locked_id = :'mia' and status = 'active'), 'and keeps it until someone new accepts');
select pg_temp.as_user(:'mia');
select pg_temp.ok((select title = 'Ari wants to stop holding your key' and body = 'Choose who''s next within 7 days, or your lock ends. Ari keeps it until someone accepts.' from public.notifications where user_id = :'mia' and data ->> 'request_id' = :'sw5'), 'the locked person is told');
select public.cancel_key_switch();
select pg_temp.ok((select status = 'approved' from public.key_switches where id = :'sw5'), 'which they cannot undo');

-- An emergency unlock ends any switch, and none starts during one.
select public.create_switch_invite() ->> 'code' as swcode2 \gset
select public.start_break_glass();
select pg_temp.ok((select status = 'cancelled' from public.key_switches where id = :'sw5'), 'an emergency unlock ends the switch');
select pg_temp.assert_raises($$select public.request_key_switch()$$, 'emergency unlock is running');
select pg_temp.as_user(:'ari');
select pg_temp.assert_raises($$select public.hand_back_key('$$ || :'arikey' || $$')$$, 'emergency unlock is running');
select pg_temp.as_user(:'sol');
select pg_temp.ok(public.get_invite(:'swcode2') is null, 'its link stops working');
select pg_temp.assert_raises($$select public.accept_invite('$$ || :'swcode2' || $$')$$, 'invite expired');
select pg_temp.as_user(:'mia');
select expires_at as sw5end from public.key_switches where id = :'sw5' \gset
select public.cancel_break_glass();
-- Starting one and changing your mind is no way to refuse a key handed back (0030).
select pg_temp.ok((select status = 'approved' and closed_at is null and expires_at = :'sw5end' from public.key_switches where id = :'sw5'), 'the key is still handed back, with the same deadline');
select pg_temp.ok((public.create_switch_invite() ->> 'code') = :'swcode2', 'and its invite works again');
select public.start_break_glass();
select public.cancel_break_glass();
select pg_temp.ok((select status = 'approved' and expires_at = :'sw5end' from public.key_switches where id = :'sw5'), 'however many times');
-- A switch she asked for herself does end there.
update public.key_switches set asked_by = 'locked' where id = :'sw5';
select public.start_break_glass();
select public.cancel_break_glass();
select pg_temp.ok((select status = 'cancelled' from public.key_switches where id = :'sw5'), 'her own switch does not come back');
update public.key_switches set asked_by = 'holder' where id = :'sw5';

-- A yes nobody used in 7 days runs out.
select id as sw6 from public.request_key_switch() \gset
select pg_temp.as_user(:'ari');
select status from public.decide_key_switch(:'sw6', true);
update public.key_switches set expires_at = now() - interval '1 minute' where id = :'sw6';
select pg_temp.as_user(:'mia');
select pg_temp.assert_raises($$select public.create_switch_invite()$$, 'switch not open');
select public.cron_tick();
select pg_temp.ok((select status = 'expired' from public.key_switches where id = :'sw6'), 'a yes lasts 7 days');
select pg_temp.ok((public.me_snapshot() -> 'my_switch' ->> 'status') = 'ran_out', 'the app shows it ran out, not that nobody answered');
select pg_temp.ok((select count(*) = 1 from public.notifications where user_id = :'mia' and title = 'The switch ran out' and body = 'Nobody accepted in 7 days. Ari still has your key.'), 'and she is told');
select pg_temp.ok((select status = 'active' from public.blocks where user_id = :'mia' order by started_at desc limit 1)
                  and (select holder_id = :'ari' from public.keys where locked_id = :'mia' and status = 'active'), 'the lock goes on, with the same keyholder');
update public.key_switches set closed_at = closed_at - interval '25 hours', decided_at = decided_at - interval '8 days' where id = :'sw6';
select pg_temp.ok(jsonb_typeof(public.me_snapshot() -> 'my_switch') = 'null', 'gone after a day');

-- The end of the lock drops a question nobody needs to answer anymore.
select id as sw7 from public.request_key_switch() \gset
select pg_temp.as_user(:'ari');
select public.holder_unlock(:'mia', 'approved_end', null);
select pg_temp.ok((select status = 'cancelled' from public.key_switches where id = :'sw7'), 'the lock ended first');

-- Not locked: no answer needed. The keyholder is told when it's done, not before.
select pg_temp.as_user(:'mia');
select status = 'approved' and quiet as at_once, id as sw8 from public.request_key_switch() \gset
select pg_temp.ok(:'at_once', 'not locked: nobody has to agree');
select public.create_switch_invite() ->> 'code' as swcode3 \gset
select pg_temp.as_user(:'ari');
select pg_temp.ok(jsonb_typeof(public.me_snapshot() -> 'held' -> 0 -> 'key_switch') = 'null', 'the keyholder sees nothing yet');
set role authenticated;
select pg_temp.ok((select count(*) = 0 from public.key_switches where id = :'sw8'), 'nor in the table');
reset role;
select pg_temp.assert_raises($$select public.hand_back_key('$$ || :'arikey' || $$')$$, 'block not active');
-- Kept in reserve, then locked: it dies with the lock. Asking is the only way.
select pg_temp.as_user(:'mia');
select id as mia_block2 from public.start_block(24, 3, 1, 'selected', 0) \gset
select pg_temp.ok((select status = 'cancelled' from public.key_switches where id = :'sw8'), 'locking ends a switch nobody agreed to');
select pg_temp.as_user(:'sol');
select pg_temp.ok(public.get_invite(:'swcode3') is null, 'and its link');
select pg_temp.assert_raises($$select public.accept_invite('$$ || :'swcode3' || $$')$$, 'invite expired');
select pg_temp.as_user(:'ari');
select public.holder_unlock(:'mia', 'approved_end', null);
select pg_temp.as_user(:'mia');
select id as sw9 from public.request_key_switch() \gset
select public.create_switch_invite() ->> 'code' as swcode4 \gset
select pg_temp.as_user(:'sol');
select pg_temp.ok(public.get_invite(:'swcode4') @> '{"already_locked": false}', 'not locked, and the invite says nothing of it');
select count(*) from public.accept_invite(:'swcode4');
select pg_temp.ok((select holder_id = :'sol' from public.keys where locked_id = :'mia' and status = 'active'), 'the key moves without a lock too');
select pg_temp.as_user(:'mia');
select pg_temp.ok((select body = 'You can lock whenever you want.' from public.notifications where user_id = :'mia' and category = 'KEY_SWITCHED' order by id desc limit 1), 'and nothing is said about a lock');

-- The key ended while a link was out: it becomes an invite like any other.
select id as sw10, key_id as solkey2 from public.request_key_switch() \gset
select public.create_switch_invite() ->> 'code' as swcode5 \gset
select public.end_key(:'solkey2');
select pg_temp.ok((select status = 'cancelled' from public.key_switches where id = :'sw10'), 'no key, no switch');
select pg_temp.as_user(:'ari');
select pg_temp.ok(public.get_invite(:'swcode5') @> '{"usable": true}', 'the link still works');
select count(*) from public.accept_invite(:'swcode5');
select pg_temp.ok((select holder_id = :'ari' from public.keys where locked_id = :'mia' and status = 'active'), 'and brings a keyholder');

-- App Review: the demo keyholder says yes within a minute.
select pg_temp.as_user(:'mia');
select public.start_block(24, 3, 1, 'selected', 0);
select id as sw11 from public.request_key_switch() \gset
insert into public.app_settings (key, value) values ('demo_holder_id', to_jsonb(:'ari'::text))
  on conflict (key) do update set value = excluded.value;
select public.cron_tick();
select pg_temp.ok((select status = 'approved' from public.key_switches where id = :'sw11'), 'the demo keyholder agrees');
delete from public.app_settings where key = 'demo_holder_id';
select pg_temp.as_user(:'mia');
select pg_temp.ok(jsonb_array_length(public.export_my_data() -> 'key_switches') >= 8, 'switches are in your data');
select pg_temp.as_nobody();

-- A switch has a deadline (0029) ---------------------------------------------
\set zoe '00000000-0000-0000-0000-000000000d01'
\set tom '00000000-0000-0000-0000-000000000d02'
\set ivy '00000000-0000-0000-0000-000000000d03'
insert into auth.users (id, raw_user_meta_data) values
  (:'zoe', '{"full_name":"Zoe"}'), (:'tom', '{"full_name":"Tom"}'), (:'ivy', '{"full_name":"Ivy"}');
insert into public.access_grants (user_id, until, note) values (:'zoe', now() + interval '1 year', 'test'), (:'tom', now() + interval '1 year', 'test')
  on conflict (user_id) do nothing;
select pg_temp.as_user(:'zoe');
select public.create_invite('mutual') as dlcode \gset
select pg_temp.as_user(:'tom');
select count(*) from public.accept_invite(:'dlcode');
select public.start_block(24, 2, 0, 'selected', 0);
select pg_temp.as_user(:'zoe');
select id as zoelock from public.start_block(24, 2, 0, 'selected', 0) \gset
update public.streaks set started_at = now() - interval '10 days' where user_id = :'zoe';
select id as zoekey from public.keys where locked_id = :'zoe' and status = 'active' \gset

-- One day before the end of a yes: one reminder, not two.
select id as dl1 from public.request_key_switch() \gset
select pg_temp.as_user(:'tom');
select status from public.decide_key_switch(:'dl1', true);
select pg_temp.ok((select count(*) = 1 from public.notifications where user_id = :'zoe' and title = 'Tom said yes to the switch' and body = 'You have 7 days to choose who''s next. Tom keeps your key until someone accepts.'), 'the yes says how long it lasts');
select public.cron_tick();
select pg_temp.ok((select reminded_at is null from public.key_switches where id = :'dl1'), 'not on the first day');
update public.key_switches set expires_at = now() + interval '23 hours 59 minutes' where id = :'dl1';
select pg_temp.ok((public.cron_tick() ->> 'switches_reminded') = '1', 'a day before the end');
select pg_temp.ok((public.cron_tick() ->> 'switches_reminded') = '0', 'once');
select pg_temp.ok((select count(*) = 1 from public.notifications where user_id = :'zoe' and title = 'One day left to switch' and body = 'Choose who''s next by tomorrow, or you''ll have to ask Tom again.'), 'in these words');
select pg_temp.ok((select count(*) = 0 from public.notifications where user_id = :'tom' and title = 'One day left to switch'), 'to the locked person only');

-- With the invite sent there is nobody left to choose.
update public.key_switches set reminded_at = null where id = :'dl1';
select pg_temp.as_user(:'zoe');
select public.create_switch_invite() ->> 'code' as dlcode1 \gset
select public.cron_tick();
select pg_temp.ok((select count(*) = 1 from public.notifications where user_id = :'zoe' and body = 'Nobody has accepted your invite yet. If nobody does by tomorrow, you''ll have to ask Tom again.'), 'other words once the invite is out');

-- Tom hands the key back meanwhile: 7 days from then, for the invite too.
select pg_temp.as_user(:'tom');
select id = :'dl1' and expires_at = now() + interval '7 days' and reminded_at is null as again from public.hand_back_key(:'zoekey') \gset
select pg_temp.ok(:'again', 'handed back: the 7 days start again');
select pg_temp.ok((select i.expires_at = w.expires_at from public.invites i join public.key_switches w on w.id = i.switch_id where i.code = :'dlcode1'), 'and the invite lasts as long');
update public.key_switches set expires_at = now() + interval '23 hours' where id = :'dl1';
select public.cron_tick();
select pg_temp.ok((select count(*) = 1 from public.notifications where user_id = :'zoe' and title = 'Your lock ends tomorrow' and body = 'Tom is letting go of your key. Nobody has accepted your invite yet.'), 'a day before the lock ends');
update public.invites set expires_at = now() - interval '1 minute' where code = :'dlcode1';
update public.key_switches set reminded_at = null where id = :'dl1';
select public.cron_tick();
select pg_temp.ok((select count(*) = 1 from public.notifications where user_id = :'zoe' and title = 'Your lock ends tomorrow' and body = 'Tom is letting go of your key. Choose who''s next to stay locked.'), 'and with nobody invited');
update public.key_switches set reminded_at = null, expires_at = now() + interval '3 hours' where id = :'dl1';
select pg_temp.ok((public.cron_tick() ->> 'switches_reminded') = '0', 'never "tomorrow" for tonight');

-- The end of a key handed back: the lock is lifted, the streak waits 24 hours.
select pg_temp.as_user(:'zoe');
select id as dlask from public.request_unlock(30) \gset
update public.key_switches set expires_at = now() - interval '1 second' where id = :'dl1';
select pg_temp.ok((select id = :'dl1' and status = 'approved' from public.request_key_switch()), 'asking in that very minute changes nothing');
select pg_temp.ok((public.cron_tick() ->> 'keys_released') = '1', 'nobody took it in 7 days');
select pg_temp.ok((select status = 'ended' and ended_reason = 'orphaned' from public.blocks where id = :'zoelock'), 'the lock ends');
select pg_temp.ok((select status = 'ended' and ended_reason = 'handed_back' from public.keys where id = :'zoekey'), 'the keyholder is free');
select pg_temp.ok((select status = 'expired' and closed_at is not null from public.key_switches where id = :'dl1'), 'the switch is over');
select pg_temp.ok((select status = 'cancelled' from public.unlock_requests where id = :'dlask'), 'and so is what was asked');
select pg_temp.ok((select started_at is not null and pause_started_at is not null and grace_until > now() + interval '23 hours' from public.streaks where user_id = :'zoe'), 'the streak is paused, for a day');
select pg_temp.ok((select count(*) = 1 from public.notifications where user_id = :'zoe' and category = 'BLOCK_ENDED' and title = 'Your lock has ended' and body = 'Nobody took your key in 7 days. Lock again within 24 hours to keep your streak.'), 'she is told');
select pg_temp.ok((select count(*) = 1 from public.notifications where user_id = :'tom' and category = 'KEY_ENDED' and title = 'You no longer hold Zoe''s key' and body = 'Nobody else took it in 7 days, so their lock has ended.'), 'and so is he');
select pg_temp.ok((public.me_snapshot() -> 'keyholder') = 'null' and (public.me_snapshot() -> 'block') = 'null' and (public.me_snapshot() -> 'my_switch') = 'null', 'the app shows nobody has the key');
select pg_temp.ok((public.cron_tick() ->> 'keys_released') = '0', 'once');
select pg_temp.ok((select count(*) = 0 from public.events where type = 'cron_error' and user_id in (:'zoe', :'tom')), 'without an error');

-- In a pact, only that key: Zoe still has Tom's, and his lock goes on.
select pg_temp.ok((select count(*) = 1 from public.keys where holder_id = :'zoe' and locked_id = :'tom' and status = 'active')
                  and (select count(*) = 1 from public.blocks where user_id = :'tom' and status = 'active'), 'the other half of a pact stays');

-- Someone new within the day: the streak picks up where it was.
select public.create_invite('hold_mine') as dlcode2 \gset
select pg_temp.as_user(:'ivy');
select count(*) from public.accept_invite(:'dlcode2');
select pg_temp.as_user(:'zoe');
select public.start_block(24, 2, 0, 'selected', 0);
select pg_temp.ok((select grace_until is null and pause_started_at is null and public.streak_seconds(s, now()) between 9.9 * 86400 and 10.1 * 86400 from public.streaks s where user_id = :'zoe'), 'the streak goes on');

-- Handed back, and someone accepts before the end: the lock never stops.
select id as ivykey from public.keys where locked_id = :'zoe' and status = 'active' \gset
select pg_temp.as_user(:'ivy');
select id as dl2 from public.hand_back_key(:'ivykey') \gset
select pg_temp.as_user(:'zoe');
select public.create_switch_invite() ->> 'code' as dlcode3 \gset
update public.key_switches set expires_at = now() + interval '1 minute' where id = :'dl2';
select pg_temp.as_user(:'sol');
select count(*) from public.accept_invite(:'dlcode3');
select public.cron_tick();
select pg_temp.ok((select holder_id = :'sol' from public.keys where locked_id = :'zoe' and status = 'active')
                  and (select count(*) = 1 from public.blocks where user_id = :'zoe' and status = 'active'), 'accepted at the last minute');

-- The lock ended another way first: the key is let go of all the same, quietly.
select id as solkey3 from public.keys where locked_id = :'zoe' and status = 'active' \gset
select id as dl3 from public.hand_back_key(:'solkey3') \gset
update public.blocks set status = 'ended', ended_at = now(), ended_reason = 'holder_ended' where user_id = :'zoe' and status = 'active';
update public.key_switches set expires_at = now() + interval '23 hours' where id = :'dl3';
select pg_temp.ok((public.cron_tick() ->> 'switches_reminded') = '0', 'no lock, no reminder that it ends');
update public.key_switches set expires_at = now() - interval '1 second' where id = :'dl3';
select pg_temp.ok((public.cron_tick() ->> 'keys_released') = '1', 'the key is let go of');
select pg_temp.ok((select count(*) = 1 from public.notifications where user_id = :'zoe' and title = 'Sol no longer holds your key' and body = 'Nothing is blocked right now.')
                  and (select count(*) = 1 from public.notifications where user_id = :'sol' and title = 'You no longer hold Zoe''s key' and body = 'Nobody else took it in 7 days.'), 'both are told');

-- Not locked, and nobody accepted: nothing to say, another can start at once.
select pg_temp.as_user(:'zoe');
select public.create_invite('hold_mine') as dlcode4 \gset
select pg_temp.as_user(:'ivy');
select count(*) from public.accept_invite(:'dlcode4');
select pg_temp.as_user(:'zoe');
select id as dl4 from public.request_key_switch() \gset
select count(*) as told from public.notifications where user_id = :'zoe' \gset
update public.key_switches set expires_at = now() + interval '23 hours' where id = :'dl4';
select public.cron_tick();
update public.key_switches set expires_at = now() - interval '1 second' where id = :'dl4';
select public.cron_tick();
select pg_temp.ok((select status = 'expired' from public.key_switches where id = :'dl4') and jsonb_typeof(public.me_snapshot() -> 'my_switch') = 'null'
                  and (select count(*) = :told from public.notifications where user_id = :'zoe')
                  and (select holder_id = :'ivy' from public.keys where locked_id = :'zoe' and status = 'active'), 'a quiet switch ends quietly');
select pg_temp.as_nobody();

-- The two new functions are for the server only.
select pg_temp.as_user(:'zoe');
set role authenticated;
select pg_temp.assert_raises($$select public._switch_ran_out('$$ || :'dl4' || $$', now())$$, 'permission denied');
select pg_temp.assert_raises($$select public._remind_switch('$$ || :'dl4' || $$', now())$$, 'permission denied');
reset role;
select pg_temp.as_nobody();

-- Five minutes (0030): asked for, given, and answered from an older app -------------
select pg_temp.as_user(:'zoe');
select public.start_block(24, 2, 0, 'selected', 0);
select id as five1 from public.request_unlock(5) \gset
select pg_temp.ok((select body = 'They are asking for 5 min.' from public.notifications where user_id = :'ivy' and category = 'UNLOCK_REQUEST' order by id desc limit 1), 'five minutes are asked for');
select pg_temp.as_user(:'ivy');
select credit_seconds as five_left from public.give_credit(:'zoe', 5) \gset
select pg_temp.ok(:five_left = 300, 'and given');
select pg_temp.ok((select status = 'approved' and approved_minutes = 5 from public.unlock_requests where id = :'five1'), 'the request is answered');
select pg_temp.as_user(:'zoe');
select id as five2 from public.request_unlock(5) \gset
select pg_temp.as_user(:'ivy');
select pg_temp.ok((select approved_minutes = 5 from public.decide_unlock(:'five2', 'approved_timed', 5)), 'an older app can answer with five minutes too');
select pg_temp.as_nobody();

-- Nothing is callable without signing in.
set role anon;
select pg_temp.assert_raises('select public.me_snapshot()', 'permission denied');
select pg_temp.assert_raises($$select public.get_invite('X')$$, 'permission denied');
select pg_temp.assert_raises($$select public.send_feedback('bug', 'x')$$, 'permission denied');
select pg_temp.assert_raises('select public.request_key_switch()', 'permission denied');
select pg_temp.assert_raises('select count(*) from public.key_switches', 'permission denied');
reset role;

select 'scenario ok';
