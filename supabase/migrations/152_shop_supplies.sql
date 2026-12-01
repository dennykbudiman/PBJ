-- 152: shop supplies (bahan bengkel) shared by vehicle count, one line per book per month (item 57).
-- Denny, 20 Nov: consumables only; split by the vehicles counted at the end of the month; DA 0000 / DA 0001 don't count;
-- a switch per vehicle. 24 Nov: no catalog, no per-item split: "one whole shop supplies item line to every pt for all
-- shop supplies purchased that month". 30 Nov: grease is shop supplies; PBJ 1, 2 and 3 are separate books; usually
-- paid by PIJ 1 (sometimes PBJ 1), recorded per purchase; PT. Putra Niaga Bersama left out for now.
--
-- How it works:
--   purchases (supplies_purchases: date, shop, receipt total, PT · book that paid, note) of a month are split over the
--   books by the vehicles counting at the end of that month (vehicle switch on, not sold/inactive, company active and
--   paying suppliers directly). Each payer's amount is split on its own, whole rupiah, rounding to the largest
--   remainders. A book owes each payer its share; the payer's own share nets out. Tandai lunas per book, payer and
--   month (Owner/Admin, after the month); a month with payments is locked (purchases, count corrections).
--   Tagihan bulanan: one line per month; Tagihan PT: the same per PT.
-- Runs twice cleanly.

-- ============================================================================================================
-- A. Which vehicles count
-- ============================================================================================================
alter table public.vehicles add column if not exists counts_for_supplies boolean not null default true;
grant select (counts_for_supplies) on public.vehicles to authenticated;

create or replace view public.vehicles_read with (security_barrier = true) as
select t.id, t.customer_id, t.plate, t.make, t.model, t.year, t.vin, t.type, t.fuel_type, t.status, t.mileage_km,
       case when (select public.is_staff()) then t.notes else null::text end as notes,
       t.created_at, t.updated_at, t.driver_name, t.driver_phone, t.counts_for_supplies
from public.vehicles t
where (select public.is_staff()) or t.customer_id in (select public.fleet_customer_ids());
revoke all on public.vehicles_read from public, anon;
grant select on public.vehicles_read to authenticated;

-- The first day purchases are entered in the app (earlier ones were settled outside it).
create or replace function public.supplies_from() returns date language sql stable set search_path = public as $$
  select coalesce(nullif(current_setting('axle.supplies_from', true), '')::date, date '2026-11-01')
$$;
revoke execute on function public.supplies_from() from public, anon;
grant execute on function public.supplies_from() to authenticated;

-- Book of a company, as the statements name it
create or replace function public.company_payer(c customers) returns text language sql stable security definer set search_path = public as $$
  select canon_payer(coalesce(nullif(btrim(c.payer_name), ''), c.display_name))
$$;
create or replace function public.company_book(c customers) returns text language sql immutable set search_path = public as $$
  select regexp_replace(btrim(coalesce(nullif(btrim(c.book_name), ''), c.display_name)), '\s+', ' ', 'g')
$$;
revoke execute on function public.company_payer(customers) from public, anon, authenticated;
revoke execute on function public.company_book(customers) from public, anon, authenticated;

-- History: each vehicle's state over time, so a past month's count never moves.
-- sharing = its company is active and pays suppliers directly; counts = sharing, switch on, not sold/inactive.
create table if not exists public.supplies_vehicle_log (
  id bigint generated always as identity primary key,
  vehicle_id uuid not null,
  at timestamptz not null default now(),
  sharing boolean not null,
  counts boolean not null,
  customer_id uuid,
  payer text,
  book text,
  plate text,
  company text
);
create index if not exists supplies_vehicle_log_vehicle_at on public.supplies_vehicle_log (vehicle_id, at desc, id desc);
alter table public.supplies_vehicle_log enable row level security;
revoke all on public.supplies_vehicle_log from public, anon, authenticated;

