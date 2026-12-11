-- 158: QR per truk untuk km dari supir (Denny, 11 Dec).
-- Every active truck gets a permanent QR (stuck in the cab), tied to the truck, not the driver. Scanning it opens a
-- page with no login (server function km-upload): photo of the odometer (required), the km, the driver's name.
-- Each scan is kept as the truck's km history; the truck's km goes up with it.
--  * A km below the truck's last km is refused.
--  * A rise of more than shop_settings.km_jump_per_day (1.000 km) per day asks the driver to confirm; confirmed, it is
--    saved and the truck's km goes up, flagged for Ahmad. The rise is measured from the highest km known at least a
--    day before (so small steps in one day add up); a truck whose only km is the one typed on it: more than 30 days'
--    worth. Ahmad marks it Benar (flag cleared) or Salah (the reading no longer counts; the truck's km goes back to its
--    highest other km, never below the km it had before the QR).
--  * The same km again within 6 hours is not saved twice; refused sends (lower km, too many, same km) are kept for a
--    while and shown on Km perlu dicek, so a misused sticker shows up.
--  * "Truk perlu dipanggil" (156b) also goes by km: due soon at 9.000 km since the last service (10.000 less the
--    "due soon" km in Settings), overdue at 10.000 km, or 7 weeks / 2 months, whichever comes first.
--  * DA 0001 and DA 9999 SP get no QR.
-- Database part; the app and server function km-upload come with it. Runs after 156b; runs twice cleanly.
-- Undo: drop the functions and the two tables (the photos stay in attachments/km/), drop the setting column; re-run 156b.

-- ---------- setting
alter table public.shop_settings add column if not exists km_jump_per_day int not null default 1000;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'shop_settings_km_jump') then
    alter table public.shop_settings add constraint shop_settings_km_jump check (km_jump_per_day between 100 and 20000);
  end if;
end $$;
grant update (km_jump_per_day) on public.shop_settings to authenticated;   -- the shop_settings row policy still decides who
grant select (km_jump_per_day) on public.shop_settings to authenticated;

-- ---------- the QR of each truck (token kept so the sticker can be printed again; nobody reads it but through km_qr_list)
create table if not exists public.vehicle_km_qr (
  vehicle_id uuid primary key references public.vehicles(id) on delete cascade,
  token text not null unique,
  token_hash text not null unique,
  created_at timestamptz not null default now(),
  created_by uuid references public.profiles(id) on delete set null
);
alter table public.vehicle_km_qr enable row level security;
revoke all on public.vehicle_km_qr from anon, authenticated;

-- ---------- the km history
create table if not exists public.vehicle_km_readings (
  id uuid primary key default gen_random_uuid(),
  vehicle_id uuid not null references public.vehicles(id) on delete restrict,
  km int not null check (km between 0 and 5000000),
  photo_path text not null check (photo_path like 'km/%'),
  photo_mime text,
  photo_bytes int,
  driver_name text not null check (char_length(btrim(driver_name)) between 1 and 120),
  read_at timestamptz not null default now(),
  prev_km int,                 -- the truck's km before this reading
  prev_at timestamptz,         -- and when that km was read (null: not known)
  flagged boolean not null default false,   -- rose more than km_jump_per_day per day; the driver confirmed it
  check_status text check (check_status in ('ok', 'wrong')),
  checked_by uuid references public.profiles(id) on delete set null,
  checked_at timestamptz,
  check_note text check (char_length(check_note) <= 200)
);
create index if not exists vehicle_km_readings_vehicle on public.vehicle_km_readings (vehicle_id, read_at desc);
create index if not exists vehicle_km_readings_to_check on public.vehicle_km_readings (read_at) where flagged and check_status is null;
alter table public.vehicle_km_readings enable row level security;
revoke all on public.vehicle_km_readings from anon, authenticated;
grant select on public.vehicle_km_readings to authenticated;
drop policy if exists "staff read km readings" on public.vehicle_km_readings;
create policy "staff read km readings" on public.vehicle_km_readings for select to authenticated using ((select is_staff()));

