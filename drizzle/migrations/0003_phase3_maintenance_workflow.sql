-- Phase 3: enforce the maintenance lifecycle in PostgreSQL. All report state
-- transitions are performed by the role-scoped RPCs below.

alter table public.maintenance_reports
  add column if not exists staff_acknowledged_at timestamptz;
alter table public.maintenance_reports
  add column if not exists closed_at timestamptz;
alter table public.maintenance_reports
  add column if not exists closed_by uuid references auth.users(id) on delete set null;
alter table public.maintenance_reports
  add column if not exists verified_at timestamptz;
alter table public.maintenance_reports
  add column if not exists verified_by uuid references auth.users(id) on delete set null;
alter table public.maintenance_reports
  add column if not exists reopened_at timestamptz;
alter table public.maintenance_reports
  add column if not exists reopened_by uuid references auth.users(id) on delete set null;

grant select (
  staff_acknowledged_at, closed_at, verified_at, reopened_at
) on public.maintenance_reports to authenticated;

create or replace function public.guard_maintenance_report_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.students;
  room_name text;
  unit_number text;
  block_name text;
begin
  if tg_op = 'INSERT' then
    if auth.uid() is null then
      return new;
    end if;
    if not public.has_role(auth.uid(), 'student'::public.app_role)
       or new.student_id is distinct from public.current_student_id() then
      raise exception 'An active linked student account is required to submit a report.';
    end if;

    select * into s
    from public.students
    where id = new.student_id and active;
    if not found or s.room_id is null then
      raise exception 'An active student with an allocated room is required.';
    end if;
    select r.room_name, u.unit_number, b.block_name
    into room_name, unit_number, block_name
    from public.rooms r
    join public.units u on u.id = r.unit_id
    join public.blocks b on b.id = u.block_id
    where r.id = s.room_id;
    if not found then
      raise exception 'The student room allocation is invalid.';
    end if;

    new.student_number := s.student_number;
    new.student_name := s.full_name;
    new.residence := s.residence;
    new.block_name := block_name;
    new.unit_number := unit_number;
    new.room_name := room_name;
    new.priority := 'Medium';
    new.status := 'Submitted';
    new.assigned_staff_id := null;
    new.assigned_at := null;
    new.staff_notes := null;
    new.completion_photo_path := null;
    new.completed_at := null;
    new.staff_acknowledged_at := null;
    new.closed_at := null;
    new.closed_by := null;
    new.verified_at := null;
    new.verified_by := null;
    new.reopened_at := null;
    new.reopened_by := null;
    return new;
  end if;

  if public.has_role(auth.uid(), 'student'::public.app_role) then
    if (to_jsonb(new) - 'photo_path' - 'updated_at')
       is distinct from (to_jsonb(old) - 'photo_path' - 'updated_at')
       or old.photo_path is not null
       or new.photo_path is null
       or new.photo_path !~ (
         '^' || auth.uid()::text || '/' || old.id::text || '\.(jpe?g|png|webp)$'
       )
       or not exists (
         select 1 from storage.objects o
         where o.bucket_id = 'report-photos' and o.name = new.photo_path
       ) then
      raise exception 'Students may only attach one valid photo to their own report.';
    end if;
    return new;
  end if;

  if public.has_role(auth.uid(), 'staff'::public.app_role) then
    if current_setting('fixflow.assigned_report_update', true) = 'on' then
      return new;
    end if;
    raise exception 'Staff report changes must use the assigned-work operations.';
  end if;

  if public.is_office(auth.uid()) then
    if current_setting('fixflow.management_report_update', true) <> 'on' then
      raise exception 'Management report changes must use the workflow operations.';
    end if;
    if (to_jsonb(new) - 'priority' - 'status' - 'assigned_staff_id'
       - 'assigned_at' - 'updated_at' - 'staff_acknowledged_at'
       - 'closed_at' - 'closed_by' - 'verified_at' - 'verified_by'
       - 'reopened_at' - 'reopened_by')
       is distinct from
       (to_jsonb(old) - 'priority' - 'status' - 'assigned_staff_id'
       - 'assigned_at' - 'updated_at' - 'staff_acknowledged_at'
       - 'closed_at' - 'closed_by' - 'verified_at' - 'verified_by'
       - 'reopened_at' - 'reopened_by') then
      raise exception 'Management may only change report workflow fields.';
    end if;
    return new;
  end if;

  raise exception 'You are not authorized to update this report.';
end;
$$;

create or replace function public.log_report_changes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor text;
  assignment_action text;
