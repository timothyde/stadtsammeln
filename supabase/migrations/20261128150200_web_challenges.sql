-- Web-App: alle Challenges verwalten, Challenge-Seiten für Besuchende, Ansicht der Veranstalter
-- (unterlagen/web.md, „Challenges verwalten“, „Ansicht der eigenen Challenge“, „Landingpage“).
--
-- admin_start_challenge, admin_end_challenge und delete_challenge bekommen eine Begründung und
-- schreiben ins admin_log. Die neuen Parameter haben Voreinstellungen, die App ruft sie weiter nur
-- mit p_challenge auf. In der Web-App (Super-Admin mit zweitem Faktor) ist die Begründung Pflicht.
-- admin_end_challenge übernimmt die Regel aus 20261128140000_end_only_running.sql (Branch
-- claude/bold-panini-b956a1): vorzeitig beenden nur, was läuft. Vor dem Start wird abgesagt.

-- Anlegen: eine Logik für die App (admin_create_challenge) und den Job (job_create_challenge) ----

-- p: {name, template, rules, center: {lat, lon}, radius_m, area (GeoJSON), starts_at, ends_at,
--     timezone, visibility, status, osm_date, osm_fetched_at, municipality, municipality_ags,
--     host_name, tiles: [{tile_key, lat, lon, name, playable, poi_count}]}
create or replace function game.insert_challenge(p jsonb, p_creator uuid)
returns uuid
language plpgsql
set search_path = game, extensions, pg_temp
as $$
declare
  v_rules jsonb := p -> 'rules';
  v_id uuid;
  v_code text;
  v_start timestamptz := coalesce((p ->> 'starts_at')::timestamptz, now());
  v_end timestamptz := coalesce((p ->> 'ends_at')::timestamptz,
                                coalesce((p ->> 'starts_at')::timestamptz, now()) + game.secs(p -> 'rules', 'duration_seconds'));
begin
  if jsonb_array_length(coalesce(p -> 'tiles', '[]'::jsonb)) = 0 then
    raise exception 'Keine Kacheln im Gebiet.' using errcode = 'P0001', hint = 'no_tiles';
  end if;

  loop
    v_code := game.random_code(6);
    exit when not exists (select 1 from game.challenge where invite_code = v_code);
  end loop;

  insert into game.challenge (name, template, rules, center, radius_m, area, starts_at, ends_at, timezone,
                              visibility, invite_code, status, osm_date, osm_fetched_at, created_by,
                              municipality, municipality_ags, host_name)
  values (
    btrim(p ->> 'name'),
    p ->> 'template',
    v_rules,
    st_setsrid(st_makepoint((p -> 'center' ->> 'lon')::double precision, (p -> 'center' ->> 'lat')::double precision), 4326)::geography,
    (p ->> 'radius_m')::integer,
    st_setsrid(st_geomfromgeojson((p -> 'area')::text), 4326)::geography,
    v_start,
    v_end,
    coalesce(p ->> 'timezone', 'Europe/Berlin'),
    coalesce(p ->> 'visibility', v_rules ->> 'visibility', 'invite'),
    v_code,
    coalesce(p ->> 'status', 'draft'),
    (p ->> 'osm_date')::date,
    (p ->> 'osm_fetched_at')::timestamptz,
    p_creator,
    nullif(p ->> 'municipality', ''),
    nullif(p ->> 'municipality_ags', ''),
    nullif(p ->> 'host_name', '')
  )
  returning id into v_id;

  insert into game.tile (challenge_id, tile_key, center, factor, name, playable, poi_count)
  select v_id,
         x ->> 'tile_key',
         st_setsrid(st_makepoint((x ->> 'lon')::double precision, (x ->> 'lat')::double precision), 4326)::geography,
         game.location_factor(coalesce((x ->> 'poi_count')::integer, 0), v_rules),
         coalesce(nullif(btrim(x ->> 'name'), ''), 'Kachel'),
         coalesce((x ->> 'playable')::boolean, true),
         coalesce((x ->> 'poi_count')::integer, 0)
  from jsonb_array_elements(p -> 'tiles') as x;

  insert into game.tile_state (challenge_id, tile_key, pot_base, pot_since, public_pot_base, public_pot_since)
  select v_id, tile_key, (v_rules ->> 'pot_start')::numeric, v_start, (v_rules ->> 'pot_start')::numeric, v_start
  from game.tile where challenge_id = v_id;

  return v_id;
end
$$;