create or replace function public.supplies_log_vehicle(p_vehicle uuid) returns void
language plpgsql security definer set search_path = public as $$
declare n record; o supplies_vehicle_log%rowtype; v_found boolean; o_found boolean;
begin
  select coalesce(c.active and c.paid_direct, false) as sharing,
         coalesce(c.active and c.paid_direct and v.counts_for_supplies and v.status not in ('inactive', 'sold'), false) as counts,
         v.customer_id, company_payer(c) as payer, company_book(c) as book, v.plate, c.display_name as company
    into n
    from vehicles v left join customers c on c.id = v.customer_id where v.id = p_vehicle;
  v_found := found;
  select * into o from supplies_vehicle_log where vehicle_id = p_vehicle order by at desc, id desc limit 1;
  o_found := found;
  if not v_found then          -- deleted
    if o_found and (o.sharing or o.counts) then
      insert into supplies_vehicle_log (vehicle_id, sharing, counts, customer_id, payer, book, plate, company)
      values (p_vehicle, false, false, o.customer_id, o.payer, o.book, o.plate, o.company);
    end if;
    return;
  end if;
  if o_found and o.sharing = n.sharing and o.counts = n.counts and o.customer_id is not distinct from n.customer_id
     and payer_key(o.payer) is not distinct from payer_key(n.payer) and payer_key(o.book) is not distinct from payer_key(n.book)
     and o.plate is not distinct from n.plate and o.company is not distinct from n.company then
    return;
  end if;
  insert into supplies_vehicle_log (vehicle_id, sharing, counts, customer_id, payer, book, plate, company)
  values (p_vehicle, n.sharing, n.counts, n.customer_id, n.payer, n.book, n.plate, n.company);
end $$;
revoke execute on function public.supplies_log_vehicle(uuid) from public, anon, authenticated;

create or replace function public.supplies_vehicle_changed() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform supplies_log_vehicle(case when tg_op = 'DELETE' then old.id else new.id end);
  return null;
end $$;
revoke execute on function public.supplies_vehicle_changed() from public, anon, authenticated;

create or replace function public.supplies_company_changed() returns trigger
language plpgsql security definer set search_path = public as $$
declare v uuid; o_payer text := company_payer(old); o_book text := company_book(old); n_payer text := company_payer(new); n_book text := company_book(new);
begin
  for v in select id from vehicles where customer_id = new.id loop perform supplies_log_vehicle(v); end loop;
  -- a book renamed: its purchases of this month (not over, so never paid) follow the new name, so its own share
  -- still nets out, unless another company still uses the old name. Past months keep the names their month-end
  -- count has.
  if not same_book(o_payer, o_book, n_payer, n_book)
     and not exists (select 1 from customers c where c.id <> new.id and c.paid_direct and c.active and same_book(company_payer(c), company_book(c), o_payer, o_book)) then
    perform set_config('axle.supplies_rename', '1', true);   -- the purchase guard takes the new name as it is
    update supplies_purchases p set payer = n_payer, book = n_book
     where same_book(p.payer, p.book, o_payer, o_book) and p.bought_on >= date_trunc('month', local_date())::date;
    perform set_config('axle.supplies_rename', '', true);
  end if;
  return null;
end $$;
revoke execute on function public.supplies_company_changed() from public, anon, authenticated;

-- First run: the placeholders (DA 0000 boat, DA 0001 dompeng) and PT. Putra Niaga Bersama's vehicles don't count.
-- Then every vehicle without history gets its state as it is now, from the day it was added (the history triggers
-- are made after this, so nothing in between is missed or logged twice).
drop trigger if exists vehicles_supplies_log on public.vehicles;
drop trigger if exists customers_supplies_log on public.customers;
do $$
begin
  if not exists (select 1 from supplies_vehicle_log) then
    update vehicles set counts_for_supplies = false
     where counts_for_supplies
       and (upper(replace(plate, ' ', '')) in ('DA0000', 'DA0001')
            or customer_id in (select id from customers where payer_key(display_name) like '%putra niaga bersama%'
                                                          or payer_key(payer_name) like '%putra niaga bersama%'));
  end if;
  insert into supplies_vehicle_log (vehicle_id, at, sharing, counts, customer_id, payer, book, plate, company)
  select v.id, v.created_at, coalesce(c.active and c.paid_direct, false),
         coalesce(c.active and c.paid_direct and v.counts_for_supplies and v.status not in ('inactive', 'sold'), false),
         v.customer_id, company_payer(c), company_book(c), v.plate, c.display_name
    from vehicles v left join customers c on c.id = v.customer_id
   where not exists (select 1 from supplies_vehicle_log l where l.vehicle_id = v.id);
end $$;
drop trigger if exists vehicles_supplies_log on public.vehicles;
create trigger vehicles_supplies_log after insert or delete or update of customer_id, status, counts_for_supplies, plate
  on public.vehicles for each row execute function public.supplies_vehicle_changed();
drop trigger if exists customers_supplies_log on public.customers;
create trigger customers_supplies_log after update of payer_name, book_name, display_name, active, paid_direct
  on public.customers for each row execute function public.supplies_company_changed();

