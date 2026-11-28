-- Anlege-Job und Mailversand (unterlagen/web.md, „Technik“): Der Job holt Arbeit über
-- job_next_request, schreibt Fläche und Vorschau und legt nach der Freigabe die Challenge an.
-- Mails stehen in game.mail_outbox, der Job verschickt sie. Alles nur mit dem Dienstschlüssel
-- (Rolle service_role), nie aus dem Browser.
--
-- Jede Arbeit trägt eine Version (updated_at der Anfrage). Hat jemand die Anfrage seitdem
-- geändert, verwirft der Job sein Ergebnis und holt sie neu. Die Job-Funktionen selbst ändern
-- updated_at nicht.

-- Die Funktionen laufen als security definer, current_user ist dann immer der Eigentümer.
-- Maßgeblich ist deshalb die Rolle im JWT (Dienstschlüssel) oder eine direkte Datenbankverbindung.
create or replace function game.require_job()
returns void
language plpgsql stable
set search_path = game, pg_temp
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' and session_user <> 'postgres' then
    raise exception 'Nur für den Anlege-Job.' using errcode = '42501';
  end if;
end
$$;

-- Die nächste Arbeit: Vorschau für eingereichte Anfragen, Anlegen nach der Freigabe, danach die
-- Umrisse in den Speicher. Sperrt sie für 10 Minuten. Nach fünf Fehlversuchen wartet sie auf
-- „Erneut versuchen“ des Super-Admins (admin_retry_request).
create or replace function public.job_next_request()
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  r game.challenge_request;
  v_rules jsonb;
begin
  perform game.require_job();
  select * into r
  from game.challenge_request q
  where q.job_task is not null
    and q.job_attempts < 5
    and (q.job_locked_until is null or q.job_locked_until < now())
    and ((q.job_task = 'preview' and q.status in ('submitted', 'in_review', 'approved'))
         or (q.job_task = 'create' and q.status = 'approved')
         or (q.job_task = 'tiles' and q.status = 'created' and q.challenge_id is not null))
  order by case q.job_task when 'tiles' then 0 when 'create' then 1 else 2 end, q.updated_at
  limit 1
  for update skip locked;
  if not found then
    return null;
  end if;

  update game.challenge_request
  set job_locked_until = now() + interval '10 minutes', job_attempts = job_attempts + 1
  where id = r.id;

  v_rules := game.merge_rules(r.template, r.overrides);
  return jsonb_build_object(
    'id', r.id,
    'version', r.updated_at,
    'task', r.job_task,
    'attempt', r.job_attempts + 1,
    'area_kind', r.area_kind,
    'zones', r.zones,
    'drawn', case when r.drawn is not null then st_asgeojson(r.drawn, 7)::jsonb end,
    'circle', case when r.circle_center is not null then jsonb_build_object(
                'lat', st_y(r.circle_center::geometry), 'lon', st_x(r.circle_center::geometry), 'radius_m', r.circle_radius_m) end,
    'municipality', r.municipality,
    'municipality_ags', r.municipality_ags,
    'template', r.template,
    'rules', v_rules,
    'name', r.name,
    'starts_at', r.starts_at,
    'ends_at', r.ends_at,
    'visibility', r.visibility,
    -- Für das Anlegen und die Umrisse: Fläche, Mittelpunkt und Kacheln der geprüften Vorschau.
    'area', case when r.job_task <> 'preview' and r.area is not null then st_asgeojson(r.area, 7)::jsonb end,
    'center', case when r.center is not null then jsonb_build_object(
                'lat', st_y(r.center::geometry), 'lon', st_x(r.center::geometry)) end,
    'tile_edge_m', coalesce((r.preview ->> 'tile_edge_m')::numeric, (v_rules ->> 'tile_edge_m')::numeric),
    'tiles', case when r.job_task = 'tiles' then r.preview_tiles end,
    'challenge_id', r.challenge_id
  );
end
$$;

