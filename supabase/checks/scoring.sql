-- Prüft Runde und Wertung mit simulierten Spuren, in einer Transaktion mit Rollback.
-- Die Koordinaten sind künstlich (knapp neben 0° N, 0° O, im Atlantik), keine echten Spuren.
-- Die Kacheln sind regelmäßige Sechsecke mit Spitze nach Norden und 75 m Kante wie im Raster
-- der Edge Function (axiale Schlüssel „q,r“, Mitte „0,0“, Nachbar im Osten „1,0“).
--
--   lokal:  supabase db query --local -f supabase/checks/scoring.sql
--   Cloud:  supabase db query --linked -f supabase/checks/scoring.sql
--
-- Ergebnis: eine Zeile je Prüfung mit ok = true/false. Nichts bleibt in der Datenbank.

begin;

create temp table _check (n serial, name text, ok boolean, detail text) on commit drop;

do $$
declare
  a uuid := gen_random_uuid();   -- Admin, gründet ein Team
  b uuid := gen_random_uuid();   -- tritt per Code bei, bleibt im offenen Team, wechselt am Ende zu Lila
  c uuid := gen_random_uuid();   -- gründet am Ende das Team Koralle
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
  v_keys text[];
  m0 timestamptz := date_trunc('minute', now());
  tid uuid;
  v_teamc jsonb;
  v_owner uuid;
  v_n integer;
  base_00 integer;
  base_10 integer;
