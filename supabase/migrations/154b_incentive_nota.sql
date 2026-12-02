-- 154b: staff incentive and the supplier's nota photo on receiving parts, read by Claude (item 62, Denny 1 Dec 2026).
-- Ships in the same update as 154 (one migration run: 154 then 154b).
--
-- Part 1 · incentive (per login, switched on by Pemilik/Admin; same rules for everyone on; values in Settings):
--   * checked bookings: Rp 5.000 each (cap Rp 100.000, or "tanpa batas"). A booking counts when ALL hold: made the day
--     before the booked day or ≥ 2 h before its start; the truck had no open job (km in) when it was made; the truck
--     came (a job for it with km in on the booked day); "Dihubungi" (who was called, when) filled; not struck out by
--     Pemilik/Admin after a spot-check call. Credited to whoever made the booking.
--   * clean data: Rp 50.000 when the person's documents with an error are ≤ 3 % of the documents they issued that
--     month. Errors are taken at the moment a document is issued (invoice made, PO sent, parts received), so a fix
--     before that is free.
--   * a month is worked out live until Pemilik/Admin lock it (Kunci bulan); a locked month never changes. A rule change
--     applies to every month not locked.
-- Part 2 · nota photo:
--   * "Terima part" needs ≥ 1 photo of the supplier's nota (switch in Settings); Pemilik/Admin can receive without it
--     with a written reason (and "kesalahan advisor", which counts as an error in part 1). One nota can cover lines of
--     several POs of a supplier; a nota has pages.
--   * photos from the PC, or from a phone through a QR (a token bound to one receive window, 15 minutes, upload only,
--     through the server function nota-upload).
--   * Claude reads the nota (server function nota-read; switch, model and monthly cap in Settings); staff confirm.
--     Warnings never block: they are kept with the nota.
--   * month-end check per supplier on Tagihan PT: each nota Cocok / Beda.

-- ============================================================================================================
-- A. Settings
-- ============================================================================================================
create table if not exists public.incentive_settings (
  id boolean primary key default true check (id),
  booking_amount numeric not null default 5000 check (booking_amount between 0 and 10000000),
  booking_cap numeric not null default 100000 check (booking_cap between 0 and 100000000),
  booking_uncapped boolean not null default false,
  booking_min_hours numeric not null default 2 check (booking_min_hours between 0 and 72),
  clean_amount numeric not null default 50000 check (clean_amount between 0 and 100000000),
  clean_max_rate numeric not null default 3 check (clean_max_rate between 0 and 100),
  spike_multiplier numeric not null default 2 check (spike_multiplier between 1 and 20),
  price_watch_pct numeric not null default 10 check (price_watch_pct between 0 and 1000),
  paper_mode boolean not null default true,          -- December 2026: numbers shown, nothing paid out
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id) on delete set null
);
insert into public.incentive_settings (id) values (true) on conflict (id) do nothing;
alter table public.incentive_settings enable row level security;
revoke all on public.incentive_settings from anon, authenticated;
grant select on public.incentive_settings to authenticated;
drop policy if exists "staff read incentive_settings" on public.incentive_settings;
create policy "staff read incentive_settings" on public.incentive_settings for select to authenticated using ((select is_staff()));

create table if not exists public.nota_settings (
  id boolean primary key default true check (id),
  required boolean not null default true,            -- "Terima part" needs a nota photo
  read_on boolean not null default false,            -- Claude reads it (on after testing 20–30 real notas)
  model text not null default 'claude-sonnet-5-5' check (model in ('claude-haiku-5-5', 'claude-sonnet-5-5', 'claude-opus-5-5')),
  monthly_cap_idr numeric not null default 300000 check (monthly_cap_idr between 0 and 100000000),
  idr_per_usd numeric not null default 16500 check (idr_per_usd between 1000 and 100000),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id) on delete set null
);
insert into public.nota_settings (id) values (true) on conflict (id) do nothing;
alter table public.nota_settings enable row level security;
revoke all on public.nota_settings from anon, authenticated;
grant select on public.nota_settings to authenticated;
drop policy if exists "staff read nota_settings" on public.nota_settings;
create policy "staff read nota_settings" on public.nota_settings for select to authenticated using ((select is_staff()));

create or replace function public.incentive_save_settings(p jsonb) returns void
language plpgsql volatile security definer set search_path = public as $$
declare s incentive_settings%rowtype;
begin
  if not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can do this'; end if;
  select * into s from incentive_settings for update;
  s.booking_amount := coalesce((p->>'booking_amount')::numeric, s.booking_amount);
  s.booking_cap := coalesce((p->>'booking_cap')::numeric, s.booking_cap);
  s.booking_uncapped := coalesce((p->>'booking_uncapped')::boolean, s.booking_uncapped);
  s.booking_min_hours := coalesce((p->>'booking_min_hours')::numeric, s.booking_min_hours);
  s.clean_amount := coalesce((p->>'clean_amount')::numeric, s.clean_amount);
  s.clean_max_rate := coalesce((p->>'clean_max_rate')::numeric, s.clean_max_rate);
  s.spike_multiplier := coalesce((p->>'spike_multiplier')::numeric, s.spike_multiplier);
  s.price_watch_pct := coalesce((p->>'price_watch_pct')::numeric, s.price_watch_pct);
  s.paper_mode := coalesce((p->>'paper_mode')::boolean, s.paper_mode);
  if s.booking_amount not between 0 and 10000000 or s.booking_amount <> round(s.booking_amount)
     or s.booking_cap not between 0 and 100000000 or s.booking_cap <> round(s.booking_cap)
     or s.clean_amount not between 0 and 100000000 or s.clean_amount <> round(s.clean_amount) then
    raise exception 'Enter the amounts in whole rupiah';
  end if;
  if s.clean_max_rate not between 0 and 100 then raise exception 'The error limit must be 0 to 100 %%'; end if;
  if s.booking_min_hours not between 0 and 72 then raise exception 'The hours ahead must be 0 to 72'; end if;
  if s.spike_multiplier not between 1 and 20 then raise exception 'The warning multiplier must be 1 to 20'; end if;
  if s.price_watch_pct not between 0 and 1000 then raise exception 'The price watch must be 0 to 1000 %%'; end if;
  update incentive_settings set booking_amount = s.booking_amount, booking_cap = s.booking_cap, booking_uncapped = s.booking_uncapped,
         booking_min_hours = s.booking_min_hours, clean_amount = s.clean_amount, clean_max_rate = s.clean_max_rate,
         spike_multiplier = s.spike_multiplier, price_watch_pct = s.price_watch_pct, paper_mode = s.paper_mode,
         updated_at = now(), updated_by = auth.uid()
   where id;
end $$;
revoke execute on function public.incentive_save_settings(jsonb) from public, anon;
grant execute on function public.incentive_save_settings(jsonb) to authenticated;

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
  if s.model not in ('claude-haiku-5-5', 'claude-sonnet-5-5', 'claude-opus-5-5') then raise exception 'Unknown model'; end if;
  if s.monthly_cap_idr not between 0 and 100000000 then raise exception 'The monthly cap must be 0 to 100.000.000'; end if;
  if s.idr_per_usd not between 1000 and 100000 then raise exception 'The dollar rate must be 1.000 to 100.000'; end if;
  update nota_settings set required = s.required, read_on = s.read_on, model = s.model, monthly_cap_idr = s.monthly_cap_idr,
         idr_per_usd = s.idr_per_usd, updated_at = now(), updated_by = auth.uid()
   where id;
end $$;
revoke execute on function public.nota_save_settings(jsonb) from public, anon;
grant execute on function public.nota_save_settings(jsonb) to authenticated;

-- ============================================================================================================
-- B. Who is on the incentive (one switch per login)
-- ============================================================================================================
create table if not exists public.incentive_people (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  active boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id) on delete set null
);
alter table public.incentive_people enable row level security;
revoke all on public.incentive_people from anon, authenticated;
grant select on public.incentive_people to authenticated;
drop policy if exists "read incentive_people" on public.incentive_people;
create policy "read incentive_people" on public.incentive_people for select to authenticated
  using (user_id = (select auth.uid()) or (select is_owner_or_admin()));

