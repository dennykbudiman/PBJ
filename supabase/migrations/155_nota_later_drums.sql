-- 155: "Nota menyusul" (item 63), drums made when the oil is received and closed with their difference (item 65),
-- one drum printed as the bill (item 66). Denny, 2–10 Dec 2026. Runs after 154b; runs twice cleanly.
--
-- 63  Parts picked up before the toko gives its nota: the advisor receives on the pickup day with a photo of the PO
--     stamped/signed by the toko or the surat jalan ("bukti", a po_notas row of kind 'proof'); the receive waits for
--     its nota ("Nota menyusul"), which is attached later from the PO's Berkas. A list shows the receives still
--     waiting; one still without its nota after N days (nota_settings.later_days, 7) — or whose nota came after N
--     days — counts as an error of that receive in the advisor's incentive.
-- 65  Receiving a bulk oil (litres) on a stock PO paid by a PT can make the drum(s) in the same call, linked to the PO
--     line, and close the drum that ran out. "Tutup drum": the drum's size against the litres counted; overuse stays
--     on that drum (it never spills into a newer drum while an older one is open), "Sesuaikan isi" sets the size to
--     what it gave; a shortfall is shared by the books that used the drum, by their share of its use, at the drum's
--     price (short_split, on by default). Tolerance ±% (shop_settings.drum_tolerance_pct, 5) only flags.
--     "PO oli tanpa drum": received oil lines with no drum ("Tidak perlu drum" hides one).
-- 66  The per-drum print is the bill (app); Tagihan bulanan bills a closed drum's shortfall too.
-- No drum rebuild here: drum use moves to the new rule only when a drum of that oil is added or edited.

-- ============================================================================================================
-- A. Settings and columns
-- ============================================================================================================
alter table public.nota_settings add column if not exists later_days int not null default 7;
do $$ begin
  alter table public.nota_settings add constraint nota_settings_later_days check (later_days between 1 and 60);
exception when duplicate_object then null; end $$;

alter table public.shop_settings add column if not exists drum_tolerance_pct numeric not null default 5;
do $$ begin
  alter table public.shop_settings add constraint shop_settings_drum_tolerance check (drum_tolerance_pct between 0 and 50);
exception when duplicate_object then null; end $$;
grant update (drum_tolerance_pct) on public.shop_settings to authenticated;   -- the shop_settings row policy still decides who
grant select (drum_tolerance_pct) on public.shop_settings to authenticated;   -- shop_settings is read column by column since 151b

-- a nota row is the supplier's nota, or the proof of a pickup without one (PO stamped by the toko, surat jalan)
alter table public.po_notas add column if not exists kind text not null default 'nota';
do $$ begin
  alter table public.po_notas add constraint po_notas_kind check (kind in ('nota', 'proof'));
exception when duplicate_object then null; end $$;

alter table public.po_receives add column if not exists nota_later boolean not null default false;
alter table public.po_receives add column if not exists proof_nota_id uuid references public.po_notas(id) on delete set null;
alter table public.po_receives add column if not exists nota_attached_at timestamptz;
create index if not exists po_receives_waiting on public.po_receives (received_at) where nota_later and nota_id is null;

-- drums: closed with their difference
alter table public.oil_drums add column if not exists nominal_litres numeric(10,2);           -- the size before "Sesuaikan isi"
alter table public.oil_drums add column if not exists short_split boolean not null default true;
alter table public.oil_drums add column if not exists closed_at timestamptz;
alter table public.oil_drums add column if not exists closed_by uuid references public.profiles(id) on delete set null;
alter table public.oil_drums add column if not exists close_note text;
do $$ begin
  alter table public.oil_drums add constraint oil_drums_close_note_len check (char_length(close_note) <= 300);
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.oil_drums add constraint oil_drums_nominal check (nominal_litres is null or nominal_litres > 0);
exception when duplicate_object then null; end $$;
grant select (nominal_litres, short_split, closed_at, closed_by, close_note) on public.oil_drums to authenticated;
grant update (short_split) on public.oil_drums to authenticated;

-- an oil PO line that needs no drum (a top-up poured into a drum already in the app, or bought before the app)
alter table public.purchase_order_items add column if not exists no_drum boolean not null default false;
grant select (no_drum) on public.purchase_order_items to authenticated;

-- ============================================================================================================
-- B. Nota settings
-- ============================================================================================================
create or replace function public.nota_save_settings(p jsonb) returns void
language plpgsql volatile security definer set search_path = public as $$
declare s nota_settings%rowtype;
begin
  if not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can do this'; end if;
  select * into s from nota_settings for update;
  s.required := coalesce((p->>'required')::boolean, s.required);
  s.read_on := coalesce((p->>'read_on')::boolean, s.read_on);
  s.model := coalesce(p->>'model', s.model);
  s.monthly_cap_idr := coalesce((p->>'monthly_cap_idr')::numeric, s.monthly_cap_idr);
  s.idr_per_usd := coalesce((p->>'idr_per_usd')::numeric, s.idr_per_usd);
  s.later_days := coalesce((p->>'later_days')::int, s.later_days);
  if s.model not in ('claude-haiku-5-5', 'claude-sonnet-5-5', 'claude-opus-5-5') then raise exception 'Unknown model'; end if;
  if s.monthly_cap_idr not between 0 and 100000000 then raise exception 'The monthly cap must be 0 to 100.000.000'; end if;
  if s.idr_per_usd not between 1000 and 100000 then raise exception 'The dollar rate must be 1.000 to 100.000'; end if;
  if s.later_days not between 1 and 60 then raise exception 'Nota menyusul: 1 to 60 days'; end if;
  update nota_settings set required = s.required, read_on = s.read_on, model = s.model, monthly_cap_idr = s.monthly_cap_idr,
         idr_per_usd = s.idr_per_usd, later_days = s.later_days, updated_at = now(), updated_by = auth.uid()
   where id;
end $$;
revoke execute on function public.nota_save_settings(jsonb) from public, anon;
grant execute on function public.nota_save_settings(jsonb) to authenticated;

