-- 0028: switching keyholders.
--
-- The key passes from one person to another while the lock, the streak, the
-- allowance, the focus times and the time already given all stay as they are.
--
-- Locked: the keyholder has to agree. They are asked (24 hours to answer), or
-- they hand the key back themselves. Then the locked person sends an invite to
-- whoever they choose, and the key moves when that person accepts. Until then
-- the keyholder has it: a lock always has someone holding its key.
-- Not locked: nobody has to agree. The keyholder is told once the key has moved.
--
-- The keyholder never learns who is next, and the next one never learns who
-- held it before: no row or message either of them can read says so.
--
-- A refusal changes nothing, and neither does silence. The way out without the
-- keyholder is the emergency unlock, as before; no switch runs during one.

-- ---------------------------------------------------------------------------
-- 1. The switch
-- ---------------------------------------------------------------------------
create table if not exists public.key_switches (
  id          uuid primary key default gen_random_uuid(),
  key_id      uuid not null references public.keys (id) on delete cascade,
  locked_id   uuid not null references public.profiles (id) on delete cascade,
  holder_id   uuid not null references public.profiles (id) on delete cascade,
  -- Who wanted it: the locked person, or the keyholder handing the key back.
  asked_by    text not null default 'locked' check (asked_by in ('locked', 'holder')),
  -- approved: someone new may be invited. done: they have the key.
  status      text not null default 'pending'
              check (status in ('pending', 'approved', 'denied', 'cancelled', 'expired', 'done')),
  -- Started while nothing was locked: the keyholder isn't told until it's done.
  quiet       boolean not null default false,
  created_at  timestamptz not null default now(),
  -- 24 hours to answer, then 7 days to find someone. Null: handed back, no limit.
  expires_at  timestamptz,
  decided_at  timestamptz,
  closed_at   timestamptz
);
create unique index if not exists key_switches_one_open on public.key_switches (key_id)
  where status in ('pending', 'approved');
create index if not exists key_switches_locked_idx on public.key_switches (locked_id, created_at desc);
create index if not exists key_switches_holder_idx on public.key_switches (holder_id);

alter table public.key_switches enable row level security;
drop policy if exists key_switches_select on public.key_switches;
create policy key_switches_select on public.key_switches for select to authenticated
  using (locked_id = auth.uid() or (holder_id = auth.uid() and not quiet));
revoke all on public.key_switches from anon, authenticated;
grant select on public.key_switches to authenticated;
grant all on public.key_switches to service_role;

-- The invite that carries a switch. Only the person who made it can read it.
alter table public.invites add column if not exists switch_id uuid references public.key_switches (id) on delete set null;
create index if not exists invites_switch_idx on public.invites (switch_id) where switch_id is not null;

-- A keyholder can read what happened under their own key, and nothing from
-- before: earlier events can name the person who held it then.
drop policy if exists events_select on public.events;
create policy events_select on public.events for select to authenticated
  using (user_id = auth.uid()
         or exists (select 1 from public.keys k
                     where k.locked_id = events.user_id and k.holder_id = auth.uid()
                       and k.status = 'active' and events.created_at >= k.created_at));

-- The app refreshes when one changes.
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'key_switches') then
    alter publication supabase_realtime add table public.key_switches;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 2. What ends one
-- ---------------------------------------------------------------------------
-- Locking: a switch the keyholder never agreed to can't be kept in reserve for
-- the lock. The end of a lock: nobody needs to answer anymore. An emergency
-- unlock, or the wait after Keyholder Plus: the lock is ending anyway.
create or replace function public._switches_follow_block()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    update public.key_switches set status = 'cancelled', closed_at = now()
     where locked_id = new.user_id and quiet and status in ('pending', 'approved');
  elsif old.status = 'active' and new.status <> 'active' then
    update public.key_switches set status = 'cancelled', closed_at = now()
     where locked_id = new.user_id and status = 'pending';
  elsif old.break_glass_ends_at is null and new.break_glass_ends_at is not null then
    update public.key_switches set status = 'cancelled', closed_at = now()
     where locked_id = new.user_id and status in ('pending', 'approved');
  end if;
  return null;
