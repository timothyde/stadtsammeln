-- Prüft admin_end_challenge: Eine laufende Challenge wird beendet, Entwürfe, geplante und beendete
-- Challenges liefern den Fehler mit hint = 'not_running'. In einer Transaktion mit Rollback.
-- Die Koordinaten sind künstlich (knapp neben 0° N, 0° O, im Atlantik), keine echten Spuren.
--
--   lokal:  docker exec -i supabase_db_stadtsammeln psql -U postgres -f - < supabase/checks/end_challenge.sql
--   Cloud:  supabase db query --linked -f supabase/checks/end_challenge.sql
--
-- Ergebnis: eine Zeile je Prüfung mit ok = true/false. Nichts bleibt in der Datenbank.

begin;

create temp table _check (n serial, name text, ok boolean, detail text) on commit drop;

do $$
declare
  a uuid := gen_random_uuid();   -- Admin
  b uuid := gen_random_uuid();   -- Spieler ohne Adminrechte
  m double precision := 1.0 / 111320;   -- Grad je Meter am Äquator
  c_lat double precision := 0.01;
  c_lon double precision := 0.01;
  edge double precision := 75;
  v_tiles jsonb;
  v_new jsonb;
  ch_run uuid;
  ch_plan uuid;
  ch_draft uuid;
  r uuid;
  res jsonb;
  v_before game.challenge;
  v_after game.challenge;
  v_round game.round;
  v_err text;
  v_hint text;
  v_code text;
