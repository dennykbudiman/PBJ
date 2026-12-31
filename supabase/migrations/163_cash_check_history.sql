-- Axle v2 · 163 Buku kas: every bank check is kept (Denny, 31 Dec 2026: "the check balance seems like its useless because
-- it doesnt have a check history")
--
-- 162 kept one check per month: a second one wrote over the first. From now on each check is its own row, with who, when,
-- the bank's balance and the book's balance as they were at that moment, and an optional note.
--   * The book's figure is not brought up to date later. When a line for that period is added, changed or cancelled
--     afterwards, the screen shows both: the difference then, and what the book says now.
--   * A check is never deleted: it is cancelled with a reason and can be put back, like the lines.
--   * The check already saved for a month becomes the first one in the list (162 didn't keep the book's figure, so it gets
--     the book as it is now for that day).
--
-- Owner only, as the rest of the book. The app of 162 keeps working on it, so this can run before the app is updated.
-- Run once, after 162. Safe to re-run.

-- ============================================================================================================
-- A. One row per check
-- ============================================================================================================
drop trigger if exists cash_checks_log on public.cash_checks;   -- (put back below: filling in the new columns isn't a change by anyone)
alter table public.cash_checks
  add column if not exists id uuid not null default gen_random_uuid(),
  add column if not exists as_of date,                          -- the day it is about: the day of the check, at the latest the month's end
  add column if not exists book numeric(16,0),                  -- the book's balance on that day, as it was when checked
  add column if not exists void_reason text check (char_length(void_reason) <= 200),
  add column if not exists void_at timestamptz,
  add column if not exists void_by uuid references public.profiles(id) on delete set null;

do $$ begin
  if not exists (select 1 from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
                  where c.conrelid = 'public.cash_checks'::regclass and c.contype = 'p' and a.attname = 'id') then
    alter table public.cash_checks drop constraint cash_checks_pkey;
    alter table public.cash_checks add constraint cash_checks_pkey primary key (id);
  end if;
end $$;
create index if not exists cash_checks_month on public.cash_checks (month, checked_at desc);

-- The book's balance at the end of a day (null before its first day)
create or replace function public.cash_balance_on(p_day date) returns numeric
language sql stable security definer set search_path = public as $$
  select s.opening + coalesce((select sum(case when l.direction = 'in' then l.amount else -l.amount end) from cash_lines l
                                where l.void_kind is null and l.on_date >= s.start_on and l.on_date <= p_day), 0)
    from cash_settings s where p_day >= s.start_on
$$;

update public.cash_checks k set as_of = x.d, book = coalesce(public.cash_balance_on(x.d), k.statement)
  from (select c.id, greatest(least(public.shop_day(c.checked_at), (c.month + interval '1 month')::date - 1), (select start_on from public.cash_settings)) as d
          from public.cash_checks c) x
 where x.id = k.id and k.book is null;
alter table public.cash_checks alter column as_of set not null, alter column book set not null;

-- The history of changes now goes by the check, not by its month
create or replace function public.cash_log() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_entity text := tg_argv[0]; v_id text; diff jsonb; skip text[] := array['updated_at', 'updated_by', 'name_key', 'checked_at', 'checked_by', 'void_at', 'void_by', 'src'];
begin
  v_id := case v_entity when 'settings' then 'settings' when 'file' then coalesce(to_jsonb(new), to_jsonb(old))->>'line_id' else coalesce(to_jsonb(new), to_jsonb(old))->>'id' end;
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
create trigger cash_checks_log after insert or update or delete on public.cash_checks for each row execute function public.cash_log('check');

-- ============================================================================================================
-- B. Saving, cancelling, putting back
-- ============================================================================================================
-- p_id: made in the browser, so a second try after a lost reply isn't written down twice.
drop function if exists public.cash_check_save(date, numeric, text);
create or replace function public.cash_check_save(p_month date, p_statement numeric, p_note text default null, p_id uuid default null) returns void
language plpgsql volatile security definer set search_path = public as $$
declare s cash_settings%rowtype; m date := date_trunc('month', p_month::timestamp)::date; v_day date;
begin
  perform cash_need_owner();
  select * into s from cash_settings;
  if not found then raise exception 'Start the cash book first'; end if;
  v_day := least(local_date(), (m + interval '1 month')::date - 1);
  if m is null or m > local_date() or v_day < s.start_on then raise exception 'Choose a month of the cash book'; end if;
  if p_statement is null then      -- "Hapus" in the app of 162
    update cash_checks set void_at = now(), void_by = auth.uid() where id = (select id from cash_checks where month = m and void_at is null order by checked_at desc, id limit 1);
    return;
  end if;
  if p_statement <> round(p_statement) or abs(p_statement) > 999999999999 then raise exception 'Enter the amount in whole rupiah'; end if;
  if char_length(btrim(p_note)) > 300 then raise exception 'Keep the note under 300 characters'; end if;
  insert into cash_checks (id, month, statement, note, as_of, book)
  values (coalesce(p_id, gen_random_uuid()), m, p_statement, nullif(btrim(p_note), ''), v_day, cash_balance_on(v_day))
  on conflict (id) do nothing;
end $$;

create or replace function public.cash_check_void(p_id uuid, p_reason text) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  perform cash_need_owner();
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'Write why the check is cancelled'; end if;
  if not exists (select 1 from cash_checks where id = p_id) then raise exception 'This check no longer exists'; end if;
  update cash_checks set void_reason = left(btrim(p_reason), 200), void_at = now(), void_by = auth.uid() where id = p_id and void_at is null;
end $$;

create or replace function public.cash_check_restore(p_id uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
begin
  perform cash_need_owner();
  update cash_checks set void_reason = null, void_at = null, void_by = null where id = p_id;
  if not found then raise exception 'This check no longer exists'; end if;
end $$;

-- ============================================================================================================
-- C. Reading: all checks of all months, newest first; and the month (cash_book, as in 162 but for its bank check)
-- ============================================================================================================
create or replace function public.cash_check_list() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform cash_need_owner();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'month', k.month, 'as_of', k.as_of, 'statement', k.statement, 'book', k.book,
                                      'book_now', cash_balance_on(k.as_of), 'note', k.note, 'by', p.name, 'at', k.checked_at,
                                      'void_at', k.void_at, 'void_by', v.name, 'void_reason', k.void_reason) order by k.checked_at desc, k.id), '[]'::jsonb)
            from cash_checks k left join profiles p on p.id = k.checked_by left join profiles v on v.id = k.void_by);
