create table if not exists public.special_event_plan_changes (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.special_event_plans(id) on delete cascade,
  organization_id uuid not null references public.books_organizations(id) on delete restrict,
  proposed_by uuid not null references auth.users(id) on delete restrict,
  changes jsonb not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'auto_applied', 'declined', 'failed')),
  apply_at timestamptz not null,
  review_note text,
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists special_event_plan_changes_one_pending_idx
  on public.special_event_plan_changes (plan_id) where status = 'pending';
create index if not exists special_event_plan_changes_due_idx
  on public.special_event_plan_changes (apply_at) where status = 'pending';

alter table public.special_event_plan_changes enable row level security;
revoke all on public.special_event_plan_changes from public, anon, authenticated;
grant select on public.special_event_plan_changes to authenticated;

drop policy if exists special_event_plan_changes_proposer_read on public.special_event_plan_changes;
create policy special_event_plan_changes_proposer_read on public.special_event_plan_changes
  for select to authenticated using (proposed_by = auth.uid());

drop policy if exists special_event_plan_changes_manager_read on public.special_event_plan_changes;
create policy special_event_plan_changes_manager_read on public.special_event_plan_changes
  for select to authenticated using (exists (
    select 1 from public.books_memberships membership
     where membership.organization_id = special_event_plan_changes.organization_id
       and membership.user_id = auth.uid()
       and membership.role in ('owner', 'admin', 'manager')
  ));

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'special_event_plan_changes'
     ) then
    alter publication supabase_realtime add table public.special_event_plan_changes;
  end if;
end $$;

drop trigger if exists special_event_about_creator_only on public.special_events;
drop function if exists public.restrict_special_event_about_to_creator();

alter table public.notifications drop constraint if exists notifications_type_check;
alter table public.notifications
  add constraint notifications_type_check
  check (type in (
    'complaint_filed', 'complaint_acknowledged', 'task_created', 'task_updated',
    'task_assigned', 'task_accepted', 'task_declined', 'task_proposed',
    'proposal_accepted', 'proposal_declined', 'proposal_updated', 'todo_created',
    'task_message', 'report_submitted', 'evidence_approved', 'issue_raised', 'issue_resolved',
    'task_flagged', 'task_approval_ready',
    'event_proposal_submitted', 'event_proposal_updated', 'event_proposal_scheduled',
    'event_proposal_declined', 'event_published',
    'event_invitation_received', 'event_invitation_responded',
    'event_change_submitted', 'event_change_approved', 'event_change_declined',
    'event_change_applied', 'event_change_failed',
    'personal_purchase_recorded', 'hotel_purchase_recorded',
    'personal_purchase_refunded', 'hotel_loyalty_activity', 'menu_item_available'
  ));

drop policy if exists notifications_event_proposal_insert_rpc_only on public.notifications;
create policy notifications_event_proposal_insert_rpc_only
  on public.notifications as restrictive for insert to public
  with check (type not in (
    'event_proposal_submitted', 'event_proposal_updated', 'event_proposal_scheduled',
    'event_proposal_declined', 'event_published',
    'event_invitation_received', 'event_invitation_responded',
    'event_change_submitted', 'event_change_approved', 'event_change_declined',
    'event_change_applied', 'event_change_failed'
  ));

create or replace function public.protect_event_proposal_notifications()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if (old.type in (
        'event_proposal_submitted', 'event_proposal_updated', 'event_proposal_scheduled',
        'event_proposal_declined', 'event_published',
        'event_invitation_received', 'event_invitation_responded',
        'event_change_submitted', 'event_change_approved', 'event_change_declined',
        'event_change_applied', 'event_change_failed'
      ) or new.type in (
        'event_proposal_submitted', 'event_proposal_updated', 'event_proposal_scheduled',
        'event_proposal_declined', 'event_published',
        'event_invitation_received', 'event_invitation_responded',
        'event_change_submitted', 'event_change_approved', 'event_change_declined',
        'event_change_applied', 'event_change_failed'
      ))
     and (to_jsonb(new) - 'is_read') is distinct from (to_jsonb(old) - 'is_read')
     and not (
       (to_jsonb(new) - 'is_read' - 'message') = (to_jsonb(old) - 'is_read' - 'message')
       and old.message like '%Browse Events%'
       and new.message = replace(old.message, 'Browse Events', 'Hotel Events')
     ) then
    raise exception 'Event notifications are immutable';
  end if;
  return new;
