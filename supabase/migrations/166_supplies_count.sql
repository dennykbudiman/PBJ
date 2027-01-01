-- 166: weekly count of shop supplies (Denny, 1–2 Jan 2027, update list step 2).
--   "akhmad should do the stock check weekly"; which items are counted is chosen in the app.
-- How it works:
--   * The Owner or an Admin keeps the list of items (name, unit) and ticks which ones are counted.
--   * Once a week (Settings: the day, Saturday unless changed) whoever keeps the stock (manage_inventory: Service advisor,
--     Admin, Owner) types what is left of each item. Used = left last time + bought since − left now.
--   * Bought: purchases are supplies lines on a stock PO (154) with a receipt total and free text, no items. So a purchase
--     can now say what was in it (supply_line_set: items and quantities, or "nothing that is counted"), from "Tambah
--     belanja" or later from the count page, which lists the purchases that still need it. Something that came in without
--     a PO is typed on the count itself.
--   * Quantities only: no function here returns a price.
--   * A count can be corrected by the person who counts on the day it was entered, after that by Owner/Admin; every
--     changed figure is kept (who, when, from what to what).
-- Nothing of 152/154 (money, split, payments) changes. Runs after 165; runs twice cleanly. SQL first, then the app.
-- Undo: drop the functions supply_* made here, the tables supply_items, supply_counts, supply_count_lines,
--       supply_count_changes, supply_ins, supply_lines_sorted and the column shop_settings.supplies_count_day.

-- ===== 1. Settings: the day ======================================================================================
alter table public.shop_settings add column if not exists supplies_count_day text not null default 'sat';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'shop_settings_supplies_count_day') then
    alter table public.shop_settings add constraint shop_settings_supplies_count_day
      check (supplies_count_day in ('mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'));
  end if;
end $$;
grant select (supplies_count_day), update (supplies_count_day) on public.shop_settings to authenticated;   -- (who may change settings: the table's policy)

-- ===== 2. Tables (read and written through the functions below only) ============================================
create table if not exists public.supply_items (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 80),
  unit text not null check (char_length(btrim(unit)) between 1 and 20),
  counted boolean not null default true,
  created_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now());
create unique index if not exists supply_items_name on public.supply_items (lower(regexp_replace(btrim(name), '\s+', ' ', 'g')));

create table if not exists public.supply_counts (
  id uuid primary key default gen_random_uuid(),
  day date not null unique,
  note text check (char_length(note) <= 300),
  counted_by uuid default auth.uid() references public.profiles(id) on delete set null,
  counted_at timestamptz not null default now());

create table if not exists public.supply_count_lines (
  id uuid primary key default gen_random_uuid(),
  count_id uuid not null references public.supply_counts(id) on delete cascade,
  item_id uuid not null references public.supply_items(id) on delete restrict,
  left_qty numeric(12,2) not null check (left_qty >= 0),
  unique (count_id, item_id));
create index if not exists supply_count_lines_item on public.supply_count_lines (item_id);

-- what came in: on a purchase (a supplies line of a PO) or typed on a count
create table if not exists public.supply_ins (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.supply_items(id) on delete restrict,
  qty numeric(12,2) not null check (qty > 0),
  po_item_id uuid references public.purchase_order_items(id) on delete cascade,
  count_id uuid references public.supply_counts(id) on delete cascade,
  created_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  check (num_nonnulls(po_item_id, count_id) = 1));
create unique index if not exists supply_ins_line on public.supply_ins (po_item_id, item_id) where po_item_id is not null;
create unique index if not exists supply_ins_count on public.supply_ins (count_id, item_id) where count_id is not null;
create index if not exists supply_ins_item on public.supply_ins (item_id);

-- purchases somebody has looked at: what was in them is known (also when nothing in it is counted)
create table if not exists public.supply_lines_sorted (
  po_item_id uuid primary key references public.purchase_order_items(id) on delete cascade,
  after_count boolean not null default false,          -- bought on a day of a count, after that count was done
  sorted_by uuid default auth.uid() references public.profiles(id) on delete set null,
  sorted_at timestamptz not null default now());

create table if not exists public.supply_count_changes (
  seq bigint generated always as identity primary key,
  count_id uuid not null references public.supply_counts(id) on delete cascade,
  item_id uuid not null references public.supply_items(id) on delete cascade,
  kind text not null check (kind in ('left', 'in')),
  was numeric(12,2), now numeric(12,2),
  by uuid default auth.uid() references public.profiles(id) on delete set null,
  at timestamptz not null default now());
create index if not exists supply_count_changes_count on public.supply_count_changes (count_id, seq);

