-- Websites a lock blocks. Which ones stays on the phone (Apple's website
-- filter holds the addresses); the server keeps a count, so the keyholder
-- sees "4 apps and 3 websites" and a request to unblock "2 websites".
--
-- request_app_change, update_block_apps and _fmt_opened gain website
-- arguments with defaults, so apps built before this keep working.

alter table public.blocks add column if not exists website_count int not null default 0;

-- "keep 2 more apps open", "unblock 1 app and 1 category",
-- "unblock 3 apps, 1 category and 2 websites",
-- "keep 1 more app open and unblock 2 websites". Matches AppChange.request.
create or replace function public._fmt_opened(p_mode text, p_apps int, p_categories int, p_websites int)
returns text language plpgsql immutable set search_path = public as $$
declare
  v_apps int := greatest(coalesce(p_apps, 0), 0);
  v_categories int := greatest(coalesce(p_categories, 0), 0);
  v_websites int := greatest(coalesce(p_websites, 0), 0);
  v_sites text := case when v_websites > 0
    then v_websites || ' ' || case when v_websites = 1 then 'website' else 'websites' end end;
  v_parts text[];
  v_keep text;
begin
  if p_mode = 'all_except' then
    if v_apps + v_categories > 0 then
      v_keep := 'keep ' || concat_ws(' and ',
        case when v_apps > 0 then v_apps || ' more ' || case when v_apps = 1 then 'app' else 'apps' end end,
        case when v_categories > 0 then v_categories || ' more ' || case when v_categories = 1 then 'category' else 'categories' end end)
        || ' open';
    end if;
    return concat_ws(' and ', v_keep, case when v_sites is not null then 'unblock ' || v_sites end);
  end if;
  v_parts := array_remove(array[
    case when v_apps > 0 then v_apps || ' ' || case when v_apps = 1 then 'app' else 'apps' end end,
    case when v_categories > 0 then v_categories || ' ' || case when v_categories = 1 then 'category' else 'categories' end end,
    v_sites], null);
  if cardinality(v_parts) > 2 then
    return 'unblock ' || array_to_string(v_parts[1:cardinality(v_parts) - 1], ', ') || ' and ' || v_parts[cardinality(v_parts)];
  end if;
  return 'unblock ' || array_to_string(v_parts, ' and ');
end $$;

-- The 3-argument form stays for anything that still calls it.
create or replace function public._fmt_opened(p_mode text, p_apps int, p_categories int)
returns text language sql immutable set search_path = public as $$
  select public._fmt_opened(p_mode, p_apps, p_categories, 0)
$$;

-- "apps", "websites" or "apps and websites", for the keyholder's push.
create or replace function public._change_noun(p_change jsonb, p_plural boolean)
returns text language sql immutable set search_path = public as $$
  select case
    when coalesce((p_change->>'opened_websites')::int, 0) = 0
      then case when p_plural then 'apps' else 'app' end
    when coalesce((p_change->>'opened_apps')::int, 0) + coalesce((p_change->>'opened_categories')::int, 0) = 0
      then case when p_plural then 'websites' else 'website' end
    else case when p_plural then 'apps and websites' else 'app and website' end
  end
$$;

-- As in 0005, plus websites to unblock and the website count after the change.
drop function if exists public.request_app_change(int, int, int, int, int);
create function public.request_app_change(
  p_opened_apps int,
  p_opened_categories int,
  p_app_count int,
  p_category_count int,
  p_allowed_count int,
  p_opened_websites int default 0,
  p_website_count int default null
)
returns public.unlock_requests language plpgsql security definer set search_path = public as $$
declare
  me uuid := public._require_user(); b public.blocks; r public.unlock_requests; v_holder uuid; v_what text;
  v_websites int := greatest(coalesce(p_opened_websites, 0), 0);
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  if coalesce(p_opened_apps, 0) + coalesce(p_opened_categories, 0) + v_websites <= 0 then
    raise exception 'nothing to open up';
  end if;

  update public.unlock_requests set status = 'cancelled', decided_at = now()
   where block_id = b.id and kind = 'apps' and status = 'pending';

  v_holder := public._holder_of_block(b);
  insert into public.unlock_requests (block_id, requester_id, holder_id, kind, change)
  values (b.id, me, v_holder, 'apps', jsonb_build_object(
    'mode', b.mode,
    'opened_apps', greatest(coalesce(p_opened_apps, 0), 0),
    'opened_categories', greatest(coalesce(p_opened_categories, 0), 0),
    'opened_websites', v_websites,
    'app_count', greatest(coalesce(p_app_count, 0), 0),
    'category_count', greatest(coalesce(p_category_count, 0), 0),
    'allowed_count', greatest(coalesce(p_allowed_count, 0), 0),
    'website_count', greatest(coalesce(p_website_count, b.website_count - v_websites), 0)))
  returning * into r;

  v_what := public._fmt_opened(b.mode, coalesce(p_opened_apps, 0), coalesce(p_opened_categories, 0), v_websites);
  perform public._event(me, b.id, 'app_change_requested', r.change);
  perform public._notify(v_holder,
    public._name(me) || ' wants to change their blocked ' || public._change_noun(r.change, true),
    'They are asking to ' || v_what || '.',
    'APP_CHANGE_REQUEST', jsonb_build_object('request_id', r.id, 'requester_id', me));
  return r;