-- ============================================================================================================
-- C. Drums: which drum oil comes from (no spill into a newer drum), shortfall shares, closing a drum
-- ============================================================================================================
-- 155: on a day some drum of the oil is open, a drum that closes that day is filled first up to what it still holds;
-- everything else goes to the OLDEST drum still open after that day, however much it already gave: overuse stays on
-- the drum it was poured from, and a newer drum only takes oil once the older one is closed (Denny, 8 Dec: "over use
-- of oil shouldnt transfer to new drum"). A day no drum covers: oldest drum with oil left, else the last (as before).
create or replace function public.drum_pick_known(p_item uuid, p_day date, p_need numeric, p_known_by timestamptz,
                                                  out drum_id uuid, out litres numeric)
returns setof record language plpgsql stable security definer set search_path = public as $$
declare d record; v_need numeric := p_need; v_take numeric; v_left numeric; v_last uuid; v_keep uuid;
begin
  -- (p_known_by: only drums already in the app then; an invoice of a shop-billed job keeps the drums it was made with)
  if exists (select 1 from oil_drums od where od.catalog_item_id = p_item and od.opened_on <= p_day
               and (od.emptied_on is null or od.emptied_on >= p_day) and (p_known_by is null or od.created_at <= p_known_by)) then
    for d in select od.id, od.litres - coalesce((select sum(u.litres) from drum_use u where u.drum_id = od.id), 0) as left_l
               from oil_drums od
              where od.catalog_item_id = p_item and od.opened_on <= p_day and od.emptied_on = p_day
                and (p_known_by is null or od.created_at <= p_known_by)
              order by od.opened_on, od.created_at, od.id loop
      v_last := d.id;
      exit when v_need <= 0;
      v_left := greatest(d.left_l, 0);
      if v_left > 0 then
        v_take := least(v_need, v_left);
        drum_id := d.id; litres := v_take; return next;
        v_need := v_need - v_take;
      end if;
    end loop;
    select od.id into v_keep from oil_drums od
     where od.catalog_item_id = p_item and od.opened_on <= p_day and (od.emptied_on is null or od.emptied_on > p_day)
       and (p_known_by is null or od.created_at <= p_known_by)
     order by od.opened_on, od.created_at, od.id limit 1;
    if v_need > 0 then
      drum_id := coalesce(v_keep, v_last); litres := v_need; return next;
    end if;
    return;
  end if;
  for d in select od.id, od.litres - coalesce((select sum(u.litres) from drum_use u where u.drum_id = od.id), 0) as left_l
             from oil_drums od where od.catalog_item_id = p_item and (p_known_by is null or od.created_at <= p_known_by)
            order by od.opened_on, od.created_at, od.id loop
    v_last := d.id;
    exit when v_need <= 0;
    v_left := greatest(d.left_l, 0);
    if v_left > 0 then
      v_take := least(v_need, v_left);
      drum_id := d.id; litres := v_take; return next;
      v_need := v_need - v_take;
    end if;
  end loop;
  if v_need > 0 and v_last is not null then
    drum_id := v_last; litres := v_need; return next;
  end if;
end $$;
revoke execute on function public.drum_pick_known(uuid, date, numeric, timestamptz) from public, anon, authenticated;

-- pre-app oil (drum_take_preapp) and invoices (drum_take, through drum_pick_known) follow the same rule (review)
create or replace function public.drum_pick(p_item uuid, p_day date, p_need numeric, out drum_id uuid, out litres numeric)
returns setof record language sql stable security definer set search_path = public as $$
  select * from drum_pick_known(p_item, p_day, p_need, null)
$$;
revoke execute on function public.drum_pick(uuid, date, numeric) from public, anon, authenticated;

-- who used a drum (per PT · book; the shop as one, payer null) and each one's share of a closed drum's shortfall
create or replace function public.drum_shares(p_drum uuid)
returns table (payer text, book text, litres numeric, short_litres numeric)
language sql stable security definer set search_path = public as $$
  with d as (select * from oil_drums where id = p_drum),
  u as (
    select pb.payer, case when pb.payer is null then null else pb.book end as book, u.litres
      from drum_use u join repair_orders r on r.id = u.ro_id cross join lateral ro_payer_book(r.id) pb
     where u.drum_id = p_drum and r.order_status = 'invoice'
    union all
    select o.payer, case when o.payer is null then null else o.book end, u.litres
      from drum_use u join oil_preapp o on o.id = u.preapp_id where u.drum_id = p_drum),
  g as (select payer_key(u.payer) as pk, payer_key(u.book) as bk, min(u.payer) as payer, min(u.book) as book, sum(u.litres) as litres
          from u group by 1, 2),
  t as (select coalesce(sum(g.litres), 0) as used from g)
  select g.payer, g.book, g.litres,
         case when d.emptied_on is not null and d.short_split and t.used > 0 and d.litres > t.used
              then round((d.litres - t.used) * g.litres / t.used, 2) else 0 end
    from g cross join t cross join d
$$;
revoke execute on function public.drum_shares(uuid) from public, anon, authenticated;

create or replace function public.drum_short_litres(p_drum uuid, p_payer text, p_book text) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(s.short_litres), 0) from drum_shares(p_drum) s
   where payer_key(s.payer) is not distinct from payer_key(p_payer)
     and (p_payer is null or payer_key(s.book) is not distinct from payer_key(p_book))
$$;
revoke execute on function public.drum_short_litres(uuid, text, text) from public, anon, authenticated;

-- litres a PT · book took from a drum (invoices and pre-app) plus its share of a closed drum's shortfall
create or replace function public.drum_book_litres(p_drum uuid, p_payer text, p_book text) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(x.litres), 0) + drum_short_litres(p_drum, p_payer, p_book) from (
    select u.litres, pb.payer, pb.book from drum_use u join repair_orders r on r.id = u.ro_id cross join lateral ro_payer_book(r.id) pb
     where u.drum_id = p_drum and r.order_status = 'invoice'
    union all
    select u.litres, o.payer, o.book from drum_use u join oil_preapp o on o.id = u.preapp_id
     where u.drum_id = p_drum) x
  where payer_key(x.payer) is not distinct from payer_key(p_payer) and payer_key(x.book) is not distinct from payer_key(p_book)
$$;
revoke execute on function public.drum_book_litres(uuid, text, text) from public, anon, authenticated;

-- Tandai lunas never more than is still open: the shortfall share counts too
create or replace function public.drum_book_open(p_drum uuid, p_payer text, p_book text) returns numeric
language sql stable security definer set search_path = public as $$
  select greatest(round(case when p_payer is null then
                          coalesce((select sum(u.litres) from drum_use u join repair_orders r on r.id = u.ro_id cross join lateral ro_payer_book(r.id) pb
                                     where u.drum_id = d.id and r.order_status = 'invoice' and pb.payer is null), 0)
                          + coalesce((select sum(u.litres) from drum_use u join oil_preapp o on o.id = u.preapp_id
                                       where u.drum_id = d.id and o.payer is null), 0)
                          + drum_short_litres(d.id, null, null)
                        else drum_book_litres(d.id, p_payer, p_book) end * d.cost_per_l)
                  - coalesce((select sum(p.amount) from drum_debt_payments p where p.drum_id = d.id
                                and payer_key(p.payer) is not distinct from payer_key(p_payer)
                                and payer_key(p.book) is not distinct from payer_key(p_book)), 0), 0)
    from oil_drums d where d.id = p_drum
$$;
revoke execute on function public.drum_book_open(uuid, text, text) from public, anon, authenticated;

