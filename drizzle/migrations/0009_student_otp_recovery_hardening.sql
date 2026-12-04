drop index public.student_otp_challenges_cleanup_idx;

create index student_otp_challenges_cleanup_idx
  on public.student_otp_challenges (expires_at, requested_at)
  where state in (
    'send_pending',
    'active',
    'delivery_uncertain',
    'verifying',
    'verification_uncertain',
    'consumed',
    'locked',
    'expired',
    'invalidated'
  );

do $migration$
begin
  if exists (
    select 1
      from public.student_otp_challenges c
     where (c.state = 'verifying'
            and (c.verification_nonce is null
                 or c.verification_lease_until is null))
        or (c.state <> 'verifying'
            and (c.verification_nonce is not null
                 or c.verification_lease_until is not null))
  ) then
    raise exception
      'Cannot harden student OTP verification lease constraint: inconsistent challenge rows require review.'
      using errcode = '23514';
  end if;
end;
$migration$;

alter table public.student_otp_challenges
  add constraint student_otp_challenges_verification_lease_check_strict
  check (
    (state = 'verifying'
      and verification_nonce is not null
      and verification_lease_until is not null)
    or
    (state <> 'verifying'
      and verification_nonce is null
      and verification_lease_until is null)
  ) not valid;

alter table public.student_otp_challenges
  validate constraint student_otp_challenges_verification_lease_check_strict;

alter table public.student_otp_challenges
  drop constraint student_otp_challenges_verification_lease_check;

alter table public.student_otp_challenges
  rename constraint student_otp_challenges_verification_lease_check_strict
  to student_otp_challenges_verification_lease_check;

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
  v_state text;
  v_safe_reissue_after timestamptz;
  v_expires_at timestamptz;
  v_verification_lease_until timestamptz;
  v_recovery_after timestamptz;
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

  select c.id, c.state, c.safe_reissue_after, c.expires_at,
         c.verification_lease_until
    into v_request_id, v_state, v_safe_reissue_after, v_expires_at,
         v_verification_lease_until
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
    if v_state = 'verifying'
       and v_verification_lease_until > v_now then
      return query select v_request_id, null::uuid, false;
      return;
    end if;

    v_recovery_after := greatest(
      coalesce(v_safe_reissue_after, v_expires_at),
      v_expires_at
    );
    if v_recovery_after > v_now then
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
           else c.expires_at
         end
   where c.id = _request_id
     and c.dispatch_nonce = _dispatch_nonce
     and c.state = 'send_pending';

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
  v_batch_size integer := least(
    500,
    greatest(1, coalesce(_batch_size, 100))
  );
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  with candidates as (
    select c.id
      from public.student_otp_challenges c
     where c.state in (
       'send_pending',
       'active',
       'delivery_uncertain',
       'verifying',
       'verification_uncertain',
       'consumed',
       'locked',
       'expired',
       'invalidated'
     )
       and c.expires_at <= v_now
       and greatest(
         coalesce(c.safe_reissue_after, c.expires_at),
         c.expires_at
       ) <= v_now
       and c.requested_at < v_now - interval '65 minutes'
       and (
         c.verification_lease_until is null
         or c.verification_lease_until <= v_now
       )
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
alter function public.cleanup_student_otp_challenges(integer) owner to postgres;

revoke all on function public.reserve_student_otp_challenge(uuid) from public, anon, authenticated;
revoke all on function public.finish_student_otp_dispatch(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.cleanup_student_otp_challenges(integer) from public, anon, authenticated;

grant execute on function public.reserve_student_otp_challenge(uuid) to service_role;
grant execute on function public.finish_student_otp_dispatch(uuid, uuid, text) to service_role;
grant execute on function public.cleanup_student_otp_challenges(integer) to service_role;
