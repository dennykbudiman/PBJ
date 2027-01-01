-- 164: update list, step 1 (Denny, 1 Jan 2027).
--  1. QR per truck: make, pause, resume, delete (158 only had "new QR"). A paused QR works again with the same sticker;
--     a deleted one never does. Opening the print page no longer makes QRs by itself (a deleted one would come back).
--     Make, pause, resume: people who book trucks in (edit_jobs). New QR and delete: Pemilik/Admin, as before.
--  2. Driver's km: the phone it came from is remembered by a code kept in its browser (only its hash is stored). Another
--     phone for the same truck: saved, and marked "HP baru" for the advisor until he marks a reading from it Benar.
--     A photo taken more than 12 hours before it was sent is marked "Foto lama". Both show on Km perlu dicek.
--  3. The day and time a km photo or a nota photo was taken (from the photo itself; null when the phone took it out).
--  4. Sticker: a contact name and phone number, typed on the print page (empty: not printed).
--  5. Oil changes typed by hand (no service package) reset the truck's oil schedule when the job is invoiced. They count
--     when there is engine oil on the job; a service called "ganti oli" with no engine oil on the job doesn't. Voiding the
--     invoice takes it back.
--  6. "Truk perlu dipanggil": the function of 159 (pre-app oil changes; on staging and live since 11 Dec, its file never
--     came into this folder), with the new marks counted as "perlu dicek".
-- Runs after 163; runs twice cleanly. Order: this, then the server functions km-upload and nota-upload, then the app.
-- The 158 server functions and app keep working on it (the print page then lists only trucks that have a QR).
-- Undo: re-run 158 (functions), drop the new columns, the table oil_schedule_auto and the trigger repair_orders_zoil_schedule.

-- ===== 1. QR: make, pause, resume, delete =========================================================================
alter table public.vehicle_km_qr add column if not exists paused_at timestamptz;
alter table public.vehicle_km_qr add column if not exists paused_by uuid references public.profiles(id) on delete set null;

-- the truck of a working QR (a paused one is not working), and the truck of a paused one
create or replace function public.km_token_vehicle(p_token text) returns uuid
language sql stable security definer set search_path = public as $$
  select q.vehicle_id from vehicle_km_qr q
   where q.token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex') and q.paused_at is null
     and km_qr_vehicle_ok(q.vehicle_id)
$$;
revoke execute on function public.km_token_vehicle(text) from public, anon, authenticated;
create or replace function public.km_token_paused(p_token text) returns uuid
language sql stable security definer set search_path = public as $$
  select q.vehicle_id from vehicle_km_qr q
   where q.token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex') and q.paused_at is not null
     and km_qr_vehicle_ok(q.vehicle_id)
$$;
revoke execute on function public.km_token_paused(text) from public, anon, authenticated;

-- a new code for a truck (also takes a pause off)
create or replace function public.km_qr_make(p_vehicle uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
declare v_token text := translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/', '-_');
begin
  insert into vehicle_km_qr (vehicle_id, token, token_hash, created_by)
  values (p_vehicle, v_token, encode(extensions.digest(v_token, 'sha256'), 'hex'), auth.uid())
  on conflict (vehicle_id) do update set token = excluded.token, token_hash = excluded.token_hash,
    created_at = now(), created_by = excluded.created_by, paused_at = null, paused_by = null;
end $$;
revoke execute on function public.km_qr_make(uuid) from public, anon, authenticated;

-- the QRs there are (all trucks, or one); makes none
create or replace function public.km_qr_list(p_vehicle uuid default null) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
begin
  if auth.uid() is not null and not has_permission('edit_jobs') then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('vehicle_id', v.id, 'plate', v.plate, 'make', v.make, 'model', v.model,
                     'year', v.year, 'company', c.display_name, 'token', q.token, 'created_at', q.created_at,
                     'paused_at', q.paused_at, 'paused_by', (select p.name from profiles p where p.id = q.paused_by))
                     order by c.display_name nulls last, v.plate)
                     from vehicles v join vehicle_km_qr q on q.vehicle_id = v.id left join customers c on c.id = v.customer_id
                    where km_qr_vehicle_ok(v.id) and (p_vehicle is null or v.id = p_vehicle)), '[]'::jsonb);
end $$;
revoke execute on function public.km_qr_list(uuid) from public, anon;
grant execute on function public.km_qr_list(uuid) to authenticated;

-- the trucks that can have a QR and have none
create or replace function public.km_qr_missing() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is not null and not has_permission('edit_jobs') then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('vehicle_id', v.id, 'plate', v.plate) order by v.plate)
                     from vehicles v where km_qr_vehicle_ok(v.id) and not exists (select 1 from vehicle_km_qr q where q.vehicle_id = v.id)), '[]'::jsonb);
end $$;
revoke execute on function public.km_qr_missing() from public, anon;
grant execute on function public.km_qr_missing() to authenticated;

