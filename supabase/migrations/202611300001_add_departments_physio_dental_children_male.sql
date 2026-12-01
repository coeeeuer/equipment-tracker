-- Add four wards/departments requested by Central Hospital Biomedical Engineering.
-- Each department also gets a same-named location, matching the existing pattern.
-- Safe to run more than once. Two statements: the second must see the first's rows.
insert into public.departments (hospital_id, name, department_type)
select h.hospital_id, n.name, n.department_type
from (select hospital_id from public.departments order by created_at limit 1) h
cross join (values ('Male Ward','ward'), ('Physiotherapy','department'), ('Dental Clinic','department'), ('Children Ward','ward')) n(name, department_type)
on conflict (hospital_id, name) do nothing;

insert into public.hospital_locations (hospital_id, department_id, name, location_type)
select d.hospital_id, d.id, d.name, d.department_type
from public.departments d
where d.name in ('Male Ward','Physiotherapy','Dental Clinic','Children Ward')
  and not exists (select 1 from public.hospital_locations l where l.hospital_id = d.hospital_id and l.name = d.name);
