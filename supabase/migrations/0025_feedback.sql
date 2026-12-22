-- Feedback: "Report a bug or suggest an idea" in Settings.
--
-- * One row per message: a bug or an idea, the text, and what helps find a
--   bug (app version, iOS version, iPhone model, the app's language).
-- * Only send_feedback() writes it, and nobody reads it through the API: the
--   publisher reads the table in the dashboard.
-- * It goes with the account (on delete cascade) and is in export_my_data().
-- * At most 20 messages a day per person.

create table if not exists public.feedback (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references public.profiles (id) on delete cascade,
  kind        text not null check (kind in ('bug', 'idea')),
  message     text not null check (char_length(message) between 1 and 4000),
  app_version text,
  os_version  text,
  device      text,
  lang        text,
  created_at  timestamptz not null default now()
);

create index if not exists feedback_user_created on public.feedback (user_id, created_at desc);

-- No policies: the API can neither read nor write the table itself.
alter table public.feedback enable row level security;
revoke all on public.feedback from anon, authenticated;

create or replace function public.send_feedback(p_kind text, p_message text,
                                                p_app_version text default null, p_os_version text default null,
                                                p_device text default null, p_lang text default null)
returns void language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); v_message text := btrim(coalesce(p_message, ''));
begin
  if p_kind is null or p_kind not in ('bug', 'idea') then raise exception 'unknown kind'; end if;
  if v_message = '' then raise exception 'empty message'; end if;
  if char_length(v_message) > 4000 then raise exception 'message too long'; end if;
  if (select count(*) from public.feedback
       where user_id = me and created_at > now() - interval '1 day') >= 20 then
    raise exception 'too many messages today';
  end if;
  insert into public.feedback (user_id, kind, message, app_version, os_version, device, lang)
  values (me, p_kind, v_message, left(p_app_version, 40), left(p_os_version, 40),
          left(p_device, 60), left(p_lang, 10));
end $$;

revoke execute on function public.send_feedback(text, text, text, text, text, text) from public, anon;
grant execute on function public.send_feedback(text, text, text, text, text, text) to authenticated;

-- A copy of your data includes what you sent (as in 0018, plus feedback).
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
    'feedback', (select coalesce(jsonb_agg(to_jsonb(f) - 'user_id' order by f.created_at), '[]'::jsonb)
                   from public.feedback f where f.user_id = me)
  );
end $$;
