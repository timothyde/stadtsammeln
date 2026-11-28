-- Eigene Daten aus OpenStreetMap statt Overpass (osm/README.md).
--
-- Einmal im Monat rechnet osm/aufbereiten.sh aus dem Deutschland-Auszug von Geofabrik:
--   osm.tile      die Kacheln des globalen Rasters (grid.ts: Ursprung 51° N, 10,5° O, Kante 75 m)
--                 mit „bebaut“, Grundname und Zahl der Orte für den Lagefaktor,
--   osm.boundary  Grenzen von Ländern, Kreisen, Gemeinden, Stadtbezirken und Stadtteilen und
--                 Postleitzahlgebieten,
--   osm.place     die Suche nach Kommune und Postleitzahl (Erststart, Formular der Web-App).
-- Rohe Merkmale (Straßen, Orte, Flächen) bleiben nicht in der Datenbank. Eine neue Challenge
-- kopiert ihre Kacheln beim Anlegen nach game.tile; die monatliche Aktualisierung ändert keine
-- bestehende Challenge.
--
-- Das Schema osm ist über die API nicht erreichbar, nur über die Funktionen unten. Die Daten
-- stehen unter der ODbL (© OpenStreetMap-Mitwirkende), wie schon game.tile.

create schema if not exists osm;
revoke all on schema osm from public, anon, authenticated;

create table osm.stand (
  id boolean primary key default true check (id),
  extract_date date not null,          -- Stand des Auszugs (Replikationszeit von Geofabrik)
  loaded_at timestamptz not null default now(),
  source text not null,
  tiles integer not null,
  boundaries integer not null
);

-- Kacheln des globalen Rasters. Stufe 2 bebaut (mit Wegen nahe der Bebauung), 1 begehbar, 0 nichts
-- davon (osm/kacheln.ts); welche spielbar sind, legt die Regel `tiles` der Challenge fest.
-- Gespeichert sind nur Kacheln mit Stufe 1 oder 2 oder etwas Eigenem (Ort, Straße, Gewässer); was
-- fehlt, hat Stufe 0 und heißt „Kachel ohne Straße“.
create table osm.tile (
  q integer not null,
  r integer not null,
  level smallint not null check (level between 0 and 2),
  poi smallint not null default 0,
  name text not null,
  primary key (q, r)
);

create table osm.boundary (
  id bigint primary key,               -- OSM-Relation
  kind text not null check (kind in ('state', 'county', 'municipality', 'district', 'postal_code')),
  admin_level smallint,
  name text not null,
  ags text,                            -- Gemeindeschlüssel (8 Ziffern), bei Kreisen 5
  postal_code text,
  parent_ags text,                     -- Stadtbezirke und Stadtteile: ihre Gemeinde
  center extensions.geometry(Point, 4326),        -- Gemeinden: der Ort mit ihrem Namen, sonst die Mitte
  geom extensions.geometry(MultiPolygon, 4326) not null
);
create index boundary_geom on osm.boundary using gist (geom);
create index boundary_ags on osm.boundary (ags) where ags is not null;
create index boundary_parent on osm.boundary (parent_ags) where parent_ags is not null;
create index boundary_postal on osm.boundary (postal_code) where postal_code is not null;

-- Welche Postleitzahl zu welchen Gemeinden gehört, mit dem Anteil an der Fläche der Postleitzahl.
create table osm.postal_municipality (
  postal_code text not null,
  ags text not null,
  share real not null,
  primary key (postal_code, ags)
);

create table osm.place (
  kind text not null check (kind in ('municipality', 'postal_code')),
  key text not null,                   -- Gemeindeschlüssel oder Postleitzahl
  name text not null,                  -- „Werne“ oder „59368 Werne“
  label text,                          -- Kreis, bei Postleitzahlen weitere Gemeinden
  ags text,                            -- Gemeinde, bei Postleitzahlen die mit dem größten Anteil
  relation bigint,
  search text not null,                -- gefaltet: klein, ohne Umlaute und Satzzeichen
  lat double precision,
  lon double precision,
  primary key (kind, key)
);
create index place_search on osm.place (search text_pattern_ops);

-- Ladetabellen für osm/aufbereiten.sh (\copy), danach übernimmt osm.take_over() alles in einem Zug.
create unlogged table osm.load_tile (q integer, r integer, level smallint, poi smallint, name text);
create unlogged table osm.load_boundary (
  id bigint, admin_level smallint, boundary text, name text, ags text, rs text, postal_code text, geojson text
);
create unlogged table osm.load_place (name text, place text, lon double precision, lat double precision);