-- the difference of a drum: size against litres counted
create or replace function public.drum_diff(p_drum uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select case when auth.uid() is null or is_staff() then jsonb_build_object('litres', d.litres, 'nominal', coalesce(d.nominal_litres, d.litres), 'used', x.used,
           'diff', x.used - coalesce(d.nominal_litres, d.litres),
           'pct', case when coalesce(d.nominal_litres, d.litres) > 0
                       then round((x.used - coalesce(d.nominal_litres, d.litres)) * 100 / coalesce(d.nominal_litres, d.litres), 1) end,
           'within', abs(x.used - coalesce(d.nominal_litres, d.litres))
                     <= coalesce(d.nominal_litres, d.litres) * coalesce((select drum_tolerance_pct from shop_settings limit 1), 5) / 100,
           'tolerance', coalesce((select drum_tolerance_pct from shop_settings limit 1), 5),
           'short', case when d.emptied_on is not null and d.short_split then greatest(d.litres - x.used, 0) else 0 end) end
    from oil_drums d cross join lateral (select coalesce(sum(u.litres), 0) as used from drum_use u where u.drum_id = d.id) x
   where d.id = p_drum
$$;
revoke execute on function public.drum_diff(uuid) from public, anon;
grant execute on function public.drum_diff(uuid) to authenticated;

-- "Tutup drum": habis on a day; overuse kept on it (optionally its size set to what it gave), a shortfall shared or not
do $do$
declare v_def text;
begin
  v_def := replace(pg_get_functiondef('public.check_oil_drum'::regproc), E'\r', '');
  if v_def not like '%155 guard%' then
    v_def := replace(v_def,
      $a$(new.litres, new.cost_per_l, new.opened_on, new.emptied_on, new.paid_by_name, new.paid_by_book)
           is distinct from (old.litres, old.cost_per_l, old.opened_on, old.emptied_on, old.paid_by_name, old.paid_by_book)$a$,
      $b$(new.litres, new.cost_per_l, new.opened_on, new.emptied_on, new.paid_by_name, new.paid_by_book, new.short_split)   -- 155 guard
           is distinct from (old.litres, old.cost_per_l, old.opened_on, old.emptied_on, old.paid_by_name, old.paid_by_book, old.short_split)$b$);
    if v_def not like '%155 guard%' then raise exception '155: check_oil_drum did not patch'; end if;
    execute v_def;
  end if;
end $do$;

create or replace function public.drum_close(p_drum uuid, p_day date, p_adjust boolean default false, p_split boolean default true,
                                             p_note text default null) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare d oil_drums%rowtype; v_used numeric;
begin
  if auth.uid() is not null and not has_permission('manage_inventory') then raise exception 'Not allowed'; end if;
  select * into d from oil_drums where id = p_drum for update;
  if not found then raise exception 'Drum not found'; end if;
  if d.emptied_on is not null then raise exception 'The drum is closed already: open it again first'; end if;
  if p_day is null or p_day < d.opened_on or p_day > local_date() then raise exception 'The day the drum ran out is between its opening day and today'; end if;
  update oil_drums set emptied_on = p_day, short_split = coalesce(p_split, true), closed_at = now(), closed_by = auth.uid(),
         close_note = nullif(left(btrim(coalesce(p_note, '')), 300), '')
   where id = p_drum;                                   -- (the drum use is worked out again by the trigger)
  select coalesce(sum(litres), 0) into v_used from drum_use where drum_id = p_drum;
  if coalesce(p_adjust, false) and v_used > coalesce(d.nominal_litres, d.litres) then
    update oil_drums set nominal_litres = coalesce(nominal_litres, litres), litres = v_used where id = p_drum;
  end if;
  return drum_diff(p_drum);
end $$;
revoke execute on function public.drum_close(uuid, date, boolean, boolean, text) from public, anon;
grant execute on function public.drum_close(uuid, date, boolean, boolean, text) to authenticated;

-- open a closed drum again (closed by mistake): its size back as bought
create or replace function public.drum_reopen(p_drum uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  if auth.uid() is not null and not has_permission('manage_inventory') then raise exception 'Not allowed'; end if;
  update oil_drums set emptied_on = null, closed_at = null, closed_by = null, close_note = null, short_split = true,
         litres = coalesce(nominal_litres, litres), nominal_litres = null
   where id = p_drum and emptied_on is not null;
  if not found then raise exception 'Drum not found'; end if;
end $$;
revoke execute on function public.drum_reopen(uuid) from public, anon;
grant execute on function public.drum_reopen(uuid) to authenticated;

-- ---------- the Drum page: each drum's difference, close details and its PO
do $do$
declare v_def text;
begin
  v_def := replace(pg_get_functiondef('public.drum_report'::regproc), E'\r', '');   -- (staging keeps CRLF line endings)
  if v_def not like '%155 close%' then
    v_def := replace(v_def,
      $a$'po_item_id', dr.po_item_id, 'note', dr.note,$a$,
      $b$'po_item_id', dr.po_item_id, 'note', dr.note,
             'diff', drum_diff(dr.id), 'nominal_litres', dr.nominal_litres, 'short_split', dr.short_split,   -- 155 close
             'closed_at', dr.closed_at, 'close_note', dr.close_note, 'closed_by', (select name from profiles where id = dr.closed_by),
             'po_id', (select i.po_id from purchase_order_items i where i.id = dr.po_item_id),
             'po_number', (select po.po_number from purchase_order_items i join purchase_orders po on po.id = i.po_id where i.id = dr.po_item_id),$b$);
    if v_def not like '%155 close%' then raise exception '155: drum_report did not patch'; end if;
    execute v_def;
  end if;
end $do$;

-- ---------- drum statements: each book's share of a closed drum's shortfall is owed like its oil
create or replace function public.drum_statement(p_from date default null, p_to date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare out jsonb;
begin
  if auth.uid() is not null and not (is_staff() and (has_permission('view_costs') or has_permission('pay_supplier_bills'))) then
    raise exception 'Not allowed';
  end if;
  with u as (
    select u.drum_id, u.ro_id, u.litres, r.invoice_no, r.job_number, (r.invoiced_at at time zone shop_tz())::date as day,
           v.plate, c.display_name as company, pb.payer, pb.book, false as preapp, null::int as km
      from drum_use u join repair_orders r on r.id = u.ro_id join customers c on c.id = r.customer_id
      left join vehicles v on v.id = r.vehicle_id
      cross join lateral ro_payer_book(r.id) pb
     where r.order_status = 'invoice'
    union all
    select u.drum_id, null::uuid, u.litres, null::text, null::bigint, o.done_on,
           v.plate, c.display_name, o.payer, o.book, true, o.km
      from drum_use u join oil_preapp o on o.id = u.preapp_id join customers c on c.id = o.customer_id
      left join vehicles v on v.id = o.vehicle_id),
  deb as (
    select u.drum_id, payer_key(u.payer) as pk, case when u.payer is null then null else payer_key(u.book) end as bk,
           min(u.payer) as payer, case when min(u.payer) is null then null else min(u.book) end as book,
           sum(u.litres) as litres_all,
           coalesce(sum(u.litres) filter (where u.preapp), 0) as old_litres,
           jsonb_agg(jsonb_build_object('ro_id', u.ro_id, 'invoice_no', u.invoice_no, 'job_number', u.job_number, 'day', u.day,
                                        'plate', u.plate, 'company', u.company, 'litres', u.litres, 'preapp', u.preapp, 'km', u.km)
                     order by u.day, u.preapp desc, u.invoice_no, u.plate) filter (where (p_from is null or u.day >= p_from) and (p_to is null or u.day <= p_to)) as lines,
           coalesce(sum(u.litres) filter (where (p_from is null or u.day >= p_from) and (p_to is null or u.day <= p_to)), 0) as litres
      from u group by 1, 2, 3),
  deb2 as (
    select x.*, drum_short_litres(x.drum_id, x.payer, x.book) as short_litres from deb x)
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', d.id, 'catalog_item_id', d.catalog_item_id, 'oil', ci.name, 'unit', ci.unit,
           'payer', canon_payer(d.paid_by_name), 'book', d.paid_by_book, 'litres', d.litres, 'cost_per_l', d.cost_per_l,
           'estimated', d.cost_estimated, 'opened_on', d.opened_on, 'note', d.note, 'emptied_on', d.emptied_on,
           'nominal_litres', d.nominal_litres, 'short_split', d.short_split, 'close_note', d.close_note,
           'po_number', (select po.po_number from purchase_order_items i join purchase_orders po on po.id = i.po_id where i.id = d.po_item_id),
           'diff', drum_diff(d.id),
           'used', coalesce((select sum(x.litres_all) from deb x where x.drum_id = d.id), 0),
           'left', d.litres - coalesce((select sum(x.litres_all) from deb x where x.drum_id = d.id), 0),
           'debtors', coalesce((select jsonb_agg(jsonb_build_object(
                 'payer', x.payer, 'book', x.book, 'owes', drum_owes(d.paid_by_name, d.paid_by_book, x.payer, x.book),
                 'litres', x.litres, 'amount', round(x.litres * d.cost_per_l),
                 'litres_all', x.litres_all, 'owed_all', round((x.litres_all + x.short_litres) * d.cost_per_l),
                 -- 155: its share of the drum's shortfall (closed drum), billed with the drum
                 'short_litres', x.short_litres, 'short_amount', round(x.short_litres * d.cost_per_l),
                 'short_in_period', d.emptied_on is not null and (p_from is null or d.emptied_on >= p_from) and (p_to is null or d.emptied_on <= p_to),
                 'paid', coalesce(pp.paid, 0),
                 'open', case when drum_owes(d.paid_by_name, d.paid_by_book, x.payer, x.book)
                              then greatest(round((x.litres_all + x.short_litres) * d.cost_per_l) - coalesce(pp.paid, 0), 0) else 0 end,
                 -- old oil (before the app): its own one-time bill; payments cover the oldest oil first
                 'old_litres', x.old_litres, 'old_amount', round(x.old_litres * d.cost_per_l),
                 'old_paid', least(coalesce(pp.paid, 0), round(x.old_litres * d.cost_per_l)),
                 'old_open', case when drum_owes(d.paid_by_name, d.paid_by_book, x.payer, x.book)
                                  then greatest(round(x.old_litres * d.cost_per_l) - coalesce(pp.paid, 0), 0) else 0 end,
                 'lines', coalesce((select jsonb_agg(l || jsonb_build_object('amount', round((l->>'litres')::numeric * d.cost_per_l)))
                                      from jsonb_array_elements(coalesce(x.lines, '[]')) l), '[]'),
                 'payments', coalesce(pp.list, '[]'))
               order by drum_owes(d.paid_by_name, d.paid_by_book, x.payer, x.book) desc, x.payer nulls last, x.book)
             from deb2 x
             left join lateral (
               select sum(p.amount) as paid,
                      jsonb_agg(jsonb_build_object('id', p.id, 'amount', p.amount, 'paid_on', p.paid_on, 'method', p.method,
                                                   'reference', p.reference, 'by', (select name from profiles where id = p.recorded_by))
                                order by p.paid_on, p.created_at) as list
                 from drum_debt_payments p
                where p.drum_id = d.id and payer_key(p.payer) is not distinct from x.pk
                  and payer_key(p.book) is not distinct from x.bk) pp on true
            where x.drum_id = d.id), '[]'))
         order by ci.name, d.opened_on, d.created_at), '[]')
    into out
    from oil_drums d join catalog_items ci on ci.id = d.catalog_item_id;
  return jsonb_build_object('from', p_from, 'to', p_to, 'drums', out);