-- Wie bisher (20261128120000_tile_grid.sql), nur über game.insert_challenge.
create or replace function public.admin_create_challenge(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_tpl game.rule_template;
  v_rules jsonb;
  v_id uuid;
  v_ch game.challenge;
begin
  if not game.is_admin(v_uid) then
    raise exception 'Nur für Admins.' using errcode = '42501';
  end if;
  perform game.require_admin(false);
  select * into v_tpl from game.rule_template where key = coalesce(p ->> 'template', 'kurztest');
  if not found then
    raise exception 'Unbekannte Vorlage.' using errcode = 'P0001', hint = 'unknown_template';
  end if;
  if jsonb_array_length(coalesce(p -> 'tiles', '[]'::jsonb)) = 0 then
    raise exception 'Keine Kacheln im Gebiet.' using errcode = 'P0001', hint = 'no_tiles';
  end if;

  -- Einzelne Werte der Vorlage lassen sich überschreiben, neue Schlüssel nicht.
  v_rules := game.merge_rules(v_tpl.key, p -> 'overrides');

  v_id := game.insert_challenge(
    (p - 'overrides') || jsonb_build_object('template', v_tpl.key, 'rules', v_rules, 'status', 'draft'), v_uid);

  perform game.ensure_profile(v_uid);
  perform game.join_team_internal(v_uid, game.open_team(v_id), 'member');

  select * into v_ch from game.challenge where id = v_id;
  return jsonb_build_object(
    'id', v_id,
    'invite_code', v_ch.invite_code,
    'tiles', (select count(*) from game.tile where challenge_id = v_id),
    'playable', (select count(*) from game.tile where challenge_id = v_id and playable),
    'starts_at', v_ch.starts_at,
    'ends_at', v_ch.ends_at
  );
end
$$;

-- Starten, Beenden, Löschen mit Begründung -----------------------------------------------------

-- Logik aus 20261128100500_start_keeps_end.sql: Start jetzt oder später, das Ende bleibt, wenn es
-- noch kommt, sonst Start plus duration_seconds. Alle Töpfe stehen beim Start.
create or replace function game.start_challenge(p_challenge uuid, p_at timestamptz, p_ends_at timestamptz)
returns jsonb
language plpgsql
set search_path = game, extensions, pg_temp
as $$
declare
  v_at timestamptz := coalesce(p_at, now());
  v_ch game.challenge;
  v_end timestamptz;
begin
  select * into v_ch from game.challenge where id = p_challenge for update;
  if not found then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
  end if;
  if v_ch.status not in ('draft', 'scheduled') then
    raise exception 'Die Challenge läuft schon oder ist vorbei.' using errcode = 'P0001', hint = 'already_started';
  end if;
  v_end := coalesce(p_ends_at,
                    case when v_ch.ends_at > v_at then v_ch.ends_at end,
                    v_at + game.secs(v_ch.rules, 'duration_seconds'));
  if v_end <= v_at then
    raise exception 'Das Ende muss nach dem Start liegen.' using errcode = '22023', hint = 'end_before_start';
  end if;

  update game.challenge
  set starts_at = v_at,
      ends_at = v_end,
      status = case when v_at <= now() then 'running' else 'scheduled' end
  where id = p_challenge;

  update game.tile_state
  set pot_base = (v_ch.rules ->> 'pot_start')::numeric, pot_since = v_at,
      public_pot_base = (v_ch.rules ->> 'pot_start')::numeric, public_pot_since = v_at
  where challenge_id = p_challenge and last_scored_at is null;

  return (select jsonb_build_object('id', id, 'status', status, 'starts_at', starts_at, 'ends_at', ends_at,
                                    'invite_code', invite_code)
          from game.challenge where id = p_challenge);
end
$$;

drop function if exists public.admin_start_challenge(uuid, timestamptz, timestamptz);

create function public.admin_start_challenge(p_challenge uuid, p_at timestamptz default null,
                                             p_ends_at timestamptz default null, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_via text := game.require_admin(false);
  v_reason text := game.require_reason(v_via, p_reason);
  v_before jsonb;
  v_res jsonb;
begin
  select jsonb_build_object('status', status, 'starts_at', starts_at, 'ends_at', ends_at)
  into v_before from game.challenge where id = p_challenge;
  v_res := game.start_challenge(p_challenge, p_at, p_ends_at);
  perform game.log_admin(v_via, case when v_res ->> 'status' = 'running' then 'challenge_started' else 'challenge_scheduled' end,
                         p_challenge, (select r.id from game.challenge_request r where r.challenge_id = p_challenge),
                         null, v_reason, v_before, v_res - 'id' - 'invite_code');
  return v_res;
end
$$;

drop function if exists public.admin_end_challenge(uuid);

-- Vorzeitig beenden nur für laufende Challenges. Entwürfe, geplante und beendete lehnt sie mit
-- hint = 'not_running' ab (wie 20261128140000_end_only_running.sql): Läge der Start in der Zukunft,
-- käme das Ende vor den Start, und check (ends_at > starts_at) schlüge fehl. Geplante werden abgesagt,
-- also über delete_challenge gelöscht. Maßgeblich ist der Status: Ist die Startzeit gerade erreicht,
-- läuft die Challenge erst, wenn game.tick sie umstellt (höchstens eine Minute später).
-- Die Begründung geht ins admin_log und per Mail an die Veranstalter, der freiwillige öffentliche
-- Hinweis (p_notice) steht an der Challenge, etwa „Wegen Sturmschäden vorzeitig beendet“.
create function public.admin_end_challenge(p_challenge uuid, p_reason text default null, p_notice text default null)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_via text := game.require_admin(false);
  v_reason text := game.require_reason(v_via, p_reason);
  v_notice text := nullif(btrim(p_notice), '');
  v_ch game.challenge;
  v_req game.challenge_request;
  r record;
begin
  if char_length(v_notice) not between 3 and 280 then
    raise exception 'Der Hinweis braucht 3 bis 280 Zeichen.' using errcode = '22023', hint = 'notice';
  end if;
  select * into v_ch from game.challenge where id = p_challenge for update;
  if not found then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
  end if;
  if v_ch.status = 'ended' then
    raise exception 'Die Challenge ist schon beendet.' using errcode = 'P0001', hint = 'not_running';
  end if;
  if v_ch.status <> 'running' then
    raise exception 'Die Challenge hat noch nicht begonnen. Vor dem Start wird sie abgesagt, also gelöscht.'
      using errcode = 'P0001', hint = 'not_running';
  end if;

  -- Zuerst die Anfrage: Mit closed_reason geht statt „Beendet“ die Mail „Vorzeitig beendet“ hinaus.
  update game.challenge_request
  set closed_reason = coalesce(v_reason, 'Vorzeitig beendet.'), closed_at = now(), updated_at = now()
  where challenge_id = p_challenge
  returning * into v_req;

  update game.challenge set ends_at = least(ends_at, now()), status = 'ended', notice = coalesce(v_notice, notice)
  where id = p_challenge;
  for r in select id from game.round where challenge_id = p_challenge and status = 'running' loop
    perform game.close_round(r.id, 'challenge_end');
  end loop;

  perform game.log_admin(v_via, 'challenge_ended_early', p_challenge, v_req.id, v_req.user_id, v_reason,
                         jsonb_build_object('status', v_ch.status, 'ends_at', v_ch.ends_at, 'notice', v_ch.notice),
                         (select jsonb_build_object('status', status, 'ends_at', ends_at, 'notice', notice)
                          from game.challenge where id = p_challenge));
  perform game.queue_mail('challenge_ended_early', v_req.user_id, v_req.id, p_challenge,
                          jsonb_build_object('name', v_ch.name, 'reason', v_reason, 'card', game.web_card(p_challenge)));
  return (select jsonb_build_object('id', id, 'status', status, 'ends_at', ends_at, 'notice', notice)
          from game.challenge where id = p_challenge);
end
$$;

drop function if exists public.delete_challenge(uuid);

-- Entfernt alles, was an einer Challenge hängt. Fotos und Umrisse löscht vorher die Edge Function
-- delete_challenge über die Storage-API (SQL darf das nicht); sie fragt zuerst mit p_check_only,
-- ob gelöscht werden darf, damit keine Fotos verschwinden, wenn das Löschen dann scheitert.
-- In der Web-App gilt die Tabelle aus „Challenges verwalten“: vor dem Start absagen, laufende
-- erst beenden, beendete löschen mit eingetipptem Namen. App und Skripte löschen wie bisher in jedem
-- Zustand (Kurztest, Demo). Eine abgesagte Anfrage bekommt den Status „Abgesagt“.
create function public.delete_challenge(p_challenge uuid, p_reason text default null,
                                        p_confirm_name text default null, p_check_only boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_via text := game.require_admin(false);
  v_reason text := game.require_reason(v_via, p_reason);
  v_ch game.challenge;
  v_req game.challenge_request;
  v_action text;
  v_counts jsonb;
begin
  select * into v_ch from game.challenge where id = p_challenge for update;
  if not found then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
  end if;
  if v_via = 'web' then
    if v_ch.status = 'running' then
      raise exception 'Eine laufende Challenge wird zuerst beendet, dann gelöscht.' using errcode = 'P0001', hint = 'still_running';
    end if;
    if v_ch.status = 'ended' and coalesce(btrim(p_confirm_name), '') <> v_ch.name then
      raise exception 'Zum Löschen den Namen der Challenge genau eintippen.' using errcode = 'P0001', hint = 'confirm_name';
    end if;
  end if;
  v_action := case when v_ch.status in ('draft', 'scheduled') then 'challenge_cancelled' else 'challenge_deleted' end;
  if p_check_only then
    return jsonb_build_object('id', p_challenge, 'action', v_action, 'ok', true);
  end if;

  if exists (
    select 1 from storage.objects o
    where (o.bucket_id = 'bags' and o.name like p_challenge::text || '/%')
       or (o.bucket_id = 'tiles' and o.name = p_challenge::text || '.geojson')
  ) then
    raise exception 'Erst Sackfotos und Umrisse löschen (Edge Function delete_challenge).'
      using errcode = 'P0001', hint = 'storage_not_empty';
  end if;

  select jsonb_build_object(
    'members', (select count(distinct user_id) from game.team_member where challenge_id = p_challenge),
    'rounds', (select count(*) from game.round where challenge_id = p_challenge),
    'scores', (select count(*) from game.score where challenge_id = p_challenge),
    'track_points', (select count(*) from game.track_point tp join game.round r on r.id = tp.round_id
                     where r.challenge_id = p_challenge),
    'tiles', (select count(*) from game.tile where challenge_id = p_challenge)
  ) into v_counts;

  select * into v_req from game.challenge_request where challenge_id = p_challenge;
  if v_req.id is not null then
    update game.challenge_request
    set status = case when v_action = 'challenge_cancelled' then 'cancelled' else status end,
        closed_reason = case when v_action = 'challenge_cancelled' then coalesce(v_reason, 'Abgesagt.') else closed_reason end,
        closed_at = case when v_action = 'challenge_cancelled' then now() else closed_at end,
        decided_at = case when v_action = 'challenge_cancelled' then now() else decided_at end,
        challenge_name = v_ch.name, challenge_ends_at = v_ch.ends_at, updated_at = now()
    where id = v_req.id;
    if v_action = 'challenge_cancelled' then
      perform game.queue_mail('challenge_cancelled', v_req.user_id, v_req.id, p_challenge,
                              jsonb_build_object('name', v_ch.name, 'reason', v_reason, 'starts_at', v_ch.starts_at));
    end if;
  end if;

  perform game.log_admin(v_via, v_action, p_challenge, v_req.id, v_req.user_id, v_reason,
                         jsonb_build_object('status', v_ch.status, 'starts_at', v_ch.starts_at, 'ends_at', v_ch.ends_at,
                                            'visibility', v_ch.visibility) || v_counts, null);
  delete from game.challenge where id = p_challenge;
  return jsonb_build_object('deleted', p_challenge, 'action', v_action) || v_counts;
end
$$;

-- Ändern: was je Status geht, steht in der Tabelle unter „Challenges verwalten“ (web.md).
-- p: {name, notice, visibility, starts_at, start_now, ends_at, template, overrides}
create or replace function public.admin_update_challenge(p_challenge uuid, p jsonb, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_via text := game.require_admin(true);
  v_reason text := game.require_reason(v_via, p_reason);
  v_old game.challenge;
  v game.challenge;
  v_req game.challenge_request;
  v_txt text;
  v_rules jsonb;
  v_start_changed boolean := false;
  v_before jsonb;
  v_after jsonb;
  v_old_j jsonb;
  v_new_j jsonb;
  v_overlap text;
  v_tpl jsonb;
begin
  select * into v_old from game.challenge where id = p_challenge for update;
  if not found then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
  end if;
  v := v_old;
  p := coalesce(p, '{}'::jsonb);
  select * into v_req from game.challenge_request where challenge_id = p_challenge;

  if p ? 'name' then
    v.name := nullif(btrim(p ->> 'name'), '');
    if coalesce(char_length(v.name), 0) not between 3 and 80 then
      raise exception 'Der Name braucht 3 bis 80 Zeichen.' using errcode = '22023', hint = 'name';
    end if;
  end if;
  if p ? 'notice' then
    v.notice := nullif(btrim(p ->> 'notice'), '');
    if char_length(v.notice) not between 3 and 280 then
      raise exception 'Der Hinweis braucht 3 bis 280 Zeichen.' using errcode = '22023', hint = 'notice';
    end if;
  end if;
  if p ? 'visibility' and p ->> 'visibility' is distinct from v_old.visibility then
    if v_old.status = 'ended' then
      raise exception 'Nach dem Ende ändert sich die Sichtbarkeit nicht mehr.' using errcode = 'P0001', hint = 'ended';
    end if;
    if p ->> 'visibility' not in ('public', 'invite') then
      raise exception 'Sichtbarkeit ist öffentlich oder privat.' using errcode = '22023', hint = 'visibility';
    end if;
    v.visibility := p ->> 'visibility';
    if v.invite_code is null then
      loop
        v.invite_code := game.random_code(6);
        exit when not exists (select 1 from game.challenge where invite_code = v.invite_code);
      end loop;
    end if;
  end if;

  if coalesce((p ->> 'start_now')::boolean, false) or (p ? 'starts_at' and (p ->> 'starts_at')::timestamptz is distinct from v_old.starts_at) then
    if v_old.status not in ('draft', 'scheduled') then
      raise exception 'Der Start lässt sich nur vor dem Start ändern.' using errcode = 'P0001', hint = 'already_started';
    end if;
    v.starts_at := case when coalesce((p ->> 'start_now')::boolean, false) then now() else (p ->> 'starts_at')::timestamptz end;
    if not coalesce((p ->> 'start_now')::boolean, false) and v.starts_at < now() then
      raise exception 'Der Start liegt in der Vergangenheit. Zum Starten „Jetzt starten“ nehmen.' using errcode = 'P0001', hint = 'start_past';
    end if;
    v_start_changed := true;
  end if;
  if p ? 'ends_at' and (p ->> 'ends_at')::timestamptz is distinct from v_old.ends_at then
    if v_old.status = 'ended' then
      raise exception 'Nach dem Ende ändert sich das Ende nicht mehr.' using errcode = 'P0001', hint = 'ended';
    end if;
    v.ends_at := (p ->> 'ends_at')::timestamptz;
    if v.ends_at <= now() then
      raise exception 'Das Ende liegt nicht vor jetzt. Zum Beenden „Vorzeitig beenden“ nehmen.' using errcode = 'P0001', hint = 'end_past';
    end if;
  end if;
  if v.ends_at <= v.starts_at then
    raise exception 'Das Ende muss nach dem Start liegen.' using errcode = '22023', hint = 'end_before_start';
  end if;

  if p ? 'template' or p ? 'overrides' then
    v.template := coalesce(nullif(p ->> 'template', ''), v_old.template);
    select t.rules into v_tpl from game.rule_template t where t.key = v.template;
    if v_tpl is null then
      raise exception 'Unbekannte Vorlage.' using errcode = '22023', hint = 'template';
    end if;
    if p ? 'overrides' and exists (select 1 from jsonb_each(coalesce(p -> 'overrides', '{}'::jsonb)) e
                                   where not v_tpl ? e.key or jsonb_typeof(e.value) <> jsonb_typeof(v_tpl -> e.key)) then
      raise exception 'Unbekannter Regelwert oder falscher Typ.' using errcode = '22023', hint = 'overrides';
    end if;
    v_rules := game.merge_rules(v.template, case when p ? 'overrides' then p -> 'overrides'
      else (select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) from jsonb_each(v_old.rules) e
            where e.value is distinct from (select t.rules -> e.key from game.rule_template t where t.key = v_old.template)) end);
    if v_rules is distinct from v_old.rules then
      if v_old.status not in ('draft', 'scheduled') then
        raise exception 'Regelwerte ändern sich nur bis zum Start. Sonst beenden und neu anlegen.' using errcode = 'P0001', hint = 'rules_locked';
      end if;
      if v_rules -> 'tile_edge_m' is distinct from v_old.rules -> 'tile_edge_m'
         or v_rules -> 'tiles' is distinct from v_old.rules -> 'tiles' then
        raise exception 'Kacheln und Gebiet ändern sich nur über Absagen und eine neue Freigabe.' using errcode = 'P0001', hint = 'grid_locked';
      end if;
      v.rules := v_rules;
    end if;
  end if;

  if v.visibility = 'public' and (v.visibility is distinct from v_old.visibility or v.starts_at is distinct from v_old.starts_at
                                  or v.ends_at is distinct from v_old.ends_at) then
    select string_agg(o.name, ', ') into v_overlap
    from game.public_overlaps(v.area, v.starts_at, v.ends_at, p_challenge, v_req.id) o;
    if v_overlap is not null then
      raise exception 'Überschneidet sich mit einer öffentlichen Challenge: %.', v_overlap using errcode = 'P0001', hint = 'overlap';
    end if;
  end if;

  v_old_j := jsonb_build_object('name', v_old.name, 'notice', v_old.notice, 'visibility', v_old.visibility,
                                'starts_at', v_old.starts_at, 'ends_at', v_old.ends_at, 'template', v_old.template);
  v_new_j := jsonb_build_object('name', v.name, 'notice', v.notice, 'visibility', v.visibility,
                                'starts_at', v.starts_at, 'ends_at', v.ends_at, 'template', v.template);
  if v_old_j = v_new_j and v.rules = v_old.rules then
    return public.admin_challenge_detail(p_challenge);
  end if;

  update game.challenge
  set name = v.name, notice = v.notice, visibility = v.visibility, invite_code = v.invite_code,
      ends_at = v.ends_at, template = v.template, rules = v.rules
  where id = p_challenge;
  if v.rules ->> 'pot_start' is distinct from v_old.rules ->> 'pot_start' then
    update game.tile_state
    set pot_base = (v.rules ->> 'pot_start')::numeric, public_pot_base = (v.rules ->> 'pot_start')::numeric
    where challenge_id = p_challenge and last_scored_at is null;
  end if;
  if v_start_changed then
    if v_old.status = 'draft' and not coalesce((p ->> 'start_now')::boolean, false) then
      -- Ein Entwurf aus der App bleibt Entwurf, nur sein Start verschiebt sich.
      update game.challenge set starts_at = v.starts_at where id = p_challenge;
      update game.tile_state set pot_since = v.starts_at, public_pot_since = v.starts_at
      where challenge_id = p_challenge and last_scored_at is null;
    else
      perform game.start_challenge(p_challenge, v.starts_at, v.ends_at);
    end if;
  end if;

  -- Nur die geänderten Werte ins Protokoll, Regeln als Unterschied.
  v_before := coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each(v_old_j) e
                        where e.value is distinct from v_new_j -> e.key), '{}'::jsonb);
  v_after := coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each(v_new_j) e
                       where e.value is distinct from v_old_j -> e.key), '{}'::jsonb);
  if v.rules is distinct from v_old.rules then
    v_before := v_before || jsonb_build_object('rules', (select jsonb_object_agg(e.key, e.value) from jsonb_each(v_old.rules) e
                                                         where e.value is distinct from v.rules -> e.key));
    v_after := v_after || jsonb_build_object('rules', (select jsonb_object_agg(e.key, e.value) from jsonb_each(v.rules) e
                                                       where e.value is distinct from v_old.rules -> e.key));
  end if;
  perform game.log_admin(v_via, 'challenge_updated', p_challenge, v_req.id, v_req.user_id, v_reason, v_before, v_after);
  if v_req.user_id is not null and (v_after ?| array['name', 'visibility', 'starts_at', 'ends_at', 'rules', 'template']) then
    perform game.queue_mail('challenge_changed', v_req.user_id, v_req.id, p_challenge,
                            jsonb_build_object('name', v.name, 'reason', v_reason, 'changes', v_after - 'rules',
                                               'rules_changed', v_after ? 'rules',
                                               'invite_code', case when v.visibility = 'invite' then v.invite_code end));
  end if;
  return public.admin_challenge_detail(p_challenge);
