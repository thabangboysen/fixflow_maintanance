alter table public.maintenance_reports
  add column student_identity_verified boolean not null default true;

grant select (student_identity_verified) on public.maintenance_reports to authenticated;

drop policy if exists "reports own assigned or office read" on public.maintenance_reports;
create policy "reports own assigned or office read" on public.maintenance_reports
for select to authenticated
using (
  (student_identity_verified and student_id = public.current_student_id())
  or assigned_staff_id = public.current_staff_id()
  or public.is_office(auth.uid())
);

drop policy if exists "report history related read" on public.report_history;
create policy "report history related read" on public.report_history for select to authenticated
using (
  public.is_office(auth.uid())
  or exists (
    select 1 from public.maintenance_reports r
    where r.id = report_id
      and (
        (r.student_identity_verified and r.student_id = public.current_student_id())
        or r.assigned_staff_id = public.current_staff_id()
      )
  )
);

drop policy if exists "report student details own or office read"
  on public.maintenance_report_student_details;
create policy "report student details own or office read"
on public.maintenance_report_student_details for select to authenticated
using (
  public.is_office(auth.uid())
  or exists (
    select 1 from public.maintenance_reports r
    where r.id = report_id
      and r.student_identity_verified
      and r.student_id = public.current_student_id()
  )
);

create table public.student_report_rate_limits (
  scope text not null check (scope in (
    'ip-check',
    'student-check',
    'ip-submit',
    'student-submit'
  )),
  fingerprint text not null check (fingerprint ~ '^[0-9a-f]{64}$'),
  window_started_at timestamptz not null,
  attempt_count integer not null check (attempt_count > 0),
  primary key (scope, fingerprint)
);

create index student_report_rate_limits_window_idx
  on public.student_report_rate_limits (window_started_at);

alter table public.student_report_rate_limits enable row level security;
revoke all on public.student_report_rate_limits from public, anon, authenticated, service_role;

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
  v_student_attempts integer;
  v_ip_scope text;
  v_student_scope text;
begin
  if _intent not in ('check', 'submit')
     or _ip_fingerprint !~ '^[0-9a-f]{64}$'
     or _student_fingerprint !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid student report rate-limit key.' using errcode = '22023';
  end if;

  if _intent = 'check' then
    v_ip_scope := 'ip-check';
    v_student_scope := 'student-check';
  else
    v_ip_scope := 'ip-submit';
    v_student_scope := 'student-submit';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_ip_scope || ':' || _ip_fingerprint, 0)
  );
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_student_scope || ':' || _student_fingerprint, 0)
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
  values (v_student_scope, _student_fingerprint, v_now, 1)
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
  returning attempt_count into v_student_attempts;

  delete from public.student_report_rate_limits
  where window_started_at < v_now - interval '24 hours';

  if _intent = 'check' then
    return v_ip_attempts <= 20 and v_student_attempts <= 10;
  end if;
  return v_ip_attempts <= 10 and v_student_attempts <= 3;
end;
$function$;

revoke all on function public.claim_student_report_submission(text, text, text)
  from public, anon, authenticated;
grant execute on function public.claim_student_report_submission(text, text, text)
  to service_role;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  st public.staff_accounts;
begin
  select * into st
  from public.staff_accounts
  where lower(email) = lower(new.email) and active
  limit 1;
  if st.id is not null then
    update public.staff_accounts set user_id = new.id where id = st.id;
    insert into public.profiles (id, email, full_name, role, staff_id)
      values (new.id, new.email, st.full_name, st.role, st.id)
      on conflict (id) do update set staff_id = st.id, role = st.role;
    insert into public.user_roles (user_id, role) values (new.id, st.role)
      on conflict do nothing;
  end if;
  return new;
end;
$$;

drop function if exists public.reserve_student_otp_request(text);
drop function if exists public.claim_student_otp_attempt(uuid, text);
drop function if exists public.consume_student_otp_request(uuid, text);
drop function if exists public.reserve_student_otp_challenge(uuid);
drop function if exists public.finish_student_otp_dispatch(uuid, uuid, text);
drop function if exists public.claim_student_otp_verification(uuid);
drop function if exists public.finish_student_otp_failure(uuid, uuid);
drop function if exists public.mark_student_otp_verification_uncertain(uuid, uuid);
drop function if exists public.complete_student_otp_verification(uuid, uuid, uuid, uuid, text);
drop function if exists public.cleanup_student_otp_challenges(integer);
drop table if exists public.student_otp_challenges;
drop table if exists public.student_otp_requests;