begin
  insert into auth.users (id, aud, role, is_anonymous, created_at, updated_at)
  values (a, 'authenticated', 'authenticated', true, now(), now()),
         (b, 'authenticated', 'authenticated', true, now(), now());
  update game.profile set role = 'admin' where user_id = a;

  -- Admin legt eine Kurztest-Challenge mit 9 Sechsecken (hq und hr, die axialen q und r, von −1 bis 1) an, die Mitte mit 4 Orten
  -- (Lagefaktor 1,5). Mittelpunkt: x = Kante · √3 · (q + r/2) nach Osten, y = Kante · 1,5 · r nach Norden.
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
    'name', 'Prüfung Wertung',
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
  insert into _check (name, ok, detail)
  select 'Kantenlänge 75 m aus der Vorlage in den Regeln', (rules ->> 'tile_edge_m')::numeric = 75, rules ->> 'tile_edge_m'
  from game.challenge where id = ch;

  -- Start vor 20 Minuten: Topf = 15 + 2 × 1200 / 600 = 19.
  perform public.admin_start_challenge(ch, now() - interval '20 minutes');
  insert into _check (name, ok, detail)
  select 'Lagefaktor der Mitte 1,5', factor = 1.5, factor::text from game.tile where challenge_id = ch and tile_key = center_key;

  v_team := public.create_team(ch, 'Testteam Lila', 'lila');
  insert into _check (name, ok, detail) values ('Team gegründet', v_team ->> 'code' like 'TES-%', v_team::text);

  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  res := public.join_challenge(v_ch ->> 'invite_code');
  insert into _check (name, ok, detail) values
    ('Beitritt per Einladungscode ins offene Team', (res -> 'team' ->> 'is_open')::boolean, res::text);

  -- A sammelt 200 Sekunden in der Mitte, 2 km/h hin und her, alle 5 Sekunden ein Punkt.
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  r := (public.start_round(ch) ->> 'id')::uuid;
  update game.round set started_at = now() - interval '4 minutes' where id = r;
  t0 := now() - interval '200 seconds';

  select jsonb_agg(jsonb_build_object(
           't', t0 + make_interval(secs => k * 5),
           'lat', c_lat,
           'lon', c_lon + (abs(mod((k * 2.78)::numeric, 56) - 28) - 14) * m,
           'acc', 5, 'sim', true) order by k)
  into pts from generate_series(0, 20) as k;
  res := public.send_track(r, now(), pts);
  insert into _check (name, ok, detail) values
    ('Nach 100 Sekunden noch keine Wertung',
     jsonb_array_length(res -> 'scored') = 0 and (res -> 'tile' ->> 'seconds_today')::int = 100
       and res -> 'tile' ->> 'tile_key' = center_key,
     (res -> 'tile')::text);

  select jsonb_agg(jsonb_build_object(
           't', t0 + make_interval(secs => k * 5),
           'lat', c_lat,
           'lon', c_lon + (abs(mod((k * 2.78)::numeric, 56) - 28) - 14) * m,
           'acc', 5, 'sim', true) order by k)
  into pts from generate_series(21, 40) as k;
  res := public.send_track(r, now(), pts);
  insert into _check (name, ok, detail) values
    ('Nach 3 Minuten gewertet: 5 + 19 × 1,5 = 34',
     jsonb_array_length(res -> 'scored') = 1
       and (res -> 'scored' -> 0 ->> 'points')::int = 34
       and (res -> 'scored' -> 0 ->> 'base')::int = 5
       and (res -> 'scored' -> 0 ->> 'pot')::numeric = 19
       and (res -> 'scored' -> 0 ->> 'factor')::numeric = 1.5,
     (res -> 'scored')::text);

  select * into v_state from game.tile_state where challenge_id = ch and tile_key = center_key;
  insert into _check (name, ok, detail) values
    ('Topf leer, Kachel in Teamfarbe',
     v_state.pot_base = 0 and v_state.team_id = (v_team ->> 'id')::uuid and v_state.last_scored_at = now(),
     format('pot_base=%s team=%s', v_state.pot_base, v_state.team_id));

  -- Ende, dann ohne Foto kein Abschluss, mit Foto gültig.
  res := public.end_round(r);
  insert into _check (name, ok, detail) values
    ('Runde wartet aufs Sackfoto', res -> 'round' ->> 'status' = 'awaiting_photo', (res -> 'round')::text);

  begin
    perform public.finish_round(r, 1, 'home_bin');
    v_err := 'kein Fehler';
  exception when others then
    get stacked diagnostics v_err = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values ('Ohne Foto kein Abschluss', v_err = 'photo_missing', v_err);

  insert into storage.objects (bucket_id, name, owner_id) values ('bags', ch::text || '/' || r::text || '.jpg', a::text);
  res := public.finish_round(r, 1, 'home_bin');
  insert into _check (name, ok, detail) values
    ('Mit Foto gezählt, Wertung gültig',
     res -> 'round' ->> 'status' = 'counted' and (res -> 'scores' -> 0 ->> 'valid')::boolean
       and (res -> 'team' ->> 'points')::int = 34 and (res -> 'team_before' ->> 'points')::int = 0,
     res::text);

  select * into v_row from public.challenge_header where challenge_id = ch;
  insert into _check (name, ok, detail) values
    ('Kopfzeile: 34 Punkte, Platz 1', v_row.my_points = 34 and v_row.team_rank = 1 and v_row.team_points = 34,
     format('my=%s rank=%s team=%s cared=%s/%s', v_row.my_points, v_row.team_rank, v_row.team_points,
            v_row.cared_tiles, v_row.playable_tiles));

  -- B sammelt danach in derselben Kachel: Topf leer, nur der Grundwert.
  -- Dann ein Sprung in die östliche Kachel (zu schnell, zählt nicht), 20 Sekunden gehen und 5 Minuten
  -- Stillstand: davon zählen 3 Minuten, die Kachel wird mit 5 + 19 = 24 gewertet. Das Gehen davor gibt
  -- Luft über der Mindestzeit, sonst entscheidet die letzte Nachkommastelle der Sekunden (real).
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  r2 := (public.start_round(ch) ->> 'id')::uuid;
  update game.round set started_at = now() - interval '14 minutes' where id = r2;
  t0 := now() - interval '13 minutes';

  select jsonb_agg(p order by ord) into pts from (
    select k as ord, jsonb_build_object(
             't', t0 + make_interval(secs => k * 5), 'lat', c_lat,
             'lon', c_lon + (abs(mod((k * 2.78)::numeric, 56) - 28) - 14) * m, 'acc', 5, 'sim', true) as p
    from generate_series(0, 40) as k
    union all
    select 100 + k, jsonb_build_object(
             't', t0 + make_interval(secs => 205 + k * 5), 'lat', c_lat,
             'lon', c_lon + (edge * sqrt(3) + least(k, 4) * 2.78) * m, 'acc', 5, 'sim', true)
    from generate_series(0, 60) as k
  ) s;
  res := public.send_track(r2, now(), pts);
  insert into _check (name, ok, detail) values
    ('B: Mitte nur Grundwert, Osten nach Stillstand 24',
     jsonb_array_length(res -> 'scored') = 2
       and (select bool_and(case e ->> 'tile_key' when center_key then (e ->> 'points')::int = 5
                                                when east_key then (e ->> 'points')::int = 24 end)
            from jsonb_array_elements(res -> 'scored') e),
     (res -> 'scored')::text);
  insert into _check (name, ok, detail) values
    ('B: Sammelzeit 200 + 20 + 180 Sekunden, Sprung zählt nicht',
     (res -> 'round' ->> 'collect_seconds')::int = 400, (res -> 'round' ->> 'collect_seconds'));

  select * into v_state from game.tile_state where challenge_id = ch and tile_key = center_key;
  insert into _check (name, ok, detail) values
    ('Mitte bleibt in Teamfarbe (offenes Team färbt nicht um)', v_state.team_id = (v_team ->> 'id')::uuid,
     v_state.team_id::text);

  select * into v_row from public.ranking_team where challenge_id = ch and is_open;
  insert into _check (name, ok, detail) values
    ('Offenes Team außer Konkurrenz, Punkte erst mit Foto', v_row.rank is null and v_row.points = 0,
     format('rank=%s points=%s', v_row.rank, v_row.points));

  select * into v_row from public.map_public where challenge_id = ch and tile_key = center_key;
  insert into _check (name, ok, detail) values
    ('Öffentliche Karte im Kurztest sofort', v_row.state = 'strong' and v_row.team_name = 'Testteam Lila',
     format('state=%s team=%s pot=%s', v_row.state, v_row.team_name, v_row.pot));

  -- Zu kurze Runde zählt nicht.
  res := public.end_round(r2);
  r2 := (public.start_round(ch) ->> 'id')::uuid;
  update game.round set started_at = now() - interval '2 minutes' where id = r2;
  select jsonb_agg(jsonb_build_object('t', now() - interval '100 seconds' + make_interval(secs => k * 5),
                                      'lat', c_lat + edge * 1.5 * m, 'lon', c_lon + (k * 2.78) * m, 'acc', 5, 'sim', true))
  into pts from generate_series(0, 12) as k;
  perform public.send_track(r2, now(), pts);
  res := public.end_round(r2);
  insert into _check (name, ok, detail) values
    ('Runde unter 3 Minuten zählt nicht', res -> 'round' ->> 'status' = 'void'
       and res -> 'round' ->> 'void_reason' = 'too_short', (res -> 'round')::text);

  -- Zuordnung nach dem Sechseck: Punkte knapp innerhalb und knapp außerhalb der Kanten von „0,0“.
  -- Kanten: Ost bei 75 · √3 / 2 = 64,95 m (senkrecht), Nordspitze bei 75 m. Dazu ein Punkt weit außerhalb.
  r2 := (public.start_round(ch) ->> 'id')::uuid;
  update game.round set started_at = now() - interval '2 minutes' where id = r2;
  t0 := now() - interval '60 seconds';
  select jsonb_agg(jsonb_build_object('t', t0 + make_interval(secs => k), 'lat', c_lat + p.y * m,
                                      'lon', c_lon + p.x * m, 'acc', 5, 'sim', true) order by k)
  into pts
  from (values (1, 64.0, 0.0), (2, 66.0, 0.0), (3, 0.0, 74.0), (4, 3.0, 78.0), (5, -3.0, 78.0), (6, 600.0, 0.0))
       as p(k, x, y);
  perform public.send_track(r2, now(), pts);
  select array_agg(coalesce(tp.tile_key, '-') order by tp.server_time) into v_keys
  from game.track_point tp where tp.round_id = r2;
  insert into _check (name, ok, detail) values
    ('Zuordnung am Rand: 64 m Ost 0,0 · 66 m Ost 1,0 · 74 m Nord 0,0 · knapp darüber 0,1 und -1,1 · weit weg keine',
     v_keys = array['0,0', '1,0', '0,0', '0,1', '-1,1', '-'], array_to_string(v_keys, ' | '));
  res := public.end_round(r2);

  -- Schlüssel nur als „q,r“, keine H3-Indizes und kein Text.
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  begin
    perform public.admin_create_challenge(jsonb_build_object(
      'name', 'Prüfung Schlüssel', 'template', 'kurztest', 'center', jsonb_build_object('lat', c_lat, 'lon', c_lon),
      'radius_m', 300, 'area', extensions.st_asgeojson(extensions.st_buffer(
        extensions.st_setsrid(extensions.st_makepoint(c_lon, c_lat), 4326)::extensions.geography, 300
      )::extensions.geometry)::jsonb,
      'tiles', jsonb_build_array(jsonb_build_object('tile_key', '8a1f00000000fff', 'lat', c_lat, 'lon', c_lon,
                                                    'name', 'x', 'playable', true))));
    v_err := 'kein Fehler';
  exception when check_violation then
    v_err := 'check_violation';
  end;
  insert into _check (name, ok, detail) values ('Schlüssel nur als q,r', v_err = 'check_violation', v_err);

  -- Teamminuten: Jede Personenminute zählt nur für die Kachel mit den meisten Sekunden in dieser Minute.
  -- Die Zeilen entstehen direkt in collect_minute, damit Minuten und Sekunden genau stimmen. Die Minuten
  -- liegen 30 bis 55 Minuten zurück, im Fenster team_window (60 Minuten), aber nicht bei den Minuten oben.
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  tid := (v_team ->> 'id')::uuid;
  base_00 := coalesce((select our_minutes from public.map_team where challenge_id = ch and tile_key = '0,0'), 0);
  base_10 := coalesce((select our_minutes from public.map_team where challenge_id = ch and tile_key = '1,0'), 0);

  -- A wechselt in denselben drei Minuten zwischen „0,0“ und „1,0“:
  -- vor 40 Minuten 40 s / 20 s, vor 39 Minuten 15 s / 45 s, vor 38 Minuten 30 s / 30 s (Gleichstand).
  insert into game.collect_minute (challenge_id, user_id, tile_key, minute, team_id, seconds)
  select ch, a, x.k, m0 - make_interval(mins => x.mm), tid, x.s::real
  from (values ('0,0', 40, 40.0), ('1,0', 40, 20.0), ('0,0', 39, 15.0), ('1,0', 39, 45.0),
               ('0,0', 38, 30.0), ('1,0', 38, 30.0)) as x(k, mm, s);

  select array_agg(tm.tile_key order by tm.minute) into v_keys
  from game.team_minutes(ch, m0 - interval '41 minutes', m0 - interval '37 minutes') tm
  where tm.user_id = a;
  insert into _check (name, ok, detail) values
    ('Teamminuten: eine Person wechselt zwischen zwei Kacheln, je Minute zählt eine (Gleichstand: kleinerer Schlüssel)',
     v_keys = array['0,0', '1,0', '0,0'], array_to_string(v_keys, ' | '));

  insert into _check (name, ok, detail)
  select 'Teamkarte: aus drei Minuten wird 2 × „0,0“ und 1 × „1,0“, nicht 3 und 3',
         (coalesce((select our_minutes from public.map_team where challenge_id = ch and tile_key = '0,0'), 0) - base_00) = 2
         and (coalesce((select our_minutes from public.map_team where challenge_id = ch and tile_key = '1,0'), 0) - base_10) = 1,
         format('0,0: +%s, 1,0: +%s',
                coalesce((select our_minutes from public.map_team where challenge_id = ch and tile_key = '0,0'), 0) - base_00,
                coalesce((select our_minutes from public.map_team where challenge_id = ch and tile_key = '1,0'), 0) - base_10);

  -- Zwei Mitglieder desselben Teams in derselben Minute in derselben Kachel zählen einmal.
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  perform public.join_team(v_team ->> 'code');
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  insert into game.collect_minute (challenge_id, user_id, tile_key, minute, team_id, seconds)
  values (ch, a, '1,0', m0 - interval '30 minutes', tid, 50), (ch, b, '1,0', m0 - interval '30 minutes', tid, 55);
  insert into _check (name, ok, detail)
  select 'Teamminuten: zwei Mitglieder in derselben Minute und Kachel zählen einmal',
         (coalesce((select our_minutes from public.map_team where challenge_id = ch and tile_key = '1,0'), 0) - base_10) = 2,
         format('1,0: +%s (eine Minute von A, eine von A und B zusammen)',
                coalesce((select our_minutes from public.map_team where challenge_id = ch and tile_key = '1,0'), 0) - base_10);

  -- Teamfarbe: A (Lila) hat in fünf Minuten je 10 s in „-1,0“ und 50 s in „-1,-1“, C (Koralle) in drei
  -- anderen Minuten je 60 s in „-1,0“. Nach der alten Zählung hielte Lila „-1,0“ mit 5 gegen 3 Minuten,
  -- jetzt zählt für Lila nur „-1,-1“, und „-1,0“ gehört Koralle.
  insert into auth.users (id, aud, role, is_anonymous, created_at, updated_at)
  values (c, 'authenticated', 'authenticated', true, now(), now());
  perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  perform public.join_challenge(v_ch ->> 'invite_code');
  v_teamc := public.create_team(ch, 'Testteam Koralle', 'koralle');

  insert into game.collect_minute (challenge_id, user_id, tile_key, minute, team_id, seconds)
  select ch, a, x.k, m0 - make_interval(mins => mm), tid, x.s::real
  from generate_series(51, 55) as mm, (values ('-1,0', 10.0), ('-1,-1', 50.0)) as x(k, s);
  insert into game.collect_minute (challenge_id, user_id, tile_key, minute, team_id, seconds)
  select ch, c, '-1,0', m0 - make_interval(mins => mm), (v_teamc ->> 'id')::uuid, 60
  from generate_series(46, 48) as mm;

  v_owner := game.update_owner(ch, '-1,0', now(), null);
  insert into _check (name, ok, detail)
  select 'Teamfarbe: „-1,0“ gehört Koralle (3 dominante Minuten), nicht Lila (0 von 5 Minuten)',
         v_owner = (v_teamc ->> 'id')::uuid and not s.contested, format('contested=%s', s.contested)
  from game.tile_state s where s.challenge_id = ch and s.tile_key = '-1,0';
  v_owner := game.update_owner(ch, '-1,-1', now(), null);
  insert into _check (name, ok, detail) values
    ('Teamfarbe: „-1,-1“ gehört Lila (5 dominante Minuten)', v_owner = tid, v_owner::text);

  perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated')::text, true);
  insert into _check (name, ok, detail)
  select 'Teamkarte für Koralle: „-1,0“ 3 eigene, 0 fremde Minuten (nicht 5)',
         v.our_minutes = 3 and v.other_minutes = 0, format('our=%s other=%s', v.our_minutes, v.other_minutes)
  from public.map_team v where v.challenge_id = ch and v.tile_key = '-1,0';

  -- Sammelzeit bleibt unberührt: my_today zählt weiter die Sekunden jeder Kachel einzeln (heute gesammelt:
  -- 5 × 10 s in „-1,0“ und 5 × 50 s in „-1,-1“, sofern die Minuten nach Mitternacht Berliner Zeit liegen).
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  select coalesce(sum(t.seconds), 0) into v_n from public.my_today t
  where t.challenge_id = ch and t.tile_key in ('-1,0', '-1,-1');
  insert into _check (name, ok, detail)
  select 'Sammelzeit heute (my_today) zählt die Sekunden jeder Kachel einzeln, nicht nur die dominante', v_n = e.secs,
         format('my_today %s s, collect_minute %s s', v_n, e.secs)
  from (select coalesce(sum(x.s), 0) as secs
        from (select round(sum(cm.seconds))::integer as s
              from game.collect_minute cm join game.challenge c on c.id = cm.challenge_id
              where cm.challenge_id = ch and cm.user_id = a and cm.tile_key in ('-1,0', '-1,-1')
                and cm.minute >= game.day_start(c.timezone, game.local_day(c.timezone, now()))
              group by cm.tile_key) x) e;

  -- Löschen räumt alles ab, sobald der Speicher leer ist.
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  begin
    perform public.delete_challenge(ch);
    v_err := 'kein Fehler';
  exception when others then
    get stacked diagnostics v_err = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values ('Löschen verlangt leeren Speicher', v_err = 'storage_not_empty', v_err);
end
$$;

select n, name, ok, detail from _check order by n;

rollback;