create or replace function public.incentive_set_person(p_user uuid, p_on boolean) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  if not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can do this'; end if;
  if p_user = auth.uid() and not exists (select 1 from profiles p join roles r on r.id = p.role_id where p.id = auth.uid() and r.name = 'Owner') then
    raise exception 'Only the Owner can do this for your own login';
  end if;
  if not exists (select 1 from profiles p join roles r on r.id = p.role_id where p.id = p_user and r.name <> 'Fleet manager') then
    raise exception 'Only staff logins can be on the incentive';
  end if;
  insert into incentive_people (user_id, active, updated_by) values (p_user, coalesce(p_on, false), auth.uid())
  on conflict (user_id) do update set active = excluded.active, updated_at = now(), updated_by = auth.uid();
end $$;
revoke execute on function public.incentive_set_person(uuid, boolean) from public, anon;
grant execute on function public.incentive_set_person(uuid, boolean) to authenticated;

-- ============================================================================================================
-- C. Bookings: "Dihubungi", and whether the truck already had an open job; when km in was entered on a job
-- ============================================================================================================
alter table public.appointments add column if not exists contacted_name text;
alter table public.appointments add column if not exists contacted_at timestamptz;
alter table public.appointments add column if not exists open_job_at_create boolean not null default false;
-- (review) the booking counts from when it was made, or from when its truck or day was last changed; when "Dihubungi"
-- was written down (it must be before the booked time)
alter table public.appointments add column if not exists counted_from timestamptz;
alter table public.appointments add column if not exists contacted_recorded_at timestamptz;
do $c$ begin
  if not exists (select 1 from pg_constraint where conname = 'appointments_contacted_len') then
    alter table public.appointments add constraint appointments_contacted_len check (char_length(contacted_name) <= 120);
  end if;
end $c$;
grant select (contacted_name, contacted_at, open_job_at_create) on public.appointments to authenticated;
grant insert (contacted_name, contacted_at), update (contacted_name, contacted_at) on public.appointments to authenticated;

create or replace function public.appointment_incentive_fields() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.contacted_name := nullif(left(btrim(regexp_replace(coalesce(new.contacted_name, ''), '\s+', ' ', 'g')), 120), '');
  if new.contacted_name is null then new.contacted_at := null; new.contacted_recorded_at := null;
  else
    if new.contacted_at is null then new.contacted_at := now();
    elsif new.contacted_at > now() + interval '5 minutes' then raise exception 'The call can''t be in the future';
    end if;
    -- when it was written down: a call filled in after the booked time doesn't count (review)
    if tg_op = 'INSERT' or new.contacted_name is distinct from old.contacted_name or new.contacted_at is distinct from old.contacted_at then
      new.contacted_recorded_at := now();
    else
      new.contacted_recorded_at := old.contacted_recorded_at;
    end if;
  end if;
  -- made (or its truck or day changed): from then on it counts, and whether the truck was already here is taken then
  if tg_op = 'INSERT' or new.vehicle_id is distinct from old.vehicle_id
     or (new.start_time at time zone shop_tz())::date is distinct from (old.start_time at time zone shop_tz())::date then
    new.counted_from := now();
    -- the truck is already here (an open job with km in): booking it doesn't count
    new.open_job_at_create := new.vehicle_id is not null and exists (
      select 1 from repair_orders r where r.vehicle_id = new.vehicle_id and r.order_status = 'estimate'
         and r.archived_at is null and r.closed_at is null and r.km_in_at is not null);
  else
    new.counted_from := old.counted_from;
    new.open_job_at_create := old.open_job_at_create;
  end if;
  return new;
end $$;
revoke execute on function public.appointment_incentive_fields() from public, anon, authenticated;
drop trigger if exists appointments_incentive on public.appointments;
create trigger appointments_incentive before insert or update on public.appointments
  for each row execute function public.appointment_incentive_fields();

alter table public.repair_orders add column if not exists km_in_at timestamptz;
-- set once, when km in is first entered; clearing and retyping the km doesn't move it (review)
create or replace function public.ro_km_in_at() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' then new.km_in_at := coalesce(old.km_in_at, case when new.odometer_in is not null then now() end);
  elsif new.odometer_in is not null then new.km_in_at := now();
  else new.km_in_at := null;
  end if;
  return new;
end $$;
revoke execute on function public.ro_km_in_at() from public, anon, authenticated;
drop trigger if exists repair_orders_km_in_at on public.repair_orders;
create trigger repair_orders_km_in_at before insert or update of odometer_in on public.repair_orders
  for each row execute function public.ro_km_in_at();

-- ============================================================================================================
-- D. Documents issued and their errors, taken when issued
-- ============================================================================================================
create table if not exists public.incentive_docs (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('invoice', 'po_order', 'po_receive')),
  ro_id uuid references public.repair_orders(id) on delete set null,
  po_id uuid references public.purchase_orders(id) on delete set null,
  receive_id uuid,
  issued_by uuid references public.profiles(id) on delete set null,
  issued_at timestamptz not null default now(),
  month date not null,
  errors jsonb not null default '[]'
);
create index if not exists incentive_docs_who on public.incentive_docs (issued_by, month);
create unique index if not exists incentive_docs_po_order on public.incentive_docs (po_id) where kind = 'po_order';
-- (review) a job's invoice counts once (voiding and making it again adds nothing); receiving a PO in several goes on
-- one day is one document
alter table public.incentive_docs add column if not exists issued_on date;
create unique index if not exists incentive_docs_invoice on public.incentive_docs (ro_id) where kind = 'invoice';
create unique index if not exists incentive_docs_receive on public.incentive_docs (po_id, issued_by, issued_on) where kind = 'po_receive';
alter table public.incentive_docs enable row level security;
revoke all on public.incentive_docs from anon, authenticated;
grant select on public.incentive_docs to authenticated;
drop policy if exists "read incentive_docs" on public.incentive_docs;
create policy "read incentive_docs" on public.incentive_docs for select to authenticated
  using (issued_by = (select auth.uid()) or (select is_owner_or_admin()));

create or replace function public.incentive_month_of(p_at timestamptz) returns date
language sql stable set search_path = public as $$ select date_trunc('month', p_at at time zone shop_tz())::date $$;

-- an invoice: no km in (unless "km tidak terbaca"), a service with work but no mechanic, a part at Rp 0, a typed part
create or replace function public.incentive_invoice_errors(p_ro uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(e), '[]') from (
    select jsonb_build_object('code', 'no_km') as e from repair_orders r
     where r.id = p_ro and r.odometer_in is null and not r.km_unreadable
    union all
    select jsonb_build_object('code', 'no_mechanic', 'what', s.name) from ro_services s
     where s.ro_id = p_ro and s.approval_status = 'approved' and s.technician_id is null
       and exists (select 1 from ro_service_items i where i.service_id = s.id)
    union all
    select jsonb_build_object('code', 'part_zero', 'what', i.name) from ro_services s join ro_service_items i on i.service_id = s.id
     where s.ro_id = p_ro and s.approval_status = 'approved' and i.item_type = 'part' and (i.price = 0 or i.cost = 0)
    union all
    select jsonb_build_object('code', 'typed_part', 'what', i.name) from ro_services s join ro_service_items i on i.service_id = s.id
     where s.ro_id = p_ro and s.approval_status = 'approved' and i.item_type = 'part' and i.catalog_item_id is null) x
$$;
revoke execute on function public.incentive_invoice_errors(uuid) from public, anon, authenticated;

-- a PO sent: a typed part line, a line at Rp 0
create or replace function public.incentive_po_errors(p_po uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(e), '[]') from (
    select jsonb_build_object('code', 'typed_part', 'what', i.name) as e from purchase_order_items i
     where i.po_id = p_po and i.qty_cancelled < i.qty_ordered and i.line_type = 'part' and i.catalog_item_id is null and not i.supplies
    union all
    select jsonb_build_object('code', 'cost_zero', 'what', i.name) from purchase_order_items i
     where i.po_id = p_po and i.qty_cancelled < i.qty_ordered and i.cost = 0) x
$$;
revoke execute on function public.incentive_po_errors(uuid) from public, anon, authenticated;

create or replace function public.incentive_invoice_issued() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.order_status = 'invoice' and old.order_status is distinct from 'invoice' then
    insert into incentive_docs (kind, ro_id, issued_by, month, errors)
    values ('invoice', new.id, coalesce(auth.uid(), new.service_advisor_id), incentive_month_of(now()), incentive_invoice_errors(new.id))
    on conflict (ro_id) where kind = 'invoice' do nothing;
  end if;
  return null;