begin
  select p.full_name into actor
  from public.profiles p
  where p.id = auth.uid();

  if tg_op = 'INSERT' then
    insert into public.report_history (
      report_id, user_id, actor_name, action, new_status, created_at
    )
    values (
      new.id, auth.uid(), coalesce(actor, new.student_name),
      'Report created', new.status, new.created_at
    );
    return new;
  end if;

  new.updated_at := greatest(clock_timestamp(), old.updated_at + interval '1 microsecond');

  if new.assigned_staff_id is distinct from old.assigned_staff_id then
    if old.assigned_staff_id is null and new.assigned_staff_id is not null then
      assignment_action := 'Report assigned';
    elsif old.assigned_staff_id is not null and new.assigned_staff_id is null then
      assignment_action := 'Assignment removed';
    else
      assignment_action := 'Report reassigned';
    end if;
    insert into public.report_history (
      report_id, user_id, actor_name, action, previous_status, new_status
    )
    values (new.id, auth.uid(), actor, assignment_action, old.status, new.status);
  end if;

  if new.status = 'Completed' and old.status is distinct from 'Completed' then
    new.completed_at := new.updated_at;
  end if;

  if new.status is distinct from old.status then
    insert into public.report_history (
      report_id, user_id, actor_name, action, previous_status, new_status
    )
    values (new.id, auth.uid(), actor, 'Status changed', old.status, new.status);
  end if;

  if new.priority is distinct from old.priority then
    insert into public.report_history (report_id, user_id, actor_name, action)
    values (new.id, auth.uid(), actor, 'Priority changed');
  end if;

  if new.category is distinct from old.category then
    insert into public.report_history (report_id, user_id, actor_name, action)
    values (new.id, auth.uid(), actor, 'Problem category changed');
  end if;

  if new.description is distinct from old.description then
    insert into public.report_history (report_id, user_id, actor_name, action)
    values (new.id, auth.uid(), actor, 'Report description updated');
  end if;

  if new.photo_path is distinct from old.photo_path then
    insert into public.report_history (report_id, user_id, actor_name, action)
    values (new.id, auth.uid(), actor, 'Report photograph updated');
  end if;

  if new.completion_photo_path is distinct from old.completion_photo_path then
    insert into public.report_history (report_id, user_id, actor_name, action)
    values (new.id, auth.uid(), actor, 'Completion photograph updated');
  end if;

  return new;
end;
$$;

