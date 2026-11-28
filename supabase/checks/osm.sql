-- Prüft die eigenen Daten aus OpenStreetMap (Migration 20261128160000_osm.sql): Übernahme aus den
-- Ladetabellen, Suche, Grenzen, Stadtteile, Kacheln und Rechte. Alles in einer Transaktion mit
-- Rollback; die Gebiete sind erfunden (Quadrate bei 0° N, 0° O, Gemeindeschlüssel 99…, PLZ 00001),
-- echte Daten in osm.* sind danach unverändert.
--
--   lokal:  docker exec -i supabase_db_stadtsammeln psql -U postgres -X -q -f - < supabase/checks/osm.sql
--   Cloud:  supabase db query --linked -f supabase/checks/osm.sql
--
-- Ergebnis: eine Zeile je Prüfung mit ok = true/false. Nichts bleibt in der Datenbank.

begin;

create temp table _check (n serial, name text, ok boolean, detail text) on commit drop;
grant all on _check to anon, authenticated, service_role;
grant usage on sequence _check_n_seq to anon, authenticated, service_role;

do $$
declare
  sq text := '{"type":"Polygon","coordinates":[[[%s,%s],[%s,%s],[%s,%s],[%s,%s],[%s,%s]]]}';
  res jsonb;
  z jsonb;
  s jsonb;
begin
  truncate osm.load_tile, osm.load_boundary, osm.load_place;
  insert into osm.load_boundary (id, admin_level, boundary, name, ags, rs, postal_code, geojson)
  select id, lvl, kind, name, ags, rs, plz, format(sq, x0, y0, x1, y0, x1, y1, x0, y1, x0, y0)
  from (values
    (990001, 4, 'administrative', 'Prüfland', null, '99', null, 0.0, 0.0, 0.2, 0.1),
    (990002, 6, 'administrative', 'Prüfkreis', '99999', null, null, 0.0, 0.0, 0.1, 0.05),
    -- kreisfreie Stadt: dieselbe Gemeinde als Kreis (Stufe 6) und als Gemeinde (Stufe 8)
    (990003, 6, 'administrative', 'Prüfstadt an der Söße', '99999001', null, null, 0.0, 0.0, 0.04, 0.04),
    (990004, 8, 'administrative', 'Prüfstadt an der Söße', '99999001', null, null, 0.0, 0.0, 0.04, 0.04),
    (990005, 8, 'administrative', 'Nebendorf', '99999002', null, null, 0.05, 0.0, 0.09, 0.04),
    (990006, 10, 'administrative', 'Altstadt', null, null, null, 0.01, 0.01, 0.02, 0.02),
    (990007, null, 'postal_code', null, null, null, '00001', 0.0, 0.0, 0.06, 0.04),
    (990008, null, 'postal_code', null, null, null, '1234', 0.0, 0.0, 0.01, 0.01)
  ) as v(id, lvl, kind, name, ags, rs, plz, x0, y0, x1, y1);
  insert into osm.load_place (name, place, lon, lat) values
    ('Prüfstadt an der Söße', 'town', 0.03, 0.03),
    ('Prüfstadt an der Söße', 'village', 0.5, 0.5);
  insert into osm.load_tile (q, r, level, poi, name) values
    (1, 1, 2, 3, 'Marktplatz'), (1, 1, 0, 0, 'doppelt'), (2, 1, 1, 0, 'Am Prüfbach'), (3, 1, 0, 0, 'Kachel bei Feldweg');

  res := osm.take_over('2026-11-27', 'Prüfung');

  insert into _check (name, ok, detail) values
    ('Übernahme zählt', res ->> 'municipalities' = '2' and res ->> 'districts' = '1' and res ->> 'postal_codes' = '1'
       and res ->> 'tiles' = '3', res::text),
    ('Kreisfreie Stadt einmal, mit Stufe 8',
       (select count(*) = 1 and min(id) = 990004 from osm.boundary where kind = 'municipality' and ags = '99999001'), null),
    ('Kreis und Land', exists (select 1 from osm.boundary where kind = 'county' and ags = '99999' and name = 'Prüfkreis')
       and exists (select 1 from osm.boundary where kind = 'state' and ags = '99'), null),
    ('Mittelpunkt am Ort mit gleichem Namen',
       (select abs(st_x(center) - 0.03) < 1e-9 and abs(st_y(center) - 0.03) < 1e-9 from osm.boundary where id = 990004), null),
    ('Ohne Ort die Mitte',
       (select abs(st_x(center) - 0.07) < 1e-6 and abs(st_y(center) - 0.02) < 1e-6 from osm.boundary where id = 990005), null),
    ('Stadtteil gehört zur Gemeinde', exists (select 1 from osm.boundary where id = 990006 and kind = 'district' and parent_ags = '99999001'), null),
    ('PLZ mit 4 Ziffern verworfen', not exists (select 1 from osm.boundary where id = 990008), null),
    ('PLZ auf Gemeinden verteilt',
       (select count(*) = 2 and abs(max(share) - 2.0 / 3) < 0.01 and abs(min(share) - 1.0 / 6) < 0.01 from osm.postal_municipality where postal_code = '00001'), null),
    ('Kachel doppelt: höhere Stufe bleibt', exists (select 1 from osm.tile where q = 1 and r = 1 and level = 2 and name = 'Marktplatz'), null),
    ('Stand gesetzt', exists (select 1 from osm.stand where extract_date = '2026-11-27' and tiles = 3), null),
    ('Ladetabellen geleert', not exists (select 1 from osm.load_tile) and not exists (select 1 from osm.load_boundary), null);

  -- Suche
  s := public.search_places('söße');
  insert into _check (name, ok, detail) values ('Suche im Wort, Umlaute gefaltet',
    jsonb_array_length(s) = 1 and s -> 0 ->> 'key' = '99999001' and s -> 0 ->> 'label' = 'Prüfkreis', s::text);
  s := public.search_places('PRUF');
  insert into _check (name, ok, detail) values ('Suche am Wortanfang, groß geschrieben', s -> 0 ->> 'key' = '99999001', s::text);
  s := public.search_places('99999002');
  insert into _check (name, ok, detail) values ('Suche nach Gemeindeschlüssel',
    jsonb_array_length(s) = 1 and s -> 0 ->> 'name' = 'Nebendorf', s::text);
  s := public.search_places('000');
  insert into _check (name, ok, detail) values ('Suche nach PLZ-Anfang, größter Anteil vorn',
    jsonb_array_length(s) = 1 and s -> 0 ->> 'kind' = 'postal_code' and s -> 0 ->> 'name' = '00001 Prüfstadt an der Söße'
      and s -> 0 ->> 'label' = 'Nebendorf', s::text);
  s := public.search_places('x');
  insert into _check (name, ok, detail) values ('Ein Buchstabe sucht nichts', jsonb_array_length(s) = 0, s::text);

  -- Grenzen und Stadtteile
  z := public.osm_zone('municipality', '99999001');
  insert into _check (name, ok, detail) values ('Zone Gemeinde mit Mittelpunkt und Fläche',
    z ->> 'name' = 'Prüfstadt an der Söße' and (z -> 'center' ->> 'lat')::float = 0.03
      and z -> 'geojson' ->> 'type' = 'MultiPolygon', null);
  z := public.osm_zone('district', '990006', true);
  insert into _check (name, ok, detail) values ('Zone Stadtteil mit Gemeindeschlüssel', z ->> 'ags' = '99999001', null);
  z := public.osm_zone('postal_code', '00001');
  insert into _check (name, ok, detail) values ('Zone PLZ', z ->> 'name' = '00001', null);
  z := public.osm_zone('district', '1; drop table x');
  insert into _check (name, ok, detail) values ('Zone mit unsinnigem Schlüssel: nichts', z is null, null);
  s := public.osm_districts('99999001');
  insert into _check (name, ok, detail) values ('Stadtteile einer Gemeinde', jsonb_array_length(s) = 1 and s -> 0 ->> 'name' = 'Altstadt', s::text);

  -- Kacheln direkt (ohne JWT, wie psql am Mac)
  s := public.osm_tiles(0, 5, 0, 5);
  insert into _check (name, ok, detail) values ('Kacheln direkt', jsonb_array_length(s) = 3 and s -> 0 -> 2 is not null, s::text);
  begin
    perform public.osm_tiles(0, 5000, 0, 5000);
    insert into _check (name, ok, detail) values ('Zu großer Bereich abgelehnt', false, null);
  exception when sqlstate '22023' then
    insert into _check (name, ok, detail) values ('Zu großer Bereich abgelehnt', true, null);
  end;
