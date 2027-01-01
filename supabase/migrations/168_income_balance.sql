-- 168: income & expenses, and the balance sheet (Denny, 2 Jan 2027, update list step 3). Owner only, like Buku kas.
--
-- The rules:
--   * A job is income on the day it is PAID IN FULL ("it should be what the app says. when its paid"), for the shop's own
--     part of the bill (total − settled_direct). Its parts and outside work count as an expense on that same day.
--   * What a PT pays its supplier directly is not the shop's money: not income, not an expense (as in Laporan → Laba, 151).
--   * Other money in and out is what is typed in Buku kas, by its "Untuk apa". Lines that come in by themselves (a PT's
--     payment, a supplier bill) are not counted again: they only settle what a job or a PO already counts.
--   * One bank transfer of a PT can pay many invoices: a typed "Bayaran dari PT" line is matched to them (cash_pt_link).
--     Each gets a payment that points at the line, so the money is in the book once. Until it is matched it is not income.
--   * Shop supplies: paid from Buku kas, corrected by what is left at the weekly count × the price the Owner types.
--   * The balance sheet shows what there is and what is owed on a day; the owner's side explains it line by line and what
--     can't be explained is shown as "Selisih", never hidden.
-- Also: money the SHOP pays a PT for oil from its drum, and money it gives back to a driver, now come into Buku kas by
--   themselves (between two PTs they still don't: that isn't the shop's money).
--
-- Runs after 167; runs twice cleanly. SQL first, then the app.
-- Undo: drop the functions acct_*, cash_pt_*, cash_line_guard and their triggers, the tables acct_assets and supply_prices,
--   payments.cash_line_id, and run cash_put, cash_start, cash_line_restore (162) again.

-- ============================================================================================================
-- A. Tables and columns
-- ============================================================================================================
alter table public.payments add column if not exists cash_line_id uuid references public.cash_lines(id) on delete set null;
create index if not exists payments_cash_line on public.payments (cash_line_id) where cash_line_id is not null;

-- Tools and equipment: what the Owner says they are worth
create table if not exists public.acct_assets (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 80),
  value numeric(14,0) not null check (value >= 0),
  since date not null,
  ended_on date,                               -- sold, broken or given away: no longer counted from this day
  created_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  check (ended_on is null or ended_on >= since)
);
-- The price of one unit of a counted supply. In its own table: the count itself (166) never shows a price.
create table if not exists public.supply_prices (
  id uuid primary key references public.supply_items(id) on delete cascade,
  price numeric(14,0) not null check (price >= 0),
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid() references public.profiles(id) on delete set null
);
do $$ declare x text; begin
  foreach x in array array['acct_assets', 'supply_prices'] loop
    execute format('alter table public.%I enable row level security', x);
    execute format('revoke all on public.%I from public, anon, authenticated', x);
  end loop;
end $$;
alter table public.cash_history drop constraint if exists cash_history_entity_check;
alter table public.cash_history add constraint cash_history_entity_check check (entity in ('line', 'file', 'category', 'settings', 'check', 'asset', 'price'));
create or replace trigger acct_assets_log after insert or update or delete on public.acct_assets for each row execute function public.cash_log('asset');
create or replace trigger supply_prices_log after insert or update or delete on public.supply_prices for each row execute function public.cash_log('price');

alter table public.cash_lines drop constraint if exists cash_lines_source_check;
alter table public.cash_lines add constraint cash_lines_source_check
  check (source in ('manual', 'payment', 'credit_refund', 'supplier_payment', 'drum_payment', 'reimburse'));

-- Money the owner takes out of the account isn't an expense of the shop
do $$ begin
  if not exists (select 1 from public.cash_categories where code = 'draw') then
    update public.cash_categories set code = 'draw' where direction = 'out' and code is null and name_key = public.payer_key('Diambil pemilik');
    if not found then
      insert into public.cash_categories (direction, code, name, position, created_by) values ('out', 'draw', 'Diambil pemilik', 80, null);
    end if;
  end if;
end $$;

