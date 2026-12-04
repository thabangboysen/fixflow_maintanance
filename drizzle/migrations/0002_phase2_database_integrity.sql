-- Phase 2 database integrity. Ordered SQL migrations are the source of truth;
-- this migration deliberately does not regenerate schema from Drizzle models.

alter table public.blocks enable row level security;
alter table public.units enable row level security;
alter table public.rooms enable row level security;
alter table public.students enable row level security;
alter table public.residence_students enable row level security;
alter table public.staff_accounts enable row level security;
alter table public.profiles enable row level security;
alter table public.user_roles enable row level security;
alter table public.maintenance_reports enable row level security;
alter table public.report_history enable row level security;
alter table public.maintenance_report_student_details enable row level security;
alter table public.report_private_notes enable row level security;
alter table public.report_private_note_history enable row level security;
alter table public.student_otp_requests enable row level security;

alter table public.students
  add column if not exists phone text;

-- Stop rather than silently choosing between conflicting identities or contact
-- addresses. Resolve any reported rows before retrying this migration.
do $$
declare
  issue_count bigint;
begin
  select count(*) into issue_count
  from (
    select lower(btrim(email))
    from public.students
    group by lower(btrim(email))
    having count(*) > 1
  ) duplicates;
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % duplicate normalized student email group(s). Resolve them before migrating.', issue_count;
  end if;

  select count(*) into issue_count
  from (
    select lower(btrim(email))
    from public.staff_accounts
    group by lower(btrim(email))
    having count(*) > 1
  ) duplicates;
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % duplicate normalized staff email group(s). Resolve them before migrating.', issue_count;
  end if;

  select count(*) into issue_count
  from public.students s
  join public.staff_accounts sa
    on lower(btrim(sa.email)) = lower(btrim(s.email));
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % email address(es) are shared by student and staff directory records.', issue_count;
  end if;

  select count(*) into issue_count
  from public.students s
  join public.staff_accounts sa on sa.user_id = s.user_id
  where s.user_id is not null;
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % Auth account(s) are linked to both student and staff records.', issue_count;
  end if;

  select count(*) into issue_count
  from public.residence_students rs
  left join public.students s on s.student_number = rs.student_number
  where s.id is null;
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % legacy residence student record(s) have no canonical students row. Reconcile contact details and migrate these records before retrying.', issue_count;
  end if;

  select count(*) into issue_count
  from public.residence_students rs
  join public.students s on s.student_number = rs.student_number
  where rs.user_id is not null
    and s.user_id is not null
    and s.user_id <> rs.user_id;
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % legacy and canonical student account links disagree.', issue_count;
  end if;

  select count(*) into issue_count
  from public.residence_students rs
  join public.students s on s.student_number = rs.student_number
  join auth.users au on au.id = rs.user_id
  where rs.user_id is not null
    and s.user_id is null
    and lower(btrim(au.email)) is distinct from lower(btrim(s.email));
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % legacy student account link(s) do not match the canonical directory email.', issue_count;
  end if;

  select count(*) into issue_count
  from public.residence_students rs
  left join auth.users au on au.id = rs.user_id
  where rs.user_id is not null and au.id is null;
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % legacy student account link(s) point to missing Auth users.', issue_count;
  end if;

  select count(*) into issue_count
  from public.residence_students rs
  join public.students s on s.student_number = rs.student_number
  where rs.user_id is not null
    and s.user_id is null
    and (
      exists (
        select 1 from public.staff_accounts sa where sa.user_id = rs.user_id
      )
      or exists (
        select 1 from public.students other_student
        where other_student.user_id = rs.user_id and other_student.id <> s.id
      )
      or exists (
        select 1 from public.user_roles ur
        where ur.user_id = rs.user_id and ur.role <> 'student'
      )
      or exists (
        select 1 from public.profiles p
        where p.id = rs.user_id
          and (p.role <> 'student' or p.staff_id is not null
            or (p.student_id is not null and p.student_id <> s.id))
      )
    );
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % legacy student account link(s) conflict with another identity or role.', issue_count;
  end if;

  select count(*) into issue_count
  from public.maintenance_reports r
  join public.staff_accounts sa on sa.id = r.assigned_staff_id
  where sa.role <> 'staff';
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % report(s) are assigned to a non-maintenance staff account.', issue_count;
  end if;

  select count(*) into issue_count
  from public.maintenance_reports r
  join public.staff_accounts sa on sa.id = r.assigned_staff_id
  where r.status not in ('Completed', 'Closed')
    and (not sa.active or (sa.skill_category is not null and sa.skill_category <> r.category));
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % open report assignment(s) have inactive or skill-mismatched staff. Reassign them before migrating.', issue_count;
  end if;

  select count(*) into issue_count
  from public.maintenance_reports
  where btrim(report_reference) = ''
     or updated_at < created_at
     or (completed_at is not null and completed_at < created_at)
     or (assigned_at is not null and assigned_at < created_at);
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % report(s) have invalid references or timestamps. Review them before retrying.', issue_count;
  end if;

  select count(*) into issue_count
  from public.students s
  left join auth.users au on au.id = s.user_id
  where s.user_id is not null and au.id is null;
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % student account link(s) point to missing Auth users.', issue_count;
  end if;

  select count(*) into issue_count
  from public.staff_accounts sa
  left join auth.users au on au.id = sa.user_id
  where sa.user_id is not null and au.id is null;
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % staff account link(s) point to missing Auth users.', issue_count;
  end if;

  select count(*) into issue_count
  from public.profiles p
  left join auth.users au on au.id = p.id
  where au.id is null;
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % profile(s) have no matching Auth user.', issue_count;
  end if;

  select count(*) into issue_count
  from public.students s
  join auth.users au on au.id = s.user_id
  where s.user_id is not null
    and lower(btrim(au.email)) is distinct from lower(btrim(s.email));
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % student directory email(s) do not match their linked Auth account. Verify and reconcile these identities first.', issue_count;
  end if;

  select count(*) into issue_count
  from public.staff_accounts sa
  join auth.users au on au.id = sa.user_id
  where sa.user_id is not null
    and lower(btrim(au.email)) is distinct from lower(btrim(sa.email));
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % staff directory email(s) do not match their linked Auth account. Verify and reconcile these identities first.', issue_count;
  end if;

  select count(*) into issue_count
  from public.profiles p
  where
    (p.role = 'student' and (
      p.student_id is null or p.staff_id is not null
      or not exists (
        select 1 from public.students s
        where s.id = p.student_id
          and (
            s.user_id = p.id
            or exists (
              select 1
              from public.residence_students rs
              join auth.users au on au.id = rs.user_id
              where rs.student_number = s.student_number
                and rs.user_id = p.id
                and lower(btrim(au.email)) = lower(btrim(s.email))
            )
          )
      )
    ))
    or (p.role <> 'student' and (
      p.staff_id is null or p.student_id is not null
      or not exists (
        select 1 from public.staff_accounts sa
        where sa.id = p.staff_id and sa.user_id = p.id and sa.role = p.role
      )
    ));
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % profile(s) disagree with their linked canonical directory record.', issue_count;
  end if;

  select count(*) into issue_count
  from public.user_roles ur
  left join auth.users au on au.id = ur.user_id
  where au.id is null;
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % role assignment(s) have no matching Auth user.', issue_count;
  end if;

  select count(*) into issue_count
  from public.students s
  join public.user_roles ur on ur.user_id = s.user_id
  where s.user_id is not null and ur.role <> 'student';
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % student account(s) have conflicting role assignments.', issue_count;
  end if;

  select count(*) into issue_count
  from public.staff_accounts sa
  join public.user_roles ur on ur.user_id = sa.user_id
  where sa.user_id is not null
    and not (
      ur.role = sa.role
      or (sa.role = 'admin' and ur.role = 'management')
    );
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % staff account(s) have conflicting role assignments.', issue_count;
  end if;
