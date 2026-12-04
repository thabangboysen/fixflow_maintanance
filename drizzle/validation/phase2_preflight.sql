-- Read-only Phase 2 validation. Run in Supabase SQL Editor before and after
-- applying 0002_phase2_database_integrity.sql. This file does not mutate data.

-- Canonical versus legacy directory totals; missing canonical rows must be
-- reconciled before the migration can proceed.
select
  (select count(*) from public.students) as canonical_students,
  (select count(*) from public.residence_students) as archived_legacy_students,
  (
    select count(*)
    from public.residence_students rs
    left join public.students s using (student_number)
    where s.id is null
  ) as legacy_rows_missing_from_canonical,
  (
    select count(*) from public.students where room_id is null
  ) as canonical_students_without_room;

-- Email/account conflicts requiring manual reconciliation.
select lower(btrim(email)) as normalized_email, count(*) as student_records
from public.students
group by lower(btrim(email))
having count(*) > 1;

select lower(btrim(email)) as normalized_email, count(*) as staff_records
from public.staff_accounts
group by lower(btrim(email))
having count(*) > 1;

select s.student_number, s.email, sa.full_name as conflicting_staff_name
from public.students s
join public.staff_accounts sa
  on lower(btrim(sa.email)) = lower(btrim(s.email));

select s.student_number, s.user_id
from public.students s
join public.staff_accounts sa on sa.user_id = s.user_id
where s.user_id is not null;

select s.student_number, s.user_id
from public.students s
left join auth.users au on au.id = s.user_id
where s.user_id is not null and au.id is null;

select sa.email, sa.user_id
from public.staff_accounts sa
left join auth.users au on au.id = sa.user_id
where sa.user_id is not null and au.id is null;

select p.id as profile_id, p.role, p.student_id, p.staff_id
from public.profiles p
left join auth.users au on au.id = p.id
where au.id is null;

select ur.user_id, ur.role
from public.user_roles ur
left join auth.users au on au.id = ur.user_id
where au.id is null;

select p.id, p.role, p.student_id, p.staff_id
from public.profiles p
where
  (p.role = 'student' and (
    p.student_id is null or p.staff_id is not null
    or not exists (
      select 1 from public.students s
      where s.id = p.student_id and s.user_id = p.id
    )
  ))
  or (p.role <> 'student' and (
    p.staff_id is null or p.student_id is not null
    or not exists (
      select 1 from public.staff_accounts sa
      where sa.id = p.staff_id and sa.user_id = p.id and sa.role = p.role
    )
  ));

select s.student_number, ur.role
from public.students s
join public.user_roles ur on ur.user_id = s.user_id
where s.user_id is not null and ur.role <> 'student';

select sa.email, ur.role as granted_role, sa.role as directory_role
from public.staff_accounts sa
join public.user_roles ur on ur.user_id = sa.user_id
where sa.user_id is not null
  and not (
    ur.role = sa.role
    or (sa.role = 'admin' and ur.role = 'management')
  );

-- Legacy room label to canonical allocation comparison. Rows with no exact
-- structure match need a human decision; this query never changes allocation.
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
select l.student_number, l.block_name, l.unit_number, l.room_name, s.room_id
from labels l
join public.students s using (student_number)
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
      and (s.room_id is null or s.room_id = r.id)
  );

-- Report references, assignment/skill validity, dates, and missing history.
select
  count(*) filter (where btrim(report_reference) = '') as blank_references,
  count(*) filter (where updated_at < created_at) as updated_before_created,
  count(*) filter (where completed_at < created_at) as completed_before_created,
  count(*) filter (where status = 'Completed' and completed_at is null) as completed_without_date,
  count(*) filter (where assigned_at < created_at) as assigned_before_created
from public.maintenance_reports;

select report_reference, count(*) as duplicate_count
from public.maintenance_reports
group by report_reference
having count(*) > 1;

