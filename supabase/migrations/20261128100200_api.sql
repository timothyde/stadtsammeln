-- Funktionen, die die App aufruft (PostgREST-RPC). Alle security definer,
-- prüfen auth.uid() und schreiben nur, was die Regeln erlauben.

-- Konto --------------------------------------------------------------------------------

-- „Verstanden“ und „Ich bin mindestens 16 Jahre alt“, ohne Geburtsdatum.
create or replace function public.confirm_age()
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '28000';
  end if;
  perform game.ensure_profile(v_uid);
  update game.profile
  set age_confirmed_at = coalesce(age_confirmed_at, now()), consent_at = coalesce(consent_at, now())
  where user_id = v_uid;
  return (select to_jsonb(p) - 'user_id' from game.profile p where p.user_id = v_uid);
end
$$;

-- Pseudonym und Personenrangliste. Ohne Angabe bleibt der Wert, wie er ist.
create or replace function public.set_profile(p_pseudonym text default null, p_ranking_consent boolean default null)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_name text := nullif(btrim(p_pseudonym), '');
begin
  if v_uid is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '28000';
  end if;
  perform game.ensure_profile(v_uid);
  if v_name is not null and char_length(v_name) not between 2 and 24 then
    raise exception 'Das Pseudonym braucht 2 bis 24 Zeichen.' using errcode = 'P0001', hint = 'pseudonym_length';
  end if;
  update game.profile
  set pseudonym = coalesce(v_name, pseudonym),
      ranking_consent = coalesce(p_ranking_consent, ranking_consent)
  where user_id = v_uid;
  return (select to_jsonb(p) - 'user_id' from game.profile p where p.user_id = v_uid);
end
$$;

create or replace function public.is_admin()
returns boolean
language sql stable
security definer
set search_path = game, extensions, pg_temp
as $$ select game.is_admin(auth.uid()) $$;

-- Beitritt ---------------------------------------------------------------------------------

create or replace function game.challenge_json(p_challenge uuid, p_user uuid)
returns jsonb
language sql stable
as $$
  select jsonb_build_object(
    'id', c.id,
    'name', c.name,
    'status', c.status,
    'starts_at', c.starts_at,
    'ends_at', c.ends_at,
    'team', game.team_json(game.current_team(c.id, p_user))
  )
  from game.challenge c where c.id = p_challenge
$$;

