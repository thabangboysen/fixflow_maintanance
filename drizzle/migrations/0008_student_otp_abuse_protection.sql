create table public.student_otp_challenges (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  requested_at timestamptz not null,
  dispatch_nonce uuid not null default pg_catalog.gen_random_uuid(),
  expires_at timestamptz not null,
  safe_reissue_after timestamptz,
  provider_acknowledged_at timestamptz,
  state text not null default 'send_pending'
    check (state in (
      'send_pending',
      'active',
      'delivery_uncertain',
      'verifying',
      'verification_uncertain',
      'consumed',
      'locked',
      'expired',
      'invalidated'
    )),
  failed_attempts smallint not null default 0
    check (failed_attempts between 0 and 5),
  verification_nonce uuid,
  verification_lease_until timestamptz,
  consumed_at timestamptz,
  invalidated_at timestamptz,
  constraint student_otp_challenges_verification_lease_check
    check (
      (state = 'verifying') =
      (verification_nonce is not null and verification_lease_until is not null)
    ),
  constraint student_otp_challenges_consumed_check
    check ((state = 'consumed') = (consumed_at is not null))
);

create index student_otp_challenges_student_requested_idx
  on public.student_otp_challenges (student_id, requested_at);

create index student_otp_challenges_cleanup_idx
  on public.student_otp_challenges (expires_at, requested_at)
  where state in ('active', 'consumed', 'locked', 'expired', 'invalidated');

create unique index student_otp_challenges_one_open_per_student_idx
  on public.student_otp_challenges (student_id)
  where state in (
    'send_pending',
    'active',
    'delivery_uncertain',
    'verifying',
    'verification_uncertain',
    'locked'
  );

alter table public.student_otp_challenges enable row level security;
revoke all on table public.student_otp_challenges from public, anon, authenticated, service_role;

create or replace function public.reserve_student_otp_challenge(_student_id uuid)
returns table (request_id uuid, dispatch_nonce uuid, send_allowed boolean)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_now timestamptz;
  v_active boolean;
  v_recent_count integer;
  v_request_id uuid;
  v_dispatch_nonce uuid;
  v_safe_reissue_after timestamptz;
begin
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(_student_id::text, 0)
  );

  select s.active
    into v_active
    from public.students s
   where s.id = _student_id
   for update;

  if not found or not v_active then
    return query select null::uuid, null::uuid, false;
    return;
  end if;

  v_now := pg_catalog.clock_timestamp();

  select c.id, c.safe_reissue_after
    into v_request_id, v_safe_reissue_after
    from public.student_otp_challenges c
   where c.student_id = _student_id
     and c.state in (
       'send_pending',
       'active',
       'delivery_uncertain',
       'verifying',
       'verification_uncertain',
       'locked'
     )
   order by c.requested_at desc
   limit 1
   for update;

  if found then
    if v_safe_reissue_after is null or v_safe_reissue_after > v_now then
      return query select v_request_id, null::uuid, false;
      return;
    end if;

    update public.student_otp_challenges c
       set state = 'invalidated',
           invalidated_at = v_now,
           verification_nonce = null,
           verification_lease_until = null
     where c.id = v_request_id;
  end if;

  select pg_catalog.count(*)::integer
    into v_recent_count
    from public.student_otp_challenges c
   where c.student_id = _student_id
     and c.requested_at >= v_now - interval '1 hour';

  if v_recent_count >= 5 then
    return query select null::uuid, null::uuid, false;
    return;
  end if;

  insert into public.student_otp_challenges (
    student_id,
    requested_at,
    expires_at
  )
  values (
    _student_id,
    v_now,
    v_now + interval '5 minutes'
  )
  returning id, student_otp_challenges.dispatch_nonce
    into v_request_id, v_dispatch_nonce;

  return query select v_request_id, v_dispatch_nonce, true;
end;
$function$;

