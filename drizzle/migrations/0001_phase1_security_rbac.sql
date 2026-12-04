-- Keep the existing residence_students directory intact while moving any
-- missing records into the directory referenced by reports and profiles.
insert into public.students (
  student_number,
  full_name,
  email,
  residence,
  room_id,
  active,
  is_demo
)
select
  rs.student_number,
  rs.full_name,
  rs.student_number || '@tut4life.ac.za',
  'Corridor Hill',
  r.id,
  true,
  false
from public.residence_students rs
left join lateral (
  select
    substring(upper(coalesce(rs.room_number, '')) from '^([A-Z])') as block_name,
    substring(upper(coalesce(rs.room_number, '')) from '^[A-Z]\s*([0-9]+)') as unit_number,
    substring(upper(coalesce(rs.room_number, '')) from '[0-9]+([A-Z]+)$') as room_name
) label on true
left join public.blocks b
  on upper(b.block_name) = coalesce(nullif(upper(trim(rs.block)), ''), label.block_name)
left join public.units u
  on u.block_id = b.id and u.unit_number = label.unit_number
left join public.rooms r
  on r.unit_id = u.id and upper(r.room_name) = label.room_name
where not exists (
    select 1 from public.students existing
    where existing.student_number = rs.student_number
  )
  and not exists (
    select 1 from public.students existing
    where lower(existing.email) = lower(rs.student_number || '@tut4life.ac.za')
  )
on conflict (student_number) do nothing;

-- A legacy link is transferred only if the Auth identity confirms the
-- canonical directory email and is not already linked to another student.
update public.students s
set user_id = rs.user_id
from public.residence_students rs
join auth.users au on au.id = rs.user_id
where s.student_number = rs.student_number
  and s.user_id is null
  and rs.user_id is not null
  and lower(au.email) = lower(s.email)
  and not exists (
    select 1 from public.students other_student
    where other_student.user_id = rs.user_id and other_student.id <> s.id
  )
  and not exists (
    select 1 from public.staff_accounts sa where sa.user_id = rs.user_id
  )
  and not exists (
    select 1 from public.user_roles ur
    where ur.user_id = rs.user_id and ur.role <> 'student'
  )
  and not exists (
    select 1 from public.profiles p
    where p.id = rs.user_id
      and (p.role <> 'student' or p.staff_id is not null
        or (p.student_id is not null and p.student_id <> s.id))
  );

create or replace function public.validate_student_directory_record()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT'
     or new.student_number is distinct from old.student_number then
    if new.student_number !~ '^[0-9]{9}$' then
      raise exception 'Student numbers must contain exactly nine digits.';
    end if;
  end if;
  if tg_op = 'INSERT'
     or new.email is distinct from old.email then
    if new.email !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' then
      raise exception 'A valid student email address is required.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists students_validate_directory_record on public.students;
create trigger students_validate_directory_record
before insert or update of student_number, email on public.students
for each row execute function public.validate_student_directory_record();

