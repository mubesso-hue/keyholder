-- 0027: two gaps in who counts as having Keyholder Plus.
--
-- 1. A renewal can reach us a little after the old period ends (1 min 46 s on
--    23 Dec 2026). cron_tick runs every minute, so a paying person was told
--    "Keyholder Plus has ended", and so was their keyholder. A subscription
--    that is set to renew now counts for 3 more hours, long enough for every
--    webhook retry. News that it really ended (EXPIRATION, a refund, a
--    payment problem, renewal turned off) still counts at once.
--
-- 2. Purchases in Apple's sandbox are free, and TestFlight buys there. They
--    counted like real ones, for good: a "bought" lifetime in TestFlight was
--    Keyholder Plus forever, in the App Store version too. They now count for
--    14 days from the account's first one, enough to test. App Review keeps
--    working after that: an account whose key the demo keyholder holds is not
--    limited. Friends who should have it free get an access_grants row.
--
-- Also: signed-in people lose the table privileges to write grants, settings,
-- locks and keys. Row level security already refused them; this is a second lock.

-- When this account first showed a sandbox purchase. Kept if a real one follows.
alter table public.entitlements add column if not exists sandbox_since timestamptz;
update public.entitlements set sandbox_since = now() where environment = 'sandbox' and sandbox_since is null;

create or replace function public._note_sandbox()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.environment = 'sandbox' and new.sandbox_since is null then new.sandbox_since := now(); end if;
  return new;
end $$;
drop trigger if exists entitlements_note_sandbox on public.entitlements;
create trigger entitlements_note_sandbox before insert or update on public.entitlements
  for each row execute function public._note_sandbox();

-- Whether an entitlement gives Keyholder Plus right now. The one place that decides.
create or replace function public._plus_live(e public.entitlements, p_now timestamptz)
returns boolean language sql stable set search_path = public as $$
  select coalesce(
    e.status in ('trial', 'active', 'billing_issue')
    and (e.expires_at is null or e.expires_at > p_now
         or (e.source = 'subscription' and e.status <> 'billing_issue' and e.will_renew
             and e.expires_at > p_now - interval '3 hours'))
    and (e.environment is distinct from 'sandbox'
         or e.sandbox_since > p_now - interval '14 days'
         or exists (select 1 from public.keys k
                     where k.locked_id = e.user_id and k.status = 'active' and k.holder_id = public._demo_holder())),
    false)
$$;

create or replace function public._plus_active(p_user uuid, p_now timestamptz default now())
returns boolean language sql stable set search_path = public as $$
  select exists (select 1 from public.entitlements e where e.user_id = p_user and public._plus_live(e, p_now))
$$;

-- As in 0018, with _plus_live deciding.
create or replace function public._access_state(p_user uuid, p_now timestamptz default now())
returns jsonb language plpgsql stable set search_path = public as $$
declare
  e public.entitlements; g public.access_grants;
  v_enforced boolean := public._billing_enforced();
  v_plus boolean; v_grant boolean; v_show_plus boolean;
begin
  select * into e from public.entitlements where user_id = p_user;
  select * into g from public.access_grants where user_id = p_user and (until is null or until > p_now);
  v_plus := e.user_id is not null and public._plus_live(e, p_now);
  v_grant := g.user_id is not null;
  -- A live entitlement wins over a grant; an ended one only shows without a grant.
  v_show_plus := v_plus or (e.user_id is not null and not v_grant);
  return jsonb_build_object(
    'enforced', v_enforced,
    'has_access', not v_enforced or v_plus or v_grant,
    'active', v_plus or v_grant,
    'source', case when v_plus and e.source = 'promotional' then 'grant'
                   when v_plus then e.source
                   when v_grant then 'grant'
                   else 'none' end,
    'status', case when v_show_plus then e.status end,
    'product_id', case when v_show_plus then e.product_id end,
    'expires_at', case when v_show_plus then e.expires_at else g.until end,
    'will_renew', v_plus and e.will_renew,
    'management_url', e.management_url,
    'kind', case when v_plus and e.status = 'trial' then 'trial'
                 when v_plus and e.status = 'billing_issue' then 'grace'
                 when v_plus and e.source = 'promotional' then 'grant'
                 when v_plus then 'active'
                 when v_grant then 'grant'
                 when e.user_id is not null then 'ended'
                 else 'none' end,
    'auto_renew', v_plus and e.will_renew
  );
end $$;

revoke execute on function public._plus_live(public.entitlements, timestamptz), public._note_sandbox()
  from public, anon, authenticated;

revoke insert, update, delete, truncate on
  public.access_grants, public.app_settings, public.blocks, public.keys
  from anon, authenticated;
