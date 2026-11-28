-- Prüft die Teamminuten (eine Personenminute zählt nur für die Kachel mit den meisten Sekunden), in einer Transaktion mit Rollback.
-- Die Koordinaten sind künstlich (knapp neben 0° N, 0° O, im Atlantik), keine echten Spuren.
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
  center_h3 text := lpad(to_hex(104), 15, '0');
  east_h3 text := lpad(to_hex(107), 15, '0');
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

  -- Admin legt eine Kurztest-Challenge mit 3 × 3 Kacheln an, die Mitte mit 4 Orten (Lagefaktor 1,5).
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  perform public.confirm_age();

  select jsonb_agg(jsonb_build_object(
           'h3', lpad(to_hex(100 + (x + 1) * 3 + (y + 1)), 15, '0'),
           'lat', c_lat + y * 130 * m,
           'lon', c_lon + x * 130 * m,
           'name', 'Testkachel ' || x || '/' || y,
           'playable', true,
           'poi_count', case when x = 0 and y = 0 then 4 else 0 end))
  into v_tiles
  from generate_series(-1, 1) as x, generate_series(-1, 1) as y;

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
  insert into game.collect_minute (challenge_id, user_id, h3, minute, team_id, seconds)
  select ch, a, x.h3, m0 + make_interval(mins => x.i), tm, x.s
  from (values (1, center_h3, 40), (1, east_h3, 20), (2, center_h3, 30), (2, east_h3, 30),
               (3, center_h3, 10), (3, east_h3, 50), (4, center_h3, 55), (4, east_h3, 5),
               (5, east_h3, 60)) as x(i, h3, s);
  -- B sammelt in Minute 1 und 5 zeitgleich in der Mitte bzw. im Osten, jeweils dort, wo auch A gewinnt.
  insert into game.collect_minute (challenge_id, user_id, h3, minute, team_id, seconds)
  values (ch, b, center_h3, m0 + interval '1 minute', tm, 60),
         (ch, b, east_h3, m0 + interval '5 minutes', tm, 60);

  select coalesce(sum(n) filter (where h3 = center_h3), 0), coalesce(sum(n) filter (where h3 = east_h3), 0)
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

  perform game.update_owner(ch, east_h3, now(), tm);
  select * into v_state from game.tile_state where challenge_id = ch and h3 = east_h3;
  insert into _check (name, ok, detail) values
    ('Teamfarbe Osten durch 2 Teamminuten, nicht umkämpft', v_state.team_id = tm and not v_state.contested,
     format('team=%s contested=%s', v_state.team_id, v_state.contested));

  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  select our_minutes into n_c from public.map_team where challenge_id = ch and h3 = center_h3;
  select our_minutes into n_e from public.map_team where challenge_id = ch and h3 = east_h3;
  insert into _check (name, ok, detail) values
    ('Teamkarte zeigt dieselben Teamminuten', n_c = 3 and n_e = 2, format('mitte=%s osten=%s', n_c, n_e));
end
$$;

select n, name, ok, detail from _check order by n;

rollback;
