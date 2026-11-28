-- Spielregeln als SQL-Funktionen im Schema game.
--
-- Alle Zahlen kommen aus challenge.rules. Diese Funktionen sind nicht über die API
-- erreichbar; die öffentlichen Funktionen in public rufen sie auf.

-- Hilfen für Zeit und Regeln ---------------------------------------------------

create or replace function game.secs(p_rules jsonb, p_key text)
returns interval
language sql immutable
as $$ select make_interval(secs => (p_rules ->> p_key)::double precision) $$;

-- Kalendertag in der Zeitzone der Challenge.
create or replace function game.local_day(p_tz text, p_at timestamptz)
returns date
language sql stable
as $$ select (p_at at time zone p_tz)::date $$;

create or replace function game.day_start(p_tz text, p_day date)
returns timestamptz
language sql stable
as $$ select (p_day::timestamp) at time zone p_tz $$;

-- Topf zum Zeitpunkt p_at: min(pot_max, Basis + pot_step × (t − seit) / pot_interval).
create or replace function game.pot_at(p_base numeric, p_since timestamptz, p_at timestamptz, p_rules jsonb)
returns numeric
language sql immutable
as $$
  select round(least(
    (p_rules ->> 'pot_max')::numeric,
    p_base + (p_rules ->> 'pot_step')::numeric
      * greatest(0, extract(epoch from (p_at - p_since)))::numeric
      / (p_rules ->> 'pot_interval')::numeric
  ), 2)
$$;

create or replace function game.pot_points(p_pot numeric, p_factor numeric)
returns integer
language sql immutable
as $$ select round(p_pot * p_factor)::integer $$;

-- Tönung der Karte: 0 kaum, 1 gefüllt, 2 fast voll.
create or replace function game.pot_level(p_pot numeric, p_rules jsonb)
returns smallint
language sql immutable
as $$
  select (case
    when p_pot >= (p_rules ->> 'pot_max')::numeric * (p_rules -> 'pot_level_ratios' ->> 1)::numeric then 2
    when p_pot >= (p_rules ->> 'pot_max')::numeric * (p_rules -> 'pot_level_ratios' ->> 0)::numeric then 1
    else 0
  end)::smallint
$$;

-- Verblassen nach der letzten Wertung: kräftig, blass, offen.
create or replace function game.fade_state(p_last timestamptz, p_at timestamptz, p_rules jsonb)
returns text
language sql immutable
as $$
  select case
    when p_last is null then 'open'
    when p_at - p_last < game.secs(p_rules, 'fade_strong') then 'strong'
    when p_at - p_last < game.secs(p_rules, 'fade_open') then 'pale'
    else 'open'
  end
$$;

-- Lagefaktor aus der Zahl der Orte (Haltestellen, Geschäfte, Gastronomie, Schulen, Spiel- und Grillplätze).
create or replace function game.location_factor(p_count integer, p_rules jsonb)
returns numeric
language sql immutable
as $$
  select case
    when p_count >= (p_rules -> 'location_counts' ->> 1)::integer then (p_rules -> 'location_factors' ->> 2)::numeric
    when p_count >= (p_rules -> 'location_counts' ->> 0)::integer then (p_rules -> 'location_factors' ->> 1)::numeric
    else (p_rules -> 'location_factors' ->> 0)::numeric
  end
$$;

-- Codes und Namen ----------------------------------------------------------------

-- Ohne leicht verwechselbare Zeichen (0/O, 1/I).
create or replace function game.random_code(p_len integer)
returns text
language sql volatile
as $$
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::integer, 1), '')
  from generate_series(1, p_len)
$$;

create or replace function game.normalize_code(p_code text)
returns text
language sql immutable
as $$ select upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g')) $$;

-- Teamcode wie „LTE-4821“: drei Buchstaben aus dem Namen und vier Ziffern.
create or replace function game.team_code(p_name text)
returns text
language plpgsql volatile
as $$
declare
  v_prefix text;
  v_code text;