end
$$;

-- Detail einer Challenge für den Super-Admin: Kopf, Zahlen, Regeln mit Überschreibungen,
-- Einladungscode, Gebiet, Herkunft mit Veranstalter, Verlauf aus dem admin_log.
create or replace function public.admin_challenge_detail(p_challenge uuid)
returns jsonb
language plpgsql stable
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_ch game.challenge;
begin
  perform game.require_admin(true);
  select * into v_ch from game.challenge where id = p_challenge;
  if not found then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
  end if;
  return game.web_card(p_challenge) || jsonb_build_object(
    'invite_code', v_ch.invite_code,
    'origin', game.challenge_origin(p_challenge),
    'created_at', v_ch.created_at,
    'osm_date', v_ch.osm_date,
    'osm_fetched_at', v_ch.osm_fetched_at,
    'radius_m', v_ch.radius_m,
    'center', jsonb_build_object('lat', st_y(v_ch.center::geometry), 'lon', st_x(v_ch.center::geometry)),
    'area_geojson', st_asgeojson(st_simplifypreservetopology(v_ch.area::geometry, 0.00005), 6)::jsonb,
    'all_rules', v_ch.rules,
    'template_rules', (select t.rules from game.rule_template t where t.key = v_ch.template),
    'overrides', (select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) from jsonb_each(v_ch.rules) e
                  where e.value is distinct from (select t.rules -> e.key from game.rule_template t where t.key = v_ch.template)),
    'rounds', (select count(*) from game.round r where r.challenge_id = p_challenge),
    'teams_ranking', game.public_team_ranking(p_challenge),
    'request', (select jsonb_build_object('id', r.id, 'status', r.status, 'closed_reason', r.closed_reason,
                                          'decision_reason', r.decision_reason,
                                          'organizer', case when o.user_id is not null then o.first_name || ' ' || o.last_name end,
                                          'organization', o.organization, 'email', u.email)
                from game.challenge_request r
                left join game.organizer o on o.user_id = r.user_id
                left join auth.users u on u.id = r.user_id
                where r.challenge_id = p_challenge),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', l.at, 'via', l.via, 'action', l.action, 'reason', l.reason,
                                                         'before', l.before, 'after', l.after,
                                                         'actor', coalesce(u.email, case when l.via = 'job' then 'Anlege-Job' else 'Admin in der App' end))
                                      order by l.at desc), '[]'::jsonb)
            from game.admin_log l left join auth.users u on u.id = l.actor
            where l.challenge_id = p_challenge
               or (l.request_id is not null and l.request_id = (select r.id from game.challenge_request r where r.challenge_id = p_challenge))));