-- Einladungscode der Challenge oder Teamcode. Ein Teamcode führt direkt ins Team.
create or replace function public.join_challenge(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_code text := game.normalize_code(p_code);
  v_profile game.profile;
  v_ch game.challenge;
  v_team game.team;
begin
  if v_uid is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '28000';
  end if;
  v_profile := game.ensure_profile(v_uid);
  if v_profile.age_confirmed_at is null then
    raise exception 'Bitte zuerst bestätigen, dass du mindestens 16 Jahre alt bist.'
      using errcode = 'P0001', hint = 'age_not_confirmed';
  end if;
  if char_length(v_code) < 4 then
    raise exception 'Der Code ist zu kurz.' using errcode = 'P0001', hint = 'unknown_code';
  end if;

  select * into v_ch from game.challenge where invite_code = v_code and status <> 'ended';
  if found then
    if game.current_team(v_ch.id, v_uid) is null then
      perform game.join_team_internal(v_uid, game.open_team(v_ch.id), 'member');
    end if;
    return game.challenge_json(v_ch.id, v_uid);
  end if;

  select t.* into v_team
  from game.team t
  join game.challenge c on c.id = t.challenge_id
  where replace(t.code, '-', '') = v_code and not t.is_open and c.status <> 'ended';
  if found then
    perform game.join_team_internal(v_uid, v_team.id, 'member');
    return game.challenge_json(v_team.challenge_id, v_uid);
  end if;

  raise exception 'Diesen Code kennen wir nicht.' using errcode = 'P0001', hint = 'unknown_code';
end
$$;

-- Öffentliche Challenges (Kommune) ohne Code.
create or replace function public.join_public_challenge(p_challenge uuid)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_profile game.profile;
begin
  if v_uid is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '28000';
  end if;
  v_profile := game.ensure_profile(v_uid);
  if v_profile.age_confirmed_at is null then
    raise exception 'Bitte zuerst bestätigen, dass du mindestens 16 Jahre alt bist.'
      using errcode = 'P0001', hint = 'age_not_confirmed';
  end if;
  if not exists (select 1 from game.challenge where id = p_challenge and visibility = 'public' and status <> 'ended') then
    raise exception 'Diese Challenge ist nicht öffentlich.' using errcode = 'P0001', hint = 'not_public';
  end if;
  if game.current_team(p_challenge, v_uid) is null then
    perform game.join_team_internal(v_uid, game.open_team(p_challenge), 'member');
  end if;
  return game.challenge_json(p_challenge, v_uid);
end
$$;

-- Teams ------------------------------------------------------------------------------------

create or replace function public.create_team(p_challenge uuid, p_name text, p_color text)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_name text := btrim(coalesce(p_name, ''));
  v_rules jsonb;
  v_team uuid;
begin
  if v_uid is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '28000';
  end if;
  if game.current_team(p_challenge, v_uid) is null then
    raise exception 'Tritt zuerst der Challenge bei.' using errcode = 'P0001', hint = 'not_member';
  end if;
  select rules into v_rules from game.challenge where id = p_challenge and status <> 'ended';
  if not found then
    raise exception 'Die Challenge ist vorbei.' using errcode = 'P0001', hint = 'challenge_ended';
  end if;
  if char_length(v_name) not between 2 and 40 then
    raise exception 'Der Teamname braucht 2 bis 40 Zeichen.' using errcode = 'P0001', hint = 'team_name_length';
  end if;
  if lower(v_name) like 'offenes team%' then
    raise exception 'Diesen Namen trägt schon das offene Team.' using errcode = 'P0001', hint = 'team_name_taken';
  end if;
  if not exists (select 1 from game.team_color where key = p_color) then
    raise exception 'Diese Farbe gibt es nicht.' using errcode = 'P0001', hint = 'unknown_color';
  end if;
  if exists (select 1 from game.team where challenge_id = p_challenge and lower(name) = lower(v_name)) then
    raise exception 'Diesen Namen hat schon ein Team.' using errcode = 'P0001', hint = 'team_name_taken';
  end if;
  if coalesce((v_rules ->> 'unique_team_colors')::boolean, false) and exists (
    select 1 from game.team t
    where t.challenge_id = p_challenge and t.color = p_color
      and exists (select 1 from game.team_member m where m.team_id = t.id and m.until is null)
  ) then
    raise exception 'Die Farbe hat schon ein anderes Team.' using errcode = 'P0001', hint = 'color_taken';
  end if;

  insert into game.team (challenge_id, name, color, code, created_by)
  values (p_challenge, v_name, p_color, game.team_code(v_name), v_uid)
  returning id into v_team;

  perform game.join_team_internal(v_uid, v_team, 'founder');
  return game.team_json(v_team);
end
$$;

create or replace function public.join_team(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
begin
  return public.join_challenge(p_code);
end
$$;

-- Austreten geht immer, man landet im offenen Team.
create or replace function public.leave_team(p_challenge uuid)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '28000';
  end if;
  if game.current_team(p_challenge, v_uid) is null then
    raise exception 'Du bist dieser Challenge nicht beigetreten.' using errcode = 'P0001', hint = 'not_member';
  end if;
  perform game.join_team_internal(v_uid, game.open_team(p_challenge), 'member');
  return game.challenge_json(p_challenge, v_uid);
end
$$;

-- Runde -------------------------------------------------------------------------------------

create or replace function public.start_round(p_challenge uuid)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_profile game.profile;
  v_ch game.challenge;
  v_team uuid;
  v_round game.round;
begin
  if v_uid is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '28000';
  end if;
  v_profile := game.ensure_profile(v_uid);
  if v_profile.age_confirmed_at is null then
    raise exception 'Bitte zuerst bestätigen, dass du mindestens 16 Jahre alt bist.'
      using errcode = 'P0001', hint = 'age_not_confirmed';
  end if;

  select * into v_ch from game.challenge where id = p_challenge;
  if not found then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
  end if;
  if v_ch.status <> 'running' or now() < v_ch.starts_at or now() >= v_ch.ends_at then
    raise exception 'Die Challenge läuft gerade nicht.' using errcode = 'P0001', hint = 'challenge_not_running';
  end if;

  v_team := game.current_team(p_challenge, v_uid);
  if v_team is null then
    raise exception 'Du bist dieser Challenge noch nicht beigetreten.' using errcode = 'P0001', hint = 'not_member';
  end if;

  select * into v_round from game.round where user_id = v_uid and status = 'running';
  if found then
    if v_round.challenge_id = p_challenge then
      return game.round_json(v_round.id);
    end if;
    raise exception 'In einer anderen Challenge läuft noch eine Runde.' using errcode = 'P0001', hint = 'round_running';
  end if;

  insert into game.round (challenge_id, user_id, team_id)
  values (p_challenge, v_uid, v_team)
  returning * into v_round;

  return game.round_json(v_round.id);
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
  v_h3 text;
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
  v_tile_h3 text;
  v_cur_h3 text;
  v_acc_max real;
  v_sim_ok boolean;
  v_gap double precision;
  v_speed_min double precision;
  v_speed_max double precision;
  v_still_max interval;
  v_buffer interval;
  v_min_tile double precision;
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
  v_day := game.local_day(v_ch.timezone, v_now);
  v_day_start := game.day_start(v_ch.timezone, v_day);
  v_day_end := game.day_start(v_ch.timezone, v_day + 1);
  v_still := v_round.still_since;
  v_active := v_round.last_active_at;

  select greatest(0, (v_rules ->> 'daily_max_seconds')::double precision - coalesce(sum(cm.seconds), 0))
  into v_cap
  from game.collect_minute cm
  where cm.challenge_id = v_ch.id and cm.user_id = v_uid and cm.minute >= v_day_start and cm.minute < v_day_end;

  select tp.server_time as t, tp.location as g, tp.accuracy as acc, tp.simulated as sim, tp.h3 as h3,
         coalesce(tl.playable, false) as playable
  into v_prev
  from game.track_point tp
  left join game.tile tl on tl.challenge_id = v_ch.id and tl.h3 = tp.h3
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

    -- Kachel über den nächsten Mittelpunkt; weiter als 90 m heißt außerhalb des Gebiets.
    v_h3 := null;
    v_playable := false;
    select tl.h3, tl.playable into v_h3, v_playable
    from game.tile tl
    where tl.challenge_id = v_ch.id and st_dwithin(tl.center, v_pt.g, 90)
    order by tl.center <-> v_pt.g
    limit 1;

    insert into game.track_point (round_id, server_time, device_time, location, accuracy, h3, simulated)
    values (p_round, v_pt.t, v_pt.device_t, v_pt.g, v_pt.acc, v_h3, v_pt.sim);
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
        if v_prev.h3 is not null and v_prev.h3 = coalesce(v_h3, '') then
          if v_prev.playable then
            v_add := game.add_collect(v_ch.id, v_uid, v_round.team_id, p_round, v_prev.h3, v_from, v_to, v_cap - v_added);
            v_added := v_added + v_add;
            if v_add > 0 then v_touched := v_touched || v_prev.h3; end if;
          end if;
        else
          -- Wechsel der Kachel: je die Hälfte des Abschnitts.
          v_mid := v_from + (v_to - v_from) / 2;
          if v_prev.h3 is not null and v_prev.playable then
            v_add := game.add_collect(v_ch.id, v_uid, v_round.team_id, p_round, v_prev.h3, v_from, v_mid, v_cap - v_added);
            v_added := v_added + v_add;
            if v_add > 0 then v_touched := v_touched || v_prev.h3; end if;
          end if;
          if v_h3 is not null and v_playable then
            v_add := game.add_collect(v_ch.id, v_uid, v_round.team_id, p_round, v_h3, v_mid, v_to, v_cap - v_added);
            v_added := v_added + v_add;
            if v_add > 0 then v_touched := v_touched || v_h3; end if;
          end if;
        end if;
        v_active := v_to;
      end if;
    end if;

    select v_pt.t as t, v_pt.g as g, v_pt.acc as acc, v_pt.sim as sim, v_h3 as h3, v_playable as playable
    into v_prev;
    v_has_prev := true;
  end loop;

  update game.round
  set collect_seconds = collect_seconds + v_added, still_since = v_still, last_active_at = v_active
  where id = p_round;

  -- Wertung, sobald die Mindestzeit heute erreicht ist.
  if v_ch.status = 'running' and v_now >= v_ch.starts_at and v_now < v_ch.ends_at then
    foreach v_tile_h3 in array coalesce((select array_agg(distinct x) from unnest(v_touched) as x), '{}'::text[]) loop
      select coalesce(sum(cm.seconds), 0) into v_secs
      from game.collect_minute cm
      where cm.challenge_id = v_ch.id and cm.user_id = v_uid and cm.h3 = v_tile_h3
        and cm.minute >= v_day_start and cm.minute < v_day_end;
      if v_secs >= v_min_tile and not exists (
        select 1 from game.score s
        where s.challenge_id = v_ch.id and s.user_id = v_uid and s.h3 = v_tile_h3 and s.day = v_day
      ) then
        v_result := game.score_tile(v_ch.id, v_tile_h3, v_uid, v_round.team_id, p_round, v_now);
        if v_result is not null then
          v_scored := v_scored || jsonb_build_array(v_result);
        end if;
      end if;
    end loop;
  end if;

  if v_has_prev then
    v_cur_h3 := v_prev.h3;
  end if;

  return jsonb_build_object(
    'round', game.round_json(p_round),
    'accepted', v_accepted,
    'tile', case when v_cur_h3 is not null then game.tile_info(v_ch.id, v_uid, v_cur_h3, v_now) end,
    'inside', v_cur_h3 is not null,
    'scored', v_scored,
    'ended', false
  );
end
$$;

create or replace function public.end_round(p_round uuid)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '28000';
  end if;
  if not exists (select 1 from game.round where id = p_round and user_id = v_uid) then
    raise exception 'Runde nicht gefunden.' using errcode = 'P0002';
  end if;
  perform game.close_round(p_round, 'user');
  return game.round_summary(p_round);
end
$$;

-- Sackfoto liegt in bags/<challenge>/<round>.jpg, dazu Menge und Wohin.
-- Erst dann werden die Wertungen der Runde gültig.
create or replace function public.finish_round(p_round uuid, p_bags numeric, p_destination text)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_round game.round;
  v_ch game.challenge;
  v_path text;
  v_before jsonb;
  v_team uuid;
begin
  if v_uid is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '28000';
  end if;
  select * into v_round from game.round where id = p_round and user_id = v_uid for update;
  if not found then
    raise exception 'Runde nicht gefunden.' using errcode = 'P0002';
  end if;
  if v_round.status = 'running' then
    perform game.close_round(p_round, 'user');
    select * into v_round from game.round where id = p_round;
  end if;
  if v_round.status in ('counted', 'void') then
    return game.round_summary(p_round);
  end if;

  select * into v_ch from game.challenge where id = v_round.challenge_id;
  if p_bags is null or p_bags not in (0.5, 1, 2, 3) then
    raise exception 'Wähle die Menge, auch ein halber Sack zählt.' using errcode = 'P0001', hint = 'bags_missing';
  end if;
  if p_destination is null or p_destination not in ('home_bin', 'pickup') then
    raise exception 'Wähle aus, wohin der Sack kommt.' using errcode = 'P0001', hint = 'destination_missing';
  end if;

  v_path := v_round.challenge_id::text || '/' || v_round.id::text || '.jpg';
  if coalesce((v_ch.rules ->> 'photo_required')::boolean, true) and not exists (
    select 1 from storage.objects o where o.bucket_id = 'bags' and o.name = v_path
  ) then
    raise exception 'Das Sackfoto fehlt noch.' using errcode = 'P0001', hint = 'photo_missing';
  end if;

  v_before := game.team_standing(v_round.challenge_id, v_round.team_id);

  update game.round
  set status = 'counted',
      bags = least(p_bags, (v_ch.rules ->> 'bags_max')::numeric),
      destination = p_destination,
      photo_path = v_path,
      finished_at = now()
  where id = p_round;
  update game.score set valid = true where round_id = p_round;

  for v_team in
    select distinct x from unnest(array[v_round.team_id]) as x where x is not null
  loop
    perform game.notify('team:' || v_team::text, 'score', jsonb_build_object('challenge_id', v_round.challenge_id));
  end loop;

  return game.round_summary(p_round) || jsonb_build_object('team_before', v_before);
end
$$;

create or replace function public.round_result(p_round uuid)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
begin
  if not exists (select 1 from game.round where id = p_round and user_id = auth.uid()) then
    raise exception 'Runde nicht gefunden.' using errcode = 'P0002';
  end if;
  return game.round_summary(p_round);
end
$$;

-- Admin ------------------------------------------------------------------------------------

-- Aufgerufen von der Edge Function create_challenge mit dem Token der Person.
-- p: {name, template, overrides, center: {lat, lon}, radius_m, area (GeoJSON),
--     starts_at, ends_at, timezone, visibility, osm_date, osm_fetched_at,
--     tiles: [{h3, lat, lon, name, playable, poi_count}]}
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

  insert into game.tile (challenge_id, h3, center, factor, name, playable, poi_count)
  select v_id,
         x ->> 'h3',
         st_setsrid(st_makepoint((x ->> 'lon')::double precision, (x ->> 'lat')::double precision), 4326)::geography,
         game.location_factor(coalesce((x ->> 'poi_count')::integer, 0), v_rules),
         coalesce(nullif(btrim(x ->> 'name'), ''), 'Kachel'),
         coalesce((x ->> 'playable')::boolean, true),
         coalesce((x ->> 'poi_count')::integer, 0)
  from jsonb_array_elements(p -> 'tiles') as x;

  insert into game.tile_state (challenge_id, h3, pot_base, pot_since, public_pot_base, public_pot_since)
  select v_id, h3, (v_rules ->> 'pot_start')::numeric, v_start, (v_rules ->> 'pot_start')::numeric, v_start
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

-- „Starten“: jetzt oder zu einer Zeit. Die Dauer bleibt, alle Töpfe stehen beim Start.
create or replace function public.admin_start_challenge(p_challenge uuid, p_at timestamptz default null)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_at timestamptz := coalesce(p_at, now());
  v_ch game.challenge;
begin
  if not game.is_admin(auth.uid()) then
    raise exception 'Nur für Admins.' using errcode = '42501';
  end if;
  select * into v_ch from game.challenge where id = p_challenge for update;
  if not found then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
  end if;
  if v_ch.status not in ('draft', 'scheduled') then
    raise exception 'Die Challenge läuft schon oder ist vorbei.' using errcode = 'P0001', hint = 'already_started';
  end if;

  update game.challenge
  set starts_at = v_at,
      ends_at = v_at + (ends_at - starts_at),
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

create or replace function public.admin_end_challenge(p_challenge uuid)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  r record;
begin
  if not game.is_admin(auth.uid()) then
    raise exception 'Nur für Admins.' using errcode = '42501';
  end if;
  update game.challenge set ends_at = least(ends_at, now()), status = 'ended'
  where id = p_challenge and status <> 'ended';
  for r in select id from game.round where challenge_id = p_challenge and status = 'running' loop
    perform game.close_round(r.id, 'challenge_end');
  end loop;
  return (select jsonb_build_object('id', id, 'status', status, 'ends_at', ends_at)
          from game.challenge where id = p_challenge);
end
$$;

-- Entfernt alles, was an einer Challenge hängt. Fotos und Umrisse löscht vorher die
-- Edge Function delete_challenge über die Storage-API (SQL darf das nicht).
create or replace function public.delete_challenge(p_challenge uuid)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_counts jsonb;
begin
  if not game.is_admin(auth.uid()) then
    raise exception 'Nur für Admins.' using errcode = '42501';
  end if;
  if not exists (select 1 from game.challenge where id = p_challenge) then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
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

  delete from game.challenge where id = p_challenge;
  return jsonb_build_object('deleted', p_challenge) || v_counts;
end
$$;

-- Rechte: nur angemeldete Konten (auch anonyme) rufen die Funktionen auf.
revoke execute on all functions in schema game from public, anon, authenticated;
grant execute on function game.handle_new_user() to supabase_auth_admin;

revoke execute on function public.confirm_age() from public, anon;
revoke execute on function public.set_profile(text, boolean) from public, anon;
revoke execute on function public.is_admin() from public, anon;
revoke execute on function public.join_challenge(text) from public, anon;
revoke execute on function public.join_public_challenge(uuid) from public, anon;
revoke execute on function public.create_team(uuid, text, text) from public, anon;
revoke execute on function public.join_team(text) from public, anon;
revoke execute on function public.leave_team(uuid) from public, anon;
revoke execute on function public.start_round(uuid) from public, anon;
revoke execute on function public.send_track(uuid, timestamptz, jsonb) from public, anon;
revoke execute on function public.end_round(uuid) from public, anon;
revoke execute on function public.finish_round(uuid, numeric, text) from public, anon;
revoke execute on function public.round_result(uuid) from public, anon;
revoke execute on function public.admin_create_challenge(jsonb) from public, anon;
revoke execute on function public.admin_start_challenge(uuid, timestamptz) from public, anon;
revoke execute on function public.admin_end_challenge(uuid) from public, anon;
revoke execute on function public.delete_challenge(uuid) from public, anon;

grant execute on function public.confirm_age() to authenticated;
grant execute on function public.set_profile(text, boolean) to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.join_challenge(text) to authenticated;
grant execute on function public.join_public_challenge(uuid) to authenticated;
grant execute on function public.create_team(uuid, text, text) to authenticated;
grant execute on function public.join_team(text) to authenticated;
grant execute on function public.leave_team(uuid) to authenticated;
grant execute on function public.start_round(uuid) to authenticated;
grant execute on function public.send_track(uuid, timestamptz, jsonb) to authenticated;
grant execute on function public.end_round(uuid) to authenticated;
grant execute on function public.finish_round(uuid, numeric, text) to authenticated;
grant execute on function public.round_result(uuid) to authenticated;
grant execute on function public.admin_create_challenge(jsonb) to authenticated;
grant execute on function public.admin_start_challenge(uuid, timestamptz) to authenticated;
grant execute on function public.admin_end_challenge(uuid) to authenticated;
grant execute on function public.delete_challenge(uuid) to authenticated;