-- refused sends from the QR page (lower km, too many, same km again): a sign of a misused sticker
create table if not exists public.vehicle_km_refused (
  id bigint generated always as identity primary key,
  vehicle_id uuid not null references public.vehicles(id) on delete cascade,
  km int,
  code text not null,
  at timestamptz not null default now()
);
create index if not exists vehicle_km_refused_at on public.vehicle_km_refused (at desc);
alter table public.vehicle_km_refused enable row level security;
revoke all on public.vehicle_km_refused from anon, authenticated;

-- the photos: bucket "attachments", folder km/<vehicle id>/; written by the server function only, seen by staff
drop policy if exists "km photo read" on storage.objects;
create policy "km photo read" on storage.objects for select to authenticated
  using (bucket_id = 'attachments' and (storage.foldername(name))[1] = 'km' and (select public.is_staff()));

-- ---------- helpers
-- a truck that can have a QR: active, not one of the two temporary plates
create or replace function public.km_qr_vehicle_ok(p_vehicle uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from vehicles v where v.id = p_vehicle and v.status = 'active'
                   and upper(regexp_replace(coalesce(v.plate, ''), '\s', '', 'g')) not in ('DA0001', 'DA9999SP'))
$$;
revoke execute on function public.km_qr_vehicle_ok(uuid) from public, anon, authenticated;

-- every km known for a truck and when it was read: jobs (km in/out), pre-app oil changes, transfers, driver readings
-- (not those marked Salah)
create or replace function public.vehicle_km_points(p_vehicle uuid) returns table (km int, at timestamptz)
language sql stable security definer set search_path = public as $$
  select q.km, q.at from (
    select greatest(coalesce(r.odometer_in, 0), coalesce(r.odometer_out, 0)) as km, coalesce(r.km_in_at, r.created_at) as at
      from repair_orders r where r.vehicle_id = p_vehicle
    union all select o.km, o.done_on::timestamptz from oil_preapp o where o.vehicle_id = p_vehicle and o.km is not null
    union all select t.odometer_km, t.transferred_at::timestamptz from vehicle_transfers t where t.vehicle_id = p_vehicle and t.odometer_km is not null
    union all select k.km, k.read_at from vehicle_km_readings k where k.vehicle_id = p_vehicle and k.check_status is distinct from 'wrong') q
   where q.km > 0 and q.at is not null
$$;
revoke execute on function public.vehicle_km_points(uuid) from public, anon, authenticated;

-- the highest of them
create or replace function public.vehicle_km_best(p_vehicle uuid, out km int, out at timestamptz) returns record
language sql stable security definer set search_path = public as $$
  select p.km, p.at from vehicle_km_points(p_vehicle) p order by p.km desc, p.at desc limit 1
$$;
revoke execute on function public.vehicle_km_best(uuid) from public, anon, authenticated;

create or replace function public.km_token_vehicle(p_token text) returns uuid
language sql stable security definer set search_path = public as $$
  select q.vehicle_id from vehicle_km_qr q
   where q.token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex') and km_qr_vehicle_ok(q.vehicle_id)
$$;
revoke execute on function public.km_token_vehicle(text) from public, anon, authenticated;

-- what a new km would mean: refused (lower; the same km again; too many today), needs the driver's confirmation (too
-- big a rise), or fine
create or replace function public.km_qr_judge(p_vehicle uuid, p_km int, p_confirm boolean) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_last int; v_best record; v_anchor record; v_days numeric; v_rise int; v_limit int; v_flag boolean := false;
        v_pending boolean := false;