create or replace function public.management_acknowledge_report(_report_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.maintenance_reports;
  actor text;
begin
  if auth.uid() is null or not public.has_role(auth.uid(), 'management'::public.app_role) then
    raise exception 'Management access is required.';
  end if;

  select * into r
  from public.maintenance_reports
  where id = _report_id
  for update;
  if not found then
    raise exception 'Report not found.';
  end if;
  if r.status <> 'Submitted' then
    raise exception 'Only newly submitted reports can be acknowledged.';
  end if;

  select p.full_name into actor from public.profiles p where p.id = auth.uid();
  perform set_config('fixflow.management_report_update', 'on', true);
  update public.maintenance_reports set status = 'Acknowledged' where id = _report_id;
  insert into public.report_history (report_id, user_id, actor_name, action, previous_status, new_status)
  values (_report_id, auth.uid(), actor, 'Report acknowledged', 'Submitted', 'Acknowledged');
end;
$$;

create or replace function public.management_assign_report(
  _report_id uuid,
  _staff_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.maintenance_reports;
  next_status public.report_status;
begin
  if auth.uid() is null or not public.has_role(auth.uid(), 'management'::public.app_role) then
    raise exception 'Management access is required.';
  end if;

  select * into r
  from public.maintenance_reports
  where id = _report_id
  for update;
  if not found then
    raise exception 'Report not found.';
  end if;
  if r.status = 'Submitted' then
    raise exception 'Acknowledge the report before assigning a worker.';
  end if;
  if r.status in ('Completed', 'Closed') then
    raise exception 'Completed or closed reports cannot be assigned.';
  end if;

  if _staff_id is not null and not exists (
    select 1
    from public.staff_accounts sa
    where sa.id = _staff_id
      and sa.active
      and sa.role = 'staff'
      and (sa.skill_category is null or sa.skill_category = r.category)
  ) then
    raise exception 'Choose an active maintenance worker with a matching skill.';
  end if;

  if r.assigned_staff_id is not distinct from _staff_id
     and not (_staff_id is not null and r.status = 'Acknowledged') then
    return;
  end if;

  if _staff_id is null then
    next_status := case
      when r.status in ('Assigned', 'In Progress') then 'Acknowledged'::public.report_status
      else r.status
    end;
  else
    next_status := 'Assigned';
  end if;

  perform set_config('fixflow.management_report_update', 'on', true);
  update public.maintenance_reports
  set assigned_staff_id = _staff_id,
      assigned_at = case when _staff_id is null then null else now() end,
      staff_acknowledged_at = null,
      status = next_status
  where id = _report_id;
end;
$$;

create or replace function public.management_update_priority(
  _report_id uuid,
  _priority public.report_priority
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not public.has_role(auth.uid(), 'management'::public.app_role) then
    raise exception 'Management access is required.';
  end if;

  perform 1
  from public.maintenance_reports
  where id = _report_id and status <> 'Closed'
  for update;
  if not found then
    raise exception 'Only existing, open reports can be reprioritized.';
  end if;

  perform set_config('fixflow.management_report_update', 'on', true);
  update public.maintenance_reports set priority = _priority where id = _report_id;
end;
$$;

create or replace function public.management_verify_report(
  _report_id uuid,
  _approved boolean,
  _note text default ''
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.maintenance_reports;
  actor text;
  safe_note text;
  next_status public.report_status;
  history_action text;
begin
  if auth.uid() is null or not public.has_role(auth.uid(), 'management'::public.app_role) then
    raise exception 'Management access is required.';
  end if;
  safe_note := nullif(trim(coalesce(_note, '')), '');
  if length(coalesce(_note, '')) > 2000 then
    raise exception 'Verification notes must be 2000 characters or fewer.';
  end if;
  if not _approved and safe_note is null then
    raise exception 'Add a reason before reopening this report.';
  end if;

  select * into r
  from public.maintenance_reports
  where id = _report_id
  for update;
  if not found then
    raise exception 'Report not found.';
  end if;

  if _approved then
    if r.status <> 'Completed' then
      raise exception 'Only completed work can be verified and closed.';
    end if;
    next_status := 'Closed';
    history_action := 'Completion verified and report closed';
  else
    if r.status not in ('Completed', 'Closed') then
      raise exception 'Only completed work can be rejected and reopened.';
    end if;
    next_status := 'In Progress';
    history_action := 'Completion rejected and report reopened';
  end if;

  select p.full_name into actor from public.profiles p where p.id = auth.uid();
  perform set_config('fixflow.management_report_update', 'on', true);
  if _approved then
    update public.maintenance_reports
    set status = next_status,
        closed_at = now(),
        closed_by = auth.uid(),
        verified_at = now(),
        verified_by = auth.uid()
    where id = _report_id;
  else
    update public.maintenance_reports
    set status = next_status,
        reopened_at = now(),
        reopened_by = auth.uid()
    where id = _report_id;
  end if;

  insert into public.report_history (
    report_id, user_id, actor_name, action, previous_status, new_status
  )
  values (_report_id, auth.uid(), actor, history_action, r.status, next_status);

  if safe_note is not null then
    insert into public.report_private_note_history (report_id, user_id, note, source)
    values (
      _report_id,
      auth.uid(),
      safe_note,
      case when _approved then 'management verification' else 'management rejection' end
    );
  end if;
end;
$$;

create or replace function public.acknowledge_assigned_report(_report_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.maintenance_reports;
  actor text;
begin
  if auth.uid() is null or not public.has_role(auth.uid(), 'staff'::public.app_role) then
    raise exception 'An active maintenance worker account is required.';
  end if;

  select * into r
  from public.maintenance_reports
  where id = _report_id
    and assigned_staff_id = public.current_staff_id()
  for update;
  if not found then
    raise exception 'This report is not assigned to your account.';
  end if;
  if r.status <> 'Assigned' then
    raise exception 'Only assigned jobs can be acknowledged.';
  end if;
  if r.staff_acknowledged_at is not null then
    return;
  end if;

  select p.full_name into actor from public.profiles p where p.id = auth.uid();
  perform set_config('fixflow.assigned_report_update', 'on', true);
  update public.maintenance_reports
  set staff_acknowledged_at = now()
  where id = _report_id;
  insert into public.report_history (report_id, user_id, actor_name, action, new_status)
  values (_report_id, auth.uid(), actor, 'Worker acknowledged assignment', r.status);
end;
$$;

create or replace function public.update_assigned_report(
  _report_id uuid,
  _status public.report_status,
  _note text,
  _completion_photo_path text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.maintenance_reports;
  actor text;
  safe_note text;
  previous_note text;
  safe_photo_path text;
  status_changed boolean;
begin
  if auth.uid() is null or not public.has_role(auth.uid(), 'staff'::public.app_role) then
    raise exception 'An active maintenance staff account is required.';
  end if;
  if length(coalesce(_note, '')) > 2000 then
    raise exception 'Notes must be 2000 characters or fewer.';
  end if;

  select * into r
  from public.maintenance_reports
  where id = _report_id and assigned_staff_id = public.current_staff_id()
  for update;
  if not found then
    raise exception 'This report is not assigned to your account.';
  end if;

  if not (
    (r.status = 'Assigned' and _status in ('Assigned', 'In Progress'))
    or (r.status = 'In Progress' and _status in ('In Progress', 'Completed'))
  ) then
    raise exception 'The requested status transition is not allowed.';
  end if;
  if _status = 'In Progress'
     and r.status = 'Assigned'
     and r.staff_acknowledged_at is null then
    raise exception 'Acknowledge this assignment before starting work.';
  end if;
  if _status = 'Completed' and r.status <> 'In Progress' then
    raise exception 'Start work before submitting it for completion review.';
  end if;

  safe_note := nullif(trim(coalesce(_note, '')), '');
  select n.note into previous_note
  from public.report_private_notes n
  where n.report_id = _report_id;
  safe_photo_path := coalesce(_completion_photo_path, r.completion_photo_path);
  if safe_photo_path is distinct from r.completion_photo_path and (
    safe_photo_path !~ (
      '^' || auth.uid()::text || '/work-' || r.id::text || '-[0-9]+\.(jpe?g|png|webp)$'
    )
    or not exists (
      select 1 from storage.objects o
      where o.bucket_id = 'report-photos' and o.name = safe_photo_path
    )
  ) then
    raise exception 'The completion photo is not a valid upload for this assigned report.';
  end if;

  select p.full_name into actor from public.profiles p where p.id = auth.uid();
  status_changed := _status is distinct from r.status;
  perform set_config('fixflow.assigned_report_update', 'on', true);
  update public.maintenance_reports
  set status = _status,
      completion_photo_path = safe_photo_path
  where id = _report_id;

  if safe_note is distinct from previous_note then
    if safe_note is null then
      delete from public.report_private_notes where report_id = _report_id;
      if previous_note is not null then
        insert into public.report_private_note_history (report_id, user_id, note, source)
        values (_report_id, auth.uid(), previous_note, 'staff note removed');
      end if;
      insert into public.report_history (report_id, user_id, actor_name, action)
      values (_report_id, auth.uid(), actor, 'Staff progress note removed');
    else
      insert into public.report_private_notes (report_id, note, updated_by, updated_at)
      values (_report_id, safe_note, auth.uid(), now())
      on conflict (report_id) do update
        set note = excluded.note, updated_by = excluded.updated_by, updated_at = excluded.updated_at;
      insert into public.report_private_note_history (report_id, user_id, note, source)
      values (_report_id, auth.uid(), safe_note, 'staff progress note');
      insert into public.report_history (report_id, user_id, actor_name, action)
      values (_report_id, auth.uid(), actor, 'Staff progress note updated');
    end if;
  end if;

  if _status = 'Completed' and status_changed then
    insert into public.report_history (report_id, user_id, actor_name, action, new_status)
    values (_report_id, auth.uid(), actor, 'Completion submitted for management review', 'Completed');
  end if;
end;
$$;

revoke all on function public.management_acknowledge_report(uuid) from public, anon;
revoke all on function public.management_assign_report(uuid, uuid) from public, anon;
revoke all on function public.management_update_priority(uuid, public.report_priority) from public, anon;
revoke all on function public.management_verify_report(uuid, boolean, text) from public, anon;
revoke all on function public.acknowledge_assigned_report(uuid) from public, anon;
revoke all on function public.update_assigned_report(uuid, public.report_status, text, text) from public, anon;

grant execute on function public.management_acknowledge_report(uuid) to authenticated;
grant execute on function public.management_assign_report(uuid, uuid) to authenticated;
grant execute on function public.management_update_priority(uuid, public.report_priority) to authenticated;
grant execute on function public.management_verify_report(uuid, boolean, text) to authenticated;
grant execute on function public.acknowledge_assigned_report(uuid) to authenticated;
grant execute on function public.update_assigned_report(uuid, public.report_status, text, text) to authenticated;

create policy "Assigned staff delete unreferenced completion photos" on storage.objects
for delete to authenticated
using (
  bucket_id = 'report-photos'
  and name ~ (
    '^' || auth.uid()::text || '/work-[0-9a-f-]{36}-[0-9]+\.(jpe?g|png|webp)$'
  )
  and exists (
    select 1 from public.maintenance_reports r
    where r.id::text = substring(name from '/work-([0-9a-f-]{36})-')
      and r.assigned_staff_id = public.current_staff_id()
      and r.completion_photo_path is distinct from name
  )
);

revoke all on function public.guard_maintenance_report_write() from public, anon, authenticated;
revoke all on function public.log_report_changes() from public, anon, authenticated;