-- ============================================================================================================
-- B. Buku kas: two more kinds of automatic lines, and a payment that points at a typed line makes none
-- ============================================================================================================
create or replace function public.cash_put(p_source text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare s cash_settings%rowtype; v_dir text; v_on date; v_amt numeric; v_code text; v_pt text; v_veh uuid; v_plate text; v_src jsonb; v_by uuid; l cash_lines%rowtype;
begin
  select * into s from cash_settings;
  if not found then return; end if;
  if p_source = 'payment' then
    select case when p.kind = 'refund' then 'out' else 'in' end, shop_day(p.paid_at), p.amount, case when p.kind = 'refund' then 'other' else 'pt' end,
           left(company_payer(c), 120), r.vehicle_id, v.plate, p.recorded_by,
           jsonb_build_object('kind', p.kind, 'ro_id', p.ro_id, 'customer_id', p.customer_id, 'company', c.display_name, 'method', p.method, 'reference', p.reference)
      into v_dir, v_on, v_amt, v_code, v_pt, v_veh, v_plate, v_by, v_src
      from payments p left join customers c on c.id = p.customer_id left join repair_orders r on r.id = p.ro_id left join vehicles v on v.id = r.vehicle_id
     where p.id = p_id and p.source = 'manual' and p.cash_line_id is null;      -- 168: matched to a typed line, so already in the book
  elsif p_source = 'credit_refund' then
    select 'out', shop_day(m.refunded_at), m.amount, 'other', left(company_payer(c), 120), null::uuid, null, auth.uid(),
           jsonb_build_object('customer_id', m.customer_id, 'company', c.display_name, 'method', m.refund_method, 'reference', m.refund_reference)
      into v_dir, v_on, v_amt, v_code, v_pt, v_veh, v_plate, v_by, v_src
      from credit_memos m left join customers c on c.id = m.customer_id where m.id = p_id and m.refunded_at is not null;
  elsif p_source = 'supplier_payment' then
    -- what it was for, from the lines paid: all shop supplies → Bahan bengkel, only drum oil → Oli, else Part
    select 'out', sp.paid_at, sp.amount,
           case when x.n > 0 and x.supplies = x.n then 'supplies' when x.n > 0 and x.oil = x.n then 'oil' else 'part' end,
           null, null::uuid, null, sp.recorded_by,
           jsonb_build_object('supplier_id', sp.supplier_id, 'supplier', su.name, 'method', sp.method, 'reference', sp.reference, 'pos', coalesce(x.pos, '[]'::jsonb))
      into v_dir, v_on, v_amt, v_code, v_pt, v_veh, v_plate, v_by, v_src
      from supplier_payments sp left join suppliers su on su.id = sp.supplier_id
      cross join lateral (
        select count(*) as n, count(*) filter (where i.supplies) as supplies,
               count(*) filter (where not i.supplies and i.catalog_item_id in (select d.catalog_item_id from oil_drums d)) as oil,
               (select jsonb_agg(jsonb_build_object('id', q.id, 'no', q.po_number) order by q.po_number)
                  from purchase_orders q where q.id in (select k.po_id from purchase_order_items k where k.id = any(sp.po_item_ids))) as pos
          from purchase_order_items i where i.id = any(sp.po_item_ids)) x
     where sp.id = p_id;
  elsif p_source = 'drum_payment' then
    -- 168: only what the shop itself pays (payer empty) for oil its jobs took from a PT's drum
    select 'out', p.paid_on, p.amount, 'oil', left(canon_payer(d.paid_by_name), 120), null::uuid, null, p.recorded_by,
           jsonb_build_object('drum_id', d.id, 'oil', ci.name, 'method', p.method, 'reference', p.reference)
      into v_dir, v_on, v_amt, v_code, v_pt, v_veh, v_plate, v_by, v_src
      from drum_debt_payments p join oil_drums d on d.id = p.drum_id left join catalog_items ci on ci.id = d.catalog_item_id
     where p.id = p_id and p.payer is null;
  elsif p_source = 'reimburse' then
    -- 168: a driver paid the supplier and got it back; only for a PO that the shop pays
    select 'out', po.reimbursed_on, (select coalesce(sum(a.amount), 0) from po_amounts('delivered', array(select i.id from purchase_order_items i where i.po_id = po.id)) a),
           'part', null, r.vehicle_id, v.plate, po.reimbursed_by,
           jsonb_build_object('driver', po.talangan_name, 'method', po.reimbursed_method, 'reference', po.reimbursed_reference,
                              'pos', jsonb_build_array(jsonb_build_object('id', po.id, 'no', po.po_number)))
      into v_dir, v_on, v_amt, v_code, v_pt, v_veh, v_plate, v_by, v_src
      from purchase_orders po left join repair_orders r on r.id = po.ro_id left join vehicles v on v.id = r.vehicle_id
     where po.id = p_id and po.talangan_name is not null and po.reimbursed_on is not null and not po.paid_by_pt and po.paid_by_name is null;
  else
    raise exception 'Unknown source';
  end if;

  select * into l from cash_lines where source = p_source and source_id = p_id;
  if v_dir is null or coalesce(v_amt, 0) <= 0 then          -- gone, or nothing was paid
    if l.id is not null and l.void_kind is null then
      update cash_lines set void_kind = 'source', void_reason = null, void_at = now(), void_by = auth.uid(), updated_at = now() where id = l.id;
    end if;
    return;
  end if;
  if l.id is null then
    if v_on < s.start_on then return; end if;
    insert into cash_lines (no, direction, on_date, amount, category_id, pt, vehicle_id, plate, source, source_id, src, created_by)
    values (cash_next_no(), v_dir, v_on, v_amt, (select id from cash_categories where direction = v_dir and code = v_code),
            v_pt, v_veh, v_plate, p_source, p_id, v_src, (select id from profiles where id = v_by));
  else
    -- its own "Untuk apa" and note stay as the Owner set them (a payment changed into a refund gets the other side's list)
    update cash_lines set direction = v_dir, on_date = v_on, amount = v_amt, pt = v_pt, vehicle_id = v_veh, plate = v_plate, src = v_src,
           category_id = case when direction = v_dir then category_id else (select id from cash_categories where direction = v_dir and code = v_code) end,
           void_kind = nullif(void_kind, 'source'), void_at = case when void_kind = 'source' then null else void_at end,
           void_by = case when void_kind = 'source' then null else void_by end, updated_at = now()
     where id = l.id and (direction, on_date, amount, pt, vehicle_id, plate, src) is distinct from (v_dir, v_on, v_amt, v_pt, v_veh, v_plate, v_src)
        or id = l.id and void_kind = 'source';
  end if;
end $$;
revoke execute on function public.cash_put(text, uuid) from public, anon, authenticated;
create or replace trigger drum_debt_payments_zcash after insert or update or delete on public.drum_debt_payments for each row execute function public.cash_follow('drum_payment');
create or replace trigger purchase_orders_zcash after update of reimbursed_on, talangan_name, paid_by_pt, paid_by_name or delete on public.purchase_orders
  for each row execute function public.cash_follow('reimburse');

create or replace function public.cash_start(p_on date, p_opening numeric, p_account text default null) returns void
language plpgsql volatile security definer set search_path = public as $$
declare r record;
begin
  perform cash_need_owner();
  if p_on is null or p_on < date '2026-01-01' or p_on > local_date() + 31 then raise exception 'Choose the first day of the cash book'; end if;
  if p_opening is null or p_opening <> round(p_opening) or abs(p_opening) > 999999999999 then raise exception 'Enter the opening balance in whole rupiah'; end if;
  if exists (select 1 from cash_lines where source = 'manual' and void_kind is null and on_date < p_on) then
    raise exception 'There are lines typed before that day. Choose an earlier day, or cancel those lines first.';
  end if;
  insert into cash_settings (id, start_on, opening, account_name, updated_by)
  values (true, p_on, p_opening, nullif(left(btrim(p_account), 80), ''), auth.uid())
  on conflict (id) do update set start_on = excluded.start_on, opening = excluded.opening, account_name = excluded.account_name,
                                 updated_at = now(), updated_by = excluded.updated_by;
  -- payments already recorded from that day on (none can be recorded or undone while the book fills itself)
  lock table payments, credit_memos, supplier_payments, drum_debt_payments in share row exclusive mode;
  for r in
    select x.source, x.id from (
      select 'payment' as source, p.id, shop_day(p.paid_at) as d, p.created_at as c from payments p where p.source = 'manual' and p.cash_line_id is null and p.paid_at >= shop_start(p_on)
      union all select 'credit_refund', m.id, shop_day(m.refunded_at), m.refunded_at from credit_memos m where m.refunded_at >= shop_start(p_on)
      union all select 'supplier_payment', s.id, s.paid_at, s.created_at from supplier_payments s where s.paid_at >= p_on
      union all select 'drum_payment', k.id, k.paid_on, k.created_at from drum_debt_payments k where k.payer is null and k.paid_on >= p_on
      union all select 'reimburse', o.id, o.reimbursed_on, o.updated_at from purchase_orders o where o.reimbursed_on >= p_on) x
     where not exists (select 1 from cash_lines l where l.source = x.source and l.source_id = x.id)
     order by x.d, x.c, x.id
  loop perform cash_put(r.source, r.id); end loop;
end $$;

create or replace function public.cash_line_restore(p_id uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
declare l cash_lines%rowtype;
begin
  perform cash_need_owner();
  select * into l from cash_lines where id = p_id for update;
  if not found then raise exception 'This line no longer exists'; end if;
  if l.void_kind is null then return; end if;
  if l.source <> 'manual' and not (exists (select 1 from payments where l.source = 'payment' and id = l.source_id and cash_line_id is null)
       or exists (select 1 from supplier_payments where l.source = 'supplier_payment' and id = l.source_id)
       or exists (select 1 from drum_debt_payments where l.source = 'drum_payment' and id = l.source_id and payer is null)
       or exists (select 1 from purchase_orders where l.source = 'reimburse' and id = l.source_id and reimbursed_on is not null and not paid_by_pt and paid_by_name is null)
       or exists (select 1 from credit_memos where l.source = 'credit_refund' and id = l.source_id and refunded_at is not null)) then
    raise exception 'The payment behind this line was undone, so it can''t be put back';
  end if;
  update cash_lines set void_kind = null, void_reason = null, void_at = null, void_by = null, updated_at = now() where id = p_id;
end $$;

-- ============================================================================================================
-- C. One transfer of a PT, many invoices
-- ============================================================================================================
-- What of a typed line is already matched
create or replace function public.cash_matched(p_line uuid, p_at date default null) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(case when kind = 'refund' then -amount else amount end), 0) from payments
   where cash_line_id = p_line and (p_at is null or paid_at < shop_start(p_at + 1))
$$;

-- The line's invoices, and the PT's invoices that aren't paid yet (oldest first). A line without a PT: of every PT.
create or replace function public.cash_pt_invoices(p_line uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare l cash_lines%rowtype;
begin
  perform cash_need_owner();
  select * into l from cash_lines where id = p_line;
  if not found then raise exception 'This line no longer exists'; end if;
  return jsonb_build_object('amount', l.amount, 'matched', cash_matched(p_line),
    'mine', coalesce((select jsonb_agg(jsonb_build_object('ro_id', r.id, 'invoice_number', r.invoice_number, 'job_number', r.job_number, 'plate', v.plate, 'company', c.display_name,
                        'amount', x.amount, 'left', r.balance) order by r.invoiced_at, r.invoice_number)
                        from (select ro_id, sum(amount) as amount from payments where cash_line_id = p_line and kind = 'payment' group by ro_id) x
                        join repair_orders r on r.id = x.ro_id left join vehicles v on v.id = r.vehicle_id left join customers c on c.id = r.customer_id), '[]'::jsonb),
    'open', coalesce((select jsonb_agg(jsonb_build_object('ro_id', r.id, 'invoice_number', r.invoice_number, 'plate', v.plate, 'company', c.display_name,
                        'payer', company_payer(c), 'day', shop_day(r.invoiced_at), 'balance', r.balance) order by r.invoiced_at, r.invoice_number)
                        from repair_orders r join customers c on c.id = r.customer_id left join vehicles v on v.id = r.vehicle_id
                       where r.order_status = 'invoice' and r.balance > 0
                         and (l.pt is null or payer_key(company_payer(c)) = payer_key(l.pt))), '[]'::jsonb));
end $$;

-- Pays the chosen invoices from the line, oldest first, until the line is used up (the last one may be paid in part)
create or replace function public.cash_pt_link(p_line uuid, p_ros uuid[]) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare l cash_lines%rowtype; v_free numeric; v_amt numeric; r record; n int := 0;
begin
  perform cash_need_owner();
  select * into l from cash_lines where id = p_line for update;
  if not found then raise exception 'This line no longer exists'; end if;
  if l.void_kind is not null then raise exception 'This line is cancelled. Put it back first.'; end if;
  if l.source <> 'manual' or l.direction <> 'in' or (select code from cash_categories where id = l.category_id) is distinct from 'pt' then
    raise exception 'Only a typed "Bayaran dari PT" line can be matched to invoices';
  end if;
  v_free := l.amount - cash_matched(p_line);
  for r in select o.id, o.balance from repair_orders o join customers c on c.id = o.customer_id
            where o.id = any(p_ros) and o.order_status = 'invoice' and (l.pt is null or payer_key(company_payer(c)) = payer_key(l.pt))
            order by o.invoiced_at, o.invoice_number for update of o loop
    exit when v_free <= 0;
    v_amt := least(r.balance, v_free);
    continue when v_amt <= 0;
    insert into payments (ro_id, kind, method, amount, paid_at, reference, cash_line_id)
    values (r.id, 'payment', 'transfer', v_amt, least(now(), shop_start(l.on_date) + interval '12 hours'), 'Buku kas KAS-' || lpad(l.no::text, greatest(length(l.no::text), 3), '0'), l.id);
    v_free := v_free - v_amt; n := n + 1;
  end loop;
  if n = 0 then raise exception 'Nothing was matched: the invoices are paid already, or the whole line is used'; end if;
  return jsonb_build_object('matched', n, 'free', v_free);
end $$;

create or replace function public.cash_pt_unlink(p_line uuid, p_ro uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  perform cash_need_owner();
  if exists (select 1 from payments p join invoice_voids v on v.ro_id = p.ro_id and v.voided_at >= p.created_at where p.cash_line_id = p_line and p.ro_id = p_ro) then
    raise exception 'This payment belongs to a voided invoice and is kept as history';
  end if;
  delete from payments where cash_line_id = p_line and ro_id = p_ro;
  if not found then raise exception 'This invoice isn''t matched to this line'; end if;
end $$;

-- A matched line keeps making sense: not less than what is matched, and what it is can't change under it. Its day moves its payments.
create or replace function public.cash_line_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_m numeric;
begin
  if (new.amount, new.direction, new.category_id, new.void_kind, new.on_date, new.pt) is not distinct from (old.amount, old.direction, old.category_id, old.void_kind, old.on_date, old.pt)
     or not exists (select 1 from payments where cash_line_id = new.id) then return new; end if;
  v_m := cash_matched(new.id);
  if new.void_kind is not null or new.direction <> old.direction or new.category_id <> old.category_id or new.pt is distinct from old.pt then
    raise exception 'This line has invoices matched to it. Take them off first.';
  end if;
  if new.amount < v_m then raise exception 'The invoices matched to this line add up to more (Rp %)', replace(to_char(v_m, 'FM999,999,999,990'), ',', '.'); end if;
  if new.on_date <> old.on_date then
    update payments set paid_at = least(now(), shop_start(new.on_date) + interval '12 hours') where cash_line_id = new.id;
  end if;
  return new;
end $$;
create or replace trigger cash_lines_guard before update on public.cash_lines for each row execute function public.cash_line_guard();

-- ============================================================================================================
-- D. The jobs: the shop's part of each invoice, what it cost, and the day it was paid in full
-- ============================================================================================================
-- Every invoice that is unpaid, or paid on or after p_from. income = the shop's part less company credit given (a credit
-- that came from a voided invoice is money received earlier, so it isn't taken off). cost = the cost price of the parts and
-- outside work the shop itself bought: not the share a PT paid its supplier for (as report_profit − report_profit_pt).
create or replace function public.acct_jobs(p_from date) returns table (ro_id uuid, inv_day date, paid_day date, income numeric, cost numeric, direct numeric, no_cost int, tax numeric)
language sql stable security definer set search_path = public as $$
  with r as (
    select o.id, shop_day(o.invoiced_at) as inv, o.total - coalesce(o.settled_direct, 0) as due, coalesce(o.settled_direct, 0) as direct, o.payment_status, o.tax_total,
           greatest(shop_day(o.invoiced_at),
                    (select max(shop_day(p.paid_at)) from payments p where p.ro_id = o.id),
                    (select max(shop_day(m.applied_at)) from credit_memos m where m.applied_ro_id = o.id)) as last_day,
           (select coalesce(sum(m.amount), 0) from credit_memos m where m.applied_ro_id = o.id and m.source = 'manual') as credit
      from repair_orders o where o.order_status = 'invoice'),
  k as (select * from r where r.payment_status <> 'paid' or r.last_day >= p_from)
  select k.id, k.inv, case when k.payment_status = 'paid' then k.last_day end, k.due - k.credit, coalesce(c.cost, 0), k.direct, coalesce(c.no_cost, 0)::int, k.tax_total
    from k left join lateral (
      select round(sum(x.v * (1 - x.share))) as cost, count(*) filter (where x.v = 0 and x.net > 0 and x.share < 1) as no_cost
        from (select (coalesce(i.cost, 0) + coalesce(i.core_charge, 0)) * i.qty as v, i.net,
                     case when pb.payer is null then 0 else line_paid_share(i.id, i.catalog_item_id, i.qty) end as share
                from (select * from ro_payer_book(k.id) offset 0) pb
                join ro_services s on s.ro_id = k.id and s.approval_status in ('pending', 'approved')
                join ro_service_items i on i.service_id = s.id and i.item_type in ('part', 'sublet') and i.qty > 0) x) c on true
$$;

-- ============================================================================================================
-- E. Shop supplies left, in rupiah
-- ============================================================================================================
-- left_qty: at the last count up to p_at. base_qty: what was there when the books began (the last count before the first
-- day, or else the item's first count), so a first count isn't a profit.
create or replace function public.acct_supplies(p_at date) returns table (item_id uuid, name text, unit text, price numeric, counted_on date, left_qty numeric, base_qty numeric)
language sql stable security definer set search_path = public as $$
  select i.id, i.name, i.unit, p.price, n.day, n.left_qty,
         coalesce((select x.left_qty from supply_count_lines x join supply_counts c on c.id = x.count_id where x.item_id = i.id and c.day < s.start_on order by c.day desc limit 1),
                  (select x.left_qty from supply_count_lines x join supply_counts c on c.id = x.count_id where x.item_id = i.id and c.day >= s.start_on order by c.day limit 1))
    from supply_items i cross join cash_settings s left join supply_prices p on p.id = i.id
    join lateral (select c.day, x.left_qty from supply_count_lines x join supply_counts c on c.id = x.count_id
                   where x.item_id = i.id and c.day <= p_at order by c.day desc limit 1) n on true
$$;

-- ============================================================================================================
-- F. What the shop buys itself: PO lines no PT pays for
-- ============================================================================================================
-- shelf: the line went into stock (its parts count as stock until a job uses them)
create or replace function public.acct_po_lines() returns table (line_id uuid, po_id uuid, supplier_id uuid, ro_id uuid, day date, amount numeric, driver text, back_on date, shelf boolean, cost numeric)
language sql stable security definer set search_path = public as $$
  select a.line_id, po.id, po.supplier_id, po.ro_id, i.delivered_at, a.amount, po.talangan_name, po.reimbursed_on,
         exists (select 1 from stock_movements m where m.po_item_id = i.id and m.reason = 'po_delivery') or exists (select 1 from typed_part_links t where t.line_id = i.id), i.cost
    from po_amounts('delivered', array(select x.id from purchase_order_items x join purchase_orders q on q.id = x.po_id
                                        where not q.paid_by_pt and q.paid_by_name is null and x.qty_delivered > 0 and x.delivered_at is not null)) a
    join purchase_order_items i on i.id = a.line_id join purchase_orders po on po.id = i.po_id
$$;

-- ============================================================================================================
-- G. Income and expenses between two days
-- ============================================================================================================
create or replace function public.acct_result(p_from date, p_to date, p_jobs jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare s cash_settings%rowtype; j record; v_in jsonb; v_out jsonb; v_typed jsonb; v_paid numeric; v_change numeric; v_po numeric; v_adj numeric; v_short numeric; v_credit numeric;
        v_income numeric; v_expense numeric;
begin
  select * into s from cash_settings;
  select count(*) filter (where x.income <> 0) as n, coalesce(sum(x.income), 0) as income, coalesce(sum(x.cost), 0) as cost into j
    from jsonb_to_recordset(p_jobs) x(inv_day date, paid_day date, income numeric, cost numeric) where x.paid_day between p_from and p_to;
  -- typed lines of Buku kas, by what they are for
  select coalesce(jsonb_agg(jsonb_build_object('name', q.name, 'amount', q.amount, 'n', q.n) order by q.position, q.name) filter (where q.direction = 'in' and coalesce(q.code, '') not in ('pt', 'capital')), '[]'),
         coalesce(jsonb_agg(jsonb_build_object('code', q.code, 'name', q.name, 'amount', q.amount, 'n', q.n) order by q.position, q.name) filter (where q.direction = 'out' and coalesce(q.code, '') not in ('part', 'oil', 'supplies', 'draw')), '[]'),
         coalesce(jsonb_agg(jsonb_build_object('code', q.code, 'name', q.name, 'amount', q.amount, 'n', q.n) order by q.position, q.name) filter (where q.direction = 'out' and q.code in ('part', 'oil')), '[]'),
         coalesce(sum(q.amount) filter (where q.direction = 'out' and q.code = 'supplies'), 0)
    into v_in, v_out, v_typed, v_paid
    from (select c.direction, c.code, c.name, c.position, sum(l.amount) as amount, count(*) as n
            from cash_lines l join cash_categories c on c.id = l.category_id
           where l.source = 'manual' and l.void_kind is null and l.on_date between greatest(p_from, s.start_on) and p_to group by c.id) q;
  -- supplies: what was there before, less what is there now (items without a price count as 0)
  select coalesce(sum((case when p_from <= s.start_on then n.base_qty else coalesce(b.left_qty, n.base_qty) end - n.left_qty) * coalesce(n.price, 0)), 0) into v_change
    from acct_supplies(p_to) n left join acct_supplies(p_from - 1) b on b.item_id = n.item_id;
  v_change := round(v_change);
  -- bought on a PO for no job and not for the shelf (or for a job that was closed without an invoice)
  select coalesce(sum(p.amount), 0) into v_po
    from acct_po_lines() p left join repair_orders r on r.id = p.ro_id
   where not p.shelf and (p.ro_id is null or (r.closed_at is not null and r.order_status <> 'invoice'))
     and greatest(p.day, case when p.ro_id is not null then shop_day(r.closed_at) end) between p_from and p_to;
  -- shelf corrections (a part found or lost at a stock check), at cost price
  select coalesce(round(-sum(m.qty_change * coalesce(ci.cost, 0))), 0) into v_adj
    from stock_movements m join catalog_items ci on ci.id = m.catalog_item_id
   where m.reason = 'adjustment' and m.created_at >= shop_start(p_from) and m.created_at < shop_start(p_to + 1)
     and not exists (select 1 from oil_drums d where d.catalog_item_id = ci.id);
  -- the shop's share of what a drum came short
  select coalesce(round(sum(drum_short_litres(d.id, null, null) * d.cost_per_l)), 0) into v_short from oil_drums d where d.emptied_on between p_from and p_to;
  -- company credit that was given (not received earlier) and paid out as money
  select coalesce(sum(m.amount), 0) into v_credit from credit_memos m where m.source = 'manual' and m.refunded_at >= shop_start(p_from) and m.refunded_at < shop_start(p_to + 1);

  v_income := j.income + (select coalesce(sum((x->>'amount')::numeric), 0) from jsonb_array_elements(v_in) x);
  v_expense := j.cost + v_paid + v_change + v_po + v_adj + v_short + v_credit
    + (select coalesce(sum((x->>'amount')::numeric), 0) from jsonb_array_elements(v_out || v_typed) x);
  return jsonb_build_object('from', p_from, 'to', p_to, 'jobs_n', j.n, 'jobs_income', j.income, 'jobs_cost', j.cost, 'other_in', v_in, 'supplies_paid', v_paid, 'supplies_change', v_change,
    'out', v_out, 'typed', v_typed, 'po_other', v_po, 'stock_adj', v_adj, 'oil_short', v_short, 'credit_out', v_credit, 'income', v_income, 'expense', v_expense, 'result', v_income - v_expense);
end $$;

-- ============================================================================================================
-- H. What there is and what is owed at the end of a day (without the bank account, supplies and tools)
-- ============================================================================================================
create or replace function public.acct_position(p_at date, p_jobs jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare b timestamptz := shop_start(p_at + 1); v_recv jsonb; v_recv_n int; v_pending numeric; v_stock numeric; v_wip numeric; v_sup jsonb; v_drv jsonb; v_drum jsonb; v_adv numeric; v_free numeric;
begin
  -- invoices not paid in full, per PT; and the profit in them that isn't counted as income yet
  select coalesce(jsonb_agg(jsonb_build_object('name', q.name, 'amount', q.amount, 'n', q.n) order by q.amount desc, q.name) filter (where q.amount <> 0), '[]'), coalesce(sum(q.n), 0), coalesce(sum(q.pending), 0)
    into v_recv, v_recv_n, v_pending
    from (select min(company_payer(c)) as name, count(*) filter (where x.income - g.got <> 0) as n, sum(x.income - g.got) as amount, sum(x.income - x.cost) as pending
            from jsonb_to_recordset(p_jobs) x(ro_id uuid, inv_day date, paid_day date, income numeric, cost numeric)
            join repair_orders r on r.id = x.ro_id join customers c on c.id = r.customer_id
            cross join lateral (select (select coalesce(sum(case when p.kind = 'refund' then -p.amount else p.amount end), 0) from payments p where p.ro_id = x.ro_id and p.paid_at < b)
                                     + (select coalesce(sum(m.amount), 0) from credit_memos m where m.applied_ro_id = x.ro_id and m.source = 'void' and m.applied_at < b) as got) g
           where x.inv_day <= p_at and (x.paid_day is null or x.paid_day > p_at) group by payer_key(company_payer(c))) q where q.amount <> 0 or q.pending <> 0;
  -- parts on the shelf, at cost price: not drum oil (a PT's) and not what a PT paid for
  select coalesce(sum(round(greatest(ci.qty_on_hand - coalesce(a.q, 0) - coalesce(o.q, 0) - coalesce(lo.q, 0), 0) * coalesce(ci.cost, 0))), 0) into v_stock
    from catalog_items ci
    -- (a part going back to the supplier is off the bill from the moment it is marked, so it is off the shelf from then too)
    left join (select x.id, sum(x.q) as q from (
                 select m.catalog_item_id as id, m.qty_change as q from stock_movements m
                  where m.created_at >= b and not (m.reason = 'return' and exists (select 1 from returns t join purchase_order_items i on i.id = t.po_item_id where t.id = m.return_id and i.delivered_at <= p_at))
                 union all
                 select t.catalog_item_id, t.qty from returns t left join purchase_order_items i on i.id = t.po_item_id
                  where t.status = 'marked' and t.catalog_item_id is not null and coalesce(i.delivered_at, t.marked_at) <= p_at) x group by 1) a on a.id = ci.id
    left join (select i.catalog_item_id as id, sum(i.qty_delivered - po_qty_returned(i.id)) as q
                 from purchase_order_items i join purchase_orders po on po.id = i.po_id join repair_orders r on r.id = po.ro_id
                where po.paid_by_pt and i.catalog_item_id is not null and i.qty_delivered > 0 and i.delivered_at <= p_at
                  and (r.closed_at is null or r.closed_at >= b) and (r.order_status <> 'invoice' or r.invoiced_at >= b) group by 1) o on o.id = ci.id
    left join (select x.catalog_item_id as id, sum(x.remaining) as q from po_leftovers() x where x.remaining > 0 and x.since < b group by 1) lo on lo.id = ci.id
   where ci.track_inventory and not exists (select 1 from oil_drums d where d.catalog_item_id = ci.id);
  -- parts and outside work already bought for jobs without an invoice yet
  select coalesce(sum(p.amount), 0) into v_wip
    from acct_po_lines() p join repair_orders r on r.id = p.ro_id
   where not p.shelf and p.day <= p_at and (r.order_status <> 'invoice' or r.invoiced_at >= b) and (r.closed_at is null or r.closed_at >= b);
  -- suppliers still to pay, and drivers who paid for the shop
  select coalesce(jsonb_agg(jsonb_build_object('name', q.name, 'amount', q.amount) order by q.amount desc, q.name), '[]') into v_sup
    from (select coalesce(su.name, '—') as name, sum(greatest(p.amount - coalesce(y.paid, 0), 0)) as amount
            from acct_po_lines() p left join suppliers su on su.id = p.supplier_id
            left join (select k.item, sum(k.amount) as paid from (
                         select (x->>'item')::uuid as item, (x->>'amount')::numeric as amount from supplier_payments sp, jsonb_array_elements(sp.lines) x where sp.paid_at <= p_at
                         union all   -- payments from before 124 don't say how much per line: their lines were paid in full
                         select u, 1e15 from supplier_payments sp, unnest(sp.po_item_ids) u where jsonb_array_length(sp.lines) = 0 and sp.paid_at <= p_at) k group by k.item) y on y.item = p.line_id
           where p.driver is null and p.day <= p_at group by su.id, su.name) q where q.amount > 0;
  select coalesce(jsonb_agg(jsonb_build_object('name', q.driver, 'amount', q.amount) order by q.driver), '[]') into v_drv
    from (select p.driver, sum(p.amount) as amount from acct_po_lines() p
           where p.driver is not null and p.day <= p_at and (p.back_on is null or p.back_on > p_at) group by p.driver) q where q.amount > 0;
  -- oil the shop's jobs took from a PT's drum
  select coalesce(jsonb_agg(jsonb_build_object('name', q.name, 'amount', q.amount) order by q.name), '[]') into v_drum
    from (select canon_payer(d.paid_by_name) as name, sum(greatest(round((
                   coalesce((select sum(u.litres) from drum_use u join repair_orders r on r.id = u.ro_id cross join lateral ro_payer_book(r.id) pb
                              where u.drum_id = d.id and r.order_status = 'invoice' and r.invoiced_at < b and pb.payer is null), 0)
                   + coalesce((select sum(u.litres) from drum_use u join oil_preapp o on o.id = u.preapp_id where u.drum_id = d.id and o.payer is null and o.done_on <= p_at), 0)
                   + case when d.emptied_on <= p_at then drum_short_litres(d.id, null, null) else 0 end) * d.cost_per_l)
                 - coalesce((select sum(p.amount) from drum_debt_payments p where p.drum_id = d.id and p.payer is null and p.paid_on <= p_at), 0), 0)) as amount
            from oil_drums d group by 1) q where q.amount > 0;
  -- money received for jobs without an invoice yet, and credit from a voided invoice that isn't used
  select coalesce((select sum(case when p.kind = 'refund' then -p.amount else p.amount end) from payments p join repair_orders r on r.id = p.ro_id
                    where p.paid_at < b and (r.order_status <> 'invoice' or r.invoiced_at >= b)), 0)
       + coalesce((select sum(m.amount) from credit_memos m left join repair_orders r on r.id = m.applied_ro_id
                    where m.source = 'void' and m.created_at < b and (m.refunded_at is null or m.refunded_at >= b)
                      and (m.applied_ro_id is null or m.applied_at >= b or r.order_status <> 'invoice' or r.invoiced_at >= b)), 0) into v_adv;
  -- typed "Bayaran dari PT" that isn't matched to invoices yet
  select coalesce(sum(l.amount - cash_matched(l.id, p_at)), 0) into v_free
    from cash_lines l join cash_categories c on c.id = l.category_id, cash_settings s
   where l.source = 'manual' and l.void_kind is null and c.direction = 'in' and c.code = 'pt' and l.on_date between s.start_on and p_at;
  return jsonb_build_object('receivable', v_recv, 'receivable_n', v_recv_n, 'pending', v_pending, 'stock', v_stock, 'wip', v_wip, 'suppliers', v_sup, 'drivers', v_drv, 'drums', v_drum,
    'advance', v_adv, 'unmatched', v_free,
    'net', (select coalesce(sum((x->>'amount')::numeric), 0) from jsonb_array_elements(v_recv) x) + v_stock + v_wip
           - (select coalesce(sum((x->>'amount')::numeric), 0) from jsonb_array_elements(v_sup || v_drv || v_drum) x) - v_adv);
end $$;

-- ============================================================================================================
-- I. The two reports
-- ============================================================================================================
create or replace function public.acct_income(p_month date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare s cash_settings%rowtype; v_today date := local_date(); m date; v_end date; v_from date; v_year date; v_jobs jsonb; v_pos jsonb;
begin
  perform cash_need_owner();
  select * into s from cash_settings;
  if not found or s.start_on > v_today then return jsonb_build_object('started', false, 'today', v_today, 'start_on', s.start_on); end if;
  m := least(greatest(date_trunc('month', coalesce(p_month, v_today)::timestamp)::date, date_trunc('month', s.start_on::timestamp)::date), date_trunc('month', v_today::timestamp)::date);
  v_end := least((m + interval '1 month')::date - 1, v_today);
  v_from := greatest(m, s.start_on);
  v_year := greatest(date_trunc('year', m::timestamp)::date, s.start_on);
  select coalesce(jsonb_agg(to_jsonb(j)), '[]') into v_jobs from acct_jobs(s.start_on) j;
  v_pos := acct_position(v_end, v_jobs);
  return jsonb_build_object('started', true, 'today', v_today, 'start_on', s.start_on, 'first_month', date_trunc('month', s.start_on::timestamp)::date, 'month', m, 'to', v_end,
    'running', (m + interval '1 month')::date > v_today,
    'this', acct_result(v_from, v_end, v_jobs), 'year', acct_result(v_year, v_end, v_jobs),
    'jobs', coalesce((select jsonb_agg(jsonb_build_object('ro_id', r.id, 'invoice_number', r.invoice_number, 'plate', v.plate, 'company', c.display_name, 'paid_day', x.paid_day,
                                                          'income', x.income, 'cost', x.cost) order by x.paid_day, r.invoice_number)
                        from jsonb_to_recordset(v_jobs) x(ro_id uuid, paid_day date, income numeric, cost numeric)
                        join repair_orders r on r.id = x.ro_id left join vehicles v on v.id = r.vehicle_id left join customers c on c.id = r.customer_id
                       where x.paid_day between v_from and v_end and (x.income <> 0 or x.cost <> 0)), '[]'),
    -- what the figures leave out
    'notes', jsonb_build_object(
      'direct', (select jsonb_build_object('n', count(*), 'amount', coalesce(sum(x.direct), 0)) from jsonb_to_recordset(v_jobs) x(inv_day date, direct numeric)
                  where x.direct > 0 and x.inv_day between v_from and v_end),
      'unpaid', jsonb_build_object('n', v_pos->'receivable_n', 'amount', (select coalesce(sum((x->>'amount')::numeric), 0) from jsonb_array_elements(v_pos->'receivable') x)),
      'unmatched', v_pos->'unmatched',
      'no_cost', (select coalesce(sum(x.no_cost), 0) from jsonb_to_recordset(v_jobs) x(paid_day date, no_cost int) where x.paid_day between v_from and v_end),
      'tax', (select coalesce(sum(x.tax), 0) from jsonb_to_recordset(v_jobs) x(paid_day date, tax numeric, income numeric) where x.paid_day between v_from and v_end and x.income > 0),
      'pt_supplies', (select coalesce(sum(b.amount), 0) from supplies_buys(m) b where b.bought_on between v_from and v_end),
      'no_price', (select coalesce(jsonb_agg(a.name order by a.name), '[]') from acct_supplies(v_end) a where a.price is null)));
end $$;

create or replace function public.acct_balance(p_at date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare s cash_settings%rowtype; v_today date := local_date(); d date; v_jobs jsonb; p jsonb; p0 jsonb; res jsonb; v_cash numeric; v_sup numeric; v_base numeric; v_tools numeric; v_cap numeric; v_open numeric;
        v_assets numeric; v_debts numeric; v_known numeric; v_found numeric;
begin
  perform cash_need_owner();
  select * into s from cash_settings;
  if not found or s.start_on > v_today then return jsonb_build_object('started', false, 'today', v_today, 'start_on', s.start_on); end if;
  d := greatest(least(coalesce(p_at, v_today), v_today), s.start_on);
  select coalesce(jsonb_agg(to_jsonb(j)), '[]') into v_jobs from acct_jobs(s.start_on) j;
  p := acct_position(d, v_jobs); p0 := acct_position(s.start_on - 1, v_jobs);
  res := acct_result(s.start_on, d, v_jobs);
  v_cash := cash_balance_on(d);
  select coalesce(round(sum(a.left_qty * coalesce(a.price, 0))), 0), coalesce(round(sum(a.base_qty * coalesce(a.price, 0))), 0) into v_sup, v_base from acct_supplies(d) a;
  select coalesce(sum(value), 0) into v_tools from acct_assets where since <= d and (ended_on is null or ended_on > d);
  -- the owner's money: what the account held on the first day + put in − taken out
  select s.opening + coalesce(sum(case when c.code = 'capital' then l.amount else -l.amount end), 0) into v_cap
    from cash_lines l join cash_categories c on c.id = l.category_id
   where l.source = 'manual' and l.void_kind is null and l.on_date between s.start_on and d and (c.direction = 'in' and c.code = 'capital' or c.direction = 'out' and c.code = 'draw');
  -- parts that were on the shelf but only entered in the app after the first day
  select coalesce(round(sum(m.qty_change * coalesce(ci.cost, 0))), 0) into v_found
    from stock_movements m join catalog_items ci on ci.id = m.catalog_item_id
   where m.reason = 'opening' and m.created_at >= shop_start(s.start_on) and m.created_at < shop_start(d + 1)
     and ci.track_inventory and not exists (select 1 from oil_drums o where o.catalog_item_id = ci.id);
  v_open := (p0->>'net')::numeric - (p0->>'pending')::numeric + v_base + v_found;
  v_assets := v_cash + (select coalesce(sum((x->>'amount')::numeric), 0) from jsonb_array_elements(p->'receivable') x) + (p->>'stock')::numeric + (p->>'wip')::numeric + v_sup + v_tools;
  v_debts := (select coalesce(sum((x->>'amount')::numeric), 0) from jsonb_array_elements((p->'suppliers') || (p->'drivers') || (p->'drums')) x) + (p->>'advance')::numeric + (p->>'unmatched')::numeric;
  v_known := v_cap + v_open + v_tools + (res->>'result')::numeric + (p->>'pending')::numeric;
  return jsonb_build_object('started', true, 'today', v_today, 'start_on', s.start_on, 'at', d, 'account_name', s.account_name,
    'cash', v_cash, 'receivable', p->'receivable', 'stock', p->'stock', 'wip', p->'wip', 'supplies', v_sup, 'tools', v_tools, 'assets', v_assets,
    'suppliers', p->'suppliers', 'drivers', p->'drivers', 'drums', p->'drums', 'advance', p->'advance', 'unmatched', p->'unmatched', 'debts', v_debts,
    'capital', v_cap, 'opening', v_open, 'result', res->'result', 'pending', p->'pending', 'gap', v_assets - v_debts - v_known, 'equity', v_assets - v_debts,
    'asset_list', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'value', a.value, 'since', a.since, 'ended_on', a.ended_on) order by a.ended_on is not null, a.created_at, a.name), '[]') from acct_assets a),
    'supply_list', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'unit', i.unit, 'price', q.price, 'left', a.left_qty, 'day', a.counted_on) order by lower(i.name)), '[]')
                      from supply_items i left join supply_prices q on q.id = i.id left join acct_supplies(d) a on a.item_id = i.id where i.counted or a.item_id is not null),
    -- the bank's own figure, where the Owner checked it (163)
    'check', (select jsonb_build_object('as_of', k.as_of, 'diff', cash_balance_on(k.as_of) - k.statement) from cash_checks k where k.void_at is null and k.as_of between s.start_on and d order by k.as_of desc, k.checked_at desc limit 1));
end $$;

-- ============================================================================================================
-- J. What the Owner types for the balance sheet
-- ============================================================================================================
create or replace function public.acct_asset_save(p_id uuid, p_name text, p_value numeric, p_since date, p_ended date default null) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')); v_id uuid;
begin
  perform cash_need_owner();
  if char_length(v_name) not between 1 and 80 then raise exception 'Write what it is'; end if;
  if p_value is null or p_value < 0 or p_value <> round(p_value) or p_value > 999999999999 then raise exception 'Enter the amount in whole rupiah'; end if;
  if p_since is null or p_since > local_date() or p_ended > local_date() then raise exception 'The date can''t be empty or in the future'; end if;
  if p_ended < p_since then raise exception 'The end date is before the start date'; end if;
  if p_id is null then
    insert into acct_assets (name, value, since, ended_on) values (v_name, p_value, p_since, p_ended) returning id into v_id;
  else
    update acct_assets set name = v_name, value = p_value, since = p_since, ended_on = p_ended where id = p_id returning id into v_id;
    if v_id is null then raise exception 'Item not found'; end if;
  end if;
  return v_id;
end $$;
create or replace function public.acct_asset_delete(p_id uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  perform cash_need_owner();
  delete from acct_assets where id = p_id;
end $$;
-- p_price null: no price any more
create or replace function public.acct_price_save(p_item uuid, p_price numeric) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  perform cash_need_owner();
  if not exists (select 1 from supply_items where id = p_item) then raise exception 'Item not found'; end if;
  if p_price is null then delete from supply_prices where id = p_item; return; end if;
  if p_price < 0 or p_price <> round(p_price) or p_price > 999999999999 then raise exception 'Enter the amount in whole rupiah'; end if;
  insert into supply_prices (id, price) values (p_item, p_price)
  on conflict (id) do update set price = excluded.price, updated_at = now(), updated_by = auth.uid() where supply_prices.price <> excluded.price;
end $$;

-- ============================================================================================================
-- K. The month of the cash book also says how much of each typed PT line is matched (rest as in 163)
-- ============================================================================================================
create or replace function public.cash_book_matched(p_month date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform cash_need_owner();
  return (select coalesce(jsonb_object_agg(l.id, cash_matched(l.id)), '{}') from cash_lines l join cash_categories c on c.id = l.category_id
           where l.source = 'manual' and l.void_kind is null and c.direction = 'in' and c.code = 'pt'
             and l.on_date >= date_trunc('month', coalesce(p_month, local_date())::timestamp)::date and l.on_date < (date_trunc('month', coalesce(p_month, local_date())::timestamp) + interval '1 month')::date);
end $$;

-- ============================================================================================================
-- L. Rights
-- ============================================================================================================
revoke execute on function public.cash_line_guard(), public.cash_matched(uuid, date), public.acct_jobs(date), public.acct_supplies(date), public.acct_po_lines(), public.acct_result(date, date, jsonb),
  public.acct_position(date, jsonb) from public, anon, authenticated;
revoke execute on function public.cash_pt_invoices(uuid), public.cash_pt_link(uuid, uuid[]), public.cash_pt_unlink(uuid, uuid), public.cash_book_matched(date), public.acct_income(date), public.acct_balance(date),
  public.acct_asset_save(uuid, text, numeric, date, date), public.acct_asset_delete(uuid), public.acct_price_save(uuid, numeric) from public, anon;
grant execute on function public.cash_pt_invoices(uuid), public.cash_pt_link(uuid, uuid[]), public.cash_pt_unlink(uuid, uuid), public.cash_book_matched(date), public.acct_income(date), public.acct_balance(date),
  public.acct_asset_save(uuid, text, numeric, date, date), public.acct_asset_delete(uuid), public.acct_price_save(uuid, numeric) to authenticated;
