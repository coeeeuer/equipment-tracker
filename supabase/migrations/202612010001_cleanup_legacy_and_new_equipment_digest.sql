-- Remove the legacy device app objects (all tables were empty) and rebuild the
-- equipment part of the daily digest on assets / asset_work_orders.
-- `locations` is NOT legacy: the app uses it for rooms.

-- 1. Legacy tables (their triggers go with them).
drop table if exists public.services;
drop table if exists public.faults;
drop table if exists public.audits;
drop table if exists public.devices;

-- 2. Legacy functions.
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig
    from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('get_device_public','get_device_public_v2','report_fault','notify_new_fault','sync_legacy_history_asset_id')
  loop
    execute 'drop function ' || f.sig;
  end loop;
end $$;

-- 3. Anonymous photo upload (the app does not upload fault photos).
drop policy if exists "anyone can upload fault photos" on storage.objects;

-- 4. Digest: build the text in one function, send it from another.
create or replace function public.build_equipment_digest()
returns jsonb
language plpgsql
stable
set search_path = public
as $$
declare
  today date := (now() at time zone 'Africa/Lagos')::date;
  open_n int; open_txt text;
  overdue_n int; overdue_txt text;
  soon_n int; soon_txt text;
  warr_n int; warr_txt text;
  msg text := '';
begin
  -- Open faults and repairs on non-generator equipment (generators have their own digest).
  select count(*), string_agg(a.name || ' (' || a.asset_code || ')', ', ' order by w.reported_at)
    into open_n, open_txt
  from asset_work_orders w
  join assets a on a.id = w.asset_id
  where w.work_order_type in ('fault','repair')
    and w.status in ('open','in_progress','awaiting_parts')
    and a.retired_at is null
    and not exists (select 1 from generators g where g.asset_id = a.id);

  -- Next due dates: latest completed job per asset and type, plus open scheduled jobs.
  with latest as (
    select distinct on (w.asset_id, w.work_order_type) w.asset_id, w.next_due_date as due
    from asset_work_orders w
    where w.status = 'completed' and w.next_due_date is not null
      and w.work_order_type in ('preventive_maintenance','calibration','safety_test','inspection')
    order by w.asset_id, w.work_order_type, w.completed_at desc nulls last
  ), scheduled as (
    select w.asset_id, w.scheduled_for as due
    from asset_work_orders w
    where w.status in ('open','in_progress','awaiting_parts') and w.scheduled_for is not null
      and w.work_order_type in ('preventive_maintenance','calibration','safety_test','inspection')
  ), dues as (
    select asset_id, min(due) as due from (select * from latest union all select * from scheduled) u group by asset_id
  ), x as (
    select a.name || ' (' || a.asset_code || ')' as label, d.due
    from dues d join assets a on a.id = d.asset_id
    where a.retired_at is null and not exists (select 1 from generators g where g.asset_id = a.id)
  )
  select count(*) filter (where due < today),
         string_agg(label, ', ' order by due) filter (where due < today),
         count(*) filter (where due >= today and due <= today + 7),
         string_agg(label, ', ' order by due) filter (where due >= today and due <= today + 7)
    into overdue_n, overdue_txt, soon_n, soon_txt
  from x;

  select count(*), string_agg(a.name || ' (' || to_char(a.warranty_until, 'DD Mon') || ')', ', ' order by a.warranty_until)
    into warr_n, warr_txt
  from assets a
  where a.retired_at is null and a.warranty_until between today and today + 60;

  if coalesce(open_n,0) + coalesce(overdue_n,0) + coalesce(soon_n,0) + coalesce(warr_n,0) = 0 then
    return null;
  end if;

  if overdue_n > 0 then msg := msg || overdue_n || ' service(s) overdue: ' || left(overdue_txt, 300) || E'\n'; end if;
  if soon_n > 0 then msg := msg || soon_n || ' due in the next 7 days: ' || left(soon_txt, 250) || E'\n'; end if;
  if open_n > 0 then msg := msg || open_n || ' open fault(s): ' || left(open_txt, 250) || E'\n'; end if;
  if warr_n > 0 then msg := msg || warr_n || ' warranty ending within 60 days: ' || left(warr_txt, 200); end if;

  return jsonb_build_object('message', trim(trailing E'\n' from msg), 'priority', case when overdue_n > 0 then 4 else 3 end);
end;
$$;

create or replace function public.send_daily_digest()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare d jsonb := public.build_equipment_digest();
begin
  if d is null then return; end if;
  perform net.http_post(
    url := 'https://ntfy.sh/',
    body := jsonb_build_object(
      'topic', public.ntfy_topic(),
      'title', 'Morning equipment check',
      'message', d->>'message',
      'priority', (d->>'priority')::int,
      'tags', jsonb_build_array('calendar'),
      'click', 'https://equipment-tracker-coral.vercel.app/'
    )
  );
end;
$$;

-- The digest functions are for the scheduler only; nobody should trigger them over the API.
revoke execute on function public.build_equipment_digest() from public, anon, authenticated;
revoke execute on function public.send_daily_digest() from public, anon, authenticated;
revoke execute on function public.send_generator_maintenance_digest() from public, anon, authenticated;
revoke execute on function public.send_daily_equipment_and_generator_digest() from public, anon, authenticated;