end;
$$;

-- Normalize case/whitespace without changing email addresses. Report any
-- case-insensitive duplicates above instead of silently merging accounts.
update public.students
set email = lower(btrim(email))
where email is distinct from lower(btrim(email));

update public.staff_accounts
set email = lower(btrim(email))
where email is distinct from lower(btrim(email));

update public.students s
set user_id = rs.user_id
from public.residence_students rs
join auth.users au on au.id = rs.user_id
where s.student_number = rs.student_number
  and s.user_id is null
  and rs.user_id is not null
  and lower(btrim(au.email)) = lower(btrim(s.email));

-- Complete only missing directory-backed profiles and role rows after the
-- conflict checks above. Existing contradictory links are never overwritten.
insert into public.profiles (id, email, full_name, role, student_id, staff_id)
select s.user_id, s.email, s.full_name, 'student', s.id, null
from public.students s
where s.user_id is not null
  and not exists (select 1 from public.profiles p where p.id = s.user_id)
on conflict (id) do nothing;

insert into public.profiles (id, email, full_name, role, student_id, staff_id)
select sa.user_id, sa.email, sa.full_name, sa.role, null, sa.id
from public.staff_accounts sa
where sa.user_id is not null
  and not exists (select 1 from public.profiles p where p.id = sa.user_id)
