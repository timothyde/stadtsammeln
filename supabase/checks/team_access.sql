-- Prüft offene und geschlossene Teams (Gründen mit Zugang, Teamliste, Beitritt ohne Code, Zugang ändern,
-- verzögerte Teamkarte und Live-Meldungen ohne Kachel für offene Teams), in einer Transaktion mit Rollback.
-- Die Koordinaten sind künstlich (knapp neben 0° N, 0° O, im Atlantik), keine echten Spuren.
--
--   lokal:  supabase db query --local -f supabase/checks/team_access.sql
--   Cloud:  supabase db query --linked -f supabase/checks/team_access.sql
--
-- Ergebnis: eine Zeile je Prüfung mit ok = true/false. Nichts bleibt in der Datenbank.

begin;

create temp table _check (n serial, name text, ok boolean, detail text) on commit drop;
grant all on _check to anon, authenticated;
grant usage on sequence _check_n_seq to anon, authenticated;

do $$
declare
  a uuid := gen_random_uuid();   -- Admin, legt die Challenges an
  b uuid := gen_random_uuid();   -- gründet ein Team nur mit Code
  c uuid := gen_random_uuid();   -- gründet ein offenes Team
  d uuid := gen_random_uuid();   -- neu, tritt dem offenen Team ohne Code bei
  e uuid := gen_random_uuid();   -- neu, kennt den Code von b
  f uuid := gen_random_uuid();   -- neu, will eine Farbe, die ein leeres offenes Team hält
  m double precision := 1.0 / 111320;   -- Grad je Meter am Äquator
  c_lat double precision := 0.01;
  c_lon double precision := 0.01;
  edge double precision := 75;
  v_tiles jsonb;
  pub uuid;
  priv uuid;
  v_invite text;
  zu uuid;
  auf uuid;
  auf_priv uuid;
  sammel uuid;
  res jsonb;
  v_err text;
  v_n integer;
  v_txt text;
  v_ok boolean;
  v_row record;