create or replace function game.job_request(p_request uuid, p_version timestamptz, p_task text)
returns game.challenge_request
language plpgsql
set search_path = game, pg_temp
as $$
declare
  r game.challenge_request;
begin
  select * into r from game.challenge_request where id = p_request for update;
  if not found or r.updated_at is distinct from p_version or r.job_task is distinct from p_task then
    return null;
  end if;
  return r;
end
$$;

-- Fläche und Mittelpunkt. p_area als GeoJSON (Polygon oder MultiPolygon), p_center {lat, lon},
-- p_center_name z. B. der Name der Kommune. Gibt {stale: true} zurück, wenn die Arbeit veraltet ist.
create or replace function public.job_set_area(p_request uuid, p_version timestamptz, p_area jsonb,
                                               p_center jsonb, p_center_name text default null)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  r game.challenge_request;
  v_area geography;
  v_center geography;
begin
  perform game.require_job();
  r := game.job_request(p_request, p_version, 'preview');
  if r.id is null then
    return jsonb_build_object('stale', true);
  end if;
  begin
    v_area := st_multi(st_makevalid(st_setsrid(st_geomfromgeojson(p_area::text), 4326)))::geography;
    v_center := st_setsrid(st_makepoint((p_center ->> 'lon')::double precision, (p_center ->> 'lat')::double precision), 4326)::geography;
  exception when others then
    raise exception 'Fläche oder Mittelpunkt ungültig.' using errcode = '22023', hint = 'area_invalid';
  end;
  if st_isempty(v_area::geometry) or not game.in_germany(v_area) or not game.in_germany(v_center) then
    raise exception 'Fläche liegt nicht in Deutschland.' using errcode = '22023', hint = 'outside_germany';
  end if;
  update game.challenge_request
  set area = v_area, center = v_center, center_name = left(nullif(btrim(p_center_name), ''), 120)
  where id = r.id;
  return jsonb_build_object('stale', false, 'area_km2', round((st_area(v_area) / 1e6)::numeric, 2));
end
$$;

-- Vorschau: p_preview {tiles, playable, named, reach_m, osm, osm_date, tile_edge_m}, p_tiles die
-- Kacheln wie für game.insert_challenge (leer, wenn das Gebiet zu groß ist). Beendet die Arbeit.
create or replace function public.job_set_preview(p_request uuid, p_version timestamptz, p_preview jsonb, p_tiles jsonb)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  r game.challenge_request;
begin
  perform game.require_job();
  r := game.job_request(p_request, p_version, 'preview');
  if r.id is null then
    return jsonb_build_object('stale', true);
  end if;
  if r.area is null then
    raise exception 'Erst die Fläche setzen (job_set_area).' using errcode = 'P0001', hint = 'area_missing';
  end if;
  if jsonb_typeof(p_tiles) <> 'array' or jsonb_typeof(p_preview) <> 'object' then
    raise exception 'Vorschau ungültig.' using errcode = '22023', hint = 'preview_invalid';
  end if;
  update game.challenge_request
  -- Bei zu großen Gebieten schickt der Job nur die Zahlen (tiles, playable) und keine Kacheln.
  set preview = p_preview || case when jsonb_array_length(p_tiles) = 0 then jsonb_build_object('computed_at', now())
                                  else jsonb_build_object('computed_at', now(),
                                                          'tiles', jsonb_array_length(p_tiles),
                                                          'playable', (select count(*) from jsonb_array_elements(p_tiles) x
                                                                       where coalesce((x ->> 'playable')::boolean, true))) end,
      preview_tiles = p_tiles,
      job_task = null, job_locked_until = null, job_attempts = 0, job_error = null
  where id = r.id;
  return jsonb_build_object('stale', false);
end
$$;

-- Fehler einer Arbeit. Sie kommt nach einer Pause wieder dran (2, 4, 8 … Minuten).
create or replace function public.job_fail(p_request uuid, p_error text)
returns void
language plpgsql
security definer
set search_path = game, pg_temp
as $$
begin
  perform game.require_job();
  update game.challenge_request
  set job_error = left(coalesce(nullif(btrim(p_error), ''), 'Unbekannter Fehler'), 500),
      job_locked_until = now() + make_interval(mins => power(2, least(job_attempts, 6))::integer)
  where id = p_request and job_task is not null;