-- A new vehicle counts unless the Owner or an Admin says otherwise (others can't add one switched off)
create or replace function public.vehicle_supplies_default() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not is_owner_or_admin() then new.counts_for_supplies := true; end if;
  return new;
end $$;
revoke execute on function public.vehicle_supplies_default() from public, anon, authenticated;
drop trigger if exists vehicles_supplies_default on public.vehicles;
create trigger vehicles_supplies_default before insert on public.vehicles for each row execute function public.vehicle_supplies_default();

-- Owner / Admin switch a vehicle in or out (from now on; a past month is corrected with supplies_fix_vehicle)
create or replace function public.set_vehicle_supplies_count(p_vehicle uuid, p_counts boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can change this'; end if;
  if p_counts is null then raise exception 'Choose yes or no'; end if;
  update vehicles set counts_for_supplies = p_counts where id = p_vehicle;
  if not found then raise exception 'Vehicle not found'; end if;
end $$;
revoke execute on function public.set_vehicle_supplies_count(uuid, boolean) from public, anon;
grant execute on function public.set_vehicle_supplies_count(uuid, boolean) to authenticated;

-- ============================================================================================================
-- B. Purchases, corrections and payments (tables)
-- ============================================================================================================
create table if not exists public.supplies_purchases (
  id uuid primary key default gen_random_uuid(),
  bought_on date not null,
  shop text check (char_length(shop) <= 120),
  amount numeric(14,0) not null check (amount > 0),
  payer text not null check (char_length(payer) <= 120),
  book text check (char_length(book) <= 120),
  note text check (char_length(note) <= 300),
  created_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists supplies_purchases_bought_on on public.supplies_purchases (bought_on);

create table if not exists public.supplies_vehicle_fix (
  month date not null check (month = date_trunc('month', month)::date),
  vehicle_id uuid not null,
  counts boolean not null,
  set_by uuid default auth.uid() references public.profiles(id) on delete set null,
  set_at timestamptz not null default now(),
  primary key (month, vehicle_id)
);

create table if not exists public.supplies_payments (
  id uuid primary key default gen_random_uuid(),
  month date not null check (month = date_trunc('month', month)::date),
  payer text,                 -- the book that paid its share (debtor)
  book text,
  to_payer text not null,     -- the PT · book that bought the supplies (creditor)
  to_book text,
  amount numeric(14,0) not null check (amount > 0),
  paid_on date not null,
  method text check (method is null or method in ('transfer', 'cash', 'giro', 'other')),
  reference text check (char_length(reference) <= 200),
  recorded_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists supplies_payments_month on public.supplies_payments (month);

alter table public.supplies_purchases enable row level security;
alter table public.supplies_vehicle_fix enable row level security;
alter table public.supplies_payments enable row level security;
revoke all on public.supplies_purchases from public, anon, authenticated;
revoke all on public.supplies_vehicle_fix from public, anon, authenticated;
revoke all on public.supplies_payments from public, anon, authenticated;

-- Purchases: read by people who see supplier bills, written by people who pay them (Owner, Admin, Service advisor, Cashier)
create or replace function public.supplies_can_read() returns boolean language sql stable security definer set search_path = public as $$
  select is_staff() and (has_permission('view_costs') or has_permission('pay_supplier_bills'))
$$;
revoke execute on function public.supplies_can_read() from public, anon;
grant execute on function public.supplies_can_read() to authenticated;
drop policy if exists "read supplies purchases" on public.supplies_purchases;
create policy "read supplies purchases" on public.supplies_purchases for select using ((select public.supplies_can_read()));
drop policy if exists "add supplies purchases" on public.supplies_purchases;
create policy "add supplies purchases" on public.supplies_purchases for insert with check ((select public.has_permission('pay_supplier_bills')));
drop policy if exists "edit supplies purchases" on public.supplies_purchases;
create policy "edit supplies purchases" on public.supplies_purchases for update using ((select public.has_permission('pay_supplier_bills')))
  with check ((select public.has_permission('pay_supplier_bills')));
drop policy if exists "remove supplies purchases" on public.supplies_purchases;
create policy "remove supplies purchases" on public.supplies_purchases for delete using ((select public.has_permission('pay_supplier_bills')));
grant select on public.supplies_purchases to authenticated;
grant insert (bought_on, shop, amount, payer, book, note) on public.supplies_purchases to authenticated;
grant update (bought_on, shop, amount, payer, book, note) on public.supplies_purchases to authenticated;
grant delete on public.supplies_purchases to authenticated;

drop policy if exists "read supplies payments" on public.supplies_payments;
create policy "read supplies payments" on public.supplies_payments for select using ((select public.supplies_can_read()));
grant select on public.supplies_payments to authenticated;     -- written only through supplies_mark_paid

drop policy if exists "read supplies fixes" on public.supplies_vehicle_fix;
create policy "read supplies fixes" on public.supplies_vehicle_fix for select using ((select public.supplies_can_read()));
grant select on public.supplies_vehicle_fix to authenticated;  -- written only through supplies_fix_vehicle

drop trigger if exists log_supplies_purchases on public.supplies_purchases;
create trigger log_supplies_purchases after insert or delete or update on public.supplies_purchases
  for each row execute function public.log_activity();
drop trigger if exists log_supplies_payments on public.supplies_payments;
create trigger log_supplies_payments after insert or delete or update on public.supplies_payments
  for each row execute function public.log_activity();

-- ============================================================================================================
-- C. Month lock: payments and changes to a month never cross (one advisory lock per month)
-- ============================================================================================================
create or replace function public.supplies_month_lock(p_month date) returns void language sql volatile set search_path = public as $$
  select pg_advisory_xact_lock(152, (extract(year from p_month) * 12 + extract(month from p_month))::int)
$$;
revoke execute on function public.supplies_month_lock(date) from public, anon, authenticated;

create or replace function public.supplies_month_paid(p_month date) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from supplies_payments where month = date_trunc('month', p_month)::date)
$$;
revoke execute on function public.supplies_month_paid(date) from public, anon;
grant execute on function public.supplies_month_paid(date) to authenticated;

create or replace function public.guard_supplies_purchase() returns trigger
language plpgsql security definer set search_path = public as $$
declare m date; v_payer text; v_book text;
begin
  -- a login deleted (created_by set to null by its foreign key): nothing else changes, nothing to check
  if tg_op = 'UPDATE' and (new.bought_on, new.shop, new.amount, new.payer, new.book, new.note)
                          is not distinct from (old.bought_on, old.shop, old.amount, old.payer, old.book, old.note) then
    new.created_at := old.created_at; new.updated_at := old.updated_at;
    return new;
  end if;
  -- the month(s) touched, always locked in the same order (two edits moving purchases both ways can't deadlock)
  foreach m in array array(select distinct x from unnest(array[case when tg_op <> 'INSERT' then date_trunc('month', old.bought_on)::date end,
                                                               case when tg_op <> 'DELETE' then date_trunc('month', new.bought_on)::date end]) x
                            where x is not null order by x) loop
    perform supplies_month_lock(m);
    if supplies_month_paid(m) then
      raise exception 'Shop supplies of % already have payments: remove the payments first', to_char(m, 'MM/YYYY');
    end if;
  end loop;
  if tg_op = 'DELETE' then return old; end if;
  if new.bought_on < supplies_from() then
    raise exception 'Shop supplies are entered from %; earlier purchases were settled outside the app', to_char(supplies_from(), 'DD/MM/YYYY');
  end if;
  if new.bought_on > local_date() then raise exception 'The date can''t be in the future'; end if;
  -- the PT · book that paid is one the app knows (an active company that pays suppliers directly); checked when it
  -- is entered or changed, so a purchase of a book renamed since can still be corrected
  if (tg_op = 'INSERT' or new.payer is distinct from old.payer or new.book is distinct from old.book)
     and coalesce(current_setting('axle.supplies_rename', true), '') <> '1' then
    if nullif(btrim(new.book), '') is null then raise exception 'Choose the book that paid'; end if;
    select company_payer(c), company_book(c) into v_payer, v_book
      from customers c
     where c.paid_direct and c.active and payer_key(company_payer(c)) = payer_key(new.payer)
       and payer_key(company_book(c)) = payer_key(new.book)
     order by c.created_at, c.id limit 1;
    if v_payer is null then raise exception 'Unknown PT "%": pick the PT and book from the list', new.payer; end if;
    new.payer := v_payer;
    new.book := v_book;
  end if;
  new.shop := nullif(btrim(new.shop), '');
  new.note := nullif(btrim(new.note), '');
  if tg_op = 'UPDATE' then
    new.created_by := old.created_by; new.created_at := old.created_at;
  else
    new.created_by := auth.uid(); new.created_at := now();
  end if;
  new.updated_at := now();
  return new;
end $$;
revoke execute on function public.guard_supplies_purchase() from public, anon, authenticated;
drop trigger if exists supplies_purchases_guard on public.supplies_purchases;
create trigger supplies_purchases_guard before insert or update or delete on public.supplies_purchases
  for each row execute function public.guard_supplies_purchase();

-- ============================================================================================================
-- D. The count and the split
-- ============================================================================================================
-- Every vehicle of a sharing company at the end of the month (now, for a month not over), with the corrections
create or replace function public.supplies_month_vehicles(p_month date)
returns table (vehicle_id uuid, plate text, company text, payer text, book text, counts boolean, fixed boolean)
language sql stable security definer rows 150 set search_path = public as $$
  with t as (select ((date_trunc('month', p_month::timestamp) + interval '1 month') at time zone shop_tz()) as t_end),
  last as (
    select distinct on (l.vehicle_id) l.*
      from supplies_vehicle_log l, t where l.at < t.t_end
     order by l.vehicle_id, l.at desc, l.id desc)
  select l.vehicle_id, l.plate, l.company, l.payer, l.book,
         coalesce(f.counts, l.counts), f.vehicle_id is not null
    from last l left join supplies_vehicle_fix f on f.month = date_trunc('month', p_month)::date and f.vehicle_id = l.vehicle_id
   where l.sharing
$$;
revoke execute on function public.supplies_month_vehicles(date) from public, anon, authenticated;

-- What each book owes each payer for the month. self = the payer's own book (nets out, nothing to pay).
create or replace function public.supplies_shares(p_month date)
returns table (month date, to_payer text, to_book text, bought numeric, payer text, book text, vehicles int, total_vehicles int,
               share numeric, paid numeric, open numeric, self boolean)
language sql stable security definer rows 40 set search_path = public as $$
  with m as (select date_trunc('month', p_month)::date as m0),
  buys as (
    select min(p.payer) as to_payer, min(p.book) as to_book, sum(p.amount) as bought
      from supplies_purchases p, m
     where p.bought_on >= m.m0 and p.bought_on < (m.m0 + interval '1 month')::date
     group by payer_key(p.payer), payer_key(p.book)),
  books as (
    select min(v.payer) as payer, min(v.book) as book, count(*)::int as n
      from supplies_month_vehicles((select m0 from m)) v
     where v.counts group by payer_key(v.payer), payer_key(v.book)),
  tot as (select coalesce(sum(n), 0)::int as total from books),
  raw as (
    select b.to_payer, b.to_book, b.bought, k.payer, k.book, k.n, t.total,
           floor(b.bought * k.n / t.total) as base,
           b.bought * k.n / t.total - floor(b.bought * k.n / t.total) as rest
      from buys b cross join books k cross join tot t where t.total > 0),
  ranked as (
    select r.*, row_number() over (partition by payer_key(r.to_payer), payer_key(r.to_book)
                                   order by r.rest desc, payer_key(r.payer), payer_key(r.book)) as rk,
           r.bought - sum(r.base) over (partition by payer_key(r.to_payer), payer_key(r.to_book)) as left_over
      from raw r)
  select (select m0 from m), r.to_payer, r.to_book, r.bought, r.payer, r.book, r.n, r.total,
         r.base + case when r.rk <= r.left_over then 1 else 0 end as share,
         x.paid,
         case when s.self then 0 else greatest(r.base + case when r.rk <= r.left_over then 1 else 0 end - x.paid, 0) end,
         s.self
    from ranked r
    cross join lateral (select same_book(r.payer, r.book, r.to_payer, r.to_book) as self) s
    cross join lateral (select coalesce(sum(p.amount), 0) as paid from supplies_payments p
                         where p.month = (select m0 from m)
                           and same_book(p.payer, p.book, r.payer, r.book) and same_book(p.to_payer, p.to_book, r.to_payer, r.to_book)) x
$$;
revoke execute on function public.supplies_shares(date) from public, anon, authenticated;

-- ============================================================================================================
-- E. Tandai lunas, corrections
-- ============================================================================================================
create or replace function public.supplies_mark_paid(p_month date, p_payer text, p_book text, p_to_payer text, p_to_book text,
                                                     p_amount numeric, p_paid_on date, p_method text default null, p_reference text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date; r record; v_id uuid;
begin
  if auth.uid() is not null and not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can record this'; end if;
  if m is null then raise exception 'Choose the month'; end if;
  if (m + interval '1 month')::date > local_date() then raise exception 'The month isn''t over yet: the count is final on its last day'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Enter the amount paid'; end if;
  if p_paid_on is null or p_paid_on > local_date() then raise exception 'The date can''t be empty or in the future'; end if;
  if p_paid_on < m then raise exception 'The payment can''t be before the month'; end if;
  perform supplies_month_lock(m);
  select * into r from supplies_shares(m) s
   where same_book(s.payer, s.book, p_payer, p_book) and same_book(s.to_payer, s.to_book, p_to_payer, p_to_book) and not s.self;
  if not found then raise exception 'This book doesn''t owe that PT anything for this month'; end if;
  if round(p_amount) > r.open then raise exception 'That is more than this book still owes for this month (Rp %)', r.open; end if;
  insert into supplies_payments (month, payer, book, to_payer, to_book, amount, paid_on, method, reference)
  values (m, r.payer, r.book, r.to_payer, r.to_book, round(p_amount), p_paid_on, p_method, nullif(left(btrim(p_reference), 200), ''))
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function public.supplies_mark_paid(date, text, text, text, text, numeric, date, text, text) from public, anon;
grant execute on function public.supplies_mark_paid(date, text, text, text, text, numeric, date, text, text) to authenticated;

create or replace function public.supplies_payment_delete(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m date;
begin
  if auth.uid() is not null and not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can do this'; end if;
  select month into m from supplies_payments where id = p_id;
  if not found then raise exception 'Payment not found'; end if;
  perform supplies_month_lock(m);
  delete from supplies_payments where id = p_id;
end $$;
revoke execute on function public.supplies_payment_delete(uuid) from public, anon;
grant execute on function public.supplies_payment_delete(uuid) to authenticated;

-- A month's count corrected for one vehicle (p_counts null = take the correction off)
create or replace function public.supplies_fix_vehicle(p_month date, p_vehicle uuid, p_counts boolean) returns void
language plpgsql security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date; v record;
begin
  if auth.uid() is not null and not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can change the count'; end if;
  if m is null or m < date_trunc('month', supplies_from())::date or m > date_trunc('month', local_date())::date then
    raise exception 'Choose a month from % up to this month', to_char(supplies_from(), 'MM/YYYY');
  end if;
  perform supplies_month_lock(m);
  if supplies_month_paid(m) then raise exception 'This month already has payments: remove them first'; end if;
  select * into v from supplies_month_vehicles(m) x where x.vehicle_id = p_vehicle;
  if not found then raise exception 'This vehicle wasn''t with a company that shares shop supplies at the end of that month'; end if;
  if p_counts is null then
    delete from supplies_vehicle_fix where month = m and vehicle_id = p_vehicle;
  else
    insert into supplies_vehicle_fix (month, vehicle_id, counts) values (m, p_vehicle, p_counts)
    on conflict (month, vehicle_id) do update set counts = excluded.counts, set_by = auth.uid(), set_at = now();
  end if;
  insert into activity_log (entity_type, entity_id, action, changes)
  values ('vehicles', p_vehicle, 'update', jsonb_build_object('supplies_month_fix', jsonb_build_array(to_char(m, 'YYYY-MM'), p_counts)));
end $$;
revoke execute on function public.supplies_fix_vehicle(date, uuid, boolean) from public, anon;
grant execute on function public.supplies_fix_vehicle(date, uuid, boolean) to authenticated;

-- ============================================================================================================
-- F. Readers: Inventaris → Bahan bengkel, Tagihan bulanan, Tagihan PT
-- ============================================================================================================
create or replace function public.supplies_split(p_month date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m date := date_trunc('month', coalesce(p_month, local_date()))::date;
begin
  if auth.uid() is not null and not supplies_can_read() then raise exception 'Not allowed'; end if;
  return jsonb_build_object(
    'month', m, 'from', supplies_from(), 'provisional', (m + interval '1 month')::date > local_date(),
    'paid', supplies_month_paid(m), 'can_pay', (m + interval '1 month')::date <= local_date(),
    'total', (select coalesce(sum(amount), 0) from supplies_purchases where bought_on >= m and bought_on < (m + interval '1 month')::date),
    'purchases', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'bought_on', p.bought_on, 'shop', p.shop, 'amount', p.amount,
                   'payer', p.payer, 'book', p.book, 'note', p.note, 'created_by', pr.name) order by p.bought_on, p.created_at)
                 from supplies_purchases p left join profiles pr on pr.id = p.created_by
                where p.bought_on >= m and p.bought_on < (m + interval '1 month')::date), '[]'),
    'shares', coalesce((select jsonb_agg(to_jsonb(s) order by payer_key(s.to_payer), payer_key(s.to_book), s.self, payer_key(s.payer), payer_key(s.book))
                 from supplies_shares(m) s), '[]'),
    'books', coalesce((select jsonb_agg(b order by payer_key(b.payer), payer_key(b.book)) from (
                 select min(v.payer) as payer, min(v.book) as book, count(*) filter (where v.counts)::int as vehicles,
                        count(*) filter (where not v.counts)::int as left_out
                   from supplies_month_vehicles(m) v group by payer_key(v.payer), payer_key(v.book)) b), '[]'),
    'vehicles', coalesce((select jsonb_agg(to_jsonb(v) order by payer_key(v.payer), payer_key(v.book), v.plate) from supplies_month_vehicles(m) v), '[]'),
    'payments', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'payer', p.payer, 'book', p.book, 'to_payer', p.to_payer,
                   'to_book', p.to_book, 'amount', p.amount, 'paid_on', p.paid_on, 'method', p.method, 'reference', p.reference,
                   'recorded_by', pr.name) order by p.paid_on, p.created_at)
                 from supplies_payments p left join profiles pr on pr.id = p.recorded_by where p.month = m), '[]'));
