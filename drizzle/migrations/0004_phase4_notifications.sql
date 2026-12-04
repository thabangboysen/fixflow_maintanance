-- Phase 4: persistent, user-owned in-app notifications.
create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  report_id uuid references public.maintenance_reports(id) on delete set null,
  event_type text not null check (event_type in (
    'report_submitted',
    'report_acknowledged',
    'work_assigned',
    'work_reassigned',
    'work_started',
    'progress_updated',
    'completion_submitted',
    'completion_verified',
    'work_reopened'
  )),
  title text not null check (length(btrim(title)) between 1 and 120),
  body text not null check (length(btrim(body)) between 1 and 300),
  created_at timestamptz not null default now(),
  read_at timestamptz
);

create index notifications_user_created_idx
  on public.notifications (user_id, created_at desc);
create index notifications_user_unread_idx
  on public.notifications (user_id, created_at desc)
  where read_at is null;

create table public.notification_preferences (
  user_id uuid not null references auth.users(id) on delete cascade,
  event_type text not null check (event_type in (
    'report_submitted',
    'report_acknowledged',
    'work_assigned',
    'work_reassigned',
    'work_started',
    'progress_updated',
    'completion_submitted',
    'completion_verified',
    'work_reopened'
  )),
  in_app_enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key (user_id, event_type)
);

alter table public.notifications enable row level security;
alter table public.notification_preferences enable row level security;

revoke all on public.notifications from public, anon, authenticated;
grant select on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;
grant all on public.notifications to service_role;

revoke all on public.notification_preferences from public, anon, authenticated;
grant select, insert, update on public.notification_preferences to authenticated;
grant all on public.notification_preferences to service_role;

create policy "Users read their own notifications"
on public.notifications for select to authenticated
using (
  user_id = auth.uid()
  and (
    public.has_role(auth.uid(), 'student'::public.app_role)
    or public.has_role(auth.uid(), 'staff'::public.app_role)
    or public.has_role(auth.uid(), 'management'::public.app_role)
  )
);

create policy "Users mark their own notifications read"
on public.notifications for update to authenticated
using (
  user_id = auth.uid()
  and (
    public.has_role(auth.uid(), 'student'::public.app_role)
    or public.has_role(auth.uid(), 'staff'::public.app_role)
    or public.has_role(auth.uid(), 'management'::public.app_role)
  )
)
with check (
  user_id = auth.uid()
  and (
    public.has_role(auth.uid(), 'student'::public.app_role)
    or public.has_role(auth.uid(), 'staff'::public.app_role)
    or public.has_role(auth.uid(), 'management'::public.app_role)
  )
);

create policy "Users read their own notification preferences"
on public.notification_preferences for select to authenticated
using (
  user_id = auth.uid()
  and (
    public.has_role(auth.uid(), 'student'::public.app_role)
    or public.has_role(auth.uid(), 'staff'::public.app_role)
    or public.has_role(auth.uid(), 'management'::public.app_role)
  )
);

create policy "Users create their own notification preferences"
on public.notification_preferences for insert to authenticated
with check (
  user_id = auth.uid()
  and (
    public.has_role(auth.uid(), 'student'::public.app_role)
    or public.has_role(auth.uid(), 'staff'::public.app_role)
    or public.has_role(auth.uid(), 'management'::public.app_role)
  )
);

create policy "Users update their own notification preferences"
on public.notification_preferences for update to authenticated
using (
  user_id = auth.uid()
  and (
    public.has_role(auth.uid(), 'student'::public.app_role)
    or public.has_role(auth.uid(), 'staff'::public.app_role)
    or public.has_role(auth.uid(), 'management'::public.app_role)
  )
)
with check (
  user_id = auth.uid()
  and (
    public.has_role(auth.uid(), 'student'::public.app_role)
    or public.has_role(auth.uid(), 'staff'::public.app_role)
    or public.has_role(auth.uid(), 'management'::public.app_role)
  )
);