end $$;
revoke execute on function public.incentive_invoice_issued() from public, anon, authenticated;
drop trigger if exists repair_orders_zincentive on public.repair_orders;
create trigger repair_orders_zincentive after update of order_status on public.repair_orders
  for each row execute function public.incentive_invoice_issued();

create or replace function public.incentive_po_ordered() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'ordered' and old.status = 'draft' and not new.supplies_quick then
    insert into incentive_docs (kind, po_id, ro_id, issued_by, month, errors)
    values ('po_order', new.id, new.ro_id, coalesce(auth.uid(), new.created_by), incentive_month_of(now()), incentive_po_errors(new.id))
    on conflict (po_id) where kind = 'po_order' do nothing;
  end if;
  return null;
end $$;
revoke execute on function public.incentive_po_ordered() from public, anon, authenticated;
drop trigger if exists purchase_orders_zincentive on public.purchase_orders;
create trigger purchase_orders_zincentive after update of status on public.purchase_orders
  for each row execute function public.incentive_po_ordered();

-- ============================================================================================================
-- E. Notas, their pages and lines; receives
-- ============================================================================================================
create table if not exists public.po_notas (
  id uuid primary key default gen_random_uuid(),
  po_id uuid references public.purchase_orders(id) on delete set null,   -- the PO the receive window was opened on
  supplier_id uuid not null references public.suppliers(id),
  status text not null default 'draft' check (status in ('draft', 'final')),
  nota_no text check (char_length(nota_no) <= 100),
  nota_date date,
  amount numeric(14,0) check (amount >= 0),
  read jsonb,                                   -- what Claude read (last read)
  read_status text not null default 'none' check (read_status in ('none', 'reading', 'done', 'failed')),
  read_model text,
  read_at timestamptz,
  warnings jsonb not null default '[]',         -- the warnings shown when it was confirmed (staff went on anyway)
  check_status text check (check_status in ('cocok', 'beda')),
  check_note text check (char_length(check_note) <= 300),
  checked_by uuid references public.profiles(id) on delete set null,
  checked_at timestamptz,
  created_by uuid default auth.uid() references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  finalized_by uuid references public.profiles(id) on delete set null,
  finalized_at timestamptz
);
create index if not exists po_notas_supplier on public.po_notas (supplier_id, status);
create index if not exists po_notas_po on public.po_notas (po_id);

