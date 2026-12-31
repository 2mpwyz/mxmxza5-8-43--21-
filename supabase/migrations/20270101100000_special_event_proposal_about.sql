alter table public.special_event_plans add column if not exists about text;

drop function if exists public.submit_special_event_proposal_for_tenant(uuid,uuid,uuid,text,text,text,timestamptz,timestamptz,text,uuid,integer,text,text,text,text,boolean,text,numeric,boolean);

create or replace function public.submit_special_event_proposal_for_tenant(
  target_organization_id uuid,
  target_user_id uuid,
  target_plan_id uuid,
  proposal_title text,
  proposal_description text,
  proposal_category text,
  proposal_starts_at timestamptz,
  proposal_ends_at timestamptz,
  proposal_timezone text,
  proposal_facility_id uuid,
  proposal_expected_guests integer,
  proposal_contact_name text,
  proposal_contact_email text,
  proposal_contact_phone text,
  proposal_image_url text,
  proposal_is_private boolean,
  proposal_entry_type text,
  proposal_entry_fee numeric,
  proposal_share_manager_operations boolean,
  proposal_about text default null
)
returns uuid language plpgsql security definer set search_path = pg_catalog, public
as $$
declare
  result_plan_id uuid;
  facility_name text;
  timezone_name text := coalesce(nullif(trim(proposal_timezone), ''), 'Africa/Kampala');
  manager_user_id uuid;
begin
  if target_organization_id is null or target_user_id is null or not exists (
    select 1 from public.hotel_tenant_settings settings
     where settings.organization_id = target_organization_id and settings.is_active
  ) then raise exception 'Hotel domain is not configured'; end if;
  if proposal_entry_type not in ('free', 'paid') or proposal_entry_fee is null
     or (proposal_entry_type = 'free' and proposal_entry_fee <> 0)
     or (proposal_entry_type = 'paid' and proposal_entry_fee <= 0) then
    raise exception 'Choose free entry or enter a positive paid entry fee';
  end if;
  if nullif(trim(proposal_title), '') is null or nullif(trim(proposal_category), '') is null
     or proposal_starts_at is null or proposal_ends_at <= proposal_starts_at
     or proposal_starts_at <= now() or proposal_expected_guests is null or proposal_expected_guests < 1
     or nullif(trim(proposal_contact_name), '') is null
     or nullif(trim(proposal_contact_email), '') is null then
    raise exception 'Complete the required event and contact details';
  end if;
  select name into facility_name from public.special_event_facilities
   where id = proposal_facility_id and is_active;
  if facility_name is null then raise exception 'Choose an available hotel facility'; end if;

  perform set_config('app.hotel_organization_id', target_organization_id::text, true);
  perform set_config('request.jwt.claim.sub', target_user_id::text, true);

  if target_plan_id is null then
    insert into public.special_event_plans (
      user_id, organization_id, title, event_date, starts_at, ends_at, timezone, location, facility_id,
      expected_guests, description, category, image_url, is_private, contact_name, contact_email,
      contact_phone, share_manager_operations, entry_type, entry_fee, entry_currency, status, about
    ) values (
      target_user_id, target_organization_id, trim(proposal_title),
      (proposal_starts_at at time zone timezone_name)::date, proposal_starts_at, proposal_ends_at,
      timezone_name, facility_name, proposal_facility_id, proposal_expected_guests,
      nullif(trim(proposal_description), ''), trim(proposal_category), nullif(trim(proposal_image_url), ''),
      coalesce(proposal_is_private, false), trim(proposal_contact_name), lower(trim(proposal_contact_email)),
      nullif(trim(proposal_contact_phone), ''), coalesce(proposal_share_manager_operations, false),
      proposal_entry_type, proposal_entry_fee, 'UGX', 'submitted', nullif(trim(proposal_about), '')
    ) returning id into result_plan_id;
  else
    update public.special_event_plans set
      title = trim(proposal_title),
      event_date = (proposal_starts_at at time zone timezone_name)::date,
      starts_at = proposal_starts_at, ends_at = proposal_ends_at, timezone = timezone_name,
      location = facility_name, facility_id = proposal_facility_id,
      expected_guests = proposal_expected_guests, description = nullif(trim(proposal_description), ''),
      about = nullif(trim(proposal_about), ''),
      category = trim(proposal_category), image_url = nullif(trim(proposal_image_url), ''),
      is_private = coalesce(proposal_is_private, false), contact_name = trim(proposal_contact_name),
      contact_email = lower(trim(proposal_contact_email)), contact_phone = nullif(trim(proposal_contact_phone), ''),
      share_manager_operations = coalesce(proposal_share_manager_operations, false),
      entry_type = proposal_entry_type, entry_fee = proposal_entry_fee, entry_currency = 'UGX',
      manager_note = null, reviewed_by = null, reviewed_at = null, status = 'submitted', updated_at = now()
     where id = target_plan_id and user_id = target_user_id
       and organization_id = target_organization_id and status = 'submitted'
     returning id into result_plan_id;
    if result_plan_id is null then raise exception 'This event proposal can no longer be edited'; end if;
  end if;

  for manager_user_id in
    select distinct membership.user_id from public.books_memberships membership
     where membership.organization_id = target_organization_id
       and membership.role in ('owner', 'admin', 'manager')
  loop
    insert into public.notifications (user_id, event_proposal_id, type, message)
    values (manager_user_id, result_plan_id, 'event_proposal_submitted',
      'A new event proposal, “' || trim(proposal_title) || '”, is ready for review.');
  end loop;
  return result_plan_id;
end;
$$;
revoke all on function public.submit_special_event_proposal_for_tenant(uuid,uuid,uuid,text,text,text,timestamptz,timestamptz,text,uuid,integer,text,text,text,text,boolean,text,numeric,boolean,text) from public, anon, authenticated;
grant execute on function public.submit_special_event_proposal_for_tenant(uuid,uuid,uuid,text,text,text,timestamptz,timestamptz,text,uuid,integer,text,text,text,text,boolean,text,numeric,boolean,text) to service_role;

create or replace function public.copy_special_event_about_from_plan()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  if new.about is null and new.source_plan_id is not null then
    new.about := (select plans.about from public.special_event_plans plans where plans.id = new.source_plan_id);
  end if;
  return new;
end;
$$;

revoke all on function public.copy_special_event_about_from_plan() from public, anon, authenticated;
drop trigger if exists special_events_copy_about_from_plan on public.special_events;
create trigger special_events_copy_about_from_plan
before insert on public.special_events
for each row execute function public.copy_special_event_about_from_plan();