-- make a QR for these trucks (those that have one keep it, paused or not). Returns how many were made.
create or replace function public.km_qr_add(p_vehicles uuid[]) returns int
language plpgsql volatile security definer set search_path = public as $$
declare x uuid; n int := 0; v_token text;
begin
  if not has_permission('edit_jobs') then raise exception 'Not allowed'; end if;
  for x in select distinct u from unnest(p_vehicles) u loop
    if km_qr_vehicle_ok(x) and not exists (select 1 from vehicle_km_qr where vehicle_id = x) then
      v_token := translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/', '-_');
      -- (two people pressing at the same moment: the first one's QR stays)
      insert into vehicle_km_qr (vehicle_id, token, token_hash, created_by)
      values (x, v_token, encode(extensions.digest(v_token, 'sha256'), 'hex'), auth.uid()) on conflict (vehicle_id) do nothing;
      if found then n := n + 1; end if;
    end if;
  end loop;
  return n;
end $$;
revoke execute on function public.km_qr_add(uuid[]) from public, anon;
grant execute on function public.km_qr_add(uuid[]) to authenticated;

-- pause (true) or resume (false): the sticker stays the same
create or replace function public.km_qr_pause(p_vehicle uuid, p_on boolean) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
begin
  if not has_permission('edit_jobs') then raise exception 'Not allowed'; end if;
  if p_on then
    update vehicle_km_qr set paused_at = coalesce(paused_at, now()), paused_by = case when paused_at is null then auth.uid() else paused_by end
     where vehicle_id = p_vehicle;
  else
    update vehicle_km_qr set paused_at = null, paused_by = null where vehicle_id = p_vehicle;
  end if;
  if not found then raise exception 'This vehicle has no QR'; end if;
  return km_qr_list(p_vehicle);
end $$;
revoke execute on function public.km_qr_pause(uuid, boolean) from public, anon;
grant execute on function public.km_qr_pause(uuid, boolean) to authenticated;

-- delete: the sticker never works again (the km it sent stay)
create or replace function public.km_qr_delete(p_vehicle uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  if not is_owner_or_admin() then raise exception 'Not allowed'; end if;
  delete from vehicle_km_qr where vehicle_id = p_vehicle;
  if not found then raise exception 'This vehicle has no QR'; end if;
end $$;
revoke execute on function public.km_qr_delete(uuid) from public, anon;
grant execute on function public.km_qr_delete(uuid) to authenticated;

-- ===== 2. the km a driver sends: phone, photo time ================================================================
alter table public.vehicle_km_readings add column if not exists phone_hash text;                        -- null: the phone gave no code
alter table public.vehicle_km_readings add column if not exists new_phone boolean not null default false; -- not a phone this truck's km came from before
alter table public.vehicle_km_readings add column if not exists taken_at timestamptz;                   -- when the photo was taken; null: not known
alter table public.vehicle_km_readings add column if not exists old_photo boolean not null default false; -- taken more than 12 hours before it was sent
drop index if exists public.vehicle_km_readings_to_check;
create index if not exists vehicle_km_readings_to_check2 on public.vehicle_km_readings (read_at)
  where (flagged or new_phone or old_photo) and check_status is null;

-- the time a photo says it was taken, if it can be true
create or replace function public.photo_time(p_taken timestamptz) returns timestamptz
language sql stable set search_path = public as $$
  select case when p_taken >= timestamptz '2015-01-01 00:00+00' and p_taken <= now() + interval '1 day' then p_taken end
$$;
revoke execute on function public.photo_time(timestamptz) from public, anon, authenticated;

create or replace function public.km_log_refused(p_vehicle uuid, p_km int, p_code text) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  if p_code not in ('KM_LOWER', 'TOO_MANY', 'DUPLICATE', 'PAUSED') then return; end if;
  if (select count(*) from vehicle_km_refused where vehicle_id = p_vehicle and at > now() - interval '1 day') >= 50 then return; end if;
  insert into vehicle_km_refused (vehicle_id, km, code) values (p_vehicle, p_km, p_code);
  delete from vehicle_km_refused where at < now() - interval '30 days';
end $$;
revoke execute on function public.km_log_refused(uuid, int, text) from public, anon, authenticated;

create or replace function public.km_qr_info(p_token text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v uuid := km_token_vehicle(p_token);
begin
  if v is null and km_token_paused(p_token) is not null then raise exception 'KM_TOKEN_PAUSED'; end if;
  if v is null then raise exception 'KM_TOKEN_INVALID'; end if;
  -- plate, truck and its last km only (no company, no money)
  return (select jsonb_build_object('vehicle_id', x.id, 'plate', x.plate, 'make', x.make, 'model', x.model, 'year', x.year,
                 'last_km', greatest(coalesce(x.mileage_km, 0), coalesce((vehicle_km_best(x.id)).km, 0)),
                 'last_at', (vehicle_km_best(x.id)).at, 'driver', nullif(btrim(x.driver_name), ''), 'timezone', shop_tz())
            from vehicles x where x.id = v);
end $$;
revoke execute on function public.km_qr_info(text) from public, anon, authenticated;
grant execute on function public.km_qr_info(text) to service_role;

create or replace function public.km_qr_check(p_token text, p_km int, p_confirm boolean) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare v uuid := km_token_vehicle(p_token); v_paused uuid; j jsonb;
begin
  if v is null then
    v_paused := km_token_paused(p_token);
    if v_paused is null then raise exception 'KM_TOKEN_INVALID'; end if;
    perform km_log_refused(v_paused, p_km, 'PAUSED');   -- paused while the driver was filling in the form: shown on Km perlu dicek
    return jsonb_build_object('ok', false, 'code', 'PAUSED');
  end if;
  j := km_qr_judge(v, p_km, p_confirm);
  if not (j->>'ok')::boolean then perform km_log_refused(v, p_km, j->>'code'); end if;
  return j || jsonb_build_object('vehicle_id', v);
end $$;
revoke execute on function public.km_qr_check(text, int, boolean) from public, anon, authenticated;
grant execute on function public.km_qr_check(text, int, boolean) to service_role;

-- is this a phone the truck's km didn't come from before? Known: the phone of its first reading, and every phone with a
-- reading marked Benar. A phone that gives no code (private window) can't be recognised, so it counts as new.
create or replace function public.km_phone_is_new(p_vehicle uuid, p_hash text) returns boolean
language sql stable security definer set search_path = public as $$
  with known as (select k.phone_hash from vehicle_km_readings k
                  where k.vehicle_id = p_vehicle and k.phone_hash is not null and k.check_status is distinct from 'wrong'
                    and (not k.new_phone or k.check_status = 'ok'))
  select exists (select 1 from known) and not exists (select 1 from known where phone_hash = p_hash)
$$;
revoke execute on function public.km_phone_is_new(uuid, text) from public, anon, authenticated;

drop function if exists public.km_qr_submit(text, int, text, text, text, int, boolean);
create or replace function public.km_qr_submit(p_token text, p_km int, p_driver text, p_path text, p_mime text, p_bytes int,
                                               p_confirm boolean, p_phone text default null, p_taken timestamptz default null) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare v uuid := km_token_vehicle(p_token); j jsonb; v_id uuid; v_hash text; v_taken timestamptz := photo_time(p_taken); v_new boolean;
begin
  if v is null and km_token_paused(p_token) is not null then return jsonb_build_object('ok', false, 'code', 'PAUSED'); end if;
  if v is null then raise exception 'KM_TOKEN_INVALID'; end if;
  perform 1 from vehicles where id = v for update;   -- one reading at a time per truck
  j := km_qr_judge(v, p_km, p_confirm);
  if not (j->>'ok')::boolean then perform km_log_refused(v, p_km, j->>'code'); return j; end if;
  if nullif(btrim(coalesce(p_driver, '')), '') is null or char_length(btrim(p_driver)) > 120 then
    return jsonb_build_object('ok', false, 'code', 'NAME_REQUIRED');
  end if;
  if p_path is null or p_path not like 'km/' || v::text || '/%'
     or not exists (select 1 from storage.objects o where o.bucket_id = 'attachments' and o.name = p_path) then
    return jsonb_build_object('ok', false, 'code', 'PHOTO_REQUIRED');
  end if;
  if p_phone ~ '^[A-Za-z0-9_-]{16,80}$' then v_hash := encode(extensions.digest(p_phone, 'sha256'), 'hex'); end if;
  v_new := km_phone_is_new(v, v_hash);
  insert into vehicle_km_readings (vehicle_id, km, photo_path, photo_mime, photo_bytes, driver_name, prev_km, prev_at, flagged,
                                   phone_hash, new_phone, taken_at, old_photo)
  values (v, p_km, p_path, p_mime, p_bytes, regexp_replace(btrim(p_driver), '\s+', ' ', 'g'),
          nullif((j->>'last_km')::int, 0), (j->>'last_at')::timestamptz, (j->>'flagged')::boolean,
          v_hash, v_new, v_taken, coalesce(v_taken < now() - interval '12 hours', false))
  returning id into v_id;
  update vehicles set mileage_km = p_km where id = v and coalesce(mileage_km, 0) < p_km;
  return jsonb_build_object('ok', true, 'id', v_id, 'flagged', (j->>'flagged')::boolean, 'km', p_km);
end $$;
revoke execute on function public.km_qr_submit(text, int, text, text, text, int, boolean, text, timestamptz) from public, anon, authenticated;
grant execute on function public.km_qr_submit(text, int, text, text, text, int, boolean, text, timestamptz) to service_role;

-- readings still to check (dashboard row and Km perlu dicek), with why
create or replace function public.km_to_check() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when not is_staff() then null else jsonb_build_object(
    'count', (select count(*) from vehicle_km_readings where (flagged or new_phone or old_photo) and check_status is null),
    'list', coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'vehicle_id', k.vehicle_id, 'plate', v.plate, 'km', k.km,
                        'prev_km', k.prev_km, 'read_at', k.read_at, 'driver', k.driver_name, 'photo_path', k.photo_path,
                        'flagged', k.flagged, 'new_phone', k.new_phone, 'old_photo', k.old_photo, 'taken_at', k.taken_at)
                        order by k.read_at)
                        from vehicle_km_readings k join vehicles v on v.id = k.vehicle_id
                       where (k.flagged or k.new_phone or k.old_photo) and k.check_status is null), '[]'::jsonb),
    -- refused sends in the last 2 days, per truck (a misused sticker shows up here)
    'refused', coalesce((select jsonb_agg(jsonb_build_object('vehicle_id', x.vehicle_id, 'plate', v.plate, 'n', x.n, 'last_km', x.last_km,
                           'last_code', x.last_code, 'last_at', x.last_at) order by x.last_at desc)
                           from (select f.vehicle_id, count(*) as n, (array_agg(f.km order by f.at desc))[1] as last_km,
                                        (array_agg(f.code order by f.at desc))[1] as last_code, max(f.at) as last_at
                                   from vehicle_km_refused f where f.at > now() - interval '2 days' group by f.vehicle_id) x
                           join vehicles v on v.id = x.vehicle_id), '[]'::jsonb)) end