create table if not exists public.po_nota_pages (
  id uuid primary key default gen_random_uuid(),
  nota_id uuid not null references public.po_notas(id) on delete cascade,
  path text not null unique check (path ~ '^notas/[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|png|webp|pdf)$'),
  mime text not null check (mime in ('image/jpeg', 'image/png', 'image/webp', 'application/pdf')),
  bytes int not null check (bytes between 1 and 6000000),
  via text not null default 'pc' check (via in ('pc', 'phone')),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists po_nota_pages_nota on public.po_nota_pages (nota_id, created_at);

create table if not exists public.po_nota_lines (
  nota_id uuid not null references public.po_notas(id) on delete cascade,
  po_item_id uuid not null references public.purchase_order_items(id) on delete cascade,
  qty numeric(10,2) not null,
  primary key (nota_id, po_item_id)
);
create index if not exists po_nota_lines_item on public.po_nota_lines (po_item_id);

create table if not exists public.po_receives (
  id uuid primary key default gen_random_uuid(),
  po_id uuid not null references public.purchase_orders(id) on delete cascade,
  nota_id uuid references public.po_notas(id) on delete set null,
  override_reason text check (char_length(override_reason) <= 300),
  advisor_fault boolean not null default false,
  delivered_on date not null,
  lines jsonb not null default '[]',
  received_by uuid references public.profiles(id) on delete set null,
  received_at timestamptz not null default now()
);
create index if not exists po_receives_po on public.po_receives (po_id);

create table if not exists public.nota_tokens (
  token_hash text primary key,
  nota_id uuid not null references public.po_notas(id) on delete cascade,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  closed_at timestamptz
);

create table if not exists public.nota_reads (
  id uuid primary key default gen_random_uuid(),
  nota_id uuid references public.po_notas(id) on delete set null,
  model text,
  status text not null default 'reading' check (status in ('reading', 'done', 'failed')),
  input_tokens int, output_tokens int,
  cost_usd numeric not null default 0,
  error text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
create index if not exists nota_reads_month on public.nota_reads (created_at);

-- who sees notas: Pemilik, Admin, anyone who sees costs or pays supplier bills; the person receiving sees the draft
-- they are making
create or replace function public.nota_can_see(p_nota uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select is_staff() and exists (select 1 from po_notas n where n.id = p_nota
    and (has_permission('view_costs') or has_permission('pay_supplier_bills') or is_owner_or_admin()
         or (n.status = 'draft' and n.created_by = auth.uid() and has_permission('manage_inventory'))))
$$;
revoke execute on function public.nota_can_see(uuid) from public, anon;
grant execute on function public.nota_can_see(uuid) to authenticated;
-- who may add a page: the person making the draft; a final nota (a photo added later): manage_inventory
create or replace function public.nota_can_add(p_nota uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select has_permission('manage_inventory') and exists (select 1 from po_notas n where n.id = p_nota
    and ((n.status = 'draft' and n.created_by = auth.uid()) or (n.status = 'final' and has_permission('view_costs'))))
$$;
revoke execute on function public.nota_can_add(uuid) from public, anon;
grant execute on function public.nota_can_add(uuid) to authenticated;

alter table public.po_notas enable row level security;
alter table public.po_nota_pages enable row level security;
alter table public.po_nota_lines enable row level security;
alter table public.po_receives enable row level security;
alter table public.nota_tokens enable row level security;
alter table public.nota_reads enable row level security;
revoke all on public.po_notas, public.po_nota_pages, public.po_nota_lines, public.po_receives, public.nota_tokens, public.nota_reads from anon, authenticated;
grant select on public.po_notas, public.po_nota_pages, public.po_nota_lines, public.po_receives, public.nota_reads to authenticated;
drop policy if exists "read po_notas" on public.po_notas;
create policy "read po_notas" on public.po_notas for select to authenticated using ((select nota_can_see(id)));
drop policy if exists "read po_nota_pages" on public.po_nota_pages;
create policy "read po_nota_pages" on public.po_nota_pages for select to authenticated using ((select nota_can_see(nota_id)));
drop policy if exists "read po_nota_lines" on public.po_nota_lines;
create policy "read po_nota_lines" on public.po_nota_lines for select to authenticated using ((select nota_can_see(nota_id)));
drop policy if exists "read po_receives" on public.po_receives;
create policy "read po_receives" on public.po_receives for select to authenticated
  using ((select is_staff()) and ((select has_permission('manage_inventory')) or (select has_permission('view_costs'))
                                 or (select has_permission('pay_supplier_bills'))));
drop policy if exists "read nota_reads" on public.nota_reads;
create policy "read nota_reads" on public.nota_reads for select to authenticated using ((select is_owner_or_admin()));

-- the files: bucket "attachments", folder notas/<nota id>/<page id>.<ext>
drop policy if exists "nota read" on storage.objects;
create policy "nota read" on storage.objects for select to authenticated
  using (bucket_id = 'attachments' and (storage.foldername(name))[1] = 'notas'
         and (storage.foldername(name))[2] ~ '^[0-9a-f-]{36}$' and public.nota_can_see(((storage.foldername(name))[2])::uuid));
drop policy if exists "nota write" on storage.objects;
create policy "nota write" on storage.objects for insert to authenticated
  with check (bucket_id = 'attachments' and (storage.foldername(name))[1] = 'notas'
              and (storage.foldername(name))[2] ~ '^[0-9a-f-]{36}$' and public.nota_can_add(((storage.foldername(name))[2])::uuid));
drop policy if exists "nota delete" on storage.objects;
create policy "nota delete" on storage.objects for delete to authenticated
  using (bucket_id = 'attachments' and (storage.foldername(name))[1] = 'notas'
         and (storage.foldername(name))[2] ~ '^[0-9a-f-]{36}$'
         and exists (select 1 from public.po_notas n where n.id = ((storage.foldername(name))[2])::uuid
                      and n.status = 'draft' and n.created_by = auth.uid()));

-- Start (or go on with) a nota for a receive window on a PO; also for a photo added later (PO page, Berkas)
create or replace function public.nota_start(p_po uuid) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare po purchase_orders%rowtype; v uuid;
begin
  if not has_permission('manage_inventory') then raise exception 'Not allowed'; end if;
  select * into po from purchase_orders where id = p_po;
  if not found then raise exception 'PO not found'; end if;
  if po.status in ('draft', 'cancelled') then raise exception 'Only a PO that was sent can be received'; end if;
  select id into v from po_notas where po_id = p_po and status = 'draft' and created_by = auth.uid()
     and created_at > now() - interval '1 day' order by created_at desc limit 1;
  if v is null then
    insert into po_notas (po_id, supplier_id, created_by) values (p_po, po.supplier_id, auth.uid()) returning id into v;
  end if;
  return v;
end $$;
revoke execute on function public.nota_start(uuid) from public, anon;
grant execute on function public.nota_start(uuid) to authenticated;

create or replace function public.nota_page_insert(p_nota uuid, p_path text, p_mime text, p_bytes int, p_via text, p_by uuid) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare v uuid;
declare v_status text;
begin
  select status into v_status from po_notas where id = p_nota for update;
  if v_status is null or (p_via = 'phone' and v_status <> 'draft') then raise exception 'Not allowed'; end if;
  if (select count(*) from po_nota_pages where nota_id = p_nota) >= 10 then raise exception 'A nota can have up to 10 pages'; end if;
  if p_path is null or p_path not like 'notas/' || p_nota::text || '/%' then raise exception 'Not allowed'; end if;
  -- the file must be there (a page row alone isn't a photo; review)
  if not exists (select 1 from storage.objects o where o.bucket_id = 'attachments' and o.name = p_path) then
    raise exception 'NOTA_NO_FILE';
  end if;
  insert into po_nota_pages (nota_id, path, mime, bytes, via, created_by) values (p_nota, p_path, p_mime, p_bytes, p_via, p_by)
  returning id into v;
  return v;
end $$;
revoke execute on function public.nota_page_insert(uuid, text, text, int, text, uuid) from public, anon, authenticated;

create or replace function public.nota_page_add(p_nota uuid, p_path text, p_mime text, p_bytes int) returns uuid
language plpgsql volatile security definer set search_path = public as $$
begin
  if not nota_can_add(p_nota) then raise exception 'Not allowed'; end if;
  return nota_page_insert(p_nota, p_path, p_mime, p_bytes, 'pc', auth.uid());
end $$;
revoke execute on function public.nota_page_add(uuid, text, text, int) from public, anon;
grant execute on function public.nota_page_add(uuid, text, text, int) to authenticated;

-- a page taken off a nota still being made (the file goes too, from the app)
create or replace function public.nota_page_remove(p_page uuid) returns text
language plpgsql volatile security definer set search_path = public as $$
declare v_path text;
begin
  perform 1 from po_notas n join po_nota_pages g on g.nota_id = n.id where g.id = p_page for update of n;
  delete from po_nota_pages g using po_notas n
   where g.id = p_page and n.id = g.nota_id and n.status = 'draft' and n.created_by = auth.uid()
  returning g.path into v_path;
  if v_path is null then raise exception 'Not allowed'; end if;
  return v_path;
end $$;
revoke execute on function public.nota_page_remove(uuid) from public, anon;
grant execute on function public.nota_page_remove(uuid) to authenticated;

-- QR for the phone: a token for this nota only, 15 minutes, upload only. Returns the token (kept only as a hash).
create or replace function public.nota_qr(p_nota uuid) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare v_token text; v_exp timestamptz := now() + interval '15 minutes';
begin
  if not has_permission('manage_inventory') or not exists (select 1 from po_notas where id = p_nota and status = 'draft' and created_by = auth.uid()) then
    raise exception 'Not allowed';
  end if;
  update nota_tokens set closed_at = now() where nota_id = p_nota and closed_at is null;
  v_token := translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/', '-_');
  insert into nota_tokens (token_hash, nota_id, created_by, expires_at)
  values (encode(extensions.digest(v_token, 'sha256'), 'hex'), p_nota, auth.uid(), v_exp);
  return jsonb_build_object('token', v_token, 'expires_at', v_exp, 'valid_seconds', 900);
end $$;
revoke execute on function public.nota_qr(uuid) from public, anon;
grant execute on function public.nota_qr(uuid) to authenticated;

-- The phone page (server function nota-upload, service role only): what the token is for, and adding a page
create or replace function public.nota_token_nota(p_token text) returns uuid
language sql stable security definer set search_path = public as $$
  select t.nota_id from nota_tokens t join po_notas n on n.id = t.nota_id
   where t.token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex')
     and t.closed_at is null and t.expires_at > now() and n.status = 'draft'
$$;
revoke execute on function public.nota_token_nota(text) from public, anon, authenticated;

create or replace function public.nota_token_info(p_token text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v uuid := nota_token_nota(p_token);
begin
  if v is null then raise exception 'NOTA_TOKEN_INVALID'; end if;
  -- the PO number and supplier only: no prices on a page without a login
  return (select jsonb_build_object('nota_id', n.id, 'po_number', po.po_number, 'supplier', s.name,
                 'pages', (select count(*) from po_nota_pages g where g.nota_id = n.id), 'timezone', shop_tz(),
                 'expires_at', (select t.expires_at from nota_tokens t where t.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')))
            from po_notas n join suppliers s on s.id = n.supplier_id left join purchase_orders po on po.id = n.po_id where n.id = v);
end $$;
revoke execute on function public.nota_token_info(text) from public, anon, authenticated;
grant execute on function public.nota_token_info(text) to service_role;

create or replace function public.nota_token_add_page(p_token text, p_path text, p_mime text, p_bytes int) returns uuid
language plpgsql volatile security definer set search_path = public as $$
declare v uuid := nota_token_nota(p_token); v_by uuid;
begin
  if v is null then raise exception 'NOTA_TOKEN_INVALID'; end if;
  select created_by into v_by from nota_tokens where token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex');
  return nota_page_insert(v, p_path, p_mime, p_bytes, 'phone', v_by);
end $$;
revoke execute on function public.nota_token_add_page(text, text, text, int) from public, anon, authenticated;
grant execute on function public.nota_token_add_page(text, text, text, int) to service_role;

-- Claude reads a nota (server function nota-read, called with the person's login): checks and starts a read
create or replace function public.nota_read_begin(p_nota uuid) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare s nota_settings%rowtype; n po_notas%rowtype; v_usd numeric; v_read uuid;
begin
  if not has_permission('manage_inventory') then raise exception 'Not allowed'; end if;
  select * into n from po_notas where id = p_nota for update;
  if not found or not (n.created_by = auth.uid() or is_owner_or_admin()) or n.status <> 'draft' then raise exception 'Not allowed'; end if;
  select * into s from nota_settings;
  if not found or not s.read_on then raise exception 'NOTA_READ_OFF'; end if;
  select coalesce(sum(cost_usd), 0) into v_usd from nota_reads where created_at >= shop_start(date_trunc('month', local_date())::date);
  if v_usd * s.idr_per_usd >= s.monthly_cap_idr then raise exception 'NOTA_READ_LIMIT'; end if;
  if not exists (select 1 from po_nota_pages where nota_id = p_nota) then raise exception 'NOTA_NO_PAGES'; end if;
  if exists (select 1 from nota_reads where nota_id = p_nota and status = 'reading' and created_at > now() - interval '2 minutes') then
    raise exception 'NOTA_READ_BUSY';
  end if;
  if (select count(*) from nota_reads where nota_id = p_nota) >= 3 then raise exception 'NOTA_READ_MAX'; end if;
  -- an estimate is counted against the month until the real cost comes back
  insert into nota_reads (nota_id, model, created_by, cost_usd) values (p_nota, s.model, auth.uid(), 0.03) returning id into v_read;
  update po_notas set read_status = 'reading' where id = p_nota;
  return jsonb_build_object('read_id', v_read, 'model', s.model,
    'pages', (select jsonb_agg(jsonb_build_object('path', g.path, 'mime', g.mime) order by g.created_at) from po_nota_pages g where g.nota_id = p_nota),
    'supplier', (select name from suppliers where id = n.supplier_id),
    'po_number', (select po_number from purchase_orders where id = n.po_id),
    'lines', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'part_number', coalesce(i.part_number, ci.code),
                     'qty', i.qty_ordered - i.qty_cancelled) order by i.created_at)
               from purchase_order_items i left join catalog_items ci on ci.id = i.catalog_item_id
              where i.po_id = n.po_id and i.qty_cancelled < i.qty_ordered), '[]'));
end $$;
revoke execute on function public.nota_read_begin(uuid) from public, anon;
grant execute on function public.nota_read_begin(uuid) to authenticated;

create or replace function public.nota_try_date(p text) returns date
language plpgsql immutable as $$
begin
  if p !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
  return p::date;
exception when others then return null;
end $$;
revoke execute on function public.nota_try_date(text) from public, anon, authenticated;

create or replace function public.nota_read_finish(p_read uuid, p_status text, p_model text, p_in int, p_out int, p_cost numeric,
                                                   p_result jsonb, p_error text) returns void
language plpgsql volatile security definer set search_path = public as $$
declare v_nota uuid; v_ok boolean := p_status = 'done'; v_total numeric; v_date date;
begin
  -- a failed read keeps the estimate when nothing better is known (the call may have been charged; review)
  update nota_reads set status = case when v_ok then 'done' else 'failed' end, model = coalesce(p_model, model),
         input_tokens = p_in, output_tokens = p_out,
         cost_usd = case when v_ok then greatest(coalesce(p_cost, 0), 0) else greatest(coalesce(p_cost, 0), cost_usd) end,
         error = left(p_error, 1000), finished_at = now()
   where id = p_read and status = 'reading'
  returning nota_id into v_nota;
  if v_nota is null then return; end if;
  v_date := case when v_ok then nota_try_date(p_result->>'date') end;
  if v_date > local_date() or v_date < local_date() - 400 then v_date := null; end if;
  v_total := case when v_ok and (p_result->>'total') ~ '^\d{1,12}(\.\d+)?$' then round((p_result->>'total')::numeric) end;
  update po_notas set read_status = case when v_ok then 'done' else 'failed' end,
         read = case when v_ok then p_result else read end, read_model = p_model, read_at = now(),
         nota_no = case when v_ok then coalesce(nota_no, nullif(left(btrim(p_result->>'nota_no'), 100), '')) else nota_no end,
         nota_date = coalesce(nota_date, v_date), amount = coalesce(amount, v_total)
   where id = v_nota and status = 'draft';
end $$;
revoke execute on function public.nota_read_finish(uuid, text, text, int, int, numeric, jsonb, text) from public, anon, authenticated;
grant execute on function public.nota_read_finish(uuid, text, text, int, int, numeric, jsonb, text) to service_role;

-- What doesn't match (never blocks): the nota's total vs the lines received, a line's price or qty vs the PO, the
-- supplier, a nota number already used on another PO of that supplier.
-- p_lines: [{id, qty}] being received now.
create or replace function public.nota_warnings(p_nota uuid, p_lines jsonb, p_nota_no text, p_amount numeric) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare n po_notas%rowtype; v_po purchase_orders%rowtype; v_base numeric := 0; v_tax numeric := 0; v_total numeric;
        w jsonb := '[]'; r record; v_no text := lower(regexp_replace(coalesce(p_nota_no, ''), '\s+', '', 'g')); v_other text;
begin
  if not (has_permission('manage_inventory') or has_permission('view_costs')) then raise exception 'Not allowed'; end if;
  select * into n from po_notas where id = p_nota;
  if not found then return w; end if;
  -- the lines being received, at PO prices (PPN once over the taxed lines, as the supplier's faktur)
  for r in select i.*, (x->>'qty')::numeric as q, po.tax_rate from jsonb_array_elements(coalesce(p_lines, '[]')) x
            join purchase_order_items i on i.id = (x->>'id')::uuid join purchase_orders po on po.id = i.po_id
           where i.po_id = n.po_id loop
    v_base := v_base + round(r.cost * r.q);
    if r.taxable then v_tax := v_tax + r.cost * r.q * r.tax_rate / 100; end if;
  end loop;
  v_total := v_base + round(v_tax);
  if p_amount is not null and abs(p_amount - v_total) >= 1 then
    w := w || jsonb_build_object('code', 'total', 'nota', p_amount, 'po', v_total);
  end if;
  -- what Claude read: each nota line it matched to a PO line
  if n.read is not null then
    for r in select x as nl, i.name, i.cost, i.taxable, po.tax_rate, (y->>'qty')::numeric as q
               from jsonb_array_elements(coalesce(n.read->'lines', '[]')) x
               join purchase_order_items i on i.id::text = x->>'po_line_id'
               join purchase_orders po on po.id = i.po_id
               left join jsonb_array_elements(coalesce(p_lines, '[]')) y on (y->>'id') = x->>'po_line_id' loop
      if (r.nl->>'price') ~ '^\d+(\.\d+)?$'
         and abs((r.nl->>'price')::numeric - r.cost) >= 1
         and abs((r.nl->>'price')::numeric - round(r.cost * (1 + case when r.taxable then r.tax_rate else 0 end / 100))) >= 1 then
        w := w || jsonb_build_object('code', 'price', 'what', r.name, 'nota', (r.nl->>'price')::numeric, 'po', r.cost);
      end if;
      if (r.nl->>'qty') ~ '^\d+(\.\d+)?$' and r.q is not null and (r.nl->>'qty')::numeric <> r.q then
        w := w || jsonb_build_object('code', 'qty', 'what', r.name, 'nota', (r.nl->>'qty')::numeric, 'po', r.q);
      end if;
    end loop;
    if (n.read->>'supplier_matches') = 'false' then
      w := w || jsonb_build_object('code', 'supplier', 'nota', n.read->>'supplier', 'po', (select name from suppliers where id = n.supplier_id));
    end if;
  end if;
  -- the same nota number on another PO of this supplier
  if v_no <> '' then
    select po.po_number into v_other from purchase_order_items i join purchase_orders po on po.id = i.po_id
     where po.supplier_id = n.supplier_id and po.id is distinct from n.po_id
       and lower(regexp_replace(coalesce(i.supplier_invoice_no, ''), '\s+', '', 'g')) = v_no
       and not exists (select 1 from po_nota_lines l where l.nota_id = p_nota and l.po_item_id = i.id)
     order by i.delivered_at desc nulls last limit 1;
    if v_other is null then
      select coalesce(po.po_number, '?') into v_other from po_notas o left join purchase_orders po on po.id = o.po_id
       where o.id <> p_nota and o.status = 'final' and o.supplier_id = n.supplier_id and o.po_id is distinct from n.po_id
         and lower(regexp_replace(coalesce(o.nota_no, ''), '\s+', '', 'g')) = v_no limit 1;
    end if;
    if v_other is not null then w := w || jsonb_build_object('code', 'dup_no', 'nota', p_nota_no, 'po', v_other); end if;
  end if;
  -- prices only for people who see costs (review)
  if not (has_permission('view_costs') or has_permission('pay_supplier_bills')) then
    w := coalesce((select jsonb_agg(case when e->>'code' in ('total', 'price') then e - 'nota' - 'po' else e end) from jsonb_array_elements(w) e), '[]');
  end if;
  return w;
end $$;
revoke execute on function public.nota_warnings(uuid, jsonb, text, numeric) from public, anon;
grant execute on function public.nota_warnings(uuid, jsonb, text, numeric) to authenticated;

-- ---------- receiving: one call for the lines received together, with their nota ----------
-- deliver_po_item now returns the line that took the delivery (the rest can split into its own line), and is only
-- reached by a person through po_receive_lines while a nota photo is required
drop function if exists public.deliver_po_item(uuid, numeric, date, text, date, date);
create function public.deliver_po_item(p_item uuid, p_qty numeric, p_delivered date DEFAULT NULL::date, p_invoice_no text DEFAULT NULL::text, p_invoice_date date DEFAULT NULL::date, p_due date DEFAULT NULL::date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare l purchase_order_items%rowtype; v_day date := coalesce(p_delivered, local_date()); v_line uuid := p_item;
begin
  if auth.uid() is not null and not has_permission('manage_inventory') then raise exception 'Not allowed'; end if;
  -- 154b: a person receives through the receive window, which needs the supplier's nota (or Pemilik/Admin's reason)
  if auth.uid() is not null and coalesce((select required from nota_settings), false)
     and coalesce(current_setting('axle.nota_ok', true), '') <> '1' then
    raise exception 'Take a photo of the supplier''s nota first (Terima part)';
  end if;
  if p_qty is null or p_qty <= 0 then raise exception 'Enter a quantity delivered'; end if;
  select * into l from purchase_order_items where id = p_item for update;
  if not found then raise exception 'PO line not found'; end if;
  -- the rest arriving in another month or on another supplier invoice: its own line (151, review 54)
  if l.qty_delivered > 0 and l.delivered_at is not null
     and (date_trunc('month', l.delivered_at) <> date_trunc('month', v_day)
          or (nullif(btrim(p_invoice_no), '') is not null and l.supplier_invoice_no is not null
              and lower(btrim(p_invoice_no)) <> lower(btrim(l.supplier_invoice_no)))) then
    v_line := po_line_split_rest(p_item);
  end if;
  update purchase_order_items set qty_delivered = qty_delivered + p_qty, delivered_at = v_day,
    supplier_invoice_no = coalesce(nullif(btrim(p_invoice_no), ''), supplier_invoice_no), invoice_date = coalesce(p_invoice_date, invoice_date),
    payment_due = coalesce(p_due, payment_due)
  where id = v_line;
  return v_line;
end $function$;
-- (review) receiving goes through po_receive_lines only: the older ways are closed to logins
revoke execute on function public.deliver_po_item(uuid, numeric, date, text, date, date) from public, anon, authenticated;
grant execute on function public.deliver_po_item(uuid, numeric, date, text, date, date) to service_role;
revoke execute on function public.po_receive(uuid, numeric, numeric, date, text, date, date) from public, anon, authenticated;
grant execute on function public.po_receive(uuid, numeric, numeric, date, text, date, date) to service_role;
revoke execute on function public.mark_po_items_delivered(uuid[], date, text, date, date) from public, anon, authenticated;
grant execute on function public.mark_po_items_delivered(uuid[], date, text, date, date) to service_role;

-- p_lines: [{id, qty, expect}] (expect = the quantity received the window showed: a second tap or an old page is
-- refused). p_nota: the nota being made in this window, or a nota already confirmed for this supplier (one nota for
-- several POs). Without a nota while it is required: Pemilik/Admin with a reason (p_override), and p_advisor_fault.
create or replace function public.po_receive_lines(p_po uuid, p_lines jsonb, p_delivered date, p_invoice_no text default null,
                                                   p_invoice_date date default null, p_due date default null, p_nota uuid default null,
                                                   p_amount numeric default null, p_override text default null,
                                                   p_advisor_fault boolean default false) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare po purchase_orders%rowtype; n po_notas%rowtype; x jsonb; l purchase_order_items%rowtype; v_line uuid; v_q numeric;
        v_done jsonb := '[]'; v_rcv uuid := gen_random_uuid(); v_reason text := nullif(btrim(p_override), ''); v_errors jsonb := '[]';
        v_req boolean := coalesce((select required from nota_settings), false); v_warn jsonb;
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
  if p_nota is not null then
    select * into n from po_notas where id = p_nota for update;
    if not found then raise exception 'Nota not found'; end if;
    if n.supplier_id <> po.supplier_id then raise exception 'This nota is from another supplier'; end if;
    if n.status = 'draft' and n.created_by is distinct from auth.uid() then raise exception 'Not allowed'; end if;
    if n.status = 'final' and (not nota_can_see(n.id) or n.finalized_at < now() - interval '45 days') then raise exception 'Not allowed'; end if;
    if not exists (select 1 from po_nota_pages where nota_id = p_nota) then raise exception 'NOTA_REQUIRED'; end if;
    v_reason := null;
  elsif v_req then
    if v_reason is null then raise exception 'NOTA_REQUIRED'; end if;
    if not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can receive without a nota photo'; end if;
    if char_length(v_reason) < 5 then raise exception 'Write why there is no nota photo'; end if;
  end if;
  v_warn := case when p_nota is not null and n.status = 'draft' then nota_warnings(p_nota, p_lines, p_invoice_no, p_amount) end;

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
    v_done := v_done || jsonb_build_object('id', v_line, 'qty', v_q);
    if p_nota is not null then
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

  if p_nota is not null and n.status = 'draft' then
    update po_notas set status = 'final', nota_no = coalesce(nullif(left(btrim(p_invoice_no), 100), ''), nota_no),
           nota_date = coalesce(p_invoice_date, nota_date, p_delivered), amount = coalesce(round(p_amount), amount),
           warnings = coalesce(v_warn, '[]'), finalized_by = auth.uid(), finalized_at = now()
     where id = p_nota;
    update nota_tokens set closed_at = now() where nota_id = p_nota and closed_at is null;
  end if;
  insert into po_receives (id, po_id, nota_id, override_reason, advisor_fault, delivered_on, lines, received_by)
  values (v_rcv, p_po, p_nota, left(v_reason, 300), v_reason is not null and coalesce(p_advisor_fault, false), p_delivered, v_done, auth.uid());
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
  return jsonb_build_object('receive_id', v_rcv, 'lines', jsonb_array_length(v_done), 'warnings', coalesce(v_warn, '[]'));
end $$;
revoke execute on function public.po_receive_lines(uuid, jsonb, date, text, date, date, uuid, numeric, text, boolean) from public, anon;
grant execute on function public.po_receive_lines(uuid, jsonb, date, text, date, date, uuid, numeric, text, boolean) to authenticated;

-- A nota photo added later to a receive made without one (PO page, Berkas)
create or replace function public.nota_attach_receive(p_receive uuid, p_nota uuid, p_nota_no text default null, p_nota_date date default null,
                                                      p_amount numeric default null) returns void
language plpgsql volatile security definer set search_path = public as $$
declare r po_receives%rowtype; n po_notas%rowtype; x jsonb;
begin
  if not has_permission('manage_inventory') then raise exception 'Not allowed'; end if;
  select * into r from po_receives where id = p_receive for update;
  if not found or r.nota_id is not null then raise exception 'This receive already has its nota'; end if;
  select * into n from po_notas where id = p_nota for update;
  if not found or n.supplier_id <> (select supplier_id from purchase_orders where id = r.po_id) then raise exception 'Nota not found'; end if;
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
  update po_receives set nota_id = p_nota where id = p_receive;
end $$;
revoke execute on function public.nota_attach_receive(uuid, uuid, text, date, numeric) from public, anon;
grant execute on function public.nota_attach_receive(uuid, uuid, text, date, numeric) to authenticated;

-- Notas already confirmed for a supplier lately (one nota for several POs: pick it instead of a new photo)
create or replace function public.nota_recent(p_supplier uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'nota_no', n.nota_no, 'nota_date', n.nota_date, 'amount', n.amount,
           'pages', (select count(*) from po_nota_pages g where g.nota_id = n.id),
           'first_page', (select g.path from po_nota_pages g where g.nota_id = n.id order by g.created_at limit 1),
           'pos', (select jsonb_agg(distinct po.po_number) from po_nota_lines l join purchase_order_items i on i.id = l.po_item_id
                     join purchase_orders po on po.id = i.po_id where l.nota_id = n.id)) order by n.finalized_at desc), '[]')
    from (select * from po_notas where supplier_id = p_supplier and status = 'final' and finalized_at > now() - interval '45 days'
           and nota_can_see(id) order by finalized_at desc limit 10) n
$$;
revoke execute on function public.nota_recent(uuid) from public, anon;
grant execute on function public.nota_recent(uuid) to authenticated;

-- The PO page's "Berkas" box: its notas (pages, number, amount) and receives without a nota
create or replace function public.po_berkas(p_po uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_money boolean := has_permission('view_costs') or has_permission('pay_supplier_bills');
begin
  if not is_staff() or not (has_permission('manage_inventory') or v_money) then raise exception 'Not allowed'; end if;
  return jsonb_build_object(
    'notas', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'nota_no', n.nota_no, 'nota_date', n.nota_date,
               'amount', case when v_money then n.amount end, 'warnings', case when v_money then n.warnings end,
               'check_status', n.check_status, 'finalized_at', n.finalized_at,
               'by', (select name from profiles where id = n.finalized_by),
               'pages', case when nota_can_see(n.id) then (select jsonb_agg(jsonb_build_object('id', g.id, 'path', g.path, 'mime', g.mime) order by g.created_at)
                                                            from po_nota_pages g where g.nota_id = n.id) end,
               'other_pos', (select jsonb_agg(distinct po.po_number) from po_nota_lines l2 join purchase_order_items i2 on i2.id = l2.po_item_id
                               join purchase_orders po on po.id = i2.po_id where l2.nota_id = n.id and po.id <> p_po))
             order by n.finalized_at)
        from po_notas n where n.status = 'final' and exists (select 1 from po_nota_lines l join purchase_order_items i on i.id = l.po_item_id
                                                             where l.nota_id = n.id and i.po_id = p_po)), '[]'),
    'missing', coalesce((select jsonb_agg(jsonb_build_object('receive_id', r.id, 'delivered_on', r.delivered_on, 'reason', r.override_reason,
               'advisor_fault', r.advisor_fault, 'by', (select name from profiles where id = r.received_by), 'lines', jsonb_array_length(r.lines))
             order by r.received_at)
        from po_receives r where r.po_id = p_po and r.nota_id is null and r.override_reason is not null), '[]'));
end $$;
revoke execute on function public.po_berkas(uuid) from public, anon;
grant execute on function public.po_berkas(uuid) to authenticated;

-- ============================================================================================================
-- F. Month-end check per supplier (Tagihan PT)
-- ============================================================================================================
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
        where n.status = 'final' and exists (select 1 from po_nota_lines l join purchase_order_items i on i.id = l.po_item_id
                                              where l.nota_id = n.id and i.delivered_at >= m0 and i.delivered_at < m1)) x), '[]'),
    'missing', coalesce((select jsonb_agg(jsonb_build_object('receive_id', r.id, 'po_id', po.id, 'po_number', po.po_number, 'supplier', s.name,
               'delivered_on', r.delivered_on, 'reason', r.override_reason, 'payer', po.paid_by_name, 'book', po.paid_by_book) order by s.name, r.delivered_on)
        from po_receives r join purchase_orders po on po.id = r.po_id join suppliers s on s.id = po.supplier_id
       where r.nota_id is null and r.override_reason is not null and r.delivered_on >= m0 and r.delivered_on < m1), '[]'));
