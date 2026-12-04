-- Public reports retain the reporter's claims without linking them to a student account.
alter table public.maintenance_reports
  add column claimed_student_number text,
  add column claimed_room_number text,
  add column claimed_first_name text,
  add column claimed_surname text;

alter table public.maintenance_reports
  alter column student_id drop not null;

create or replace function public.sync_maintenance_report_student_details()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.student_id is null then
    delete from public.maintenance_report_student_details
    where report_id = new.id;
    return new;
  end if;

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

-- Migration 0010 could associate an unverified claim with a real student. Keep
-- the submitted number, but discard directory-derived name and room attribution.
alter table public.maintenance_reports disable trigger maintenance_reports_guard_write;
alter table public.maintenance_reports disable trigger maintenance_reports_history_update;
-- Remove only notifications routed to the incorrectly linked student's account.
delete from public.notifications n
using public.maintenance_reports r, public.students s
where n.report_id = r.id
  and s.id = r.student_id
  and n.user_id = s.user_id
  and r.student_identity_verified = false;

-- Retain the audit events but correct their unauthenticated actor label.
update public.report_history h
set actor_name = 'Unverified reporter'
from public.maintenance_reports r
where h.report_id = r.id
  and h.action = 'Report created'
  and r.student_identity_verified = false;

update public.maintenance_reports
set student_id = null,
    claimed_student_number = student_number,
    student_name = 'Unverified reporter',
    residence = 'Corridor Hill',
    block_name = '',
    unit_number = '',
    room_name = ''
where student_identity_verified = false;
alter table public.maintenance_reports enable trigger maintenance_reports_history_update;
alter table public.maintenance_reports enable trigger maintenance_reports_guard_write;

alter table public.maintenance_reports
  add constraint maintenance_reports_unverified_unlinked_check
  check (student_identity_verified or student_id is null) not valid;
alter table public.maintenance_reports
  validate constraint maintenance_reports_unverified_unlinked_check;

create or replace function public.guard_public_maintenance_report_claim()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' and auth.uid() is null then
    if new.student_id is not null
       or new.student_identity_verified is distinct from false
       or nullif(btrim(new.claimed_student_number), '') is null
       or length(new.claimed_student_number) > 32
       or nullif(btrim(new.claimed_room_number), '') is null
       or length(new.claimed_room_number) > 40
       or nullif(btrim(new.claimed_first_name), '') is null
       or length(new.claimed_first_name) > 80
       or nullif(btrim(new.claimed_surname), '') is null
       or length(new.claimed_surname) > 80
       or length(btrim(new.description)) not between 10 and 2000
       or new.status is distinct from 'Submitted'::public.report_status
       or new.assigned_staff_id is not null
       or new.assigned_at is not null
       or new.staff_acknowledged_at is not null
       or new.staff_notes is not null
       or new.completion_photo_path is not null
       or new.completed_at is not null
       or new.closed_at is not null
       or new.closed_by is not null
       or new.verified_at is not null
       or new.verified_by is not null
       or new.reopened_at is not null
       or new.reopened_by is not null
       or new.report_reference is null
       or new.report_reference !~* '^CH-[0-9]{4}-[A-F0-9]{64}$'
       or (
         new.photo_path is not null
         and new.photo_path !~* (
           '^student-reports/' || new.id::text || '\.(jpg|png|webp)$'
         )
       ) then
      raise exception 'Invalid public maintenance report claim.';
    end if;

    new.student_number := new.claimed_student_number;
    new.student_name := new.claimed_first_name || ' ' || new.claimed_surname;
    new.residence := 'Corridor Hill';
    new.block_name := '';
    new.unit_number := '';
    new.room_name := new.claimed_room_number;
    new.priority := 'Medium';
    return new;
  end if;

  if tg_op = 'UPDATE' and old.student_identity_verified = false then
    if new.student_id is not null
       or new.student_identity_verified is distinct from false
       or new.claimed_student_number is distinct from old.claimed_student_number
       or new.claimed_room_number is distinct from old.claimed_room_number
       or new.claimed_first_name is distinct from old.claimed_first_name
       or new.claimed_surname is distinct from old.claimed_surname
       or new.student_number is distinct from old.student_number
       or new.student_name is distinct from old.student_name
       or new.block_name is distinct from old.block_name
       or new.unit_number is distinct from old.unit_number
       or new.room_name is distinct from old.room_name then
      raise exception 'Unverified public report claims cannot be linked or changed.';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.guard_public_maintenance_report_claim()
  from public, anon, authenticated;