begin
  insert into auth.users (id, aud, role, is_anonymous, created_at, updated_at)
  values (a, 'authenticated', 'authenticated', true, now(), now()),
         (b, 'authenticated', 'authenticated', true, now(), now());
  update game.profile set role = 'admin' where user_id = a;

  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  perform public.confirm_age();

  -- 9 Sechsecke wie in den anderen Prüfungen (axiale q und r von −1 bis 1).
  select jsonb_agg(jsonb_build_object(
           'tile_key', hq || ',' || hr,
           'lat', c_lat + hr * edge * 1.5 * m,
           'lon', c_lon + hq * edge * sqrt(3) * m + hr * edge * sqrt(3) / 2 * m,
           'name', 'Testkachel ' || hq || '/' || hr,
           'playable', true,
           'poi_count', 0))
  into v_tiles
  from generate_series(-1, 1) as hq, generate_series(-1, 1) as hr;

  -- Drei Challenges: läuft seit 20 Minuten, startet morgen, Entwurf.
  v_new := public.admin_create_challenge(jsonb_build_object(
    'name', 'Prüfung Beenden läuft', 'template', 'kurztest',
    'center', jsonb_build_object('lat', c_lat, 'lon', c_lon), 'radius_m', 300,
    'area', extensions.st_asgeojson(extensions.st_buffer(
              extensions.st_setsrid(extensions.st_makepoint(c_lon, c_lat), 4326)::extensions.geography, 300
            )::extensions.geometry)::jsonb,
    'tiles', v_tiles));
  ch_run := (v_new ->> 'id')::uuid;
  perform public.admin_start_challenge(ch_run, now() - interval '20 minutes');

  v_new := public.admin_create_challenge(jsonb_build_object(
    'name', 'Prüfung Beenden geplant', 'template', 'kurztest',
    'center', jsonb_build_object('lat', c_lat, 'lon', c_lon), 'radius_m', 300,
    'area', extensions.st_asgeojson(extensions.st_buffer(
              extensions.st_setsrid(extensions.st_makepoint(c_lon, c_lat), 4326)::extensions.geography, 300
            )::extensions.geometry)::jsonb,
    'tiles', v_tiles));
  ch_plan := (v_new ->> 'id')::uuid;
  perform public.admin_start_challenge(ch_plan, now() + interval '1 day');

  v_new := public.admin_create_challenge(jsonb_build_object(
    'name', 'Prüfung Beenden Entwurf', 'template', 'kurztest',
    'center', jsonb_build_object('lat', c_lat, 'lon', c_lon), 'radius_m', 300,
    'starts_at', now() + interval '2 days',
    'area', extensions.st_asgeojson(extensions.st_buffer(
              extensions.st_setsrid(extensions.st_makepoint(c_lon, c_lat), 4326)::extensions.geography, 300
            )::extensions.geometry)::jsonb,
    'tiles', v_tiles));
  ch_draft := (v_new ->> 'id')::uuid;

  insert into _check (name, ok, detail)
  select 'Ausgangslage: läuft, geplant, Entwurf',
         array_agg(status order by array_position(array[ch_run, ch_plan, ch_draft], id))
           = array['running', 'scheduled', 'draft'],
         string_agg(name || '=' || status, ', ')
  from game.challenge where id in (ch_run, ch_plan, ch_draft);

  -- Laufende Challenge mit laufender Runde beenden.
  r := (public.start_round(ch_run) ->> 'id')::uuid;
  select * into v_before from game.challenge where id = ch_run;
  res := public.admin_end_challenge(ch_run);
  select * into v_after from game.challenge where id = ch_run;
  insert into _check (name, ok, detail) values
    ('Laufende Challenge ist beendet', v_after.status = 'ended' and res ->> 'status' = 'ended', res::text);
  insert into _check (name, ok, detail) values
    ('Ende ist jetzt, nach dem Start', v_after.ends_at = now() and v_after.ends_at > v_after.starts_at
                                       and v_after.ends_at < v_before.ends_at,
     format('start=%s ende vorher=%s ende jetzt=%s', v_after.starts_at, v_before.ends_at, v_after.ends_at));
  select * into v_round from game.round where id = r;
  insert into _check (name, ok, detail) values
    ('Laufende Runde ist zum Challenge-Ende geschlossen',
     v_round.status <> 'running' and v_round.end_reason = 'challenge_end',
     format('status=%s end_reason=%s', v_round.status, v_round.end_reason));

  -- Ein zweites Mal: schon beendet.
  v_err := null; v_hint := null;
  begin
    perform public.admin_end_challenge(ch_run);
  exception when others then
    get stacked diagnostics v_err = message_text, v_hint = pg_exception_hint;
  end;
  insert into _check (name, ok, detail) values
    ('Beendete Challenge: Fehler not_running', v_hint is not distinct from 'not_running', format('%s (%s)', v_err, v_hint));

  -- Geplante Challenge: Fehler, nichts ändert sich.
  select * into v_before from game.challenge where id = ch_plan;
  v_err := null; v_hint := null;
  begin
    perform public.admin_end_challenge(ch_plan);
  exception when others then
    get stacked diagnostics v_err = message_text, v_hint = pg_exception_hint;
  end;
  select * into v_after from game.challenge where id = ch_plan;
  insert into _check (name, ok, detail) values
    ('Geplante Challenge: Fehler not_running statt Prüfung ends_at > starts_at', v_hint is not distinct from 'not_running',
     format('%s (%s)', v_err, v_hint));
  insert into _check (name, ok, detail) values
    ('Geplante Challenge bleibt geplant mit Start und Ende',
     v_after.status = 'scheduled' and v_after.starts_at = v_before.starts_at and v_after.ends_at = v_before.ends_at,
     format('status=%s start=%s ende=%s', v_after.status, v_after.starts_at, v_after.ends_at));

  -- Entwurf: ebenso.
  v_err := null; v_hint := null;
  begin
    perform public.admin_end_challenge(ch_draft);
  exception when others then
    get stacked diagnostics v_err = message_text, v_hint = pg_exception_hint;
  end;
  insert into _check (name, ok, detail)
  select 'Entwurf: Fehler not_running, bleibt Entwurf', v_hint is not distinct from 'not_running' and status = 'draft',
         format('%s (%s) status=%s', v_err, v_hint, status)
  from game.challenge where id = ch_draft;

  -- Unbekannte Challenge und Spieler ohne Adminrechte.
  v_code := null;
  begin
    perform public.admin_end_challenge(gen_random_uuid());
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate;
  end;
  insert into _check (name, ok, detail) values ('Unbekannte Challenge: P0002', v_code is not distinct from 'P0002', v_code);

  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  v_code := null;
  begin
    perform public.admin_end_challenge(ch_plan);
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate;
  end;
  insert into _check (name, ok, detail) values ('Ohne Adminrechte: 42501', v_code is not distinct from '42501', v_code);
end
$$;

select n, name, ok, detail from _check order by n;

rollback;