create or replace function public.finish_student_otp_dispatch(
  _request_id uuid,
  _dispatch_nonce uuid,
  _outcome text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if _outcome not in ('active', 'delivery_uncertain') then
    return false;
  end if;

  update public.student_otp_challenges c
     set state = _outcome,
         provider_acknowledged_at = case
           when _outcome = 'active' then pg_catalog.clock_timestamp()
           else null
         end,
         safe_reissue_after = case
           when _outcome = 'active'
             then pg_catalog.clock_timestamp() + interval '5 minutes'
           else null
         end
   where c.id = _request_id
     and c.dispatch_nonce = _dispatch_nonce
     and c.state = 'send_pending';

  return found;
end;
$function$;

create or replace function public.claim_student_otp_verification(_request_id uuid)
returns table (
  student_id uuid,
  student_email text,
  verification_nonce uuid
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_student_id uuid;
  v_student_email text;
  v_active boolean;
  v_state text;
  v_expires_at timestamptz;
  v_failed_attempts smallint;
  v_verification_lease_until timestamptz;
  v_nonce uuid;
  v_now timestamptz;
begin
  select c.student_id
    into v_student_id
    from public.student_otp_challenges c
   where c.id = _request_id;

  if not found then
    return;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_student_id::text, 0)
  );
  v_now := pg_catalog.clock_timestamp();

  select s.email, s.active, c.state, c.expires_at, c.failed_attempts,
         c.verification_lease_until
    into v_student_email, v_active, v_state, v_expires_at, v_failed_attempts,
         v_verification_lease_until
    from public.student_otp_challenges c
    join public.students s on s.id = c.student_id
   where c.id = _request_id
     and c.student_id = v_student_id
   for update of c, s;

  if not found or not v_active then
    update public.student_otp_challenges c
       set state = 'invalidated',
           invalidated_at = v_now,
           verification_nonce = null,
           verification_lease_until = null
     where c.id = _request_id
       and c.state <> 'consumed';
    return;
  end if;

  if v_state = 'verifying' then
    if v_verification_lease_until > v_now then
      return;
    end if;

    update public.student_otp_challenges c
       set state = 'verification_uncertain',
           verification_nonce = null,
           verification_lease_until = null
     where c.id = _request_id;
    return;
  end if;

  if v_state not in ('send_pending', 'active', 'delivery_uncertain')
     or v_expires_at <= v_now
     or v_failed_attempts >= 5 then
    return;
  end if;

  v_nonce := pg_catalog.gen_random_uuid();
  update public.student_otp_challenges c
     set state = 'verifying',
         verification_nonce = v_nonce,
         verification_lease_until = v_now + interval '30 seconds'
   where c.id = _request_id;

  return query select v_student_id, v_student_email, v_nonce;
end;
$function$;