end
$$;

-- Sichten für den Super-Admin -------------------------------------------------------------------

-- Alle Challenges mit Zahlen. Die ersten Spalten wie bisher (die App liest sie), neue am Ende.
create or replace view public.admin_challenges with (security_barrier = true) as
select c.id,
       c.name,
       c.template,
       c.status,
       c.visibility,
       c.starts_at,
       c.ends_at,
       c.invite_code,
       c.radius_m,
       extensions.st_y(c.center::extensions.geometry) as lat,
       extensions.st_x(c.center::extensions.geometry) as lon,
       c.created_at,
       (select count(*) from game.team_member m where m.challenge_id = c.id and m.until is null) as members,
       (select count(*) from game.round r where r.challenge_id = c.id) as rounds,
       (select count(*) from game.score s where s.challenge_id = c.id) as scores,
       (select count(*) from game.tile x where x.challenge_id = c.id) as tiles,
       (select count(*) from game.tile x where x.challenge_id = c.id and x.playable) as playable_tiles,
       c.municipality,
       c.notice,
       c.host_name,
       game.challenge_origin(c.id) as origin,
       rq.id as request_id,
       case when o.user_id is not null then o.first_name || ' ' || o.last_name end as organizer_name,
       o.organization,
       game.web_card(c.id) as card
