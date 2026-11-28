-- Regelmäßige Sechsecke statt H3-Zellen.
--
-- Das Raster entsteht beim Anlegen einer Challenge (Edge Function create_challenge,
-- supabase/functions/_shared/grid.ts): Sechsecke mit der Spitze nach Norden auf einer
-- lokalen Ebene um den Mittelpunkt, Kantenlänge aus rules.tile_edge_m. Der Schlüssel einer
-- Kachel ist der Text „q,r“ (axiale Koordinaten) statt eines H3-Index. In der Datenbank
-- ändert sich sonst nichts: send_track ordnet weiter über den nächsten Mittelpunkt zu,
-- und bei regelmäßigen Sechsecken ist das genau die Kachel, in der der Punkt liegt.
--
-- Die Spalte h3 heißt jetzt tile_key, in Tabellen, Sichten, Funktionen und JSON.
-- Die Funktionen unten sind die bisherigen, nur mit dem neuen Namen, dazu der Umkreis
-- in send_track aus der Regel tile_edge_m statt fest 90 m. Die Teamminuten (game.team_minutes,
-- game.update_owner und die Sicht map_team aus 20261128110000 und 20261128110100) kommen mit dem
-- neuen Namen mit; game.team_minutes läuft neu mit den Rechten des Besitzers, sonst scheitert
-- map_team für eingeloggte Personen mit „permission denied“.

-- Regel: Kantenlänge der Kacheln in Metern. 75 m gibt 1,46 Hektar je Kachel (H3 Auflösung 10: 1,5).
update game.rule_template set rules = rules || '{"tile_edge_m": 75}'::jsonb;
update game.challenge set rules = rules || '{"tile_edge_m": 75}'::jsonb where rules -> 'tile_edge_m' is null;

-- Spalten ------------------------------------------------------------------------------------

alter table game.tile rename column h3 to tile_key;
alter table game.tile_state rename column h3 to tile_key;
alter table game.track_point rename column h3 to tile_key;
alter table game.collect_minute rename column h3 to tile_key;
alter table game.score rename column h3 to tile_key;

alter table game.tile_state rename constraint tile_state_challenge_id_h3_fkey to tile_state_challenge_id_tile_key_fkey;
alter table game.score rename constraint score_challenge_id_h3_fkey to score_challenge_id_tile_key_fkey;
alter table game.score rename constraint score_challenge_id_user_id_h3_day_key to score_challenge_id_user_id_tile_key_day_key;

-- Neue Schlüssel sind „q,r“. Bleibt eine Challenge mit H3-Schlüsseln übrig (der Entwurf vor
-- dieser Umstellung), prüft die Bedingung nur neue Zeilen. Sind alle Schlüssel neu, gilt sie gleich ganz.
alter table game.tile drop constraint tile_h3_check;
alter table game.tile add constraint tile_tile_key_check check (tile_key ~ '^-?[0-9]+,-?[0-9]+$') not valid;
do $$
begin
  if not exists (select 1 from game.tile where tile_key !~ '^-?[0-9]+,-?[0-9]+$') then
    alter table game.tile validate constraint tile_tile_key_check;
  end if;
end
$$;

-- Funktionen ---------------------------------------------------------------------------------
-- Wo der Parametername p_h3 wechselt, geht create or replace nicht: erst löschen.
-- Die game-Funktionen rufen nur andere Funktionen auf (security definer), Rechte hängen nicht daran.

-- Erst die Sichten löschen (map_team ruft game.team_minutes auf, die anderen heißen ihre Spalte neu),
-- sie entstehen unten wieder. challenge_header liest h3 nur intern und folgt der Umbenennung von selbst.

drop view public.map_public;
drop view public.map_team;
drop view public.map_own;
drop view public.my_today;

drop function game.team_minutes(uuid, timestamptz, timestamptz);
drop function game.update_owner(uuid, text, timestamptz, uuid);
drop function game.score_tile(uuid, text, uuid, uuid, uuid, timestamptz);
drop function game.recompute_tile(uuid, text);
drop function game.add_collect(uuid, uuid, uuid, uuid, text, timestamptz, timestamptz, double precision);
drop function game.tile_info(uuid, uuid, text, timestamptz);

-- Teamminuten je Team und Kachel: eine Personenminute zählt nur für die Kachel mit den meisten Sekunden.
-- Läuft mit den Rechten des Besitzers, weil public.map_team sie als eingeloggte Person aufruft und diese
-- weder game.collect_minute noch game.team lesen darf (ohne das: permission denied).
create or replace function game.team_minutes(p_challenge uuid, p_from timestamptz, p_to timestamptz)
returns table (team_id uuid, tile_key text, n integer)
language sql
stable
security definer
set search_path = game, pg_temp
as $$
  select w.team_id, w.tile_key, count(distinct w.minute)::integer
  from (
    select cm.team_id, cm.tile_key, cm.minute,
           row_number() over (partition by cm.user_id, cm.minute
                              order by cm.seconds desc, cm.tile_key) as rn
    from game.collect_minute cm
    where cm.challenge_id = p_challenge
      and cm.minute > p_from
      and cm.minute <= p_to
  ) w
  join game.team t on t.id = w.team_id and not t.is_open
  where w.rn = 1
  group by w.team_id, w.tile_key