begin
  insert into auth.users (id, aud, role, is_anonymous, created_at, updated_at)
  select x, 'authenticated', 'authenticated', true, now(), now() from unnest(array[a, b, c, d, e, f]) as x;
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

  -- Eine öffentliche Challenge (Stand für fremde Augen nach 30 Minuten) und eine private mit Code.
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  pub := (public.admin_create_challenge(jsonb_build_object(
    'name', 'Prüfung Teamzugang', 'template', 'kommune_21',
    'center', jsonb_build_object('lat', c_lat, 'lon', c_lon), 'radius_m', 300,
    'area', extensions.st_asgeojson(extensions.st_buffer(
              extensions.st_setsrid(extensions.st_makepoint(c_lon, c_lat), 4326)::extensions.geography, 300
            )::extensions.geometry)::jsonb,
    'tiles', v_tiles)) ->> 'id')::uuid;
  perform public.admin_start_challenge(pub, now() - interval '2 hours');
  res := public.admin_create_challenge(jsonb_build_object(
    'name', 'Prüfung Teamzugang privat', 'template', 'kurztest',
    'center', jsonb_build_object('lat', c_lat, 'lon', c_lon), 'radius_m', 300,
    'area', extensions.st_asgeojson(extensions.st_buffer(
              extensions.st_setsrid(extensions.st_makepoint(c_lon, c_lat), 4326)::extensions.geography, 300
            )::extensions.geometry)::jsonb,
    'tiles', v_tiles));
  priv := (res ->> 'id')::uuid;
  v_invite := res ->> 'invite_code';
  perform public.admin_start_challenge(priv);
  sammel := game.open_team(pub);
  -- Damit die Prüfung mit wenigen Personen auskommt: geschlossene Teams ab 2 Mitgliedern öffentlich.
  update game.challenge set rules = rules || '{"public_team_min": 2}'::jsonb where id = pub;

  -- b gründet wie bisher ohne Angabe: nur mit Code.
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  perform public.join_public_challenge(pub);
  res := public.create_team(pub, 'Prüfteam Zu', 'lila');
  zu := (res ->> 'id')::uuid;
  insert into _check (name, ok, detail) values
    ('Gründen ohne Angabe: nur mit Code', (res ->> 'join_without_code')::boolean = false and res ->> 'code' is not null,
     res::text);

  -- c gründet offen.
  perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  perform public.join_public_challenge(pub);
  res := public.create_team(pub, 'Prüfteam Auf', 'blau', true);
  auf := (res ->> 'id')::uuid;
  insert into _check (name, ok, detail) values
    ('Gründen mit „offen“', (res ->> 'join_without_code')::boolean, res::text);
  begin
    perform public.create_team(pub, 'Ohne Team', 'rot');
    v_err := 'kein Fehler';
  exception when others then
    get stacked diagnostics v_err = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values ('Name „Ohne Team“ ist vergeben', v_err = 'team_name_taken', v_err);

  -- d ist angemeldet, aber noch nicht in der Challenge. Die Liste zeigt das offene Team, nicht das
  -- geschlossene mit einem Mitglied und nie das Sammelteam.
  perform set_config('request.jwt.claims', json_build_object('sub', d, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select string_agg(name || ':' || join_without_code || ':' || members, ',' order by name) into v_txt
  from public.challenge_teams(pub);
  reset role;
  insert into _check (name, ok, detail) values
    ('Teamliste: offenes Team, kleines geschlossenes nicht, Sammelteam nie',
     v_txt = 'Prüfteam Auf:true:1', coalesce(v_txt, '–'));

  begin
    perform public.join_open_team(auf);
    v_err := 'kein Fehler';
  exception when others then
    get stacked diagnostics v_err = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values ('Beitritt ohne Code erst nach Altersbestätigung', v_err = 'age_not_confirmed', v_err);

  perform public.confirm_age();
  set local role authenticated;
  res := public.join_open_team(auf);
  reset role;
  insert into _check (name, ok, detail) values
    ('Beitritt ohne Code ins offene Team, gleich mit in die Challenge',
     game.current_team(pub, d) = auf and res -> 'team' ->> 'id' = auf::text, res -> 'team' ->> 'name');

  begin
    perform public.join_open_team(zu);
    v_err := 'kein Fehler';
  exception when others then
    get stacked diagnostics v_err = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values ('Geschlossenes Team nur mit Code', v_err = 'code_required', v_err);

  begin
    perform public.join_open_team(sammel);
    v_err := 'kein Fehler';
  exception when others then
    get stacked diagnostics v_err = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values ('Sammelteam ist kein offenes Team', v_err = 'unknown_team', v_err);

  begin
    perform public.set_team_access(auf, false);
    v_err := 'kein Fehler';
  exception when others then
    get stacked diagnostics v_err = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values ('Zugang ändert nur, wer gegründet hat', v_err = 'not_founder', v_err);

  -- e tritt b mit Code bei. Damit hat das geschlossene Team 2 Mitglieder und steht in der Liste, ohne Code.
  perform set_config('request.jwt.claims', json_build_object('sub', e, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  perform public.join_team((select code from game.team where id = zu));
  perform set_config('request.jwt.claims', json_build_object('sub', d, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select string_agg(name || ':' || join_without_code || ':' || members || ':' || is_mine, ',' order by name) into v_txt
  from public.challenge_teams(pub);
  select count(*) into v_n from public.challenge_teams(pub) x where to_jsonb(x) ? 'code';
  reset role;
  insert into _check (name, ok, detail) values
    ('Geschlossenes Team ab Mindestgröße in der Liste, offenes zuerst, eigenes markiert',
     v_txt = 'Prüfteam Auf:true:2:true,Prüfteam Zu:false:2:false', coalesce(v_txt, '–'));
  insert into _check (name, ok, detail) values ('Teamliste ohne Codes', v_n = 0, v_n::text);

  -- Teamkarte: c hat gerade eine Kachel gewertet und dort Teamminuten. Für fremde Augen ist noch nichts
  -- freigegeben (public_* leer). Das offene Team sieht davon nichts, nach dem Umstellen auf „nur mit Code“
  -- live alles.
  insert into game.collect_minute (challenge_id, user_id, tile_key, minute, team_id, seconds)
  values (pub, c, '0,0', date_trunc('minute', now()) - interval '3 minutes', auf, 60),
         (pub, c, '0,0', date_trunc('minute', now()) - interval '2 minutes', auf, 60),
         (pub, c, '1,0', date_trunc('minute', now()) - interval '50 minutes', auf, 60);
  update game.tile_state set team_id = auf, last_scored_at = now() - interval '1 minute', contested = true
  where challenge_id = pub and tile_key = '0,0';
  update game.tile_state set public_team_id = auf, public_last_scored_at = now() - interval '45 minutes'
  where challenge_id = pub and tile_key = '-1,0';

  set local role authenticated;
  select string_agg(tile_key || ':' || coalesce(ours, false) || ':' || our_minutes || ':' || contested, ',' order by tile_key) into v_txt
  from public.map_team where challenge_id = pub;
  reset role;
  insert into _check (name, ok, detail) values
    ('Offenes Team: Teamkarte nur mit freigegebenem Stand und alten Teamminuten',
     v_txt = '-1,0:true:0:false,1,0:false:1:false', coalesce(v_txt, '–'));

  perform game.notify('team:' || auf::text, 'tile',
                      jsonb_build_object('challenge_id', pub, 'tile_key', '0,0', 'probe', 'offen'));
  select payload into res from realtime.messages where topic = 'team:' || auf::text and payload ->> 'probe' = 'offen';
  insert into _check (name, ok, detail) values
    ('Offenes Team: Live-Meldung ohne Kachel', res is not null and not res ? 'tile_key', coalesce(res::text, '–'));

  perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated')::text, true);
  res := public.set_team_access(auf, false);
  insert into _check (name, ok, detail) values
    ('Gründerin stellt auf „nur mit Code“', (res ->> 'join_without_code')::boolean = false, res::text);

  perform set_config('request.jwt.claims', json_build_object('sub', d, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select string_agg(tile_key || ':' || coalesce(ours, false) || ':' || our_minutes || ':' || contested, ',' order by tile_key) into v_txt
  from public.map_team where challenge_id = pub;
  select join_without_code into v_row from public.my_team where challenge_id = pub;
  reset role;
  perform game.notify('team:' || auf::text, 'tile',
                      jsonb_build_object('challenge_id', pub, 'tile_key', '0,0', 'probe', 'zu'));
  select payload into res from realtime.messages where topic = 'team:' || auf::text and payload ->> 'probe' = 'zu';
  insert into _check (name, ok, detail) values
    ('Geschlossenes Team: Teamkarte live',
     v_txt = '0,0:true:2:true,1,0:false:1:false', coalesce(v_txt, '–'));
  insert into _check (name, ok, detail) values
    ('Geschlossenes Team: Live-Meldung mit Kachel', res ->> 'tile_key' = '0,0', coalesce(res::text, '–'));
  insert into _check (name, ok, detail) values ('my_team nennt den Zugang', v_row.join_without_code = false,
    coalesce(v_row.join_without_code::text, '–'));

  -- Im Sammelteam kommen Live-Meldungen ohne Kachel. Den Kanal selbst darf es weiter abonnieren.
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  perform public.leave_team(pub);
  set local role authenticated;
  v_ok := game.can_receive('team:' || sammel::text);
  reset role;
  perform game.notify('team:' || sammel::text, 'tile',
                      jsonb_build_object('challenge_id', pub, 'tile_key', '0,0', 'probe', 'sammel'));
  select payload into res from realtime.messages where topic = 'team:' || sammel::text and payload ->> 'probe' = 'sammel';
  insert into _check (name, ok, detail) values
    ('Sammelteam: Kanal erlaubt, Live-Meldung ohne Kachel', v_ok and res is not null and not res ? 'tile_key',
     coalesce(res::text, '–'));

  -- Farben: Ein leeres offenes Team hält seine Farbe, weil es in der Teamliste auf Mitglieder wartet. Ein
  -- leeres geschlossenes gibt sie frei.
  update game.challenge set rules = rules || '{"unique_team_colors": true}'::jsonb where id = pub;
  insert into game.team (challenge_id, name, color, code, join_without_code)
  values (pub, 'Prüfteam Leer auf', 'rot', game.team_code('Leer'), true),
         (pub, 'Prüfteam Leer zu', 'tuerkis', game.team_code('Leer'), false);
  perform set_config('request.jwt.claims', json_build_object('sub', f, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  perform public.join_public_challenge(pub);
  set local role authenticated;
  select string_agg(key || ':' || taken, ',' order by key) into v_txt
  from public.challenge_team_colors where challenge_id = pub and key in ('blau', 'rot', 'tuerkis');
  reset role;
  begin
    perform public.create_team(pub, 'Prüfteam Rot', 'rot');
    v_err := 'kein Fehler';
  exception when others then
    get stacked diagnostics v_err = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values
    ('Farben: leeres offenes Team hält seine, leeres geschlossenes nicht',
     v_txt = 'blau:true,rot:true,tuerkis:false' and v_err = 'color_taken', coalesce(v_txt, '–') || ' / ' || v_err);

  -- Sind alle Farben vergeben, darf ein neues Team eine Farbe teilen: Gründen geht immer.
  insert into game.team (challenge_id, name, color, code, join_without_code)
  select pub, 'Prüfteam Farbe ' || tc.key, tc.key, game.team_code('Farbe'), true
  from game.team_color tc
  where not exists (
    select 1 from game.team t
    where t.challenge_id = pub and t.color = tc.key
      and (t.join_without_code or exists (select 1 from game.team_member m where m.team_id = t.id and m.until is null)));
  set local role authenticated;
  select bool_and(taken), count(*) into v_ok, v_n from public.challenge_team_colors where challenge_id = pub;
  reset role;
  begin
    res := public.create_team(pub, 'Prüfteam Rot', 'rot');
    v_err := 'kein Fehler';
  exception when others then
    get stacked diagnostics v_err = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values
    ('Farben: Sind alle vergeben, teilt ein neues Team eine', v_ok and v_n >= 14 and v_err = 'kein Fehler',
     v_n || ' Farben, alle vergeben: ' || v_ok || ' / ' || v_err);

  -- Private Challenge: Liste und Beitritt ohne Code erst nach dem Einladungscode.
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  perform public.join_challenge(v_invite);
  auf_priv := (public.create_team(priv, 'Privat Auf', 'gruen', true) ->> 'id')::uuid;
  perform set_config('request.jwt.claims', json_build_object('sub', e, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into v_n from public.challenge_teams(priv);
  reset role;
  insert into _check (name, ok, detail) values ('Private Challenge: ohne Beitritt keine Teamliste', v_n = 0, v_n::text);
  begin
    perform public.join_open_team(auf_priv);
    v_err := 'kein Fehler';
  exception when others then
    get stacked diagnostics v_err = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values ('Private Challenge: offenes Team erst nach Einladungscode', v_err = 'not_member', v_err);
  perform public.join_challenge(v_invite);
  set local role authenticated;
  select count(*) into v_n from public.challenge_teams(priv);
  res := public.join_open_team(auf_priv);
  reset role;
  insert into _check (name, ok, detail) values
    ('Private Challenge: nach dem Einladungscode Liste und Beitritt', v_n = 1 and game.current_team(priv, e) = auf_priv,
     v_n::text);

  -- Ohne Konto gibt es keine Teamliste.
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  begin
    set local role anon;
    perform public.challenge_teams(pub);
    v_err := 'kein Fehler';
  exception when others then
    v_err := sqlstate;
  end;
  reset role;
  insert into _check (name, ok, detail) values ('Teamliste nicht für anon', v_err = '42501', v_err);
end
$$;

select n, name, ok, detail from _check order by n;

rollback;