$$;
revoke execute on function public.km_to_check() from public, anon;
grant execute on function public.km_to_check() to authenticated;

-- ===== 3. when a nota photo was taken =============================================================================
alter table public.po_nota_pages add column if not exists taken_at timestamptz;   -- null: not known (or added before 164)

drop function if exists public.nota_page_add(uuid, text, text, int);
create or replace function public.nota_page_add(p_nota uuid, p_path text, p_mime text, p_bytes int, p_taken timestamptz default null) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare v uuid;
begin
  if not nota_can_add(p_nota) then raise exception 'Not allowed'; end if;
  v := nota_page_insert(p_nota, p_path, p_mime, p_bytes, 'pc', auth.uid());
  update po_nota_pages set taken_at = photo_time(p_taken) where id = v;
  return v;
end $$;
revoke execute on function public.nota_page_add(uuid, text, text, int, timestamptz) from public, anon;
grant execute on function public.nota_page_add(uuid, text, text, int, timestamptz) to authenticated;

drop function if exists public.nota_token_add_page(text, text, text, int);
create or replace function public.nota_token_add_page(p_token text, p_path text, p_mime text, p_bytes int, p_taken timestamptz default null) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare v uuid := nota_token_nota(p_token); v_by uuid; v_page uuid;
begin
  if v is null then raise exception 'NOTA_TOKEN_INVALID'; end if;
  select created_by into v_by from nota_tokens where token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex');
  v_page := nota_page_insert(v, p_path, p_mime, p_bytes, 'phone', v_by);
  update po_nota_pages set taken_at = photo_time(p_taken) where id = v_page;
  return v_page;