end $$;
revoke execute on function public.supplies_split(date) from public, anon;
grant execute on function public.supplies_split(date) to authenticated;

-- The months a statement period covers: a month belongs to the period its last day falls in (this month: today), so
-- statements of 15 Oct–14 Nov and 15 Nov–14 Dec never both bill November. Earlier months still open come along as
-- arrears ("older"), like older unpaid invoices.
create or replace function public.supplies_period_months(p_from date, p_to date) returns setof date
language sql stable security definer rows 3 set search_path = public as $$
  select g::date from generate_series(date_trunc('month', supplies_from()::timestamp), date_trunc('month', p_to::timestamp), interval '1 month') g
   where least((g + interval '1 month')::date - 1, local_date()) between p_from and p_to
     and g <= date_trunc('month', local_date()::timestamp)
$$;
revoke execute on function public.supplies_period_months(date, date) from public, anon, authenticated;

create or replace function public.supplies_for_book(p_payer text, p_book text, p_from date, p_to date) returns jsonb
language sql stable security definer set search_path = public as $$
  with m as (
    select x as month, false as older from supplies_period_months(p_from, p_to) x
    union all
    select g::date, true from generate_series(date_trunc('month', supplies_from()::timestamp), date_trunc('month', p_from::timestamp), interval '1 month') g
     where least((g + interval '1 month')::date - 1, local_date()) < p_from and g < date_trunc('month', local_date()::timestamp))
  select coalesce(jsonb_agg(jsonb_build_object(
           'month', s.month, 'provisional', (s.month + interval '1 month')::date > local_date(), 'older', m.older,
           'direction', case when same_book(s.payer, s.book, p_payer, p_book) then 'owes' else 'owed' end,
           'payer', s.payer, 'book', s.book, 'to_payer', s.to_payer, 'to_book', s.to_book,
           'vehicles', s.vehicles, 'total_vehicles', s.total_vehicles, 'bought', s.bought,
           'share', s.share, 'paid', s.paid, 'open', s.open)
         order by m.older desc, s.month, same_book(s.payer, s.book, p_payer, p_book) desc, payer_key(s.to_payer), payer_key(s.payer), payer_key(s.book)), '[]')
    from m cross join lateral supplies_shares(m.month) s
   where not s.self
     and (same_book(s.payer, s.book, p_payer, p_book) or same_book(s.to_payer, s.to_book, p_payer, p_book))
     and (not m.older or s.open > 0)