-- Wie fold() in der Web-App: klein, ä → a, ß → ss, ohne Akzente, nur Buchstaben und Ziffern.
create or replace function osm.fold(p text)
returns text
language sql immutable
as $$
  select btrim(regexp_replace(
    translate(replace(lower(coalesce(p, '')), 'ß', 'ss'),
              'äöüàáâãåçèéêëìíîïñòóôõøùúûýÿ', 'aouaaaaaceeeeiiiinooooouuuyy'),
    '[^a-z0-9]+', ' ', 'g'))
$$;

-- Übernimmt die Ladetabellen: Grenzen, Gemeinden mit Mittelpunkt, Postleitzahlen, Suche und
-- Kacheln. Läuft am Rechner über psql als postgres, nie über die API.
create or replace function osm.take_over(p_extract_date date, p_source text)
returns jsonb
language plpgsql
set search_path = osm, extensions, public, pg_temp
as $$
declare
  v_tiles integer;
  v_boundaries integer;
begin
  if (select count(*) from osm.load_tile) < 1 or (select count(*) from osm.load_boundary) < 1 then
    raise exception 'Ladetabellen sind leer.';
  end if;

  -- Grenzen: gültig gemacht, auf etwa 1 m vereinfacht.
  create temp table b on commit drop as
  select id, admin_level, boundary, btrim(name) as name, nullif(ags, '') as ags, nullif(rs, '') as rs,
         nullif(postal_code, '') as postal_code,
         st_multi(st_collectionextract(st_makevalid(st_simplifypreservetopology(st_geomfromgeojson(geojson), 0.00001)), 3))::geometry(MultiPolygon, 4326) as geom
  from osm.load_boundary
  where name is not null and btrim(name) <> '' or boundary = 'postal_code';
  delete from b where st_isempty(geom);

  truncate osm.boundary, osm.postal_municipality, osm.place;

  -- Gemeinden: Gemeindeschlüssel mit 8 Ziffern; kreisfreie Städte stehen als Kreis und als Gemeinde
  -- da, behalten wird die feinere Stufe.
  insert into osm.boundary (id, kind, admin_level, name, ags, geom)
  select distinct on (ags) id, 'municipality', admin_level, name, ags, geom
  from b
  where boundary = 'administrative' and ags ~ '^[0-9]{8}$' and admin_level between 4 and 8
  order by ags, admin_level desc, id;

  -- Kreise (Schlüssel mit 5 Ziffern) und Länder (Stufe 4 ohne Gemeindeschlüssel mit 8 Ziffern).
  insert into osm.boundary (id, kind, admin_level, name, ags, geom)
  select distinct on (coalesce(case when ags ~ '^[0-9]{5}$' then ags end, left(rs, 5)))
         id, 'county', admin_level, name, coalesce(case when ags ~ '^[0-9]{5}$' then ags end, left(rs, 5)), geom
  from b
  where boundary = 'administrative' and admin_level between 5 and 6
    and (ags ~ '^[0-9]{5}$' or (rs ~ '^[0-9]{5}' and coalesce(ags, '') !~ '^[0-9]{8}$'))
    and id not in (select id from osm.boundary)
  order by coalesce(case when ags ~ '^[0-9]{5}$' then ags end, left(rs, 5)), admin_level, id;
  insert into osm.boundary (id, kind, admin_level, name, ags, geom)
  select id, 'state', admin_level, name, left(coalesce(rs, ags), 2), geom
  from b
  where boundary = 'administrative' and admin_level = 4 and id not in (select id from osm.boundary);

  -- Mittelpunkt einer Gemeinde: der Ort mit ihrem Namen in ihr, nächster zur Mitte; sonst die Mitte.
  update osm.boundary m set center = coalesce(
    (select st_setsrid(st_makepoint(p.lon, p.lat), 4326) from osm.load_place p
     where p.name = m.name and p.place in ('city', 'town', 'village', 'suburb', 'quarter')
       and st_contains(m.geom, st_setsrid(st_makepoint(p.lon, p.lat), 4326))
     order by st_setsrid(st_makepoint(p.lon, p.lat), 4326) <-> st_pointonsurface(m.geom)
     limit 1),
    case when st_contains(m.geom, st_centroid(m.geom)) then st_centroid(m.geom) else st_pointonsurface(m.geom) end)
  where kind = 'municipality';

  -- Stadtbezirke und Stadtteile (Stufe 9 und 10) in einer Gemeinde.
  insert into osm.boundary (id, kind, admin_level, name, parent_ags, geom)
  select b.id, 'district', b.admin_level, b.name, m.ags, b.geom
  from b
  join lateral (
    select ags from osm.boundary m
    where m.kind = 'municipality' and st_contains(m.geom, st_pointonsurface(b.geom))
    order by m.admin_level desc limit 1
  ) m on true
  where b.boundary = 'administrative' and b.admin_level in (9, 10) and b.id not in (select id from osm.boundary);

  -- Postleitzahlgebiete mit 5 Ziffern, die in Deutschland liegen.
  insert into osm.boundary (id, kind, name, postal_code, geom)
  select distinct on (b.postal_code) b.id, 'postal_code', b.postal_code, b.postal_code, b.geom
  from b
  where b.boundary = 'postal_code' and b.postal_code ~ '^[0-9]{5}$'
    and exists (select 1 from osm.boundary m where m.kind = 'municipality' and st_contains(m.geom, st_pointonsurface(b.geom)))
  order by b.postal_code, st_area(b.geom) desc;

  insert into osm.postal_municipality (postal_code, ags, share)
  select p.postal_code, m.ags, (st_area(st_intersection(p.geom, m.geom)) / nullif(st_area(p.geom), 0))::real
  from osm.boundary p
  join osm.boundary m on m.kind = 'municipality' and st_intersects(p.geom, m.geom)
  where p.kind = 'postal_code';
  delete from osm.postal_municipality where share < 0.01;

  -- Suche.
  insert into osm.place (kind, key, name, label, ags, relation, search, lat, lon)
  select 'municipality', m.ags, m.name, k.name, m.ags, m.id, osm.fold(m.name), st_y(m.center), st_x(m.center)
  from osm.boundary m
  left join osm.boundary k on k.kind = 'county' and k.ags = left(m.ags, 5)
  where m.kind = 'municipality';
  insert into osm.place (kind, key, name, label, ags, relation, search, lat, lon)
  select 'postal_code', p.postal_code, p.postal_code || ' ' || coalesce(g.first_name, ''), g.others, g.first_ags, p.id,
         p.postal_code, st_y(st_pointonsurface(p.geom)), st_x(st_pointonsurface(p.geom))
  from osm.boundary p
  left join lateral (
    select (array_agg(m.name order by pm.share desc))[1] as first_name,
           (array_agg(m.ags order by pm.share desc))[1] as first_ags,
           nullif(array_to_string((array_agg(m.name order by pm.share desc))[2:], ', '), '') as others
    from osm.postal_municipality pm join osm.boundary m on m.kind = 'municipality' and m.ags = pm.ags
    where pm.postal_code = p.postal_code
  ) g on true
  where p.kind = 'postal_code';

  -- Kacheln.
  truncate osm.tile;
  insert into osm.tile (q, r, level, poi, name)
  select distinct on (q, r) q, r, level, poi, name from osm.load_tile order by q, r, level desc;

  select count(*) into v_tiles from osm.tile;
  select count(*) into v_boundaries from osm.boundary;
  insert into osm.stand (id, extract_date, loaded_at, source, tiles, boundaries)
  values (true, p_extract_date, now(), p_source, v_tiles, v_boundaries)
  on conflict (id) do update set extract_date = excluded.extract_date, loaded_at = excluded.loaded_at,
    source = excluded.source, tiles = excluded.tiles, boundaries = excluded.boundaries;

  truncate osm.load_tile, osm.load_boundary, osm.load_place;
  return jsonb_build_object('tiles', v_tiles, 'boundaries', v_boundaries,
    'municipalities', (select count(*) from osm.boundary where kind = 'municipality'),
    'districts', (select count(*) from osm.boundary where kind = 'district'),
    'postal_codes', (select count(*) from osm.boundary where kind = 'postal_code'));