end
$$;

-- Legt nach der Freigabe die Challenge an, aus Fläche, Mittelpunkt und Kacheln der geprüften
-- Vorschau. Status geplant: Den Start schaltet game.tick, dann geht die Mail „Gestartet“ hinaus.
-- Ersteller ist der Super-Admin, der freigegeben hat; die Veranstalter treten nicht automatisch bei.
create or replace function public.job_create_challenge(p_request uuid, p_version timestamptz)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  r game.challenge_request;
  o game.organizer;
  v_errors jsonb;
  v_rules jsonb;
  v_start timestamptz;
  v_reach integer;
  v_id uuid;
  v_ch game.challenge;
begin
  perform game.require_job();
  r := game.job_request(p_request, p_version, 'create');
  if r.id is null then
    return jsonb_build_object('stale', true);
  end if;
  if r.status <> 'approved' or r.challenge_id is not null then
    raise exception 'Die Anfrage ist nicht freigegeben.' using errcode = 'P0001', hint = 'not_approved';
  end if;

  -- Seit der Freigabe kann eine andere öffentliche Challenge dazugekommen sein.
  v_errors := game.request_errors(r, 'approve');
  v_errors := (select coalesce(jsonb_agg(e), '[]'::jsonb) from jsonb_array_elements(v_errors) e
               where e ->> 'code' not in ('start_past', 'terms_missing', 'organizer_blocked', 'organizer_missing'));
  if jsonb_array_length(v_errors) > 0 then
    raise exception '%', (select string_agg(e ->> 'message', ' ') from jsonb_array_elements(v_errors) e)
      using errcode = 'P0001', hint = v_errors -> 0 ->> 'code';
  end if;
  v_start := greatest(r.starts_at, now());
  if r.ends_at <= v_start + interval '1 hour' then
    raise exception 'Das Ende ist zu nah oder vorbei. Zeitraum ändern und erneut freigeben.'
      using errcode = 'P0001', hint = 'period_over';
  end if;

  select * into o from game.organizer where user_id = r.user_id;
  v_rules := game.merge_rules(r.template, r.overrides);
  v_reach := least(5000, greatest(300, round(st_distance(
    r.center, st_pointn(st_longestline(r.center::geometry, r.area::geometry), 2)::geography))::integer));

  v_id := game.insert_challenge(jsonb_build_object(
    'name', r.name,
    'template', r.template,
    'rules', v_rules,
    'center', jsonb_build_object('lat', st_y(r.center::geometry), 'lon', st_x(r.center::geometry)),
    'radius_m', coalesce(r.circle_radius_m, v_reach),
    'area', st_asgeojson(r.area)::jsonb,
    'starts_at', v_start,
    'ends_at', r.ends_at,
    'timezone', 'Europe/Berlin',
    'visibility', r.visibility,
    'status', 'scheduled',
    'osm_date', r.preview ->> 'osm_date',
    'osm_fetched_at', case when coalesce((r.preview ->> 'osm')::boolean, false) then r.preview ->> 'computed_at' end,
    'municipality', r.municipality,
    'municipality_ags', r.municipality_ags,
    'host_name', case when r.host_public then o.organization end,
    'tiles', r.preview_tiles
  ), r.decided_by);

  update game.challenge_request
  set status = 'created', challenge_id = v_id, challenge_name = r.name, challenge_ends_at = r.ends_at,
      job_task = 'tiles', job_locked_until = null, job_attempts = 0, job_error = null
  where id = r.id;

  select * into v_ch from game.challenge where id = v_id;
  perform game.log_admin('job', 'challenge_created', v_id, r.id, r.user_id, null, null,
                         jsonb_build_object('status', v_ch.status, 'starts_at', v_ch.starts_at, 'ends_at', v_ch.ends_at,
                                            'visibility', v_ch.visibility,
                                            'tiles', (select count(*) from game.tile where challenge_id = v_id)),
                         r.decided_by);
  perform game.queue_mail('request_approved', r.user_id, r.id, v_id,
                          jsonb_build_object('name', v_ch.name, 'starts_at', v_ch.starts_at, 'ends_at', v_ch.ends_at,
                                             'visibility', v_ch.visibility, 'reason', r.decision_reason,
                                             'invite_code', case when v_ch.visibility = 'invite' then v_ch.invite_code end));
  return jsonb_build_object('stale', false, 'challenge_id', v_id, 'invite_code', v_ch.invite_code,
                            'status', v_ch.status, 'starts_at', v_ch.starts_at, 'ends_at', v_ch.ends_at);