$$;
revoke execute on function public.supplies_for_book(text, text, date, date) from public, anon, authenticated;

create or replace function public.supplies_detail_for_book(p_payer text, p_book text, p_from date, p_to date) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'month', g::date,
           'purchases', coalesce((select jsonb_agg(jsonb_build_object('bought_on', p.bought_on, 'shop', p.shop, 'amount', p.amount,
                                   'payer', p.payer, 'book', p.book, 'note', p.note) order by p.bought_on, p.created_at)
                                   from supplies_purchases p where p.bought_on >= g::date and p.bought_on < (g + interval '1 month')::date), '[]'),
           'books', coalesce((select jsonb_agg(b order by payer_key(b.payer), payer_key(b.book)) from (
                                select min(v.payer) as payer, min(v.book) as book, count(*)::int as vehicles
                                  from supplies_month_vehicles(g::date) v where v.counts
                                 group by payer_key(v.payer), payer_key(v.book)) b), '[]'),
           'plates', coalesce((select jsonb_agg(v.plate order by v.plate) from supplies_month_vehicles(g::date) v
                                where v.counts and same_book(v.payer, v.book, p_payer, p_book)), '[]'))
         order by g), '[]')
    from supplies_period_months(p_from, p_to) g
   where exists (select 1 from supplies_shares(g::date) s where not s.self
                  and (same_book(s.payer, s.book, p_payer, p_book) or same_book(s.to_payer, s.to_book, p_payer, p_book)))
