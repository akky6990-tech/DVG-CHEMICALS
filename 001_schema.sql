create extension if not exists pg_trgm;
create schema if not exists private;

create table public.profiles (
  id uuid primary key references auth.users(id),
  full_name text not null,
  role text not null check (role in ('admin','security','office')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now());

create table public.products (
  id uuid primary key default gen_random_uuid(),
  name text not null unique, category text not null,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now());

create table public.materials (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products,
  name text not null check (btrim(name) <> ''),
  material_type text not null check (material_type in ('raw_material','finished_goods')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique (id, product_id));
create unique index on public.materials (product_id, lower(btrim(name)));

create table public.parties (
  id uuid primary key default gen_random_uuid(),
  name text not null check (btrim(name) <> ''),
  mobile text check (mobile ~ '^[6-9][0-9]{9}$'),
  address text, gst_number text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now());
create unique index on public.parties (lower(regexp_replace(name,'\s+','','g')));
create unique index on public.parties (upper(gst_number)) where gst_number <> '';
create index on public.parties using gin (name gin_trgm_ops);
create index on public.parties (mobile);

create table public.inward_entries (
  id uuid primary key,
  entry_no bigint generated always as identity unique,
  entry_date date generated always as ((created_at at time zone 'Asia/Kolkata')::date) stored,
  invoice_status text not null check (invoice_status in ('available','pending')),
  invoice_number text,
  party_id uuid not null references public.parties,
  product_id uuid not null references public.products,
  material_id uuid not null,
  party_weight numeric(12,3) not null check (party_weight > 0),
  factory_weight numeric(12,3) not null check (factory_weight > 0),
  driver_name text not null check (btrim(driver_name) <> ''),
  driver_mobile text not null check (driver_mobile ~ '^[6-9][0-9]{9}$'),
  vehicle_number text not null check (vehicle_number ~ '^[A-Z0-9]{6,11}$'),
  notes text,
  guard_name text, updated_by_guard text,
  created_by uuid not null references public.profiles,
  updated_by uuid not null references public.profiles,
  created_at timestamptz not null, updated_at timestamptz not null,
  deleted_at timestamptz,
  foreign key (material_id, product_id) references public.materials (id, product_id),
  check (invoice_status = 'pending' or coalesce(btrim(invoice_number),'') <> ''));

create table public.outward_entries (
  id uuid primary key,
  entry_no bigint generated always as identity unique,
  entry_date date generated always as ((created_at at time zone 'Asia/Kolkata')::date) stored,
  party_id uuid not null references public.parties,
  product_id uuid not null references public.products,
  material_id uuid not null,
  outward_weight numeric(12,3) not null check (outward_weight > 0),
  driver_name text not null check (btrim(driver_name) <> ''),
  driver_mobile text not null check (driver_mobile ~ '^[6-9][0-9]{9}$'),
  vehicle_number text not null check (vehicle_number ~ '^[A-Z0-9]{6,11}$'),
  notes text,
  guard_name text, updated_by_guard text,
  created_by uuid not null references public.profiles,
  updated_by uuid not null references public.profiles,
  created_at timestamptz not null, updated_at timestamptz not null,
  deleted_at timestamptz,
  foreign key (material_id, product_id) references public.materials (id, product_id));

create table public.entry_photos (
  id uuid primary key default gen_random_uuid(),
  inward_id uuid references public.inward_entries on delete cascade,
  outward_id uuid references public.outward_entries on delete cascade,
  photo_type text not null check (photo_type in ('vehicle','driver')),
  storage_path text not null unique,
  created_at timestamptz not null default now(),
  check (num_nonnulls(inward_id, outward_id) = 1),
  unique (inward_id, photo_type), unique (outward_id, photo_type));

create table public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  record_id uuid not null, table_name text not null, action_type text not null,
  old_data jsonb, new_data jsonb, changed_by uuid,
  changed_at timestamptz not null default now());
create index on public.audit_logs (table_name, record_id, changed_at desc);

create table public.app_settings (
  id uuid primary key default gen_random_uuid(),
  key text not null unique, value jsonb not null,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now());

create index on public.inward_entries (entry_date, product_id);
create index on public.inward_entries (party_id);
create index on public.inward_entries (vehicle_number);
create index on public.inward_entries (created_at) where invoice_status = 'pending' and deleted_at is null;
create index on public.outward_entries (entry_date, product_id);
create index on public.outward_entries (party_id);
create index on public.outward_entries (vehicle_number);

insert into public.products (name, category) values
 ('Zinc Sulphate','Agriculture / Fertilizer'), ('DCP','Animal Feed');
insert into public.app_settings (key, value) values ('guard_names','["Guard 1","Guard 2"]');
