create function private.my_role() returns text
language sql stable security definer set search_path = '' as
$$ select role from public.profiles where id = auth.uid() and is_active $$;
grant usage on schema private to authenticated;
grant execute on function private.my_role() to authenticated;

create function private.touch() returns trigger language plpgsql as
$$ begin new.updated_at := now(); return new; end $$;

-- server-owned fields and guard name
create function private.protect_entry() returns trigger
language plpgsql security definer set search_path = '' as $$
declare guard text;
begin
  if tg_op = 'INSERT' then
    new.created_at := now(); new.created_by := auth.uid(); new.deleted_at := null;
    guard := new.guard_name;
  else
    new.id := old.id; new.created_at := old.created_at;
    new.created_by := old.created_by; new.guard_name := old.guard_name;
    if new.deleted_at is distinct from old.deleted_at and private.my_role() is distinct from 'admin' then
      raise exception 'Only Admin can delete or restore';
    end if;
    guard := new.updated_by_guard;
  end if;
  new.updated_at := now(); new.updated_by := auth.uid();
  if private.my_role() = 'security' and not exists (
      select 1 from public.app_settings where key = 'guard_names' and value ? coalesce(guard,'')) then
    raise exception 'Select the guard name';
  end if;
  return new;
end $$;

create function private.audit() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.audit_logs (record_id, table_name, action_type, old_data, new_data, changed_by)
  values (case when tg_op = 'DELETE' then old.id else new.id end, tg_table_name, tg_op,
    case when tg_op <> 'INSERT' then to_jsonb(old) end,
    case when tg_op <> 'DELETE' then to_jsonb(new) end, auth.uid());
  return null;
end $$;

create function private.block_change() returns trigger language plpgsql as
$$ begin raise exception 'Audit records cannot be changed'; end $$;
create trigger no_edit before update or delete on public.audit_logs
  for each row execute function private.block_change();
create trigger no_truncate before truncate on public.audit_logs
  for each statement execute function private.block_change();

do $$ declare t text; begin
  foreach t in array array['profiles','parties','products','materials','inward_entries',
      'outward_entries','entry_photos','app_settings','audit_logs'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    if t <> 'audit_logs' then
      execute format('create trigger audit after insert or update or delete on public.%I for each row execute function private.audit()', t);
      execute format('create policy read on public.%I for select to authenticated using (private.my_role() is not null)', t);
    end if;
  end loop;
  foreach t in array array['profiles','parties','products','materials','app_settings'] loop
    execute format('create trigger touch before update on public.%I for each row execute function private.touch()', t);
  end loop;
  foreach t in array array['profiles','products','materials','app_settings','parties'] loop
    execute format('grant insert, update, delete on public.%I to authenticated', t);
    execute format('create policy admin_all on public.%I for all to authenticated using (private.my_role() = ''admin'') with check (private.my_role() = ''admin'')', t);
  end loop;
  foreach t in array array['inward_entries','outward_entries'] loop
    execute format('create trigger protect before insert or update on public.%I for each row execute function private.protect_entry()', t);
    execute format('grant update, delete on public.%I to authenticated', t);
    execute format('create policy edit on public.%I for update to authenticated using (private.my_role() is not null and (deleted_at is null or private.my_role() = ''admin'')) with check (private.my_role() is not null)', t);
    execute format('create policy admin_delete on public.%I for delete to authenticated using (private.my_role() = ''admin'')', t);
  end loop;
end $$;

create policy admin_read on public.audit_logs for select to authenticated using (private.my_role() = 'admin');
create policy staff_add on public.parties for insert to authenticated with check (private.my_role() is not null);
create policy staff_edit on public.parties for update to authenticated
  using (private.my_role() is not null) with check (private.my_role() is not null);

insert into storage.buckets (id, name, public) values ('entry-photos','entry-photos',false);
create policy photo_add on storage.objects for insert to authenticated
  with check (bucket_id = 'entry-photos' and private.my_role() is not null);
create policy photo_read on storage.objects for select to authenticated
  using (bucket_id = 'entry-photos' and private.my_role() is not null);

-- The only way to create an entry: photos must already be uploaded; all or nothing
create function public.submit_entry(p_type text, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  eid uuid := (p->>'id')::uuid;
  kind text; path text;
begin
  if private.my_role() is null then raise exception 'Not authorised'; end if;
  if p_type is null or p_type not in ('inward','outward') then raise exception 'Invalid type'; end if;

  if p_type = 'inward' then
    insert into public.inward_entries (id, invoice_status, invoice_number, party_id, product_id,
      material_id, party_weight, factory_weight, driver_name, driver_mobile, vehicle_number, notes, guard_name)
    values (eid, p->>'invoice_status', p->>'invoice_number', (p->>'party_id')::uuid,
      (p->>'product_id')::uuid, (p->>'material_id')::uuid, (p->>'party_weight')::numeric,
      (p->>'factory_weight')::numeric, p->>'driver_name', p->>'driver_mobile',
      p->>'vehicle_number', p->>'notes', p->>'guard_name');
  else
    insert into public.outward_entries (id, party_id, product_id, material_id, outward_weight,
      driver_name, driver_mobile, vehicle_number, notes, guard_name)
    values (eid, (p->>'party_id')::uuid, (p->>'product_id')::uuid, (p->>'material_id')::uuid,
      (p->>'outward_weight')::numeric, p->>'driver_name', p->>'driver_mobile',
      p->>'vehicle_number', p->>'notes', p->>'guard_name');
  end if;

  foreach kind in array (case p_type when 'inward' then array['vehicle'] else array['vehicle','driver'] end) loop
    path := p->>(kind || '_photo');
    if path is null or not starts_with(path, p_type || '/' || eid || '/') or not exists (
        select 1 from storage.objects where bucket_id = 'entry-photos' and name = path) then
      raise exception '% photo is missing', kind;
    end if;
    insert into public.entry_photos (inward_id, outward_id, photo_type, storage_path)
    values (case when p_type = 'inward' then eid end, case when p_type = 'outward' then eid end, kind, path);
  end loop;
  return eid;
end $$;
revoke execute on function public.submit_entry(text, jsonb) from public, anon;
grant execute on function public.submit_entry(text, jsonb) to authenticated;