end $$;
revoke execute on function public.pt_notas(date) from public, anon;
grant execute on function public.pt_notas(date) to authenticated;

create or replace function public.nota_set_check(p_nota uuid, p_status text, p_note text default null) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  if not (is_owner_or_admin() or has_permission('pay_supplier_bills')) then raise exception 'Not allowed'; end if;
  if p_status is not null and p_status not in ('cocok', 'beda') then raise exception 'Unknown check'; end if;
  if p_status = 'beda' and nullif(btrim(p_note), '') is null then raise exception 'Write what is different'; end if;
  update po_notas set check_status = p_status, check_note = case when p_status is null then null else nullif(left(btrim(p_note), 300), '') end,
         checked_by = case when p_status is null then null else auth.uid() end, checked_at = case when p_status is null then null else now() end
   where id = p_nota and status = 'final';
  if not found then raise exception 'Nota not found'; end if;
end $$;
revoke execute on function public.nota_set_check(uuid, text, text) from public, anon;
grant execute on function public.nota_set_check(uuid, text, text) to authenticated;

-- ============================================================================================================
-- G. The incentive per person per month
-- ============================================================================================================
create table if not exists public.incentive_strikes (
  appointment_id uuid primary key references public.appointments(id) on delete cascade,
  reason text not null check (char_length(reason) between 1 and 300),
  struck_by uuid references public.profiles(id) on delete set null,
  struck_at timestamptz not null default now()
);
create table if not exists public.incentive_locks (
  month date primary key,
  locked_by uuid references public.profiles(id) on delete set null,
  locked_at timestamptz not null default now()
);
create table if not exists public.incentive_months (
  month date not null references public.incentive_locks(month) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  result jsonb not null,
  primary key (month, user_id)
);
alter table public.incentive_strikes enable row level security;
alter table public.incentive_locks enable row level security;
alter table public.incentive_months enable row level security;
revoke all on public.incentive_strikes, public.incentive_locks, public.incentive_months from anon, authenticated;

