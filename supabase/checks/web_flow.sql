-- Prüft die Abläufe der Web-App in einer Transaktion mit Rollback: Kontaktdaten, Anfrage,
-- Vorschau und Anlegen durch den Job, Freigabe durch den Super-Admin, öffentliche Seiten,
-- „Challenges verwalten“ (Ändern, Beenden, Absagen, Löschen), Mails und Konto löschen.
-- Flächen und Kreise sind künstlich (ein Quadrat um 51° N, 10° O), die Konten auch (example.invalid).
--
--   lokal:  docker exec -i supabase_db_stadtsammeln psql -U postgres -X -q -f - < supabase/checks/web_flow.sql
--   Cloud:  supabase db query --linked -f supabase/checks/web_flow.sql
--
-- Ergebnis: eine Zeile je Prüfung mit ok = true/false. Nichts bleibt in der Datenbank.

begin;

create temp table _check (n serial, name text, ok boolean, detail text) on commit drop;
grant all on _check to authenticated, anon;
grant usage on sequence _check_n_seq to authenticated, anon;

-- Als wer läuft der nächste Aufruf: Konto, Rolle und Stufe der Anmeldung (aal1/aal2).
create function pg_temp.als(p_user uuid, p_aal text default 'aal1') returns void language plpgsql as $$
begin
  if p_user is null then
    perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
    set local role anon;
  else
    perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated', 'aal', p_aal)::text, true);
    set local role authenticated;
  end if;
end
$$;
create function pg_temp.job() returns void language plpgsql as $$
begin
  reset role;
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
end
$$;
create function pg_temp.ok(p_name text, p_ok boolean, p_detail text default null) returns void language sql as $$
  insert into _check (name, ok, detail) values (p_name, coalesce(p_ok, false), p_detail)
$$;

do $$
declare
  adm uuid := gen_random_uuid();     -- Super-Admin mit zweitem Faktor
  appadm uuid := gen_random_uuid();  -- Admin aus der App, anonym, ohne zweiten Faktor
  org uuid := gen_random_uuid();     -- Veranstalterin
  org2 uuid := gen_random_uuid();    -- zweiter Veranstalter
  anon_user uuid := gen_random_uuid();
  m double precision := 1.0 / 111320;
  edge double precision := 75;
  c_lat double precision := 51.0;
  c_lon double precision := 10.0;
  v_square jsonb;
  v_tiles jsonb;
  v_person jsonb := '{"first_name": "Erika", "last_name": "Prüfung", "street": "Teststraße", "house_number": "1",
                      "postal_code": "99999", "city": "Prüfstadt", "organization": "Prüfverein", "phone": "0000 000000"}';
  req uuid;
  req2 uuid;
  ch uuid;
  ch2 uuid;
  ch3 uuid;
  res jsonb;
  job jsonb;
  v_hint text;
  v_err text;
  n integer;
  n2 integer;
  v_status text;
  v_text text;
