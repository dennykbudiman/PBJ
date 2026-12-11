-- 156b: "Truk perlu dipanggil" (trucks to bring in) on the service advisor's dashboard (Denny, 11 Dec).
-- Ahmad calls the CMs and books trucks in instead of waiting for drivers to ask. Three lists of active trucks:
--   never     no job since the app started (2 Nov 2026)
--   due_soon  last job 7 weeks or more ago, but less than 2 months
--   overdue   last job 2 months or more ago
-- A truck with a service schedule that has a next due date goes by the schedule instead, with the same rule as the
-- service reminders (123: overdue at the due point, due soon within Settings' "due soon" km / days); a dated schedule
-- that isn't due yet keeps the truck off the lists. A schedule with only a km due point can't be trusted on its own
-- (the km only changes when the truck comes in), so then the more pressing of the schedule and the job-date rule counts.
-- "Last job" = the newest job the truck came in for: invoiced, or open with km in / past "Dijadwalkan"; a job opened
-- ahead (from a booking, an estimate) or closed without an invoice doesn't count.
-- Left out: trucks that aren't 'active' (in the shop, inactive, sold) and the two temporary plates DA 0001 and
-- DA 9999 SP (they stay in the system). Each row says whether the truck is already booked or is in the shop.
-- Database only for the lists; the app shows them on the dashboard. Runs twice cleanly. Undo: drop the function.

create or replace function public.bring_in_list() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_today date := local_date(); v_tz text := shop_tz(); v_soon_km int; v_soon_days int; v_out jsonb;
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
           (coalesce(r.km_in_at, r.created_at) at time zone v_tz)::date as day   -- the day the truck came in
      from repair_orders r
     where r.closed_at is null and r.vehicle_id in (select id from v)
       and (r.order_status = 'invoice' or r.odometer_in is not null or r.km_in_at is not null
            or r.workflow_status not in ('estimate', 'scheduled'))
     order by r.vehicle_id, coalesce(r.km_in_at, r.created_at) desc, r.id desc),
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
           s.vehicle_id is not null as has_sch, coalesce(s.dated, false) as dated, nullif(s.st, 'ok') as s_list,
           s.name as sch_name, s.next_due_km, s.next_due_date,
           case when l.vehicle_id is null then 'never'
                when v_today >= (l.day + interval '2 months')::date then 'overdue'
                when v_today >= l.day + 49 then 'due_soon' end as j_list   -- 49 days = 7 weeks
      from v left join lastro l on l.vehicle_id = v.id left join sch s on s.vehicle_id = v.id),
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
    'counts', jsonb_build_object(
      'never', count(*) filter (where w.list = 'never'),
      'due_soon', count(*) filter (where w.list = 'due_soon'),
      'overdue', count(*) filter (where w.list = 'overdue'),
      'booked', count(*) filter (where w.ap is not null or w.sh is not null)),
    'rows', coalesce(jsonb_agg(jsonb_build_object(
      'list', w.list, 'by_schedule', w.by_schedule, 'vehicle_id', w.id, 'plate', w.plate, 'make', w.make, 'model', w.model, 'year', w.year,
      'customer_id', w.customer_id, 'company', w.company, 'km', w.mileage_km, 'driver', w.driver,
      'last_day', w.last_day, 'days_since', v_today - w.last_day, 'job_id', w.job_id, 'job_number', w.job_number,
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
