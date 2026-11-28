-- Prüft die Funktionen für den Erststart (Challenge finden, Ortssuche, Code vorab prüfen,
-- Namensvorschlag, Kommune), in einer Transaktion mit Rollback.
-- Die Koordinaten sind künstlich (knapp neben 0° N, 0° O, im Atlantik), keine echten Spuren.
--
--   lokal:  supabase db query --local -f supabase/checks/erststart.sql
--   Cloud:  supabase db query --linked -f supabase/checks/erststart.sql
--
-- Ergebnis: eine Zeile je Prüfung mit ok = true/false. Nichts bleibt in der Datenbank.

begin;

create temp table _check (n serial, name text, ok boolean, detail text) on commit drop;
grant all on _check to anon, authenticated;
grant usage on sequence _check_n_seq to anon, authenticated;

do $$
declare
  a uuid := gen_random_uuid();   -- Admin, legt die Challenges an
  b uuid := gen_random_uuid();   -- spielt mit, kein Admin
  m double precision := 1.0 / 111320;   -- Grad je Meter am Äquator
  c_lat double precision := 0.01;
  c_lon double precision := 0.01;
  edge double precision := 75;
  v_tiles jsonb;
  pub uuid;
  priv uuid;
  draft uuid;
  v_invite text;
  v_team jsonb;
  res jsonb;
  v_err text;
  v_txt text;