end
$$;
revoke all on function osm.take_over(date, text) from public, anon, authenticated;

-- ---------------------------------------------------------------- Zugriff über die API

-- Stand der Daten, für Anlegen (osm_date der Challenge) und Anzeige.
create or replace function public.osm_stand()
returns jsonb
language sql stable
security definer
set search_path = osm, pg_temp
as $$
  select jsonb_build_object('extract_date', extract_date, 'loaded_at', loaded_at, 'tiles', tiles)
  from osm.stand
$$;

-- Kacheln des globalen Rasters in einem Bereich der Schlüssel, für Anlegen und Vorschau. Nur für
-- Admins (App, Skripte) und den Anlege-Job. Antwort als ein JSON-Feld [[q, r, Stufe, Orte, Name], …],
-- damit die Zeilengrenze der API nicht greift.
create or replace function public.osm_tiles(p_q0 integer, p_q1 integer, p_r0 integer, p_r1 integer)
returns jsonb
language plpgsql stable
security definer
set search_path = osm, game, auth, pg_temp
as $$
begin
  -- Über die API gibt es immer einen JWT; ohne ihn ist es eine direkte Verbindung (psql, Skripte am Mac).
  if auth.jwt() is not null and coalesce(auth.jwt() ->> 'role', '') <> 'service_role' and game.admin_via() is null then
    raise exception 'Nur für Admins.' using errcode = '42501';
  end if;
  if p_q1 < p_q0 or p_r1 < p_r0 or (p_q1 - p_q0 + 1)::bigint * (p_r1 - p_r0 + 1) > 2000000 then
    raise exception 'Bereich zu groß.' using errcode = '22023';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_array(q, r, level, poi, name))
    from osm.tile where q between p_q0 and p_q1 and r between p_r0 and p_r1
  ), '[]'::jsonb);
