-- French pushes.
--
-- Notifications stay written in English. Each device now records the
-- language its app shows (en or fr), sent by register_device, and send-push
-- translates a notification for each device in French
-- (supabase/functions/_shared/push_i18n.ts). A device that has not reported
-- a language yet gets English, as before.

alter table public.devices
  add column if not exists lang text check (lang in ('en', 'fr'));

-- Same function with a third, optional argument. The old two-argument
-- version is dropped so the API has one register_device; app builds that do
-- not send p_lang still match it.
drop function if exists public.register_device(text, uuid);

create or replace function public.register_device(
  p_apns_token text default null,
  p_device_id uuid default null,
  p_lang text default null
)
returns public.devices language plpgsql security definer set search_path = public as $$
declare
  me uuid := public._require_user();
  d public.devices;
  v_lang text := case when p_lang in ('en', 'fr') then p_lang end;
begin
  if p_device_id is not null then
    update public.devices
       set apns_token = coalesce(p_apns_token, apns_token),
           lang = coalesce(v_lang, lang),
           updated_at = now()
     where id = p_device_id and user_id = me returning * into d;
    if d.id is not null then return d; end if;
  end if;
  insert into public.devices (user_id, apns_token, lang) values (me, p_apns_token, v_lang) returning * into d;
  return d;
end $$;

revoke execute on function public.register_device(text, uuid, text) from public, anon;
grant execute on function public.register_device(text, uuid, text) to authenticated;