from game.challenge c
left join game.challenge_request rq on rq.challenge_id = c.id
left join game.organizer o on o.user_id = rq.user_id
where game.admin_via() in ('web', 'app');

-- Protokoll für den Super-Admin.
create or replace view public.admin_log_entries with (security_barrier = true) as
select l.id, l.at, l.via, l.action, l.challenge_id, l.challenge_name, l.request_id, l.organizer_id,
       l.reason, l.before, l.after,
       coalesce(u.email, case when l.via = 'job' then 'Anlege-Job' else 'Admin in der App' end) as actor
from game.admin_log l
left join auth.users u on u.id = l.actor
where game.admin_via() = 'web';

do $$
declare
  v text;
begin
  foreach v in array array['admin_challenges', 'admin_log_entries'] loop
    execute format('revoke all on public.%I from public, anon, authenticated', v);
    execute format('grant select on public.%I to authenticated', v);
  end loop;
end
$$;

-- Öffentlich: Landingpage und Challenge-Seiten -------------------------------------------------

-- Öffentliche Challenges, die laufen oder geplant sind, für die Landingpage. Private nie.
create or replace function public.list_public_challenges()
returns jsonb
language sql stable
security definer
set search_path = game, extensions, pg_temp
as $$
  select coalesce(jsonb_agg(game.web_card(c.id) order by (c.status = 'running') desc, c.starts_at), '[]'::jsonb)
  from game.challenge c
  where c.visibility = 'public' and c.status in ('scheduled', 'running')