-- every booking of the month (by its booked day), whoever made it, with each condition
drop function if exists public.incentive_bookings(date);
create function public.incentive_bookings(p_month date)
returns table (appointment_id uuid, user_id uuid, booked_on date, start_time timestamptz, created_at timestamptz,
               plate text, company text, contacted_name text, contacted_at timestamptz,
               ok_ahead boolean, ok_no_open boolean, ok_arrived boolean, ok_contacted boolean, ok_status boolean,
               struck boolean, strike_reason text, counts boolean, duplicate boolean)
language sql stable security definer set search_path = public as $$
  with s as (select booking_min_hours from incentive_settings),
  m as (select date_trunc('month', p_month)::date as m0),
  a as (
    select ap.*, (ap.start_time at time zone shop_tz())::date as day, coalesce(ap.counted_from, ap.created_at) as made
      from appointments ap, m
     where ap.start_time >= shop_start(m.m0) and ap.start_time < shop_start((m.m0 + interval '1 month')::date)
       and ap.created_by is not null and ap.vehicle_id is not null),
  x as (
    select a.*, v.plate, c.display_name as company, st.appointment_id is not null as struck, st.reason as strike_reason,
      (a.made at time zone shop_tz())::date < a.day or a.made <= a.start_time - make_interval(mins => (s.booking_min_hours * 60)::int) as ahead,
      -- the truck came that day, after the booking was made (km in first entered then)
      exists (select 1 from repair_orders r where r.vehicle_id = a.vehicle_id and r.km_in_at is not null
                and r.km_in_at >= a.made and (r.km_in_at at time zone shop_tz())::date = a.day) as arrived,
      -- "Dihubungi" filled, and written down before the booked time
      a.contacted_name is not null and a.contacted_at is not null and coalesce(a.contacted_recorded_at, a.made) <= a.start_time as contacted
      from a join vehicles v on v.id = a.vehicle_id left join customers c on c.id = v.customer_id
      left join incentive_strikes st on st.appointment_id = a.id cross join s),
  y as (
    select x.*, x.ahead and not x.open_job_at_create and x.arrived and x.contacted and x.status not in ('cancelled', 'no_show') and not x.struck as ok
      from x),
  -- one booking per truck per day (the first that counts)
  z as (select y.*, row_number() over (partition by y.vehicle_id, y.day order by y.ok desc, y.made, y.id) as rn from y)
  select z.id, z.created_by, z.day, z.start_time, z.made, z.plate, z.company, z.contacted_name, z.contacted_at,
         z.ahead, not z.open_job_at_create, z.arrived, z.contacted, z.status not in ('cancelled', 'no_show'), z.struck, z.strike_reason,
         z.ok and z.rn = 1, z.ok and z.rn > 1
    from z