begin
  v_prefix := left(regexp_replace(upper(translate(p_name, 'äöüÄÖÜß', 'aouAOUs')), '[^A-Z]', '', 'g'), 3);
  if char_length(v_prefix) < 2 then
    v_prefix := 'TEAM';
  end if;
  loop
    v_code := v_prefix || '-' || lpad(floor(random() * 10000)::integer::text, 4, '0');
    exit when not exists (select 1 from game.team where code = v_code);
  end loop;
  return v_code;
end
$$;

create or replace function game.random_pseudonym()
returns text
language sql volatile
as $$
  select (array['Krähe', 'Elster', 'Igel', 'Fuchs', 'Dachs', 'Amsel', 'Specht', 'Eule', 'Biber', 'Otter',
                'Meise', 'Luchs', 'Marder', 'Falke', 'Kauz', 'Star', 'Fink', 'Reiher', 'Lerche', 'Wiesel'])
           [1 + floor(random() * 20)::integer]
         || (10 + floor(random() * 90)::integer)::text
$$;

-- Profile und Teams -------------------------------------------------------------

create or replace function game.ensure_profile(p_user uuid)
returns game.profile
language plpgsql
as $$
declare
  v game.profile;
begin
  insert into game.profile (user_id, pseudonym)
  values (p_user, game.random_pseudonym())
  on conflict (user_id) do nothing;
  select * into v from game.profile where user_id = p_user;
  return v;
end
$$;

-- security definer, weil Sichten sie mit den Rechten der lesenden Person aufrufen.
create or replace function game.is_admin(p_user uuid)
returns boolean
language sql stable
security definer
set search_path = game, pg_temp
as $$ select exists (select 1 from game.profile where user_id = p_user and role = 'admin') $$;

create or replace function game.open_team(p_challenge uuid)
returns uuid
language sql stable
as $$ select id from game.team where challenge_id = p_challenge and is_open $$;

create or replace function game.current_team(p_challenge uuid, p_user uuid)
returns uuid
language sql stable
as $$
  select team_id from game.team_member
  where challenge_id = p_challenge and user_id = p_user and until is null
$$;

-- Neues Konto: Profil mit zufälligem Pseudonym.
create or replace function game.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = game, pg_temp
as $$
begin
  insert into game.profile (user_id, pseudonym)
  values (new.id, game.random_pseudonym())
  on conflict (user_id) do nothing;
  return new;
end
$$;

create trigger on_auth_user_created
after insert on auth.users
for each row execute function game.handle_new_user();

grant usage on schema game to supabase_auth_admin;
grant execute on function game.handle_new_user() to supabase_auth_admin;

-- Neue Challenge: das offene Team für alle ohne Team.
create or replace function game.handle_new_challenge()
returns trigger
language plpgsql
as $$
begin
  insert into game.team (challenge_id, name, color, code, is_open)
  values (new.id, 'Offenes Team', null, game.team_code('Offen'), true);
  return new;
end
$$;

create trigger on_challenge_created
after insert on game.challenge
for each row execute function game.handle_new_challenge();

-- Beitritt oder Wechsel. Ein Team je Person und Challenge, Wechsel nach team_changes_max.
create or replace function game.join_team_internal(p_user uuid, p_team uuid, p_role text default 'member')
returns void
language plpgsql
as $$
declare
  v_team game.team;
  v_rules jsonb;
  v_current game.team_member;
  v_teams integer;
begin
  select * into v_team from game.team where id = p_team;
  if not found then
    raise exception 'Team nicht gefunden.' using errcode = 'P0002';
  end if;
  select rules into v_rules from game.challenge where id = v_team.challenge_id;

  select * into v_current from game.team_member
  where challenge_id = v_team.challenge_id and user_id = p_user and until is null
  for update;

  if v_current.id is not null and v_current.team_id = p_team then
    return;
  end if;

  if exists (select 1 from game.round where user_id = p_user and challenge_id = v_team.challenge_id and status = 'running') then
    raise exception 'Während einer Runde kannst du das Team nicht wechseln.' using errcode = 'P0001', hint = 'round_running';
  end if;

  if not v_team.is_open then
    select count(*) into v_teams
    from game.team_member tm
    join game.team t on t.id = tm.team_id
    where tm.challenge_id = v_team.challenge_id and tm.user_id = p_user and not t.is_open;
    if v_teams > (v_rules ->> 'team_changes_max')::integer then
      raise exception 'Du hast in dieser Challenge schon so oft das Team gewechselt, wie es geht.'
        using errcode = 'P0001', hint = 'team_changes_used';
    end if;
  end if;

  if v_current.id is not null then
    update game.team_member set until = now() where id = v_current.id;
  end if;

  insert into game.team_member (team_id, challenge_id, user_id, role)
  values (p_team, v_team.challenge_id, p_user, p_role);
