-- 154: shop supplies (bahan bengkel) on a stock PO, not a separate list (item 61, Denny 1 Dec 2026).
-- Faktur 0687 was one supplier bill (gear oil + grease) but the grease sat in 152's own purchase list without a PO, so
-- the PT's cashier couldn't see from one PO what to pay the supplier. Now:
--   * a PO line can be "Bahan bengkel (dibagi)" (purchase_order_items.supplies): a typed line on a stock PO paid by a
--     PT · book (151's "a PT-paid stock PO is bulk oil only" allows these lines too);
--   * the monthly split (152) reads the received supplies lines of those POs (date received, amount incl. PPN as the
--     supplier bills it, less returns), plus 152 purchases not yet moved onto a PO, so nothing jumps while moving;
--   * "Tambah belanja" makes a small stock PO (supplies_add), received, paid by the chosen PT · book; it can be changed
--     or taken back with supplies_edit / supplies_remove while its month has no payments;
--   * a supplier "Retail Shop" for a toko that isn't a supplier (Denny: supplier list only);
--   * supplies_move_to_po moves a 152 purchase onto a PO (a new small PO, or a line on an existing PO such as 900005
--     for the grease of faktur 0687), checking the amount, month and book stay the same.
-- The month lock of 152 now also covers PO lines: once a month has payments, its supplies lines (and anything on their
-- PO that changes their amount: price, PPN, returns, who pays) can't change.

-- ============================================================================================================
-- A. Columns
-- ============================================================================================================
alter table public.purchase_order_items add column if not exists supplies boolean not null default false;
grant select (supplies), insert (supplies), update (supplies) on public.purchase_order_items to authenticated;
-- a PO made by "Tambah belanja" (one supplies line): it can be changed and taken back from Inventaris → Bahan bengkel
alter table public.purchase_orders add column if not exists supplies_quick boolean not null default false;
grant select (supplies_quick) on public.purchase_orders to authenticated;
-- a 152 purchase moved onto a PO: from then on the PO line counts, not the purchase
alter table public.supplies_purchases add column if not exists po_item_id uuid references public.purchase_order_items(id) on delete restrict;
create index if not exists supplies_purchases_po_item on public.supplies_purchases (po_item_id);
create index if not exists po_items_supplies on public.purchase_order_items (delivered_at) where supplies;

create or replace view public.purchase_order_items_read with (security_barrier = true) as
 WITH p AS (
         SELECT has_permission('view_reports'::text) AS money,
            has_permission('view_costs'::text) AS costs,
            has_permission('view_costs'::text) OR has_permission('pay_supplier_bills'::text) AS supplier
        )
 SELECT t.id, t.po_id, t.catalog_item_id, t.ro_service_item_id, t.name, t.part_number,
        CASE WHEN p.supplier THEN t.cost ELSE NULL::numeric END AS cost,
        CASE WHEN p.supplier THEN t.core_cost ELSE NULL::numeric END AS core_cost,
    t.taxable, t.qty_ordered, t.qty_delivered, t.qty_cancelled, t.delivered_at, t.supplier_invoice_no, t.invoice_date,
    t.payment_due, t.paid_at, t.created_at, t.qty_paid, po_qty_returned(t.id) AS qty_returned, t.line_type,
    t.supplies
   FROM purchase_order_items t CROSS JOIN p
  WHERE ( SELECT is_staff() AS is_staff);

-- the supplier for a toko that isn't one (Denny, 1 Dec: supplier list only, plus "Retail Shop")
create or replace function public.supplies_retail_shop() returns uuid language sql stable security definer set search_path = public as $$
  select id from suppliers where regexp_replace(lower(btrim(name)), '\s+', ' ', 'g') = 'retail shop' and type = 'internal' and active
   order by created_at, id limit 1
$$;
revoke execute on function public.supplies_retail_shop() from public, anon, authenticated;
insert into public.suppliers (name, type, charges_tax)
select 'Retail Shop', 'internal', false where public.supplies_retail_shop() is null;

-- ============================================================================================================
-- B. The month lock over PO lines
-- ============================================================================================================
-- Lock the months (always in the same order) and refuse when one already has payments
create or replace function public.supplies_check_months(p_months date[]) returns void
language plpgsql volatile security definer set search_path = public as $$
declare m date;
begin
  foreach m in array coalesce(array(select distinct date_trunc('month', x)::date from unnest(p_months) x where x is not null order by 1), '{}') loop
    perform supplies_month_lock(m);
    if supplies_month_paid(m) then
      raise exception 'Shop supplies of % already have payments: remove the payments first', to_char(m, 'MM/YYYY');
    end if;
  end loop;
end $$;
revoke execute on function public.supplies_check_months(date[]) from public, anon, authenticated;

-- The months of a PO's received supplies lines (other than one line)
create or replace function public.supplies_po_months(p_po uuid, p_except uuid default null) returns date[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(distinct date_trunc('month', i.delivered_at)::date), '{}')
    from purchase_order_items i
   where i.po_id = p_po and i.supplies and i.qty_delivered > 0 and i.delivered_at is not null
     and (p_except is null or i.id <> p_except)
$$;
revoke execute on function public.supplies_po_months(uuid, uuid) from public, anon, authenticated;

create or replace function public.guard_supplies_po_line() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_po purchase_orders%rowtype; v_months date[] := '{}';
begin
  if tg_op = 'DELETE' then
    if old.supplies and old.qty_delivered > 0 then
      v_months := array[old.delivered_at];
      perform supplies_check_months(v_months);
    end if;
    return old;
  end if;
  select * into v_po from purchase_orders where id = new.po_id;
  if new.supplies then
    if new.catalog_item_id is not null then
      raise exception 'Shop supplies (Bahan bengkel) are typed lines, not catalog parts: they don''t go into stock';
    end if;
    if v_po.ro_id is not null or new.ro_service_item_id is not null or new.line_type <> 'part' then
      raise exception 'Shop supplies (Bahan bengkel) go on a stock PO, not on a job''s PO';
    end if;
    if v_po.paid_by_name is null or v_po.paid_by_book is null then
      raise exception 'Shop supplies (Bahan bengkel) are paid by a PT · book: choose who pays the supplier (and the book) on the PO first';
    end if;
    if new.qty_delivered > 0 and new.delivered_at < supplies_from() then
      raise exception 'Shop supplies are entered from %; earlier purchases were settled outside the app', to_char(supplies_from(), 'DD/MM/YYYY');
    end if;
  end if;
  -- a change that moves a supplies amount or its month (review: only that month, not the PO's other months): the line
  -- received in a month in which its PO has supplies lines. PPN is rounded per PO and supplier invoice, so another
  -- line received in the same month can move a supplies line by Rp 1; a line received in another month can't.
  if tg_op = 'INSERT' then
    if new.qty_delivered > 0 then
      v_months := array(select x from unnest(array[new.delivered_at]) x
                         where date_trunc('month', x)::date = any(supplies_po_months(new.po_id) || case when new.supplies then date_trunc('month', new.delivered_at)::date end));
    end if;
  elsif (new.supplies, new.qty_delivered, new.cost, new.core_cost, new.taxable, new.delivered_at, new.supplier_invoice_no, new.po_id)
        is distinct from (old.supplies, old.qty_delivered, old.cost, old.core_cost, old.taxable, old.delivered_at, old.supplier_invoice_no, old.po_id) then
    v_months := array(select x from unnest(array[case when old.qty_delivered > 0 then old.delivered_at end, case when new.qty_delivered > 0 then new.delivered_at end]) x
                       where x is not null and date_trunc('month', x)::date = any(
                             supplies_po_months(old.po_id) || supplies_po_months(new.po_id)
                             || case when old.supplies and old.qty_delivered > 0 then date_trunc('month', old.delivered_at)::date end
                             || case when new.supplies and new.qty_delivered > 0 then date_trunc('month', new.delivered_at)::date end));
  end if;
  perform supplies_check_months(v_months);
  return new;
end $$;
revoke execute on function public.guard_supplies_po_line() from public, anon, authenticated;
drop trigger if exists po_items_zsupplies on public.purchase_order_items;
create trigger po_items_zsupplies before insert or update or delete on public.purchase_order_items
  for each row execute function public.guard_supplies_po_line();

-- the PO itself: who pays, PPN rate and supplier move every supplies line on it
create or replace function public.guard_supplies_po_row() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from purchase_order_items where po_id = old.id and supplies) then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_op = 'DELETE' then
    perform supplies_check_months(supplies_po_months(old.id));
    return old;
  end if;
  if new.ro_id is not null or new.paid_by_name is null or new.paid_by_book is null then
    raise exception 'This PO has shop supplies (Bahan bengkel): it stays a stock PO paid by a PT · book';
  end if;
  if (new.tax_rate, new.paid_by_name, new.paid_by_book, new.supplier_id) is distinct from (old.tax_rate, old.paid_by_name, old.paid_by_book, old.supplier_id) then
    perform supplies_check_months(supplies_po_months(old.id));
  end if;
  return new;
end $$;
revoke execute on function public.guard_supplies_po_row() from public, anon, authenticated;
drop trigger if exists purchase_orders_zsupplies on public.purchase_orders;
create trigger purchase_orders_zsupplies before update or delete on public.purchase_orders
  for each row execute function public.guard_supplies_po_row();

-- returns of a supplies line take it off the month's purchases
create or replace function public.guard_supplies_return() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_line uuid := case when tg_op = 'DELETE' then old.po_item_id else new.po_item_id end;
        v_old uuid := case when tg_op = 'UPDATE' then old.po_item_id end; d date;
begin
  -- status, dates and refunds don't change what was bought; the line or the quantity does (review)
  if tg_op = 'UPDATE' and new.po_item_id is not distinct from old.po_item_id and new.qty = old.qty then return new; end if;
  for d in select i.delivered_at from purchase_order_items i
            where i.id in (v_line, v_old) and i.qty_delivered > 0
              and date_trunc('month', i.delivered_at)::date = any(supplies_po_months(i.po_id)) loop
    perform supplies_check_months(array[d]);
  end loop;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
revoke execute on function public.guard_supplies_return() from public, anon, authenticated;
drop trigger if exists returns_zsupplies on public.returns;
create trigger returns_zsupplies before insert or update or delete on public.returns
  for each row execute function public.guard_supplies_return();

-- 151: a stock PO paid by a PT holds bulk oil, and now also shop supplies lines
create or replace function public.guard_stock_po_payer() returns trigger language plpgsql security definer set search_path = public as $$
declare v_po purchase_orders%rowtype; v_po_row boolean := tg_table_name = 'purchase_orders';
begin
  if v_po_row then select * into v_po from purchase_orders where id = new.id;
  else select * into v_po from purchase_orders where id = new.po_id; end if;
  if not found or v_po.ro_id is not null or nullif(btrim(v_po.paid_by_name), '') is null then return null; end if;
  -- the PT named is one the app knows: checked when the name is typed (an old PO with a misspelt name can still be
  -- worked on: cancel a line, receive, pay). Only on the PO row: a PO line has no paid_by_name (151c).
  if v_po_row then
    if (tg_op = 'INSERT' or new.paid_by_name is distinct from old.paid_by_name)
       and not exists (select 1 from customers c where payer_key(coalesce(nullif(btrim(c.payer_name), ''), c.display_name)) = payer_key(v_po.paid_by_name)) then
      raise exception 'Unknown PT "%": pick the PT from the list (PT pembayar of a company)', v_po.paid_by_name;
    end if;
  end if;
  -- bulk oil or shop supplies (154) only: the PO's lines when the PT is named on it, a line when it is added or changes
  if exists (select 1 from purchase_order_items pi left join catalog_items ci on ci.id = pi.catalog_item_id
              where pi.po_id = v_po.id and pi.qty_cancelled < pi.qty_ordered and (v_po_row or pi.id = new.id)
                and not pi.supplies
                and not (coalesce(lower(ci.unit), '') in ('l', 'liter', 'litre')
                         or exists (select 1 from oil_drums d where d.catalog_item_id = pi.catalog_item_id))) then
    raise exception 'A stock PO paid by a PT is for bulk oil (a drum) or shop supplies (Bahan bengkel) only; put other parts on the job''s PO';
  end if;
  return null;
end $$;

-- unticking "supplies" leaves a typed part: check 151's rule then too (review)
drop trigger if exists po_items_stock_payer on public.purchase_order_items;
create trigger po_items_stock_payer after insert or update of catalog_item_id, supplies on public.purchase_order_items
  for each row execute function public.guard_stock_po_payer();

-- a 152 purchase moved onto a PO is changed on the PO, not in the old list
create or replace function public.guard_supplies_purchase_moved() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  -- the move itself, and 152's rename of this month's purchases (a moved one keeps its link: harmless)
  if coalesce(current_setting('axle.supplies_move', true), '') = '1'
     or (tg_op = 'UPDATE' and coalesce(current_setting('axle.supplies_rename', true), '') = '1' and new.po_item_id is not distinct from old.po_item_id) then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_op = 'INSERT' and new.po_item_id is not null then raise exception 'Not allowed'; end if;
  if tg_op <> 'INSERT' and old.po_item_id is not null then
    raise exception 'This purchase is now on PO %: change it there', (select po.po_number from purchase_order_items i join purchase_orders po on po.id = i.po_id where i.id = old.po_item_id);
  end if;
  if tg_op = 'UPDATE' and new.po_item_id is distinct from old.po_item_id then raise exception 'Not allowed'; end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
revoke execute on function public.guard_supplies_purchase_moved() from public, anon, authenticated;
drop trigger if exists supplies_purchases_amoved on public.supplies_purchases;
create trigger supplies_purchases_amoved before insert or update or delete on public.supplies_purchases
  for each row execute function public.guard_supplies_purchase_moved();

-- 152's rename: a book renamed, its supplies of this month follow the new name (so its own share still nets out).
-- Now also the stock POs with supplies lines received this month or not yet received (and none in an earlier month).
create or replace function public.supplies_company_changed() returns trigger
language plpgsql security definer set search_path = public as $$
declare v uuid; o_payer text := company_payer(old); o_book text := company_book(old); n_payer text := company_payer(new); n_book text := company_book(new);
        m0 date := date_trunc('month', local_date())::date;
begin
  for v in select id from vehicles where customer_id = new.id loop perform supplies_log_vehicle(v); end loop;
  if not same_book(o_payer, o_book, n_payer, n_book)
     and not exists (select 1 from customers c where c.id <> new.id and c.paid_direct and c.active and same_book(company_payer(c), company_book(c), o_payer, o_book)) then
    perform set_config('axle.supplies_rename', '1', true);   -- the purchase guard takes the new name as it is
    update supplies_purchases p set payer = n_payer, book = n_book
     where same_book(p.payer, p.book, o_payer, o_book) and p.bought_on >= m0;
    perform set_config('axle.supplies_rename', '', true);
    -- 154: the PO keeps the PT · book's own spelling only when the new name is a book of that PT (as check_po_book)
    if book_in_payer(n_payer, n_book) then
      update purchase_orders po set paid_by_name = n_payer, paid_by_book = n_book
       where po.ro_id is null and same_book(po.paid_by_name, po.paid_by_book, o_payer, o_book)
         and exists (select 1 from purchase_order_items i where i.po_id = po.id and i.supplies)
         and not exists (select 1 from purchase_order_items i where i.po_id = po.id and i.qty_delivered > 0 and i.delivered_at < m0)
         and not exists (select 1 from purchase_order_items i where i.po_id = po.id and i.qty_paid > 0);
    end if;
  end if;
  return null;
end $$;
revoke execute on function public.supplies_company_changed() from public, anon, authenticated;

-- shop supplies never go into the catalog (Katalog → Part di luar katalog leaves them out too)
create or replace function public.guard_typed_link_supplies() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.source = 'po' and exists (select 1 from purchase_order_items where id = new.line_id and supplies) then
    raise exception 'Shop supplies (Bahan bengkel) don''t go into the catalog';
  end if;
  return new;
end $$;
revoke execute on function public.guard_typed_link_supplies() from public, anon, authenticated;
drop trigger if exists typed_part_links_zsupplies on public.typed_part_links;
create trigger typed_part_links_zsupplies before insert or update on public.typed_part_links
  for each row execute function public.guard_typed_link_supplies();

-- 152's purchase list is only read now (and written by the move): purchases go on POs (review)
revoke insert, update, delete on public.supplies_purchases from authenticated;

-- ============================================================================================================
-- C. What was bought in a month: received supplies lines on POs, and 152 purchases not moved yet
-- ============================================================================================================
create or replace function public.supplies_buys(p_month date)
returns table (line_id uuid, po_id uuid, po_number text, quick boolean, bought_on date, shop text, name text, invoice_no text,
               amount numeric, payer text, book text, created_by uuid, created_at timestamptz, legacy boolean)
language sql stable security definer rows 20 set search_path = public as $$
  with m as (select date_trunc('month', p_month)::date as m0),
  -- PPN is rounded per PO and supplier invoice over all lines received that month (as Tagihan PT bills it), so the
  -- amounts are worked out over the whole PO's lines of the month and then the supplies lines are kept (review)
  pos as (
    select distinct i.po_id from purchase_order_items i, m
     where i.supplies and i.qty_delivered > 0 and i.delivered_at >= m.m0 and i.delivered_at < (m.m0 + interval '1 month')::date),
  l as (
    select i.id from purchase_order_items i, m
     where i.po_id in (select po_id from pos) and i.qty_delivered - po_qty_returned(i.id) > 0
       and i.delivered_at >= m.m0 and i.delivered_at < (m.m0 + interval '1 month')::date)
  select a.line_id, po.id, po.po_number, po.supplies_quick, i.delivered_at, s.name, i.name, i.supplier_invoice_no,
         a.amount, po.paid_by_name, po.paid_by_book, po.created_by, i.created_at, false
    from po_amounts('delivered', coalesce(array(select id from l), '{}')) a
    join purchase_order_items i on i.id = a.line_id
    join purchase_orders po on po.id = i.po_id
    join suppliers s on s.id = po.supplier_id
   where a.amount > 0 and i.supplies
  union all
  select p.id, null, null, false, p.bought_on, p.shop, p.note, null, p.amount, p.payer, p.book, p.created_by, p.created_at, true
    from supplies_purchases p, m
   where p.po_item_id is null and p.bought_on >= m.m0 and p.bought_on < (m.m0 + interval '1 month')::date
$$;
revoke execute on function public.supplies_buys(date) from public, anon, authenticated;

-- 152's split, buying from supplies_buys (otherwise unchanged)
create or replace function public.supplies_shares(p_month date)
returns table (month date, to_payer text, to_book text, bought numeric, payer text, book text, vehicles int, total_vehicles int,
               share numeric, paid numeric, open numeric, self boolean)
language sql stable security definer rows 40 set search_path = public as $$
  with m as (select date_trunc('month', p_month)::date as m0),
  buys as (
    select min(p.payer) as to_payer, min(p.book) as to_book, sum(p.amount) as bought
      from supplies_buys((select m0 from m)) p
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

create or replace function public.supplies_split(p_month date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m date := date_trunc('month', coalesce(p_month, local_date()))::date;
begin
  if auth.uid() is not null and not supplies_can_read() then raise exception 'Not allowed'; end if;
  return jsonb_build_object(
    'month', m, 'from', supplies_from(), 'provisional', (m + interval '1 month')::date > local_date(),
    'paid', supplies_month_paid(m), 'can_pay', (m + interval '1 month')::date <= local_date(),
    'total', (select coalesce(sum(amount), 0) from supplies_buys(m)),
    -- one row per purchase: a PO line (po_id, po_number; quick = made by "Tambah belanja") or a 152 purchase not moved yet
    'purchases', coalesce((select jsonb_agg(jsonb_build_object('id', b.line_id, 'po_id', b.po_id, 'po_number', b.po_number, 'quick', b.quick,
                   'legacy', b.legacy, 'bought_on', b.bought_on, 'shop', b.shop, 'amount', b.amount, 'payer', b.payer, 'book', b.book,
                   'note', b.name, 'invoice_no', b.invoice_no, 'supplier_id', po.supplier_id, 'created_by', pr.name, 'fronted_by', po.talangan_name,
                   -- "Tambah belanja" can still change it: one line, not returned (otherwise: on the PO page)
                   'editable', b.quick and (select count(*) from purchase_order_items x where x.po_id = b.po_id) = 1 and po_qty_returned(b.line_id) = 0)
                   order by b.bought_on, b.created_at)
                 from supplies_buys(m) b left join profiles pr on pr.id = b.created_by left join purchase_orders po on po.id = b.po_id), '[]'),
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
                 from supplies_payments p left join profiles pr on pr.id = p.recorded_by where p.month = m), '[]'),
    -- earlier months with something still open (for the print: who still owes whom)
    'older', coalesce((select jsonb_agg(jsonb_build_object('month', s.month, 'payer', s.payer, 'book', s.book, 'to_payer', s.to_payer,
                   'to_book', s.to_book, 'share', s.share, 'paid', s.paid, 'open', s.open)
                   order by s.month, payer_key(s.to_payer), payer_key(s.to_book), payer_key(s.payer), payer_key(s.book))
                 from generate_series(date_trunc('month', supplies_from()::timestamp), (m - interval '1 month')::timestamp, interval '1 month') g
                 cross join lateral supplies_shares(g::date) s where not s.self and s.open > 0), '[]'));
end $$;
revoke execute on function public.supplies_split(date) from public, anon;
grant execute on function public.supplies_split(date) to authenticated;

create or replace function public.supplies_detail_for_book(p_payer text, p_book text, p_from date, p_to date) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'month', g::date,
           'purchases', coalesce((select jsonb_agg(jsonb_build_object('bought_on', p.bought_on, 'shop', p.shop, 'amount', p.amount,
                                   'payer', p.payer, 'book', p.book, 'note', p.name, 'po_number', p.po_number) order by p.bought_on, p.created_at)
                                   from supplies_buys(g::date) p), '[]'),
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

-- ============================================================================================================
-- D. Tambah belanja → a small stock PO; change or take it back
-- ============================================================================================================
-- The PT · book that pays (an active company paying suppliers directly), in its own spelling
create or replace function public.supplies_resolve_book(p_payer text, p_book text, out payer text, out book text)
language plpgsql stable security definer set search_path = public as $$
begin
  if nullif(btrim(p_book), '') is null then raise exception 'Choose the book that paid'; end if;
  select company_payer(c), company_book(c) into payer, book
    from customers c
   where c.paid_direct and c.active and payer_key(company_payer(c)) = payer_key(p_payer) and payer_key(company_book(c)) = payer_key(p_book)
   order by c.created_at, c.id limit 1;
  if payer is null then raise exception 'Unknown PT "%": pick the PT and book from the list', p_payer; end if;
end $$;
revoke execute on function public.supplies_resolve_book(text, text) from public, anon, authenticated;

drop function if exists public.supplies_check_input(date, uuid, numeric);
create or replace function public.supplies_check_input(p_bought_on date, p_supplier uuid, p_amount numeric, p_keep_supplier uuid default null) returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is not null and not has_permission('pay_supplier_bills') then raise exception 'Not allowed'; end if;
  if p_bought_on is null then raise exception 'Enter the date'; end if;
  if p_bought_on < supplies_from() then
    raise exception 'Shop supplies are entered from %; earlier purchases were settled outside the app', to_char(supplies_from(), 'DD/MM/YYYY');
  end if;
  if p_bought_on > local_date() then raise exception 'The date can''t be in the future'; end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount) then raise exception 'Enter the amount paid (whole rupiah)'; end if;
  -- the supplier a purchase already has may since be inactive: changing only the amount still works (review)
  if not exists (select 1 from suppliers where id = p_supplier and type = 'internal' and (active or id = p_keep_supplier)) then
    raise exception 'Choose the supplier from the list (a toko that isn''t one: Retail Shop)';
  end if;
