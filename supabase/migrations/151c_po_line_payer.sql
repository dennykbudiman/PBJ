-- 151c (hotfix, run on staging and live on 24 Nov 2026 WITA): adding a line to a stock PO that a PT pays for failed
-- with 'record "new" has no field "paid_by_name"'. The PT-name check now runs only for the PO row itself.
-- Same function as 151 part 6 otherwise. Kept here so a fresh database matches live.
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
  -- bulk oil only: the PO's lines when the PT is named on it, a line when it is added or its part changes
  if exists (select 1 from purchase_order_items pi left join catalog_items ci on ci.id = pi.catalog_item_id
              where pi.po_id = v_po.id and pi.qty_cancelled < pi.qty_ordered and (v_po_row or pi.id = new.id)
                and not (coalesce(lower(ci.unit), '') in ('l', 'liter', 'litre')
                         or exists (select 1 from oil_drums d where d.catalog_item_id = pi.catalog_item_id))) then
    raise exception 'A stock PO paid by a PT is for bulk oil (a drum) only; put other parts on the job''s PO';
  end if;
  return null;
end $$;