end;
$$;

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
  notification_type text;
  notification_message text;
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

  if target_plan_id is not null and exists (
    select 1 from public.special_event_plans plans
     where plans.id = target_plan_id and plans.user_id = target_user_id
       and plans.organization_id = target_organization_id and plans.status = 'scheduled'
  ) then
    insert into public.special_event_plan_changes (plan_id, organization_id, proposed_by, changes, apply_at)
    values (target_plan_id, target_organization_id, target_user_id, jsonb_build_object(
      'title', trim(proposal_title),
      'description', nullif(trim(proposal_description), ''),
      'about', nullif(trim(proposal_about), ''),
      'category', trim(proposal_category),
      'starts_at', proposal_starts_at,
      'ends_at', proposal_ends_at,
      'timezone', timezone_name,
      'location', facility_name,
      'facility_id', proposal_facility_id,
      'expected_guests', proposal_expected_guests,
      'image_url', nullif(trim(proposal_image_url), ''),
      'is_private', coalesce(proposal_is_private, false),
      'contact_name', trim(proposal_contact_name),
      'contact_email', lower(trim(proposal_contact_email)),
      'contact_phone', nullif(trim(proposal_contact_phone), ''),
      'share_manager_operations', coalesce(proposal_share_manager_operations, false),
      'entry_type', proposal_entry_type,
      'entry_fee', proposal_entry_fee
    ), now() + interval '24 hours')
    on conflict (plan_id) where status = 'pending' do update set
      changes = excluded.changes,
      apply_at = excluded.apply_at,
      proposed_by = excluded.proposed_by,
      updated_at = now();
    result_plan_id := target_plan_id;
    notification_type := 'event_change_submitted';
    notification_message := 'A change to the approved event “' || trim(proposal_title) || '” is ready for review. It takes effect automatically after 24 hours unless the hotel team responds.';
  elsif target_plan_id is null then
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
    notification_type := 'event_proposal_submitted';
    notification_message := 'A new event proposal, “' || trim(proposal_title) || '”, is ready for review.';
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
    notification_type := 'event_proposal_submitted';
    notification_message := 'A new event proposal, “' || trim(proposal_title) || '”, is ready for review.';
  end if;

  for manager_user_id in
    select distinct membership.user_id from public.books_memberships membership
     where membership.organization_id = target_organization_id
       and membership.role in ('owner', 'admin', 'manager')
  loop
    insert into public.notifications (user_id, event_proposal_id, type, message)
    values (manager_user_id, result_plan_id, notification_type, notification_message);
  end loop;
  return result_plan_id;
end;
$$;

create or replace function public.apply_special_event_plan_change(target_change_id uuid)
returns void language plpgsql security definer set search_path = pg_catalog, public
as $$
declare
  v_change public.special_event_plan_changes%rowtype;
  v_plan public.special_event_plans%rowtype;
  v_changes jsonb;
  v_starts_at timestamptz;
  v_ends_at timestamptz;
  v_timezone text;
  v_facility_id uuid;
begin
  select * into v_change from public.special_event_plan_changes where id = target_change_id for update;
  select * into v_plan from public.special_event_plans where id = v_change.plan_id for update;
  v_changes := v_change.changes;
  v_starts_at := (v_changes->>'starts_at')::timestamptz;
  v_ends_at := (v_changes->>'ends_at')::timestamptz;
  v_timezone := v_changes->>'timezone';
  v_facility_id := (v_changes->>'facility_id')::uuid;
  if v_starts_at <= now() then raise exception 'The proposed event time has already passed'; end if;
  if not exists (select 1 from public.special_event_facilities where id = v_facility_id and is_active) then
    raise exception 'The proposed hotel facility is no longer available';
  end if;

  update public.special_event_plans set
    title = v_changes->>'title', description = v_changes->>'description', about = v_changes->>'about',
    category = v_changes->>'category', event_date = (v_starts_at at time zone v_timezone)::date,
    starts_at = v_starts_at, ends_at = v_ends_at, timezone = v_timezone,
    location = v_changes->>'location', facility_id = v_facility_id,
    expected_guests = (v_changes->>'expected_guests')::integer, image_url = v_changes->>'image_url',
    is_private = (v_changes->>'is_private')::boolean, contact_name = v_changes->>'contact_name',
    contact_email = v_changes->>'contact_email', contact_phone = v_changes->>'contact_phone',
    share_manager_operations = (v_changes->>'share_manager_operations')::boolean,
    entry_type = v_changes->>'entry_type', entry_fee = (v_changes->>'entry_fee')::numeric,
    updated_at = now()
  where id = v_plan.id;

  if v_plan.special_event_id is not null then
    update public.special_events set
      title = v_changes->>'title', description = v_changes->>'description', about = v_changes->>'about',
      category = v_changes->>'category', starts_at = v_starts_at, ends_at = v_ends_at, timezone = v_timezone,
      location = v_changes->>'location', facility_id = v_facility_id,
      price = (v_changes->>'entry_fee')::numeric, capacity = (v_changes->>'expected_guests')::integer,
      host_name = v_changes->>'contact_name', image_url = v_changes->>'image_url',
      is_private = (v_changes->>'is_private')::boolean, updated_at = now()
    where id = v_plan.special_event_id;
  end if;
