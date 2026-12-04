-- Read-only catalog assertions. Run only after migration 0006 in an isolated test database.
do $test$
declare
  workflow_column text;
  routine record;
  routine_count integer := 0;
  guard_definition text;
  guard_metadata record;
  update_column_count integer;
  update_columns name[];
begin
  foreach workflow_column in array array[
    'priority',
    'status',
    'assigned_staff_id',
    'assigned_at',
    'completion_photo_path',
    'completed_at',
    'staff_acknowledged_at',
    'closed_at',
    'closed_by',
    'verified_at',
    'verified_by',
    'reopened_at',
    'reopened_by',
    'staff_notes'
  ] loop
    if has_column_privilege(
      'authenticated',
      'public.maintenance_reports',
      workflow_column,
      'UPDATE'
    ) then
      raise exception 'authenticated retains UPDATE on workflow column %', workflow_column;
    end if;
  end loop;

  if has_table_privilege(
    'authenticated',
    'public.maintenance_reports',
    'UPDATE'
  ) then
    raise exception 'authenticated retains table-level UPDATE on maintenance_reports';
  end if;

  select count(*)::integer, array_agg(a.attname order by a.attname)
  into update_column_count, update_columns
  from pg_catalog.pg_attribute a
  where a.attrelid = 'public.maintenance_reports'::regclass
    and a.attnum > 0
    and not a.attisdropped
    and has_column_privilege(
      'authenticated',
      a.attrelid,
      a.attname,
      'UPDATE'
    );

  if update_column_count <> 1
     or update_columns is distinct from array['photo_path']::name[] then
    raise exception 'expected photo_path to be the only authenticated UPDATE column; found %',
      update_columns;
  end if;

  if not has_column_privilege(
    'authenticated',
    'public.maintenance_reports',
    'photo_path',
    'UPDATE'
  ) then
    raise exception 'authenticated lost the student photo_path UPDATE grant';
  end if;

  select p.proowner::regrole::text as owner,
         p.prosecdef as security_definer,
         p.proconfig as function_settings
  into guard_metadata
  from pg_catalog.pg_proc p
  where p.oid = 'public.guard_maintenance_report_write()'::regprocedure;
  if not found then
    raise exception 'report guard function is missing';
  end if;
  if guard_metadata.owner is distinct from 'postgres'
     or guard_metadata.security_definer is distinct from true
     or not (
       coalesce(guard_metadata.function_settings, '{}'::text[])
       @> array['search_path=""']::text[]
     ) then
    raise exception 'report guard has unexpected ownership or security settings';
  end if;

  guard_definition := pg_get_functiondef(
    'public.guard_maintenance_report_write()'::regprocedure
  );
  if guard_definition ~* '(current_setting|set_config)\s*\('
     or guard_definition ~* 'fixflow\.(management|assigned)_report_update' then
    raise exception 'report guard still trusts a caller-settable workflow setting';
  end if;

  for routine in
    select p.oid::regprocedure as signature,
           p.proowner::regrole::text as owner,
           pg_get_functiondef(p.oid) as definition,
           p.prosecdef as security_definer,
           p.proconfig as function_settings,
           has_function_privilege('authenticated', p.oid, 'EXECUTE') as authenticated_can_execute,
           has_function_privilege('anon', p.oid, 'EXECUTE') as anon_can_execute
    from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname = any (array[
        'management_acknowledge_report',
        'management_assign_report',
        'management_update_priority',
        'management_verify_report',
        'acknowledge_assigned_report',
        'update_assigned_report'
      ])
  loop
    routine_count := routine_count + 1;
    if routine.owner is distinct from 'postgres'
       or routine.security_definer is distinct from true
       or not (
         coalesce(routine.function_settings, '{}'::text[])
         @> array['search_path=""']::text[]
       )
       or routine.authenticated_can_execute is distinct from true
       or routine.anon_can_execute is distinct from false then
      raise exception 'workflow RPC % has unexpected security metadata', routine.signature;
    end if;
    if routine.definition ~* '(current_setting|set_config)\s*\('
       or routine.definition ~* 'fixflow\.(management|assigned)_report_update' then
      raise exception 'workflow RPC % still uses a caller-settable workflow setting', routine.signature;
    end if;
  end loop;

  if routine_count <> 6 then
    raise exception 'expected 6 workflow RPCs, found %', routine_count;
  end if;
end;
$test$;