$$;

revoke execute on function game.team_minutes(uuid, timestamptz, timestamptz) from public, anon;
grant execute on function game.team_minutes(uuid, timestamptz, timestamptz) to authenticated;

-- Teamfarbe: das selbst angelegte Team mit den meisten Teamminuten (game.team_minutes) im Fenster
-- team_window. Ohne solches Team ist die Kachel „gepflegt“ (offenes Team).
create or replace function game.update_owner(p_challenge uuid, p_tile_key text, p_at timestamptz, p_scorer_team uuid)
returns uuid
language plpgsql
as $$
declare
  v_rules jsonb;
  v_current uuid;
  v_teams uuid[];
  v_counts integer[];
  v_owner uuid;
  v_contested boolean := false;
begin
  select c.rules, s.team_id into v_rules, v_current
  from game.challenge c
  join game.tile_state s on s.challenge_id = c.id and s.tile_key = p_tile_key
  where c.id = p_challenge;

  select array_agg(m.team_id order by m.n desc, coalesce(m.team_id = v_current, false) desc,
                   coalesce(m.team_id = p_scorer_team, false) desc, m.team_id),
         array_agg(m.n order by m.n desc, coalesce(m.team_id = v_current, false) desc,
                   coalesce(m.team_id = p_scorer_team, false) desc, m.team_id)
  into v_teams, v_counts
  from game.team_minutes(p_challenge, p_at - game.secs(v_rules, 'team_window'), p_at) m
  where m.tile_key = p_tile_key;

  if v_teams is null then
    v_owner := game.open_team(p_challenge);
  else
    v_owner := v_teams[1];
    v_contested := coalesce(array_length(v_counts, 1), 0) > 1
      and v_counts[2] >= v_counts[1] * (v_rules ->> 'contested_ratio')::numeric;
  end if;

  update game.tile_state
  set team_id = v_owner, contested = v_contested, updated_at = now()
  where challenge_id = p_challenge and tile_key = p_tile_key;

  return v_owner;
end
$$;

-- Gibt fällige Wertungen für fremde Augen frei (foreign_delay, foreign_after_round_end).
create or replace function game.release_due(p_challenge uuid default null)
returns integer
language plpgsql
as $$
declare
  r record;
  v_count integer := 0;
begin
  for r in
    select s.challenge_id, s.tile_key, array_agg(s.id) as ids, max(s.scored_at) as scored_at,
           (array_agg(s.team_after order by s.scored_at desc))[1] as team_after,
           (c.rules ->> 'pot_after_score')::numeric as pot_after
    from game.score s
    join game.challenge c on c.id = s.challenge_id
    join game.round rd on rd.id = s.round_id
    where not s.released
      and (p_challenge is null or s.challenge_id = p_challenge)
      and s.scored_at + game.secs(c.rules, 'foreign_delay') <= now()
      and (not coalesce((c.rules ->> 'foreign_after_round_end')::boolean, true) or rd.status <> 'running')
    group by s.challenge_id, s.tile_key, c.rules
  loop
    update game.tile_state
    set public_last_scored_at = r.scored_at,
        public_team_id = r.team_after,
        public_pot_base = r.pot_after,
        public_pot_since = r.scored_at,
        updated_at = now()
    where challenge_id = r.challenge_id and tile_key = r.tile_key
      and (public_last_scored_at is null or public_last_scored_at < r.scored_at);

    update game.score set released = true where id = any (r.ids);
    perform game.notify('challenge:' || r.challenge_id::text, 'tile',
                        jsonb_build_object('challenge_id', r.challenge_id, 'tile_key', r.tile_key));
    v_count := v_count + 1;
  end loop;
  return v_count;
end
$$;

-- Wertung: Grundwert plus Topf mal Lagefaktor, danach ist der Topf leer.
create or replace function game.score_tile(p_challenge uuid, p_tile_key text, p_user uuid, p_team uuid, p_round uuid, p_at timestamptz)
returns jsonb
language plpgsql
as $$
declare
  v_ch game.challenge;
  v_tile game.tile;
  v_state game.tile_state;
  v_pot numeric;
  v_base integer;
  v_points integer;
  v_score uuid;
  v_owner uuid;
  v_team uuid;