end
$$;

create or replace function game.team_json(p_team uuid)
returns jsonb
language sql stable
as $$
  select jsonb_build_object(
    'id', t.id,
    'challenge_id', t.challenge_id,
    'name', t.name,
    'is_open', t.is_open,
    'color_key', t.color,
    'color', tc.strong,
    'color_pale', tc.pale,
    'code', case when t.is_open then null else t.code end
  )
  from game.team t
  left join game.team_color tc on tc.key = t.color
  where t.id = p_team
$$;

-- Punkte und Platz aller Teams einer Challenge. Das offene Team steht außer Konkurrenz.
-- security definer, weil Sichten sie mit den Rechten der lesenden Person aufrufen.
create or replace function game.team_ranking(p_challenge uuid)
returns table (team_id uuid, points bigint, members bigint, rank bigint)
language sql stable
security definer
set search_path = game, pg_temp
as $$
  with pts as (
    select t.id, t.is_open, coalesce(sum(s.points) filter (where s.valid), 0)::bigint as points
    from game.team t
    left join game.score s on s.team_id = t.id
    where t.challenge_id = p_challenge
    group by t.id, t.is_open
  ),
  mem as (
    select tm.team_id, count(*)::bigint as n
    from game.team_member tm
    where tm.challenge_id = p_challenge and tm.until is null
    group by tm.team_id
  )
  select p.id,
         p.points,
         coalesce(m.n, 0),
         case when p.is_open then null else rank() over (partition by p.is_open order by p.points desc) end
  from pts p
  left join mem m on m.team_id = p.id
$$;

create or replace function game.team_standing(p_challenge uuid, p_team uuid)
returns jsonb
language sql stable
as $$
  with r as (
    select * from game.team_ranking(p_challenge)
  ),
  lead as (
    select r.team_id, r.points from r where r.rank = 1 order by r.points desc limit 1
  ),
  mine as (
    select * from r where r.team_id = p_team
  )
  select jsonb_build_object(
    'id', t.id,
    'name', t.name,
    'is_open', t.is_open,
    'color', tc.strong,
    'color_pale', tc.pale,
    'points', coalesce(mine.points, 0),
    'rank', mine.rank,
    'teams', (select count(*) from r where r.rank is not null and (r.members > 0 or r.points > 0)),
    'first_name', (select tt.name from lead join game.team tt on tt.id = lead.team_id),
    'first_points', (select lead.points from lead),
    'gap_to_first', case when mine.rank is not null then (select lead.points from lead) - mine.points end
  )
  from game.team t
  left join game.team_color tc on tc.key = t.color
  left join mine on true
  where t.id = p_team
$$;

-- Realtime ------------------------------------------------------------------------

-- Broadcast auf einen privaten Kanal. Realtime darf keine Wertung verhindern.
create or replace function game.notify(p_topic text, p_event text, p_payload jsonb)
returns void
language plpgsql
as $$
begin
  perform realtime.send(p_payload, p_event, p_topic, true);
exception when others then
  raise warning 'Realtime-Nachricht an % nicht gesendet: %', p_topic, sqlerrm;
end
$$;

-- Kacheln: Teamfarbe, Wertung, Freigabe ---------------------------------------------

