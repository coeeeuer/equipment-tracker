-- Batch 14: generators are administratively owned by Biomedical Engineering.
-- Physical installation location remains in generators.location; this department is
-- the responsible unit and is also reflected on the canonical asset QR record.

begin;

alter table public.generators
  add column if not exists responsible_department_id uuid;

-- Ensure the responsible unit exists in the Central Hospital department directory.
insert into public.departments (hospital_id, name, department_type, active)
select h.id, 'Biomedical Engineering', 'department', true
from public.hospitals h
where h.slug = 'central-hospital'
on conflict (hospital_id, name) do update
  set department_type = 'department',
      active = true,
      updated_at = now();

update public.generators g
set responsible_department_id = d.id
from public.departments d
join public.hospitals h on h.id = d.hospital_id
where h.slug = 'central-hospital'
  and d.name = 'Biomedical Engineering'
  and g.hospital_id = h.id
  and g.responsible_department_id is distinct from d.id;

-- Composite FK prevents accidentally assigning a generator to another hospital's unit.
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'generators_responsible_department_hospital_fk'
      and conrelid = 'public.generators'::regclass
  ) then
    alter table public.generators
      add constraint generators_responsible_department_hospital_fk
      foreign key (responsible_department_id, hospital_id)
      references public.departments(id, hospital_id)
      on delete restrict;
  end if;
end;
$$;

create index if not exists generators_hospital_responsible_department_idx
  on public.generators(hospital_id, responsible_department_id);

-- Backfill the QR-facing canonical asset department for already registered generators.
update public.assets a
set department_id = g.responsible_department_id,
    updated_at = now()
from public.generators g
where g.asset_id = a.id
  and g.responsible_department_id is not null
  and a.department_id is distinct from g.responsible_department_id;

create or replace function public.assign_generator_responsible_department()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_department_id uuid;
begin
  select d.id
    into v_department_id
  from public.departments d
  where d.hospital_id = new.hospital_id
    and d.name = 'Biomedical Engineering'
    and d.active = true;

  if v_department_id is null then
    raise exception 'Biomedical Engineering is missing from the hospital department directory';
  end if;

  new.responsible_department_id := v_department_id;
  return new;
end;
$$;

drop trigger if exists generators_z_assign_responsible_department on public.generators;
create trigger generators_z_assign_responsible_department
before insert or update of hospital_id, responsible_department_id
on public.generators
for each row
execute function public.assign_generator_responsible_department();

create or replace function public.sync_generator_department_to_asset()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.asset_id is not null and new.responsible_department_id is not null then
    update public.assets
    set department_id = new.responsible_department_id,
        updated_at = now()
    where id = new.asset_id
      and hospital_id = new.hospital_id;

    if not found then
      raise exception 'Could not assign the generator canonical asset to Biomedical Engineering';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists generators_sync_department_to_asset on public.generators;
create trigger generators_sync_department_to_asset
after insert or update of hospital_id, asset_id, responsible_department_id
on public.generators
for each row
execute function public.sync_generator_department_to_asset();


-- Prevent the generic asset-transfer workflow from moving a generator's
-- canonical QR asset into a ward. Generator ownership is fixed to Biomedical
-- Engineering; the physical installation location is maintained separately.
create or replace function public.protect_generator_asset_department()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_responsible_department_id uuid;
begin
  select g.responsible_department_id
    into v_responsible_department_id
  from public.generators g
  where g.asset_id = old.id
    and g.hospital_id = old.hospital_id;

  if found and new.department_id is distinct from v_responsible_department_id then
    raise exception 'Generator assets must remain assigned to Biomedical Engineering';
  end if;

  return new;
end;
$$;

drop trigger if exists assets_protect_generator_department on public.assets;
create trigger assets_protect_generator_department
before update of department_id on public.assets
for each row
execute function public.protect_generator_asset_department();

revoke all on function public.protect_generator_asset_department() from public, anon, authenticated;

-- These functions are trigger-only, not callable as public RPC endpoints.
revoke all on function public.assign_generator_responsible_department() from public, anon, authenticated;
revoke all on function public.sync_generator_department_to_asset() from public, anon, authenticated;

commit;