create or replace function public.enqueue_notification(
  _user_id uuid,
  _report_id uuid,
  _event_type text,
  _title text,
  _body text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if _user_id is null
     or exists (
       select 1
       from public.notification_preferences np
       where np.user_id = _user_id
         and np.event_type = _event_type
         and not np.in_app_enabled
     ) then
    return;
  end if;

  insert into public.notifications (user_id, report_id, event_type, title, body)
  values (_user_id, _report_id, _event_type, _title, _body);
end;
$$;

create or replace function public.notify_maintenance_office(
  _report_id uuid,
  _event_type text,
  _title text,
  _body text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  recipient record;
begin
  for recipient in
    select distinct ur.user_id
    from public.user_roles ur
    join public.staff_accounts sa
      on sa.user_id = ur.user_id
     and sa.role = ur.role
     and sa.active
    where ur.role in ('management'::public.app_role, 'admin'::public.app_role)
  loop
    perform public.enqueue_notification(
      recipient.user_id, _report_id, _event_type, _title, _body
    );
  end loop;
end;
$$;

create or replace function public.notify_report_recipients()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  recipient_id uuid;
  report_body text;
begin
  report_body := 'Report ' || new.report_reference;

  if tg_op = 'INSERT' then
    perform public.notify_maintenance_office(
      new.id,
      'report_submitted',
      'New maintenance report',
      report_body || ' was submitted and is waiting for review.'
    );
    return new;
  end if;

  if new.assigned_staff_id is distinct from old.assigned_staff_id then
    if new.assigned_staff_id is not null then
      select sa.user_id into recipient_id
      from public.staff_accounts sa
      where sa.id = new.assigned_staff_id
        and sa.active
        and sa.role = 'staff';

      perform public.enqueue_notification(
        recipient_id,
        new.id,
        'work_assigned',
        'New work assigned',
        report_body || ' has been assigned to you.'
      );
    end if;

    if old.assigned_staff_id is not null then
      select sa.user_id into recipient_id
      from public.staff_accounts sa
      where sa.id = old.assigned_staff_id;

      if recipient_id is not null and recipient_id is distinct from (
        select sa.user_id from public.staff_accounts sa where sa.id = new.assigned_staff_id
      ) then
        perform public.enqueue_notification(
          recipient_id,
          new.id,
          'work_reassigned',
          'Work assignment changed',
          'The assignment for ' || new.report_reference || ' has changed.'
        );
      end if;
    end if;
  end if;

  if new.status is distinct from old.status then
    select s.user_id into recipient_id
    from public.students s
    where s.id = new.student_id;

    if old.status = 'Submitted' and new.status = 'Acknowledged' then
      perform public.enqueue_notification(
        recipient_id,
        new.id,
        'report_acknowledged',
        'Report acknowledged',
        report_body || ' has been acknowledged by management.'
      );
    elsif old.status = 'Assigned' and new.status = 'In Progress' then
      perform public.enqueue_notification(
        recipient_id,
        new.id,
        'work_started',
        'Work started',
        'Work on ' || new.report_reference || ' is now in progress.'
      );
      perform public.notify_maintenance_office(
        new.id,
        'work_started',
        'Work started',
        'Work on ' || new.report_reference || ' is now in progress.'
      );
    elsif new.status = 'Completed' then
      perform public.enqueue_notification(
        recipient_id,
        new.id,
        'completion_submitted',
        'Work submitted for review',
        'Work on ' || new.report_reference || ' has been submitted for verification.'
      );
      perform public.notify_maintenance_office(
        new.id,
        'completion_submitted',
        'Work submitted for review',
        'Work on ' || new.report_reference || ' is ready for verification.'
      );
    elsif new.status = 'Closed' and old.status = 'Completed' then
      perform public.enqueue_notification(
        recipient_id,
        new.id,
        'completion_verified',
        'Work verified',
        report_body || ' was verified and closed.'
      );
      select sa.user_id into recipient_id
      from public.staff_accounts sa
      where sa.id = new.assigned_staff_id;
      perform public.enqueue_notification(
        recipient_id,
        new.id,
        'completion_verified',
        'Work verified',
        report_body || ' was verified and closed.'
      );
    elsif new.status = 'In Progress' and old.status in ('Completed', 'Closed') then
      select sa.user_id into recipient_id
      from public.staff_accounts sa
      where sa.id = new.assigned_staff_id;
      perform public.enqueue_notification(
        recipient_id,
        new.id,
        'work_reopened',
        'Work reopened',
        report_body || ' was reopened for additional work.'
      );
      perform public.notify_maintenance_office(
        new.id,
        'work_reopened',
        'Work reopened',
        report_body || ' was reopened for additional work.'
      );
    end if;
  end if;

  return new;
end;
$$;

create or replace function public.notify_student_progress_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  report public.maintenance_reports;
  recipient_id uuid;
  report_id uuid;
begin
  if tg_op = 'DELETE' then
    report_id := old.report_id;
  else
    report_id := new.report_id;
    if tg_op = 'UPDATE' and new.note is not distinct from old.note then
      return new;
    end if;
  end if;

  select r.* into report
  from public.maintenance_reports r
  where r.id = report_id;
  if not found then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  select s.user_id into recipient_id
  from public.students s
  where s.id = report.student_id;

  perform public.enqueue_notification(
    recipient_id,
    report.id,
    'progress_updated',
    'Progress updated',
    'An update was added to report ' || report.report_reference || '.'
  );
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

create trigger maintenance_reports_notifications
after insert or update of status, assigned_staff_id
on public.maintenance_reports
for each row execute function public.notify_report_recipients();

create trigger report_private_notes_notifications
after insert or update of note or delete
on public.report_private_notes
for each row execute function public.notify_student_progress_update();

revoke all on function public.enqueue_notification(uuid, uuid, text, text, text)
  from public, anon, authenticated;
revoke all on function public.notify_maintenance_office(uuid, text, text, text)
  from public, anon, authenticated;
revoke all on function public.notify_report_recipients()
  from public, anon, authenticated;
revoke all on function public.notify_student_progress_update()
  from public, anon, authenticated;

-- Realtime broadcasts only rows the signed-in user is permitted to read.
alter table public.notifications replica identity full;
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1
       from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'notifications'
     ) then
    execute 'alter publication supabase_realtime add table public.notifications';
  end if;
end;
$$;