$$;
revoke execute on function public.supplies_detail_for_book(text, text, date, date) from public, anon, authenticated;

-- Books with a share in the months touching a period (for the list of statements)
create or replace function public.supplies_period_books(p_from date, p_to date)
returns table (payer text, book text) language sql stable security definer set search_path = public as $$
  select x.payer, x.book from (
    select s.payer, s.book from supplies_period_months(p_from, p_to) g
      cross join lateral supplies_shares(g) s where not s.self
    union all
    select s.to_payer, s.to_book from supplies_period_months(p_from, p_to) g
      cross join lateral supplies_shares(g) s where not s.self
    -- earlier months still open (arrears), also of a book renamed or no longer sharing since
    union all
    select s.payer, s.book from generate_series(date_trunc('month', supplies_from()::timestamp), date_trunc('month', p_from::timestamp), interval '1 month') g
      cross join lateral supplies_shares(g::date) s
     where not s.self and s.open > 0 and least((g + interval '1 month')::date - 1, local_date()) < p_from and g < date_trunc('month', local_date()::timestamp)
    union all
    select s.to_payer, s.to_book from generate_series(date_trunc('month', supplies_from()::timestamp), date_trunc('month', p_from::timestamp), interval '1 month') g
      cross join lateral supplies_shares(g::date) s
     where not s.self and s.open > 0 and least((g + interval '1 month')::date - 1, local_date()) < p_from and g < date_trunc('month', local_date()::timestamp)) x
