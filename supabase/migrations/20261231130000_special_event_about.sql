alter table public.special_events add column if not exists about text;

create or replace function public.get_special_event_by_share_token(target_share_token uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'id', e.id, 'title', e.title, 'description', e.description, 'about', e.about, 'category', e.category,
    'starts_at', e.starts_at, 'ends_at', e.ends_at, 'timezone', e.timezone, 'location', e.location,
    'facility_id', e.facility_id, 'is_private', e.is_private, 'source_plan_id', e.source_plan_id,
    'share_token', e.share_token, 'price', e.price, 'currency', e.currency, 'capacity', e.capacity,
    'ticket_type_capacity', e.ticket_type_capacity, 'max_tickets_per_order', e.max_tickets_per_order,
    'default_ticket_type_id', e.default_ticket_type_id, 'attendees_count', e.attendees_count,
    'featured', e.featured, 'rating', e.rating, 'host_name', e.host_name, 'image_url', e.image_url,
    'status', e.status, 'organizer_id', e.organizer_id, 'created_by', e.created_by,
    'created_at', e.created_at, 'updated_at', e.updated_at
  )
  from public.special_events e
  where e.share_token = target_share_token
    and e.is_private = false
    and e.status in ('draft', 'published')
    and e.starts_at > now();
$$;

create or replace function public.get_special_event_invitation_by_token(target_token uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'id', i.id,
    'event_id', i.event_id,
    'invitee_email', i.invitee_email,
    'invitation_status', i.status,
    'event', jsonb_build_object(
      'id', e.id, 'title', e.title, 'description', e.description, 'about', e.about, 'category', e.category,
      'starts_at', e.starts_at, 'ends_at', e.ends_at, 'timezone', e.timezone, 'location', e.location,
      'facility_id', e.facility_id, 'is_private', e.is_private, 'source_plan_id', e.source_plan_id,
      'share_token', e.share_token, 'price', e.price, 'currency', e.currency, 'capacity', e.capacity,
      'ticket_type_capacity', e.ticket_type_capacity, 'max_tickets_per_order', e.max_tickets_per_order,
      'default_ticket_type_id', e.default_ticket_type_id, 'attendees_count', e.attendees_count,
      'featured', e.featured, 'rating', e.rating, 'host_name', e.host_name, 'image_url', e.image_url,
      'status', e.status, 'organizer_id', e.organizer_id, 'created_by', e.created_by,
      'created_at', e.created_at, 'updated_at', e.updated_at
    )
  )
  from public.special_event_invitations i
  join public.special_event_plans p on p.id = i.event_plan_id
  join public.special_events e on e.id = i.event_id
  where i.token = target_token
    and i.status in ('pending', 'accepted')
    and p.status = 'scheduled'
    and e.is_private = true
    and e.status = 'draft'
    and e.starts_at > now();
$$;

create or replace function public.get_special_event_invitation_by_id(target_invitation_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  result jsonb;
begin
  select jsonb_build_object(
    'id', i.id,
    'event_id', i.event_id,
    'invitee_email', i.invitee_email,
    'invitation_status', i.status,
    'event', jsonb_build_object(
      'id', e.id, 'title', e.title, 'description', e.description, 'about', e.about, 'category', e.category,
      'starts_at', e.starts_at, 'ends_at', e.ends_at, 'timezone', e.timezone, 'location', e.location,
      'facility_id', e.facility_id, 'is_private', e.is_private, 'source_plan_id', e.source_plan_id,
      'share_token', e.share_token, 'price', e.price, 'currency', e.currency, 'capacity', e.capacity,
      'ticket_type_capacity', e.ticket_type_capacity, 'max_tickets_per_order', e.max_tickets_per_order,
      'default_ticket_type_id', e.default_ticket_type_id, 'attendees_count', e.attendees_count,
      'featured', e.featured, 'rating', e.rating, 'host_name', e.host_name, 'image_url', e.image_url,
      'status', e.status, 'organizer_id', e.organizer_id, 'created_by', e.created_by,
      'created_at', e.created_at, 'updated_at', e.updated_at
    )
  ) into result
  from public.special_event_invitations i
  join public.special_event_plans p on p.id = i.event_plan_id
  join public.special_events e on e.id = i.event_id
  where i.id = target_invitation_id
    and (i.invitee_user_id = auth.uid()
      or lower(i.invitee_email) = lower(coalesce(auth.jwt() ->> 'email', '')))
    and i.status in ('pending', 'accepted')
    and p.status = 'scheduled'
    and e.is_private = true
    and e.status = 'draft'
    and e.starts_at > now();
  return result;
end;
$$;

create or replace function public.get_my_special_event_invitations()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', i.id,
    'event_id', i.event_id,
    'invitee_email', i.invitee_email,
    'invitation_status', i.status,
    'event', jsonb_build_object(
      'id', e.id, 'title', e.title, 'description', e.description, 'about', e.about, 'category', e.category,
      'starts_at', e.starts_at, 'ends_at', e.ends_at, 'timezone', e.timezone, 'location', e.location,
      'facility_id', e.facility_id, 'is_private', e.is_private, 'source_plan_id', e.source_plan_id,
      'share_token', e.share_token, 'price', e.price, 'currency', e.currency, 'capacity', e.capacity,
      'ticket_type_capacity', e.ticket_type_capacity, 'max_tickets_per_order', e.max_tickets_per_order,
      'default_ticket_type_id', e.default_ticket_type_id, 'attendees_count', e.attendees_count,
      'featured', e.featured, 'rating', e.rating, 'host_name', e.host_name, 'image_url', e.image_url,
      'status', e.status, 'organizer_id', e.organizer_id, 'created_by', e.created_by,
      'created_at', e.created_at, 'updated_at', e.updated_at
    )
  ) order by i.created_at desc), '[]'::jsonb)
  from public.special_event_invitations i
  join public.special_event_plans p on p.id = i.event_plan_id
  join public.special_events e on e.id = i.event_id
  where auth.uid() is not null
    and (i.invitee_user_id = auth.uid()
      or lower(i.invitee_email) = lower(coalesce(auth.jwt() ->> 'email', '')))
    and i.status in ('pending', 'accepted')
    and p.status = 'scheduled'
    and e.is_private = true
    and e.status = 'draft'
    and e.starts_at > now();
$$;