begin
  select * into v_ch from game.challenge where id = p_challenge;
  select * into v_tile from game.tile where challenge_id = p_challenge and tile_key = p_tile_key;
  select * into v_state from game.tile_state where challenge_id = p_challenge and tile_key = p_tile_key for update;

  v_pot := game.pot_at(v_state.pot_base, v_state.pot_since, p_at, v_ch.rules);
  v_base := (v_ch.rules ->> 'base_points')::integer;
  v_points := v_base + game.pot_points(v_pot, v_tile.factor);

  insert into game.score (challenge_id, tile_key, user_id, team_id, round_id, day, scored_at,
                          base_points, pot, factor, points, valid)
  values (p_challenge, p_tile_key, p_user, p_team, p_round, game.local_day(v_ch.timezone, p_at), p_at,
          v_base, v_pot, v_tile.factor, v_points,
          not coalesce((v_ch.rules ->> 'photo_required')::boolean, true))
  on conflict (challenge_id, user_id, tile_key, day) do nothing
  returning id into v_score;

  if v_score is null then
    return null;
  end if;

  update game.tile_state
  set pot_base = (v_ch.rules ->> 'pot_after_score')::numeric,
      pot_since = p_at,
      last_scored_at = p_at,
      updated_at = now()
  where challenge_id = p_challenge and tile_key = p_tile_key;

  v_owner := game.update_owner(p_challenge, p_tile_key, p_at, p_team);
  update game.score set team_after = v_owner where id = v_score;

  -- Teamkarte live: neues und altes Team, dazu das Team der Person.
  for v_team in
    select distinct x from unnest(array[v_owner, v_state.team_id, p_team]) as x where x is not null
  loop
    perform game.notify('team:' || v_team::text, 'tile',
                        jsonb_build_object('challenge_id', p_challenge, 'tile_key', p_tile_key));
  end loop;

  if (v_ch.rules ->> 'foreign_delay')::integer = 0
     and not coalesce((v_ch.rules ->> 'foreign_after_round_end')::boolean, true) then
    perform game.release_due(p_challenge);
  end if;

  return jsonb_build_object(
    'tile_key', p_tile_key,
    'name', v_tile.name,
    'base', v_base,
    'pot', v_pot,
    'factor', v_tile.factor,
    'pot_points', v_points - v_base,
    'points', v_points,
    'scored_at', p_at
  );
end
$$;

-- Rechnet eine Kachel neu, nachdem Wertungen weggefallen sind (Runde ohne Foto).
create or replace function game.recompute_tile(p_challenge uuid, p_tile_key text)
returns void
language plpgsql
as $$
declare
  v_ch game.challenge;
  v_last record;
  v_pub record;
  v_old uuid;
  v_owner uuid;
begin
  select * into v_ch from game.challenge where id = p_challenge;
  select team_id into v_old from game.tile_state where challenge_id = p_challenge and tile_key = p_tile_key for update;

  select s.scored_at, s.team_id into v_last
  from game.score s where s.challenge_id = p_challenge and s.tile_key = p_tile_key
  order by s.scored_at desc limit 1;

  if v_last.scored_at is null then
    update game.tile_state
    set pot_base = (v_ch.rules ->> 'pot_start')::numeric, pot_since = v_ch.starts_at,
        last_scored_at = null, team_id = null, contested = false, updated_at = now()
    where challenge_id = p_challenge and tile_key = p_tile_key;
    v_owner := null;
  else
    update game.tile_state
    set pot_base = (v_ch.rules ->> 'pot_after_score')::numeric, pot_since = v_last.scored_at,
        last_scored_at = v_last.scored_at, updated_at = now()
    where challenge_id = p_challenge and tile_key = p_tile_key;
    v_owner := game.update_owner(p_challenge, p_tile_key, v_last.scored_at, v_last.team_id);
  end if;

  select s.scored_at, s.team_after into v_pub
  from game.score s where s.challenge_id = p_challenge and s.tile_key = p_tile_key and s.released
  order by s.scored_at desc limit 1;

  update game.tile_state
  set public_last_scored_at = v_pub.scored_at,
      public_team_id = v_pub.team_after,
      public_pot_base = case when v_pub.scored_at is null then (v_ch.rules ->> 'pot_start')::numeric
                             else (v_ch.rules ->> 'pot_after_score')::numeric end,
      public_pot_since = coalesce(v_pub.scored_at, v_ch.starts_at)
  where challenge_id = p_challenge and tile_key = p_tile_key;

  for v_owner in
    select distinct x from unnest(array[v_owner, v_old]) as x where x is not null
  loop
    perform game.notify('team:' || v_owner::text, 'tile',
                        jsonb_build_object('challenge_id', p_challenge, 'tile_key', p_tile_key));
  end loop;
  perform game.notify('challenge:' || p_challenge::text, 'tile',
                      jsonb_build_object('challenge_id', p_challenge, 'tile_key', p_tile_key));
end
$$;

-- Sammelzeit: verteilt einen Abschnitt auf Minuten, höchstens p_cap Sekunden.
create or replace function game.add_collect(p_challenge uuid, p_user uuid, p_team uuid, p_round uuid,
                                            p_tile_key text, p_from timestamptz, p_to timestamptz,
                                            p_cap double precision)
returns double precision
language plpgsql
as $$
declare
  v_minute timestamptz := date_trunc('minute', p_from);
  v_a timestamptz;
  v_b timestamptz;
  v_s double precision;
  v_total double precision := 0;
