-- 156: Tagihan PT faster (Denny, 11 Dec; from a review in another session). Same results, less work:
--  1. A company's cleaned-up PT and display names are stored (generated columns), so canon_payer compares stored text
--     instead of cleaning every company's name on every call. canon_payer is used by every bill, statement and drum
--     screen, so they all get faster.
--  2. po_line_book works out the invoice's PT · book once (it asked ro_payer_book up to four times), and Tagihan PT
--     asks it once per PO instead of twice per line.
--  3. Tagihan PT's drum oil: what each book still owes on a drum is added up once per drum (litres, shortfall share,
--     payments), not again for every row.
-- Database only, no app change. Runs after 155; runs twice cleanly.
-- Undo: the 155 definitions of the three functions, then drop the two columns (drop column payer_key_c, display_key_c);
-- the payer_key grant and the activity-log skip can stay.

-- ---------- 1. stored keys
-- payer_key is IMMUTABLE. If its body is ever changed, the stored keys go stale silently: in that migration drop and
-- re-add these two columns (not "update customers set ...", which would touch every company's updated_at, log and
-- supplies triggers).
alter table public.customers add column if not exists payer_key_c text
  generated always as (payer_key(coalesce(nullif(btrim(payer_name), ''), display_name))) stored;
alter table public.customers add column if not exists display_key_c text
  generated always as (payer_key(display_name)) stored;
grant select (payer_key_c, display_key_c) on public.customers to authenticated;   -- (customers is read column by column)
create index if not exists customers_payer_key_c on public.customers (payer_key_c);
-- whoever saves a company computes its keys: signed-in users need payer_key (a plain text function; 132 closed
-- function grants by default). Without this, saving or creating a company in the app fails.
grant execute on function public.payer_key(text) to authenticated;

-- the activity log doesn't record the keys (they follow the names, which it already records)
do $do$
declare v_def text; v_new text;
begin
  v_def := replace(pg_get_functiondef('public.log_activity()'::regprocedure), chr(13), '');
  if v_def not like '%''payer_key_c''%' then
    v_new := replace(v_def, $a$'labor_waived','settled_direct'];$a$, $b$'labor_waived','settled_direct','payer_key_c','display_key_c'];$b$);
    if v_new = v_def then raise exception '156: log_activity did not patch'; end if;
    execute v_new;
  end if;
end $do$;

-- the spelling of a PT as its companies write it (same choice as before: a company whose own name is the PT first,
-- then the oldest)
create or replace function public.canon_payer(p text) returns text
language sql stable security definer set search_path = public as $$
  select case when z.k is null then null else coalesce(
    (select coalesce(nullif(btrim(c.payer_name), ''), c.display_name) from customers c
      where c.payer_key_c = z.k
      order by c.display_key_c = z.k desc, c.created_at, c.id limit 1),
    regexp_replace(btrim(p), '\s+', ' ', 'g')) end
    from (select payer_key(p) as k) z
$$;

