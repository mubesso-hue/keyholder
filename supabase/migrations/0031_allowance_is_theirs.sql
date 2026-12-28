-- 0031: a keyholder can't change the locked person's daily allowance.
--
-- They answer a request for more (decide_allowance), and can give time. The
-- locked person lowers it or turns it off alone, and asks to have more or to
-- have it back.
--
-- Builds up to 41 still have a Change button that calls these. They stay, and
-- only refuse, so that those builds show a sentence instead of a lookup error.

create or replace function public.holder_set_allowance_days(p_locked_id uuid, p_days int[])
returns public.blocks language plpgsql security definer set search_path = public as $$
begin
  perform public._require_user();
  raise exception 'only they can change their allowance. You can give them time instead';
end $$;

create or replace function public.holder_set_allowance(p_locked_id uuid, p_minutes int)
returns public.blocks language plpgsql security definer set search_path = public as $$
begin
  perform public._require_user();
  raise exception 'only they can change their allowance. You can give them time instead';
end $$;