end $$;
revoke execute on function public.drum_statement(date, date) from public, anon;
grant execute on function public.drum_statement(date, date) to authenticated;

-- ---------- Tagihan bulanan: a closed drum's shortfall share, in the period the drum was closed (both drum modes)
do $do$
declare v_def text; v_new text;
begin
  v_def := replace(pg_get_functiondef('public.book_statement(text, text, date, date, text)'::regprocedure), chr(13), '');
  if v_def not like '%155 short%' then
    v_new := replace(v_def,
      $a$round(u.litres * d.cost_per_l) as amount, d.cost_estimated as estimated, pb.payer is null as shop$a$,
      $b$round(u.litres * d.cost_per_l) as amount, d.cost_estimated as estimated, pb.payer is null as shop, false as short$b$);
    v_new := replace(v_new,
      $a$between p_from and p_to end) y), '[]'),$a$,
      $b$between p_from and p_to end
        union all   -- 155 short: each book's share of the shortfall of a drum closed in the period
        select case when same_book(canon_payer(d.paid_by_name), d.paid_by_book, p_payer, p_book) then 'owed' else 'owes' end,
               d.id, ci.name, canon_payer(d.paid_by_name), d.paid_by_book, d.opened_on, d.emptied_on, s.payer, s.book,
               null::text, null::bigint, d.emptied_on, null::text, s.short_litres, d.cost_per_l,
               round(s.short_litres * d.cost_per_l), d.cost_estimated, s.payer is null, true
          from oil_drums d left join catalog_items ci on ci.id = d.catalog_item_id cross join lateral drum_shares(d.id) s
         where d.emptied_on between p_from and p_to and s.short_litres > 0
           and drum_owes(d.paid_by_name, d.paid_by_book, s.payer, s.book)
           and (same_book(s.payer, s.book, p_payer, p_book) or same_book(canon_payer(d.paid_by_name), d.paid_by_book, p_payer, p_book))) y), '[]'),$b$);
    if v_new = v_def or v_new not like '%155 short%' or v_new not like '%false as short%' then raise exception '155: book_statement did not patch'; end if;
    execute v_new;
  end if;
end $do$;

-- ---------- Tagihan PT (pt_supplier_bills): the same shortfall rows, in the month the drum was closed
do $do$
declare v_def text; v_new text;
begin
  v_def := replace(pg_get_functiondef('public.pt_supplier_bills(date)'::regprocedure), chr(13), '');
  if v_def not like '%155 short%' then
    v_new := replace(v_def,
      $a$payer_key(p.book) is not distinct from payer_key(pb.book)), 0), 0) as drum_open$a$,
      $b$payer_key(p.book) is not distinct from payer_key(pb.book)), 0), 0) as drum_open, false as short$b$);
    v_new := replace(v_new,
      $a$and drum_owes(d.paid_by_name, d.paid_by_book, pb.payer, pb.book)) y), '[]'));$a$,
      $b$and drum_owes(d.paid_by_name, d.paid_by_book, pb.payer, pb.book)
      union all   -- 155 short: each book's share of the shortfall of a drum closed in the month
      select s.payer, s.book, d.id, ci.name, ci.unit, canon_payer(d.paid_by_name), d.paid_by_book,
             null::uuid, null::text, null::bigint, d.emptied_on, null::text, null::text,
             s.short_litres, d.cost_per_l, d.cost_estimated, round(s.short_litres * d.cost_per_l),
             greatest(round(drum_book_litres(d.id, s.payer, s.book) * d.cost_per_l)
                      - coalesce((select sum(p.amount) from drum_debt_payments p where p.drum_id = d.id
                                    and payer_key(p.payer) is not distinct from payer_key(s.payer)
                                    and payer_key(p.book) is not distinct from payer_key(s.book)), 0), 0), true
        from oil_drums d left join catalog_items ci on ci.id = d.catalog_item_id cross join lateral drum_shares(d.id) s
       where d.emptied_on >= m0 and d.emptied_on < m1 and s.payer is not null and s.short_litres > 0
         and drum_owes(d.paid_by_name, d.paid_by_book, s.payer, s.book)) y), '[]'));$b$);
    if v_new = v_def or v_new not like '%155 short%' or v_new not like '%false as short%' then raise exception '155: pt_supplier_bills did not patch'; end if;
    execute v_new;
  end if;
end $do$;

-- ---------- "PO oli tanpa drum": received oil (litres) on a stock PO with no drum made from it
create or replace function public.po_oil_no_drum() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is not null and not (is_staff() and (has_permission('manage_inventory') or has_permission('view_costs') or has_permission('pay_supplier_bills'))) then
    raise exception 'Not allowed';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
           'line_id', i.id, 'po_id', po.id, 'po_number', po.po_number, 'supplier', s.name, 'catalog_item_id', i.catalog_item_id,
           'oil', ci.name, 'unit', ci.unit, 'name', i.name, 'qty', i.qty_delivered - po_qty_returned(i.id), 'delivered_at', i.delivered_at,
           'payer', canon_payer(po.paid_by_name), 'book', po.paid_by_book,
           'cost_per_l', case when auth.uid() is null or has_permission('view_costs') or has_permission('pay_supplier_bills')
                              then round(i.cost * (1 + case when i.taxable then po.tax_rate else 0 end / 100)) end,
           'invoice_no', i.supplier_invoice_no) order by i.delivered_at, po.po_number)
      from purchase_order_items i join purchase_orders po on po.id = i.po_id join catalog_items ci on ci.id = i.catalog_item_id
      left join suppliers s on s.id = po.supplier_id
     where po.ro_id is null and po.status <> 'cancelled' and not i.no_drum and not i.supplies and i.line_type = 'part'
       and i.qty_delivered - po_qty_returned(i.id) > 0 and ci.track_inventory
       and (lower(coalesce(ci.unit, '')) in ('l', 'liter', 'litre', 'ltr') or exists (select 1 from oil_drums od where od.catalog_item_id = ci.id))
       and not exists (select 1 from oil_drums od where od.po_item_id = i.id)), '[]');
end $$;
revoke execute on function public.po_oil_no_drum() from public, anon;
grant execute on function public.po_oil_no_drum() to authenticated;

create or replace function public.po_line_no_drum(p_line uuid, p_on boolean) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  if not has_permission('manage_inventory') then raise exception 'Not allowed'; end if;
  update purchase_order_items set no_drum = coalesce(p_on, false) where id = p_line;
  if not found then raise exception 'PO line not found'; end if;
end $$;
revoke execute on function public.po_line_no_drum(uuid, boolean) from public, anon;
grant execute on function public.po_line_no_drum(uuid, boolean) to authenticated;