create table if not exists public.maintenance_report_student_details (
  report_id uuid primary key references public.maintenance_reports(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  student_name text not null,
  student_number text not null
);

create table if not exists public.report_private_notes (
  report_id uuid primary key references public.maintenance_reports(id) on delete cascade,
  note text not null,
  updated_by uuid,
  updated_at timestamptz not null default now()
);

create table if not exists public.report_private_note_history (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.maintenance_reports(id) on delete cascade,
  user_id uuid,
  note text not null,
  source text not null,
  created_at timestamptz not null default now()
);
create index if not exists report_private_note_history_report_idx
  on public.report_private_note_history(report_id, created_at);

insert into public.maintenance_report_student_details (
  report_id,
  student_id,
  student_name,
  student_number
)
select id, student_id, student_name, student_number
from public.maintenance_reports
on conflict (report_id) do update
set student_id = excluded.student_id,
    student_name = excluded.student_name,
    student_number = excluded.student_number;

insert into public.report_private_notes (report_id, note, updated_at)
select id, staff_notes, updated_at
from public.maintenance_reports
where nullif(trim(staff_notes), '') is not null
on conflict (report_id) do update
set note = excluded.note,
    updated_at = excluded.updated_at;

insert into public.report_private_note_history (report_id, user_id, note, source, created_at)
select report_id, user_id, note, 'legacy report history', created_at
from public.report_history
where nullif(trim(note), '') is not null;

update public.maintenance_reports set staff_notes = null
where staff_notes is not null;
update public.report_history set note = null
where note is not null;

create or replace function public.has_role(_user_id uuid, _role public.app_role)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select _user_id = auth.uid() and exists (
    select 1
    from public.user_roles ur
    where ur.user_id = _user_id
      and (
        (_role = 'student' and ur.role = 'student' and exists (
          select 1 from public.students s
          where s.user_id = _user_id and s.active
        ))
        or (_role = 'staff' and ur.role = 'staff' and exists (
          select 1 from public.staff_accounts sa
          where sa.user_id = _user_id and sa.active and sa.role = 'staff'
        ))
        or (_role = 'management' and ur.role in ('management', 'admin') and exists (
          select 1 from public.staff_accounts sa
          where sa.user_id = _user_id and sa.active and sa.role in ('management', 'admin')
        ))
        or (_role = 'admin' and ur.role = 'admin' and exists (
          select 1 from public.staff_accounts sa
          where sa.user_id = _user_id and sa.active and sa.role = 'admin'
        ))
      )
  )
$$;

create or replace function public.is_office(_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_role(_user_id, 'management'::public.app_role)
      or public.has_role(_user_id, 'admin'::public.app_role)
$$;

create or replace function public.current_student_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select s.id
  from public.students s
  where s.user_id = auth.uid() and s.active
  limit 1
$$;

create or replace function public.current_staff_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select sa.id
  from public.staff_accounts sa
  where sa.user_id = auth.uid() and sa.active and sa.role = 'staff'
  limit 1
$$;

create or replace function public.prevent_cross_role_identity_link()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.user_id is null then
    return new;
  end if;

  if tg_table_name = 'students' and exists (
    select 1 from public.staff_accounts sa where sa.user_id = new.user_id
  ) then
    raise exception 'An Auth account cannot be linked to both a student and staff record.';
  end if;

  if tg_table_name = 'staff_accounts' and exists (
    select 1 from public.students s where s.user_id = new.user_id
  ) then
    raise exception 'An Auth account cannot be linked to both a student and staff record.';
  end if;

  return new;
end;
$$;

drop trigger if exists students_prevent_cross_role_link on public.students;
create trigger students_prevent_cross_role_link
before insert or update of user_id on public.students
for each row execute function public.prevent_cross_role_identity_link();

drop trigger if exists staff_prevent_cross_role_link on public.staff_accounts;
create trigger staff_prevent_cross_role_link
before insert or update of user_id on public.staff_accounts
for each row execute function public.prevent_cross_role_identity_link();

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.students;
  st public.staff_accounts;
begin
  if (
    select count(*) from public.students
    where lower(email) = lower(new.email) and active
  ) > 1 or (
    select count(*) from public.staff_accounts
    where lower(email) = lower(new.email) and active
  ) > 1 then
    raise exception 'This email is assigned to multiple directory records. Contact an administrator.';
  end if;

  select * into s
  from public.students
  where lower(email) = lower(new.email) and active
  limit 1;

  select * into st
  from public.staff_accounts
  where lower(email) = lower(new.email) and active
  limit 1;

  if s.id is not null and st.id is not null then
    raise exception 'This email is assigned to multiple account types. Contact an administrator.';
  end if;

  if s.id is not null then
    if exists (select 1 from public.staff_accounts sa where sa.user_id = new.id)
       or exists (
         select 1 from public.students other_student
         where other_student.user_id = new.id and other_student.id <> s.id
       )
       or exists (
         select 1 from public.user_roles ur
         where ur.user_id = new.id and ur.role <> 'student'
       )
       or exists (
         select 1 from public.profiles p
         where p.id = new.id
           and (p.role <> 'student' or p.staff_id is not null
             or (p.student_id is not null and p.student_id <> s.id))
       ) then
      raise exception 'This Auth account is already linked to another directory record.';
    end if;

    update public.students set user_id = new.id
    where id = s.id and (user_id is null or user_id = new.id);
    if not found then
      raise exception 'This student record is linked to another Auth account.';
    end if;

    insert into public.profiles (id, email, full_name, role, student_id, staff_id)
    values (new.id, new.email, s.full_name, 'student', s.id, null)
    on conflict (id) do update
      set email = excluded.email, full_name = excluded.full_name,
          role = 'student', student_id = s.id, staff_id = null;
    insert into public.user_roles (user_id, role)
    values (new.id, 'student') on conflict (user_id, role) do nothing;
    return new;
  end if;

  if st.id is not null then
    if exists (select 1 from public.students s2 where s2.user_id = new.id)
       or exists (
         select 1 from public.staff_accounts other_staff
         where other_staff.user_id = new.id and other_staff.id <> st.id
       )
       or exists (
         select 1 from public.user_roles ur
         where ur.user_id = new.id
           and not (
             (st.role = 'admin' and ur.role in ('admin', 'management'))
             or ur.role = st.role
           )
       )
       or exists (
         select 1 from public.profiles p
         where p.id = new.id
           and (p.role <> st.role or p.student_id is not null
             or (p.staff_id is not null and p.staff_id <> st.id))
       ) then
      raise exception 'This Auth account is already linked to another directory record.';
    end if;

    update public.staff_accounts set user_id = new.id
    where id = st.id and (user_id is null or user_id = new.id);
    if not found then
      raise exception 'This staff record is linked to another Auth account.';
    end if;

    insert into public.profiles (id, email, full_name, role, student_id, staff_id)
    values (new.id, new.email, st.full_name, st.role, null, st.id)
    on conflict (id) do update
      set email = excluded.email, full_name = excluded.full_name,
          role = st.role, student_id = null, staff_id = st.id;
    insert into public.user_roles (user_id, role)
    values (new.id, st.role) on conflict (user_id, role) do nothing;
    return new;
  end if;

  return new;
end;
$$;

create or replace function public.sync_maintenance_report_student_details()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.maintenance_report_student_details (
    report_id, student_id, student_name, student_number
  )
  values (new.id, new.student_id, new.student_name, new.student_number)
  on conflict (report_id) do update
    set student_id = excluded.student_id,
        student_name = excluded.student_name,
        student_number = excluded.student_number;
  return new;
end;
$$;

drop trigger if exists maintenance_reports_student_details on public.maintenance_reports;
create trigger maintenance_reports_student_details
after insert or update of student_id, student_name, student_number
on public.maintenance_reports
for each row execute function public.sync_maintenance_report_student_details();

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

    select * into s from public.students where id = new.student_id and active;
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
    raise exception 'Staff progress must be changed through the assigned-work update operation.';
  end if;

  if public.is_office(auth.uid()) then
    if public.has_role(auth.uid(), 'management'::public.app_role)
       and not public.has_role(auth.uid(), 'admin'::public.app_role)
       and (to_jsonb(new) - 'priority' - 'status' - 'assigned_staff_id'
         - 'assigned_at' - 'updated_at')
         is distinct from
         (to_jsonb(old) - 'priority' - 'status' - 'assigned_staff_id'
         - 'assigned_at' - 'updated_at') then
      raise exception 'Management may only update report priority, status, and assignment.';
    end if;
    if new.assigned_staff_id is not null and not exists (
      select 1 from public.staff_accounts sa
      where sa.id = new.assigned_staff_id and sa.active and sa.role = 'staff'
        and (sa.skill_category is null or sa.skill_category = new.category)
    ) then
      raise exception 'Reports may only be assigned to active staff with a matching skill category.';
    end if;
    return new;
  end if;

  raise exception 'You are not authorized to update this report.';
end;
$$;

drop trigger if exists maintenance_reports_guard_write on public.maintenance_reports;
create trigger maintenance_reports_guard_write
before insert or update on public.maintenance_reports
for each row execute function public.guard_maintenance_report_write();

create or replace function public.log_report_changes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor text;
begin
  select full_name into actor from public.profiles where id = auth.uid();

  if tg_op = 'INSERT' then
    insert into public.report_history (report_id, user_id, actor_name, action, new_status)
    values (new.id, auth.uid(), coalesce(actor, new.student_name), 'Report created', new.status);
    return new;
  end if;

  new.updated_at := now();

  if new.assigned_staff_id is distinct from old.assigned_staff_id and new.assigned_staff_id is not null then
    new.assigned_at := now();
    if new.status in ('Submitted', 'Acknowledged') then
      new.status := 'Assigned';
    end if;
    insert into public.report_history (report_id, user_id, actor_name, action, previous_status, new_status)
    values (new.id, auth.uid(), actor, 'Report assigned', old.status, new.status);
  end if;

  if new.status = 'Completed' and old.status <> 'Completed' then
    new.completed_at := now();
  elsif new.status <> 'Completed' then
    new.completed_at := null;
  end if;

  if new.status is distinct from old.status then
    insert into public.report_history (report_id, user_id, actor_name, action, previous_status, new_status)
    values (new.id, auth.uid(), actor, 'Status changed', old.status, new.status);
  end if;

  if new.priority is distinct from old.priority then
    insert into public.report_history (report_id, user_id, actor_name, action)
    values (new.id, auth.uid(), actor, 'Priority changed');
  end if;

  return new;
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
  safe_note text;
  safe_photo_path text;
begin
  if auth.uid() is null or not public.has_role(auth.uid(), 'staff'::public.app_role) then
    raise exception 'An active maintenance staff account is required.';
  end if;
  if _status not in ('Acknowledged', 'Assigned', 'In Progress', 'Completed') then
    raise exception 'The requested report status is not allowed.';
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

  safe_note := nullif(trim(coalesce(_note, '')), '');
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

  perform set_config('fixflow.assigned_report_update', 'on', true);
  update public.maintenance_reports
  set status = _status,
      completed_at = case when _status = 'Completed' then now() else null end,
      completion_photo_path = safe_photo_path
  where id = _report_id;

  if safe_note is null then
    delete from public.report_private_notes where report_id = _report_id;
  else
    insert into public.report_private_notes (report_id, note, updated_by, updated_at)
    values (_report_id, safe_note, auth.uid(), now())
    on conflict (report_id) do update
      set note = excluded.note, updated_by = excluded.updated_by, updated_at = excluded.updated_at;
    insert into public.report_private_note_history (report_id, user_id, note, source)
    values (_report_id, auth.uid(), safe_note, 'staff update');
  end if;
end;
$$;

revoke all on function public.update_assigned_report(uuid, public.report_status, text, text) from public, anon;
grant execute on function public.update_assigned_report(uuid, public.report_status, text, text) to authenticated;

-- Replace permissive legacy policies with role- and assignment-scoped policies.
drop policy if exists "blocks readable" on public.blocks;
drop policy if exists "blocks admin write" on public.blocks;
drop policy if exists "units readable" on public.units;
drop policy if exists "units admin write" on public.units;
drop policy if exists "rooms readable" on public.rooms;
drop policy if exists "rooms admin write" on public.rooms;
drop policy if exists "students read own" on public.students;
drop policy if exists "students admin write" on public.students;
drop policy if exists "staff read" on public.staff_accounts;
drop policy if exists "staff admin write" on public.staff_accounts;
drop policy if exists "profiles read own" on public.profiles;
drop policy if exists "roles read own" on public.user_roles;
drop policy if exists "reports student read own" on public.maintenance_reports;
drop policy if exists "reports staff read assigned" on public.maintenance_reports;
drop policy if exists "reports office read all" on public.maintenance_reports;
drop policy if exists "reports student insert own" on public.maintenance_reports;
drop policy if exists "reports staff update assigned" on public.maintenance_reports;
drop policy if exists "reports office update all" on public.maintenance_reports;
drop policy if exists "history readable" on public.report_history;
drop policy if exists "history insert" on public.report_history;
drop policy if exists "Office roles view residence students" on public.residence_students;
drop policy if exists "Owners and team read report photos" on storage.objects;
drop policy if exists "Students upload own report photos" on storage.objects;
drop policy if exists "Students update own report photos" on storage.objects;

create policy "blocks readable" on public.blocks for select to authenticated using (true);
create policy "blocks admin write" on public.blocks for all to authenticated
  using (public.has_role(auth.uid(), 'admin')) with check (public.has_role(auth.uid(), 'admin'));
create policy "units readable" on public.units for select to authenticated using (true);
create policy "units admin write" on public.units for all to authenticated
  using (public.has_role(auth.uid(), 'admin')) with check (public.has_role(auth.uid(), 'admin'));
create policy "rooms readable" on public.rooms for select to authenticated using (true);
create policy "rooms admin write" on public.rooms for all to authenticated
  using (public.has_role(auth.uid(), 'admin')) with check (public.has_role(auth.uid(), 'admin'));

create policy "students own or office read" on public.students for select to authenticated
  using (user_id = auth.uid() or public.is_office(auth.uid()));
create policy "students admin manage" on public.students for all to authenticated
  using (public.has_role(auth.uid(), 'admin')) with check (public.has_role(auth.uid(), 'admin'));

create policy "staff own or office read" on public.staff_accounts for select to authenticated
  using (user_id = auth.uid() or public.is_office(auth.uid()));
create policy "staff admin manage" on public.staff_accounts for all to authenticated
  using (public.has_role(auth.uid(), 'admin')) with check (public.has_role(auth.uid(), 'admin'));

create policy "profiles own or office read" on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_office(auth.uid()));
create policy "roles own or office read" on public.user_roles for select to authenticated
  using (user_id = auth.uid() or public.is_office(auth.uid()));

create policy "reports own assigned or office read" on public.maintenance_reports for select to authenticated
  using (
    student_id = public.current_student_id()
    or assigned_staff_id = public.current_staff_id()
    or public.is_office(auth.uid())
  );
create policy "students create own reports" on public.maintenance_reports for insert to authenticated
  with check (
    student_id = public.current_student_id()
    and public.has_role(auth.uid(), 'student')
  );
create policy "students attach own report photo" on public.maintenance_reports for update to authenticated
  using (student_id = public.current_student_id())
  with check (student_id = public.current_student_id());
create policy "office update reports" on public.maintenance_reports for update to authenticated
  using (public.is_office(auth.uid())) with check (public.is_office(auth.uid()));

create policy "report history related read" on public.report_history for select to authenticated
  using (
    public.is_office(auth.uid())
    or exists (
      select 1 from public.maintenance_reports r
      where r.id = report_id
        and (r.student_id = public.current_student_id()
          or r.assigned_staff_id = public.current_staff_id())
    )
  );
create policy "office read legacy student directory" on public.residence_students for select to authenticated
  using (public.is_office(auth.uid()));

alter table public.maintenance_report_student_details enable row level security;
alter table public.report_private_notes enable row level security;
alter table public.report_private_note_history enable row level security;

create policy "report student details own or office read"
on public.maintenance_report_student_details for select to authenticated
using (
  public.is_office(auth.uid())
  or exists (
    select 1 from public.maintenance_reports r
    where r.id = report_id and r.student_id = public.current_student_id()
  )
);
create policy "private report notes assigned or office read"
on public.report_private_notes for select to authenticated
using (
  public.is_office(auth.uid())
  or exists (
    select 1 from public.maintenance_reports r
    where r.id = report_id and r.assigned_staff_id = public.current_staff_id()
  )
);
create policy "private note history assigned or office read"
on public.report_private_note_history for select to authenticated
using (
  public.is_office(auth.uid())
  or exists (
    select 1 from public.maintenance_reports r
    where r.id = report_id and r.assigned_staff_id = public.current_staff_id()
  )
);

-- Authenticated clients can read only operational report columns. Student
-- identity snapshots and internal notes are isolated in restricted tables.
revoke all on public.maintenance_reports from anon, authenticated;
grant select (
  id, report_reference, student_id, category, description, photo_path, residence,
  block_name, unit_number, room_name, priority, status, assigned_staff_id,
  assigned_at, completion_photo_path, created_at, updated_at, completed_at
) on public.maintenance_reports to authenticated;
grant insert (student_id, category, description) on public.maintenance_reports to authenticated;
grant update (
  photo_path, priority, status, assigned_staff_id, assigned_at,
  completion_photo_path, completed_at
) on public.maintenance_reports to authenticated;
grant all on public.maintenance_reports to service_role;

revoke all on public.maintenance_report_student_details from anon, authenticated;
grant select on public.maintenance_report_student_details to authenticated;
grant all on public.maintenance_report_student_details to service_role;
revoke all on public.report_private_notes from anon, authenticated;
grant select on public.report_private_notes to authenticated;
grant all on public.report_private_notes to service_role;
revoke all on public.report_private_note_history from anon, authenticated;
grant select on public.report_private_note_history to authenticated;
grant all on public.report_private_note_history to service_role;

revoke all on public.report_history from anon, authenticated;
grant select (
  id, report_id, user_id, actor_name, action, previous_status, new_status, created_at
) on public.report_history to authenticated;
revoke all on public.student_otp_requests from anon, authenticated;
revoke usage, select on sequence public.report_ref_seq from anon, authenticated;

revoke all on function public.has_role(uuid, public.app_role) from public, anon;
revoke all on function public.is_office(uuid) from public, anon;
revoke all on function public.current_student_id() from public, anon;
revoke all on function public.current_staff_id() from public, anon;
grant execute on function public.has_role(uuid, public.app_role) to authenticated;
grant execute on function public.is_office(uuid) to authenticated;
grant execute on function public.current_student_id() to authenticated;
grant execute on function public.current_staff_id() to authenticated;

insert into public.profiles (id, email, full_name, role, student_id, staff_id)
select s.user_id, s.email, s.full_name, 'student', s.id, null
from public.students s
join auth.users au on au.id = s.user_id
where s.active
  and not exists (select 1 from public.staff_accounts sa where sa.user_id = s.user_id)
  and not exists (
    select 1 from public.user_roles ur
    where ur.user_id = s.user_id and ur.role <> 'student'
  )
on conflict (id) do update
set email = excluded.email, full_name = excluded.full_name,
    role = 'student', student_id = excluded.student_id, staff_id = null
where public.profiles.staff_id is null and public.profiles.role = 'student';

insert into public.user_roles (user_id, role)
select s.user_id, 'student'
from public.students s
where s.user_id is not null and s.active
  and not exists (select 1 from public.staff_accounts sa where sa.user_id = s.user_id)
  and not exists (
    select 1 from public.user_roles ur
    where ur.user_id = s.user_id and ur.role <> 'student'
  )
  and not exists (
    select 1 from public.profiles p
    where p.id = s.user_id
      and (p.role <> 'student' or p.staff_id is not null
        or (p.student_id is not null and p.student_id <> s.id))
  )
on conflict (user_id, role) do nothing;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'report-photos',
  'report-photos',
  false,
  8388608,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create policy "Authorized report owners and workers read photos" on storage.objects
for select to authenticated
using (
  bucket_id = 'report-photos'
  and exists (
    select 1 from public.maintenance_reports r
    where (
      (r.photo_path = name and (
        r.student_id = public.current_student_id()
        or r.assigned_staff_id = public.current_staff_id()
        or public.is_office(auth.uid())
      ))
      or (r.completion_photo_path = name and (
        r.assigned_staff_id = public.current_staff_id()
        or public.is_office(auth.uid())
      ))
    )
  )
);

create policy "Students upload their report photos" on storage.objects
for insert to authenticated
with check (
  bucket_id = 'report-photos'
  and name ~ (
    '^' || auth.uid()::text || '/[0-9a-f-]{36}\.(jpe?g|png|webp)$'
  )
  and exists (
    select 1 from public.maintenance_reports r
    where r.id::text = substring(name from '/([0-9a-f-]{36})\.')
      and r.student_id = public.current_student_id()
      and r.photo_path is null
  )
);

create policy "Assigned staff upload completion photos" on storage.objects
for insert to authenticated
with check (
  bucket_id = 'report-photos'
  and name ~ (
    '^' || auth.uid()::text || '/work-[0-9a-f-]{36}-[0-9]+\.(jpe?g|png|webp)$'
  )
  and exists (
    select 1 from public.maintenance_reports r
    where r.id::text = substring(name from '/work-([0-9a-f-]{36})-')
      and r.assigned_staff_id = public.current_staff_id()
  )
);

revoke all on function public.prevent_cross_role_identity_link() from public, anon, authenticated;
revoke all on function public.sync_maintenance_report_student_details() from public, anon, authenticated;
revoke all on function public.guard_maintenance_report_write() from public, anon, authenticated;
revoke all on function public.validate_student_directory_record() from public, anon, authenticated;
