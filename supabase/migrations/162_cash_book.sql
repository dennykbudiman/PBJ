-- Axle v2 · 162 Buku kas: the shop's own cash book (Denny, 30–31 Dec 2026)
--
-- The shop is getting its own bank account and will pay suppliers itself; the PTs pay the shop back. This is the book
-- of that account: every rupiah in and out, a running balance, a receipt number per line, and a monthly check against
-- the bank statement.
--
--   * Only the Owner sees it and changes it (it holds salaries and the balance of an account in the Owner's name). The
--     rule goes by the Owner role itself, as in 137, so it can't be handed on through a permission. Nothing here goes
--     into activity_log, which all staff can read: the cash book keeps its own history (cash_history).
--   * It starts on a day the Owner chooses, with the balance of that day. Until then nothing is recorded, and money
--     from before that day never shows.
--   * Lines that appear by themselves (source <> 'manual'): payments and refunds on jobs (payments, not the automatic
--     "moved to company credit" of a void), company credit paid back as money (credit_memos), and supplier bills the
--     shop paid (supplier_payments). They follow their source: changed there → changed here; undone there → struck
--     through here, the number is kept. What a PT pays a supplier directly never makes a row in those tables, and what
--     PTs owe each other (drum_debt_payments, supplies_payments) isn't the shop's money: neither is in the book.
--   * "Untuk apa" (cash_categories): a list per direction that the Owner adds to from the form. The same name in other
--     capitals or spacing is the same choice. Renaming one renames it on its lines; hiding one keeps it on its lines.
--   * A line is never deleted: it is cancelled with a reason (struck through, not counted) and can be put back.
--
-- Read and changed only through the functions below (tables: RLS on, no grants). Run once, after 158. Safe to re-run.
-- 161 was cancelled (31 Dec 2026) and never ran anywhere; 159 and 160 had no migration file.

-- ============================================================================================================
-- A. Tables
-- ============================================================================================================
create table if not exists public.cash_settings (
  id boolean primary key default true check (id),
  start_on date not null,
  opening numeric(14,0) not null default 0,
  account_name text check (char_length(account_name) <= 80),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id) on delete set null
);