end $$;
drop trigger if exists blocks_switches on public.blocks;
create trigger blocks_switches after insert or update of status, break_glass_ends_at on public.blocks
  for each row execute function public._switches_follow_block();

-- The key ended some other way (removed, an emergency unlock, an account deleted).
create or replace function public._switches_follow_key()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if old.status = 'active' and new.status <> 'active' then
    update public.key_switches set status = 'cancelled', closed_at = now()
     where key_id = new.id and status in ('pending', 'approved');
  end if;
  return null;
end $$;
drop trigger if exists keys_switches on public.keys;
create trigger keys_switches after update of status on public.keys
  for each row execute function public._switches_follow_key();

-- ---------------------------------------------------------------------------
-- 3. The locked person asks
-- ---------------------------------------------------------------------------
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
    if w.expires_at is null or w.expires_at > now() then return w; end if;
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

-- Changed your mind. A key the keyholder handed back can't be refused.
create or replace function public.cancel_key_switch()
returns void language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user();
begin
  update public.key_switches set status = 'cancelled', closed_at = now()
   where locked_id = me and asked_by = 'locked' and status in ('pending', 'approved');
end $$;

-- ---------------------------------------------------------------------------
-- 4. The keyholder answers, or hands the key back
-- ---------------------------------------------------------------------------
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
    case when p_approve then 'Choose who''s next. ' || v_name || ' keeps your key until someone accepts.'
         else 'Ask again, or use the emergency unlock.' end,
    'KEY_SWITCH_DECIDED', jsonb_build_object('request_id', w.id, 'approved', p_approve));
  return w;
end $$;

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
    insert into public.key_switches (key_id, locked_id, holder_id, asked_by, status, decided_at)
    values (k.id, k.locked_id, me, 'holder', 'approved', now()) returning * into w;
  elsif w.asked_by = 'holder' then
    return w;
  else
    -- They had asked to switch, or had their yes: this one has no time limit.
    update public.key_switches
       set asked_by = 'holder', status = 'approved', decided_at = coalesce(decided_at, now()), expires_at = null
     where id = w.id returning * into w;
  end if;

  v_name := public._name(me);
  perform public._event(k.locked_id, b.id, 'key_handed_back');
  perform public._notify(k.locked_id, v_name || ' wants to stop holding your key',
    'Choose who''s next. ' || v_name || ' keeps it until someone accepts.',
    'KEY_SWITCH_DECIDED', jsonb_build_object('request_id', w.id, 'approved', true));
  return w;
end $$;

-- ---------------------------------------------------------------------------
-- 5. Someone new
-- ---------------------------------------------------------------------------
-- The invite for an agreed switch: the one already made, while it can be used.
create or replace function public.create_switch_invite()
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); w public.key_switches; v public.invites; v_code text;
begin
  select s.* into w from public.key_switches s join public.keys k on k.id = s.key_id and k.status = 'active'
   where s.locked_id = me and s.status = 'approved' and (s.expires_at is null or s.expires_at > now())
   for update of s;
  if w.id is null then raise exception 'switch not open'; end if;
  select * into v from public.invites
   where switch_id = w.id and accepted_at is null and expires_at > now()
   order by created_at desc limit 1;
  if v.code is null then
    v_code := public.create_invite('hold_mine');
    update public.invites set switch_id = w.id, expires_at = coalesce(w.expires_at, expires_at)
     where code = v_code returning * into v;
  end if;
  return jsonb_build_object('code', v.code, 'expires_at', v.expires_at);
end $$;

-- An invite made for a switch that can no longer happen, while someone still
-- holds the key. (If nobody does, it works like any other invite.)
create or replace function public._switch_is_over(p_invite public.invites)
returns boolean language sql stable set search_path = public as $$
  select p_invite.switch_id is not null
     and exists (select 1 from public.keys k where k.locked_id = p_invite.inviter_id and k.status = 'active')
     and not exists (select 1 from public.key_switches w join public.keys k on k.id = w.key_id and k.status = 'active'
                      where w.id = p_invite.switch_id and w.status = 'approved'
                        and (w.expires_at is null or w.expires_at > now()))