begin
  while v_minute < p_to and v_total < p_cap loop
    v_a := greatest(p_from, v_minute);
    v_b := least(p_to, v_minute + interval '1 minute');
    v_s := least(extract(epoch from (v_b - v_a)), p_cap - v_total);
    if v_s > 0 then
      insert into game.collect_minute (challenge_id, user_id, tile_key, minute, team_id, round_id, seconds)
      values (p_challenge, p_user, p_tile_key, v_minute, p_team, p_round, least(60, v_s))
      on conflict (challenge_id, user_id, tile_key, minute) do update
      set seconds = least(60, game.collect_minute.seconds + excluded.seconds),
          team_id = excluded.team_id,
          round_id = excluded.round_id;
      v_total := v_total + v_s;
    end if;
    v_minute := v_minute + interval '1 minute';
  end loop;
  return v_total;
end
$$;

-- Runde fällt weg: Wertungen und Sammelminuten löschen, Kacheln neu rechnen.
create or replace function game.void_round(p_round uuid, p_reason text)
returns void
language plpgsql
as $$
declare
  v_round game.round;
  v_tiles text[];
  v_key text;
begin
  select * into v_round from game.round where id = p_round for update;
  select array_agg(distinct tile_key) into v_tiles from game.score where round_id = p_round;

  delete from game.score where round_id = p_round;
  delete from game.collect_minute where round_id = p_round;
  update game.round
  set status = 'void', void_reason = p_reason, ended_at = coalesce(ended_at, now()), still_since = null
  where id = p_round;

  if v_tiles is not null then
    foreach v_key in array v_tiles loop
      perform game.recompute_tile(v_round.challenge_id, v_key);
    end loop;
  end if;
end
$$;

-- Was die App über eine Kachel zeigt: Name, Minuten heute, Topf, Wert jetzt.
create or replace function game.tile_info(p_challenge uuid, p_user uuid, p_tile_key text, p_at timestamptz)
returns jsonb
language sql stable
as $$
  with d as (
    select c.*, game.local_day(c.timezone, p_at) as today
    from game.challenge c where c.id = p_challenge
  )
  select jsonb_build_object(
    'tile_key', t.tile_key,
    'name', t.name,
    'factor', t.factor,
    'playable', t.playable,
    'state', game.fade_state(st.last_scored_at, p_at, d.rules),
    'seconds_today', round(coalesce((
      select sum(cm.seconds) from game.collect_minute cm
      where cm.challenge_id = t.challenge_id and cm.user_id = p_user and cm.tile_key = t.tile_key
        and cm.minute >= game.day_start(d.timezone, d.today)
        and cm.minute < game.day_start(d.timezone, d.today + 1)
    ), 0))::integer,
    'min_seconds', (d.rules ->> 'min_tile_seconds')::integer,
    'points_today', (
      select s.points from game.score s
      where s.challenge_id = t.challenge_id and s.user_id = p_user and s.tile_key = t.tile_key and s.day = d.today
    ),
    'pot', game.pot_at(st.pot_base, st.pot_since, p_at, d.rules),
    'value_now', (d.rules ->> 'base_points')::integer
                 + game.pot_points(game.pot_at(st.pot_base, st.pot_since, p_at, d.rules), t.factor)
  )
  from game.tile t
  join d on d.id = t.challenge_id
  join game.tile_state st on st.challenge_id = t.challenge_id and st.tile_key = t.tile_key
  where t.challenge_id = p_challenge and t.tile_key = p_tile_key
$$;

-- Zusammenfassung für den Ergebnisbildschirm.
create or replace function game.round_summary(p_round uuid)
returns jsonb
language plpgsql stable
as $$
declare
  v_round game.round;
  v_ch game.challenge;
  v_day date;
begin
  select * into v_round from game.round where id = p_round;
  select * into v_ch from game.challenge where id = v_round.challenge_id;
  v_day := game.local_day(v_ch.timezone, v_round.started_at);

  return jsonb_build_object(
    'round', game.round_json(p_round),
    'scores', coalesce((
      select jsonb_agg(jsonb_build_object(
        'tile_key', s.tile_key, 'name', t.name, 'base', s.base_points, 'pot', s.pot, 'factor', s.factor,
        'pot_points', s.points - s.base_points, 'points', s.points, 'valid', s.valid, 'scored_at', s.scored_at
      ) order by s.scored_at)
      from game.score s
      join game.tile t on t.challenge_id = s.challenge_id and t.tile_key = s.tile_key
      where s.round_id = p_round
    ), '[]'::jsonb),
    'partial', coalesce((
      select jsonb_agg(jsonb_build_object(
        'tile_key', p.tile_key, 'name', p.name, 'seconds_today', p.secs,
        'min_seconds', (v_ch.rules ->> 'min_tile_seconds')::integer
      ) order by p.secs desc)
      from (
        select t.tile_key, t.name, round(sum(cm.seconds))::integer as secs
        from (select distinct tile_key from game.collect_minute where round_id = p_round) touched
        join game.tile t on t.challenge_id = v_round.challenge_id and t.tile_key = touched.tile_key
        join game.collect_minute cm
          on cm.challenge_id = v_round.challenge_id and cm.user_id = v_round.user_id and cm.tile_key = t.tile_key
         and cm.minute >= game.day_start(v_ch.timezone, v_day)
         and cm.minute < game.day_start(v_ch.timezone, v_day + 1)
        where not exists (
          select 1 from game.score s
          where s.challenge_id = v_round.challenge_id and s.user_id = v_round.user_id
            and s.tile_key = t.tile_key and s.day = v_day
        )
        group by t.tile_key, t.name
        order by secs desc
        limit 5
      ) p
    ), '[]'::jsonb),
    'team', game.team_standing(v_round.challenge_id, v_round.team_id),
    'my_points', (
      select coalesce(sum(s.points), 0) from game.score s
      where s.challenge_id = v_round.challenge_id and s.user_id = v_round.user_id and s.valid
    )
  );