end $$;

-- As in 0005, with the push naming websites when the request is about them.
create or replace function public.decide_app_change(p_request_id uuid, p_approve boolean)
returns public.unlock_requests language plpgsql security definer set search_path = public as $$
declare me uuid := public._require_user(); r public.unlock_requests; b public.blocks; v_now timestamptz := now();
begin
  select * into r from public.unlock_requests where id = p_request_id for update;
  if r.id is null then raise exception 'request not found'; end if;
  if r.holder_id <> me then raise exception 'not your key'; end if;
  if r.kind <> 'apps' then raise exception 'not an app change'; end if;
  if r.status <> 'pending' then raise exception 'request already decided'; end if;

  select * into b from public.blocks where id = r.block_id for update;
  if b.status <> 'active' then
    update public.unlock_requests set status = 'cancelled', decided_at = v_now where id = r.id;
    raise exception 'block already ended';
  end if;

  update public.unlock_requests
     set status = case when p_approve then 'approved'::public.request_status else 'denied'::public.request_status end,
         decided_at = v_now
   where id = r.id returning * into r;

  perform public._event(r.requester_id, b.id,
    case when p_approve then 'app_change_approved' else 'app_change_denied' end,
    jsonb_build_object('request_id', r.id));
  perform public._notify(r.requester_id,
    public._name(me) || case when p_approve then ' approved your ' else ' said no to your ' end
      || public._change_noun(r.change, false) || ' change',
    case when p_approve then 'Your ' || public._change_noun(r.change, true) || ' are updated.'
         else 'Your blocked ' || public._change_noun(r.change, true) || ' stay as they were.' end,
    'APP_CHANGE_DECIDED', jsonb_build_object('request_id', r.id, 'approved', p_approve));
  return r;
end $$;

-- As in 0018, plus the website count (null keeps it). More websites makes
-- the lock stricter, so it needs access like more apps does.
drop function if exists public.update_block_apps(int, int, int);
create function public.update_block_apps(
  p_app_count int,
  p_category_count int,
  p_allowed_count int,
  p_website_count int default null
)
returns public.blocks language plpgsql security definer set search_path = public as $$
declare
  me uuid := public._require_user(); b public.blocks;
  v_apps int := greatest(coalesce(p_app_count, 0), 0);
  v_categories int := greatest(coalesce(p_category_count, 0), 0);
  v_allowed int := greatest(coalesce(p_allowed_count, 0), 0);
  v_websites int;
begin
  select * into b from public.blocks where user_id = me and status = 'active' for update;
  if b.id is null then raise exception 'not locked'; end if;
  v_websites := greatest(coalesce(p_website_count, b.website_count), 0);
  if (b.mode = 'all_except' and v_allowed < b.allowed_count)
     or (b.mode <> 'all_except' and (v_apps > b.app_count or v_categories > b.category_count))
     or v_websites > b.website_count then
    perform public._require_access(me, 'subscription required to make your lock stricter');
  end if;
  update public.blocks
     set app_count = v_apps, category_count = v_categories, allowed_count = v_allowed,
         website_count = v_websites
   where id = b.id
   returning * into b;
  perform public._event(me, b.id, 'apps_changed', jsonb_build_object(
    'app_count', b.app_count, 'category_count', b.category_count, 'allowed_count', b.allowed_count,
    'website_count', b.website_count));
  return b;
end $$;

revoke execute on function
  public.request_app_change(int, int, int, int, int, int, int),
  public.update_block_apps(int, int, int, int),
  public._fmt_opened(text, int, int, int),
  public._change_noun(jsonb, boolean)
from public, anon;
grant execute on function
  public.request_app_change(int, int, int, int, int, int, int),
  public.update_block_apps(int, int, int, int)
to authenticated;
revoke execute on function public._fmt_opened(text, int, int, int), public._change_noun(jsonb, boolean)
from authenticated;