$$;

-- The key passes to `p_new`. One transaction: at no moment does nobody hold it.
create or replace function public._move_key(p_invite public.invites, p_new uuid)
returns public.keys language plpgsql set search_path = public as $$
declare b public.blocks; w public.key_switches; k public.keys; n public.keys; v_name text;
begin
  -- The lock first, as everywhere else: whatever is happening to it goes first.
  select * into b from public.blocks where user_id = p_invite.inviter_id and status = 'active' for update;
  select * into k from public.keys where locked_id = p_invite.inviter_id and status = 'active' for update;
  select * into w from public.key_switches where id = p_invite.switch_id for update;
  if k.id is null or w.id is null or w.key_id <> k.id or w.status <> 'approved'
     or (w.expires_at is not null and w.expires_at <= now()) or (w.quiet and b.id is not null) then
    raise exception 'invite expired';
  end if;
  if k.holder_id = p_new then raise exception 'you already hold that key'; end if;

  -- Closed before the key ends, or the trigger above would cancel it.
  update public.key_switches set status = 'done', closed_at = now() where id = w.id;
  update public.keys set status = 'ended', ended_at = now(), ended_reason = 'switched' where id = k.id;
  insert into public.keys (holder_id, locked_id) values (p_new, k.locked_id) returning * into n;

  if b.id is not null then
    update public.blocks set key_id = n.id where id = b.id;
    -- What was asked of the old keyholder can be asked again.
    update public.unlock_requests set status = 'cancelled', decided_at = now()
     where block_id = b.id and status = 'pending';
    update public.allowance_requests set status = 'cancelled', decided_at = now()
     where block_id = b.id and status = 'pending';
  end if;

  update public.invites set accepted_by = p_new, accepted_at = now() where code = p_invite.code;
  -- Not whose: someone who holds this person's key can read their events.
  perform public._event(p_new, null, 'invite_accepted', jsonb_build_object('mode', 'hold_mine'));
  perform public._event(k.locked_id, b.id, 'keyholder_switched');

  v_name := public._name(k.locked_id);
  perform public._notify(k.locked_id, public._name(p_new) || ' has your key now',
    case when b.id is not null then 'Your lock and your streak continue.' else 'You can lock whenever you want.' end,
    'KEY_SWITCHED', jsonb_build_object('user_id', p_new));
  perform public._notify(k.holder_id, 'You no longer hold ' || v_name || '''s key',
    'Someone new has it now. Thank you for keeping it safe.',
    'KEY_ENDED', jsonb_build_object('key_id', k.id));
  return n;
end $$;

-- As in 0022, plus the invites sent to switch keyholders.
create or replace function public.accept_invite(p_code text)
returns setof public.keys language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); v public.invites; k public.keys; held public.keys; v_code text := upper(trim(p_code));
begin
  perform public._invite_guard(me);

  -- The demo keyholder (0015, section 7).
  if v_code = public._demo_code() then
    begin
      insert into public.keys (holder_id, locked_id) values (public._demo_holder(), me) returning * into k;
    exception when unique_violation then
      raise exception 'someone already holds that key';
    end;
    if coalesce((select value = 'true'::jsonb from public.app_settings where key = 'demo_gives_plus'), false) then
      insert into public.access_grants (user_id, until, note) values (me, now() + interval '30 days', 'demo')
      on conflict (user_id) do nothing;
    end if;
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

  -- Sent to switch keyholders (0028): the key moves here from whoever holds it.
  -- If nobody holds it anymore, it is an invite like any other.
  if v.switch_id is not null then
    select * into held from public.keys where locked_id = v.inviter_id and status = 'active';
    if held.id is not null then
      return next public._move_key(v, me);
      return;
    end if;
  end if;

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

-- As in 0015: a link for a switch that is over reads like one that expired.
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
  if v.code is null or v.accepted_at is not null or v.expires_at <= now() or public._switch_is_over(v) then
    insert into public.invite_attempts (user_id) values (me);
    return null;
  end if;
  return jsonb_build_object(
    'code', v.code,
    'mode', v.mode,
    'inviter_id', v.inviter_id,
    'inviter_name', public._name(v.inviter_id),
    'usable', v.inviter_id <> me,
    -- Locked already: whoever accepts holds the key of a running lock.
    'already_locked', v.switch_id is not null and exists (
      select 1 from public.blocks b where b.user_id = v.inviter_id and b.status = 'active')
  );
end $$;

-- ---------------------------------------------------------------------------
-- 6. What the app shows
-- ---------------------------------------------------------------------------
-- The switch to show on the locked person's phone: the one going on, with its
-- invite, or for a day how the last one ended.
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
  return null;
end $$;

-- As in 0021, plus the switch, for both sides.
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
      -- The ones they asked me: nothing from before I had this key (0028).
      'requests_this_week', (select count(*) from public.unlock_requests u
                               where u.requester_id = k.locked_id and u.holder_id = me and u.kind = 'time'
                                 and u.created_at > v_now - interval '7 days'),
      'focus_until', public._focus_end_at(k.locked_id, v_now),
      'key_switch', (select to_jsonb(w) from public.key_switches w
                      where w.key_id = k.id and w.status in ('pending', 'approved') and not w.quiet)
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
    'my_switch', public._my_switch(me, v_now),
    'held', held,
    'access', public._access_state(me, v_now),
    'focus_until', public._focus_end_at(me, v_now)
  );
end $$;

-- As in 0025, plus the switches.
create or replace function public.export_my_data()
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user();
begin
  return jsonb_build_object(
    'exported_at', now(),
    'profile', (select to_jsonb(p) from public.profiles p where p.id = me),
    'streak', (select to_jsonb(s) from public.streaks s where s.user_id = me),
    'keyholder_plus', (select to_jsonb(e) from public.entitlements e where e.user_id = me),
    'billing_events', (select coalesce(jsonb_agg(jsonb_build_object(
                         'type', b.type, 'product_id', b.product_id, 'environment', b.environment,
                         'event_at', b.event_at, 'received_at', b.received_at, 'applied', b.applied,
                         'event', b.payload - 'transaction_id' - 'original_transaction_id')
                         order by b.received_at), '[]'::jsonb)
                         from public.billing_events b where b.user_id = me),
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
                        from public.notifications n where n.user_id = me),
    'key_switches', (select coalesce(jsonb_agg(to_jsonb(w) order by w.created_at), '[]'::jsonb)
                       from public.key_switches w
                      where w.locked_id = me or (w.holder_id = me and not w.quiet)),
    'feedback', (select coalesce(jsonb_agg(to_jsonb(f) - 'user_id' order by f.created_at), '[]'::jsonb)
                   from public.feedback f where f.user_id = me)
  );
end $$;

-- As in 0023, plus: switches run out, and the demo keyholder agrees to one.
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

  -- A switch nobody answered in a day, or nobody accepted in seven (0028).
  update public.key_switches set status = 'expired', decided_at = coalesce(decided_at, v_now), closed_at = v_now
   where status in ('pending', 'approved') and expires_at <= v_now;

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

-- ---------------------------------------------------------------------------
-- 7. Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public._switches_follow_block(), public._switches_follow_key(),
  public._switch_is_over(public.invites), public._move_key(public.invites, uuid),
  public._my_switch(uuid, timestamptz),
  public.request_key_switch(), public.cancel_key_switch(), public.decide_key_switch(uuid, boolean),
  public.hand_back_key(uuid), public.create_switch_invite()
from public, anon, authenticated;
grant execute on function
  public.request_key_switch(), public.cancel_key_switch(), public.decide_key_switch(uuid, boolean),
  public.hand_back_key(uuid), public.create_switch_invite()
to authenticated;
