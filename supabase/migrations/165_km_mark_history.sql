-- 165: km marks (Denny, 1 Jan 2027, update list step 1).
--  1. Every Benar / Salah on a driver's km is kept: what it was, what it became, by whom and when. Written by a trigger,
--     so no way of marking goes past it; the app can only read it.
--  2. A km that is marked can only be marked otherwise by Owner/Admin. Checked in km_reading_check (the only function
--     that marks; logins can't write the table) and again by a trigger on the table.
-- Runs after 164; runs twice cleanly. SQL first, then the app: the older app keeps working (its button is refused).
-- Undo: re-run km_reading_check of 158, drop the two triggers and the table vehicle_km_marks.

create table if not exists public.vehicle_km_marks (
  id uuid primary key default gen_random_uuid(),
  seq bigint generated always as identity,
  reading_id uuid not null references public.vehicle_km_readings(id) on delete cascade,
  was text check (was in ('ok', 'wrong')),              -- null: the first mark
  mark text check (mark in ('ok', 'wrong')),            -- null: the mark was taken off (only by hand in the database)
  marked_by uuid references public.profiles(id) on delete set null,
  marked_at timestamptz not null default now());
create index if not exists vehicle_km_marks_reading on public.vehicle_km_marks (reading_id, seq);
create index if not exists vehicle_km_marks_marked_by on public.vehicle_km_marks (marked_by);
alter table public.vehicle_km_marks enable row level security;
revoke all on public.vehicle_km_marks from public, anon, authenticated;   -- read through km_mark_history

-- marks from before this update: the last one is known
insert into public.vehicle_km_marks (reading_id, mark, marked_by, marked_at)
select k.id, k.check_status, k.checked_by, coalesce(k.checked_at, k.read_at) from public.vehicle_km_readings k
 where k.check_status is not null and not exists (select 1 from public.vehicle_km_marks m where m.reading_id = k.id)
 order by k.checked_at nulls first, k.id;

create or replace function public.km_mark_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.check_status is not distinct from old.check_status then return new; end if;
  if old.check_status is not null and auth.uid() is not null and not is_owner_or_admin() then
    raise exception 'This km is already marked; only the Owner or an Admin can change it';
  end if;
  insert into vehicle_km_marks (reading_id, was, mark, marked_by) values (old.id, old.check_status, new.check_status, auth.uid());
  return new;
end $$;
revoke execute on function public.km_mark_guard() from public, anon, authenticated;
create or replace trigger vehicle_km_readings_mark before update on public.vehicle_km_readings
  for each row execute function public.km_mark_guard();

-- 158's function: the lock, and pressing the same mark again changes nothing (the first one stays the one on record)
create or replace function public.km_reading_check(p_id uuid, p_ok boolean, p_note text default null) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare r vehicle_km_readings%rowtype; v_best int; v_base int; v_new int; v_mark text := case when p_ok then 'ok' when not p_ok then 'wrong' end;
begin
  if not has_permission('edit_jobs') then raise exception 'Not allowed'; end if;
  if v_mark is null then raise exception 'Choose right or wrong'; end if;
  select * into r from vehicle_km_readings where id = p_id for update;   -- two people at once: the second one waits, then sees the mark
  if not found then raise exception 'Reading not found'; end if;
  if r.check_status is distinct from v_mark then
    if r.check_status is not null and not is_owner_or_admin() then
      raise exception 'This km is already marked; only the Owner or an Admin can change it';
    end if;
    perform 1 from vehicles where id = r.vehicle_id for update;
    update vehicle_km_readings set check_status = v_mark, checked_by = auth.uid(),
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
  end if;
  return jsonb_build_object('id', p_id, 'check_status', v_mark,
                            'mileage_km', (select mileage_km from vehicles where id = r.vehicle_id));
end $$;
revoke execute on function public.km_reading_check(uuid, boolean, text) from public, anon;
grant execute on function public.km_reading_check(uuid, boolean, text) to authenticated;

-- the marks, newest first: of one truck, or the last 50 of all trucks (Km perlu dicek). Staff only, as the km themselves.
create or replace function public.km_mark_history(p_vehicle uuid default null) returns jsonb
language sql stable security definer set search_path = public as $$
  select case when not is_staff() then null else coalesce((select jsonb_agg(to_jsonb(x) order by x.seq desc) from (
    select m.seq, m.reading_id, m.was, m.mark, m.marked_at, p.name as marked_by, k.vehicle_id, v.plate, k.km, k.read_at, k.driver_name as driver
      from vehicle_km_marks m join vehicle_km_readings k on k.id = m.reading_id join vehicles v on v.id = k.vehicle_id
      left join profiles p on p.id = m.marked_by
     where p_vehicle is null or k.vehicle_id = p_vehicle
     order by m.seq desc limit case when p_vehicle is null then 50 else 1000 end) x), '[]'::jsonb) end
$$;
revoke execute on function public.km_mark_history(uuid) from public, anon;
grant execute on function public.km_mark_history(uuid) to authenticated;
