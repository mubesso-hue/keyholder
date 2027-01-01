-- 0030: an emergency unlock that is cancelled doesn't undo a key handed back.
--
-- A keyholder who wants to stop can't be refused (0028), and is free after 7
-- days at the latest (0029). But starting an emergency unlock cancelled their
-- switch, and cancelling the unlock didn't bring it back: the locked person
-- could keep them for as long as they liked, and the keyholder wasn't told.
--
-- Now it comes back when the unlock is cancelled (or Keyholder Plus returns
-- during its wait), with the deadline it had: no more time, or starting an
-- unlock again and again would put the end off. If the deadline passed
-- meanwhile, the next tick lets go of the key, as in 0029.
-- A switch the locked person asked for still ends with an emergency unlock.

-- As in 0028, plus the last branch.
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
  elsif new.status = 'active' and old.break_glass_ends_at is not null and new.break_glass_ends_at is null then
    -- Only the unlock can have cancelled it: the locked person can't, and the
    -- key is still theirs to hand back.
    update public.key_switches w set status = 'approved', closed_at = null
     where w.key_id = new.key_id and w.asked_by = 'holder' and w.status = 'cancelled'
       and w.closed_at >= old.break_glass_started_at
       and exists (select 1 from public.keys k where k.id = w.key_id and k.status = 'active');
  end if;
  return null;
end $$;