-- "Buat drum" for a login that doesn't see costs: the drum from a received PO line, at the line's price (with PPN),
-- owned by the PT paying the PO, in use from the day it was received (review)
create or replace function public.drum_from_po_line(p_line uuid) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare l purchase_order_items%rowtype; po purchase_orders%rowtype; v_qty numeric; v_id uuid;
begin
  if not (is_staff() and has_permission('manage_inventory')) then raise exception 'Not allowed'; end if;
  select * into l from purchase_order_items where id = p_line for update;
  if not found then raise exception 'PO line not found'; end if;
  select * into po from purchase_orders where id = l.po_id;
  if po.ro_id is not null or l.supplies or l.catalog_item_id is null then raise exception 'Drums come from bulk oil on a stock PO'; end if;
  if po.paid_by_name is null then raise exception 'DRUM_NEEDS_PAYER'; end if;
  if exists (select 1 from oil_drums where po_item_id = l.id) then raise exception 'This PO line has its drum already'; end if;
  v_qty := l.qty_delivered - po_qty_returned(l.id);
  if v_qty <= 0 then raise exception 'A drum is made from a line received now'; end if;
  insert into oil_drums (catalog_item_id, litres, cost_per_l, paid_by_name, paid_by_book, opened_on, po_item_id, note)
  values (l.catalog_item_id, v_qty, round(l.cost * (1 + case when l.taxable then po.tax_rate else 0 end / 100)), po.paid_by_name, po.paid_by_book,
          coalesce(l.delivered_at, local_date()), l.id,
          left(concat_ws(' · ', 'PO ' || po.po_number, (select name from suppliers where id = po.supplier_id),
                         case when l.supplier_invoice_no is not null then 'faktur ' || l.supplier_invoice_no end), 500))
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function public.drum_from_po_line(uuid) from public, anon;
grant execute on function public.drum_from_po_line(uuid) to authenticated;