end
$$;

-- Die Umrisse liegen im Speicher (tiles/<challenge>.geojson). Beendet die Arbeit.
create or replace function public.job_tiles_done(p_request uuid, p_version timestamptz)
returns jsonb
language plpgsql
security definer
set search_path = game, pg_temp
as $$
declare
  r game.challenge_request;
begin
  perform game.require_job();
  r := game.job_request(p_request, p_version, 'tiles');
  if r.id is null then
    return jsonb_build_object('stale', true);
  end if;
  update game.challenge_request
  set job_task = null, job_locked_until = null, job_attempts = 0, job_error = null
  where id = r.id;
  return jsonb_build_object('stale', false);
end
$$;

-- Mails ------------------------------------------------------------------------------------

-- Bis zu p_limit offene Mails, gesperrt für 5 Minuten, mit Adresse und Anrede.
create or replace function public.job_next_mails(p_limit integer default 20)
returns jsonb
language plpgsql
security definer
set search_path = game, pg_temp
as $$
declare
  v jsonb;
begin
  perform game.require_job();
  with picked as (
    select m.id from game.mail_outbox m
    where m.sent_at is null and m.attempts < 5 and (m.locked_until is null or m.locked_until < now())
    order by m.created_at
    limit least(greatest(coalesce(p_limit, 20), 1), 100)
    for update skip locked
  ), upd as (
    update game.mail_outbox m
    set locked_until = now() + interval '5 minutes', attempts = m.attempts + 1
    from picked where m.id = picked.id
    returning m.*
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', u.id, 'kind', u.kind, 'to', au.email, 'first_name', o.first_name,
           'request_id', u.request_id, 'challenge_id', u.challenge_id, 'data', u.data, 'created_at', u.created_at)
         order by u.created_at), '[]'::jsonb)
  into v
  from upd u
  join auth.users au on au.id = u.to_user
  left join game.organizer o on o.user_id = u.to_user
  where au.email is not null;
  return v;
end
$$;

create or replace function public.job_mail_done(p_mail bigint, p_error text default null)
returns void
language plpgsql
security definer
set search_path = game, pg_temp
as $$
begin
  perform game.require_job();
  if p_error is null then
    update game.mail_outbox set sent_at = now(), locked_until = null, error = null, data = '{}'::jsonb
    where id = p_mail;
  else
    update game.mail_outbox
    set error = left(p_error, 500), locked_until = now() + make_interval(mins => power(2, least(attempts, 6))::integer)
    where id = p_mail;
  end if;
end
$$;

-- Rechte ------------------------------------------------------------------------------------

do $$
declare
  f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where (n.nspname = 'game' and p.proname in ('require_job', 'job_request'))
       or (n.nspname = 'public' and p.proname in ('job_next_request', 'job_set_area', 'job_set_preview', 'job_fail',
                                                  'job_create_challenge', 'job_tiles_done', 'job_next_mails', 'job_mail_done'))
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f);
    if f::text like 'job_%' or f::text like 'public.job_%' then
      execute format('grant execute on function %s to service_role', f);
    end if;
  end loop;
end
$$;
grant execute on function game.require_job() to service_role;