begin
  insert into auth.users (id, aud, role, is_anonymous, created_at, updated_at)
  values (a, 'authenticated', 'authenticated', true, now(), now()),
         (b, 'authenticated', 'authenticated', true, now(), now());
  update game.profile set role = 'admin' where user_id = a;

  select jsonb_agg(jsonb_build_object(
           'tile_key', hq || ',' || hr,
           'lat', c_lat + hr * edge * 1.5 * m,
           'lon', c_lon + hq * edge * sqrt(3) * m + hr * edge * sqrt(3) / 2 * m,
           'name', 'Testkachel ' || hq || '/' || hr,
           'playable', true,
           'poi_count', 0))
  into v_tiles
  from generate_series(-1, 1) as hq, generate_series(-1, 1) as hr;

  -- Drei Challenges am selben Ort: öffentlich und laufend, privat mit Code, öffentlich als Entwurf.
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  pub := (public.admin_create_challenge(jsonb_build_object(
    'name', 'Prüfung Kommune', 'template', 'kommune_21',
    'center', jsonb_build_object('lat', c_lat, 'lon', c_lon), 'radius_m', 300,
    'area', extensions.st_asgeojson(extensions.st_buffer(
              extensions.st_setsrid(extensions.st_makepoint(c_lon, c_lat), 4326)::extensions.geography, 300
            )::extensions.geometry)::jsonb,
    'tiles', v_tiles)) ->> 'id')::uuid;
  perform public.admin_start_challenge(pub);
  res := public.admin_create_challenge(jsonb_build_object(
    'name', 'Prüfung Privat', 'template', 'kurztest',
    'center', jsonb_build_object('lat', c_lat, 'lon', c_lon), 'radius_m', 300,
    'area', extensions.st_asgeojson(extensions.st_buffer(
              extensions.st_setsrid(extensions.st_makepoint(c_lon, c_lat), 4326)::extensions.geography, 300
            )::extensions.geometry)::jsonb,
    'tiles', v_tiles));
  priv := (res ->> 'id')::uuid;
  v_invite := res ->> 'invite_code';
  perform public.admin_start_challenge(priv);
  draft := (public.admin_create_challenge(jsonb_build_object(
    'name', 'Prüfung Entwurf', 'template', 'kommune_21',
    'center', jsonb_build_object('lat', c_lat, 'lon', c_lon), 'radius_m', 300,
    'area', extensions.st_asgeojson(extensions.st_buffer(
              extensions.st_setsrid(extensions.st_makepoint(c_lon, c_lat), 4326)::extensions.geography, 300
            )::extensions.geometry)::jsonb,
    'tiles', v_tiles)) ->> 'id')::uuid;

  -- Kommune setzen geht nur als Admin.
  res := public.admin_set_municipality(pub, ' Köln ');
  insert into _check (name, ok, detail) values ('Admin setzt die Kommune', res ->> 'municipality' = 'Köln', res::text);
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  begin
    perform public.admin_set_municipality(pub, 'Bonn');
    v_err := 'kein Fehler';
  exception when others then
    v_err := sqlstate;
  end;
  insert into _check (name, ok, detail) values ('Kommune setzen nur für Admins', v_err = '42501', v_err);

  -- Eine Person tritt bei und gründet ein Team, damit Teilnehmende und Teams gezählt werden.
  perform public.confirm_age();
  perform public.join_public_challenge(pub);
  v_team := public.create_team(pub, 'Prüfteam', 'lila');

  -- Ab hier ohne Konto, wie die App vor dem Beitritt.
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  execute 'set local role anon';

  res := public.find_challenges(c_lat, c_lon);
  insert into _check (name, ok, detail) values
    ('Am Mittelpunkt genau die öffentliche, laufende Challenge',
     jsonb_array_length(res) = 1 and res -> 0 ->> 'id' = pub::text, res::text),
    ('Karte nennt Kommune, Teilnehmende, Teams und Anteil',
     res -> 0 ->> 'municipality' = 'Köln' and (res -> 0 ->> 'members')::int = 2
       and (res -> 0 ->> 'teams')::int = 1 and (res -> 0 ->> 'cared_percent')::numeric = 0
       and (res -> 0 ->> 'playable_tiles')::int = 9, (res -> 0)::text),
    ('Regeln für „So zählt es hier“ ohne interne Werte',
     (res -> 0 -> 'rules' ->> 'min_tile_seconds')::int = 600 and not (res -> 0 -> 'rules' ? 'simulated_counts')
       and not (res -> 0 -> 'rules' ? 'accuracy_max_m'), res -> 0 ->> 'rules');

  -- 0,02 liegt 1,1 km vom Mittelpunkt, 0,8 km vom Rand: im Puffer von 1 km.
  res := public.find_challenges(0.02, c_lon);
  insert into _check (name, ok, detail) values ('Puffer von 1 km um das Gebiet', jsonb_array_length(res) = 1, res::text);
  res := public.find_challenges(0.03, c_lon);
  insert into _check (name, ok, detail) values ('2 km vom Rand nichts', jsonb_array_length(res) = 0, res::text);
  -- 0,0249 wird auf 0,02 gerundet; ungerundet läge der Punkt 1,4 km vom Rand.
  res := public.find_challenges(0.0249, c_lon);
  insert into _check (name, ok, detail) values ('Punkt wird auf zwei Stellen gerundet', jsonb_array_length(res) = 1, res::text);
  begin
    perform public.find_challenges(95, c_lon);
    v_err := 'kein Fehler';
  exception when others then
    get stacked diagnostics v_err = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values ('Ungültiger Punkt wird abgewiesen', v_err = 'invalid_point', v_err);

  -- Ortssuche in den Namen von Challenges und Kommunen, ohne Umlaute und Großschreibung.
  -- Andere öffentliche Challenges in Köln (lokale Testdaten, später die Cloud) dürfen mit auftauchen.
  res := public.search_challenges('koln');
  insert into _check (name, ok, detail) values
    ('Ortssuche findet „Köln“ als „koln“',
     exists (select 1 from jsonb_array_elements(res) e where e ->> 'id' = pub::text)
     and not exists (select 1 from jsonb_array_elements(res) e where e ->> 'id' in (priv::text, draft::text)),
     res::text);
  res := public.search_challenges('Prüfung');
  insert into _check (name, ok, detail) values
    ('Ortssuche nach Namen findet nur Öffentliches, das läuft oder geplant ist',
     jsonb_array_length(res) = 1 and res -> 0 ->> 'id' = pub::text, res::text);
  insert into _check (name, ok, detail) values
    ('Postleitzahl findet ohne Quelle nichts', jsonb_array_length(public.search_challenges('50823')) = 0, null),
    ('Ein Zeichen sucht nicht', jsonb_array_length(public.search_challenges('k')) = 0, null);

  -- Code vorab prüfen: private Challenge und Teamcode.
  res := public.challenge_by_code(lower(v_invite));
  insert into _check (name, ok, detail) values
    ('Einladungscode zeigt die private Challenge', res -> 'challenge' ->> 'id' = priv::text
       and res -> 'challenge' ->> 'visibility' = 'invite' and res -> 'team' = 'null'::jsonb, res::text);
  res := public.challenge_by_code(v_team ->> 'code');
  insert into _check (name, ok, detail) values
    ('Teamcode zeigt Challenge und Team', res -> 'challenge' ->> 'id' = pub::text
       and res -> 'team' ->> 'name' = 'Prüfteam' and (res -> 'team' ->> 'members')::int = 1
       and res -> 'team' ->> 'color' = '#7F77DD', res::text);
  begin
    perform public.challenge_by_code('ZZZZZZ');
    v_err := 'kein Fehler';
  exception when others then
    get stacked diagnostics v_err = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values ('Unbekannter Code', v_err = 'unknown_code', v_err);

  begin
    perform public.suggest_pseudonym();
    v_err := 'kein Fehler';
  exception when others then
    v_err := sqlstate;
  end;
  insert into _check (name, ok, detail) values ('Namensvorschlag nur mit Konto', v_err = '42501', v_err);

  execute 'reset role';

  -- Mit Konto: Namensvorschlag und Kommune in my_challenges.
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  v_txt := public.suggest_pseudonym();
  insert into _check (name, ok, detail) values ('Namensvorschlag', char_length(v_txt) between 4 and 24, v_txt);
  select municipality into v_txt from public.my_challenges where id = pub;
  insert into _check (name, ok, detail) values ('my_challenges nennt die Kommune', v_txt = 'Köln', v_txt);
  execute 'reset role';

  -- Nichts aus der Suche landet in einer Tabelle: keine Spalte oder Tabelle für Suchpunkte.
  insert into _check (name, ok, detail) values
    ('Keine Tabelle für Suchen', not exists (
       select 1 from information_schema.tables
       where table_schema in ('game', 'public') and table_name ~ '(search|find|place|lookup)'), null);
end
$$;

select n, name, ok, detail from _check order by n;

rollback;
