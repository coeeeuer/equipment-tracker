-- Sign-up requires a member code. The code itself is NOT stored here: only its
-- SHA-256 hash lives in public.member_codes (inserted manually, never via the repo).
create table if not exists public.member_codes (
  code_hash text primary key,
  role text not null check (role in ('biomedical','viewer','maintenance','department_officer')),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.member_codes enable row level security;
revoke all on public.member_codes from anon, authenticated;

create or replace function public.enforce_member_code()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare v_code text; v_role text;
begin
  v_code := upper(btrim(coalesce(new.raw_user_meta_data->>'member_code', '')));
  select role into v_role from public.member_codes
   where active and code_hash = encode(sha256(convert_to(v_code, 'UTF8')), 'hex');
  if v_role is null then
    raise exception 'Invalid member code';
  end if;
  insert into public.app_user_roles (user_id, role) values (new.id, v_role) on conflict do nothing;
  return new;
end;
$$;
revoke execute on function public.enforce_member_code() from public, anon, authenticated;

drop trigger if exists enforce_member_code on auth.users;
create trigger enforce_member_code after insert on auth.users
  for each row execute function public.enforce_member_code();
