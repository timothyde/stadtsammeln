-- Prüft die Teamminuten (eine Personenminute zählt nur für die Kachel mit den meisten Sekunden), in einer Transaktion mit Rollback.
-- Die Koordinaten sind künstlich (knapp neben 0° N, 0° O, im Atlantik), keine echten Spuren.
-- Die Kacheln sind regelmäßige Sechsecke wie im Raster der Edge Function (Schlüssel „q,r“, Mitte „0,0“, Osten „1,0“).
--
--   lokal:  supabase db query --local -f supabase/checks/team_minutes.sql
--   Cloud:  supabase db query --linked -f supabase/checks/team_minutes.sql
--
-- Ergebnis: eine Zeile je Prüfung mit ok = true/false. Nichts bleibt in der Datenbank.

begin;

create temp table _check (n serial, name text, ok boolean, detail text) on commit drop;

do $$
declare
  a uuid := gen_random_uuid();   -- Admin, gründet ein Team
  b uuid := gen_random_uuid();   -- zweites Mitglied im selben Team
  m double precision := 1.0 / 111320;   -- Grad je Meter am Äquator
  c_lat double precision := 0.01;
  c_lon double precision := 0.01;
  center_key text := '0,0';
  east_key text := '1,0';
  edge double precision := 75;   -- Kante der Sechsecke in Metern, wie rules.tile_edge_m
  v_tiles jsonb;
  v_ch jsonb;
  ch uuid;
  v_team jsonb;
  r uuid;
  r2 uuid;
  res jsonb;
  pts jsonb;
  t0 timestamptz;
  v_state game.tile_state;
  v_row record;
  v_err text;
  tm uuid;
  m0 timestamptz;
  n_c integer;
  n_e integer;
begin
  insert into auth.users (id, aud, role, is_anonymous, created_at, updated_at)
  values (a, 'authenticated', 'authenticated', true, now(), now()),
         (b, 'authenticated', 'authenticated', true, now(), now());
  update game.profile set role = 'admin' where user_id = a;

  -- Admin legt eine Kurztest-Challenge mit 9 Sechsecken an (hq und hr, die axialen q und r, von −1 bis 1),
  -- die Mitte mit 4 Orten (Lagefaktor 1,5). Mittelpunkt: x = Kante · √3 · (q + r/2) nach Osten, y = Kante · 1,5 · r nach Norden.
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  perform public.confirm_age();

  select jsonb_agg(jsonb_build_object(
           'tile_key', hq || ',' || hr,
           'lat', c_lat + hr * edge * 1.5 * m,
           'lon', c_lon + hq * edge * sqrt(3) * m + hr * edge * sqrt(3) / 2 * m,
           'name', 'Testkachel ' || hq || '/' || hr,
           'playable', true,
           'poi_count', case when hq = 0 and hr = 0 then 4 else 0 end))
  into v_tiles
  from generate_series(-1, 1) as hq, generate_series(-1, 1) as hr;

  v_ch := public.admin_create_challenge(jsonb_build_object(
    'name', 'Prüfung Teamminuten',
    'template', 'kurztest',
    'center', jsonb_build_object('lat', c_lat, 'lon', c_lon),
    'radius_m', 300,
    'area', extensions.st_asgeojson(extensions.st_buffer(
              extensions.st_setsrid(extensions.st_makepoint(c_lon, c_lat), 4326)::extensions.geography, 300
            )::extensions.geometry)::jsonb,
    'tiles', v_tiles));
  ch := (v_ch ->> 'id')::uuid;
  insert into _check (name, ok, detail) values
    ('Challenge mit 9 Kacheln angelegt', (v_ch ->> 'tiles')::int = 9, v_ch::text);

  perform public.admin_start_challenge(ch, now() - interval '20 minutes');
  v_team := public.create_team(ch, 'Testteam Lila', 'lila');
  tm := (v_team ->> 'id')::uuid;

  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  perform public.join_team(v_team ->> 'code');

  -- A wechselt in 5 Minuten zwischen Mitte und Osten (künstliche Sekunden, kein Standort).
  -- Minute 1: 40 s Mitte / 20 s Osten, 2: 30/30 (Gleichstand), 3: 10/50, 4: 55/5, 5: nur Osten 60.
  m0 := date_trunc('minute', now()) - interval '10 minutes';
  insert into game.collect_minute (challenge_id, user_id, tile_key, minute, team_id, seconds)
  select ch, a, x.tile_key, m0 + make_interval(mins => x.i), tm, x.s
  from (values (1, center_key, 40), (1, east_key, 20), (2, center_key, 30), (2, east_key, 30),
               (3, center_key, 10), (3, east_key, 50), (4, center_key, 55), (4, east_key, 5),
               (5, east_key, 60)) as x(i, tile_key, s);
  -- B sammelt in Minute 1 und 5 zeitgleich in der Mitte bzw. im Osten, jeweils dort, wo auch A gewinnt.
  insert into game.collect_minute (challenge_id, user_id, tile_key, minute, team_id, seconds)
  values (ch, b, center_key, m0 + interval '1 minute', tm, 60),
         (ch, b, east_key, m0 + interval '5 minutes', tm, 60);

  select coalesce(sum(n) filter (where tile_key = center_key), 0), coalesce(sum(n) filter (where tile_key = east_key), 0)
  into n_c, n_e
  from game.team_minutes(ch, now() - interval '1 hour', now());
  insert into _check (name, ok, detail) values
    ('Je Minute nur eine Kachel: Mitte 3 (1, 2, 4), Osten 2 (3, 5)', n_c = 3 and n_e = 2,
     format('mitte=%s osten=%s', n_c, n_e));

  select coalesce(sum(n), 0) into n_c from game.team_minutes(ch, now() - interval '1 hour', now());
  insert into _check (name, ok, detail) values
    ('Zusammen höchstens 5 Teamminuten für 5 Minuten', n_c = 5, n_c::text);

  select coalesce(sum(n), 0) into n_c
  from game.team_minutes(ch, m0 + interval '1 minute' - interval '1 second', m0 + interval '1 minute');
  insert into _check (name, ok, detail) values
    ('Zwei Mitglieder, gleiche Minute, gleiche Kachel zählt einmal', n_c = 1, n_c::text);

  perform game.update_owner(ch, east_key, now(), tm);
  select * into v_state from game.tile_state where challenge_id = ch and tile_key = east_key;
  insert into _check (name, ok, detail) values
    ('Teamfarbe Osten durch 2 Teamminuten, nicht umkämpft', v_state.team_id = tm and not v_state.contested,
     format('team=%s contested=%s', v_state.team_id, v_state.contested));

  -- Die Teamkarte liest die App als eingeloggte Person (Rolle authenticated), nicht als Besitzer. Dabei
  -- darf game.team_minutes nicht an fehlenden Rechten scheitern.
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select our_minutes into n_c from public.map_team where challenge_id = ch and tile_key = center_key;
  select our_minutes into n_e from public.map_team where challenge_id = ch and tile_key = east_key;
  reset role;
  insert into _check (name, ok, detail) values
    ('Teamkarte zeigt dieselben Teamminuten', n_c = 3 and n_e = 2, format('mitte=%s osten=%s', n_c, n_e));
end
$$;

select n, name, ok, detail from _check order by n;

rollback;
