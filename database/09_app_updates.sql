-- =====================================================================
-- DayClose+ (Flutter app): list of published versions + public folder
-- for the update files. Only the owner can publish.
-- =====================================================================
create table if not exists public.app_versions (
  id bigserial primary key,
  platform text not null check (platform in ('windows', 'android')),
  version text not null,
  build int not null,
  url text not null,
  notes text,
  required boolean not null default false,
  created_at timestamptz not null default now(),
  unique (platform, build)
);
alter table public.app_versions enable row level security;
grant select on public.app_versions to anon, authenticated;
grant insert, update, delete on public.app_versions to authenticated;
grant usage, select on sequence public.app_versions_id_seq to authenticated;
drop policy if exists versions_read on public.app_versions;
create policy versions_read on public.app_versions for select to anon, authenticated using (true);
drop policy if exists versions_write on public.app_versions;
create policy versions_write on public.app_versions for all to authenticated
  using (public.my_role() = 'owner') with check (public.my_role() = 'owner');

insert into storage.buckets (id, name, public) values ('releases', 'releases', true)
on conflict (id) do update set public = true;
drop policy if exists "dc owner reads releases" on storage.objects;
create policy "dc owner reads releases" on storage.objects for select to authenticated
  using (bucket_id = 'releases' and public.my_role() = 'owner');
drop policy if exists "dc owner uploads releases" on storage.objects;
create policy "dc owner uploads releases" on storage.objects for insert to authenticated
  with check (bucket_id = 'releases' and public.my_role() = 'owner');
drop policy if exists "dc owner updates releases" on storage.objects;
create policy "dc owner updates releases" on storage.objects for update to authenticated
  using (bucket_id = 'releases' and public.my_role() = 'owner');
drop policy if exists "dc owner deletes releases" on storage.objects;
create policy "dc owner deletes releases" on storage.objects for delete to authenticated
  using (bucket_id = 'releases' and public.my_role() = 'owner');