end
$$;

-- Rechte über die API: Gäste suchen, aber keine Kacheln; angemeldete Nicht-Admins auch nicht.
select set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true) is not null as _;
set local role anon;
do $$
begin
  insert into _check (name, ok, detail) values ('Gast darf suchen', jsonb_array_length(public.search_places('nebendorf')) = 1, null);
  begin
    perform public.osm_tiles(0, 5, 0, 5);
    insert into _check (name, ok, detail) values ('Gast bekommt keine Kacheln', false, null);
  exception when insufficient_privilege then
    insert into _check (name, ok, detail) values ('Gast bekommt keine Kacheln', true, null);
  end;
  begin
    perform osm.take_over('2026-11-27', 'x');
    insert into _check (name, ok, detail) values ('Gast kann nichts übernehmen', false, null);
  exception when insufficient_privilege then
    insert into _check (name, ok, detail) values ('Gast kann nichts übernehmen', true, null);
  end;
end
$$;
reset role;

select set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true) is not null as _;
set local role authenticated;
do $$
begin
  begin
    perform public.osm_tiles(0, 5, 0, 5);
    insert into _check (name, ok, detail) values ('Nicht-Admin bekommt keine Kacheln', false, null);
  exception when insufficient_privilege then
    insert into _check (name, ok, detail) values ('Nicht-Admin bekommt keine Kacheln', true, null);
  end;
end
$$;
reset role;

select set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true) is not null as _;
set local role service_role;
do $$
begin
  insert into _check (name, ok, detail) values ('Anlege-Job (service_role) bekommt Kacheln',
    jsonb_array_length(public.osm_tiles(0, 5, 0, 5)) = 3, null);
end
$$;
reset role;

select n, name, ok, detail from _check order by n;

rollback;