begin
  if p_km is null or p_km < 0 or p_km > 5000000 then return jsonb_build_object('ok', false, 'code', 'KM_BAD'); end if;
  if (select count(*) from vehicle_km_readings k where k.vehicle_id = p_vehicle and k.read_at > now() - interval '1 day') >= 10 then
    return jsonb_build_object('ok', false, 'code', 'TOO_MANY');
  end if;
  select mileage_km into v_last from vehicles where id = p_vehicle;
  select * into v_best from vehicle_km_best(p_vehicle);
  v_last := greatest(coalesce(v_last, 0), coalesce(v_best.km, 0));
  if p_km < v_last then return jsonb_build_object('ok', false, 'code', 'KM_LOWER', 'last_km', v_last); end if;
  -- the same km again within 6 hours is recorded already (and can't fill the day's limit)
  if exists (select 1 from vehicle_km_readings k where k.vehicle_id = p_vehicle and k.km = p_km
               and k.read_at > now() - interval '6 hours' and k.check_status is distinct from 'wrong') then
    return jsonb_build_object('ok', false, 'code', 'DUPLICATE', 'last_km', v_last);
  end if;
  v_limit := coalesce((select km_jump_per_day from shop_settings limit 1), 1000);
  -- the rise per day from the highest km known at least a day before, or a reading the driver confirmed / Ahmad
  -- checked (small unconfirmed steps in one day add up); no such km: from the first km known; at least one day
  -- (a reading sent on top of a confirmed rise Ahmad hasn't checked yet is flagged too: it stands on it)
  select x.km, x.at, x.pending into v_anchor from (
      select p.km, p.at, false as pending from vehicle_km_points(p_vehicle) p where p.at <= now() - interval '1 day'
      union all
      select k.km, k.read_at, k.flagged and k.check_status is null from vehicle_km_readings k
       where k.vehicle_id = p_vehicle and (k.flagged or k.check_status = 'ok') and k.check_status is distinct from 'wrong') x
   order by x.km desc, x.at desc, x.pending desc limit 1;
  if v_anchor.km is null then
    select p.km, p.at, false as pending into v_anchor from vehicle_km_points(p_vehicle) p order by p.at, p.km limit 1;
  end if;
  v_pending := coalesce(v_anchor.pending, false);
  if v_anchor.km is not null then
    v_days := greatest(extract(epoch from now() - v_anchor.at) / 86400.0, 1);
    v_rise := p_km - v_anchor.km;
    v_flag := v_rise / v_days > v_limit;
  elsif v_last > 0 then
    -- only the km typed on the truck, with no date: more than 30 days' worth
    v_rise := p_km - v_last;
    v_flag := v_rise > 30 * v_limit;
  end if;
  if v_flag and not coalesce(p_confirm, false) then
    return jsonb_build_object('ok', false, 'code', 'NEEDS_CONFIRM', 'last_km', v_last, 'from_km', coalesce(v_anchor.km, v_last),
                              'rise', v_rise, 'days', round(v_days)::int, 'last_at', v_best.at);
  end if;
  return jsonb_build_object('ok', true, 'flagged', v_flag or v_pending, 'last_km', v_last, 'last_at', v_best.at);
end $$;
revoke execute on function public.km_qr_judge(uuid, int, boolean) from public, anon, authenticated;

-- a refused send, kept for Km perlu dicek (at most 50 a truck a day)
create or replace function public.km_log_refused(p_vehicle uuid, p_km int, p_code text) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  if p_code not in ('KM_LOWER', 'TOO_MANY', 'DUPLICATE') then return; end if;
  if (select count(*) from vehicle_km_refused where vehicle_id = p_vehicle and at > now() - interval '1 day') >= 50 then return; end if;
  insert into vehicle_km_refused (vehicle_id, km, code) values (p_vehicle, p_km, p_code);
  delete from vehicle_km_refused where at < now() - interval '30 days';
end $$;
revoke execute on function public.km_log_refused(uuid, int, text) from public, anon, authenticated;

-- ---------- the page with no login (server function km-upload, service role only)
create or replace function public.km_qr_info(p_token text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v uuid := km_token_vehicle(p_token);
begin
  if v is null then raise exception 'KM_TOKEN_INVALID'; end if;
  -- plate, truck and its last km only (no company, no money)
  return (select jsonb_build_object('vehicle_id', x.id, 'plate', x.plate, 'make', x.make, 'model', x.model, 'year', x.year,
                 'last_km', greatest(coalesce(x.mileage_km, 0), coalesce((vehicle_km_best(x.id)).km, 0)),
                 'last_at', (vehicle_km_best(x.id)).at, 'driver', nullif(btrim(x.driver_name), ''), 'timezone', shop_tz())
            from vehicles x where x.id = v);
end $$;
revoke execute on function public.km_qr_info(text) from public, anon, authenticated;
grant execute on function public.km_qr_info(text) to service_role;

-- checked before the photo is stored
create or replace function public.km_qr_check(p_token text, p_km int, p_confirm boolean) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare v uuid := km_token_vehicle(p_token); j jsonb;
begin
  if v is null then raise exception 'KM_TOKEN_INVALID'; end if;
  j := km_qr_judge(v, p_km, p_confirm);
  if not (j->>'ok')::boolean then perform km_log_refused(v, p_km, j->>'code'); end if;
  return j || jsonb_build_object('vehicle_id', v);
end $$;
revoke execute on function public.km_qr_check(text, int, boolean) from public, anon, authenticated;
grant execute on function public.km_qr_check(text, int, boolean) to service_role;

create or replace function public.km_qr_submit(p_token text, p_km int, p_driver text, p_path text, p_mime text, p_bytes int,
                                               p_confirm boolean) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare v uuid := km_token_vehicle(p_token); j jsonb; v_id uuid;
begin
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
  insert into vehicle_km_readings (vehicle_id, km, photo_path, photo_mime, photo_bytes, driver_name, prev_km, prev_at, flagged)
  values (v, p_km, p_path, p_mime, p_bytes, regexp_replace(btrim(p_driver), '\s+', ' ', 'g'),
          nullif((j->>'last_km')::int, 0), (j->>'last_at')::timestamptz, (j->>'flagged')::boolean)
  returning id into v_id;
  update vehicles set mileage_km = p_km where id = v and coalesce(mileage_km, 0) < p_km;
  return jsonb_build_object('ok', true, 'id', v_id, 'flagged', (j->>'flagged')::boolean, 'km', p_km);
end $$;
revoke execute on function public.km_qr_submit(text, int, text, text, text, int, boolean) from public, anon, authenticated;
grant execute on function public.km_qr_submit(text, int, text, text, text, int, boolean) to service_role;

-- ---------- staff
-- the QRs to print (all trucks that can have one, or one truck); a truck without a QR gets one now
create or replace function public.km_qr_list(p_vehicle uuid default null) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare x record;
begin
  if auth.uid() is not null and not has_permission('edit_jobs') then raise exception 'Not allowed'; end if;
  for x in select v.id from vehicles v left join vehicle_km_qr q on q.vehicle_id = v.id
            where q.vehicle_id is null and km_qr_vehicle_ok(v.id) and (p_vehicle is null or v.id = p_vehicle) loop
    perform km_qr_make(x.id);
  end loop;
  return coalesce((select jsonb_agg(jsonb_build_object('vehicle_id', v.id, 'plate', v.plate, 'make', v.make, 'model', v.model,
                     'year', v.year, 'company', c.display_name, 'token', q.token)
                     order by c.display_name nulls last, v.plate)
                     from vehicles v join vehicle_km_qr q on q.vehicle_id = v.id left join customers c on c.id = v.customer_id
                    where km_qr_vehicle_ok(v.id) and (p_vehicle is null or v.id = p_vehicle)), '[]'::jsonb);
end $$;
revoke execute on function public.km_qr_list(uuid) from public, anon;
grant execute on function public.km_qr_list(uuid) to authenticated;

create or replace function public.km_qr_make(p_vehicle uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
declare v_token text := translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/', '-_');
begin
  insert into vehicle_km_qr (vehicle_id, token, token_hash, created_by)
  values (p_vehicle, v_token, encode(extensions.digest(v_token, 'sha256'), 'hex'), auth.uid())
  on conflict (vehicle_id) do update set token = excluded.token, token_hash = excluded.token_hash,
    created_at = now(), created_by = excluded.created_by;
end $$;
revoke execute on function public.km_qr_make(uuid) from public, anon, authenticated;

-- a new QR for a truck (sticker lost or misused): the old one stops working at once (Pemilik/Admin)
create or replace function public.km_qr_renew(p_vehicle uuid) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
begin
  if not is_owner_or_admin() then raise exception 'Not allowed'; end if;
  if not km_qr_vehicle_ok(p_vehicle) then raise exception 'This vehicle has no QR'; end if;
  perform km_qr_make(p_vehicle);
  return km_qr_list(p_vehicle);
end $$;
revoke execute on function public.km_qr_renew(uuid) from public, anon;
grant execute on function public.km_qr_renew(uuid) to authenticated;

-- Ahmad's check of a reading: Benar (ok) or Salah (wrong: no longer counts; the truck's km goes back to its highest
-- other km, never below the km it had before its first QR reading). Either can be changed again.
create or replace function public.km_reading_check(p_id uuid, p_ok boolean, p_note text default null) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare r vehicle_km_readings%rowtype; v_best int; v_base int; v_new int;
begin
  if not has_permission('edit_jobs') then raise exception 'Not allowed'; end if;
  select * into r from vehicle_km_readings where id = p_id for update;
  if not found then raise exception 'Reading not found'; end if;
  perform 1 from vehicles where id = r.vehicle_id for update;
  update vehicle_km_readings set check_status = case when p_ok then 'ok' else 'wrong' end, checked_by = auth.uid(),
         checked_at = now(), check_note = nullif(btrim(coalesce(p_note, '')), '')
   where id = p_id;
  if p_ok then
    update vehicles set mileage_km = r.km where id = r.vehicle_id and coalesce(mileage_km, 0) < r.km;
  else
    v_best := (vehicle_km_best(r.vehicle_id)).km;
    select k.prev_km into v_base from vehicle_km_readings k where k.vehicle_id = r.vehicle_id
     order by k.read_at, k.prev_km nulls last, k.id limit 1;
    v_new := nullif(greatest(coalesce(v_best, 0), coalesce(v_base, 0)), 0);
    update vehicles set mileage_km = v_new where id = r.vehicle_id and mileage_km = r.km and v_new is distinct from r.km;
  end if;
  return jsonb_build_object('id', p_id, 'check_status', case when p_ok then 'ok' else 'wrong' end,
                            'mileage_km', (select mileage_km from vehicles where id = r.vehicle_id));
end $$;
revoke execute on function public.km_reading_check(uuid, boolean, text) from public, anon;
grant execute on function public.km_reading_check(uuid, boolean, text) to authenticated;

-- readings still to check (dashboard row)
create or replace function public.km_to_check() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when not is_staff() then null else jsonb_build_object(
    'count', (select count(*) from vehicle_km_readings where flagged and check_status is null),
    'list', coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'vehicle_id', k.vehicle_id, 'plate', v.plate, 'km', k.km,
                        'prev_km', k.prev_km, 'read_at', k.read_at, 'driver', k.driver_name, 'photo_path', k.photo_path)
                        order by k.read_at)
                        from vehicle_km_readings k join vehicles v on v.id = k.vehicle_id
                       where k.flagged and k.check_status is null), '[]'::jsonb),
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