on conflict (id) do nothing;

insert into public.user_roles (user_id, role)
select s.user_id, 'student'
from public.students s
where s.user_id is not null
on conflict (user_id, role) do nothing;

insert into public.user_roles (user_id, role)
select sa.user_id, sa.role
from public.staff_accounts sa
where sa.user_id is not null
on conflict (user_id, role) do nothing;

insert into public.user_roles (user_id, role)
select sa.user_id, 'management'
from public.staff_accounts sa
where sa.user_id is not null and sa.role = 'admin'
on conflict (user_id, role) do nothing;

create unique index if not exists students_email_normalized_uidx
  on public.students (lower(btrim(email)));
create unique index if not exists staff_accounts_email_normalized_uidx
  on public.staff_accounts (lower(btrim(email)));

alter table public.students
  drop constraint if exists students_user_id_fkey;
alter table public.students
  add constraint students_user_id_fkey
  foreign key (user_id) references auth.users(id) on delete set null not valid;
alter table public.students
  validate constraint students_user_id_fkey;

alter table public.staff_accounts
  drop constraint if exists staff_accounts_user_id_fkey;
alter table public.staff_accounts
  add constraint staff_accounts_user_id_fkey
  foreign key (user_id) references auth.users(id) on delete set null not valid;
alter table public.staff_accounts
  validate constraint staff_accounts_user_id_fkey;

alter table public.profiles
  drop constraint if exists profiles_id_fkey;
alter table public.profiles
  add constraint profiles_id_fkey
  foreign key (id) references auth.users(id) on delete cascade not valid;
alter table public.profiles
  validate constraint profiles_id_fkey;

alter table public.user_roles
  drop constraint if exists user_roles_user_id_fkey;
alter table public.user_roles
  add constraint user_roles_user_id_fkey
  foreign key (user_id) references auth.users(id) on delete cascade not valid;
alter table public.user_roles
  validate constraint user_roles_user_id_fkey;

alter table public.profiles
  add constraint profiles_directory_role_check
  check (
    (role = 'student' and student_id is not null and staff_id is null)
    or (role <> 'student' and staff_id is not null and student_id is null)
  ) not valid;
alter table public.profiles
  validate constraint profiles_directory_role_check;

create or replace function public.prevent_cross_role_identity_link()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  account_email text;
begin
  if new.user_id is null then
    return new;
  end if;

  select lower(btrim(au.email))
  into account_email
  from auth.users au
  where au.id = new.user_id;
  if account_email is null or account_email is distinct from lower(btrim(new.email)) then
    raise exception 'The directory email must match the linked Auth account.';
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
before insert or update of user_id, email on public.students
for each row execute function public.prevent_cross_role_identity_link();

drop trigger if exists staff_prevent_cross_role_link on public.staff_accounts;
create trigger staff_prevent_cross_role_link
before insert or update of user_id, email on public.staff_accounts
for each row execute function public.prevent_cross_role_identity_link();

create or replace function public.validate_profile_directory_link()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  linked_user_id uuid;
  linked_role public.app_role;
begin
  if new.role = 'student' then
    select s.user_id into linked_user_id
    from public.students s
    where s.id = new.student_id;
    if new.staff_id is not null or linked_user_id is distinct from new.id then
      raise exception 'Student profiles must link to the student record owned by the same Auth account.';
    end if;
  else
    select sa.user_id, sa.role into linked_user_id, linked_role
    from public.staff_accounts sa
    where sa.id = new.staff_id;
    if new.student_id is not null
       or linked_user_id is distinct from new.id
       or linked_role is distinct from new.role then
      raise exception 'Staff profiles must match the linked staff record and role.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists profiles_directory_link_guard on public.profiles;
create trigger profiles_directory_link_guard
before insert or update of id, role, student_id, staff_id on public.profiles
for each row execute function public.validate_profile_directory_link();

revoke all on function public.prevent_cross_role_identity_link() from public, anon, authenticated;
revoke all on function public.validate_profile_directory_link() from public, anon, authenticated;