-- ---------- the receive window: which lines can become a drum, its price and owner, the drums of that oil still open
create or replace function public.po_drum_info(p_po uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare po purchase_orders%rowtype; v_money boolean := has_permission('view_costs') or has_permission('pay_supplier_bills');
begin
  if not (is_staff() and has_permission('manage_inventory')) then raise exception 'Not allowed'; end if;
  select * into po from purchase_orders where id = p_po;
  if not found then raise exception 'PO not found'; end if;
  return jsonb_build_object('payer', canon_payer(po.paid_by_name), 'book', po.paid_by_book, 'stock_po', po.ro_id is null,
    'lines', coalesce((select jsonb_agg(jsonb_build_object(
        'line_id', i.id, 'catalog_item_id', i.catalog_item_id, 'oil', ci.name, 'unit', ci.unit, 'no_drum', i.no_drum,
        'cost_per_l', case when v_money then round(i.cost * (1 + case when i.taxable then po.tax_rate else 0 end / 100)) end,
        'drums', (select coalesce(jsonb_agg(jsonb_build_object('id', od.id, 'litres', od.litres, 'opened_on', od.opened_on) order by od.opened_on, od.created_at), '[]')
                    from oil_drums od join purchase_order_items i2 on i2.id = od.po_item_id
                   where i2.po_id = p_po and i2.catalog_item_id = i.catalog_item_id and od.emptied_on is null),
        'open_drums', (select coalesce(jsonb_agg(jsonb_build_object('id', od.id, 'payer', canon_payer(od.paid_by_name), 'book', od.paid_by_book,
                                 'opened_on', od.opened_on, 'diff', drum_diff(od.id)) order by od.opened_on), '[]')
                         from oil_drums od where od.catalog_item_id = i.catalog_item_id and od.emptied_on is null
                           and not exists (select 1 from purchase_order_items i3 where i3.id = od.po_item_id and i3.po_id = p_po))))
      from purchase_order_items i join catalog_items ci on ci.id = i.catalog_item_id
     where i.po_id = p_po and po.ro_id is null and not i.supplies and i.line_type = 'part' and ci.track_inventory
       and (lower(coalesce(ci.unit, '')) in ('l', 'liter', 'litre', 'ltr') or exists (select 1 from oil_drums od where od.catalog_item_id = ci.id))), '[]'));
end $$;
revoke execute on function public.po_drum_info(uuid) from public, anon;
grant execute on function public.po_drum_info(uuid) to authenticated;

-- ============================================================================================================
-- D. Receiving: "Nota menyusul" (63) and drums made from the oil received (65)
-- ============================================================================================================
-- one function (the old 10-argument call of the app still matches: the two new arguments have defaults)
drop function if exists public.po_receive_lines(uuid, jsonb, date, text, date, date, uuid, numeric, text, boolean);
create or replace function public.po_receive_lines(p_po uuid, p_lines jsonb, p_delivered date, p_invoice_no text default null,
                                                   p_invoice_date date default null, p_due date default null, p_nota uuid default null,
                                                   p_amount numeric default null, p_override text default null,
                                                   p_advisor_fault boolean default false, p_nota_later boolean default false,
                                                   p_drums jsonb default null) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare po purchase_orders%rowtype; n po_notas%rowtype; x jsonb; l purchase_order_items%rowtype; v_line uuid; v_q numeric;
        v_done jsonb := '[]'; v_rcv uuid := gen_random_uuid(); v_reason text := nullif(btrim(p_override), ''); v_errors jsonb := '[]';
        v_req boolean := coalesce((select required from nota_settings), false); v_warn jsonb; v_later boolean := coalesce(p_nota_later, false);
        dr jsonb; v_cnt int; v_open date; v_qty numeric; v_price numeric; v_made int := 0; c jsonb; od oil_drums%rowtype;
        v_got uuid; v_seen uuid[] := '{}'; v_each numeric;
begin
  if not has_permission('manage_inventory') then raise exception 'Not allowed'; end if;
  select * into po from purchase_orders where id = p_po for update;
  if not found then raise exception 'PO not found'; end if;
  if po.status in ('draft', 'cancelled') then raise exception 'Only a PO that was sent can be received'; end if;
  -- a reason without a photo: only Pemilik/Admin, whatever the setting (review)
  if v_reason is not null and not is_owner_or_admin() then
    raise exception 'Only the Owner or an Admin can receive without a nota photo';
  end if;
  if jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then raise exception 'Enter the quantity received'; end if;
  if p_delivered is null then raise exception 'Enter the date'; end if;
  if p_delivered > local_date() then raise exception 'The date can''t be in the future'; end if;
  if v_later then
    -- 63: picked up before the toko gave its nota: a photo of the stamped PO or the surat jalan, the nota comes later
    if v_reason is not null then raise exception 'Nota menyusul needs no reason'; end if;
    if p_nota is null then raise exception 'PROOF_REQUIRED'; end if;
    select * into n from po_notas where id = p_nota for update;
    if not found or n.supplier_id <> po.supplier_id or n.status <> 'draft' or n.created_by is distinct from auth.uid() then raise exception 'Not allowed'; end if;
    if not exists (select 1 from po_nota_pages where nota_id = p_nota) then raise exception 'PROOF_REQUIRED'; end if;
  elsif p_nota is not null then
    select * into n from po_notas where id = p_nota for update;
    if not found then raise exception 'Nota not found'; end if;
    if n.supplier_id <> po.supplier_id then raise exception 'This nota is from another supplier'; end if;
    if n.kind <> 'nota' then raise exception 'Nota not found'; end if;
    if n.status = 'draft' and n.created_by is distinct from auth.uid() then raise exception 'Not allowed'; end if;
    if n.status = 'final' and (not nota_can_see(n.id) or n.finalized_at < now() - interval '45 days') then raise exception 'Not allowed'; end if;
    if not exists (select 1 from po_nota_pages where nota_id = p_nota) then raise exception 'NOTA_REQUIRED'; end if;
    v_reason := null;
  elsif v_req then
    if v_reason is null then raise exception 'NOTA_REQUIRED'; end if;
    if not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can receive without a nota photo'; end if;
    if char_length(v_reason) < 5 then raise exception 'Write why there is no nota photo'; end if;
  end if;
  v_warn := case when p_nota is not null and not v_later and n.status = 'draft' then nota_warnings(p_nota, p_lines, p_invoice_no, p_amount) end;

  perform set_config('axle.nota_ok', '1', true);
  for x in select * from jsonb_array_elements(p_lines) loop
    v_q := (x->>'qty')::numeric;
    if v_q is null or v_q <= 0 then continue; end if;
    select * into l from purchase_order_items where id = (x->>'id')::uuid for update;
    if not found or l.po_id <> p_po then raise exception 'PO line not found'; end if;
    if x ? 'expect' and l.qty_delivered is distinct from (x->>'expect')::numeric then
      raise exception 'This PO line was changed by someone else (now % received); reload and try again', trim(to_char(l.qty_delivered, 'FM999G999G990D99'), '.,');
    end if;
    if v_q > l.qty_ordered - l.qty_cancelled - l.qty_delivered then raise exception 'More than is still to come for "%"', l.name; end if;
    v_line := deliver_po_item(l.id, v_q, p_delivered, p_invoice_no, p_invoice_date, p_due);
    v_done := v_done || jsonb_build_object('id', v_line, 'qty', v_q, 'asked', l.id);
    if p_nota is not null and not v_later then
      insert into po_nota_lines (nota_id, po_item_id, qty) values (p_nota, v_line, v_q)
      on conflict (nota_id, po_item_id) do update set qty = po_nota_lines.qty + excluded.qty;
    end if;
    -- delivered for a job but not on the job (no job line): an error of the receive (part 1)
    if po.ro_id is not null and l.line_type = 'part' and l.ro_service_item_id is null then
      v_errors := v_errors || jsonb_build_object('code', 'not_on_job', 'what', l.name);
    end if;
  end loop;
  perform set_config('axle.nota_ok', '', true);
  if jsonb_array_length(v_done) = 0 then raise exception 'Enter the quantity received'; end if;

  if v_later then
    update po_notas set status = 'final', kind = 'proof', nota_date = p_delivered, finalized_by = auth.uid(), finalized_at = now()
     where id = p_nota;
    update nota_tokens set closed_at = now() where nota_id = p_nota and closed_at is null;
  elsif p_nota is not null and n.status = 'draft' then
    update po_notas set status = 'final', nota_no = coalesce(nullif(left(btrim(p_invoice_no), 100), ''), nota_no),
           nota_date = coalesce(p_invoice_date, nota_date, p_delivered), amount = coalesce(round(p_amount), amount),
           warnings = coalesce(v_warn, '[]'), finalized_by = auth.uid(), finalized_at = now()
     where id = p_nota;
    update nota_tokens set closed_at = now() where nota_id = p_nota and closed_at is null;
  end if;
  insert into po_receives (id, po_id, nota_id, override_reason, advisor_fault, delivered_on, lines, received_by, nota_later, proof_nota_id)
  values (v_rcv, p_po, case when v_later then null else p_nota end, left(v_reason, 300), v_reason is not null and coalesce(p_advisor_fault, false),
          p_delivered, v_done, auth.uid(), v_later, case when v_later then p_nota end);
  if v_reason is not null and coalesce(p_advisor_fault, false) then
    v_errors := v_errors || jsonb_build_object('code', 'no_nota');
  end if;
  -- received by Pemilik/Admin without a nota as the advisor's mistake: the document counts for the job's advisor
  -- (else whoever made the PO), not for the person who received it
  insert into incentive_docs (kind, po_id, ro_id, receive_id, issued_by, month, issued_on, errors)
  values ('po_receive', p_po, po.ro_id, v_rcv,
          case when v_reason is not null and coalesce(p_advisor_fault, false)
               then coalesce((select service_advisor_id from repair_orders where id = po.ro_id), po.created_by, auth.uid())
               else auth.uid() end,
          incentive_month_of(now()), local_date(), v_errors)
  on conflict (po_id, issued_by, issued_on) where kind = 'po_receive'
  do update set errors = incentive_docs.errors || excluded.errors;
  -- a PO that went out without "sent" being recorded (made as ordered): its PO document now (review)
  if not po.supplies_quick and not exists (select 1 from incentive_docs where po_id = p_po and kind = 'po_order') then
    insert into incentive_docs (kind, po_id, ro_id, issued_by, month, errors)
    values ('po_order', p_po, po.ro_id, coalesce(po.created_by, auth.uid()), incentive_month_of(coalesce(po.ordered_at, now())), incentive_po_errors(p_po))
    on conflict (po_id) where kind = 'po_order' do nothing;
  end if;

  -- 65: drums from the oil received now, and the drums of that oil that ran out
  if jsonb_typeof(p_drums) = 'array' then
    for dr in select * from jsonb_array_elements(p_drums) loop
      v_qty := null; v_got := null;
      select (e->>'qty')::numeric, (e->>'id')::uuid into v_qty, v_got from jsonb_array_elements(v_done) e
       where (e->>'asked')::uuid = (dr->>'line')::uuid or (e->>'id')::uuid = (dr->>'line')::uuid limit 1;
      if v_qty is null then raise exception 'A drum is made from a line received now'; end if;
      if v_got = any(v_seen) then raise exception 'One drum entry per line'; end if;
      v_seen := v_seen || v_got;
      select * into l from purchase_order_items where id = v_got;   -- the line that took this delivery
      if po.ro_id is not null or l.supplies then raise exception 'Drums come from bulk oil on a stock PO'; end if;
      if nullif(dr->>'add_to', '') is not null then
        -- the rest of a delivery: into the drum made from an earlier delivery of this oil on this PO, still open
        update oil_drums dd set litres = dd.litres + v_qty, nominal_litres = case when dd.nominal_litres is not null then dd.nominal_litres + v_qty end
         where dd.id = (dr->>'add_to')::uuid and dd.emptied_on is null and dd.catalog_item_id = l.catalog_item_id
           and exists (select 1 from purchase_order_items i2 where i2.id = dd.po_item_id and i2.po_id = p_po);
        if not found then raise exception 'That drum is not from this PO line'; end if;
        -- a line of its own (another faktur or month) with no drum of its own: its oil is in that drum
        if not exists (select 1 from oil_drums where po_item_id = l.id) then
          update purchase_order_items set no_drum = true where id = l.id;
        end if;
        continue;
      end if;
      if po.paid_by_name is null then raise exception 'DRUM_NEEDS_PAYER'; end if;
      v_cnt := coalesce((dr->>'count')::int, 1);
      if v_cnt not between 1 and 10 then raise exception 'One to ten drums per line'; end if;
      v_open := coalesce(nullif(dr->>'opened_on', '')::date, p_delivered);
      if v_open > local_date() then raise exception 'The drum can''t be opened in the future'; end if;
      -- the drum(s) that ran out: habis on the new drum's opening day
      for c in select * from jsonb_array_elements(coalesce(dr->'close', '[]')) loop
        select * into od from oil_drums where id = (c->>'drum')::uuid;
        if not found or od.catalog_item_id <> l.catalog_item_id or od.emptied_on is not null then raise exception 'Drum to close not found'; end if;
        if od.opened_on > v_open then raise exception 'The drum to close was opened after the new one'; end if;
        perform drum_close(od.id, v_open, coalesce((c->>'adjust')::boolean, false), coalesce((c->>'split')::boolean, true),
                           'Habis saat drum baru dari PO ' || po.po_number || ' dibuka');
      end loop;
      v_price := round(l.cost * (1 + case when l.taxable then po.tax_rate else 0 end / 100));
      v_each := round(v_qty / v_cnt, 2);
      for i in 1..v_cnt loop
        insert into oil_drums (catalog_item_id, litres, cost_per_l, paid_by_name, paid_by_book, opened_on, po_item_id, note, created_at)
        values (l.catalog_item_id, case when i = v_cnt then v_qty - v_each * (v_cnt - 1) else v_each end, v_price, po.paid_by_name, po.paid_by_book, v_open, l.id,
                left(concat_ws(' · ', 'PO ' || po.po_number, (select name from suppliers where id = po.supplier_id),
                               case when nullif(btrim(p_invoice_no), '') is not null then 'faktur ' || btrim(p_invoice_no) end,
                               case when v_cnt > 1 then 'drum ' || i || ' dari ' || v_cnt end), 500),
                clock_timestamp());   -- drum 1 before drum 2 on the Drum page
        v_made := v_made + 1;
      end loop;
    end loop;
  end if;
  return jsonb_build_object('receive_id', v_rcv, 'lines', jsonb_array_length(v_done), 'warnings', coalesce(v_warn, '[]'), 'drums', v_made);
end $$;
revoke execute on function public.po_receive_lines(uuid, jsonb, date, text, date, date, uuid, numeric, text, boolean, boolean, jsonb) from public, anon;
grant execute on function public.po_receive_lines(uuid, jsonb, date, text, date, date, uuid, numeric, text, boolean, boolean, jsonb) to authenticated;

-- the nota of a receive made with "Nota menyusul" (or without a photo) added later from the PO's Berkas
create or replace function public.nota_attach_receive(p_receive uuid, p_nota uuid, p_nota_no text default null, p_nota_date date default null,
                                                      p_amount numeric default null) returns void
language plpgsql volatile security definer set search_path = public as $$
declare r po_receives%rowtype; n po_notas%rowtype; x jsonb;
begin
  if not has_permission('manage_inventory') then raise exception 'Not allowed'; end if;
  select * into r from po_receives where id = p_receive for update;
  if not found or r.nota_id is not null then raise exception 'This receive already has its nota'; end if;
  select * into n from po_notas where id = p_nota for update;
  if not found or n.kind <> 'nota' or n.supplier_id <> (select supplier_id from purchase_orders where id = r.po_id) then raise exception 'Nota not found'; end if;
  if n.status = 'draft' and n.created_by is distinct from auth.uid() then raise exception 'Not allowed'; end if;
  if n.status = 'final' and (not nota_can_see(n.id) or n.finalized_at < now() - interval '45 days') then raise exception 'Not allowed'; end if;
  if not exists (select 1 from po_nota_pages where nota_id = p_nota) then raise exception 'NOTA_REQUIRED'; end if;
  for x in select * from jsonb_array_elements(r.lines) loop
    insert into po_nota_lines (nota_id, po_item_id, qty) values (p_nota, (x->>'id')::uuid, (x->>'qty')::numeric)
    on conflict (nota_id, po_item_id) do update set qty = po_nota_lines.qty + excluded.qty;
  end loop;
  if n.status = 'draft' then
    update po_notas set status = 'final', nota_no = coalesce(nullif(left(btrim(p_nota_no), 100), ''), nota_no),
           nota_date = coalesce(p_nota_date, nota_date, r.delivered_on), amount = coalesce(round(p_amount), amount),
           finalized_by = auth.uid(), finalized_at = now()
     where id = p_nota;
    update nota_tokens set closed_at = now() where nota_id = p_nota and closed_at is null;
  end if;
  update po_receives set nota_id = p_nota, nota_attached_at = now() where id = p_receive;
end $$;
revoke execute on function public.nota_attach_receive(uuid, uuid, text, date, numeric) from public, anon;
grant execute on function public.nota_attach_receive(uuid, uuid, text, date, numeric) to authenticated;

-- notas already confirmed for a supplier lately (proof photos are not notas)
create or replace function public.nota_recent(p_supplier uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'nota_no', n.nota_no, 'nota_date', n.nota_date, 'amount', n.amount,
           'pages', (select count(*) from po_nota_pages g where g.nota_id = n.id),
           'first_page', (select g.path from po_nota_pages g where g.nota_id = n.id order by g.created_at limit 1),
           'pos', (select jsonb_agg(distinct po.po_number) from po_nota_lines l join purchase_order_items i on i.id = l.po_item_id
                     join purchase_orders po on po.id = i.po_id where l.nota_id = n.id)) order by n.finalized_at desc), '[]')
    from (select * from po_notas where supplier_id = p_supplier and status = 'final' and kind = 'nota' and finalized_at > now() - interval '45 days'
           and nota_can_see(id) order by finalized_at desc limit 10) n
