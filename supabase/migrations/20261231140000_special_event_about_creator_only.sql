create or replace function public.restrict_special_event_about_to_creator()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  if new.about is distinct from old.about
     and auth.uid() is not null
     and auth.uid() is distinct from old.created_by then
    raise exception 'Only the event creator can change the about section';
  end if;
  return new;
end;
$$;

revoke all on function public.restrict_special_event_about_to_creator() from public, anon, authenticated;
drop trigger if exists special_event_about_creator_only on public.special_events;
create trigger special_event_about_creator_only
before update of about on public.special_events
for each row execute function public.restrict_special_event_about_to_creator();