select r.id, r.report_reference, sa.full_name, sa.role, sa.active, r.category, sa.skill_category
from public.maintenance_reports r
join public.staff_accounts sa on sa.id = r.assigned_staff_id
where sa.role <> 'staff'
   or not sa.active
   or (sa.skill_category is not null and sa.skill_category <> r.category);

select r.id, r.report_reference, r.created_at, r.status
from public.maintenance_reports r
where not exists (
  select 1 from public.report_history h where h.report_id = r.id
);

-- Explicit sample-report count and IDs. Review each returned row before
-- preparing a separate backup-and-delete operation.
select count(*) as tmp_sample_report_count
from public.maintenance_reports
where report_reference like 'TMP-%';

select
  r.id,
  r.report_reference,
  r.student_id,
  r.assigned_staff_id,
  r.created_at,
  r.status,
  r.photo_path,
  r.completion_photo_path,
  count(h.id) as history_rows
from public.maintenance_reports r
left join public.report_history h on h.report_id = r.id
where r.report_reference like 'TMP-%'
group by r.id
order by r.created_at, r.report_reference;

-- Current indexes, row-level-security flags and policy definitions.
select schemaname, tablename, indexname, indexdef
from pg_indexes
where schemaname in ('public', 'storage')
  and tablename in (
    'blocks', 'units', 'rooms', 'students', 'residence_students',
    'staff_accounts', 'profiles', 'user_roles', 'maintenance_reports',
    'report_history', 'maintenance_report_student_details', 'report_private_notes',
    'report_private_note_history', 'student_otp_requests', 'objects'
  )
order by schemaname, tablename, indexname;

select n.nspname as schema_name, c.relname as table_name,
  c.relrowsecurity as rls_enabled, c.relforcerowsecurity as rls_forced
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where (n.nspname = 'public' and c.relname in (
  'blocks', 'units', 'rooms', 'students', 'residence_students',
  'staff_accounts', 'profiles', 'user_roles', 'maintenance_reports',
  'report_history', 'maintenance_report_student_details', 'report_private_notes',
  'report_private_note_history', 'student_otp_requests'
))
or (n.nspname = 'storage' and c.relname = 'objects')
order by n.nspname, c.relname;

select schemaname, tablename, policyname, roles, cmd, qual, with_check
from pg_policies
where (schemaname = 'public' and tablename in (
  'blocks', 'units', 'rooms', 'students', 'residence_students',
  'staff_accounts', 'profiles', 'user_roles', 'maintenance_reports',
  'report_history', 'maintenance_report_student_details', 'report_private_notes',
  'report_private_note_history', 'student_otp_requests'
))
or (schemaname = 'storage' and tablename = 'objects')
order by schemaname, tablename, policyname;

select
  tc.table_schema,
  tc.table_name,
  tc.constraint_name,
  tc.constraint_type,
  kcu.column_name,
  ccu.table_schema as referenced_schema,
  ccu.table_name as referenced_table,
  ccu.column_name as referenced_column,
  rc.delete_rule
from information_schema.table_constraints tc
left join information_schema.key_column_usage kcu
  on tc.constraint_name = kcu.constraint_name
  and tc.table_schema = kcu.table_schema
  and tc.table_name = kcu.table_name
left join information_schema.constraint_column_usage ccu
  on tc.constraint_name = ccu.constraint_name
  and tc.table_schema = ccu.constraint_schema
left join information_schema.referential_constraints rc
  on tc.constraint_name = rc.constraint_name
  and tc.constraint_schema = rc.constraint_schema
where tc.table_schema = 'public'
  and tc.table_name in (
    'blocks', 'units', 'rooms', 'students', 'residence_students',
    'staff_accounts', 'profiles', 'user_roles', 'maintenance_reports',
    'report_history', 'maintenance_report_student_details', 'report_private_notes',
    'report_private_note_history', 'student_otp_requests'
  )
order by tc.table_name, tc.constraint_name, kcu.ordinal_position;

select id, name, public, file_size_limit, allowed_mime_types
from storage.buckets
where id = 'report-photos';