end $$;
revoke execute on function public.nota_token_add_page(text, text, text, int, timestamptz) from public, anon, authenticated;
grant execute on function public.nota_token_add_page(text, text, text, int, timestamptz) to service_role;

-- ===== 4. the sticker's contact ===================================================================================
alter table public.shop_settings add column if not exists km_contact_name text;
alter table public.shop_settings add column if not exists km_contact_phone text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'shop_settings_km_contact') then
    alter table public.shop_settings add constraint shop_settings_km_contact
      check (char_length(km_contact_name) <= 60 and char_length(km_contact_phone) <= 30);
  end if;
end $$;
grant select (km_contact_name, km_contact_phone) on public.shop_settings to authenticated;

-- saved from the print page by the people who print stickers
create or replace function public.km_sticker_save(p_name text, p_phone text) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare v_name text := nullif(regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g'), '');
        v_phone text := nullif(regexp_replace(btrim(coalesce(p_phone, '')), '\s+', ' ', 'g'), '');
begin
  if not has_permission('edit_jobs') then raise exception 'Not allowed'; end if;
  if char_length(v_name) > 60 then raise exception 'The contact name is too long'; end if;
  if v_phone is not null and (v_phone !~ '^\+?[0-9][0-9 ().-]*$' or char_length(v_phone) > 30
                              or char_length(regexp_replace(v_phone, '\D', '', 'g')) < 6) then
    raise exception 'Check the phone number';
  end if;
  update shop_settings set km_contact_name = v_name, km_contact_phone = v_phone where id is not null;
  return jsonb_build_object('name', v_name, 'phone', v_phone);
end $$;
revoke execute on function public.km_sticker_save(text, text) from public, anon;
grant execute on function public.km_sticker_save(text, text) to authenticated;

-- ===== 5. oil changes typed by hand reset the truck's oil schedule ================================================
-- other oils and oil parts taken out of a name, so that what is left of "oli" is engine oil
create or replace function public.oil_name_left(p text) returns text
language sql immutable set search_path = public as $$
  select regexp_replace(' ' || lower(regexp_replace(coalesce(p, ''), '\s+', ' ', 'g')) || ' ',
    '\m(filter|saringan|seal|sil|karet|tutup|baut|selang|pompa|cooler|stik|stick|gasket|packing|paking|karter|bak)\s+(oli|olie|oil)\M|\m(oli|olie|oil)\s+(filter|seal|cooler|pump|gardan|garden|diff|differential|axle|transmisi|transmission|perseneling|persneling|persnelling|porseneling|verseneling|kopling|rem|gear|gearbox|power\s*steering|hidrolik|hidraulik|hydraulic|hydrolik|shock|shockbreaker|dongkrak|samping|bekas)\M', ' ', 'g')
$$;
-- a part that is engine oil: "Oli mesin …", or an oil named by its engine brand or grade
create or replace function public.oil_is_engine(p text) returns boolean
language sql immutable set search_path = public as $$
  select oil_name_left(p) ~ '\m(oli|olie|oil|meditran|mesran|fastron)\M'
     and oil_name_left(p) ~ '(\mmesin\M|\mengine\M|\mmeditran|\mmesran|\mfastron|\m\d{1,2}w[ -]?\d{2}\M|\msae[ -]?(20|30|40|50)\M)'
     and oil_name_left(p) !~ '\m(gardan|perseneling|persneling|transmisi|gear|kopling|rem|hidrolik|atf)\M'
$$;
-- a service whose name says the engine oil was changed ("Ganti oli", "Ganti filter + oli mesin", "Servis oli mesin"): the
-- verb belongs to the oil, so "Ganti kampas rem + tambah oli" and "Servis rem, cek oli" are not
create or replace function public.oil_is_change(p text) returns boolean
language sql immutable set search_path = public as $$
  select oil_name_left(p) ~ '\m(ganti|gnti|penggantian|pergantian|tukar|kuras|servis|service)\M(\s|[+&,/.:-]|\m(dan|filter|saringan|rutin|berkala)\M)*\m(oli|olie|oil)\M'
      or oil_name_left(p) ~ '\m(oli|olie|oil)\M(\s+(mesin|engine))?\s+(ganti|diganti|change|service|servis)\M'
$$;
create or replace function public.oil_is_topup(p text) returns boolean
language sql immutable set search_path = public as $$
  select lower(coalesce(p, '')) ~ '\m(tambah|nambah|penambahan|top[ -]?up)\M' and not oil_is_change(p)
$$;
-- a schedule for the engine oil ("Ganti oli mesin", "Ganti oli", "Oil service")
create or replace function public.oil_is_schedule(p text) returns boolean
language sql immutable set search_path = public as $$ select oil_name_left(p) ~ '\m(oli|olie|oil)\M' $$;
revoke execute on function public.oil_name_left(text), public.oil_is_engine(text), public.oil_is_change(text), public.oil_is_topup(text),
  public.oil_is_schedule(text) from public, anon, authenticated;

-- The oil change on a job: the service that is it, or null. Only when there is engine oil on the job (not on a top-up),
-- and a service is an oil change by name, or one holds the oil and at least 3 litres were used. p_waiting: services
-- still waiting for approval count too (for the hint on the job page).
create or replace function public.oil_pick(p_ro uuid, p_waiting boolean) returns uuid
language sql stable security definer set search_path = public as $$
  with sv as (
    select s.*, oil_is_change(s.name) as named,
           (select sum(i.qty) from ro_service_items i left join catalog_items c on c.id = i.catalog_item_id
             where i.service_id = s.id and i.item_type = 'part' and i.qty > 0 and (oil_is_engine(i.name) or oil_is_engine(c.name))) as litres
      from ro_services s
     where s.ro_id = p_ro and not oil_is_topup(s.name)
       and (s.approval_status = 'approved' or (p_waiting and s.approval_status not in ('declined', 'deferred'))))
  select id from sv
   where service_schedule_id is null and (select sum(litres) from sv) > 0
     and (named or (litres > 0 and (select sum(litres) from sv) >= 3))
   order by named desc, position, id limit 1
$$;
revoke execute on function public.oil_pick(uuid, boolean) from public, anon, authenticated;
-- the truck's oil schedule that is on
create or replace function public.oil_schedule_of(p_vehicle uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select ss.id from service_schedules ss where ss.vehicle_id = p_vehicle and ss.active and oil_is_schedule(ss.name)
   order by (oil_name_left(ss.name) ~ '\mmesin\M') desc, ss.next_due_date nulls last, ss.created_at limit 1
$$;
revoke execute on function public.oil_schedule_of(uuid) from public, anon, authenticated;
-- what the trigger below counted by itself, so that a voided invoice takes it back. was: the work status before.
create table if not exists public.oil_schedule_auto (
  service_id uuid primary key references public.ro_services(id) on delete cascade,
  schedule_id uuid not null references public.service_schedules(id) on delete cascade,
  was text not null,
  created_at timestamptz not null default now());
alter table public.oil_schedule_auto enable row level security;
revoke all on public.oil_schedule_auto from public, anon, authenticated;

-- Finds the oil change on an invoiced job and counts it towards the truck's oil schedule, as the "Terhitung untuk" choice
-- on a service does (on_service_completed then moves the schedule to the day and km of the work, and keeps what it said
-- before). Nothing when something on the job counts towards it already, or for an oil change from before the schedule's
-- last one. Work not marked done yet is marked done: the job is invoiced. Returns the service, or null.
create or replace function public.oil_schedule_apply(p_ro uuid) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare r record; v_sched uuid; v_last date; v_svc record; v_at timestamptz; v_linked uuid;
begin
  select * into r from repair_orders where id = p_ro;
  if not found or r.vehicle_id is null then return null; end if;
  v_sched := oil_schedule_of(r.vehicle_id);
  if v_sched is null then return null; end if;
  if exists (select 1 from ro_services s join service_schedules ss on ss.id = s.service_schedule_id
              where s.ro_id = p_ro and s.approval_status = 'approved' and oil_is_schedule(ss.name)) then return null; end if;
  select s.* into v_svc from ro_services s where s.id = oil_pick(p_ro, false);
  if v_svc.id is null then return null; end if;
  select last_done_date into v_last from service_schedules where id = v_sched;
  v_at := coalesce(case when v_svc.work_status = 'completed' then v_svc.completed_at end, r.invoiced_at, now());
  if (v_at at time zone shop_tz())::date < v_last then return null; end if;
  if v_svc.work_status <> 'completed' then
    update ro_services set work_status = 'completed', completed_at = v_at where id = v_svc.id returning service_schedule_id into v_linked;
    if v_linked is not null then return v_svc.id; end if;   -- its package started a schedule of its own
  end if;
  update ro_services set service_schedule_id = v_sched where id = v_svc.id;
  insert into oil_schedule_auto (service_id, schedule_id, was) values (v_svc.id, v_sched, v_svc.work_status)
  on conflict (service_id) do update set schedule_id = excluded.schedule_id, was = excluded.was, created_at = now();
  return v_svc.id;
end $$;
revoke execute on function public.oil_schedule_apply(uuid) from public, anon, authenticated;

-- The invoice is voided: what was counted by itself is taken back (it counts again when the job is invoiced again, if
-- the oil is still on it). The schedule goes back as it does when work is un-completed (on_service_uncompleted, 131):
-- to the later of where it started and the other services counted towards it; changed by hand since, it is left alone.
create or replace function public.oil_schedule_undo(p_ro uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
declare a record; l service_schedule_log%rowtype; s service_schedules%rowtype; first_l service_schedule_log%rowtype;
        last_l service_schedule_log%rowtype; v_km int; v_date date;
begin
  for a in select o.*, sv.service_schedule_id as now_on from oil_schedule_auto o join ro_services sv on sv.id = o.service_id where sv.ro_id = p_ro loop
    delete from oil_schedule_auto where service_id = a.service_id;
    continue when a.now_on is distinct from a.schedule_id;   -- someone chose otherwise since
    select * into s from service_schedules where id = a.schedule_id for update;
    select * into l from service_schedule_log where ro_service_id = a.service_id and schedule_id = a.schedule_id;
    if l.id is not null then
      select * into first_l from service_schedule_log where schedule_id = s.id order by seq limit 1;
      select * into last_l from service_schedule_log where schedule_id = s.id order by seq desc limit 1;
      delete from service_schedule_log where id = l.id;
      if first_l.id = l.id then
        update service_schedule_log set prev_km = l.prev_km, prev_date = l.prev_date, started = l.started
         where id = (select id from service_schedule_log where schedule_id = s.id order by seq limit 1);
      end if;
      if last_l.set_date is not null and first_l.set_date is not null
         and s.last_done_km is not distinct from last_l.set_km and s.last_done_date is not distinct from last_l.set_date then
        select max(x) into v_km from (select first_l.prev_km as x union all select done_km from service_schedule_log where schedule_id = s.id) q;
        select max(x) into v_date from (select first_l.prev_date as x union all select done_date from service_schedule_log where schedule_id = s.id) q;
        update service_schedules set last_done_km = v_km, last_done_date = v_date where id = s.id;
        update service_schedule_log set set_km = v_km, set_date = v_date
         where id = (select id from service_schedule_log where schedule_id = s.id order by seq desc limit 1);
      end if;
    end if;
    update ro_services set service_schedule_id = null where id = a.service_id;
    if a.was <> 'completed' then update ro_services set work_status = a.was where id = a.service_id and work_status = 'completed'; end if;
  end loop;
end $$;
revoke execute on function public.oil_schedule_undo(uuid) from public, anon, authenticated;

create or replace function public.oil_schedule_on_invoice() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.order_status = 'invoice' then perform oil_schedule_apply(new.id); else perform oil_schedule_undo(new.id); end if;
  return null;
exception when others then
  raise warning 'oil schedule of job %: %', new.job_number, sqlerrm;   -- never in the way of an invoice or a void
  return null;
end $$;
revoke execute on function public.oil_schedule_on_invoice() from public, anon, authenticated;
drop trigger if exists repair_orders_zoil_schedule on public.repair_orders;
create trigger repair_orders_zoil_schedule after update of order_status on public.repair_orders
  for each row when ((new.order_status = 'invoice') is distinct from (old.order_status = 'invoice'))
  execute function public.oil_schedule_on_invoice();

-- for the job page, before the invoice: will this job count as an oil change? null: nothing oil-like on it, or no oil
-- schedule. 'linked' | 'will' (engine oil is on the job) | 'no_oil' (called an oil change, but no engine oil on the job)
create or replace function public.oil_change_hint(p_ro uuid) returns text
language plpgsql stable security definer set search_path = public as $$
declare v_veh uuid; v_sched uuid; v_svc record;
begin
  if not is_staff() then return null; end if;
  select vehicle_id into v_veh from repair_orders where id = p_ro and order_status = 'estimate' and closed_at is null;
  v_sched := oil_schedule_of(v_veh);
  if v_sched is null then return null; end if;
  if exists (select 1 from ro_services s join service_schedules ss on ss.id = s.service_schedule_id
              where s.ro_id = p_ro and s.approval_status not in ('declined', 'deferred') and oil_is_schedule(ss.name)) then return 'linked'; end if;
  select id, work_status, completed_at into v_svc from ro_services where id = oil_pick(p_ro, true);
  if v_svc.id is not null then
    return case when v_svc.work_status <> 'completed' or (v_svc.completed_at at time zone shop_tz())::date
                     >= coalesce((select last_done_date from service_schedules where id = v_sched), '-infinity'::date) then 'will' end;
  end if;
  if exists (select 1 from ro_services where ro_id = p_ro and approval_status not in ('declined', 'deferred') and service_schedule_id is null and oil_is_change(name)) then return 'no_oil'; end if;
  return null;
end $$;
revoke execute on function public.oil_change_hint(uuid) from public, anon;
grant execute on function public.oil_change_hint(uuid) to authenticated;

-- ===== 6. "Truk perlu dipanggil": 159's function, with the new marks ==============================================
create or replace function public.bring_in_list() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_today date := local_date(); v_tz text := shop_tz(); v_soon_km int; v_soon_days int; v_out jsonb;
        c_every_km constant int := 10000;   -- oil service about every 10.000 km (Denny, 11 Dec)
begin
  -- the people who book trucks in (Owner, Admin, Service advisor)
  if auth.uid() is not null and not has_permission('edit_jobs') then raise exception 'Not allowed'; end if;
  select coalesce(s.due_soon_km, 1000), coalesce(s.due_soon_days, 14) into v_soon_km, v_soon_days from shop_settings s limit 1;
  v_soon_km := coalesce(v_soon_km, 1000); v_soon_days := coalesce(v_soon_days, 14);

  with v as (
    select x.* from vehicles x
     where x.status = 'active'
       and upper(regexp_replace(coalesce(x.plate, ''), '\s', '', 'g')) not in ('DA0001', 'DA9999SP')),
  lastro as (
    select distinct on (r.vehicle_id) r.vehicle_id, r.id, r.job_number, nullif(btrim(r.driver_name), '') as driver_name,
           (coalesce(r.km_in_at, r.created_at) at time zone v_tz)::date as day,   -- the day the truck came in
           nullif(greatest(coalesce(r.odometer_in, 0), coalesce(r.odometer_out, 0)), 0) as km   -- its km then
      from repair_orders r
     where r.closed_at is null and r.vehicle_id in (select id from v)
       and (r.order_status = 'invoice' or r.odometer_in is not null or r.km_in_at is not null
            or r.workflow_status not in ('estimate', 'scheduled'))
     order by r.vehicle_id, coalesce(r.km_in_at, r.created_at) desc, r.id desc),
  lastoil as (   -- 159: the newest oil change from before the app (paper sheets / list, table oil_preapp)
    select distinct on (o.vehicle_id) o.vehicle_id, o.done_on as day, nullif(o.km, 0) as km
      from oil_preapp o
     where o.vehicle_id in (select id from v) and o.done_on is not null
     order by o.vehicle_id, o.done_on desc, o.km desc nulls last, o.id desc),
  lastsvc as (   -- 159: the last service = the newer of the last workshop job and the last pre-app oil change (a job wins a tie)
    select v.id as vehicle_id,
           case when use_job then l.id end as id, case when use_job then l.job_number end as job_number,
           l.driver_name,   -- the driver of the last job, also when the pre-app oil change is newer
           case when use_job then l.day else o.day end as day,
           case when use_job then l.km else o.km end as km,
           case when use_job then 'job' else 'preapp' end as src
      from v left join lastro l on l.vehicle_id = v.id left join lastoil o on o.vehicle_id = v.id
      cross join lateral (select l.vehicle_id is not null and (o.vehicle_id is null or l.day >= o.day) as use_job) u
     where l.vehicle_id is not null or o.vehicle_id is not null),
  lastread as (   -- 158: the newest km a driver sent (not marked Salah)
    select distinct on (k.vehicle_id) k.vehicle_id, k.km, k.read_at, (k.flagged or k.new_phone or k.old_photo) and k.check_status is null as to_check
      from vehicle_km_readings k
     where k.vehicle_id in (select id from v) and k.check_status is distinct from 'wrong'
     order by k.vehicle_id, k.read_at desc, k.km desc, k.id desc),
  sch as (   -- the most pressing schedule that has a due point; dated = the truck has a schedule with a due date
    select distinct on (ss.vehicle_id) ss.vehicle_id, ss.name, ss.next_due_km, ss.next_due_date, z.st,
           bool_or(ss.next_due_date is not null) over (partition by ss.vehicle_id) as dated
      from service_schedules ss join v on v.id = ss.vehicle_id
      cross join lateral (select case
          when (ss.next_due_km is not null and v.mileage_km >= ss.next_due_km) or (ss.next_due_date is not null and v_today >= ss.next_due_date) then 'overdue'
          when (ss.next_due_km is not null and v.mileage_km >= ss.next_due_km - v_soon_km)
            or (ss.next_due_date is not null and v_today >= ss.next_due_date - v_soon_days) then 'due_soon'
          else 'ok' end as st) z
     where ss.active and (ss.next_due_km is not null or ss.next_due_date is not null)
     order by ss.vehicle_id, case z.st when 'overdue' then 0 when 'due_soon' then 1 else 2 end,
              ss.next_due_date nulls last, ss.next_due_km nulls last, ss.name, ss.id),
  pre as (
    select v.id, v.customer_id, v.plate, v.make, v.model, v.year, v.mileage_km,
           coalesce(nullif(btrim(v.driver_name), ''), l.driver_name) as driver, l.id as job_id, l.job_number, l.day as last_day, l.src as last_src,
           l.km as last_job_km, case when l.km is not null and v.mileage_km is not null then v.mileage_km - l.km end as km_since,
           lr.km as read_km, lr.read_at, coalesce(lr.to_check, false) as read_to_check,
           s.vehicle_id is not null as has_sch, coalesce(s.dated, false) as dated, nullif(s.st, 'ok') as s_list,
           s.name as sch_name, s.next_due_km, s.next_due_date,
           -- 158: km since the last service, or the date (7 weeks / 2 months), whichever comes first
           case when l.vehicle_id is null then 'never'
                when v_today >= (l.day + interval '2 months')::date
                  or (l.km is not null and v.mileage_km - l.km >= c_every_km) then 'overdue'
                when v_today >= l.day + 49
                  or (l.km is not null and v.mileage_km - l.km >= c_every_km - v_soon_km) then 'due_soon' end as j_list,
           case when l.vehicle_id is not null and l.km is not null and v.mileage_km - l.km >= c_every_km - v_soon_km
                     and not (v_today >= l.day + 49) then 'km'
                when l.vehicle_id is not null and l.km is not null and v.mileage_km - l.km >= c_every_km
                     and not (v_today >= (l.day + interval '2 months')::date) then 'km'
                else 'date' end as j_why
      from v left join lastsvc l on l.vehicle_id = v.id left join lastread lr on lr.vehicle_id = v.id
      left join sch s on s.vehicle_id = v.id),
  cls as (
    select p.*, z.list, (p.has_sch and z.list is not null and z.list is not distinct from p.s_list) as by_schedule
      from pre p
      cross join lateral (select case
          when not p.has_sch then p.j_list
          when p.dated then p.s_list
          -- km-only schedule: the more pressing of the two
          else (select x from unnest(array[p.s_list, p.j_list]) x where x is not null
                 order by case x when 'overdue' then 0 when 'due_soon' then 1 else 2 end limit 1) end as list) z),
  rws as (
    select c.*, cu.display_name as company, ap.ap, sh.sh
      from cls c left join customers cu on cu.id = c.customer_id
      left join lateral (   -- a booking still to come
        select jsonb_build_object('id', a.id, 'start_time', a.start_time, 'status', a.status) as ap from appointments a
         where a.vehicle_id = c.id and a.status in ('requested', 'scheduled', 'confirmed', 'arrived')
           and (a.end_time > now() or (a.start_time at time zone v_tz)::date = v_today)   -- (today's, even if its hour has passed)
         order by a.start_time, a.id limit 1) ap on true
      left join lateral (   -- an open job the truck has arrived for (as Service due shows it)
        select jsonb_build_object('id', r.id, 'job_number', r.job_number, 'workflow_status', r.workflow_status) as sh from repair_orders r
         where r.vehicle_id = c.id and r.order_status = 'estimate' and r.closed_at is null
           and r.workflow_status in ('arrived', 'in_progress', 'waiting_parts', 'completed')
         order by r.created_at desc, r.id desc limit 1) sh on true
     where c.list is not null)
  select jsonb_build_object(
    'today', v_today,
    'every_km', c_every_km,
    'counts', jsonb_build_object(
      'never', count(*) filter (where w.list = 'never'),
      'due_soon', count(*) filter (where w.list = 'due_soon'),
      'overdue', count(*) filter (where w.list = 'overdue'),
      'booked', count(*) filter (where w.ap is not null or w.sh is not null)),
    'rows', coalesce(jsonb_agg(jsonb_build_object(
      'list', w.list, 'by_schedule', w.by_schedule, 'vehicle_id', w.id, 'plate', w.plate, 'make', w.make, 'model', w.model, 'year', w.year,
      'customer_id', w.customer_id, 'company', w.company, 'km', w.mileage_km, 'driver', w.driver,
      'last_day', w.last_day, 'days_since', v_today - w.last_day, 'job_id', w.job_id, 'job_number', w.job_number,
      'last_job_km', w.last_job_km, 'km_since', w.km_since, 'last_source', w.last_src,
      'why', case when w.by_schedule then 'schedule' when w.list = 'never' then 'never' else w.j_why end,
      'reading', case when w.read_km is not null then jsonb_build_object('km', w.read_km, 'at', w.read_at, 'to_check', w.read_to_check) end,
      'schedule', case when w.by_schedule then jsonb_build_object('name', w.sch_name, 'due_km', w.next_due_km, 'due_date', w.next_due_date) end,
      'appointment', w.ap, 'in_shop', w.sh)
      order by w.company nulls last, w.last_day nulls first, w.plate), '[]'::jsonb),
    -- who to call per company: its contacts, CMs first (up to 4), and its CMs that have a login
    'companies', coalesce((
      select jsonb_object_agg(cu.id, jsonb_build_object('name', cu.display_name, 'phone', nullif(btrim(cu.phone), ''),
        'contacts', (select coalesce(jsonb_agg(jsonb_build_object('name', x.name, 'role', x.role, 'phone', x.phone, 'primary', x.is_primary)
                                       order by x.role = 'fleet_manager' desc, x.is_primary desc, x.created_at, x.id), '[]'::jsonb)
                       from (select * from customer_contacts ct where ct.customer_id = cu.id
                              order by ct.role = 'fleet_manager' desc, ct.is_primary desc, ct.created_at, ct.id limit 4) x),
        'cms', (select coalesce(jsonb_agg(jsonb_build_object('name', p.name, 'phone', p.phone) order by p.name), '[]'::jsonb)
                  from fleet_manager_companies f join profiles p on p.id = f.user_id join roles ro on ro.id = p.role_id
                 where f.customer_id = cu.id and p.status = 'active' and ro.name = 'Fleet manager')))
        from customers cu where cu.id in (select customer_id from rws)), '{}'::jsonb))
    into v_out
    from rws w;
  return v_out;
end $$;
revoke execute on function public.bring_in_list() from public, anon;
grant execute on function public.bring_in_list() to authenticated;