end $$;
revoke execute on function public.supplies_check_input(date, uuid, numeric, uuid) from public, anon, authenticated;

-- The amount is what the receipt says (PPN included, as paid): one line, not taxed separately.
-- p_fronted_by: who paid the toko first (talangan, Denny 1 Dec: "the driver usually front the money"); the PT then
-- pays him back, so Tagihan PT lists it as owed to him, not to the supplier
drop function if exists public.supplies_add(date, uuid, text, text, numeric, text, text);
create or replace function public.supplies_add(p_bought_on date, p_supplier uuid, p_payer text, p_book text, p_amount numeric,
                                               p_name text default null, p_invoice_no text default null, p_fronted_by text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare b record; v_po uuid; v_line uuid;
begin
  perform supplies_check_input(p_bought_on, p_supplier, p_amount);
  select * into b from supplies_resolve_book(p_payer, p_book);
  perform supplies_check_months(array[p_bought_on]);
  insert into purchase_orders (supplier_id, status, ordered_at, paid_by_name, paid_by_book, tax_rate, supplies_quick, notes,
                               talangan_name, talangan_nota)
  values (p_supplier, 'ordered', now(), b.payer, b.book, 0, true, 'Bahan bengkel (dibagi)',
          nullif(left(btrim(p_fronted_by), 120), ''), case when nullif(btrim(p_fronted_by), '') is not null then nullif(left(btrim(p_invoice_no), 80), '') end)
  returning id into v_po;
  insert into purchase_order_items (po_id, name, qty_ordered, cost, taxable, supplies)
  values (v_po, coalesce(nullif(left(btrim(p_name), 200), ''), 'Bahan bengkel'), 1, round(p_amount), false, true)
  returning id into v_line;
  update purchase_order_items set qty_delivered = 1, delivered_at = p_bought_on, invoice_date = p_bought_on,
         supplier_invoice_no = nullif(left(btrim(p_invoice_no), 100), '')
   where id = v_line;
  return v_po;
end $$;
revoke execute on function public.supplies_add(date, uuid, text, text, numeric, text, text, text) from public, anon;
grant execute on function public.supplies_add(date, uuid, text, text, numeric, text, text, text) to authenticated;

create or replace function public.supplies_quick_line(p_po uuid) returns purchase_order_items
language plpgsql stable security definer set search_path = public as $$
declare l purchase_order_items;
begin
  if not exists (select 1 from purchase_orders where id = p_po and supplies_quick and status <> 'cancelled') then
    raise exception 'Only a purchase added with "Tambah belanja" can be changed here; change other POs on the PO page';
  end if;
  select * into l from purchase_order_items where po_id = p_po and supplies order by created_at limit 1;
  if (select count(*) from purchase_order_items where po_id = p_po) <> 1 or l.id is null or l.qty_paid > 0
     or po_qty_returned(l.id) > 0 then
    raise exception 'This PO has been changed on the PO page; change it there';
  end if;
  return l;
end $$;
revoke execute on function public.supplies_quick_line(uuid) from public, anon, authenticated;

drop function if exists public.supplies_edit(uuid, date, uuid, text, text, numeric, text, text);
create or replace function public.supplies_edit(p_po uuid, p_bought_on date, p_supplier uuid, p_payer text, p_book text, p_amount numeric,
                                                p_name text default null, p_invoice_no text default null, p_fronted_by text default null)
returns void language plpgsql security definer set search_path = public as $$
declare l purchase_order_items; b record; po purchase_orders;
begin
  -- rows first, then the months (the same order as the triggers: no deadlock)
  select * into po from purchase_orders where id = p_po for update;
  perform supplies_check_input(p_bought_on, p_supplier, p_amount, po.supplier_id);
  select * into l from supplies_quick_line(p_po);
  -- an unchanged PT · book is kept as it is (it may since be renamed or inactive)
  if same_book(p_payer, p_book, po.paid_by_name, po.paid_by_book) then
    select po.paid_by_name as payer, po.paid_by_book as book into b;
  else
    select * into b from supplies_resolve_book(p_payer, p_book);
  end if;
  -- both months (old and new), in order, before anything changes
  perform supplies_check_months(array[l.delivered_at, p_bought_on]);
  -- the supplier of a received PO can't change (guard_po_row): take the delivery off for a moment
  update purchase_order_items set qty_delivered = 0 where id = l.id;
  update purchase_orders set supplier_id = p_supplier, paid_by_name = b.payer, paid_by_book = b.book,
         talangan_name = nullif(left(btrim(p_fronted_by), 120), ''),
         talangan_nota = case when nullif(btrim(p_fronted_by), '') is not null then nullif(left(btrim(p_invoice_no), 80), '') end
   where id = p_po;
  update purchase_order_items set name = coalesce(nullif(left(btrim(p_name), 200), ''), 'Bahan bengkel'), cost = round(p_amount),
         qty_delivered = 1, delivered_at = p_bought_on, invoice_date = p_bought_on,
         supplier_invoice_no = nullif(left(btrim(p_invoice_no), 100), '')
   where id = l.id;
end $$;
revoke execute on function public.supplies_edit(uuid, date, uuid, text, text, numeric, text, text, text) from public, anon;
grant execute on function public.supplies_edit(uuid, date, uuid, text, text, numeric, text, text, text) to authenticated;

-- Take a purchase back: the PO is cancelled (kept, with its number), so the PT doesn't owe the supplier for it
create or replace function public.supplies_remove(p_po uuid) returns void
language plpgsql security definer set search_path = public as $$
declare l purchase_order_items;
begin
  if auth.uid() is not null and not has_permission('pay_supplier_bills') then raise exception 'Not allowed'; end if;
  perform 1 from purchase_orders where id = p_po for update;
  select * into l from supplies_quick_line(p_po);
  perform supplies_check_months(array[l.delivered_at]);
  -- a 152 purchase moved onto this PO goes with it
  perform set_config('axle.supplies_move', '1', true);
  delete from supplies_purchases where po_item_id = l.id;
  perform set_config('axle.supplies_move', '', true);
  update purchase_order_items set qty_delivered = 0, delivered_at = null, qty_cancelled = qty_ordered where id = l.id;
end $$;
revoke execute on function public.supplies_remove(uuid) from public, anon;
grant execute on function public.supplies_remove(uuid) to authenticated;

-- ============================================================================================================
-- E. Moving a 152 purchase onto a PO (one-off data step, Owner/Admin; dry run first)
-- ============================================================================================================
-- p_po null: a new small PO to p_supplier (default Retail Shop), like "Tambah belanja".
-- p_po given: a line on that PO (a stock PO paid by the same PT · book, e.g. PO 900005 for the grease of faktur 0687);
-- the line's price before PPN is worked out from the purchase and the PO's PPN rate and must give the same amount.
drop function if exists public.supplies_move_to_po(uuid, uuid, uuid, text, text);
create or replace function public.supplies_move_to_po(p_purchase uuid, p_po uuid default null, p_supplier uuid default null,
                                                      p_name text default null, p_invoice_no text default null, p_qty numeric default 1)
returns uuid language plpgsql security definer set search_path = public as $$
declare p supplies_purchases; po purchase_orders; v_line uuid; v_cost numeric; v_tax boolean; v_amount numeric; v_po uuid := p_po;
        v_before jsonb; v_after jsonb; v_sup uuid;
begin
  if auth.uid() is not null and not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can do this'; end if;
  select * into p from supplies_purchases where id = p_purchase for update;
  if not found then raise exception 'Purchase not found'; end if;
  if p.po_item_id is not null then raise exception 'This purchase is already on a PO'; end if;
  if p_qty is null or p_qty <= 0 or p_qty <> round(p_qty) then raise exception 'Enter a whole quantity'; end if;
  if v_po is not null then select * into po from purchase_orders where id = v_po for update; end if;   -- rows, then months
  perform supplies_check_months(array[p.bought_on]);
  -- each book's purchases that month, before: must be the same after (PPN rounding included)
  select jsonb_object_agg(k, a) into v_before from (select payer_key(b.payer) || '|' || payer_key(b.book) as k, sum(b.amount) as a
    from supplies_buys(p.bought_on) b group by 1) x;
  if v_po is null then
    v_sup := coalesce(p_supplier, supplies_retail_shop());
    if v_sup is null then raise exception 'No active supplier "Retail Shop"'; end if;
    insert into purchase_orders (supplier_id, status, ordered_at, paid_by_name, paid_by_book, tax_rate, supplies_quick, notes)
    values (v_sup, 'ordered', p.created_at, p.payer, p.book, 0, true, 'Bahan bengkel (dibagi)')
    returning id into v_po;
    v_cost := round(p.amount / p_qty); v_tax := false;
  else
    if po.id is null or po.ro_id is not null or not same_book(po.paid_by_name, po.paid_by_book, p.payer, p.book) then
      raise exception 'PO % isn''t a stock PO paid by % · %', po.po_number, p.payer, p.book;
    end if;
    v_tax := coalesce(po.tax_rate, 0) > 0;
    v_cost := round(case when v_tax then p.amount / (1 + po.tax_rate / 100) else p.amount end / p_qty);
  end if;
  insert into purchase_order_items (po_id, name, qty_ordered, cost, taxable, supplies, created_at)
  values (v_po, coalesce(nullif(left(btrim(p_name), 200), ''), nullif(left(btrim(p.note), 200), ''), nullif(left(btrim(p.shop), 200), ''), 'Bahan bengkel'),
          p_qty, v_cost, v_tax, true, p.created_at)
  returning id into v_line;
  update purchase_order_items set qty_delivered = p_qty, delivered_at = p.bought_on, invoice_date = p.bought_on,
         supplier_invoice_no = coalesce(nullif(left(btrim(p_invoice_no), 100), ''),
                                        (select i.supplier_invoice_no from purchase_order_items i where i.po_id = v_po and i.id <> v_line
                                          and i.supplier_invoice_no is not null and i.delivered_at = p.bought_on order by i.created_at limit 1))
   where id = v_line;
  perform set_config('axle.supplies_move', '1', true);
  update supplies_purchases set po_item_id = v_line where id = p.id;
  perform set_config('axle.supplies_move', '', true);
  select jsonb_object_agg(k, a) into v_after from (select payer_key(b.payer) || '|' || payer_key(b.book) as k, sum(b.amount) as a
    from supplies_buys(p.bought_on) b group by 1) x;
  if v_after is distinct from v_before then
    select b.amount into v_amount from supplies_buys(p.bought_on) b where b.line_id = v_line;
    raise exception 'On the PO this comes to Rp % (with PPN rounding), not Rp % as recorded: not moved', v_amount, p.amount;
  end if;
  return v_line;
end $$;
revoke execute on function public.supplies_move_to_po(uuid, uuid, uuid, text, text, numeric) from public, anon;
grant execute on function public.supplies_move_to_po(uuid, uuid, uuid, text, text, numeric) to authenticated;

-- ============================================================================================================
-- F. Patches: Tagihan PT says which lines are shop supplies (each checks it isn't already applied; CRLF on live)
-- ============================================================================================================
do $p$
declare v_def text; v_new text;
begin
  v_def := replace(pg_get_functiondef('public.pt_supplier_bills(date)'::regprocedure), chr(13), '');
  if v_def not like '%pi.supplies%' then
    v_new := replace(v_def, $a$pi.id as line_id, pi.name, pi.line_type,$a$, $a$pi.id as line_id, pi.supplies, pi.name, pi.line_type,$a$);
    if v_new = v_def then raise exception '154: pt_supplier_bills did not patch'; end if;
    execute v_new;
  end if;
end $p$;