-- Promote only an unambiguous exact match from legacy labels into the
-- canonical relational allocation. Existing non-null allocations are retained.
with legacy_labels as (
  select
    rs.student_number,
    coalesce(
      (regexp_match(upper(btrim(coalesce(rs.room_number, ''))), '^([A-Z])\s*([0-9]+)\s*([A-Z0-9]+)$'))[1],
      nullif(upper(btrim(rs.block)), '')
    ) as block_name,
    coalesce(
      (regexp_match(upper(btrim(coalesce(rs.room_number, ''))), '^([A-Z])\s*([0-9]+)\s*([A-Z0-9]+)$'))[2],
      (regexp_match(upper(btrim(coalesce(rs.room_number, ''))), '^([0-9]+)\s*([A-Z0-9]+)$'))[1]
    ) as unit_number,
    coalesce(
      (regexp_match(upper(btrim(coalesce(rs.room_number, ''))), '^([A-Z])\s*([0-9]+)\s*([A-Z0-9]+)$'))[3],
      (regexp_match(upper(btrim(coalesce(rs.room_number, ''))), '^([0-9]+)\s*([A-Z0-9]+)$'))[2]
    ) as room_name
  from public.residence_students rs
),
resolved_rooms as (
  select
    s.id as student_id,
    (array_agg(distinct r.id order by r.id))[1] as room_id,
    count(distinct r.id) as matching_room_count
  from legacy_labels l
  join public.students s on s.student_number = l.student_number
  join public.blocks b on upper(btrim(b.block_name)) = l.block_name
  join public.units u
    on u.block_id = b.id and upper(btrim(u.unit_number)) = l.unit_number
  join public.rooms r
    on r.unit_id = u.id and upper(btrim(r.room_name)) = l.room_name
  where l.block_name is not null
    and l.unit_number is not null
    and l.room_name is not null
  group by s.id
)
update public.students s
set room_id = rr.room_id
from resolved_rooms rr
where s.id = rr.student_id
  and s.room_id is null
  and rr.matching_room_count = 1;

do $$
declare
  issue_count bigint;
begin
  with labels as (
    select
      rs.student_number,
      coalesce(
        (regexp_match(upper(btrim(coalesce(rs.room_number, ''))), '^([A-Z])\s*([0-9]+)\s*([A-Z0-9]+)$'))[1],
        nullif(upper(btrim(rs.block)), '')
      ) as block_name,
      coalesce(
        (regexp_match(upper(btrim(coalesce(rs.room_number, ''))), '^([A-Z])\s*([0-9]+)\s*([A-Z0-9]+)$'))[2],
        (regexp_match(upper(btrim(coalesce(rs.room_number, ''))), '^([0-9]+)\s*([A-Z0-9]+)$'))[1]
      ) as unit_number,
      coalesce(
        (regexp_match(upper(btrim(coalesce(rs.room_number, ''))), '^([A-Z])\s*([0-9]+)\s*([A-Z0-9]+)$'))[3],
        (regexp_match(upper(btrim(coalesce(rs.room_number, ''))), '^([0-9]+)\s*([A-Z0-9]+)$'))[2]
      ) as room_name
    from public.residence_students rs
  )
  select count(*) into issue_count
  from labels l
  join public.students s on s.student_number = l.student_number
  where l.block_name is not null
    and l.unit_number is not null
    and l.room_name is not null
    and not exists (
      select 1
      from public.blocks b
      join public.units u on u.block_id = b.id
      join public.rooms r on r.unit_id = u.id
      where upper(btrim(b.block_name)) = l.block_name
        and upper(btrim(u.unit_number)) = l.unit_number
        and upper(btrim(r.room_name)) = l.room_name
        and s.room_id = r.id
    );
  if issue_count > 0 then
    raise exception 'Phase 2 blocked: % canonical room allocation(s) disagree with their legacy labels or residence structure. Reconcile them before migrating.', issue_count;
  end if;
end;
$$;

-- Keep the old directory as a read-only reconciliation archive. Application
-- functions use public.students as the authoritative directory.
revoke all
  on public.residence_students from anon, authenticated, service_role;
grant select on public.residence_students to authenticated, service_role;

-- Preserve reports if a student is removed; structure rows cannot be deleted
-- while they still contain units or rooms. Student room allocation remains
-- nullable and uses ON DELETE SET NULL.
alter table public.maintenance_reports
  drop constraint if exists maintenance_reports_student_id_fkey;
alter table public.maintenance_reports
  add constraint maintenance_reports_student_id_fkey
  foreign key (student_id) references public.students(id) on delete restrict not valid;
alter table public.maintenance_reports
  validate constraint maintenance_reports_student_id_fkey;

alter table public.units
  drop constraint if exists units_block_id_fkey;
alter table public.units
  add constraint units_block_id_fkey
  foreign key (block_id) references public.blocks(id) on delete restrict not valid;
alter table public.units
  validate constraint units_block_id_fkey;

alter table public.rooms
  drop constraint if exists rooms_unit_id_fkey;
alter table public.rooms
  add constraint rooms_unit_id_fkey
  foreign key (unit_id) references public.units(id) on delete restrict not valid;
alter table public.rooms
  validate constraint rooms_unit_id_fkey;