end
$$;

-- Ein Stapel Spurpunkte: [{"t": ISO-Zeit des Geräts, "lat", "lon", "acc", "sim"}].
-- Der Server rechnet die Gerätezeit über den Versatz zu seiner Uhr um, ordnet die
-- Punkte Kacheln zu, rechnet die Sammelzeit und wertet Kacheln.
create or replace function public.send_track(p_round uuid, p_device_now timestamptz, p_points jsonb)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
  v_round game.round;
  v_ch game.challenge;
  v_rules jsonb;
  v_offset interval;
  v_prev record;
  v_has_prev boolean;
  v_pt record;
  v_key text;
  v_playable boolean;
  v_dt double precision;
  v_kmh double precision;
  v_from timestamptz;
  v_to timestamptz;
  v_mid timestamptz;
  v_still timestamptz;
  v_active timestamptz;
  v_add double precision;
  v_added double precision := 0;
  v_cap double precision;
  v_accepted integer := 0;
  v_touched text[] := '{}';
  v_scored jsonb := '[]'::jsonb;
  v_result jsonb;
  v_day date;
  v_day_start timestamptz;
  v_day_end timestamptz;
  v_secs double precision;
  v_touched_key text;
  v_cur_key text;
  v_acc_max real;
  v_sim_ok boolean;
  v_gap double precision;
  v_speed_min double precision;
  v_speed_max double precision;
  v_still_max interval;
  v_buffer interval;
  v_min_tile double precision;
  v_reach double precision;