-- Teamfarbe: das selbst angelegte Team mit den meisten verschiedenen Minuten im
-- Fenster team_window. Ohne solches Team ist die Kachel „gepflegt“ (offenes Team).
create or replace function game.update_owner(p_challenge uuid, p_h3 text, p_at timestamptz, p_scorer_team uuid)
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
  join game.tile_state s on s.challenge_id = c.id and s.h3 = p_h3
  where c.id = p_challenge;

  select array_agg(m.team_id order by m.n desc, coalesce(m.team_id = v_current, false) desc,
                   coalesce(m.team_id = p_scorer_team, false) desc, m.team_id),
         array_agg(m.n order by m.n desc, coalesce(m.team_id = v_current, false) desc,
                   coalesce(m.team_id = p_scorer_team, false) desc, m.team_id)
  into v_teams, v_counts
  from (
    select cm.team_id, count(distinct cm.minute)::integer as n
    from game.collect_minute cm
    join game.team t on t.id = cm.team_id and not t.is_open
    where cm.challenge_id = p_challenge
      and cm.h3 = p_h3
      and cm.minute > p_at - game.secs(v_rules, 'team_window')
      and cm.minute <= p_at
    group by cm.team_id
  ) m;

  if v_teams is null then
    v_owner := game.open_team(p_challenge);
  else
    v_owner := v_teams[1];
    v_contested := coalesce(array_length(v_counts, 1), 0) > 1
      and v_counts[2] >= v_counts[1] * (v_rules ->> 'contested_ratio')::numeric;
  end if;

  update game.tile_state
  set team_id = v_owner, contested = v_contested, updated_at = now()
  where challenge_id = p_challenge and h3 = p_h3;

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
    select s.challenge_id, s.h3, array_agg(s.id) as ids, max(s.scored_at) as scored_at,
           (array_agg(s.team_after order by s.scored_at desc))[1] as team_after,
           (c.rules ->> 'pot_after_score')::numeric as pot_after
    from game.score s
    join game.challenge c on c.id = s.challenge_id
    join game.round rd on rd.id = s.round_id
    where not s.released
      and (p_challenge is null or s.challenge_id = p_challenge)
      and s.scored_at + game.secs(c.rules, 'foreign_delay') <= now()
      and (not coalesce((c.rules ->> 'foreign_after_round_end')::boolean, true) or rd.status <> 'running')
    group by s.challenge_id, s.h3, c.rules
  loop
    update game.tile_state
    set public_last_scored_at = r.scored_at,
        public_team_id = r.team_after,
        public_pot_base = r.pot_after,
        public_pot_since = r.scored_at,
        updated_at = now()
    where challenge_id = r.challenge_id and h3 = r.h3
      and (public_last_scored_at is null or public_last_scored_at < r.scored_at);

    update game.score set released = true where id = any (r.ids);
    perform game.notify('challenge:' || r.challenge_id::text, 'tile',
                        jsonb_build_object('challenge_id', r.challenge_id, 'h3', r.h3));
    v_count := v_count + 1;
  end loop;
  return v_count;
end
$$;

