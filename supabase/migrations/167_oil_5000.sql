-- 167: oil every 5.000 km for every truck (Denny, 2 Jan 2027: "5,000 km for every truck: yes").
--   "Truk perlu dipanggil" went by 10.000 km since the last service for trucks without a service schedule; now 5.000 km
--   (due soon from 5.000 less the "due soon" km in Settings), or 7 weeks / 2 months as before, whichever comes first.
--   A truck whose schedule has no km for the oil (last km unknown, or another kind of service) is listed by the same
--   5.000 km. Schedules themselves aren't changed: the imported ones are 5.000 km / 2 months already.
-- Runs after 164; runs twice cleanly. Undo: re-run bring_in_list of 164.
create or replace function public.bring_in_list() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_today date := local_date(); v_tz text := shop_tz(); v_soon_km int; v_near_km int; v_soon_days int; v_out jsonb;
        c_every_km constant int := 5000;   -- 167: oil every 5.000 km for every truck (Denny, 2 Jan; was 10.000)
begin
  -- the people who book trucks in (Owner, Admin, Service advisor)
  if auth.uid() is not null and not has_permission('edit_jobs') then raise exception 'Not allowed'; end if;
  select coalesce(s.due_soon_km, 1000), coalesce(s.due_soon_days, 14) into v_soon_km, v_soon_days from shop_settings s limit 1;
  v_soon_km := coalesce(v_soon_km, 1000); v_soon_days := coalesce(v_soon_days, 14);
  -- 167: "due soon" within 5.000 km or more would be every truck: then 1.000 km, for the trucks that go by the km since
  -- their last service (a schedule keeps to the setting)
  v_near_km := case when v_soon_km < c_every_km then v_soon_km else 1000 end;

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
           bool_or(ss.next_due_date is not null) over (partition by ss.vehicle_id) as dated,
           -- 167: its oil schedule says at which km the next change is due
           bool_or(ss.next_due_km is not null and oil_is_schedule(ss.name)) over (partition by ss.vehicle_id) as oil_km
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
           s.vehicle_id is not null as has_sch, coalesce(s.dated, false) as dated, coalesce(s.oil_km, false) as oil_km, nullif(s.st, 'ok') as s_list,
           s.name as sch_name, s.next_due_km, s.next_due_date,
           -- 158: km since the last service, or the date (7 weeks / 2 months), whichever comes first
           case when l.vehicle_id is null then 'never'
                when v_today >= (l.day + interval '2 months')::date
                  or (l.km is not null and v.mileage_km - l.km >= c_every_km) then 'overdue'
                when v_today >= l.day + 49
                  or (l.km is not null and v.mileage_km - l.km >= c_every_km - v_near_km) then 'due_soon' end as j_list,
           case when l.vehicle_id is not null and l.km is not null and v.mileage_km - l.km >= c_every_km - v_near_km
                     and not (v_today >= l.day + 49) then 'km'
                when l.vehicle_id is not null and l.km is not null and v.mileage_km - l.km >= c_every_km
                     and not (v_today >= (l.day + interval '2 months')::date) then 'km'
                else 'date' end as j_why,
           case when v.mileage_km - l.km >= c_every_km then 'overdue' when v.mileage_km - l.km >= c_every_km - v_near_km then 'due_soon' end as k_list
      from v left join lastsvc l on l.vehicle_id = v.id left join lastread lr on lr.vehicle_id = v.id
      left join sch s on s.vehicle_id = v.id),
  cls as (
    select p.*, z.list, (p.has_sch and z.list is not null and z.list is not distinct from p.s_list) as by_schedule
      from pre p
      cross join lateral (select case
          when not p.has_sch then p.j_list
          when p.dated and p.oil_km then p.s_list
          -- 167: a schedule by date only, or not for the oil: 5.000 km since the last service counts too
          when p.dated then (select x from unnest(array[p.s_list, p.k_list]) x where x is not null
                 order by case x when 'overdue' then 0 else 1 end limit 1)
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
    'every_km', c_every_km, 'soon_km', c_every_km - v_near_km,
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
      'why', case when w.by_schedule then 'schedule' when w.list = 'never' then 'never' when w.dated then 'km' else w.j_why end,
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
