-- Prüft map_for_me (was die angemeldete Person in einer Kachel jetzt bekäme) und challenge_day (wann der
-- Tag endet): heute gewertet, Team live, offenes Team, „Ohne Team“, fremde Kachel, gestern gewertet, Teile der
-- Summe mit Lagefaktor, nicht Mitglied, beendete Challenge und ohne Konto. In einer Transaktion mit Rollback. Die Koordinaten sind
-- künstlich (knapp neben 0° N, 0° O, im Atlantik), keine echten Spuren.
--
--   lokal:   docker exec -i supabase_db_stadtsammeln psql -U postgres < supabase/checks/value_for_me.sql
--   Server:  wie die anderen Prüfungen (hosting/README.md)
--
-- Ergebnis: eine Zeile je Prüfung mit ok = true/false. Nichts bleibt in der Datenbank.

begin;

create temp table _check (n serial, name text, ok boolean, detail text) on commit drop;
grant all on _check to anon, authenticated;
grant usage on sequence _check_n_seq to anon, authenticated;

do $$
declare
  a uuid := gen_random_uuid();    -- Admin, legt die Challenges an
  b uuid := gen_random_uuid();    -- Team nur mit Code, hat heute 0,1 gewertet
  b2 uuid := gen_random_uuid();   -- im selben Team, hat nichts gewertet
  c uuid := gen_random_uuid();    -- offenes Team
  d uuid := gen_random_uuid();    -- ohne Team (Sammelteam)
  x uuid := gen_random_uuid();    -- fremdes Team nur mit Code
  e uuid := gen_random_uuid();    -- angemeldet, aber nicht in der Challenge
  m double precision := 1.0 / 111320;   -- Grad je Meter am Äquator
  c_lat double precision := 0.01;
  c_lon double precision := 0.01;
  edge double precision := 75;
  v_tiles jsonb;
  pub uuid;
  fin uuid;
  zu uuid;
  auf uuid;
  fremd uuid;
  v_round uuid;
  v_round_old uuid;
  v_today date;
  v_tz text;
  v_txt text;
  v_n integer;
  v_err text;
  v_row record;