begin
  if v_uid is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '28000';
  end if;
  select * into v_round from game.round where id = p_round and user_id = v_uid for update;
  if not found then
    raise exception 'Runde nicht gefunden.' using errcode = 'P0002';
  end if;
  select * into v_ch from game.challenge where id = v_round.challenge_id;
  v_rules := v_ch.rules;

  if v_round.status = 'running'
     and (v_now - v_round.started_at > game.secs(v_rules, 'round_max') or v_now >= v_ch.ends_at or v_ch.status = 'ended') then
    perform game.close_round(p_round, case when v_now - v_round.started_at > game.secs(v_rules, 'round_max')
                                           then 'max' else 'challenge_end' end);
    select * into v_round from game.round where id = p_round;
  end if;

  if v_round.status <> 'running' then
    return jsonb_build_object('round', game.round_json(p_round), 'accepted', 0, 'scored', '[]'::jsonb,
                              'tile', null, 'inside', false, 'ended', true);
  end if;

  v_offset := v_now - coalesce(p_device_now, v_now);
  v_acc_max := (v_rules ->> 'accuracy_max_m')::real;
  v_sim_ok := coalesce((v_rules ->> 'simulated_counts')::boolean, false);
  v_gap := (v_rules ->> 'gap_max_seconds')::double precision;
  v_speed_min := (v_rules ->> 'speed_min_kmh')::double precision;
  v_speed_max := (v_rules ->> 'speed_max_kmh')::double precision;
  v_still_max := game.secs(v_rules, 'still_max_seconds');
  v_buffer := game.secs(v_rules, 'track_buffer_seconds');
  v_min_tile := (v_rules ->> 'min_tile_seconds')::double precision;
  -- Reichweite der Zuordnung: Von der Mitte eines regelmäßigen Sechsecks bis zu jeder Ecke
  -- sind es genau tile_edge_m, dazu 20 % Spielraum.
  v_reach := (v_rules ->> 'tile_edge_m')::double precision * 1.2;
  v_day := game.local_day(v_ch.timezone, v_now);
  v_day_start := game.day_start(v_ch.timezone, v_day);
  v_day_end := game.day_start(v_ch.timezone, v_day + 1);
  v_still := v_round.still_since;
  v_active := v_round.last_active_at;

  select greatest(0, (v_rules ->> 'daily_max_seconds')::double precision - coalesce(sum(cm.seconds), 0))
  into v_cap
  from game.collect_minute cm
  where cm.challenge_id = v_ch.id and cm.user_id = v_uid and cm.minute >= v_day_start and cm.minute < v_day_end;

  select tp.server_time as t, tp.location as g, tp.accuracy as acc, tp.simulated as sim, tp.tile_key as tile_key,
         coalesce(tl.playable, false) as playable
  into v_prev
  from game.track_point tp
  left join game.tile tl on tl.challenge_id = v_ch.id and tl.tile_key = tp.tile_key
  where tp.round_id = p_round
  order by tp.server_time desc
  limit 1;
  v_has_prev := found;

  for v_pt in
    select (x ->> 't')::timestamptz + v_offset as t,
           (x ->> 't')::timestamptz as device_t,
           st_setsrid(st_makepoint((x ->> 'lon')::double precision, (x ->> 'lat')::double precision), 4326)::geography as g,
           coalesce((x ->> 'acc')::real, 9999) as acc,
           coalesce((x ->> 'sim')::boolean, false) as sim
    from jsonb_array_elements(coalesce(p_points, '[]'::jsonb)) as x
    where x ? 't' and x ? 'lat' and x ? 'lon'
      and (x ->> 'lat')::double precision between -90 and 90
      and (x ->> 'lon')::double precision between -180 and 180
    order by 1
  loop
    -- Älter als der Zwischenspeicher, aus der Zukunft, vor der Runde oder schon da: verwerfen.
    continue when v_pt.t < v_now - v_buffer;
    continue when v_pt.t > v_now + interval '5 seconds';
    continue when v_pt.t < v_round.started_at - interval '5 seconds';
    continue when v_has_prev and v_pt.t <= v_prev.t;

    -- Kachel über den nächsten Mittelpunkt, das ist bei regelmäßigen Sechsecken genau die Kachel,
    -- in der der Punkt liegt. Weiter als v_reach heißt außerhalb des Gebiets.
    v_key := null;
    v_playable := false;
    select tl.tile_key, tl.playable into v_key, v_playable
    from game.tile tl
    where tl.challenge_id = v_ch.id and st_dwithin(tl.center, v_pt.g, v_reach)
    order by tl.center <-> v_pt.g
    limit 1;

    insert into game.track_point (round_id, server_time, device_time, location, accuracy, tile_key, simulated)
    values (p_round, v_pt.t, v_pt.device_t, v_pt.g, v_pt.acc, v_key, v_pt.sim);
    v_accepted := v_accepted + 1;

    if v_has_prev then
      v_dt := extract(epoch from (v_pt.t - v_prev.t));
      v_from := null;
      if v_dt > v_gap then
        v_still := null;
      else
        v_kmh := st_distance(v_prev.g, v_pt.g, false) / v_dt * 3.6;
        if v_kmh > v_speed_max then
          v_still := null;
        elsif v_kmh < v_speed_min then
          -- Stillstand zählt bis still_max_seconds am Stück.
          if v_still is null then
            v_still := v_prev.t;
          end if;
          if v_prev.t < v_still + v_still_max then
            v_from := v_prev.t;
            v_to := least(v_pt.t, v_still + v_still_max);
          end if;
        else
          v_still := null;
          v_from := v_prev.t;
          v_to := v_pt.t;
        end if;
      end if;

      if v_from is not null
         and v_prev.acc <= v_acc_max and v_pt.acc <= v_acc_max
         and (v_sim_ok or not (v_prev.sim or v_pt.sim)) then
        if v_prev.tile_key is not null and v_prev.tile_key = coalesce(v_key, '') then
          if v_prev.playable then
            v_add := game.add_collect(v_ch.id, v_uid, v_round.team_id, p_round, v_prev.tile_key, v_from, v_to, v_cap - v_added);
            v_added := v_added + v_add;
            if v_add > 0 then v_touched := v_touched || v_prev.tile_key; end if;
          end if;
        else
          -- Wechsel der Kachel: je die Hälfte des Abschnitts.
          v_mid := v_from + (v_to - v_from) / 2;
          if v_prev.tile_key is not null and v_prev.playable then
            v_add := game.add_collect(v_ch.id, v_uid, v_round.team_id, p_round, v_prev.tile_key, v_from, v_mid, v_cap - v_added);
            v_added := v_added + v_add;
            if v_add > 0 then v_touched := v_touched || v_prev.tile_key; end if;
          end if;
          if v_key is not null and v_playable then
            v_add := game.add_collect(v_ch.id, v_uid, v_round.team_id, p_round, v_key, v_mid, v_to, v_cap - v_added);
            v_added := v_added + v_add;
            if v_add > 0 then v_touched := v_touched || v_key; end if;
          end if;
        end if;
        v_active := v_to;
      end if;
    end if;

    select v_pt.t as t, v_pt.g as g, v_pt.acc as acc, v_pt.sim as sim, v_key as tile_key, v_playable as playable
    into v_prev;
    v_has_prev := true;
  end loop;

  update game.round
  set collect_seconds = collect_seconds + v_added, still_since = v_still, last_active_at = v_active
  where id = p_round;

  -- Wertung, sobald die Mindestzeit heute erreicht ist.
  if v_ch.status = 'running' and v_now >= v_ch.starts_at and v_now < v_ch.ends_at then
    foreach v_touched_key in array coalesce((select array_agg(distinct x) from unnest(v_touched) as x), '{}'::text[]) loop
      select coalesce(sum(cm.seconds), 0) into v_secs
      from game.collect_minute cm
      where cm.challenge_id = v_ch.id and cm.user_id = v_uid and cm.tile_key = v_touched_key
        and cm.minute >= v_day_start and cm.minute < v_day_end;
      if v_secs >= v_min_tile and not exists (
        select 1 from game.score s
        where s.challenge_id = v_ch.id and s.user_id = v_uid and s.tile_key = v_touched_key and s.day = v_day
      ) then
        v_result := game.score_tile(v_ch.id, v_touched_key, v_uid, v_round.team_id, p_round, v_now);
        if v_result is not null then
          v_scored := v_scored || jsonb_build_array(v_result);
        end if;
      end if;
    end loop;
  end if;

  if v_has_prev then
    v_cur_key := v_prev.tile_key;
  end if;

  return jsonb_build_object(
    'round', game.round_json(p_round),
    'accepted', v_accepted,
    'tile', case when v_cur_key is not null then game.tile_info(v_ch.id, v_uid, v_cur_key, v_now) end,
    'inside', v_cur_key is not null,
    'scored', v_scored,
    'ended', false
  );