$$;

-- Wer eine Challenge-Seite sehen darf: öffentliche alle, private nur Veranstalter und Admins.
create or replace function game.page_viewer(p_challenge uuid)
returns text
language sql stable
security definer
set search_path = game, pg_temp
as $$
  select case
    when game.admin_via() in ('web', 'app') then 'admin'
    when game.hosts(auth.uid(), p_challenge) then 'host'
    when exists (select 1 from game.challenge c where c.id = p_challenge and c.visibility = 'public') then 'public'
  end
$$;

-- Kopf, Zahlen, Teams wie öffentlich und das Gebiet (vereinfacht) für die Karte. Bei privaten
-- Challenges sehen Veranstalter und Admins den Einladungscode. Unbekannt und privat sehen gleich aus.
create or replace function public.challenge_page(p_challenge uuid)
returns jsonb
language plpgsql stable
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_viewer text := game.page_viewer(p_challenge);
  v_ch game.challenge;
begin
  select * into v_ch from game.challenge where id = p_challenge;
  if not found or v_viewer is null then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
  end if;
  return game.web_card(p_challenge) || jsonb_build_object(
    'viewer', v_viewer,
    'teams_ranking', game.public_team_ranking(p_challenge),
    'invite_code', case when v_viewer in ('host', 'admin') and v_ch.visibility = 'invite' then v_ch.invite_code end,
    'center', jsonb_build_object('lat', round(st_y(v_ch.center::geometry)::numeric, 5), 'lon', round(st_x(v_ch.center::geometry)::numeric, 5)),
    'area_geojson', st_asgeojson(st_simplifypreservetopology(v_ch.area::geometry, 0.00005), 5)::jsonb,
    'bbox', (select jsonb_build_array(st_xmin(b), st_ymin(b), st_xmax(b), st_ymax(b))
             from (select st_envelope(v_ch.area::geometry)::box2d as b) x));
