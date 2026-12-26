-- «Bring»: Kopie der Seite Einkauf (shop = 'bring', eigener Produktkatalog und eigene Einkaufslisten), je Person im Profil ein-/ausschaltbar.
-- Gäste sehen weder Einkauf noch Bring (nur Gastronomie). Der Schlüssel «bring» ist für Gastronomien reserviert.
alter table public."lata-profiles" add column if not exists show_bring boolean not null default false;
grant update (show_bring) on public."lata-profiles" to authenticated;
alter policy shop_lists_select on public."lata-shop_lists" using (public.lata_is_user() and (shop not in ('einkauf', 'bring') or public.lata_is_member()) and (not is_private or owner_id = auth.uid()));
alter policy shop_lists_insert on public."lata-shop_lists" with check (public.lata_is_user() and (shop not in ('einkauf', 'bring') or public.lata_is_member()) and owner_id = auth.uid());
alter policy products_select on public."lata-products" using (public.lata_is_user() and (shop not in ('einkauf', 'bring') or public.lata_is_member()) and (not is_private or created_by = auth.uid()));
create or replace function public.lata_add_product_in(p_shop text, p_name text, p_note text, p_list uuid, p_users uuid[], p_private boolean default false) returns uuid
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); nm text := btrim(coalesce(p_name, '')); pid uuid; u uuid; users uuid[]; priv boolean := coalesce(p_private, false); plist uuid; lpriv boolean; lowner uuid; was_new boolean := false;
begin
  if not public.lata_is_user() then raise exception 'Nicht angemeldet'; end if;
  if p_shop not in ('einkauf', 'bring') and not exists (select 1 from public."lata-gastros" where key = p_shop) then raise exception 'Unbekannte Seite'; end if;
  if p_shop in ('einkauf', 'bring') and not public.lata_is_member() then raise exception 'NEED_FORBIDDEN'; end if;   -- Gäste: nur Gastronomie
  if char_length(nm) not between 1 and 80 then raise exception 'Name fehlt'; end if;
  if not public.lata_can_see_list(p_list) then raise exception 'NEED_FORBIDDEN'; end if;
  select id into pid from public."lata-products" where shop = p_shop and lower(btrim(name)) = lower(nm) and (case when priv then is_private and created_by = me else not is_private end);
  if pid is null then
    insert into public."lata-products" (shop, name, created_by, is_private) values (p_shop, nm, me, priv) on conflict do nothing returning id into pid;
    was_new := pid is not null;
    if pid is null then select id into pid from public."lata-products" where shop = p_shop and lower(btrim(name)) = lower(nm) and (case when priv then is_private and created_by = me else not is_private end); end if;
  end if;
  select list_id into plist from public."lata-products" where id = pid;
  if plist is null and p_list is not null then update public."lata-products" set list_id = p_list where id = pid; plist := p_list; end if;
  -- neues Gastronomie-Produkt ohne Angabe: Standard-Einkaufsliste der Gastronomie
  if plist is null and was_new and p_shop not in ('einkauf', 'bring') then
    select list_id into plist from public."lata-gastros" where key = p_shop;
    if plist is not null then update public."lata-products" set list_id = plist where id = pid; end if;
  end if;
  select is_private, owner_id into lpriv, lowner from public."lata-shop_lists" where id = plist;
  users := case when priv or p_users is null then array[me] else p_users end;
  foreach u in array users loop
    if not exists (select 1 from public."lata-profiles" where id = u) then raise exception 'Person nicht gefunden'; end if;
    insert into public."lata-wishes" (product_id, user_id, created_by, note, list_id, selected)
    values (pid, u, me, nullif(btrim(coalesce(p_note, '')), ''), case when plist is null then null when not coalesce(lpriv, false) or u = lowner then plist else null end, false)
    on conflict (product_id, user_id) do nothing;
  end loop;
  return pid;
end; $$;
create or replace function public.lata_set_product_list(p_product uuid, p_list uuid) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); pr record; lst record;
begin
  if not public.lata_is_user() then raise exception 'Nicht angemeldet'; end if;
  select * into pr from public."lata-products" where id = p_product;
  if found and pr.shop in ('einkauf', 'bring') and not public.lata_is_member() then raise exception 'NEED_FORBIDDEN'; end if;   -- Gäste: nur Gastronomie
  if not found or (pr.is_private and pr.created_by is distinct from me) then raise exception 'NEED_FORBIDDEN'; end if;
  if p_list is not null then
    select * into lst from public."lata-shop_lists" where id = p_list;
    if not found or not public.lata_can_see_list(p_list) or lst.shop <> pr.shop then raise exception 'NEED_FORBIDDEN'; end if;
  end if;
  update public."lata-products" set list_id = p_list where id = p_product;
  update public."lata-wishes" w set list_id = case when p_list is null then null when not lst.is_private or w.user_id = lst.owner_id then p_list else null end
  where w.product_id = p_product;
end; $$;
create or replace function public.lata_add_gastro(p_name text) returns text
language plpgsql security definer set search_path = public as $$
declare nm text := btrim(coalesce(p_name, '')); k text; n int := 1; lid uuid;
begin
  if not public.lata_is_admin() then raise exception 'Nur Admins'; end if;
  if char_length(nm) not between 1 and 60 then raise exception 'Name fehlt'; end if;
  k := left(coalesce(nullif(regexp_replace(lower(nm), '[^a-z0-9]+', '_', 'g'), ''), 'gastro'), 24);
  k := btrim(k, '_'); if char_length(k) < 2 then k := 'gastro'; end if;
  while exists (select 1 from public."lata-gastros" where key = k) or k in ('einkauf', 'bring') loop n := n + 1; k := left(k, 24) || '_' || n; end loop;
  insert into public."lata-shop_lists" (name, owner_id, is_private, shop) values (left(nm, 60), auth.uid(), false, k) returning id into lid;   -- eigene Standard-Einkaufsliste
  insert into public."lata-gastros" (key, name, enabled, list_id) values (k, nm, false, lid);
  return k;
end; $$;
-- Prüfen:
select column_name from information_schema.columns where table_schema = 'public' and table_name = 'lata-profiles' and column_name = 'show_bring';