-- ---------- 2. the PT · book a PO's lines are billed to: the invoice's book asked once
create or replace function public.po_line_book(p_po uuid, out payer text, out book text) returns record
language sql stable security definer set search_path = public as $$
  -- (an invoice billed to the shop with a PO the PT still pays: the company's PT, else that PO is on no bill; 151)
  select case when po.ro_id is not null and r.order_status = 'invoice' and rb.payer is not null then rb.payer
              when po.ro_id is not null then canon_payer(coalesce(nullif(btrim(rc.payer_name), ''), rc.display_name))
              else canon_payer(po.paid_by_name) end,
         case when po.ro_id is not null and r.order_status = 'invoice' and rb.payer is not null then rb.book
              when po.ro_id is not null then regexp_replace(btrim(coalesce(nullif(btrim(rc.book_name), ''), rc.display_name)), '\s+', ' ', 'g')
              else po.paid_by_book end
    from purchase_orders po left join repair_orders r on r.id = po.ro_id left join customers rc on rc.id = r.customer_id
    left join lateral (select x.payer, x.book from ro_payer_book(r.id) x where r.order_status = 'invoice') rb on true
   where po.id = p_po
$$;

-- ---------- 3. Tagihan PT
create or replace function public.pt_supplier_bills(p_month date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m0 date := date_trunc('month', coalesce(p_month, local_date()))::date; m1 date; v_ids uuid[];
begin
  if auth.uid() is not null and not (has_permission('view_costs') or has_permission('pay_supplier_bills')) then raise exception 'Not allowed'; end if;
  m1 := (m0 + interval '1 month')::date;
  select array_agg(pi.id) into v_ids
    from purchase_order_items pi join purchase_orders po on po.id = pi.po_id
   where (po.paid_by_pt or po.paid_by_name is not null) and pi.qty_delivered - po_qty_returned(pi.id) > 0
     and pi.delivered_at >= m0 and pi.delivered_at < m1;
  return jsonb_build_object('month', m0, 'supplies', supplies_pt_rows(m0),   -- 152 supplies
    'lines', coalesce((
      with a as (select * from po_amounts('delivered', coalesce(v_ids, '{}'))),
      b as (select p.po_id, x.payer, x.book from (select distinct a.po_id from a) p cross join lateral po_line_book(p.po_id) x)   -- 156: once per PO
      select jsonb_agg(to_jsonb(x) - 'entered' order by x.payer, x.book, x.supplier, x.delivered_at, x.po_number, x.entered, x.line_id) from (   -- 156: ties in entry order
      select b.payer,   -- 151 bills: the invoice's book
             b.book,
             s.name as supplier, po.id as po_id, po.po_number, r.id as ro_id, r.job_number, c.display_name as company, v.plate,
             pi.id as line_id, pi.supplies, pi.name, pi.line_type, pi.delivered_at, pi.supplier_invoice_no,
             a.qty, pi.cost, a.base, a.tax, a.amount,
             pi.created_at as entered,   -- (sort only, not sent)
             case when po.talangan_name is not null then jsonb_build_object('name', po.talangan_name, 'phone', po.talangan_phone,
                    'nota', po.talangan_nota, 'reimbursed_on', po.reimbursed_on, 'method', po.reimbursed_method,
                    'reference', po.reimbursed_reference) end as talangan
        from a
        join purchase_order_items pi on pi.id = a.line_id join purchase_orders po on po.id = pi.po_id
        join b on b.po_id = po.id
        left join suppliers s on s.id = po.supplier_id
        left join repair_orders r on r.id = po.ro_id left join customers c on c.id = r.customer_id left join vehicles v on v.id = r.vehicle_id) x), '[]'),
    'drum_oil', coalesce((
      with rws as (
        select pb.payer, pb.book, d.id as drum_id, ci.name as oil, ci.unit, canon_payer(d.paid_by_name) as drum_payer, d.paid_by_book as drum_book,
               r.id as ro_id, r.invoice_no, r.job_number, (r.invoiced_at at time zone shop_tz())::date as day, v.plate, c.display_name as company,
               u.litres, d.cost_per_l, d.cost_estimated as estimated, round(u.litres * d.cost_per_l) as amount, false as short
          from drum_use u join repair_orders r on r.id = u.ro_id join oil_drums d on d.id = u.drum_id
          join customers c on c.id = r.customer_id left join vehicles v on v.id = r.vehicle_id
          left join catalog_items ci on ci.id = d.catalog_item_id
          cross join lateral ro_payer_book(r.id) pb
         where r.order_status = 'invoice' and pb.payer is not null
           and (r.invoiced_at at time zone shop_tz())::date >= m0 and (r.invoiced_at at time zone shop_tz())::date < m1
           and drum_owes(d.paid_by_name, d.paid_by_book, pb.payer, pb.book)
        union all   -- 155 short: each book's share of the shortfall of a drum closed in the month
        select s.payer, s.book, d.id, ci.name, ci.unit, canon_payer(d.paid_by_name), d.paid_by_book,
               null::uuid, null::text, null::bigint, d.emptied_on, null::text, null::text,
               s.short_litres, d.cost_per_l, d.cost_estimated, round(s.short_litres * d.cost_per_l), true
          from oil_drums d left join catalog_items ci on ci.id = d.catalog_item_id cross join lateral drum_shares(d.id) s
         where d.emptied_on >= m0 and d.emptied_on < m1 and s.payer is not null and s.short_litres > 0
           and drum_owes(d.paid_by_name, d.paid_by_book, s.payer, s.book)),
      -- 156: what each book took from each of these drums, its shortfall share and what it paid, added up once
      dr as (select distinct drum_id from rws),
      used as (
        select x.drum_id, payer_key(x.payer) as pk, payer_key(x.book) as bk, sum(x.litres) as litres from (
          select u.drum_id, pb.payer, pb.book, u.litres from drum_use u join repair_orders r on r.id = u.ro_id
            cross join lateral ro_payer_book(r.id) pb
           where u.drum_id in (select drum_id from dr) and r.order_status = 'invoice'
          union all
          select u.drum_id, o.payer, o.book, u.litres from drum_use u join oil_preapp o on o.id = u.preapp_id
           where u.drum_id in (select drum_id from dr)) x
         group by 1, 2, 3),
      sh as (
        select dr.drum_id, payer_key(s.payer) as pk, payer_key(s.book) as bk, sum(s.short_litres) as litres
          from dr cross join lateral drum_shares(dr.drum_id) s group by 1, 2, 3),
      paid as (
        select p.drum_id, payer_key(p.payer) as pk, payer_key(p.book) as bk, sum(p.amount) as amount
          from drum_debt_payments p where p.drum_id in (select drum_id from dr) group by 1, 2, 3)
      select jsonb_agg(y order by y.payer, y.book, y.drum_payer, y.drum_book, y.day, y.invoice_no, y.oil, y.drum_id, y.short, y.litres) from (   -- 156: ties in a fixed order
        select w.payer, w.book, w.drum_id, w.oil, w.unit, w.drum_payer, w.drum_book, w.ro_id, w.invoice_no, w.job_number, w.day,
               w.plate, w.company, w.litres, w.cost_per_l, w.estimated, w.amount,
               greatest(round((coalesce(t.litres, 0) + coalesce(h.litres, 0)) * w.cost_per_l) - coalesce(q.amount, 0), 0) as drum_open,
               w.short
          from rws w
          left join used t on t.drum_id = w.drum_id and t.pk is not distinct from payer_key(w.payer) and t.bk is not distinct from payer_key(w.book)
          left join sh h on h.drum_id = w.drum_id and h.pk is not distinct from payer_key(w.payer) and h.bk is not distinct from payer_key(w.book)
          left join paid q on q.drum_id = w.drum_id and q.pk is not distinct from payer_key(w.payer) and q.bk is not distinct from payer_key(w.book)) y), '[]'));
end $$;
revoke execute on function public.pt_supplier_bills(date) from public, anon;
grant execute on function public.pt_supplier_bills(date) to authenticated;