end
$$;

-- Kacheln im öffentlichen Stand (verzögert, Teamfarben nur ab public_team_min), kompakt.
create or replace function public.challenge_page_map(p_challenge uuid)
returns jsonb
language plpgsql stable
security definer
set search_path = game, extensions, pg_temp
as $$
begin
  if game.page_viewer(p_challenge) is null then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
  end if;
  return (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                   'k', f.tile_key, 's', f.state, 'c', f.team_color, 'p', f.team_color_pale, 'l', f.pot_level))), '[]'::jsonb)
          from game.public_tile_states(p_challenge) f);
end
$$;

-- Speicher: Umrisse öffentlicher Challenges für alle (Challenge-Seiten ohne Konto), dazu für die
-- Veranstalter ihrer eigenen. Bisher nur für Teilnehmende, öffentliche und Admins.
create or replace function game.can_read_tiles(p_name text)
returns boolean
language sql stable
security definer
set search_path = game, pg_temp
as $$
  select exists (
    select 1 from game.team_member m
    where m.user_id = auth.uid() and m.until is null and p_name = m.challenge_id::text || '.geojson'
  )
  or exists (
    select 1 from game.challenge c
    where c.visibility = 'public' and p_name = c.id::text || '.geojson'
  )
  or exists (
    select 1 from game.challenge_request r
    where r.user_id = auth.uid() and r.status = 'created' and p_name = r.challenge_id::text || '.geojson'
  )
  or game.is_admin(auth.uid())