begin
  insert into auth.users (id, aud, role, is_anonymous, created_at, updated_at)
  select u, 'authenticated', 'authenticated', true, now(), now() from unnest(array[a, b, b2, c, d, x, e]) as u;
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

  -- Öffentliche Challenge mit den Regeln der Kommune (fremde Wertungen nach 30 Minuten), dazu eine, die
  -- gleich wieder endet.
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  pub := (public.admin_create_challenge(jsonb_build_object(
    'name', 'Prüfung Wert für mich', 'template', 'kommune_21',
    'center', jsonb_build_object('lat', c_lat, 'lon', c_lon), 'radius_m', 300,
    'area', extensions.st_asgeojson(extensions.st_buffer(
              extensions.st_setsrid(extensions.st_makepoint(c_lon, c_lat), 4326)::extensions.geography, 300
            )::extensions.geometry)::jsonb,
    'tiles', v_tiles)) ->> 'id')::uuid;
  perform public.admin_start_challenge(pub, now() - interval '2 hours');
  fin := (public.admin_create_challenge(jsonb_build_object(
    'name', 'Prüfung Wert für mich beendet', 'template', 'kommune_21',
    'center', jsonb_build_object('lat', c_lat, 'lon', c_lon), 'radius_m', 300,
    'area', extensions.st_asgeojson(extensions.st_buffer(
              extensions.st_setsrid(extensions.st_makepoint(c_lon, c_lat), 4326)::extensions.geography, 300
            )::extensions.geometry)::jsonb,
    'tiles', v_tiles)) ->> 'id')::uuid;
  perform public.admin_start_challenge(fin, now() - interval '2 hours');
  select timezone into v_tz from game.challenge where id = pub;
  v_today := game.local_day(v_tz, now());

  -- Teams: zu (b, b2), auf (c, offen), fremd (x), d ohne Team. b ist auch in der beendeten Challenge.
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  perform public.join_public_challenge(pub);
  zu := (public.create_team(pub, 'Prüfteam Zu', 'lila') ->> 'id')::uuid;
  perform public.join_public_challenge(fin);
  perform set_config('request.jwt.claims', json_build_object('sub', b2, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  perform public.join_team((select code from game.team where id = zu));
  perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  perform public.join_public_challenge(pub);
  auf := (public.create_team(pub, 'Prüfteam Auf', 'blau', true) ->> 'id')::uuid;
  perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  perform public.join_public_challenge(pub);
  fremd := (public.create_team(pub, 'Prüfteam Fremd', 'gruen') ->> 'id')::uuid;
  perform set_config('request.jwt.claims', json_build_object('sub', d, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  perform public.join_public_challenge(pub);
  perform set_config('request.jwt.claims', json_build_object('sub', e, 'role', 'authenticated')::text, true);
  perform public.confirm_age();

  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  perform public.admin_end_challenge(fin);

  -- Ausgangslage: überall Topf 20 (live und für fremde Augen), Lagefaktor 1, also 5 + 20 = 25. now() steht in
  -- der Transaktion still, der Topf wächst also nicht. Ausnahmen für die Teile der Summe: 1,1 belebt (Faktor 2),
  -- 1,-1 gemischt (Faktor 1,5) mit Topf 20,33, also 5 + round(30,495) = 35.
  update game.tile set factor = 1 where challenge_id = pub;
  update game.tile set factor = 2 where challenge_id = pub and tile_key = '1,1';
  update game.tile set factor = 1.5 where challenge_id = pub and tile_key = '1,-1';
  update game.tile_state
  set pot_base = 20, pot_since = now(), public_pot_base = 20, public_pot_since = now(),
      team_id = null, last_scored_at = null, public_team_id = null, public_last_scored_at = null, contested = false
  where challenge_id = pub;
  update game.tile_state set pot_base = 20.33, public_pot_base = 20.33 where challenge_id = pub and tile_key = '1,-1';

  -- 0,0: Team Zu hat vor 5 Minuten gewertet, live ist der Topf leer, für fremde Augen noch nicht freigegeben.
  -- 1,0: ebenso das offene Team Auf. -1,0: ebenso das fremde Team. 0,1: b hat heute gewertet. 1,1: b hat gestern
  -- gewertet, der Topf ist seitdem auf 2 gewachsen (live), für fremde Augen steht er noch bei 20.
  update game.tile_state set team_id = zu, last_scored_at = now() - interval '5 minutes', pot_base = 0
  where challenge_id = pub and tile_key in ('0,0', '0,1');
  update game.tile_state set team_id = zu, last_scored_at = now() - interval '1 day', pot_base = 2
  where challenge_id = pub and tile_key = '1,1';
  update game.tile_state set team_id = auf, last_scored_at = now() - interval '5 minutes', pot_base = 0
  where challenge_id = pub and tile_key = '1,0';
  update game.tile_state set team_id = fremd, last_scored_at = now() - interval '5 minutes', pot_base = 0
  where challenge_id = pub and tile_key = '-1,0';

  insert into game.round (challenge_id, user_id, team_id, started_at, ended_at, end_reason, status)
  values (pub, b, zu, now() - interval '20 minutes', now() - interval '4 minutes', 'user', 'counted')
  returning id into v_round;
  insert into game.round (challenge_id, user_id, team_id, started_at, ended_at, end_reason, status)
  values (pub, b, zu, now() - interval '1 day 20 minutes', now() - interval '1 day 4 minutes', 'user', 'counted')
  returning id into v_round_old;
  insert into game.score (challenge_id, tile_key, user_id, team_id, round_id, day, scored_at, base_points, pot,
                          factor, points, valid)
  values (pub, '0,1', b, zu, v_round, v_today, now() - interval '5 minutes', 5, 20, 1, 25, true),
         (pub, '1,1', b, zu, v_round_old, v_today - 1, now() - interval '1 day', 5, 20, 1, 25, true);
  -- Sammelminuten von heute (die laufende Minute liegt immer im heutigen Tag) und von gestern.
  insert into game.collect_minute (challenge_id, user_id, tile_key, minute, team_id, round_id, seconds)
  values (pub, b, '0,0', date_trunc('minute', now()), zu, v_round, 60),
         (pub, b, '0,1', date_trunc('minute', now()), zu, v_round, 60),
         (pub, b, '1,1', date_trunc('minute', now() - interval '1 day'), zu, v_round_old, 60),
         (pub, c, '1,0', date_trunc('minute', now()), auf, null, 60),
         (pub, x, '-1,0', date_trunc('minute', now()), fremd, null, 60);

  -- b: Team Zu, live.
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select string_agg(tile_key || '=' || value_for_me || case when scored_today then '✓' else '' end, ' '
                    order by tile_key), count(*)
  into v_txt, v_n
  from public.map_for_me where challenge_id = pub and tile_key in ('-1,0', '0,0', '0,1', '1,0', '1,1');
  reset role;
  insert into _check (name, ok, detail) values
    ('Heute gewertet: 0 mit Kennzeichen, Team live 5, fremde und offene Kachel 25, gestern gewertet 5 + 2 × 2',
     v_txt = '-1,0=25 0,0=5 0,1=0✓ 1,0=25 1,1=9', coalesce(v_txt, '–'));

  set local role authenticated;
  select count(*) into v_n from public.map_for_me where challenge_id = pub;
  select string_agg(tile_key || '=' || coalesce(base_points || '+' || pot_points_for_me, '–') || '×' || factor, ' '
                    order by tile_key)
  into v_txt
  from public.map_for_me where challenge_id = pub and tile_key in ('-1,0', '0,0', '0,1', '1,-1', '1,1');
  select v_n * 1000 + count(*) into v_n from public.map_for_me
  where challenge_id = pub and not scored_today and base_points + pot_points_for_me <> value_for_me;
  reset role;
  insert into _check (name, ok, detail) values ('Eine Zeile je spielbarer Kachel', v_n = 9000, v_n::text);
  insert into _check (name, ok, detail) values
    ('Teile der Summe: Grundwert aus den Regeln, Topfpunkte gerundet wie in der Wertung, heute gewertet ohne Teile',
     v_txt = '-1,0=5+20×1.0 0,0=5+0×1.0 0,1=–×1.0 1,-1=5+30×1.5 1,1=5+4×2.0'
     and (select (rules ->> 'base_points')::integer from game.challenge where id = pub) = 5,
     coalesce(v_txt, '–'));

  -- b2: dasselbe Team, selbst nichts gewertet. Das Team ist live, gewertet hat nur b.
  perform set_config('request.jwt.claims', json_build_object('sub', b2, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select string_agg(tile_key || '=' || value_for_me || case when scored_today then '✓' else '' end, ' '
                    order by tile_key)
  into v_txt
  from public.map_for_me where challenge_id = pub and tile_key in ('0,0', '0,1');
  reset role;
  insert into _check (name, ok, detail) values
    ('Team live: Mitglied ohne eigene Wertung sieht den leeren Topf ohne Kennzeichen',
     v_txt = '0,0=5 0,1=5', coalesce(v_txt, '–'));

  -- c: offenes Team. Die eigene Wertung von vor 5 Minuten zeigt die Teamkarte nicht, nur den Stand für fremde Augen.
  perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select string_agg(tile_key || '=' || value_for_me, ' ' order by tile_key) into v_txt
  from public.map_for_me where challenge_id = pub and tile_key in ('0,0', '1,0');
  reset role;
  insert into _check (name, ok, detail) values
    ('Offenes Team: Stand für fremde Augen, auch in der eigenen Kachel', v_txt = '0,0=25 1,0=25', coalesce(v_txt, '–'));

  -- d: ohne Team, nur der Stand für fremde Augen (Topf 20, auf 1,1 mal 2, auf 1,-1 20,33 mal 1,5).
  perform set_config('request.jwt.claims', json_build_object('sub', d, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select string_agg(distinct value_for_me || case when scored_today then '✓' else '' end, ','
                    order by value_for_me || case when scored_today then '✓' else '' end), count(*)
  into v_txt, v_n
  from public.map_for_me where challenge_id = pub;
  reset role;
  insert into _check (name, ok, detail) values
    ('Ohne Team: überall der Stand für fremde Augen', v_txt = '25,35,45' and v_n = 9,
     coalesce(v_txt, '–') || ' / ' || v_n);

  -- x: fremdes Team. Die eigene Kachel live, die von Zu nicht.
  perform set_config('request.jwt.claims', json_build_object('sub', x, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select string_agg(tile_key || '=' || value_for_me, ' ' order by tile_key) into v_txt
  from public.map_for_me where challenge_id = pub and tile_key in ('-1,0', '0,0');
  reset role;
  insert into _check (name, ok, detail) values
    ('Fremde Kachel: Stand für fremde Augen, eigene live', v_txt = '-1,0=5 0,0=25', coalesce(v_txt, '–'));

  -- e: angemeldet, nicht in der Challenge. Die öffentliche Karte sieht e, einen Wert für sich nicht.
  perform set_config('request.jwt.claims', json_build_object('sub', e, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into v_n from public.map_for_me where challenge_id = pub;
  select v_n * 1000 + count(*) into v_n from public.map_public where challenge_id = pub;
  reset role;
  insert into _check (name, ok, detail) values
    ('Nicht Mitglied: kein Wert für mich, öffentliche Karte schon', v_n = 9, v_n::text);

  -- b in der beendeten Challenge: keine Werte und kein Tag.
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into v_n from public.map_for_me where challenge_id = fin;
  select v_n * 1000 + count(*) into v_n from public.challenge_day where challenge_id = fin;
  select v_n * 1000 + count(*) into v_n from public.map_public where challenge_id = fin;
  reset role;
  insert into _check (name, ok, detail) values
    ('Beendete Challenge: keine Werte und kein Tag', (select status from game.challenge where id = fin) = 'ended'
     and v_n = 9, v_n::text);

  -- Tag der Challenge: endet um Mitternacht in ihrer Zeitzone, seconds_left vom Server.
  set local role authenticated;
  select * into v_row from public.challenge_day where challenge_id = pub;
  reset role;
  insert into _check (name, ok, detail) values
    ('Tag endet um Mitternacht in der Zeitzone der Challenge',
     v_row.day = v_today and v_row.ends_at > now()
     and (v_row.ends_at at time zone v_tz) = (v_today + 1)::timestamp
     and abs(v_row.seconds_left - extract(epoch from v_row.ends_at - now())) <= 1
     and v_row.seconds_left between 1 and 25 * 3600,
     format('%s bis %s (%s), noch %s s', v_row.day, v_row.ends_at, v_tz, v_row.seconds_left));

  -- Ohne Konto weder Werte noch Tag.
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  begin
    set local role anon;
    perform 1 from public.map_for_me limit 1;
    v_err := 'kein Fehler';
  exception when others then
    v_err := sqlstate;
  end;
  reset role;
  begin
    set local role anon;
    perform 1 from public.challenge_day limit 1;
    v_err := v_err || ' ' || 'kein Fehler';
  exception when others then
    v_err := v_err || ' ' || sqlstate;
  end;
  reset role;
  insert into _check (name, ok, detail) values ('Nicht für anon', v_err = '42501 42501', v_err);
end
$$;

select n, name, ok, detail from _check order by n;

rollback;