do $$ declare t text; begin
  foreach t in array array['supply_items', 'supply_counts', 'supply_count_lines', 'supply_ins', 'supply_lines_sorted', 'supply_count_changes'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
  end loop;
  foreach t in array array['supply_items', 'supply_counts', 'supply_count_lines', 'supply_ins'] loop
    execute format('drop trigger if exists log_%s on public.%I', t, t);
    execute format('create trigger log_%s after insert or delete or update on public.%I for each row execute function public.log_activity()', t, t);
  end loop;
end $$;

-- ===== 3. Who ====================================================================================================
create or replace function public.supply_can_count() returns boolean language sql stable security definer set search_path = public as $$
  select is_staff() and has_permission('manage_inventory')
$$;
-- what was in a purchase: also the Cashier, who may enter purchases
create or replace function public.supply_can_sort() returns boolean language sql stable security definer set search_path = public as $$
  select is_staff() and (has_permission('manage_inventory') or has_permission('pay_supplier_bills'))
$$;
revoke execute on function public.supply_can_count(), public.supply_can_sort() from public, anon, authenticated;

-- ===== 4. What came in before each count =========================================================================
-- Each thing that came in belongs to the first count after it: the count it was typed on, or the first count on or
-- after the day the purchase was received. null: after the last count.
create or replace function public.supply_ins_placed() returns table (id uuid, item_id uuid, qty numeric, po_item_id uuid, count_id uuid, day date)
language sql stable security definer set search_path = public as $$
  select i.id, i.item_id, i.qty, i.po_item_id, i.count_id, c.day
    from supply_ins i join supply_counts c on c.id = i.count_id
  union all
  select i.id, i.item_id, i.qty, i.po_item_id,
         (select c.id from supply_counts c where c.day > l.delivered_at or (c.day = l.delivered_at and not coalesce(s.after_count, false)) order by c.day limit 1),
         l.delivered_at
    from supply_ins i join purchase_order_items l on l.id = i.po_item_id left join supply_lines_sorted s on s.po_item_id = l.id
   where l.supplies and l.qty_delivered > 0 and l.delivered_at is not null
$$;
revoke execute on function public.supply_ins_placed() from public, anon, authenticated;

-- One row per item per count: what was left, what came in since that item's count before, how much was used.
-- used is null for an item's first count (nothing to compare with); below 0: something came in that isn't written down.
create or replace function public.supply_usage() returns table (item_id uuid, count_id uuid, day date, left_qty numeric, prev_day date, prev_left numeric,
                                                                 bought numeric, used numeric, days int)
language sql stable security definer set search_path = public as $$
  with l as (
    select x.item_id, x.count_id, c.day, x.left_qty,
           lag(c.day) over w as prev_day, lag(x.left_qty) over w as prev_left
      from supply_count_lines x join supply_counts c on c.id = x.count_id
    window w as (partition by x.item_id order by c.day)),
  p as (select i.item_id, i.qty, c.day from supply_ins_placed() i join supply_counts c on c.id = i.count_id)
  select l.item_id, l.count_id, l.day, l.left_qty, l.prev_day, l.prev_left, b.qty,
         case when l.prev_day is not null then l.prev_left + b.qty - l.left_qty end, l.day - l.prev_day
    from l cross join lateral (select coalesce(sum(p.qty), 0) as qty from p where p.item_id = l.item_id and p.day <= l.day and p.day > l.prev_day) b
$$;
revoke execute on function public.supply_usage() from public, anon, authenticated;

-- The week's count: the latest count day up to today; done when counted on it, after it, or up to two days before
create or replace function public.supply_count_due() returns jsonb
language sql stable security definer set search_path = public as $$
  with s as (select supplies_count_day as k, array_position(array['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'], supplies_count_day) as dow, local_date() as today from shop_settings limit 1),
  d as (select s.*, s.today - ((extract(isodow from s.today)::int - s.dow + 7) % 7) as due_on from s),
  n as (select count(*)::int as n from supply_items where counted),
  l as (select max(day) as day from supply_counts)
  select case when supply_can_count() then jsonb_build_object(
    'day', d.k, 'today', d.today, 'due_on', d.due_on, 'items', n.n, 'last', l.day,
    'done', coalesce(l.day >= d.due_on - 2, false),
    -- the first count ever isn't late: it is asked for from the day the list is made
    'late', case when n.n > 0 and l.day is not null and l.day < d.due_on - 2 then d.today - d.due_on else 0 end) end
    from d, n, l
$$;
revoke execute on function public.supply_count_due() from public, anon;
grant execute on function public.supply_count_due() to authenticated;

-- ===== 5. The page ===============================================================================================
create or replace function public.supply_page() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_first date := (select min(day) from supply_counts); v_last supply_counts%rowtype;
begin
  if not supply_can_count() then raise exception 'Not allowed'; end if;
  select * into v_last from supply_counts order by day desc limit 1;
  return jsonb_build_object(
    'due', supply_count_due(),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'unit', i.unit, 'counted', i.counted,
               'used_before', exists (select 1 from supply_count_lines x where x.item_id = i.id) or exists (select 1 from supply_ins x where x.item_id = i.id),
               'since', (select coalesce(sum(p.qty), 0) from supply_ins_placed() p where p.item_id = i.id and p.count_id is null),
               'history', coalesce(h.h, '[]'::jsonb)) order by lower(i.name))
        from supply_items i left join lateral (
          select jsonb_agg(jsonb_build_object('count_id', u.count_id, 'day', u.day, 'left', u.left_qty, 'bought', u.bought, 'used', u.used, 'days', u.days,
                                              'prev_day', u.prev_day) order by u.day desc) as h
            from (select * from supply_usage() x where x.item_id = i.id order by x.day desc limit 26) u) h on true), '[]'::jsonb),
    -- purchases since the first count: the ones that don't say yet what was in them, and the last ones that do
    'purchases', coalesce((
      select jsonb_agg(x.o order by x.sorted, x.day desc, x.at desc) from (
        select l.delivered_at as day, l.created_at as at, d.po_item_id is not null as sorted,
               jsonb_build_object('line_id', l.id, 'po_id', po.id, 'po_number', po.po_number, 'day', l.delivered_at, 'name', l.name, 'qty', l.qty_delivered,
                 'shop', s.name, 'sorted', d.po_item_id is not null, 'after_count', coalesce(d.after_count, false),
                 'rows', (select coalesce(jsonb_agg(jsonb_build_object('item_id', x.item_id, 'qty', x.qty) order by x.created_at, x.id), '[]') from supply_ins x where x.po_item_id = l.id)) as o
          from purchase_order_items l join purchase_orders po on po.id = l.po_id join suppliers s on s.id = po.supplier_id
          left join supply_lines_sorted d on d.po_item_id = l.id
         where l.supplies and l.qty_delivered > 0 and l.delivered_at >= v_first
         order by d.po_item_id is not null, l.delivered_at desc, l.created_at desc limit 60) x), '[]'::jsonb),
    'counts', coalesce((
      select jsonb_agg(jsonb_build_object('id', c.id, 'day', c.day, 'note', c.note, 'at', c.counted_at, 'by', p.name,
               'can_edit', is_owner_or_admin() or (c.counted_at at time zone shop_tz())::date = local_date(),
               'lines', (select coalesce(jsonb_agg(jsonb_build_object('item_id', x.item_id, 'left', x.left_qty)), '[]') from supply_count_lines x where x.count_id = c.id),
               'ins', (select coalesce(jsonb_agg(jsonb_build_object('item_id', x.item_id, 'qty', x.qty)), '[]') from supply_ins x where x.count_id = c.id),
               'changes', (select coalesce(jsonb_agg(jsonb_build_object('item', i.name, 'unit', i.unit, 'kind', g.kind, 'was', g.was, 'now', g.now, 'by', q.name, 'at', g.at) order by g.seq desc), '[]')
                             from supply_count_changes g join supply_items i on i.id = g.item_id left join profiles q on q.id = g.by where g.count_id = c.id)) order by c.day desc)
        from (select * from supply_counts order by day desc limit 26) c left join profiles p on p.id = c.counted_by), '[]'::jsonb));
