alter table public.student_otp_requests
  add column expires_at timestamptz,
  add column attempt_count smallint not null default 0,
  add column consumed_at timestamptz;

update public.student_otp_requests
set expires_at = created_at + interval '5 minutes',
    consumed_at = pg_catalog.clock_timestamp();

alter table public.student_otp_requests
  alter column expires_at set not null,
  alter column expires_at set default (now() + interval '5 minutes'),
  add constraint student_otp_requests_attempt_count_check
    check (attempt_count between 0 and 5);

create or replace function public.reserve_student_otp_request(_student_number text)
returns table (request_id uuid, send_allowed boolean)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_now timestamptz;
  v_recent_count integer;
  v_request_id uuid;
begin
  if _student_number !~ '^[0-9]{9}$' then
    raise exception 'Invalid student number.' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(_student_number, 0)
  );
  v_now := pg_catalog.clock_timestamp();

  select count(*)::integer
    into v_recent_count
    from public.student_otp_requests r
   where r.student_number = _student_number
     and r.created_at >= v_now - interval '1 hour';

  if v_recent_count >= 5 then
    select r.id
      into v_request_id
      from public.student_otp_requests r
     where r.student_number = _student_number
       and r.consumed_at is null
       and r.expires_at > v_now
       and r.attempt_count < 5
     order by r.created_at desc
     limit 1;
    return query select v_request_id, false;
    return;
  end if;

  update public.student_otp_requests r
     set consumed_at = v_now
   where r.student_number = _student_number
     and r.consumed_at is null;

  insert into public.student_otp_requests (student_number, created_at, expires_at)
  values (_student_number, v_now, v_now + interval '5 minutes')
  returning id into v_request_id;

  return query select v_request_id, true;
end;
$function$;

create or replace function public.claim_student_otp_attempt(
  _request_id uuid,
  _student_number text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  update public.student_otp_requests r
     set attempt_count = r.attempt_count + 1
   where r.id = _request_id
     and r.student_number = _student_number
     and r.consumed_at is null
     and r.expires_at > pg_catalog.clock_timestamp()
     and r.attempt_count < 5;

  return found;
end;
$function$;

create or replace function public.consume_student_otp_request(
  _request_id uuid,
  _student_number text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  update public.student_otp_requests r
     set consumed_at = pg_catalog.clock_timestamp()
   where r.id = _request_id
     and r.student_number = _student_number
     and r.consumed_at is null
     and r.expires_at > pg_catalog.clock_timestamp();

  return found;
end;
$function$;

revoke all on function public.reserve_student_otp_request(text) from public, anon, authenticated;
revoke all on function public.claim_student_otp_attempt(uuid, text) from public, anon, authenticated;
revoke all on function public.consume_student_otp_request(uuid, text) from public, anon, authenticated;
grant execute on function public.reserve_student_otp_request(text) to service_role;
grant execute on function public.claim_student_otp_attempt(uuid, text) to service_role;
grant execute on function public.consume_student_otp_request(uuid, text) to service_role;