$$;
revoke execute on function public.nota_recent(uuid) from public, anon;
grant execute on function public.nota_recent(uuid) to authenticated;

-- the PO's Berkas: its notas, receives still waiting for theirs (with the proof photo), receives without a photo
create or replace function public.po_berkas(p_po uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_money boolean := has_permission('view_costs') or has_permission('pay_supplier_bills'); v_days int := coalesce((select later_days from nota_settings), 7);
begin
  if not is_staff() or not (has_permission('manage_inventory') or v_money) then raise exception 'Not allowed'; end if;
  return jsonb_build_object(
    'later_days', v_days,
    'notas', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'nota_no', n.nota_no, 'nota_date', n.nota_date,
               'amount', case when v_money then n.amount end, 'warnings', case when v_money then n.warnings end,
               'check_status', n.check_status, 'finalized_at', n.finalized_at,
               'by', (select name from profiles where id = n.finalized_by),
               'pages', case when nota_can_see(n.id) then (select jsonb_agg(jsonb_build_object('id', g.id, 'path', g.path, 'mime', g.mime) order by g.created_at)
                                                            from po_nota_pages g where g.nota_id = n.id) end,
               'other_pos', (select jsonb_agg(distinct po.po_number) from po_nota_lines l2 join purchase_order_items i2 on i2.id = l2.po_item_id
                               join purchase_orders po on po.id = i2.po_id where l2.nota_id = n.id and po.id <> p_po))
             order by n.finalized_at)
        from po_notas n where n.status = 'final' and n.kind = 'nota' and exists (select 1 from po_nota_lines l join purchase_order_items i on i.id = l.po_item_id
                                                             where l.nota_id = n.id and i.po_id = p_po)), '[]'),
    'missing', coalesce((select jsonb_agg(jsonb_build_object('receive_id', r.id, 'delivered_on', r.delivered_on, 'reason', r.override_reason,
               'advisor_fault', r.advisor_fault, 'by', (select name from profiles where id = r.received_by), 'lines', jsonb_array_length(r.lines),
               'nota_later', r.nota_later, 'days', local_date() - (r.received_at at time zone shop_tz())::date,
               'late', r.nota_later and local_date() - (r.received_at at time zone shop_tz())::date > v_days,
               'proof', case when r.proof_nota_id is not null and nota_can_see(r.proof_nota_id)
                             then (select jsonb_agg(jsonb_build_object('id', g.id, 'path', g.path, 'mime', g.mime) order by g.created_at)
                                     from po_nota_pages g where g.nota_id = r.proof_nota_id) end)
             order by r.received_at)
        from po_receives r where r.po_id = p_po and r.nota_id is null and (r.override_reason is not null or r.nota_later)), '[]'),
    -- receives that waited for their nota: the proof photo stays with the PO
    'proofs', coalesce((select jsonb_agg(jsonb_build_object('receive_id', r.id, 'delivered_on', r.delivered_on, 'attached_at', r.nota_attached_at,
               'late', r.nota_attached_at is not null and (r.nota_attached_at at time zone shop_tz())::date - (r.received_at at time zone shop_tz())::date > v_days,
               'pages', case when nota_can_see(r.proof_nota_id) then (select jsonb_agg(jsonb_build_object('id', g.id, 'path', g.path, 'mime', g.mime) order by g.created_at)
                                                                       from po_nota_pages g where g.nota_id = r.proof_nota_id) end)
             order by r.received_at)
        from po_receives r where r.po_id = p_po and r.nota_id is not null and r.proof_nota_id is not null), '[]'));
end $$;
revoke execute on function public.po_berkas(uuid) from public, anon;
grant execute on function public.po_berkas(uuid) to authenticated;

