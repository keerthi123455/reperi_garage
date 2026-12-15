-- ════════════════════════════════════════════════════════════════════════
--  PUC certificate
--
--  The delivery partner on a PUC job uploads the customer's pollution
--  certificate (photo or PDF) on the delivery dashboard. The customer sees
--  it on that PUC booking in the app (View / Download) and gets a push
--  ("Your PUC certificate is ready") — sent by notify-on-db-change from the
--  existing pollution_booking UPDATE webhook.
--
--  ADD-ONLY: 3 new columns, 1 new private storage folder, its 2 access
--  rules and 2 functions. Nothing existing is changed or deleted.
--  Safe to run more than once.
-- ════════════════════════════════════════════════════════════════════════

-- 1) Where each PUC booking's certificate is kept
alter table public.pollution_booking
  add column if not exists certificate_path        text,
  add column if not exists certificate_valid_till  date,
  add column if not exists certificate_uploaded_at timestamptz;

-- 2) Private storage folder (opened only with short-lived links)
--    Files are named  <pollution_booking id>/<time>-<random>.<jpg|pdf>
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('puc-certificates', 'puc-certificates', false, 10485760,
        array['image/jpeg', 'image/png', 'application/pdf'])
on conflict (id) do nothing;

-- 3) Who may upload / open a certificate file
--    Upload: the delivery partner assigned to that PUC booking.
--    Open:   that partner, and the customer who booked it.
--    (Same idea as inspection_photo_access for inspection photos.)
create or replace function public.puc_certificate_access(p_name text, p_upload boolean)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_id text := split_part(coalesce(p_name, ''), '/', 1);
  v_me text;
  r    record;
begin
  if v_id = '' or p_name like '%..%' then return false; end if;
  select pb.user_id::text as user_id, pb.delivery_partner_id::text as partner_id
    into r
    from public.pollution_booking pb
   where pb.id::text = v_id;
  if not found then return false; end if;

  v_me := public.current_delivery_partner_id()::text;
  if p_upload then
    return coalesce(r.partner_id is not null and r.partner_id = v_me, false);
  end if;
  return coalesce(
           (auth.uid() is not null and r.user_id = auth.uid()::text)
        or (r.partner_id is not null and r.partner_id = v_me),
         false);
end $$;

do $$
begin
  if not exists (select 1 from pg_policies
                  where schemaname = 'storage' and tablename = 'objects'
                    and policyname = 'puc certificate upload by assigned partner') then
    create policy "puc certificate upload by assigned partner" on storage.objects
      for insert to authenticated
      with check (bucket_id = 'puc-certificates' and public.puc_certificate_access(name, true));
  end if;

  if not exists (select 1 from pg_policies
                  where schemaname = 'storage' and tablename = 'objects'
                    and policyname = 'puc certificate view by customer or partner') then
    create policy "puc certificate view by customer or partner" on storage.objects
      for select to authenticated
      using (bucket_id = 'puc-certificates' and public.puc_certificate_access(name, false));
  end if;
end $$;

-- 4) The delivery dashboard calls this after uploading the file: it checks
--    the job is theirs and the file is really there, then saves it on the
--    booking (which sends the customer's push via the webhook).
--    Uploading again replaces the certificate shown to the customer.
create or replace function public.delivery_puc_certificate(
  p_id         text,
  p_path       text,
  p_valid_till date default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me      text := public.current_delivery_partner_id()::text;
  v_partner text;
begin
  if v_me is null then raise exception 'Only delivery partners can do this'; end if;

  select pb.delivery_partner_id::text into v_partner
    from public.pollution_booking pb
   where pb.id::text = p_id;
  if not found then raise exception 'PUC booking not found'; end if;
  if v_partner is distinct from v_me then raise exception 'This PUC job is not assigned to you'; end if;

  if p_path is null or p_path not like (p_id || '/%') or p_path like '%..%' then
    raise exception 'Bad file name — please upload again';
  end if;
  if not exists (select 1 from storage.objects o
                  where o.bucket_id = 'puc-certificates' and o.name = p_path) then
    raise exception 'The file did not upload — please try again';
  end if;
  if p_valid_till is not null
     and (p_valid_till < current_date or p_valid_till > current_date + interval '3 years') then
    raise exception 'Check the valid-till date on the certificate';
  end if;

  update public.pollution_booking
     set certificate_path        = p_path,
         certificate_valid_till  = p_valid_till,
         certificate_uploaded_at = now()
   where id::text = p_id;
end $$;

revoke all on function public.delivery_puc_certificate(text, text, date) from public, anon;
grant execute on function public.delivery_puc_certificate(text, text, date) to authenticated;
