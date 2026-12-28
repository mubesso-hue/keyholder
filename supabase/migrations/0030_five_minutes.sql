-- 0030: 5 minutes can be asked for, and given.
--
-- The shortest was 15 minutes: too much for a quick look, and the keyholder
-- could give no less. Time given through give_credit already started at 1
-- minute; asking, and answering from an older app, did not.

-- As in 0005 and 0021, except for the shortest time.
create or replace function public._request_unlock(p_user uuid, p_minutes int, p_source text default 'app')
returns public.unlock_requests language plpgsql set search_path = public as $$
declare b public.blocks; r public.unlock_requests; v_holder uuid;
begin
  select * into b from public.blocks where user_id = p_user and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  if p_minutes is not null and (p_minutes < 5 or p_minutes > 1440) then
    raise exception 'minutes must be between 5 and 1440';
  end if;

  select * into r from public.unlock_requests
   where block_id = b.id and status = 'pending' and kind = 'time' limit 1;
  if r.id is not null then return r; end if;

  v_holder := public._holder_of_block(b);
  insert into public.unlock_requests (block_id, requester_id, holder_id, requested_minutes, kind)
  values (b.id, p_user, v_holder, p_minutes, 'time') returning * into r;

  perform public._event(p_user, b.id, 'unlock_requested', jsonb_build_object('minutes', p_minutes, 'source', p_source));
  perform public._notify(
    v_holder,
    public._name(p_user) || ' is asking for time',
    case when p_minutes is null then 'They want to be unlocked.'
         else 'They are asking for ' || public._fmt_minutes(p_minutes) || '.' end,
    'UNLOCK_REQUEST',
    jsonb_build_object('request_id', r.id, 'requester_id', p_user, 'requested_minutes', p_minutes)
  );
  return r;
end $$;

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
    if p_minutes is null or p_minutes < 5 or p_minutes > 1440 then
      raise exception 'minutes must be between 5 and 1440';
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