end;
$$;

revoke all on function public.apply_special_event_plan_change(uuid) from public, anon, authenticated;

create or replace function public.review_special_event_plan_change_for_tenant(
  target_organization_id uuid, target_user_id uuid, target_change_id uuid, review_action text, review_message text default null
)
returns void language plpgsql security definer set search_path = pg_catalog, public
as $$
declare
  v_change public.special_event_plan_changes%rowtype;
begin
  if not exists (
    select 1 from public.books_memberships membership
     where membership.organization_id = target_organization_id and membership.user_id = target_user_id
       and membership.role in ('owner', 'admin', 'manager')
  ) then raise exception 'You cannot manage this hotel event proposal'; end if;

  select * into v_change from public.special_event_plan_changes
   where id = target_change_id and organization_id = target_organization_id and status = 'pending'
   for update;
  if not found then raise exception 'This event change is not awaiting review'; end if;

  if review_action = 'decline' then
    update public.special_event_plan_changes set status = 'declined',
      review_note = nullif(trim(review_message), ''), reviewed_by = target_user_id, reviewed_at = now(), updated_at = now()
    where id = v_change.id;
    insert into public.notifications (user_id, event_proposal_id, type, message)
    values (v_change.proposed_by, v_change.plan_id, 'event_change_declined',
      'The hotel team declined your change to “' || (v_change.changes->>'title') || '”.' ||
      case when nullif(trim(review_message), '') is null then '' else ' ' || trim(review_message) end);
    return;
  elsif review_action <> 'approve' then
    raise exception 'The review action is invalid';
  end if;

  perform public.apply_special_event_plan_change(v_change.id);
  update public.special_event_plan_changes set status = 'approved',
    review_note = nullif(trim(review_message), ''), reviewed_by = target_user_id, reviewed_at = now(), updated_at = now()
  where id = v_change.id;
  insert into public.notifications (user_id, event_proposal_id, type, message)
  values (v_change.proposed_by, v_change.plan_id, 'event_change_approved',
    'The hotel team approved your change to “' || (v_change.changes->>'title') || '”. It is now live.');
end;
$$;
revoke all on function public.review_special_event_plan_change_for_tenant(uuid,uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function public.review_special_event_plan_change_for_tenant(uuid,uuid,uuid,text,text) to service_role;

create or replace function public.apply_due_special_event_plan_changes()
returns void language plpgsql security definer set search_path = pg_catalog, public
as $$
declare
  v_change public.special_event_plan_changes%rowtype;
  v_title text;
begin
  for v_change in
    select * from public.special_event_plan_changes
     where status = 'pending' and apply_at <= now()
     order by apply_at
     for update skip locked
  loop
    v_title := v_change.changes->>'title';
    begin
      perform public.apply_special_event_plan_change(v_change.id);
      update public.special_event_plan_changes set status = 'auto_applied', updated_at = now() where id = v_change.id;
      insert into public.notifications (user_id, event_proposal_id, type, message)
      values (v_change.proposed_by, v_change.plan_id, 'event_change_applied',
        'Your change to “' || v_title || '” took effect after 24 hours with no response from the hotel team.');
      insert into public.notifications (user_id, event_proposal_id, type, message)
      select distinct membership.user_id, v_change.plan_id, 'event_change_applied',
        'The change to “' || v_title || '” took effect automatically after 24 hours with no response.'
      from public.books_memberships membership
      where membership.organization_id = v_change.organization_id
        and membership.role in ('owner', 'admin', 'manager');
    exception when others then
      update public.special_event_plan_changes set status = 'failed', review_note = sqlerrm, updated_at = now() where id = v_change.id;
      insert into public.notifications (user_id, event_proposal_id, type, message)
      values (v_change.proposed_by, v_change.plan_id, 'event_change_failed',
        'Your change to “' || v_title || '” could not be applied: ' || sqlerrm);
      insert into public.notifications (user_id, event_proposal_id, type, message)
      select distinct membership.user_id, v_change.plan_id, 'event_change_failed',
        'A proposer change to “' || v_title || '” could not be applied automatically: ' || sqlerrm
      from public.books_memberships membership
      where membership.organization_id = v_change.organization_id
        and membership.role in ('owner', 'admin', 'manager');
    end;
  end loop;
end;
$$;
revoke all on function public.apply_due_special_event_plan_changes() from public, anon, authenticated;

select cron.unschedule(jobid)
from cron.job
where jobname = 'special-event-plan-changes-auto-apply';

select cron.schedule(
  'special-event-plan-changes-auto-apply',
  '*/10 * * * *',
  $$select public.apply_due_special_event_plan_changes();$$
);