create index if not exists students_room_id_idx
  on public.students(room_id) where room_id is not null;
create index if not exists maintenance_reports_student_created_idx
  on public.maintenance_reports(student_id, created_at desc);
create index if not exists maintenance_reports_staff_status_created_idx
  on public.maintenance_reports(assigned_staff_id, status, created_at desc)
  where assigned_staff_id is not null;
create index if not exists report_history_report_created_idx
  on public.report_history(report_id, created_at desc);
create index if not exists staff_accounts_active_role_idx
  on public.staff_accounts(role, active);

-- Preserve the existing monotonically increasing reference sequence when
-- records were imported with explicit CH-YYYY-NNNN references.
do $$
declare
  highest_reference bigint;
  current_sequence bigint;
begin
  select max((regexp_match(report_reference, '^CH-[0-9]{4}-([0-9]+)$'))[1]::bigint)
  into highest_reference
  from public.maintenance_reports;

  select last_value into current_sequence from public.report_ref_seq;
  if highest_reference is not null then
    perform setval(
      'public.report_ref_seq',
      greatest(highest_reference, current_sequence),
      true
    );
  end if;
end;
$$;

-- Repair missing completion timestamps from the report's last known update
-- time, and ensure the completion date cannot precede report creation.
update public.maintenance_reports
set completed_at = greatest(updated_at, created_at)
where status = 'Completed' and completed_at is null;

alter table public.maintenance_reports
  add constraint maintenance_reports_completed_at_after_created_check
  check (completed_at is null or completed_at >= created_at) not valid;
alter table public.maintenance_reports
  validate constraint maintenance_reports_completed_at_after_created_check;

alter table public.maintenance_reports
  add constraint maintenance_reports_reference_nonempty_check
  check (btrim(report_reference) <> '') not valid;
alter table public.maintenance_reports
  validate constraint maintenance_reports_reference_nonempty_check;

create or replace function public.set_report_reference()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if nullif(btrim(coalesce(new.report_reference, '')), '') is null then
    new.report_reference := 'CH-' || to_char(now(), 'YYYY') || '-' ||
      lpad(nextval('public.report_ref_seq')::text, 4, '0');
  else
    new.report_reference := btrim(new.report_reference);
  end if;
  return new;
end;
$$;

-- Backfill a clearly labelled baseline event only for reports with no recorded
-- history at all. Never invent individual historical status or assignment events.
insert into public.report_history (report_id, user_id, actor_name, action, new_status, created_at)
select r.id, null, 'System (migration)', 'Historical report imported', r.status, r.created_at
from public.maintenance_reports r
where not exists (
  select 1 from public.report_history h where h.report_id = r.id
);

create or replace function public.log_report_changes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor text;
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
    if new.assigned_staff_id is null then
      insert into public.report_history (
        report_id, user_id, actor_name, action, previous_status, new_status
      )
      values (new.id, auth.uid(), actor, 'Assignment removed', old.status, new.status);
    else
      new.assigned_at := new.updated_at;
      if new.status in ('Submitted', 'Acknowledged') then
        new.status := 'Assigned';
      end if;
      insert into public.report_history (
        report_id, user_id, actor_name, action, previous_status, new_status
      )
      values (new.id, auth.uid(), actor, 'Report assigned', old.status, new.status);
    end if;
  end if;

  if new.status = 'Completed' and old.status is distinct from 'Completed' then
    new.completed_at := new.updated_at;
  elsif new.status is distinct from 'Completed' and old.status = 'Completed' then
    new.completed_at := null;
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

drop trigger if exists maintenance_reports_history_insert on public.maintenance_reports;
create trigger maintenance_reports_history_insert
  after insert on public.maintenance_reports
  for each row execute function public.log_report_changes();

drop trigger if exists maintenance_reports_history_update on public.maintenance_reports;
create trigger maintenance_reports_history_update
  before update on public.maintenance_reports
  for each row execute function public.log_report_changes();

revoke all on function public.set_report_reference() from public, anon, authenticated;
revoke all on function public.log_report_changes() from public, anon, authenticated;

-- Keep the bucket private and constrain object size and declared MIME type.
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

drop policy if exists "Owners and team read report photos" on storage.objects;
drop policy if exists "Students upload own report photos" on storage.objects;
drop policy if exists "Students update own report photos" on storage.objects;
drop policy if exists "Authorized report owners and workers read photos" on storage.objects;
drop policy if exists "Students upload their report photos" on storage.objects;
drop policy if exists "Assigned staff upload completion photos" on storage.objects;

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

-- Legacy TMP reports are intentionally not deleted here. Use the read-only
-- validation query and an owner-reviewed backup/deletion operation.