end
$$;

-- Grenze einer Zone als GeoJSON: Kommune (Gemeindeschlüssel), Stadtteil (Relation) oder
-- Postleitzahl. p_simplify vereinfacht auf etwa 10 m für Karten im Formular.
create or replace function public.osm_zone(p_kind text, p_key text, p_simplify boolean default false)
returns jsonb
language sql stable
security definer
set search_path = osm, extensions, public, pg_temp
as $$
  select jsonb_build_object(
    'name', b.name,
    'ags', coalesce(b.ags, b.parent_ags),
    'relation', b.id,
    'center', case when b.center is null then null
                   else jsonb_build_object('lat', st_y(b.center), 'lon', st_x(b.center)) end,
    'geojson', st_asgeojson(case when p_simplify then st_simplifypreservetopology(b.geom, 0.0001) else b.geom end, 7)::jsonb)
  from osm.boundary b
  where (p_kind = 'municipality' and b.kind = 'municipality' and b.ags = p_key)
     or (p_kind = 'district' and b.kind = 'district'
         and b.id = case when p_key ~ '^[0-9]{1,15}$' then p_key::bigint end)
     or (p_kind = 'postal_code' and b.kind = 'postal_code' and b.postal_code = p_key)
  limit 1
$$;

-- Stadtbezirke und Stadtteile mit Grenze in einer Gemeinde.
create or replace function public.osm_districts(p_ags text)
returns jsonb
language sql stable
security definer
set search_path = osm, pg_temp
as $$
  select coalesce(jsonb_agg(jsonb_build_object('relation', id, 'name', name, 'level', admin_level)
                            order by admin_level, name), '[]'::jsonb)
  from osm.boundary where kind = 'district' and parent_ags = p_ags
$$;

-- Suche nach Kommune (Name oder Gemeindeschlüssel) oder Postleitzahl (auch die ersten Ziffern).
-- Treffer wie bisher in der Web-App: gleich, Wortanfang, im Wort, kürzere Namen zuerst.
create or replace function public.search_places(p_q text, p_limit integer default 12)
returns jsonb
language sql stable
security definer
set search_path = osm, pg_temp
as $$
  with q as (select btrim(coalesce(p_q, '')) as raw, osm.fold(p_q) as f),
  hits as (
    select p.*, case
      when q.raw ~ '^[0-9]{8}$' then 0
      when q.raw ~ '^[0-9]{2,5}$' then 0
      when p.search = q.f then 0
      when p.search like q.f || '%' then 1
      when p.search like '% ' || q.f || '%' then 2
      else 3 end as rank
    from osm.place p, q
    where (q.raw ~ '^[0-9]{8}$' and p.kind = 'municipality' and p.key = q.raw)
       or (q.raw ~ '^[0-9]{2,5}$' and p.kind = 'postal_code' and p.key like q.raw || '%')
       or (q.raw !~ '^[0-9]+$' and length(q.f) >= 2 and p.kind = 'municipality' and p.search like '%' || q.f || '%')
  )
  select coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'key', key, 'name', name, 'label', label, 'ags', ags,
                                               'relation', relation, 'lat', lat, 'lon', lon)
                            order by rank, length(name), name), '[]'::jsonb)
  from (select * from hits order by rank, length(name), name limit least(greatest(coalesce(p_limit, 12), 1), 50)) h
$$;

revoke all on function public.osm_stand() from public, anon, authenticated;
revoke all on function public.osm_tiles(integer, integer, integer, integer) from public, anon, authenticated;
revoke all on function public.osm_zone(text, text, boolean) from public, anon, authenticated;
revoke all on function public.osm_districts(text) from public, anon, authenticated;
revoke all on function public.search_places(text, integer) from public, anon, authenticated;
grant execute on function public.osm_stand() to anon, authenticated, service_role;
grant execute on function public.osm_tiles(integer, integer, integer, integer) to authenticated, service_role;
grant execute on function public.osm_zone(text, text, boolean) to anon, authenticated, service_role;
grant execute on function public.osm_districts(text) to anon, authenticated, service_role;
grant execute on function public.search_places(text, integer) to anon, authenticated, service_role;

-- ---------------------------------------------------------------- Vorlagen

-- Standard: jede Kachel mit Weg (Stufe 1 und 2), für Kommunen und den Kurztest im Kreis, entschieden
-- am 28.11.2026. Bestehende Challenges behalten ihre Regeln.
update game.rule_template set rules = jsonb_set(rules, '{tiles}', '"walkable"') where key in ('kommune_21', 'kurztest');