$$;
revoke execute on function public.supplies_period_books(date, date) from public, anon, authenticated;

-- Tagihan PT: what each book owes for the month's supplies (nothing for the payer's own share)
create or replace function public.supplies_pt_rows(p_month date) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('month', s.month, 'provisional', (s.month + interval '1 month')::date > local_date(),
           'payer', s.payer, 'book', s.book, 'to_payer', s.to_payer, 'to_book', s.to_book, 'vehicles', s.vehicles,
           'total_vehicles', s.total_vehicles, 'bought', s.bought, 'share', s.share, 'paid', s.paid, 'open', s.open)
         order by payer_key(s.payer), payer_key(s.book), payer_key(s.to_payer), payer_key(s.to_book)), '[]')
    from supplies_shares(p_month) s
   where not s.self and date_trunc('month', p_month) >= date_trunc('month', supplies_from())
$$;
revoke execute on function public.supplies_pt_rows(date) from public, anon, authenticated;

-- ---------- Patches (each checks it isn't already applied; live stores functions with CRLF line endings)
do $p$
declare v_def text; v_new text;
begin
  -- Tagihan bulanan
  v_def := replace(pg_get_functiondef('public.book_statement(text, text, date, date, text)'::regprocedure), chr(13), '');
  if v_def not like '%supplies_for_book%' then
    v_new := replace(v_def, $a$'payer', p_payer, 'book', p_book, 'from', p_from, 'to', p_to, 'drum_mode', v_mode,$a$,
                     $a$'payer', p_payer, 'book', p_book, 'from', p_from, 'to', p_to, 'drum_mode', v_mode,
    'supplies', supplies_for_book(p_payer, p_book, p_from, p_to),                 -- 152 supplies
    'supplies_detail', supplies_detail_for_book(p_payer, p_book, p_from, p_to),$a$);
    if v_new = v_def then raise exception '152: book_statement did not patch'; end if;
    execute v_new;
  end if;
  -- the list of books for Tagihan bulanan
  v_def := replace(pg_get_functiondef('public.statement_books(date, date)'::regprocedure), chr(13), '');
  if v_def not like '%supplies_period_books%' then
    v_new := replace(v_def, $a$        select canon_payer(d.paid_by_name), d.paid_by_book from oil_drums d$a$,
                     $a$        select sb.payer, sb.book from supplies_period_books(p_from, p_to) sb   -- 152 supplies
        union all
        select canon_payer(d.paid_by_name), d.paid_by_book from oil_drums d$a$);
    if v_new = v_def then raise exception '152: statement_books did not patch'; end if;
    execute v_new;
  end if;
  -- the change history: shop supplies figures only for people who see supplier money (as the tables themselves)
  v_def := replace(pg_get_functiondef('public.mask_activity(text, jsonb, boolean, boolean, boolean)'::regprocedure), chr(13), '');
  if v_def not like '%supplies_purchases%' then
    v_new := replace(v_def, $a$  if not p_supplier and (p_type = 'suppliers' or t = 'suppliers') then$a$,
                     $a$  if not p_supplier and (p_type in ('supplies_purchases', 'supplies_payments') or t in ('supplies_purchases', 'supplies_payments')) then
    hide := hide || array['amount', 'shop', 'note', 'payer', 'book', 'to_payer', 'to_book', 'reference', 'method'];   -- 152 supplies
  end if;
  if not p_supplier and (p_type = 'suppliers' or t = 'suppliers') then$a$);
    if v_new = v_def then raise exception '152: mask_activity did not patch'; end if;
    execute v_new;
  end if;
  -- Tagihan PT
  v_def := replace(pg_get_functiondef('public.pt_supplier_bills(date)'::regprocedure), chr(13), '');
  if v_def not like '%supplies_pt_rows%' then
    v_new := replace(v_def, $a$return jsonb_build_object('month', m0,$a$,
                     $a$return jsonb_build_object('month', m0, 'supplies', supplies_pt_rows(m0),   -- 152 supplies$a$);
    if v_new = v_def then raise exception '152: pt_supplier_bills did not patch'; end if;
    execute v_new;
  end if;
end $p$;
