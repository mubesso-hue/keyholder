-- 0022: the demo code no longer gives Keyholder Plus by itself.
--
-- Locking needs a keyholder, and App Review has one phone: the demo code is
-- its only way to a keyholder. When that code also gave 30 days of Plus, the
-- reviewer never met the paywall, and Apple has to find the in-app
-- purchases. Now the code only pairs with the demo keyholder; Lock shows the
-- paywall and the reviewer buys in Apple's sandbox, as anyone would.
--
-- app_settings 'demo_gives_plus' = true brings the 30 free days back, should
-- a review need it. A leaked demo code no longer gives anything away.

create or replace function public.accept_invite(p_code text)
returns setof public.keys language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); v public.invites; k public.keys; v_code text := upper(trim(p_code));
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
