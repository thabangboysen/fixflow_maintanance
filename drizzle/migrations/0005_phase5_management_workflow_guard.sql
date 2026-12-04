-- Phase 5: make the management workflow authorization check null-safe.
-- Replacing this function preserves the trigger attached in migration 0001.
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
    if current_setting('fixflow.management_report_update', true) is distinct from 'on' then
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
