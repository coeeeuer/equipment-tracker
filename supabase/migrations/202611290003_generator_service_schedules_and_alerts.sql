-- Generator maintenance schedules and alerts.
--
-- WHY THIS FILE EXISTS
-- These objects were originally created by hand in the live Supabase project and
-- were never saved in the repository. This migration records them so the
-- database can be rebuilt from the repo. Everything is "create if missing", so
-- running it against the live project changes nothing.
--
-- BEFORE USING ON A NEW DATABASE
-- Replace REPLACE_WITH_NTFY_TOPIC (twice below) with your private ntfy topic.
-- The topic is a secret: anyone who knows it can read or post alerts, so it is
-- deliberately NOT stored in this public repository.

create table if not exists public.generator_service_schedules (
  id uuid primary key default gen_random_uuid(),
  generator_id uuid not null references public.generators(id) on delete cascade,
  schedule_code text not null,
  task_name text not null,
  interval_hours integer,
  interval_months integer,
  interval_days integer,
  applies_when text,
  source_reference text not null,
  last_completed_date date,
  last_completed_hours numeric,
  next_due_date date,
  next_due_hours numeric,
  notes text,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_notified_at timestamptz,
  constraint generator_service_schedule_code_unique unique (generator_id, schedule_code),
  constraint generator_service_schedule_positive_intervals check (
    (interval_hours is null or interval_hours > 0)
    and (interval_months is null or interval_months > 0)
    and (interval_days is null or interval_days > 0)
  )
);

create index if not exists generator_service_schedules_due_idx
  on public.generator_service_schedules (generator_id, active, next_due_date, next_due_hours);

alter table public.generator_service_schedules enable row level security;

do $do$
begin
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='generator_service_schedules' and policyname='generator_service_schedules_select') then
    create policy generator_service_schedules_select on public.generator_service_schedules
      for select to authenticated using (public.has_app_role(array['admin','biomedical','viewer']));
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='generator_service_schedules' and policyname='generator_service_schedules_insert') then
    create policy generator_service_schedules_insert on public.generator_service_schedules
      for insert to authenticated with check (public.has_app_role(array['admin','biomedical']));
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='generator_service_schedules' and policyname='generator_service_schedules_update') then
    create policy generator_service_schedules_update on public.generator_service_schedules
      for update to authenticated using (public.has_app_role(array['admin','biomedical']))
      with check (public.has_app_role(array['admin','biomedical']));
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='generator_service_schedules' and policyname='generator_service_schedules_delete') then
    create policy generator_service_schedules_delete on public.generator_service_schedules
      for delete to authenticated using (public.has_app_role(array['admin','biomedical']));
  end if;
end
$do$;

-- Completing preventive maintenance recalculates the next due date and hour meter.
do $do$
begin
  if to_regprocedure('public.apply_generator_preventive_service()') is null then
    execute $fn$
      create function public.apply_generator_preventive_service()
      returns trigger language plpgsql security definer set search_path to 'public' as $body$
      begin
        if new.service_type='Preventive maintenance' then
          update public.generator_service_schedules
          set last_completed_date=new.service_date,
              last_completed_hours=new.hour_meter_reading,
              next_due_date=case when interval_months is not null then (new.service_date + make_interval(months=>interval_months))::date else null end,
              next_due_hours=case when interval_hours is not null and new.hour_meter_reading is not null then new.hour_meter_reading + interval_hours else null end,
              last_notified_at=null,
              updated_at=now()
          where generator_id=new.generator_id and schedule_code='routine-maintenance' and active=true;

          if new.hour_meter_reading is not null then
            update public.generators
            set hour_meter_reading=new.hour_meter_reading,
                hour_meter_recorded_at=now(),
                updated_at=now()
            where id=new.generator_id;
          end if;
        end if;
        return new;
      end;
      $body$
    $fn$;
  end if;
end
$do$;