end $$;
revoke execute on function public.supply_page() from public, anon;
grant execute on function public.supply_page() to authenticated;

-- ===== 6. The list of items (Owner/Admin) ========================================================================
create or replace function public.supply_item_save(p_id uuid, p_name text, p_unit text, p_counted boolean default true) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g'); v_unit text := regexp_replace(btrim(coalesce(p_unit, '')), '\s+', ' ', 'g'); v_id uuid;
begin
  if not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can change the list of items'; end if;
  if v_name = '' then raise exception 'Enter the name of the item'; end if;
  if char_length(v_name) > 80 then raise exception 'The name is too long'; end if;
  if v_unit = '' then raise exception 'Enter the unit, for example kg or can'; end if;
  if char_length(v_unit) > 20 then raise exception 'The unit is too long'; end if;
  if exists (select 1 from supply_items where lower(name) = lower(v_name) and id is distinct from p_id) then raise exception 'This item is already on the list'; end if;
  if p_id is null then
    insert into supply_items (name, unit, counted) values (v_name, v_unit, coalesce(p_counted, true)) returning id into v_id;
  else
    update supply_items set name = v_name, unit = v_unit, counted = coalesce(p_counted, counted), updated_at = now() where id = p_id returning id into v_id;
    if v_id is null then raise exception 'Item not found'; end if;
  end if;
  return v_id;