create table if not exists public.cash_categories (
  id uuid primary key default gen_random_uuid(),
  direction text not null check (direction in ('in', 'out')),
  code text,                                   -- the built-in ones, so automatic lines find theirs after a rename
  name text not null check (char_length(name) between 2 and 40),
  name_key text generated always as (public.payer_key(name)) stored,
  active boolean not null default true,
  position int not null default 100,
  created_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create unique index if not exists cash_categories_name on public.cash_categories (direction, name_key);
create unique index if not exists cash_categories_code on public.cash_categories (direction, code) where code is not null;

create table if not exists public.cash_lines (
  id uuid primary key default gen_random_uuid(),
  no int not null unique check (no > 0),       -- KAS-001 …, one per line, never reused
  direction text not null check (direction in ('in', 'out')),
  on_date date not null,
  amount numeric(14,0) not null check (amount > 0),
  category_id uuid not null references public.cash_categories(id),
  note text check (char_length(note) <= 300),
  pt text check (char_length(pt) <= 120),      -- the PT it is about
  vehicle_id uuid references public.vehicles(id) on delete set null,
  plate text,                                  -- as it was, in case the vehicle is removed
  source text not null default 'manual' check (source in ('manual', 'payment', 'credit_refund', 'supplier_payment')),
  source_id uuid,
  src jsonb not null default '{}'::jsonb,      -- who and what, for the description of an automatic line
  void_kind text check (void_kind in ('owner', 'source')),
  void_reason text check (char_length(void_reason) <= 200),
  void_at timestamptz,
  void_by uuid references public.profiles(id) on delete set null,
  created_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint cash_lines_source_id check ((source = 'manual') = (source_id is null))
);
create unique index if not exists cash_lines_source on public.cash_lines (source, source_id) where source <> 'manual';
create index if not exists cash_lines_date on public.cash_lines (on_date, no);
create index if not exists cash_lines_category on public.cash_lines (category_id);
create index if not exists cash_lines_vehicle on public.cash_lines (vehicle_id) where vehicle_id is not null;

create table if not exists public.cash_files (
  id uuid primary key default gen_random_uuid(),
  line_id uuid not null references public.cash_lines(id) on delete cascade,
  path text not null unique,
  name text check (char_length(name) <= 200),
  mime text,
  created_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists cash_files_line on public.cash_files (line_id);

create table if not exists public.cash_checks (
  month date primary key check (month = date_trunc('month', month::timestamp)::date),
  statement numeric(14,0) not null,            -- the balance on the bank statement
  note text check (char_length(note) <= 300),
  checked_by uuid default auth.uid() references public.profiles(id) on delete set null,
  checked_at timestamptz not null default now()
);

create table if not exists public.cash_history (
  id bigint generated always as identity primary key,
  entity text not null check (entity in ('line', 'file', 'category', 'settings', 'check')),
  entity_id text not null,
  action text not null,
  changes jsonb,
  user_id uuid default auth.uid(),
  at timestamptz not null default now()
);
create index if not exists cash_history_entity on public.cash_history (entity, entity_id, at desc);

do $$ declare x text; begin
  foreach x in array array['cash_settings', 'cash_categories', 'cash_lines', 'cash_files', 'cash_checks', 'cash_history'] loop
    execute format('alter table public.%I enable row level security', x);
    execute format('revoke all on public.%I from public, anon, authenticated', x);
  end loop;
end $$;

insert into public.cash_categories (direction, code, name, position, created_by) values
  ('out', 'part', 'Part', 10, null), ('out', 'oil', 'Oli', 20, null), ('out', 'supplies', 'Bahan bengkel', 30, null),
  ('out', 'tools', 'Alat', 40, null), ('out', 'salary', 'Gaji', 50, null), ('out', 'utilities', 'Listrik dan air', 60, null),
  ('out', 'bank', 'Biaya bank', 70, null), ('out', 'other', 'Lain-lain', 900, null),
  ('in', 'pt', 'Bayaran dari PT', 10, null), ('in', 'capital', 'Modal dari pemilik', 20, null), ('in', 'other', 'Lain-lain', 900, null)
on conflict do nothing;

-- ============================================================================================================
-- B. Who: the Owner only. People not signed in to the app (SQL Editor, server functions) aren't limited, as in 137.
-- ============================================================================================================
create or replace function public.cash_is_owner() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles p join roles r on r.id = p.role_id
                  where p.id = auth.uid() and p.status = 'active' and r.name = 'Owner')
$$;
create or replace function public.cash_need_owner() returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is not null and not cash_is_owner() then raise exception 'Only the Owner can open the cash book'; end if;
end $$;

-- ============================================================================================================
-- C. History (its own, because activity_log is readable by all staff)
-- ============================================================================================================
create or replace function public.cash_log() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_entity text := tg_argv[0]; v_id text; diff jsonb; skip text[] := array['updated_at', 'updated_by', 'name_key', 'checked_at', 'checked_by', 'void_at', 'void_by', 'src'];
begin
  v_id := case v_entity when 'settings' then 'settings' when 'check' then coalesce(to_jsonb(new), to_jsonb(old))->>'month'
                        when 'file' then coalesce(to_jsonb(new), to_jsonb(old))->>'line_id' else coalesce(to_jsonb(new), to_jsonb(old))->>'id' end;
  if tg_op = 'UPDATE' then
    select jsonb_object_agg(n.key, jsonb_build_array(o.value, n.value)) into diff
      from jsonb_each(to_jsonb(new)) n join jsonb_each(to_jsonb(old)) o on o.key = n.key
     where n.value is distinct from o.value and n.key <> all(skip);
    if diff is null then return null; end if;
  else
    diff := coalesce(to_jsonb(new), to_jsonb(old)) - skip;
  end if;
  insert into cash_history (entity, entity_id, action, changes)
  values (v_entity, v_id, case tg_op when 'INSERT' then 'create' when 'UPDATE' then 'update' else 'delete' end, diff);
  return null;
end $$;
drop trigger if exists cash_lines_log on public.cash_lines;
create trigger cash_lines_log after insert or update or delete on public.cash_lines for each row execute function public.cash_log('line');
drop trigger if exists cash_files_log on public.cash_files;
create trigger cash_files_log after insert or delete on public.cash_files for each row execute function public.cash_log('file');
drop trigger if exists cash_categories_log on public.cash_categories;
create trigger cash_categories_log after insert or update or delete on public.cash_categories for each row execute function public.cash_log('category');
drop trigger if exists cash_settings_log on public.cash_settings;
create trigger cash_settings_log after insert or update or delete on public.cash_settings for each row execute function public.cash_log('settings');
drop trigger if exists cash_checks_log on public.cash_checks;
create trigger cash_checks_log after insert or update or delete on public.cash_checks for each row execute function public.cash_log('check');

-- ============================================================================================================
-- D. Lines that appear by themselves
-- ============================================================================================================
-- One line number at a time, so numbers have no gaps and no doubles.
create or replace function public.cash_next_no() returns int
language plpgsql security definer set search_path = public as $$
begin
  perform pg_advisory_xact_lock(1620001);
  return coalesce((select max(no) from cash_lines), 0) + 1;
end $$;

-- Puts one payment in the book, or brings its line up to date. Nothing happens before the book has started, or for a
-- payment from before its first day.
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
     where p.id = p_id and p.source = 'manual';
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

create or replace function public.cash_follow() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then
    update cash_lines set void_kind = 'source', void_reason = null, void_at = now(), void_by = (select id from profiles where id = auth.uid()), updated_at = now()
     where source = tg_argv[0] and source_id = old.id and void_kind is null;
  else
    perform cash_put(tg_argv[0], new.id);
  end if;
  return null;
end $$;
drop trigger if exists payments_zcash on public.payments;
create trigger payments_zcash after insert or update or delete on public.payments for each row execute function public.cash_follow('payment');
drop trigger if exists supplier_payments_zcash on public.supplier_payments;
create trigger supplier_payments_zcash after insert or update or delete on public.supplier_payments for each row execute function public.cash_follow('supplier_payment');
drop trigger if exists credit_memos_zcash on public.credit_memos;
create trigger credit_memos_zcash after insert or update or delete on public.credit_memos for each row execute function public.cash_follow('credit_refund');

-- ============================================================================================================
-- E. Starting the book (and changing its first day or opening balance)
-- ============================================================================================================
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
  lock table payments, credit_memos, supplier_payments in share row exclusive mode;
  for r in
    select x.source, x.id from (
      select 'payment' as source, p.id, shop_day(p.paid_at) as d, p.created_at as c from payments p where p.source = 'manual' and p.paid_at >= shop_start(p_on)
      union all select 'credit_refund', m.id, shop_day(m.refunded_at), m.refunded_at from credit_memos m where m.refunded_at >= shop_start(p_on)
      union all select 'supplier_payment', s.id, s.paid_at, s.created_at from supplier_payments s where s.paid_at >= p_on) x
     where not exists (select 1 from cash_lines l where l.source = x.source and l.source_id = x.id)
     order by x.d, x.c, x.id
  loop perform cash_put(r.source, r.id); end loop;
end $$;

-- ============================================================================================================
-- F. "Untuk apa"
-- ============================================================================================================
-- Finds a choice by its name (capitals and spacing don't matter; a hidden one comes back), or adds it.
create or replace function public.cash_category_get(p_direction text, p_name text) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')); v_id uuid;
begin
  perform cash_need_owner();
  if p_direction is null or p_direction not in ('in', 'out') then raise exception 'Choose money in or money out'; end if;
  if char_length(v_name) not between 2 and 40 then raise exception 'Write what it is for in 2 to 40 characters'; end if;
  insert into cash_categories (direction, name) values (p_direction, v_name)
  on conflict (direction, name_key) do update set active = true returning id into v_id;
  return v_id;
end $$;

create or replace function public.cash_category_save(p_id uuid, p_name text, p_active boolean) returns void
language plpgsql volatile security definer set search_path = public as $$
declare v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')); c cash_categories%rowtype;
begin
  perform cash_need_owner();
  select * into c from cash_categories where id = p_id for update;
  if not found then raise exception 'This choice no longer exists'; end if;
  if char_length(v_name) not between 2 and 40 then raise exception 'Write what it is for in 2 to 40 characters'; end if;
  if exists (select 1 from cash_categories where direction = c.direction and name_key = payer_key(v_name) and id <> p_id) then
    raise exception 'That choice is already in the list';
  end if;
  if not coalesce(p_active, true) and not exists (select 1 from cash_categories where direction = c.direction and active and id <> p_id) then
    raise exception 'Keep at least one choice in the list';
  end if;
  update cash_categories set name = v_name, active = coalesce(p_active, active) where id = p_id;
end $$;

-- ============================================================================================================
-- G. Lines
-- ============================================================================================================
-- Saves a line. p_new: a new line with the id made in the browser, so a second try after a lost reply isn't recorded
-- twice. On an automatic line only "Untuk apa" and the note can be changed; the rest follows its payment.
create or replace function public.cash_line_save(p_id uuid, p_new boolean, p_direction text, p_on date, p_amount numeric, p_category uuid,
                                                 p_new_category text, p_note text, p_pt text, p_vehicle uuid) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare l cash_lines%rowtype; s cash_settings%rowtype; c cash_categories%rowtype; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_pt text; v_plate text; v_cat uuid;
begin
  perform cash_need_owner();
  select * into s from cash_settings;
  if not found then raise exception 'Start the cash book first'; end if;
  if p_id is null then raise exception 'Nothing to save'; end if;
  select * into l from cash_lines where id = p_id for update;
  -- (a new line that is already there was saved, but the reply got lost: what's in the form now goes onto that line)
  if not coalesce(p_new, false) and l.id is null then raise exception 'This line no longer exists'; end if;
  if l.void_kind is not null then raise exception 'This line is cancelled. Put it back first.'; end if;
  if char_length(v_note) > 300 then raise exception 'Keep the note under 300 characters'; end if;
  if l.id is not null and l.source <> 'manual' then
    p_direction := l.direction;
  else
    if p_direction is null or p_direction not in ('in', 'out') then raise exception 'Choose money in or money out'; end if;
    if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount) or p_amount > 999999999999 then raise exception 'Enter the amount in whole rupiah'; end if;
    if p_on is null or p_on > local_date() then raise exception 'The date can''t be empty or in the future'; end if;
    if p_on < s.start_on then raise exception 'The date is before the first day of the cash book'; end if;
    if v_note is null then raise exception 'Write a short note'; end if;
    if l.id is not null and l.vehicle_id is null and l.plate is not null and btrim(p_pt) = l.plate then
      v_pt := l.pt; v_plate := l.plate;                         -- a truck that was removed since: the line keeps its plate
    elsif l.id is not null and btrim(p_pt) = l.pt then
      v_pt := l.pt;                                             -- the PT it already had, also when it was renamed since
    elsif nullif(btrim(coalesce(p_pt, '')), '') is not null then
      v_pt := canon_payer(p_pt);
      if not exists (select 1 from customers where payer_key_c = payer_key(p_pt)) then raise exception 'Pick the PT or truck from the list'; end if;
    end if;
    if p_vehicle is not null then
      select plate into v_plate from vehicles where id = p_vehicle;
      if not found then raise exception 'Pick the PT or truck from the list'; end if;
    end if;
  end if;
  if nullif(btrim(coalesce(p_new_category, '')), '') is not null then v_cat := cash_category_get(p_direction, p_new_category);
  else v_cat := p_category; end if;
  select * into c from cash_categories where id = v_cat;
  if not found or c.direction <> p_direction or (not c.active and v_cat is distinct from l.category_id) then raise exception 'Choose what it is for'; end if;

  if l.id is null then
    insert into cash_lines (id, no, direction, on_date, amount, category_id, note, pt, vehicle_id, plate)
    values (p_id, cash_next_no(), p_direction, p_on, p_amount, v_cat, v_note, v_pt, p_vehicle, v_plate) returning * into l;
  elsif l.source <> 'manual' then
    update cash_lines set category_id = v_cat, note = v_note, updated_at = now() where id = p_id returning * into l;
  else
    update cash_lines set direction = p_direction, on_date = p_on, amount = p_amount, category_id = v_cat, note = v_note, pt = v_pt,
           vehicle_id = p_vehicle, plate = v_plate, updated_at = now() where id = p_id returning * into l;
  end if;
  return jsonb_build_object('id', l.id, 'no', l.no);
end $$;

create or replace function public.cash_line_void(p_id uuid, p_reason text) returns void
language plpgsql volatile security definer set search_path = public as $$
declare l cash_lines%rowtype;
begin
  perform cash_need_owner();
  select * into l from cash_lines where id = p_id for update;
  if not found then raise exception 'This line no longer exists'; end if;
  if l.void_kind is not null then return; end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'Write why the line is cancelled'; end if;
  update cash_lines set void_kind = 'owner', void_reason = left(btrim(p_reason), 200), void_at = now(), void_by = auth.uid(), updated_at = now() where id = p_id;
end $$;

create or replace function public.cash_line_restore(p_id uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
declare l cash_lines%rowtype;
begin
  perform cash_need_owner();
  select * into l from cash_lines where id = p_id for update;
  if not found then raise exception 'This line no longer exists'; end if;
  if l.void_kind is null then return; end if;
  if l.source <> 'manual' and not (exists (select 1 from payments where l.source = 'payment' and id = l.source_id)
       or exists (select 1 from supplier_payments where l.source = 'supplier_payment' and id = l.source_id)
       or exists (select 1 from credit_memos where l.source = 'credit_refund' and id = l.source_id and refunded_at is not null)) then
    raise exception 'The payment behind this line was undone, so it can''t be put back';
  end if;
  update cash_lines set void_kind = null, void_reason = null, void_at = null, void_by = null, updated_at = now() where id = p_id;
end $$;

-- A receipt photo (the file is already in storage under cash/<line id>/)
create or replace function public.cash_file_add(p_line uuid, p_path text, p_name text, p_mime text) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare v_id uuid;
begin
  perform cash_need_owner();
  if not exists (select 1 from cash_lines where id = p_line) then raise exception 'This line no longer exists'; end if;
  if p_path is null or p_path not like 'cash/' || p_line || '/%' or not exists (select 1 from storage.objects o where o.bucket_id = 'attachments' and o.name = p_path) then
    raise exception 'The photo didn''t arrive. Try again.';
  end if;
  if (select count(*) from cash_files where line_id = p_line) >= 10 then raise exception 'At most 10 photos per line'; end if;
  insert into cash_files (line_id, path, name, mime) values (p_line, p_path, left(p_name, 200), p_mime) returning id into v_id;
  return v_id;
end $$;
create or replace function public.cash_file_remove(p_id uuid) returns text
language plpgsql volatile security definer set search_path = public as $$
declare v_path text;
begin
  perform cash_need_owner();
  delete from cash_files where id = p_id returning path into v_path;
  return v_path;
end $$;

-- ============================================================================================================
-- H. The bank check, once a month
-- ============================================================================================================
create or replace function public.cash_check_save(p_month date, p_statement numeric, p_note text default null) returns void
language plpgsql volatile security definer set search_path = public as $$
declare s cash_settings%rowtype; m date := date_trunc('month', p_month::timestamp)::date;
begin
  perform cash_need_owner();
  select * into s from cash_settings;
  if not found then raise exception 'Start the cash book first'; end if;
  if m is null or m < date_trunc('month', s.start_on::timestamp)::date or m > local_date() then raise exception 'Choose a month of the cash book'; end if;
  if p_statement is null then delete from cash_checks where month = m; return; end if;
  if p_statement <> round(p_statement) or abs(p_statement) > 999999999999 then raise exception 'Enter the amount in whole rupiah'; end if;
  insert into cash_checks (month, statement, note) values (m, p_statement, nullif(left(btrim(p_note), 300), ''))
  on conflict (month) do update set statement = excluded.statement, note = excluded.note, checked_by = auth.uid(), checked_at = now();
end $$;

-- ============================================================================================================
-- I. Reading
-- ============================================================================================================
create or replace function public.cash_book(p_month date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare s cash_settings%rowtype; m date; m2 date; v_open numeric; v_in numeric; v_out numeric; v_lines jsonb; v_today date := local_date(); v_first date; v_check jsonb;
begin
  perform cash_need_owner();
  select * into s from cash_settings;
  if not found then return jsonb_build_object('started', false, 'today', v_today); end if;
  v_first := date_trunc('month', s.start_on::timestamp)::date;
  m := greatest(date_trunc('month', coalesce(p_month, v_today)::timestamp)::date, v_first);
  m2 := (m + interval '1 month')::date;
  select s.opening + coalesce(sum(case when direction = 'in' then amount else -amount end), 0) into v_open
    from cash_lines where void_kind is null and on_date >= s.start_on and on_date < m;
  select coalesce(sum(amount) filter (where direction = 'in'), 0), coalesce(sum(amount) filter (where direction = 'out'), 0) into v_in, v_out
    from cash_lines where void_kind is null and on_date >= greatest(m, s.start_on) and on_date < m2;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.on_date, x.no), '[]'::jsonb) into v_lines from (
    select l.id, l.no, l.direction, l.on_date, l.amount, l.category_id, c.name as category, l.note, l.pt, l.vehicle_id, coalesce(v.plate, l.plate) as plate,
           l.source, l.void_kind, l.void_reason, l.void_at, vb.name as void_by, cb.name as created_by, l.created_at,
           case when l.source = 'manual' then null else l.src || jsonb_build_object('job_number', r.job_number, 'invoice_number', r.invoice_number) end as src,
           (select jsonb_agg(jsonb_build_object('id', f.id, 'path', f.path, 'name', f.name, 'mime', f.mime) order by f.created_at, f.id) from cash_files f where f.line_id = l.id) as files,
           v_open + sum(case when l.void_kind is not null then 0 when l.direction = 'in' then l.amount else -l.amount end) over (order by l.on_date, l.no) as balance
      from cash_lines l join cash_categories c on c.id = l.category_id
      left join vehicles v on v.id = l.vehicle_id left join profiles vb on vb.id = l.void_by left join profiles cb on cb.id = l.created_by
      left join repair_orders r on r.id = (l.src->>'ro_id')::uuid
     where l.on_date >= greatest(m, s.start_on) and l.on_date < m2) x;
  -- the bank check: the statement's balance against the book on the day it was checked (at the latest the month's end),
  -- so what comes in or goes out after that day isn't a difference
  select jsonb_build_object('statement', k.statement, 'note', k.note, 'by', p.name, 'at', k.checked_at, 'as_of', x.d, 'book', y.b, 'diff', y.b - k.statement) into v_check
    from cash_checks k left join profiles p on p.id = k.checked_by
    cross join lateral (select greatest(least(shop_day(k.checked_at), m2 - 1), s.start_on) as d) x
    cross join lateral (select v_open + coalesce(sum(case when direction = 'in' then amount else -amount end), 0) as b
                          from cash_lines where void_kind is null and on_date >= greatest(m, s.start_on) and on_date <= x.d) y
   where k.month = m;
  return jsonb_build_object('started', true, 'today', v_today, 'month', m, 'first_month', v_first, 'start_on', s.start_on, 'start_opening', s.opening,
    'account_name', s.account_name, 'opening', v_open, 'total_in', v_in, 'total_out', v_out, 'closing', v_open + v_in - v_out, 'lines', v_lines,
    'check', v_check,
    'categories', (select jsonb_agg(jsonb_build_object('id', c.id, 'direction', c.direction, 'name', c.name, 'active', c.active,
                                      'used', (select count(*) from cash_lines l where l.category_id = c.id)) order by c.direction, c.position, c.created_at, c.name) from cash_categories c));
end $$;

-- What the form offers: the PTs, and the trucks that are still in use
create or replace function public.cash_options() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform cash_need_owner();
  return jsonb_build_object(
    'pts', (select coalesce(jsonb_agg(x.pt order by x.pt), '[]'::jsonb) from (select distinct company_payer(c) as pt from customers c where c.active) x),
    'vehicles', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'plate', v.plate, 'company', c.display_name) order by v.plate), '[]'::jsonb)
                   from vehicles v left join customers c on c.id = v.customer_id where v.status in ('active', 'in_shop')));