-- Sends an ntfy alert for schedules that have reached their date or hour limit.
do $do$
begin
  if to_regprocedure('public.send_generator_maintenance_digest()') is null then
    execute $fn$
      create function public.send_generator_maintenance_digest()
      returns void language plpgsql security definer set search_path to 'public' as $body$
      declare
        today_local date := (now() at time zone 'Africa/Lagos')::date;
        due_lines text;
        due_count integer;
        first_generator_id uuid;
      begin
        select count(*),
               string_agg(
                 g.name || ' (GEN-' || g.asset_code || '): ' ||
                 case
                   when s.next_due_date is not null and s.next_due_date <= today_local
                        and s.next_due_hours is not null and g.hour_meter_reading is not null
                        and g.hour_meter_reading >= s.next_due_hours
                     then 'date and hour limit reached'
                   when s.next_due_date is not null and s.next_due_date <= today_local
                     then 'calendar interval reached'
                   else 'hour-meter interval reached'
                 end,
                 E'\n' order by g.asset_code
               ),
               (array_agg(g.id order by g.asset_code))[1]
          into due_count, due_lines, first_generator_id
        from public.generator_service_schedules s
        join public.generators g on g.id = s.generator_id
        where s.active and s.last_notified_at is null
          and (
            (s.next_due_date is not null and s.next_due_date <= today_local)
            or
            (s.next_due_hours is not null and g.hour_meter_reading is not null and g.hour_meter_reading >= s.next_due_hours)
          );

        if coalesce(due_count,0)=0 then return; end if;

        perform net.http_post(
          url := 'https://ntfy.sh/',
          body := jsonb_build_object(
            'topic','REPLACE_WITH_NTFY_TOPIC',
            'title','Generator maintenance due',
            'message',due_lines,
            'priority',4,
            'tags',jsonb_build_array('wrench','calendar'),
            'click','https://equipment-tracker-coral.vercel.app/#/generator/' || first_generator_id::text
          )
        );

        update public.generator_service_schedules s
        set last_notified_at=now(), updated_at=now()
        from public.generators g
        where g.id=s.generator_id and s.active and s.last_notified_at is null
          and (
            (s.next_due_date is not null and s.next_due_date <= today_local)
            or
            (s.next_due_hours is not null and g.hour_meter_reading is not null and g.hour_meter_reading >= s.next_due_hours)
          );
      end;
      $body$
    $fn$;
  end if;
end
$do$;

-- Re-checks maintenance alerts whenever a generator's hour meter changes.
do $do$
begin
  if to_regprocedure('public.notify_generator_maintenance_on_meter_change()') is null then
    execute $fn$
      create function public.notify_generator_maintenance_on_meter_change()
      returns trigger language plpgsql security definer set search_path to 'public' as $body$
      begin
        if new.hour_meter_reading is distinct from old.hour_meter_reading then
          perform public.send_generator_maintenance_digest();
        end if;
        return new;
      end;
      $body$
    $fn$;
  end if;
end
$do$;

-- The daily job calls the original equipment digest (send_daily_digest(), which
-- predates this repository) and then the generator digest. The wrapper is only
-- created when the original digest function exists.
do $do$
begin
  if to_regprocedure('public.send_daily_equipment_and_generator_digest()') is null
     and to_regprocedure('public.send_daily_digest()') is not null then
    execute $fn$
      create function public.send_daily_equipment_and_generator_digest()
      returns void language plpgsql security definer set search_path to 'public' as $body$
      begin
        perform public.send_daily_digest();
        perform public.send_generator_maintenance_digest();
      end;
      $body$
    $fn$;
  end if;
end
$do$;

do $do$
begin
  if not exists (select 1 from pg_trigger where tgname='generator_preventive_service_updates_schedule' and tgrelid='public.generator_maintenance'::regclass) then
    create trigger generator_preventive_service_updates_schedule
      after insert on public.generator_maintenance
      for each row execute function public.apply_generator_preventive_service();
  end if;
  if not exists (select 1 from pg_trigger where tgname='generators_notify_maintenance_due_on_meter_change' and tgrelid='public.generators'::regclass) then
    create trigger generators_notify_maintenance_due_on_meter_change
      after update of hour_meter_reading on public.generators
      for each row execute function public.notify_generator_maintenance_on_meter_change();
  end if;
end
$do$;

-- These functions send notifications and must not be callable by app users.
revoke all on function public.apply_generator_preventive_service() from public, anon, authenticated;
revoke all on function public.send_generator_maintenance_digest() from public, anon, authenticated;
revoke all on function public.notify_generator_maintenance_on_meter_change() from public, anon, authenticated;

-- Daily check at 06:00 UTC (07:00 in Lagos). Only where pg_cron is installed.
do $do$
declare job_exists boolean;
begin
  if to_regnamespace('cron') is not null
     and to_regprocedure('public.send_daily_equipment_and_generator_digest()') is not null then
    execute 'select exists (select 1 from cron.job where jobname = ''equipment-daily-digest'')' into job_exists;
    if not job_exists then
      execute 'select cron.schedule(''equipment-daily-digest'', ''0 6 * * *'', ''select public.send_daily_equipment_and_generator_digest();'')';
    end if;
  end if;
end
$do$;

-- Routine maintenance schedule for the P150-5 generator, as configured live.
-- The 500-hour / 12-month interval and its source note are UNVERIFIED against the
-- manufacturer manual: confirm before relying on it as hospital policy.
insert into public.generator_service_schedules
  (generator_id, schedule_code, task_name, interval_hours, interval_months, applies_when, source_reference, notes)
select g.id, 'routine-maintenance', 'Routine preventive maintenance', 500, 12,
       'Perform at whichever limit is reached first: 12 months or 500 operating hours.',
       'FG Wilson P150-5 official product page (1100 Series engine: 500-hour service intervals); FG Wilson P-Series Operator Manual, Preventative Maintenance Interval Schedule: Every Twelve Months or 500 Hours.',
       ''
from public.generators g
where g.model = 'P150-5'
on conflict (generator_id, schedule_code) do nothing;