end $$;
revoke execute on function public.supply_item_save(uuid, text, text, boolean) from public, anon;
grant execute on function public.supply_item_save(uuid, text, text, boolean) to authenticated;

create or replace function public.supply_item_delete(p_id uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  if not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can change the list of items'; end if;
  if exists (select 1 from supply_count_lines where item_id = p_id) or exists (select 1 from supply_ins where item_id = p_id) then
    raise exception 'This item has already been counted: untick it instead, so its history stays';
  end if;
  delete from supply_items where id = p_id;
  if not found then raise exception 'Item not found'; end if;
end $$;
revoke execute on function public.supply_item_delete(uuid) from public, anon;
grant execute on function public.supply_item_delete(uuid) to authenticated;

-- ===== 7. Saving a count =========================================================================================
-- p_id null: a new one. p_lines: [{item_id, left}] (left null: not counted this time), p_ins: [{item_id, qty}] what came
-- in without a PO since the last count (qty null or 0: nothing).
create or replace function public.supply_count_save(p_id uuid, p_day date, p_lines jsonb, p_ins jsonb default '[]', p_note text default null) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare c supply_counts%rowtype; v_new boolean; r record; v_today date := local_date();
begin
  if not supply_can_count() then raise exception 'Not allowed'; end if;
  perform pg_advisory_xact_lock(166, 1);   -- one save at a time
  if jsonb_typeof(coalesce(p_lines, '[]')) <> 'array' or jsonb_typeof(coalesce(p_ins, '[]')) <> 'array' then raise exception 'Not allowed'; end if;
  select * into c from supply_counts where id = p_id;
  v_new := c.id is null;
  if v_new then
    if p_day is null or p_day > v_today then raise exception 'The date can''t be empty or in the future'; end if;
    if p_day < v_today - 7 and not is_owner_or_admin() then raise exception 'A count can be entered up to 7 days back; ask the Owner or an Admin'; end if;
    if exists (select 1 from supply_counts where day = p_day) then raise exception 'There is already a count for this day: change that one'; end if;
    if exists (select 1 from supply_counts where day > p_day) then raise exception 'There is already a later count'; end if;
  elsif not is_owner_or_admin() and (c.counted_at at time zone shop_tz())::date <> v_today then
    raise exception 'Only the Owner or an Admin can change a count after the day it was entered';
  end if;
  for r in select * from jsonb_to_recordset(coalesce(p_lines, '[]')) x(item_id uuid, "left" numeric)
            union all select * from jsonb_to_recordset(coalesce(p_ins, '[]')) y(item_id uuid, qty numeric) loop
    if r."left" < 0 or r."left" > 1000000 or r."left" <> round(r."left", 2) then raise exception 'Check the quantity'; end if;
    if not exists (select 1 from supply_items where id = r.item_id) then raise exception 'Item not found'; end if;
  end loop;
  if not exists (select 1 from jsonb_to_recordset(coalesce(p_lines, '[]')) x("left" numeric) where x."left" is not null) then
    raise exception 'Fill in what is left of at least one item';
  end if;
  if v_new then
    insert into supply_counts (id, day, note) values (coalesce(p_id, gen_random_uuid()), p_day, nullif(left(btrim(p_note), 300), '')) returning * into c;
  else
    update supply_counts set note = nullif(left(btrim(p_note), 300), '') where id = c.id and note is distinct from nullif(left(btrim(p_note), 300), '');
  end if;
  -- the figures; on a correction each one that changes is kept. Items not sent stay as they are.
  for r in
    select x.item_id, 'left' as kind, max(x."left") as v, (select l.left_qty from supply_count_lines l where l.count_id = c.id and l.item_id = x.item_id) as was
      from jsonb_to_recordset(coalesce(p_lines, '[]')) x(item_id uuid, "left" numeric) group by x.item_id
    union all
    select x.item_id, 'in', nullif(max(x.qty), 0), (select i.qty from supply_ins i where i.count_id = c.id and i.item_id = x.item_id)
      from jsonb_to_recordset(coalesce(p_ins, '[]')) x(item_id uuid, qty numeric) group by x.item_id loop
    continue when r.v is not distinct from r.was;
    if r.kind = 'left' then
      if r.v is null then delete from supply_count_lines where count_id = c.id and item_id = r.item_id;
      else insert into supply_count_lines (count_id, item_id, left_qty) values (c.id, r.item_id, r.v)
           on conflict (count_id, item_id) do update set left_qty = excluded.left_qty; end if;
    else
      if r.v is null then delete from supply_ins where count_id = c.id and item_id = r.item_id;
      else insert into supply_ins (count_id, item_id, qty) values (c.id, r.item_id, r.v)
           on conflict (count_id, item_id) where count_id is not null do update set qty = excluded.qty; end if;
    end if;
    if not v_new then insert into supply_count_changes (count_id, item_id, kind, was, now) values (c.id, r.item_id, r.kind, r.was, r.v); end if;
  end loop;
  return c.id;
end $$;
revoke execute on function public.supply_count_save(uuid, date, jsonb, jsonb, text) from public, anon;
grant execute on function public.supply_count_save(uuid, date, jsonb, jsonb, text) to authenticated;

-- A count made by mistake (Owner/Admin); the activity log keeps what it said
create or replace function public.supply_count_delete(p_id uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  if not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can do this'; end if;
  perform pg_advisory_xact_lock(166, 1);
  delete from supply_counts where id = p_id;
  if not found then raise exception 'Count not found'; end if;
end $$;
revoke execute on function public.supply_count_delete(uuid) from public, anon;
grant execute on function public.supply_count_delete(uuid) to authenticated;

-- ===== 8. What was in a purchase =================================================================================
-- the items to choose from, and what is written down for this purchase (p_line null: a new purchase)
create or replace function public.supply_line_get(p_line uuid default null) returns jsonb
language sql stable security definer set search_path = public as $$
  select case when supply_can_sort() then jsonb_build_object(
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'unit', i.unit) order by lower(i.name)) from supply_items i
                        where i.counted or exists (select 1 from supply_ins x where x.po_item_id = p_line and x.item_id = i.id)), '[]'),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('item_id', x.item_id, 'qty', x.qty) order by x.created_at, x.id) from supply_ins x where x.po_item_id = p_line), '[]'),
    'after_count', coalesce((select after_count from supply_lines_sorted where po_item_id = p_line), false),
    'count_days', coalesce((select jsonb_agg(day) from (select day from supply_counts order by day desc limit 60) d), '[]')) end