end $$;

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
  -- the month's latest bank check that wasn't cancelled: the statement against the book on the day it was about ("book"
  -- and "diff" as the book is now, "book_then" as it was when checked)
  select jsonb_build_object('id', k.id, 'statement', k.statement, 'note', k.note, 'by', p.name, 'at', k.checked_at, 'as_of', k.as_of,
                            'book', y.b, 'diff', y.b - k.statement, 'book_then', k.book) into v_check
    from (select * from cash_checks where month = m and void_at is null and as_of >= s.start_on order by checked_at desc, id limit 1) k
    left join profiles p on p.id = k.checked_by
    cross join lateral (select cash_balance_on(k.as_of) as b) y;
  return jsonb_build_object('started', true, 'today', v_today, 'month', m, 'first_month', v_first, 'start_on', s.start_on, 'start_opening', s.opening,
    'account_name', s.account_name, 'opening', v_open, 'total_in', v_in, 'total_out', v_out, 'closing', v_open + v_in - v_out, 'lines', v_lines,
    'check', v_check,
    'categories', (select jsonb_agg(jsonb_build_object('id', c.id, 'direction', c.direction, 'name', c.name, 'active', c.active,
                                      'used', (select count(*) from cash_lines l where l.category_id = c.id)) order by c.direction, c.position, c.created_at, c.name) from cash_categories c));
end $$;

-- ============================================================================================================
-- D. Rights
-- ============================================================================================================
revoke execute on function public.cash_log(), public.cash_balance_on(date) from public, anon, authenticated;
revoke execute on function public.cash_check_save(date, numeric, text, uuid), public.cash_check_void(uuid, text), public.cash_check_restore(uuid),
  public.cash_check_list(), public.cash_book(date) from public, anon;
grant execute on function public.cash_check_save(date, numeric, text, uuid), public.cash_check_void(uuid, text), public.cash_check_restore(uuid),
  public.cash_check_list(), public.cash_book(date) to authenticated;