create or replace function public.finish_student_otp_failure(
  _request_id uuid,
  _verification_nonce uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  update public.student_otp_challenges c
     set failed_attempts = c.failed_attempts + 1,
         state = case
           when c.failed_attempts + 1 >= 5 then 'locked'
           when c.safe_reissue_after is null then 'delivery_uncertain'
           else 'active'
         end,
         verification_nonce = null,
         verification_lease_until = null
   where c.id = _request_id
     and c.state = 'verifying'
     and c.verification_nonce = _verification_nonce
     and c.verification_lease_until > v_now
     and c.expires_at > v_now
     and c.failed_attempts < 5;

  return found;
end;
$function$;

create or replace function public.mark_student_otp_verification_uncertain(
  _request_id uuid,
  _verification_nonce uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  update public.student_otp_challenges c
     set state = 'verification_uncertain',
         verification_nonce = null,
         verification_lease_until = null
   where c.id = _request_id
     and c.state = 'verifying'
     and c.verification_nonce = _verification_nonce;

  return found;
end;
$function$;

create or replace function public.complete_student_otp_verification(
  _request_id uuid,
  _verification_nonce uuid,
  _student_id uuid,
  _user_id uuid,
  _verified_email text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_student public.students%rowtype;
  v_state text;
  v_challenge_student_id uuid;
  v_existing_student_id uuid;
  v_profile_role public.app_role;
  v_profile_student_id uuid;
  v_profile_staff_id uuid;
  v_now timestamptz;
begin
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(_student_id::text, 0)
  );
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(_user_id::text, 1)
  );
  v_now := pg_catalog.clock_timestamp();

  select c.student_id, c.state
    into v_challenge_student_id, v_state
    from public.student_otp_challenges c
   where c.id = _request_id
   for update;

  if not found
     or v_challenge_student_id <> _student_id
     or v_state <> 'verifying' then
    return false;
  end if;

  select c.state
    into v_state
    from public.student_otp_challenges c
   where c.id = _request_id
     and c.verification_nonce = _verification_nonce
     and c.verification_lease_until > v_now
     and c.expires_at > v_now;

  if not found then
    return false;
  end if;

  select s.*
    into v_student
    from public.students s
   where s.id = _student_id
     and s.active
   for update;

  if not found
     or pg_catalog.lower(pg_catalog.btrim(v_student.email))
        <> pg_catalog.lower(pg_catalog.btrim(_verified_email))
     or (v_student.user_id is not null and v_student.user_id <> _user_id) then
    return false;
  end if;

  select s.id
    into v_existing_student_id
    from public.students s
   where s.user_id = _user_id
     and s.id <> _student_id
   limit 1
   for update;

  if found then
    return false;
  end if;

  if exists (
    select 1
      from public.staff_accounts sa
     where sa.user_id = _user_id
  ) or exists (
    select 1
      from public.user_roles ur
     where ur.user_id = _user_id
       and ur.role <> 'student'::public.app_role
  ) then
    return false;
  end if;

  select p.role, p.student_id, p.staff_id
    into v_profile_role, v_profile_student_id, v_profile_staff_id
    from public.profiles p
   where p.id = _user_id
   for update;

  if found and (
    v_profile_role <> 'student'::public.app_role
    or v_profile_staff_id is not null
    or (v_profile_student_id is not null and v_profile_student_id <> _student_id)
  ) then
    return false;
  end if;

  update public.students s
     set user_id = _user_id
   where s.id = _student_id
     and s.active
     and (s.user_id is null or s.user_id = _user_id);
  if not found then
    return false;
  end if;

  insert into public.profiles (
    id, email, full_name, role, student_id, staff_id
  )
  values (
    _user_id, v_student.email, v_student.full_name, 'student'::public.app_role,
    _student_id, null
  )
  on conflict (id) do update
    set email = excluded.email,
        full_name = excluded.full_name,
        role = 'student'::public.app_role,
        student_id = excluded.student_id,
        staff_id = null;

  insert into public.user_roles (user_id, role)
  values (_user_id, 'student'::public.app_role)
  on conflict (user_id, role) do nothing;

  update public.student_otp_challenges c
     set state = 'consumed',
         consumed_at = v_now,
         safe_reissue_after = v_now,
         verification_nonce = null,
         verification_lease_until = null
   where c.id = _request_id
     and c.state = 'verifying'
     and c.verification_nonce = _verification_nonce
     and c.verification_lease_until > v_now
     and c.expires_at > v_now;

  return found;
end;
$function$;

create or replace function public.cleanup_student_otp_challenges(_batch_size integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_deleted integer;
  v_batch_size integer := pg_catalog.least(
    500,
    pg_catalog.greatest(1, pg_catalog.coalesce(_batch_size, 100))
  );
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  with candidates as (
    select c.id
      from public.student_otp_challenges c
     where c.state in ('active', 'consumed', 'locked', 'expired', 'invalidated')
       and c.expires_at <= v_now
       and c.safe_reissue_after is not null
       and c.safe_reissue_after <= v_now
       and c.requested_at < v_now - interval '65 minutes'
     order by c.requested_at
     for update skip locked
     limit v_batch_size
  )
  delete from public.student_otp_challenges c
   using candidates
   where c.id = candidates.id;

  get diagnostics v_deleted = row_count;
  return v_deleted;
end;
$function$;

alter function public.reserve_student_otp_challenge(uuid) owner to postgres;
alter function public.finish_student_otp_dispatch(uuid, uuid, text) owner to postgres;
alter function public.claim_student_otp_verification(uuid) owner to postgres;
alter function public.finish_student_otp_failure(uuid, uuid) owner to postgres;
alter function public.mark_student_otp_verification_uncertain(uuid, uuid) owner to postgres;
alter function public.complete_student_otp_verification(uuid, uuid, uuid, uuid, text) owner to postgres;
alter function public.cleanup_student_otp_challenges(integer) owner to postgres;

revoke all on function public.reserve_student_otp_challenge(uuid) from public, anon, authenticated;
revoke all on function public.finish_student_otp_dispatch(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.claim_student_otp_verification(uuid) from public, anon, authenticated;
revoke all on function public.finish_student_otp_failure(uuid, uuid) from public, anon, authenticated;
revoke all on function public.mark_student_otp_verification_uncertain(uuid, uuid) from public, anon, authenticated;
revoke all on function public.complete_student_otp_verification(uuid, uuid, uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.cleanup_student_otp_challenges(integer) from public, anon, authenticated;

grant execute on function public.reserve_student_otp_challenge(uuid) to service_role;
grant execute on function public.finish_student_otp_dispatch(uuid, uuid, text) to service_role;
grant execute on function public.claim_student_otp_verification(uuid) to service_role;
grant execute on function public.finish_student_otp_failure(uuid, uuid) to service_role;
grant execute on function public.mark_student_otp_verification_uncertain(uuid, uuid) to service_role;
grant execute on function public.complete_student_otp_verification(uuid, uuid, uuid, uuid, text) to service_role;
grant execute on function public.cleanup_student_otp_challenges(integer) to service_role;