$$;

create or replace function game.tiles_public(p_name text)
returns boolean
language sql stable
security definer
set search_path = game, pg_temp
as $$
  select exists (select 1 from game.challenge c where c.visibility = 'public' and p_name = c.id::text || '.geojson')
$$;

drop policy if exists "Kachelumrisse öffentlicher Challenges für alle" on storage.objects;
create policy "Kachelumrisse öffentlicher Challenges für alle"
on storage.objects for select to anon
using (bucket_id = 'tiles' and game.tiles_public(name));

-- Mails bei Start und Ende, Name und Ende an der Anfrage nachführen ------------------------------

create or replace function game.on_challenge_changed()
returns trigger
language plpgsql
security definer
set search_path = game, pg_temp
as $$
declare
  v_req game.challenge_request;
begin
  select * into v_req from game.challenge_request where challenge_id = new.id;
  if not found then
    return new;
  end if;
  update game.challenge_request set challenge_name = new.name, challenge_ends_at = new.ends_at
  where id = v_req.id and (challenge_name is distinct from new.name or challenge_ends_at is distinct from new.ends_at);
  -- Startet sie gleich nach der Freigabe, reicht die Mail „Freigegeben“.
  if new.status = 'running' and old.status in ('draft', 'scheduled')
     and not exists (select 1 from game.mail_outbox m
                     where m.request_id = v_req.id and m.kind = 'request_approved' and m.created_at > now() - interval '15 minutes') then
    perform game.queue_mail('challenge_started', v_req.user_id, v_req.id, new.id,
                            jsonb_build_object('name', new.name, 'ends_at', new.ends_at, 'visibility', new.visibility,
                                               'invite_code', case when new.visibility = 'invite' then new.invite_code end));
  elsif new.status = 'ended' and old.status <> 'ended' and v_req.closed_reason is null then
    perform game.queue_mail('challenge_ended', v_req.user_id, v_req.id, new.id,
                            jsonb_build_object('name', new.name, 'card', game.web_card(new.id),
                                               'teams', game.public_team_ranking(new.id)));
  end if;
  return new;
end
$$;

drop trigger if exists on_challenge_changed on game.challenge;
create trigger on_challenge_changed
after update of status, name, ends_at on game.challenge
for each row execute function game.on_challenge_changed();

-- Rechte ------------------------------------------------------------------------------------

do $$
declare
  f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where (n.nspname = 'game' and p.proname in ('insert_challenge', 'start_challenge', 'page_viewer', 'tiles_public',
                                                'on_challenge_changed', 'can_read_tiles'))
       or (n.nspname = 'public' and p.proname in ('admin_create_challenge', 'admin_start_challenge', 'admin_end_challenge',
                                                  'delete_challenge', 'admin_update_challenge', 'admin_challenge_detail',
                                                  'list_public_challenges', 'challenge_page', 'challenge_page_map'))
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f);
  end loop;
end
$$;

grant execute on function game.can_read_tiles(text) to authenticated;
grant execute on function game.tiles_public(text) to anon, authenticated;
grant execute on function public.admin_create_challenge(jsonb) to authenticated;
grant execute on function public.admin_start_challenge(uuid, timestamptz, timestamptz, text) to authenticated;
grant execute on function public.admin_end_challenge(uuid, text, text) to authenticated;
grant execute on function public.delete_challenge(uuid, text, text, boolean) to authenticated;
grant execute on function public.admin_update_challenge(uuid, jsonb, text) to authenticated;
grant execute on function public.admin_challenge_detail(uuid) to authenticated;
grant execute on function public.list_public_challenges() to anon, authenticated;
grant execute on function public.challenge_page(uuid) to anon, authenticated;
grant execute on function public.challenge_page_map(uuid) to anon, authenticated;
-- Die Policy für anon ruft game.tiles_public auf, dafür braucht anon das Schema.
grant usage on schema game to anon;
