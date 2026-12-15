-- ════════════════════════════════════════════════════════════════════════
--  Add-ons: "Pay at delivery" (cash / UPI)
--
--  The customer approves an add-on in the app and picks "Pay at delivery"
--  (booking-api → chooseAddonCod: status 'Approved', payment_method 'cod').
--  Whoever hands the vehicle back collects it:
--    • garage app      (lib/widgets/garage_addons.dart)
--    • delivery partner (web/deliverydashboard.html)
--    • washer          (web/washerdashboard.html)
--  record_addon_collection then marks those add-ons 'Paid'. The existing
--  invoice_addon_changed trigger adds them to the bill (or makes the bill,
--  if it was waiting for them).
--
--  ADD-ONLY: 2 new columns and 3 new functions. Nothing existing is changed
--  or deleted. Safe to run more than once.
-- ════════════════════════════════════════════════════════════════════════

-- 1) How the add-on is being paid
alter table public.addon_services
  add column if not exists payment_method text,   -- 'cod' = pay at delivery (null = online)
  add column if not exists collected_via  text;   -- 'upi' | 'cash' once collected

-- 2) May the caller collect money for this booking? Same rules as
--    record_payment_collection: the delivery partner on it, the washer on
--    it, or the garage it's assigned to (the garage app passes its id).
create or replace function public._can_collect_for(p_booking_id text, p_admin_id text default null)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  r jsonb;
  v text;
begin
  select to_jsonb(b) into r from public.bookings b where b.id::text = p_booking_id;
  if r is null then return false; end if;

  if to_regprocedure('public.current_delivery_partner_id()') is not null then
    execute 'select public.current_delivery_partner_id()::text' into v;
    if v is not null and r->>'delivery_partner_id' = v then return true; end if;
  end if;
  if to_regprocedure('public.current_washer_id()') is not null then
    execute 'select public.current_washer_id()::text' into v;
    if v is not null and r->>'washer_id' = v then return true; end if;
  end if;
  return coalesce(p_admin_id is not null and r->>'assigned_to_admin_id' = p_admin_id, false);
end $$;

-- 3) Pay-at-delivery add-ons still to collect, per booking (only bookings
--    the caller may collect for). Used by the delivery dashboard, which
--    can't read addon_services directly.
create or replace function public.cod_addons_due(p_booking_ids text[], p_admin_id text default null)
returns table (booking_id text, amount integer, items integer, names text)
language sql
stable
security definer
set search_path = public
as $$
  select a.booking_id::text,
         coalesce(sum(a.price), 0)::integer,
         count(*)::integer,
         string_agg(a.package_name, ', ' order by a.created_at)
    from public.addon_services a
   where a.booking_id::text = any (coalesce(p_booking_ids, '{}'::text[]))
     and a.status = 'Approved'
     and a.payment_method = 'cod'
     and public._can_collect_for(a.booking_id::text, p_admin_id)
   group by a.booking_id
$$;

-- 4) Cash / UPI collected → those add-ons are Paid.
create or replace function public.record_addon_collection(
  p_booking_id text,
  p_method     text,
  p_admin_id   text default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  n integer;
begin
  if p_method not in ('upi', 'cash') then raise exception 'Choose UPI or cash'; end if;
  if not public._can_collect_for(p_booking_id, p_admin_id) then
    raise exception 'This booking is not assigned to you';
  end if;

  update public.addon_services
     set status         = 'Paid',
         payment_status = 'paid',
         paid_at        = now(),
         collected_via  = p_method
   where booking_id::text = p_booking_id
     and status = 'Approved'
     and payment_method = 'cod';
  get diagnostics n = row_count;

  if n = 0 then raise exception 'Nothing left to collect for add-ons on this booking'; end if;
  return n;
end $$;

grant execute on function public.cod_addons_due(text[], text) to anon, authenticated;
grant execute on function public.record_addon_collection(text, text, text) to anon, authenticated;