$$;
revoke execute on function public.incentive_bookings(date) from public, anon, authenticated;

-- the people of a month: switched on now, or switched off but with bookings or documents in that month
create or replace function public.incentive_month_people(p_month date) returns setof uuid
language sql stable security definer set search_path = public as $$
  select p.user_id from incentive_people p
   where p.active
      or exists (select 1 from incentive_docs d where d.issued_by = p.user_id and d.month = date_trunc('month', p_month)::date)
      or exists (select 1 from incentive_bookings(p_month) b where b.user_id = p.user_id)
$$;
revoke execute on function public.incentive_month_people(date) from public, anon, authenticated;

-- one person's month, worked out now (not stored)
create or replace function public.incentive_compute(p_month date, p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare s incentive_settings%rowtype; m0 date := date_trunc('month', p_month)::date; v_n int; v_prev int; v_docs int; v_err int;
        v_rate numeric; v_book numeric; v_clean numeric;
begin
  select * into s from incentive_settings;
  select count(*) filter (where counts) into v_n from incentive_bookings(m0) where user_id = p_user;
  select count(*) filter (where counts) into v_prev from incentive_bookings((m0 - interval '1 month')::date) where user_id = p_user;
  select count(*), count(*) filter (where jsonb_array_length(d.errors) > 0) into v_docs, v_err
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
                                'spike', s.spike_multiplier, 'changed_at', s.updated_at, 'paper', s.paper_mode),
    'booking_list', coalesce((select jsonb_agg(to_jsonb(b) - 'user_id' order by b.start_time) from incentive_bookings(m0) b where b.user_id = p_user), '[]'),
    'error_list', coalesce((select jsonb_agg(jsonb_build_object('kind', d.kind, 'issued_at', d.issued_at, 'errors', d.errors,
                     'ro_id', d.ro_id, 'job_number', r.job_number, 'invoice_no', r.invoice_no, 'po_id', d.po_id, 'po_number', po.po_number)
                     order by d.issued_at)
                   from incentive_docs d left join repair_orders r on r.id = d.ro_id left join purchase_orders po on po.id = d.po_id
                  where d.issued_by = p_user and d.month = m0 and jsonb_array_length(d.errors) > 0), '[]'),
    'error_counts', coalesce((select jsonb_object_agg(code, n) from (select e->>'code' as code, count(*) as n
                     from incentive_docs d, jsonb_array_elements(d.errors) e where d.issued_by = p_user and d.month = m0 group by 1) z), '{}'));