$$;
revoke execute on function public.supply_line_get(uuid) from public, anon;
grant execute on function public.supply_line_get(uuid) to authenticated;

-- p_po: the PO just made by "Tambah belanja" (its one supplies line), instead of p_line. p_rows [] = nothing that is counted.
create or replace function public.supply_line_set(p_line uuid, p_rows jsonb, p_after_count boolean default false, p_po uuid default null) returns void
language plpgsql volatile security definer set search_path = public as $$
declare v_line uuid := p_line; r record;
begin
  if not supply_can_sort() then raise exception 'Not allowed'; end if;
  if v_line is null then select id into v_line from purchase_order_items where po_id = p_po and supplies order by created_at limit 1; end if;
  perform 1 from purchase_order_items where id = v_line and supplies for update;
  if not found then raise exception 'Purchase not found'; end if;
  if jsonb_typeof(coalesce(p_rows, '[]')) <> 'array' then raise exception 'Not allowed'; end if;
  for r in select * from jsonb_to_recordset(coalesce(p_rows, '[]')) x(item_id uuid, qty numeric) loop
    if r.qty is null or r.qty <= 0 or r.qty > 1000000 or r.qty <> round(r.qty, 2) then raise exception 'Check the quantity'; end if;
    if not exists (select 1 from supply_items where id = r.item_id) then raise exception 'Item not found'; end if;
  end loop;
  delete from supply_ins i where i.po_item_id = v_line
     and not exists (select 1 from jsonb_to_recordset(coalesce(p_rows, '[]')) x(item_id uuid) where x.item_id = i.item_id);
  insert into supply_ins (po_item_id, item_id, qty)
  select v_line, x.item_id, sum(x.qty) from jsonb_to_recordset(coalesce(p_rows, '[]')) x(item_id uuid, qty numeric) group by x.item_id
  on conflict (po_item_id, item_id) where po_item_id is not null do update set qty = excluded.qty where supply_ins.qty <> excluded.qty;
  insert into supply_lines_sorted (po_item_id, after_count) values (v_line, coalesce(p_after_count, false))
  on conflict (po_item_id) do update set after_count = excluded.after_count, sorted_by = auth.uid(), sorted_at = now();
end $$;
revoke execute on function public.supply_line_set(uuid, jsonb, boolean, uuid) from public, anon;
grant execute on function public.supply_line_set(uuid, jsonb, boolean, uuid) to authenticated;