drop trigger if exists maintenance_reports_public_claim_guard
  on public.maintenance_reports;
create trigger maintenance_reports_public_claim_guard
before insert or update on public.maintenance_reports
for each row execute function public.guard_public_maintenance_report_claim();

grant select (
  claimed_student_number,
  claimed_room_number,
  claimed_first_name,
  claimed_surname
) on public.maintenance_reports to authenticated;

alter table public.student_report_rate_limits
  drop constraint if exists student_report_rate_limits_scope_check;
alter table public.student_report_rate_limits
  add constraint student_report_rate_limits_scope_check
  check (scope in (
    'ip-check',
    'student-check',
    'ip-submit',
    'student-submit',
    'ip-track',
    'reference-track'
  ));

create or replace function public.claim_student_report_submission(
  _intent text,
  _ip_fingerprint text,
  _student_fingerprint text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_ip_attempts integer;
  v_claim_attempts integer;
  v_ip_scope text;
  v_claim_scope text;
begin
  if _intent not in ('submit', 'track')
     or _ip_fingerprint !~ '^[0-9a-f]{64}$'
     or _student_fingerprint !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid student report rate-limit key.' using errcode = '22023';
  end if;

  if _intent = 'submit' then
    v_ip_scope := 'ip-submit';
    v_claim_scope := 'student-submit';
  else
    v_ip_scope := 'ip-track';
    v_claim_scope := 'reference-track';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_ip_scope || ':' || _ip_fingerprint, 0)
  );
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_claim_scope || ':' || _student_fingerprint, 0)
  );

  insert into public.student_report_rate_limits (
    scope, fingerprint, window_started_at, attempt_count
  )
  values (v_ip_scope, _ip_fingerprint, v_now, 1)
  on conflict (scope, fingerprint) do update
  set window_started_at = case
        when public.student_report_rate_limits.window_started_at <= v_now - interval '1 hour'
          then v_now
        else public.student_report_rate_limits.window_started_at
      end,
      attempt_count = case
        when public.student_report_rate_limits.window_started_at <= v_now - interval '1 hour'
          then 1
        when public.student_report_rate_limits.attempt_count >= 21 then 22
        else public.student_report_rate_limits.attempt_count + 1
      end
  returning attempt_count into v_ip_attempts;

  insert into public.student_report_rate_limits (
    scope, fingerprint, window_started_at, attempt_count
  )
  values (v_claim_scope, _student_fingerprint, v_now, 1)
  on conflict (scope, fingerprint) do update
  set window_started_at = case
        when public.student_report_rate_limits.window_started_at <= v_now - interval '1 hour'
          then v_now
        else public.student_report_rate_limits.window_started_at
      end,
      attempt_count = case
        when public.student_report_rate_limits.window_started_at <= v_now - interval '1 hour'
          then 1
        when public.student_report_rate_limits.attempt_count >= 21 then 22
        else public.student_report_rate_limits.attempt_count + 1
      end
  returning attempt_count into v_claim_attempts;

  delete from public.student_report_rate_limits
  where window_started_at < v_now - interval '24 hours';

  if _intent = 'submit' then
    return v_ip_attempts <= 10 and v_claim_attempts <= 3;
  end if;
  return v_ip_attempts <= 20 and v_claim_attempts <= 10;
end;
$function$;

revoke all on function public.claim_student_report_submission(text, text, text)
  from public, anon, authenticated;
grant execute on function public.claim_student_report_submission(text, text, text)
  to service_role;
