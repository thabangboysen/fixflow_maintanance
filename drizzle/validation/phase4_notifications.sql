-- Read-only Phase 4 notification deployment checks.
select
  t.tablename,
  t.rowsecurity
from pg_tables t
where t.schemaname = 'public'
  and t.tablename in ('notifications', 'notification_preferences')
order by t.tablename;

select
  p.tablename,
  p.policyname,
  p.cmd,
  p.roles,
  p.qual,
  p.with_check
from pg_policies p
where p.schemaname = 'public'
  and p.tablename in ('notifications', 'notification_preferences')
order by p.tablename, p.policyname;

select
  c.relname as table_name,
  t.tgname as trigger_name,
  t.tgenabled as enabled
from pg_trigger t
join pg_class c on c.oid = t.tgrelid
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and not t.tgisinternal
  and t.tgname in (
    'maintenance_reports_notifications',
    'report_private_notes_notifications'
  )
order by c.relname, t.tgname;

select
  pubname,
  schemaname,
  tablename
from pg_publication_tables
where schemaname = 'public'
  and tablename = 'notifications';

select event_type, count(*) as notification_count
from public.notifications
group by event_type
order by event_type;