end $$;
revoke execute on function public.incentive_compute(date, uuid) from public, anon, authenticated;

-- a person's month: as locked, or worked out now
create or replace function public.incentive_person(p_month date, p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m0 date := date_trunc('month', coalesce(p_month, local_date()))::date; v jsonb;
begin
  if not (is_owner_or_admin() or (p_user = auth.uid() and is_staff())) then raise exception 'Not allowed'; end if;
  select result into v from incentive_months where month = m0 and user_id = p_user;
  if v is not null then
    return v || jsonb_build_object('locked', true, 'locked_at', (select locked_at from incentive_locks where month = m0));
  end if;
  return incentive_compute(m0, p_user) || jsonb_build_object('locked', exists (select 1 from incentive_locks where month = m0));
end $$;
revoke execute on function public.incentive_person(date, uuid) from public, anon;
grant execute on function public.incentive_person(date, uuid) to authenticated;

-- the dashboard card: one's own month (only while switched on); Pemilik/Admin: everyone on
create or replace function public.incentive_card(p_month date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m0 date := date_trunc('month', coalesce(p_month, local_date()))::date;
begin
  if not is_staff() then return null; end if;
  if is_owner_or_admin() then
    return jsonb_build_object('month', m0, 'people', coalesce((select jsonb_agg(incentive_person(m0, p.user_id) - 'booking_list' - 'error_list'
               order by pr.name) from (select x as user_id from incentive_month_people(m0) x union select user_id from incentive_months where month = m0) p
              join profiles pr on pr.id = p.user_id), '[]'));
  end if;
  if not exists (select 1 from incentive_people where user_id = auth.uid() and active) then return null; end if;
  return jsonb_build_object('month', m0, 'people', jsonb_build_array(incentive_person(m0, auth.uid()) - 'booking_list'));
end $$;
revoke execute on function public.incentive_card(date) from public, anon;
grant execute on function public.incentive_card(date) to authenticated;

-- PO lines this month more than n % above the last price paid for the same catalog part (information only)
create or replace function public.incentive_price_watch(p_month date) returns jsonb
language sql stable security definer set search_path = public as $$
  with m as (select date_trunc('month', p_month)::date as m0), s as (select price_watch_pct as pct from incentive_settings),
  l as (
    select i.id, i.name, i.cost, i.catalog_item_id, po.id as po_id, po.po_number, po.ordered_at, sp.name as supplier,
           (select i2.cost from purchase_order_items i2 join purchase_orders p2 on p2.id = i2.po_id
             where i2.catalog_item_id = i.catalog_item_id and i2.id <> i.id and i2.cost > 0 and i2.qty_cancelled < i2.qty_ordered
               and p2.status <> 'cancelled' and p2.ordered_at < po.ordered_at
             order by p2.ordered_at desc limit 1) as last_cost
      from purchase_order_items i join purchase_orders po on po.id = i.po_id join suppliers sp on sp.id = po.supplier_id, m
     where i.catalog_item_id is not null and i.cost > 0 and i.qty_cancelled < i.qty_ordered and po.status <> 'cancelled'
       and po.ordered_at >= shop_start(m.m0) and po.ordered_at < shop_start((m.m0 + interval '1 month')::date))
  select coalesce(jsonb_agg(jsonb_build_object('line_id', l.id, 'name', l.name, 'po_id', l.po_id, 'po_number', l.po_number, 'supplier', l.supplier,
           'cost', l.cost, 'last_cost', l.last_cost, 'pct', round((l.cost - l.last_cost) * 100.0 / l.last_cost, 1)) order by l.ordered_at), '[]')
    from l, s where l.last_cost > 0 and l.cost > l.last_cost * (1 + s.pct / 100)
$$;
revoke execute on function public.incentive_price_watch(date) from public, anon, authenticated;

-- the Insentif tab (Pemilik/Admin)
create or replace function public.incentive_month(p_month date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m0 date := date_trunc('month', coalesce(p_month, local_date()))::date;
begin
  if not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can do this'; end if;
  return jsonb_build_object('month', m0,
    'locked', (select jsonb_build_object('at', l.locked_at, 'by', (select name from profiles where id = l.locked_by)) from incentive_locks l where l.month = m0),
    'can_lock', m0 < date_trunc('month', local_date())::date,
    'people', coalesce((select jsonb_agg(incentive_person(m0, p.user_id) order by pr.name)
                 from (select x as user_id from incentive_month_people(m0) x union select user_id from incentive_months where month = m0) p
                 join profiles pr on pr.id = p.user_id), '[]'),
    'staff', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'name', pr.name, 'role', r.name,
                 'on', coalesce((select active from incentive_people where user_id = pr.id), false)) order by pr.name)
                 from profiles pr join roles r on r.id = pr.role_id where pr.status = 'active' and r.name not in ('Fleet manager')), '[]'),
    'price_watch', incentive_price_watch(m0),
    'settings', (select to_jsonb(s) from incentive_settings s));
end $$;
revoke execute on function public.incentive_month(date) from public, anon;
grant execute on function public.incentive_month(date) to authenticated;

create or replace function public.incentive_strike(p_appointment uuid, p_reason text) returns void
language plpgsql volatile security definer set search_path = public as $$
declare v_day date;
begin
  if not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can do this'; end if;
  select date_trunc('month', start_time at time zone shop_tz())::date into v_day from appointments where id = p_appointment;
  if v_day is null then raise exception 'Booking not found'; end if;
  if (select created_by from appointments where id = p_appointment) = auth.uid()
     and not exists (select 1 from profiles p join roles r on r.id = p.role_id where p.id = auth.uid() and r.name = 'Owner') then
    raise exception 'Only the Owner can do this for your own login';
  end if;
  if exists (select 1 from incentive_locks where month = v_day) then raise exception 'This month is locked'; end if;
  if p_reason is null then
    delete from incentive_strikes where appointment_id = p_appointment;
  else
    if nullif(btrim(p_reason), '') is null then raise exception 'Write why it doesn''t count'; end if;
    insert into incentive_strikes (appointment_id, reason, struck_by) values (p_appointment, left(btrim(p_reason), 300), auth.uid())
    on conflict (appointment_id) do update set reason = excluded.reason, struck_by = auth.uid(), struck_at = now();
  end if;
end $$;
revoke execute on function public.incentive_strike(uuid, text) from public, anon;
grant execute on function public.incentive_strike(uuid, text) to authenticated;

-- Kunci bulan: the month's numbers are kept as they are now (a month that is over); Buka kunci undoes it
create or replace function public.incentive_lock(p_month date, p_lock boolean default true) returns void
language plpgsql volatile security definer set search_path = public as $$
declare m0 date := date_trunc('month', p_month)::date;
begin
  if not is_owner_or_admin() then raise exception 'Only the Owner or an Admin can do this'; end if;
  perform pg_advisory_xact_lock(62, extract(year from m0)::int * 12 + extract(month from m0)::int);
  if coalesce(p_lock, true) then
    if m0 >= date_trunc('month', local_date())::date then raise exception 'A month can be locked once it is over'; end if;
    if exists (select 1 from incentive_locks where month = m0) then raise exception 'This month is locked'; end if;
    insert into incentive_locks (month, locked_by) values (m0, auth.uid());
    insert into incentive_months (month, user_id, result)
    select m0, x, incentive_compute(m0, x) from incentive_month_people(m0) x;
  else
    delete from incentive_locks where month = m0;
  end if;
end $$;
revoke execute on function public.incentive_lock(date, boolean) from public, anon;
grant execute on function public.incentive_lock(date, boolean) to authenticated;