end
$$;

-- Aufgerufen von der Edge Function create_challenge mit dem Token der Person.
-- p: {name, template, overrides, center: {lat, lon}, radius_m, area (GeoJSON),
--     starts_at, ends_at, timezone, visibility, osm_date, osm_fetched_at,
--     tiles: [{tile_key, lat, lon, name, playable, poi_count}]}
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
  v_code text;
  v_start timestamptz;
  v_end timestamptz;
begin
  if not game.is_admin(v_uid) then
    raise exception 'Nur für Admins.' using errcode = '42501';
  end if;
  select * into v_tpl from game.rule_template where key = coalesce(p ->> 'template', 'kurztest');
  if not found then
    raise exception 'Unbekannte Vorlage.' using errcode = 'P0001', hint = 'unknown_template';
  end if;
  if jsonb_array_length(coalesce(p -> 'tiles', '[]'::jsonb)) = 0 then
    raise exception 'Keine Kacheln im Gebiet.' using errcode = 'P0001', hint = 'no_tiles';
  end if;

  -- Einzelne Werte der Vorlage lassen sich überschreiben, neue Schlüssel nicht.
  v_rules := v_tpl.rules || coalesce((
    select jsonb_object_agg(e.key, e.value)
    from jsonb_each(coalesce(p -> 'overrides', '{}'::jsonb)) as e
    where v_tpl.rules ? e.key
  ), '{}'::jsonb);

  v_start := coalesce((p ->> 'starts_at')::timestamptz, now());
  v_end := coalesce((p ->> 'ends_at')::timestamptz, v_start + game.secs(v_rules, 'duration_seconds'));

  loop
    v_code := game.random_code(6);
    exit when not exists (select 1 from game.challenge where invite_code = v_code);
  end loop;

  insert into game.challenge (name, template, rules, center, radius_m, area, starts_at, ends_at, timezone,
                              visibility, invite_code, status, osm_date, osm_fetched_at, created_by)
  values (
    btrim(p ->> 'name'),
    v_tpl.key,
    v_rules,
    st_setsrid(st_makepoint((p -> 'center' ->> 'lon')::double precision, (p -> 'center' ->> 'lat')::double precision), 4326)::geography,
    (p ->> 'radius_m')::integer,
    st_setsrid(st_geomfromgeojson((p -> 'area')::text), 4326)::geography,
    v_start,
    v_end,
    coalesce(p ->> 'timezone', 'Europe/Berlin'),
    coalesce(p ->> 'visibility', v_rules ->> 'visibility', 'invite'),
    v_code,
    'draft',
    (p ->> 'osm_date')::date,
    (p ->> 'osm_fetched_at')::timestamptz,
    v_uid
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

  perform game.ensure_profile(v_uid);
  perform game.join_team_internal(v_uid, game.open_team(v_id), 'member');

  return jsonb_build_object(
    'id', v_id,
    'invite_code', v_code,
    'tiles', (select count(*) from game.tile where challenge_id = v_id),
    'playable', (select count(*) from game.tile where challenge_id = v_id and playable),
    'starts_at', v_start,
    'ends_at', v_end
  );
end
$$;

-- Sichten ------------------------------------------------------------------------------------
-- Die Spalte der Sicht heißt neu, deshalb waren sie gelöscht und werden neu angelegt.

-- Öffentliche Karte: alle spielbaren Kacheln mit dem freigegebenen Stand.
-- Farbe und Name nur bei Teams ab public_team_min Mitgliedern, sonst „gepflegt“.
create or replace view public.map_public with (security_barrier = true) as
select t.challenge_id,
       t.tile_key,
       t.name,
       t.factor,
       extensions.st_y(t.center::extensions.geometry) as lat,
       extensions.st_x(t.center::extensions.geometry) as lon,
       st.state,
       case when vis.shown then tm.name end as team_name,
       case when vis.shown then tc.strong end as team_color,
       case when vis.shown then tc.pale end as team_color_pale,
       s.public_last_scored_at as last_scored_at,
       s.public_last_scored_at + game.secs(c.rules, 'fade_strong') as pale_at,
       s.public_last_scored_at + game.secs(c.rules, 'fade_open') as open_at,
       pot.pot,
       game.pot_level(pot.pot, c.rules) as pot_level,
       (c.rules ->> 'base_points')::integer + game.pot_points(pot.pot, t.factor) as value_now
from game.tile t
join game.challenge c on c.id = t.challenge_id
join game.tile_state s on s.challenge_id = t.challenge_id and s.tile_key = t.tile_key
left join game.team tm on tm.id = s.public_team_id
left join game.team_color tc on tc.key = tm.color
cross join lateral (select game.fade_state(s.public_last_scored_at, now(), c.rules) as state) st
cross join lateral (
  select game.pot_at(s.public_pot_base, s.public_pot_since, least(now(), c.ends_at), c.rules) as pot
) pot
cross join lateral (
  select st.state <> 'open' and tm.id is not null and not tm.is_open
         and (select count(*) from game.team_member m where m.team_id = tm.id and m.until is null)
             >= (c.rules ->> 'public_team_min')::integer as shown
) vis
where t.playable
  and (c.visibility = 'public' or exists (
    select 1 from game.team_member m
    where m.challenge_id = c.id and m.user_id = auth.uid() and m.until is null
  ));


-- Teamkarte, live: Kacheln in Teamfarbe und solche, in denen das Team Teamminuten hat (game.team_minutes).
create or replace view public.map_team with (security_barrier = true) as
with me as (
  select tm.challenge_id, tm.team_id
  from game.team_member tm
  join game.team t on t.id = tm.team_id
  where tm.user_id = auth.uid() and tm.until is null and not t.is_open
),
mins as (
  select c.id as challenge_id, tm.tile_key, tm.team_id, tm.n::bigint as n
  from (select distinct challenge_id from me) mc
  join game.challenge c on c.id = mc.challenge_id
  cross join lateral game.team_minutes(c.id, now() - game.secs(c.rules, 'team_window'), now()) tm
)
select s.challenge_id,
       s.tile_key,
       game.fade_state(s.last_scored_at, now(), c.rules) as state,
       s.team_id = me.team_id as ours,
       ot.name as owner_name,
       otc.strong as owner_color,
       otc.pale as owner_color_pale,
       coalesce(ot.is_open, false) as owner_is_open,
       s.contested,
       coalesce((select mm.n from mins mm where mm.challenge_id = s.challenge_id and mm.tile_key = s.tile_key
                 and mm.team_id = me.team_id), 0) as our_minutes,
       coalesce((select max(mm.n) from mins mm where mm.challenge_id = s.challenge_id and mm.tile_key = s.tile_key
                 and mm.team_id <> me.team_id), 0) as other_minutes,
       s.last_scored_at,
       s.last_scored_at + game.secs(c.rules, 'fade_strong') as pale_at,
       s.last_scored_at + game.secs(c.rules, 'fade_open') as open_at,
       game.pot_at(s.pot_base, s.pot_since, least(now(), c.ends_at), c.rules) as pot,
       (c.rules ->> 'base_points')::integer
         + game.pot_points(game.pot_at(s.pot_base, s.pot_since, least(now(), c.ends_at), c.rules), t.factor) as value_now
from me
join game.tile_state s on s.challenge_id = me.challenge_id
join game.tile t on t.challenge_id = s.challenge_id and t.tile_key = s.tile_key
join game.challenge c on c.id = s.challenge_id
left join game.team ot on ot.id = s.team_id
left join game.team_color otc on otc.key = ot.color
where s.team_id = me.team_id
   or exists (select 1 from mins mm where mm.challenge_id = s.challenge_id and mm.tile_key = s.tile_key
              and mm.team_id = me.team_id);



-- Eigene Kacheln im Fenster fade_open, mit Rand nur für einen selbst.
create or replace view public.map_own with (security_barrier = true) as
select sc.challenge_id,
       sc.tile_key,
       max(sc.scored_at) as last_scored_at,
       sum(sc.points) as points,
       bool_or(not sc.valid) as provisional
from game.score sc
join game.challenge c on c.id = sc.challenge_id
where sc.user_id = auth.uid()
  and sc.scored_at > now() - game.secs(c.rules, 'fade_open')
group by sc.challenge_id, sc.tile_key;


-- Eigene Sammelzeit heute je Kachel, für „heute noch 4 Minuten, dann zählt sie“.
create or replace view public.my_today with (security_barrier = true) as
select cm.challenge_id,
       cm.tile_key,
       round(sum(cm.seconds))::integer as seconds,
       max((c.rules ->> 'min_tile_seconds')::integer) as min_seconds,
       exists (
         select 1 from game.score s
         where s.challenge_id = cm.challenge_id and s.user_id = auth.uid() and s.tile_key = cm.tile_key
           and s.day = game.local_day(c.timezone, now())
       ) as scored
from game.collect_minute cm
join game.challenge c on c.id = cm.challenge_id
where cm.user_id = auth.uid()
  and cm.minute >= game.day_start(c.timezone, game.local_day(c.timezone, now()))
group by cm.challenge_id, cm.tile_key, c.timezone;


do $$
declare
  v text;
begin
  foreach v in array array['map_public', 'map_team', 'map_own', 'my_today']
  loop
    execute format('revoke all on public.%I from public, anon, authenticated', v);
    execute format('grant select on public.%I to authenticated', v);
  end loop;
end
$$;