end $$;

create or replace function public.cash_line_history(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform cash_need_owner();
  return (select coalesce(jsonb_agg(jsonb_build_object('entity', h.entity, 'action', h.action, 'at', h.at, 'by', p.name,
            'changes', case when h.changes ? 'category_id' and h.action = 'update' then h.changes || jsonb_build_object('category_id', jsonb_build_array(
                         (select name from cash_categories where id::text = h.changes->'category_id'->>0), (select name from cash_categories where id::text = h.changes->'category_id'->>1)))
                       when h.action = 'update' then h.changes end) order by h.id desc), '[]'::jsonb)
            from cash_history h left join profiles p on p.id = h.user_id where h.entity in ('line', 'file') and h.entity_id = p_id::text);
end $$;

-- ============================================================================================================
-- J. Rights
-- ============================================================================================================
revoke execute on function public.cash_log(), public.cash_follow(), public.cash_next_no(), public.cash_put(text, uuid), public.cash_need_owner() from public, anon, authenticated;
revoke execute on function public.cash_is_owner(), public.cash_start(date, numeric, text), public.cash_category_get(text, text), public.cash_category_save(uuid, text, boolean),
  public.cash_line_save(uuid, boolean, text, date, numeric, uuid, text, text, text, uuid), public.cash_line_void(uuid, text), public.cash_line_restore(uuid),
  public.cash_file_add(uuid, text, text, text), public.cash_file_remove(uuid), public.cash_check_save(date, numeric, text), public.cash_book(date), public.cash_options(),
  public.cash_line_history(uuid) from public, anon;
grant execute on function public.cash_is_owner(), public.cash_start(date, numeric, text), public.cash_category_get(text, text), public.cash_category_save(uuid, text, boolean),
  public.cash_line_save(uuid, boolean, text, date, numeric, uuid, text, text, text, uuid), public.cash_line_void(uuid, text), public.cash_line_restore(uuid),
  public.cash_file_add(uuid, text, text, text), public.cash_file_remove(uuid), public.cash_check_save(date, numeric, text), public.cash_book(date), public.cash_options(),
  public.cash_line_history(uuid) to authenticated;

-- Receipt photos: the private bucket "attachments", under cash/<line id>/, the Owner only
drop policy if exists "cash read" on storage.objects;
create policy "cash read" on storage.objects for select to authenticated
  using (bucket_id = 'attachments' and (storage.foldername(name))[1] = 'cash' and (select public.cash_is_owner()));
drop policy if exists "cash write" on storage.objects;
create policy "cash write" on storage.objects for insert to authenticated
  with check (bucket_id = 'attachments' and (storage.foldername(name))[1] = 'cash' and (select public.cash_is_owner()));
drop policy if exists "cash delete" on storage.objects;
create policy "cash delete" on storage.objects for delete to authenticated
  using (bucket_id = 'attachments' and (storage.foldername(name))[1] = 'cash' and (select public.cash_is_owner()));