begin
  insert into auth.users (id, aud, role, email, email_confirmed_at, is_anonymous, created_at, updated_at, raw_app_meta_data)
  values (adm, 'authenticated', 'authenticated', 'pruefung-admin@example.invalid', now(), false, now(), now(), '{}'),
         (org, 'authenticated', 'authenticated', 'pruefung-org@example.invalid', now(), false, now(), now(), '{}'),
         (org2, 'authenticated', 'authenticated', 'pruefung-org2@example.invalid', now(), false, now(), now(), '{}');
  insert into auth.users (id, aud, role, is_anonymous, created_at, updated_at)
  values (appadm, 'authenticated', 'authenticated', true, now(), now()),
         (anon_user, 'authenticated', 'authenticated', true, now(), now());
  update game.profile set role = 'admin' where user_id in (adm, appadm);
  insert into auth.mfa_factors (id, user_id, friendly_name, factor_type, status, created_at, updated_at)
  values (gen_random_uuid(), adm, 'Prüfung', 'totp', 'verified', now(), now());

  v_square := jsonb_build_object('type', 'Polygon', 'coordinates', jsonb_build_array(jsonb_build_array(
    jsonb_build_array(c_lon - 0.0095, c_lat - 0.006), jsonb_build_array(c_lon + 0.0095, c_lat - 0.006),
    jsonb_build_array(c_lon + 0.0095, c_lat + 0.006), jsonb_build_array(c_lon - 0.0095, c_lat + 0.006),
    jsonb_build_array(c_lon - 0.0095, c_lat - 0.006))));
  select jsonb_agg(jsonb_build_object(
           'tile_key', hq || ',' || hr,
           'lat', c_lat + hr * edge * 1.5 * m,
           'lon', c_lon + (hq * edge * sqrt(3) + hr * edge * sqrt(3) / 2) * m / cos(radians(c_lat)),
           'name', 'Testkachel ' || hq || '/' || hr, 'playable', true, 'poi_count', 0))
  into v_tiles
  from generate_series(-3, 3) as hq, generate_series(-3, 3) as hr;

  -- Kontaktdaten ---------------------------------------------------------------------------
  perform pg_temp.als(anon_user);
  begin
    perform public.set_organizer(v_person);
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform pg_temp.ok('Anonyme Konten können nicht anfragen', v_hint = 'email_required', v_hint);

  perform pg_temp.als(org);
  begin
    perform public.set_organizer(v_person || '{"postal_code": "123"}');
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform pg_temp.ok('Postleitzahl wird geprüft', v_hint = 'postal_code', v_hint);

  perform public.set_organizer(v_person);
  select count(*) into n from public.my_organizer where complete and organization_kind = 'sonstige';
  perform pg_temp.ok('Kontaktdaten gespeichert', n = 1);

  -- Anfrage --------------------------------------------------------------------------------
  res := public.save_request(null, jsonb_build_object(
    'area', jsonb_build_object('kind', 'drawn', 'drawn', v_square),
    'name', 'Prüf-Challenge', 'description', 'Wir räumen im Prüfgebiet auf.',
    'starts_at', now() + interval '5 days', 'ends_at', now() + interval '26 days',
    'template', 'kommune_21', 'visibility', 'public', 'host_public', true));
  req := (res ->> 'id')::uuid;
  perform pg_temp.ok('Entwurf angelegt', res ->> 'status' = 'draft', res ->> 'status');
  perform pg_temp.ok('Entwurf meldet fehlende Zustimmung',
                     (select bool_or(e ->> 'code' = 'terms_missing') from jsonb_array_elements(res -> 'errors') e));

  begin
    perform public.submit_request(req, false);
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform pg_temp.ok('Einreichen ohne Zustimmung scheitert', v_hint = 'incomplete', v_hint);

  res := public.submit_request(req, true);
  perform pg_temp.ok('Anfrage eingereicht', res ->> 'status' = 'submitted', res ->> 'status');

  perform pg_temp.als(org2);
  perform public.set_organizer(v_person || '{"first_name": "Max", "organization": null}');
  select count(*) into n from public.my_requests;
  begin
    perform public.save_request(req, '{"name": "Übernommen"}');
    v_err := null;
  exception when others then
    v_err := sqlerrm;
  end;
  perform pg_temp.ok('Fremde Anfragen bleiben unsichtbar und gesperrt', n = 0 and v_err is not null, v_err);

  -- Sichtbarkeit für den Super-Admin
  perform pg_temp.als(org);
  select count(*) into n from public.admin_requests;
  perform pg_temp.als(adm, 'aal1');
  select count(*) into n2 from public.admin_requests;
  perform pg_temp.ok('Prüfliste nur mit zweitem Faktor', n = 0 and n2 = 0, format('veranstalterin=%s aal1=%s', n, n2));
  perform pg_temp.als(adm, 'aal2');
  select count(*) into n from public.admin_requests where id = req;
  perform pg_temp.ok('Super-Admin sieht die Anfrage', n = 1);

  begin
    perform public.admin_approve_request(req, 'Passt, Verein bekannt.');
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform pg_temp.ok('Freigabe wartet auf die Vorschau', v_hint = 'preview_pending', v_hint);

  -- Vorschau durch den Job -----------------------------------------------------------------
  perform pg_temp.als(org);
  begin
    perform public.job_next_request();
    v_err := null;
  exception when insufficient_privilege then
    v_err := 'gesperrt';
  end;
  perform pg_temp.ok('Job-Funktionen nur mit Dienstschlüssel', v_err = 'gesperrt', v_err);

  perform pg_temp.job();
  job := public.job_next_request();
  perform pg_temp.ok('Job holt die Vorschau', job ->> 'id' = req::text and job ->> 'task' = 'preview', job ->> 'task');
  res := public.job_set_area(req, (job ->> 'version')::timestamptz, job -> 'drawn',
                             jsonb_build_object('lat', c_lat, 'lon', c_lon), 'Prüfgebiet');
  res := public.job_set_preview(req, (job ->> 'version')::timestamptz,
                                jsonb_build_object('tile_edge_m', 75, 'osm', false, 'named', 0, 'reach_m', 900), v_tiles);
  perform pg_temp.ok('Vorschau gespeichert', res ->> 'stale' = 'false', res::text);

  -- Ändern und freigeben -------------------------------------------------------------------
  perform pg_temp.als(adm, 'aal2');
  begin
    perform public.admin_update_request(req, '{"name": "Mitmach-Challenge Prüfstadt"}', null);
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  -- Vor der Entscheidung ist die Begründung freiwillig: Die anfragende Person sieht die Änderung ohnehin.
  perform pg_temp.ok('Anfrage ändern geht ohne Begründung', v_hint is null, v_hint);
  res := public.admin_update_request(req, '{"name": "Mitmach-Challenge Prüfstadt"}', 'Name nach Vorgabe');
  perform pg_temp.ok('Änderung steht an der Anfrage', res -> 'admin_changes' ? 'name' and res ->> 'status' = 'in_review',
                     res ->> 'status');

  res := public.admin_approve_request(req, 'Passt, Verein bekannt.');
  perform pg_temp.ok('Freigegeben', res ->> 'status' = 'approved' and res ->> 'job_task' = 'create', res ->> 'job_task');

  perform pg_temp.job();
  job := public.job_next_request();
  res := public.job_create_challenge(req, (job ->> 'version')::timestamptz);
  ch := (res ->> 'challenge_id')::uuid;
  perform pg_temp.ok('Job legt die Challenge an', ch is not null and res ->> 'status' = 'scheduled', res::text);
  select count(*) into n from game.tile where challenge_id = ch;
  select count(*) into n2 from game.team_member where challenge_id = ch;
  perform pg_temp.ok('Kacheln aus der Vorschau, niemand automatisch im Team', n = 49 and n2 = 0, format('kacheln=%s mitglieder=%s', n, n2));
  select c.name || '|' || coalesce(c.host_name, '-') || '|' || (c.created_by = adm)::text into v_text from game.challenge c where c.id = ch;
  perform pg_temp.ok('Name, Veranstalter und Ersteller', v_text = 'Mitmach-Challenge Prüfstadt|Prüfverein|true', v_text);
  job := public.job_next_request();
  perform pg_temp.ok('Danach die Umrisse', job ->> 'task' = 'tiles' and jsonb_array_length(job -> 'tiles') = 49, job ->> 'task');
  perform public.job_tiles_done(req, (job ->> 'version')::timestamptz);
  perform pg_temp.ok('Keine Arbeit mehr', public.job_next_request() is null);
  select count(*) into n from game.admin_log where request_id = req and action in ('request_updated', 'request_approved', 'challenge_created');
  perform pg_temp.ok('Protokoll mit Änderung, Freigabe und Anlegen', n = 3, n::text);

  -- Öffentlich -----------------------------------------------------------------------------
  perform pg_temp.als(null);
  select count(*) into n from jsonb_array_elements(public.list_public_challenges()) x where x ->> 'id' = ch::text;
  perform pg_temp.ok('Landingpage zeigt die öffentliche Challenge', n = 1);
  res := public.challenge_page(ch);
  perform pg_temp.ok('Challenge-Seite ohne Konto', res ->> 'viewer' = 'public' and res ->> 'host_name' = 'Prüfverein'
                     and not res ? 'invite_code' or res ->> 'invite_code' is null, res ->> 'viewer');
  select jsonb_array_length(public.challenge_page_map(ch)) into n;
  perform pg_temp.ok('Karte der Challenge-Seite', n = 49, n::text);
  if to_regprocedure('public.find_challenges(double precision,double precision)') is not null then
    perform pg_temp.als(appadm);
    execute 'select count(*) from jsonb_array_elements(public.find_challenges($1, $2)) x where x ->> ''id'' = $3'
      into n using c_lat, c_lon, ch::text;
    perform pg_temp.ok('In der App über find_challenges zu finden', n = 1, n::text);
  end if;

  perform pg_temp.als(org);
  select count(*) into n from public.my_hosted_challenges where id = ch;
  perform pg_temp.ok('Veranstalterin sieht ihre Challenge', n = 1);

  -- Überschneidung -------------------------------------------------------------------------
  perform pg_temp.als(org2);
  res := public.save_request(null, jsonb_build_object(
    'area', jsonb_build_object('kind', 'circle', 'circle', jsonb_build_object('lat', c_lat, 'lon', c_lon, 'radius_m', 500)),
    'name', 'Prüfrunde Kreis', 'description', 'Private Runde im Prüfgebiet.',
    'starts_at', now() + interval '10 days', 'ends_at', now() + interval '12 days',
    'template', 'kurztest', 'visibility', 'public'));
  req2 := (res ->> 'id')::uuid;
  perform public.submit_request(req2, true);
  perform pg_temp.job();
  job := public.job_next_request();
  perform public.job_set_area(req2, (job ->> 'version')::timestamptz,
                              st_asgeojson(st_buffer(st_setsrid(st_makepoint(c_lon, c_lat), 4326)::geography, 500, 18))::jsonb,
                              jsonb_build_object('lat', c_lat, 'lon', c_lon), 'Prüfkreis');
  perform public.job_set_preview(req2, (job ->> 'version')::timestamptz, '{"tile_edge_m": 75, "osm": false}', v_tiles);
  perform pg_temp.als(adm, 'aal2');
  begin
    perform public.admin_approve_request(req2, 'Öffentlich geht nicht.');
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform pg_temp.ok('Öffentliche Überschneidung wird abgelehnt', v_hint = 'overlap', v_hint);
  perform public.admin_update_request(req2, '{"visibility": "invite"}', 'Privat statt öffentlich');
  perform public.admin_approve_request(req2, 'Privat ist erlaubt.');
  perform pg_temp.job();
  job := public.job_next_request();
  ch2 := (public.job_create_challenge(req2, (job ->> 'version')::timestamptz) ->> 'challenge_id')::uuid;
  perform pg_temp.ok('Private Challenge im selben Gebiet angelegt', ch2 is not null);

  perform pg_temp.als(null);
  begin
    perform public.challenge_page(ch2);
    v_err := null;
  exception when others then
    v_err := sqlerrm;
  end;
  perform pg_temp.ok('Private Challenge ohne Konto nicht zu sehen', v_err = 'Challenge nicht gefunden.', v_err);
  perform pg_temp.als(org2);
  res := public.challenge_page(ch2);
  perform pg_temp.ok('Veranstalter sieht den Einladungscode', res ->> 'viewer' = 'host' and res ->> 'invite_code' ~ '^[A-Z0-9]{6}$',
                     res ->> 'viewer');

  -- Challenges verwalten -------------------------------------------------------------------
  perform pg_temp.als(adm, 'aal2');
  res := public.admin_update_challenge(ch, jsonb_build_object('notice', 'Treffpunkt am Rathaus',
                                                              'ends_at', now() + interval '20 days'), 'Ende vorgezogen');
  perform pg_temp.ok('Hinweis und Ende geändert', res ->> 'notice' = 'Treffpunkt am Rathaus');
  reset role;
  select count(*) into n from game.mail_outbox where challenge_id = ch and kind = 'challenge_changed';
  perform pg_temp.als(adm, 'aal2');
  perform pg_temp.ok('Mail „Geändert“ an die Veranstalterin', n = 1, n::text);
  begin
    perform public.admin_update_challenge(ch, '{"overrides": {"tile_edge_m": 100}}', 'Größere Kacheln');
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform pg_temp.ok('Kacheln bleiben fest', v_hint = 'grid_locked', v_hint);
  begin
    perform public.admin_end_challenge(ch, 'Zu früh', null);
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform pg_temp.ok('Geplante lassen sich nicht beenden', v_hint = 'not_running', v_hint);

  res := public.admin_update_challenge(ch, '{"start_now": true}', 'Start vorgezogen');
  reset role;
  select status into v_status from game.challenge where id = ch;
  -- In einer Transaktion steht now() still: Start eine Stunde zurück, als wäre Zeit vergangen.
  update game.challenge set starts_at = now() - interval '1 hour' where id = ch;
  perform pg_temp.ok('Jetzt gestartet', v_status = 'running', v_status);
  select count(*) into n from game.mail_outbox where challenge_id = ch and kind = 'challenge_started';
  perform pg_temp.ok('Keine Startmail direkt nach der Freigabe', n = 0, n::text);
  perform pg_temp.als(adm, 'aal2');

  begin
    perform public.admin_update_challenge(ch, '{"overrides": {"pot_start": 3}}', 'Topf ändern');
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform pg_temp.ok('Regeln nach dem Start fest', v_hint = 'rules_locked', v_hint);

  begin
    perform public.delete_challenge(ch, 'Weg damit', null, false);
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform pg_temp.ok('Laufende erst beenden, dann löschen', v_hint = 'still_running', v_hint);

  perform pg_temp.als(adm, 'aal1');
  begin
    perform public.admin_end_challenge(ch, 'Sturm', null);
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform pg_temp.ok('Mit Faktor, aber ohne Bestätigung gesperrt', v_hint = 'mfa_required', v_hint);

  perform pg_temp.als(adm, 'aal2');
  begin
    perform public.admin_end_challenge(ch, null, null);
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform pg_temp.ok('Beenden braucht eine Begründung', v_hint = 'reason_required', v_hint);
  res := public.admin_end_challenge(ch, 'Sturmschäden im Gebiet', 'Wegen Sturmschäden vorzeitig beendet');
  perform pg_temp.ok('Vorzeitig beendet', res ->> 'status' = 'ended' and res ->> 'notice' like 'Wegen Sturm%', res ->> 'status');
  reset role;
  select count(*) filter (where kind = 'challenge_ended_early'), count(*) filter (where kind = 'challenge_ended')
  into n, n2 from game.mail_outbox where challenge_id = ch;
  perform pg_temp.ok('Mail „Vorzeitig beendet“ statt „Beendet“', n = 1 and n2 = 0, format('vorzeitig=%s beendet=%s', n, n2));
  perform pg_temp.als(org);
  select closed_reason into v_text from public.my_hosted_challenges where id = ch;
  perform pg_temp.ok('Veranstalterin sieht die Begründung', v_text = 'Sturmschäden im Gebiet', v_text);
  select count(*) into n from public.my_requests
  where challenge_id = ch and challenge_status = 'ended' and challenge_ends_at <= now() and challenge_ends_at < ends_at;
  perform pg_temp.ok('Anfrage zeigt das tatsächliche Ende der Challenge', n = 1, n::text);

  perform pg_temp.als(adm, 'aal2');
  begin
    perform public.delete_challenge(ch, 'Aufräumen', 'Falscher Name', true);
    v_hint := null;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform pg_temp.ok('Löschen nur mit genauem Namen', v_hint = 'confirm_name', v_hint);
  res := public.delete_challenge(ch, 'Aufräumen', 'Mitmach-Challenge Prüfstadt', true);
  reset role;
  perform pg_temp.ok('Prüfung vor dem Löschen', res ->> 'ok' = 'true' and exists (select 1 from game.challenge where id = ch));
  perform pg_temp.als(adm, 'aal2');

  -- Absagen vor dem Start
  res := public.delete_challenge(ch2, 'Termin fällt aus', null, false);
  reset role;
  select status into v_status from game.challenge_request where id = req2;
  select count(*) into n from game.mail_outbox where request_id = req2 and kind = 'challenge_cancelled';
  perform pg_temp.ok('Abgesagt: Anfrage abgesagt, Mail raus', res ->> 'action' = 'challenge_cancelled' and v_status = 'cancelled' and n = 1,
                     format('%s %s %s', res ->> 'action', v_status, n));

  -- App-Admins ohne zweiten Faktor wie bisher
  perform pg_temp.als(appadm);
  res := public.admin_create_challenge(jsonb_build_object(
    'name', 'Prüf-Kurztest', 'template', 'kurztest', 'center', jsonb_build_object('lat', c_lat, 'lon', c_lon),
    'radius_m', 500, 'area', st_asgeojson(st_buffer(st_setsrid(st_makepoint(c_lon, c_lat), 4326)::geography, 500, 64))::jsonb,
    'tiles', v_tiles));
  ch3 := (res ->> 'id')::uuid;
  perform public.admin_start_challenge(ch3);
  reset role;
  update game.challenge set starts_at = now() - interval '1 hour' where id = ch3;
  perform pg_temp.als(appadm);
  res := public.admin_end_challenge(ch3);
  perform pg_temp.ok('App: anlegen, starten, beenden ohne Begründung', res ->> 'status' = 'ended', res ->> 'status');
  reset role;
  perform pg_temp.ok('App-Challenge erkannt', game.challenge_origin(ch3) = 'app', game.challenge_origin(ch3));
  select count(*) into n from game.admin_log where challenge_id = ch3 and via = 'app';
  perform pg_temp.ok('Auch App-Aktionen im Protokoll', n = 2, n::text);
  perform pg_temp.als(appadm);
  res := public.delete_challenge(ch3);
  perform pg_temp.ok('App löscht wie bisher', res ->> 'action' = 'challenge_deleted');

  -- Mails ----------------------------------------------------------------------------------
  perform pg_temp.job();
  job := public.job_next_mails(100);
  select count(*) into n from jsonb_array_elements(job) x where x ->> 'to' like 'pruefung-%@example.invalid';
  perform pg_temp.ok('Mail-Job holt die Mails mit Adresse', n >= 8, n::text);
  perform public.job_mail_done((x ->> 'id')::bigint) from jsonb_array_elements(job) x;
  select count(*) into n from game.mail_outbox where sent_at is null and to_user in (org, org2, adm);
  perform pg_temp.ok('Alle verschickt', n = 0, n::text);

  -- Konto löschen --------------------------------------------------------------------------
  perform pg_temp.als(org);
  res := public.delete_organizer();
  perform pg_temp.job();
  select count(*) into n from game.challenge_request where id = req and user_id is null and anonymized_at is not null;
  perform pg_temp.ok('Konto gelöscht, Anfrage ohne Verweis', res ->> 'deleted' = 'true' and n = 1
                     and not exists (select 1 from auth.users where id = org), res::text);
  reset role;
end
$$;

select n, name, ok, detail from _check order by n;

rollback;
