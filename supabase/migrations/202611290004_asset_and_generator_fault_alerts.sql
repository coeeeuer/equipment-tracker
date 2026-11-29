-- Push alerts for new hospital-asset faults and new generator faults.
--
-- WHY: faults reported through an asset QR label are saved in asset_work_orders,
-- and generator faults in generator_faults. Neither table sent an alert; only the
-- original "faults" table did, so Biomedical Engineering was never notified.
--
-- BEFORE USING ON A NEW DATABASE: replace REPLACE_WITH_NTFY_TOPIC below with your
-- private ntfy topic. The topic is a secret (anyone who knows it can read or post
-- alerts), so it is not stored in this public repository. If public.ntfy_topic()
-- already exists, this file leaves it alone.

do $do$
begin
  if to_regprocedure('public.ntfy_topic()') is null then
    execute $fn$
      create function public.ntfy_topic()
      returns text language sql immutable set search_path to '' as $body$
        select 'REPLACE_WITH_NTFY_TOPIC'::text
      $body$
    $fn$;
  end if;
end
$do$;

-- New fault on a hospital asset (asset QR label reports and engineer-entered faults).
create or replace function public.notify_new_asset_fault()
returns trigger language plpgsql security definer set search_path to '' as $body$
declare
  a record;
  urgent boolean;
begin
  if new.work_order_type <> 'fault' then return new; end if;
  begin
    select x.asset_code, x.name, x.critical, coalesce(d.name,'Department not assigned') as dept
      into a
    from public.assets x
    left join public.departments d on d.id = x.department_id
    where x.id = new.asset_id;

    urgent := coalesce(a.critical,false) or new.priority in ('urgent','high');

    perform net.http_post(
      url := 'https://ntfy.sh/',
      body := jsonb_build_object(
        'topic', public.ntfy_topic(),
        'title', case when coalesce(a.critical,false) then 'CRITICAL fault: ' else 'Fault: ' end
                 || coalesce(a.name, 'asset') || ' (' || coalesce(a.dept,'') || ')',
        'message', left(new.description, 300)
                   || case when coalesce(new.reporter_name,'') <> '' then ' - ' || new.reporter_name else '' end,
        'priority', case when urgent then 5 else 3 end,
        'tags', jsonb_build_array(case when urgent then 'rotating_light' else 'warning' end),
        'click', 'https://equipment-tracker-coral.vercel.app/#/asset/' || new.asset_id::text
      )
    );
  exception when others then
    null; -- an alert problem must never block saving the fault report
  end;
  return new;
end;
$body$;

-- New fault on a generator.
create or replace function public.notify_new_generator_fault()
returns trigger language plpgsql security definer set search_path to '' as $body$
declare g record;
begin
  begin
    select x.name, x.asset_code into g from public.generators x where x.id = new.generator_id;
    perform net.http_post(
      url := 'https://ntfy.sh/',
      body := jsonb_build_object(
        'topic', public.ntfy_topic(),
        'title', 'Generator fault: ' || coalesce(g.name, 'generator'),
        'message', left(new.description, 300)
                   || case when coalesce(new.reported_by,'') <> '' then ' - ' || new.reported_by else '' end,
        'priority', case when new.priority = 'Urgent' then 5 else 3 end,
        'tags', jsonb_build_array(case when new.priority = 'Urgent' then 'rotating_light' else 'warning' end),
        'click', 'https://equipment-tracker-coral.vercel.app/#/generator/' || new.generator_id::text
      )
    );
  exception when others then
    null;
  end;
  return new;
end;
$body$;

-- Alert functions must not be callable by app users or the public.
revoke all on function public.notify_new_asset_fault() from public, anon, authenticated;
revoke all on function public.notify_new_generator_fault() from public, anon, authenticated;
revoke all on function public.ntfy_topic() from public, anon, authenticated;

do $do$
begin
  if not exists (select 1 from pg_trigger where tgname='asset_work_orders_notify_new_fault' and tgrelid='public.asset_work_orders'::regclass) then
    create trigger asset_work_orders_notify_new_fault
      after insert on public.asset_work_orders
      for each row execute function public.notify_new_asset_fault();
  end if;
  if not exists (select 1 from pg_trigger where tgname='generator_faults_notify_new_fault' and tgrelid='public.generator_faults'::regclass) then
    create trigger generator_faults_notify_new_fault
      after insert on public.generator_faults
      for each row execute function public.notify_new_generator_fault();
  end if;
end
$do$;