-- Wertung: Grundwert plus Topf mal Lagefaktor, danach ist der Topf leer.
create or replace function game.score_tile(p_challenge uuid, p_h3 text, p_user uuid, p_team uuid, p_round uuid, p_at timestamptz)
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
  select * into v_tile from game.tile where challenge_id = p_challenge and h3 = p_h3;
  select * into v_state from game.tile_state where challenge_id = p_challenge and h3 = p_h3 for update;

  v_pot := game.pot_at(v_state.pot_base, v_state.pot_since, p_at, v_ch.rules);
  v_base := (v_ch.rules ->> 'base_points')::integer;
  v_points := v_base + game.pot_points(v_pot, v_tile.factor);

  insert into game.score (challenge_id, h3, user_id, team_id, round_id, day, scored_at,
                          base_points, pot, factor, points, valid)
  values (p_challenge, p_h3, p_user, p_team, p_round, game.local_day(v_ch.timezone, p_at), p_at,
          v_base, v_pot, v_tile.factor, v_points,
          not coalesce((v_ch.rules ->> 'photo_required')::boolean, true))
  on conflict (challenge_id, user_id, h3, day) do nothing
  returning id into v_score;

  if v_score is null then
    return null;
  end if;

  update game.tile_state
  set pot_base = (v_ch.rules ->> 'pot_after_score')::numeric,
      pot_since = p_at,
      last_scored_at = p_at,
      updated_at = now()
  where challenge_id = p_challenge and h3 = p_h3;

  v_owner := game.update_owner(p_challenge, p_h3, p_at, p_team);
  update game.score set team_after = v_owner where id = v_score;

  -- Teamkarte live: neues und altes Team, dazu das Team der Person.
  for v_team in
    select distinct x from unnest(array[v_owner, v_state.team_id, p_team]) as x where x is not null
  loop
    perform game.notify('team:' || v_team::text, 'tile',
                        jsonb_build_object('challenge_id', p_challenge, 'h3', p_h3));
  end loop;

  if (v_ch.rules ->> 'foreign_delay')::integer = 0
     and not coalesce((v_ch.rules ->> 'foreign_after_round_end')::boolean, true) then
    perform game.release_due(p_challenge);
  end if;

  return jsonb_build_object(
    'h3', p_h3,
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
create or replace function game.recompute_tile(p_challenge uuid, p_h3 text)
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
  select team_id into v_old from game.tile_state where challenge_id = p_challenge and h3 = p_h3 for update;

  select s.scored_at, s.team_id into v_last
  from game.score s where s.challenge_id = p_challenge and s.h3 = p_h3
  order by s.scored_at desc limit 1;

  if v_last.scored_at is null then
    update game.tile_state
    set pot_base = (v_ch.rules ->> 'pot_start')::numeric, pot_since = v_ch.starts_at,
        last_scored_at = null, team_id = null, contested = false, updated_at = now()
    where challenge_id = p_challenge and h3 = p_h3;
    v_owner := null;
  else
    update game.tile_state
    set pot_base = (v_ch.rules ->> 'pot_after_score')::numeric, pot_since = v_last.scored_at,
        last_scored_at = v_last.scored_at, updated_at = now()
    where challenge_id = p_challenge and h3 = p_h3;
    v_owner := game.update_owner(p_challenge, p_h3, v_last.scored_at, v_last.team_id);
  end if;

  select s.scored_at, s.team_after into v_pub
  from game.score s where s.challenge_id = p_challenge and s.h3 = p_h3 and s.released
  order by s.scored_at desc limit 1;

  update game.tile_state
  set public_last_scored_at = v_pub.scored_at,
      public_team_id = v_pub.team_after,
      public_pot_base = case when v_pub.scored_at is null then (v_ch.rules ->> 'pot_start')::numeric
                             else (v_ch.rules ->> 'pot_after_score')::numeric end,
      public_pot_since = coalesce(v_pub.scored_at, v_ch.starts_at)
  where challenge_id = p_challenge and h3 = p_h3;

  for v_owner in
    select distinct x from unnest(array[v_owner, v_old]) as x where x is not null
  loop
    perform game.notify('team:' || v_owner::text, 'tile',
                        jsonb_build_object('challenge_id', p_challenge, 'h3', p_h3));
  end loop;
  perform game.notify('challenge:' || p_challenge::text, 'tile',
                      jsonb_build_object('challenge_id', p_challenge, 'h3', p_h3));
end
$$;

-- Sammelzeit: verteilt einen Abschnitt auf Minuten, höchstens p_cap Sekunden.
create or replace function game.add_collect(p_challenge uuid, p_user uuid, p_team uuid, p_round uuid,
                                            p_h3 text, p_from timestamptz, p_to timestamptz,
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
      insert into game.collect_minute (challenge_id, user_id, h3, minute, team_id, round_id, seconds)
      values (p_challenge, p_user, p_h3, v_minute, p_team, p_round, least(60, v_s))
      on conflict (challenge_id, user_id, h3, minute) do update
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

-- Runden ------------------------------------------------------------------------------

-- Runde fällt weg: Wertungen und Sammelminuten löschen, Kacheln neu rechnen.
create or replace function game.void_round(p_round uuid, p_reason text)
returns void
language plpgsql
as $$
declare
  v_round game.round;
  v_tiles text[];
  v_h3 text;
begin
  select * into v_round from game.round where id = p_round for update;
  select array_agg(distinct h3) into v_tiles from game.score where round_id = p_round;

  delete from game.score where round_id = p_round;
  delete from game.collect_minute where round_id = p_round;
  update game.round
  set status = 'void', void_reason = p_reason, ended_at = coalesce(ended_at, now()), still_since = null
  where id = p_round;

  if v_tiles is not null then
    foreach v_h3 in array v_tiles loop
      perform game.recompute_tile(v_round.challenge_id, v_h3);
    end loop;
  end if;
end
$$;

-- Runde beenden: zu kurz zählt nicht, sonst wartet sie aufs Sackfoto.
create or replace function game.close_round(p_round uuid, p_reason text)
returns void
language plpgsql
as $$
declare
  v_round game.round;
  v_rules jsonb;
begin
  select * into v_round from game.round where id = p_round for update;
  if v_round.status <> 'running' then
    return;
  end if;
  select rules into v_rules from game.challenge where id = v_round.challenge_id;

  update game.round set ended_at = now(), end_reason = p_reason, still_since = null where id = p_round;

  if v_round.collect_seconds < (v_rules ->> 'round_min')::real then
    perform game.void_round(p_round, 'too_short');
  elsif coalesce((v_rules ->> 'photo_required')::boolean, true) then
    update game.round set status = 'awaiting_photo' where id = p_round;
  else
    update game.round set status = 'counted', finished_at = now() where id = p_round;
    update game.score set valid = true where round_id = p_round;
  end if;

  if coalesce((v_rules ->> 'foreign_after_round_end')::boolean, true) then
    perform game.release_due(v_round.challenge_id);
  end if;
end
$$;

create or replace function game.round_json(p_round uuid)
returns jsonb
language sql stable
as $$
  select jsonb_build_object(
    'id', r.id,
    'challenge_id', r.challenge_id,
    'status', r.status,
    'started_at', r.started_at,
    'ended_at', r.ended_at,
    'end_reason', r.end_reason,
    'void_reason', r.void_reason,
    'collect_seconds', round(r.collect_seconds)::integer,
    'points', coalesce((select sum(s.points) from game.score s where s.round_id = r.id), 0),
    'tiles_scored', (select count(*) from game.score s where s.round_id = r.id),
    'bags', r.bags,
    'destination', r.destination,
    'photo_path', r.challenge_id::text || '/' || r.id::text || '.jpg',
    'round_min', (c.rules ->> 'round_min')::integer,
    'min_tile_seconds', (c.rules ->> 'min_tile_seconds')::integer,
    'send_interval_seconds', (c.rules ->> 'send_interval_seconds')::integer,
    'track_buffer_seconds', (c.rules ->> 'track_buffer_seconds')::integer,
    'photo_required', (c.rules ->> 'photo_required')::boolean,
    'bags_max', (c.rules ->> 'bags_max')::numeric,
    'bags_hint_min', (c.rules ->> 'bags_hint_min')::numeric
  )
  from game.round r
  join game.challenge c on c.id = r.challenge_id
  where r.id = p_round
$$;

-- Was die App über eine Kachel zeigt: Name, Minuten heute, Topf, Wert jetzt.
create or replace function game.tile_info(p_challenge uuid, p_user uuid, p_h3 text, p_at timestamptz)
returns jsonb
language sql stable
as $$
  with d as (
    select c.*, game.local_day(c.timezone, p_at) as today
    from game.challenge c where c.id = p_challenge
  )
  select jsonb_build_object(
    'h3', t.h3,
    'name', t.name,
    'factor', t.factor,
    'playable', t.playable,
    'state', game.fade_state(st.last_scored_at, p_at, d.rules),
    'seconds_today', round(coalesce((
      select sum(cm.seconds) from game.collect_minute cm
      where cm.challenge_id = t.challenge_id and cm.user_id = p_user and cm.h3 = t.h3
        and cm.minute >= game.day_start(d.timezone, d.today)
        and cm.minute < game.day_start(d.timezone, d.today + 1)
    ), 0))::integer,
    'min_seconds', (d.rules ->> 'min_tile_seconds')::integer,
    'points_today', (
      select s.points from game.score s
      where s.challenge_id = t.challenge_id and s.user_id = p_user and s.h3 = t.h3 and s.day = d.today
    ),
    'pot', game.pot_at(st.pot_base, st.pot_since, p_at, d.rules),
    'value_now', (d.rules ->> 'base_points')::integer
                 + game.pot_points(game.pot_at(st.pot_base, st.pot_since, p_at, d.rules), t.factor)
  )
  from game.tile t
  join d on d.id = t.challenge_id
  join game.tile_state st on st.challenge_id = t.challenge_id and st.h3 = t.h3
  where t.challenge_id = p_challenge and t.h3 = p_h3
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
        'h3', s.h3, 'name', t.name, 'base', s.base_points, 'pot', s.pot, 'factor', s.factor,
        'pot_points', s.points - s.base_points, 'points', s.points, 'valid', s.valid, 'scored_at', s.scored_at
      ) order by s.scored_at)
      from game.score s
      join game.tile t on t.challenge_id = s.challenge_id and t.h3 = s.h3
      where s.round_id = p_round
    ), '[]'::jsonb),
    'partial', coalesce((
      select jsonb_agg(jsonb_build_object(
        'h3', p.h3, 'name', p.name, 'seconds_today', p.secs,
        'min_seconds', (v_ch.rules ->> 'min_tile_seconds')::integer
      ) order by p.secs desc)
      from (
        select t.h3, t.name, round(sum(cm.seconds))::integer as secs
        from (select distinct h3 from game.collect_minute where round_id = p_round) touched
        join game.tile t on t.challenge_id = v_round.challenge_id and t.h3 = touched.h3
        join game.collect_minute cm
          on cm.challenge_id = v_round.challenge_id and cm.user_id = v_round.user_id and cm.h3 = t.h3
         and cm.minute >= game.day_start(v_ch.timezone, v_day)
         and cm.minute < game.day_start(v_ch.timezone, v_day + 1)
        where not exists (
          select 1 from game.score s
          where s.challenge_id = v_round.challenge_id and s.user_id = v_round.user_id
            and s.h3 = t.h3 and s.day = v_day
        )
        group by t.h3, t.name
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

-- Minütlicher Job ------------------------------------------------------------------------

create or replace function game.tick()
returns void
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  r record;
begin
  update game.challenge set status = 'running' where status = 'scheduled' and starts_at <= now();

  -- Runden nach Stillstand, Höchstdauer oder Ende der Challenge beenden.
  for r in
    select rd.id,
           case when now() >= c.ends_at or c.status = 'ended' then 'challenge_end'
                when now() - rd.started_at > game.secs(c.rules, 'round_max') then 'max'
                else 'idle' end as reason
    from game.round rd
    join game.challenge c on c.id = rd.challenge_id
    where rd.status = 'running'
      and (now() >= c.ends_at
           or c.status = 'ended'
           or now() - rd.started_at > game.secs(c.rules, 'round_max')
           or now() - coalesce(rd.last_active_at, rd.started_at) > game.secs(c.rules, 'idle_end'))
  loop
    begin
      perform game.close_round(r.id, r.reason);
    exception when others then
      raise warning 'Runde % ließ sich nicht beenden: %', r.id, sqlerrm;
    end;
  end loop;

  update game.challenge set status = 'ended' where status in ('running', 'scheduled') and ends_at <= now();

  perform game.release_due(null);

  -- Ohne Sackfoto bis Mitternacht zählt die Runde nicht.
  for r in
    select rd.id
    from game.round rd
    join game.challenge c on c.id = rd.challenge_id
    where rd.status = 'awaiting_photo'
      and game.local_day(c.timezone, rd.ended_at) < game.local_day(c.timezone, now())
  loop
    begin
      perform game.void_round(r.id, 'no_photo');
    exception when others then
      raise warning 'Runde % ließ sich nicht verwerfen: %', r.id, sqlerrm;
    end;
  end loop;

  -- Ab Mitternacht stehen die Punkte fest.
  update game.score s
  set final = true
  from game.challenge c
  where c.id = s.challenge_id and not s.final and s.valid
    and s.day < game.local_day(c.timezone, now());

  -- Strecken nach 7 Tagen löschen (Fristen im Gamification-Konzept, Abschnitt 4).
  delete from game.track_point where received_at < now() - interval '7 days';
end
$$;