-- Tagihan PT → Cocokkan nota: notas only (not proof photos); receives still waiting for their nota are missing too
create or replace function public.pt_notas(p_month date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m0 date := date_trunc('month', coalesce(p_month, local_date()))::date; m1 date;
begin
  if not (has_permission('view_costs') or has_permission('pay_supplier_bills')) then raise exception 'Not allowed'; end if;
  m1 := (m0 + interval '1 month')::date;
  return jsonb_build_object('month', m0,
    'notas', coalesce((select jsonb_agg(x order by x.supplier, x.nota_date, x.nota_no) from (
       select n.id, s.name as supplier, n.supplier_id, n.nota_no, n.nota_date, n.amount, n.check_status, n.check_note, n.warnings,
              (select name from profiles where id = n.checked_by) as checked_by, n.checked_at,
              (select g.path from po_nota_pages g where g.nota_id = n.id order by g.created_at limit 1) as first_page,
              (select count(*) from po_nota_pages g where g.nota_id = n.id) as pages,
              (select jsonb_agg(distinct jsonb_build_object('id', po.id, 'po_number', po.po_number, 'payer', po.paid_by_name, 'book', po.paid_by_book))
                 from po_nota_lines l join purchase_order_items i on i.id = l.po_item_id join purchase_orders po on po.id = i.po_id
                where l.nota_id = n.id) as pos,
              (select sum(round(i.cost * l.qty)) + round(coalesce(sum(i.cost * l.qty * po.tax_rate / 100) filter (where i.taxable), 0))
                 from po_nota_lines l join purchase_order_items i on i.id = l.po_item_id join purchase_orders po on po.id = i.po_id
                where l.nota_id = n.id) as po_amount
         from po_notas n join suppliers s on s.id = n.supplier_id
        where n.status = 'final' and n.kind = 'nota' and exists (select 1 from po_nota_lines l join purchase_order_items i on i.id = l.po_item_id
                                              where l.nota_id = n.id and i.delivered_at >= m0 and i.delivered_at < m1)) x), '[]'),
    'missing', coalesce((select jsonb_agg(jsonb_build_object('receive_id', r.id, 'po_id', po.id, 'po_number', po.po_number, 'supplier', s.name,
               'delivered_on', r.delivered_on, 'reason', r.override_reason, 'nota_later', r.nota_later,
               'payer', po.paid_by_name, 'book', po.paid_by_book) order by s.name, r.delivered_on)
        from po_receives r join purchase_orders po on po.id = r.po_id join suppliers s on s.id = po.supplier_id
       where r.nota_id is null and (r.override_reason is not null or r.nota_later) and r.delivered_on >= m0 and r.delivered_on < m1), '[]'));
end $$;
revoke execute on function public.pt_notas(date) from public, anon;
grant execute on function public.pt_notas(date) to authenticated;

-- the same nota number on another PO: proof photos have none, and are not notas
do $do$
declare v_def text;
begin
  v_def := replace(pg_get_functiondef('public.nota_warnings'::regproc), E'\r', '');
  if v_def not like '%155 notas only%' then
    v_def := replace(v_def,
      $a$where o.id <> p_nota and o.status = 'final' and o.supplier_id = n.supplier_id$a$,
      $b$where o.id <> p_nota and o.status = 'final' and o.kind = 'nota' and o.supplier_id = n.supplier_id   -- 155 notas only$b$);
    if v_def not like '%155 notas only%' then raise exception '155: nota_warnings did not patch'; end if;
    execute v_def;
  end if;
end $do$;

-- receives still waiting for their nota (dashboard and Tagihan PT): oldest first, late after N days
create or replace function public.nota_waiting() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_days int := coalesce((select later_days from nota_settings), 7);
begin
  if auth.uid() is not null and not (is_staff() and (has_permission('manage_inventory') or has_permission('view_costs') or has_permission('pay_supplier_bills'))) then
    raise exception 'Not allowed';
  end if;
  return jsonb_build_object('later_days', v_days, 'list', coalesce((select jsonb_agg(jsonb_build_object(
             'receive_id', r.id, 'po_id', po.id, 'po_number', po.po_number, 'supplier', s.name, 'delivered_on', r.delivered_on,
             'by', (select name from profiles where id = r.received_by), 'job_number', (select job_number from repair_orders where id = po.ro_id),
             'days', local_date() - (r.received_at at time zone shop_tz())::date,
             'late', local_date() - (r.received_at at time zone shop_tz())::date > v_days) order by r.received_at)
      from po_receives r join purchase_orders po on po.id = r.po_id left join suppliers s on s.id = po.supplier_id
     where r.nota_later and r.nota_id is null), '[]'));
end $$;
revoke execute on function public.nota_waiting() from public, anon;
grant execute on function public.nota_waiting() to authenticated;

-- ============================================================================================================
-- E. Incentive: a receive whose nota came (or is still missing) after N days counts as an error of that receive
-- ============================================================================================================
create or replace function public.incentive_doc_errors(p_doc uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select d.errors || coalesce((select jsonb_agg(jsonb_build_object('code', 'nota_late', 'days',
              coalesce((r.nota_attached_at at time zone shop_tz())::date, local_date()) - (r.received_at at time zone shop_tz())::date))
            from po_receives r
           where d.kind = 'po_receive' and r.po_id = d.po_id and r.received_by is not distinct from d.issued_by
             and (r.received_at at time zone shop_tz())::date = d.issued_on and r.nota_later
             and coalesce((r.nota_attached_at at time zone shop_tz())::date, local_date()) - (r.received_at at time zone shop_tz())::date
                 > coalesce((select later_days from nota_settings), 7)), '[]')
    from incentive_docs d where d.id = p_doc
$$;
revoke execute on function public.incentive_doc_errors(uuid) from public, anon, authenticated;

create or replace function public.incentive_compute(p_month date, p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare s incentive_settings%rowtype; m0 date := date_trunc('month', p_month)::date; v_n int; v_prev int; v_docs int; v_err int;
        v_rate numeric; v_book numeric; v_clean numeric;
begin
  select * into s from incentive_settings;
  select count(*) filter (where counts) into v_n from incentive_bookings(m0) where user_id = p_user;
  select count(*) filter (where counts) into v_prev from incentive_bookings((m0 - interval '1 month')::date) where user_id = p_user;
  select count(*), count(*) filter (where jsonb_array_length(incentive_doc_errors(d.id)) > 0) into v_docs, v_err
    from incentive_docs d left join purchase_orders po on po.id = d.po_id
   where d.issued_by = p_user and d.month = m0
     and not (d.kind = 'po_order' and po.status = 'cancelled'
              and not exists (select 1 from purchase_order_items i where i.po_id = po.id and i.qty_delivered > 0));
  v_rate := case when v_docs > 0 then v_err * 100.0 / v_docs end;
  v_book := v_n * s.booking_amount;
  if not s.booking_uncapped then v_book := least(v_book, s.booking_cap); end if;
  v_clean := case when v_docs > 0 and v_rate <= s.clean_max_rate then s.clean_amount else 0 end;
  v_rate := round(v_rate, 1);
  return jsonb_build_object(
    'month', m0, 'user_id', p_user, 'name', (select name from profiles where id = p_user),
    'bookings', v_n, 'bookings_all', (select count(*) from incentive_bookings(m0) where user_id = p_user),
    'booking_amount', v_book, 'booking_full', v_n * s.booking_amount, 'prev_bookings', v_prev,
    'spike', v_prev > 0 and v_n > v_prev * s.spike_multiplier,
    'docs', v_docs, 'error_docs', v_err, 'error_rate', v_rate, 'clean_amount', v_clean, 'total', v_book + v_clean,
    'rules', jsonb_build_object('booking_amount', s.booking_amount, 'booking_cap', s.booking_cap, 'uncapped', s.booking_uncapped,
                                'min_hours', s.booking_min_hours, 'clean_amount', s.clean_amount, 'max_rate', s.clean_max_rate,
                                'spike', s.spike_multiplier, 'changed_at', s.updated_at, 'paper', s.paper_mode,
                                'later_days', (select later_days from nota_settings)),
    'booking_list', coalesce((select jsonb_agg(to_jsonb(b) - 'user_id' order by b.start_time) from incentive_bookings(m0) b where b.user_id = p_user), '[]'),
    'error_list', coalesce((select jsonb_agg(jsonb_build_object('kind', z.kind, 'issued_at', z.issued_at, 'errors', z.errs,
                     'ro_id', z.ro_id, 'job_number', z.job_number, 'invoice_no', z.invoice_no, 'po_id', z.po_id, 'po_number', z.po_number)
                     order by z.issued_at)
                   from (select d.*, incentive_doc_errors(d.id) as errs, r.job_number, r.invoice_no, po.po_number
                           from incentive_docs d left join repair_orders r on r.id = d.ro_id left join purchase_orders po on po.id = d.po_id
                          where d.issued_by = p_user and d.month = m0) z
                  where jsonb_array_length(z.errs) > 0), '[]'),
    'error_counts', coalesce((select jsonb_object_agg(code, n) from (select e->>'code' as code, count(*) as n
                     from incentive_docs d, jsonb_array_elements(incentive_doc_errors(d.id)) e where d.issued_by = p_user and d.month = m0 group by 1) z), '{}'));
end $$;
revoke execute on function public.incentive_compute(date, uuid) from public, anon, authenticated;