-- ---------- a job's km lowered (a typo fixed) takes the truck back to its highest other reading: drivers' readings count
do $do$
declare v_def text; v_new text;
begin
  v_def := replace(pg_get_functiondef('public.job_km_follows()'::regprocedure), chr(13), '');
  if v_def not like '%vehicle_km_readings%' then
    v_new := replace(v_def,
      $a$        union all select o.km from oil_preapp o where o.vehicle_id = new.vehicle_id$a$,
      $b$        union all select o.km from oil_preapp o where o.vehicle_id = new.vehicle_id
        union all select k.km from vehicle_km_readings k where k.vehicle_id = new.vehicle_id and k.check_status is distinct from 'wrong'$b$);
    if v_new = v_def then raise exception '158: job_km_follows did not patch'; end if;
    execute v_new;
  end if;
end $do$;

-- ---------- "Truk perlu dipanggil" (156b) also by km since the last service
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
  lastread as (   -- 158: the newest km a driver sent (not marked Salah)
    select distinct on (k.vehicle_id) k.vehicle_id, k.km, k.read_at, k.flagged and k.check_status is null as to_check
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
           coalesce(nullif(btrim(v.driver_name), ''), l.driver_name) as driver, l.id as job_id, l.job_number, l.day as last_day,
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
      from v left join lastro l on l.vehicle_id = v.id left join lastread lr on lr.vehicle_id = v.id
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
      'last_job_km', w.last_job_km, 'km_since', w.km_since,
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
