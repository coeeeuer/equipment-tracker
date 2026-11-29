-- Batch 13: keep every generator registration linked to the canonical hospital asset register.
-- The earlier batch-3 migration only linked generator rows that existed at migration time.
-- This trigger also supplies the Central Hospital ID when the current app omits hospital_id.
-- No generator-specific readings or history are moved or deleted.

begin;

create or replace function public.sync_generator_canonical_asset()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_hospital_id uuid;
  v_category_id uuid;
  v_asset_id uuid;
  v_asset_code text;
  v_status text;
begin
  -- The current application is deployed for Central Hospital and does not send hospital_id.
  if new.hospital_id is null then
    select h.id
      into v_hospital_id
    from public.hospitals h
    where h.slug = 'central-hospital';

    if v_hospital_id is null then
      raise exception 'Central Hospital is not configured in the hospital directory';
    end if;

    new.hospital_id := v_hospital_id;
  end if;

  if tg_op = 'UPDATE' and new.hospital_id is distinct from old.hospital_id then
    raise exception 'A generator cannot be reassigned to another hospital';
  end if;

  select c.id
    into v_category_id
  from public.asset_categories c
  where c.hospital_id = new.hospital_id
    and c.code = 'POWER';

  if v_category_id is null then
    raise exception 'Power infrastructure asset category is missing for this hospital';
  end if;

  v_asset_code := 'GEN-' || new.asset_code;
  v_status := case new.operational_status
    when 'operational' then 'in_service'
    when 'under_maintenance' then 'under_maintenance'
    when 'out_of_service' then 'out_of_service'
    when 'retired' then 'retired'
    else 'unknown'
  end;

  if new.asset_id is null then
    -- Reuse only a matching canonical generator asset that is not linked to another generator.
    select a.id
      into v_asset_id
    from public.assets a
    where a.hospital_id = new.hospital_id
      and a.asset_code = v_asset_code;

    if v_asset_id is not null then
      if exists (
        select 1 from public.generators g
        where g.asset_id = v_asset_id
          and g.id <> new.id
      ) then
        raise exception 'Canonical asset code % is already linked to another generator', v_asset_code;
      end if;

      update public.assets a
      set name = new.name,
          category_id = v_category_id,
          asset_kind = 'infrastructure',
          manufacturer = nullif(new.manufacturer, ''),
          model = nullif(new.model, ''),
          serial_number = nullif(new.serial_number, ''),
          operational_status = v_status,
          critical = true,
          retired_at = case when v_status = 'retired' then coalesce(a.retired_at, now()) else null end,
          updated_at = now()
      where a.id = v_asset_id
        and a.hospital_id = new.hospital_id;
    else
      insert into public.assets (
        hospital_id, asset_code, name, category_id, asset_kind,
        manufacturer, model, serial_number, operational_status,
        critical, notes, created_by
      ) values (
        new.hospital_id, v_asset_code, new.name, v_category_id, 'infrastructure',
        nullif(new.manufacturer, ''), nullif(new.model, ''), nullif(new.serial_number, ''),
        v_status, true,
        'Canonical asset record linked to the specialist generator register. Generator-specific specifications and history remain in the generators module.',
        auth.uid()
      )
      returning id into v_asset_id;
    end if;

    new.asset_id := v_asset_id;
  else
    if exists (
      select 1 from public.generators g
      where g.asset_id = new.asset_id
        and g.id <> new.id
    ) then
      raise exception 'Canonical asset is already linked to another generator';
    end if;

    update public.assets a
    set asset_code = v_asset_code,
        name = new.name,
        category_id = v_category_id,
        asset_kind = 'infrastructure',
        manufacturer = nullif(new.manufacturer, ''),
        model = nullif(new.model, ''),
        serial_number = nullif(new.serial_number, ''),
        operational_status = v_status,
        critical = true,
        retired_at = case when v_status = 'retired' then coalesce(a.retired_at, now()) else null end,
        updated_at = now()
    where a.id = new.asset_id
      and a.hospital_id = new.hospital_id;

    if not found then
      raise exception 'The generator canonical asset link is invalid for this hospital';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists generators_sync_canonical_asset on public.generators;
create trigger generators_sync_canonical_asset
before insert or update of
  asset_code, name, manufacturer, model, serial_number,
  operational_status, hospital_id, asset_id
on public.generators
for each row
execute function public.sync_generator_canonical_asset();

-- Trigger-only function; it is not a public RPC endpoint.
revoke all on function public.sync_generator_canonical_asset() from public, anon, authenticated;

commit;
