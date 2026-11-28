-- Erststart ohne Code: Challenge zu einem Punkt oder Namen finden, Code vorab prüfen,
-- Namensvorschlag, Kommune an der Challenge. Rein ergänzend: nichts wird umbenannt
-- oder entfernt, was die App auf main nutzt.
--
-- Datenschutz: Punkt und Suchtext werden nirgends gespeichert, keine Tabelle, kein Log.
-- Die App ruft die Funktionen per POST mit den Werten im Body auf, nie in der URL, und
-- rundet den Punkt vorher auf zwei Nachkommastellen (rund 1 km). Die Funktionen runden
-- noch einmal selbst. Aufrufbar schon ohne Konto (Rolle anon), damit niemand ein Konto
-- bekommt, nur um nachzusehen.

-- Kommune an der Challenge, für Anzeige und Ortssuche. Ein Gemeindeschlüssel kommt erst
-- mit einer Quelle für Postleitzahl und Ort (technik.md, „Offen“).
alter table game.challenge add column if not exists municipality text
  check (municipality is null or char_length(municipality) between 2 and 80);

-- Suchtext ohne Groß- und Kleinschreibung und ohne Umlaute.
create or replace function game.search_text(p text)
returns text
language sql immutable
as $$
  select btrim(regexp_replace(
    replace(replace(replace(replace(lower(coalesce(p, '')), 'ä', 'a'), 'ö', 'o'), 'ü', 'u'), 'ß', 'ss'),
    '\s+', ' ', 'g'))
$$;

-- Was der Erststart über eine Challenge zeigt: Name, Kommune, Zeitraum, Teilnehmende,
-- Teams, Anteil gesäubert und die Regeln für „So zählt es hier“. Keine Kacheln, keine Orte.
create or replace function game.challenge_card(p_challenge uuid)
returns jsonb
language sql stable
as $$
  select jsonb_build_object(
    'id', c.id,
    'name', c.name,
    'municipality', c.municipality,
    'status', c.status,
    'visibility', c.visibility,
    'starts_at', c.starts_at,
    'ends_at', c.ends_at,
    'timezone', c.timezone,
    'radius_m', c.radius_m,
    'members', (select count(*) from game.team_member m where m.challenge_id = c.id and m.until is null),
    'teams', (select count(*) from game.team t
              where t.challenge_id = c.id and not t.is_open
                and exists (select 1 from game.team_member m where m.team_id = t.id and m.until is null)),
    'playable_tiles', tiles.playable,
    'cared_tiles', tiles.cared,
    'cared_percent', case when tiles.playable > 0 then round(100.0 * tiles.cared / tiles.playable, 1) else 0 end,
    'rules', (select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb)
              from jsonb_each(c.rules) e
              where e.key in ('min_tile_seconds', 'pot_start', 'pot_step', 'pot_interval', 'pot_max',
                              'fade_strong', 'fade_open', 'team_changes_max', 'public_team_min',
                              'duration_seconds', 'visibility', 'tile_edge_m'))
  )
  from game.challenge c
  cross join lateral (
    select count(*) filter (where x.playable) as playable,
           count(*) filter (where x.playable and game.fade_state(s.public_last_scored_at, now(), c.rules) <> 'open') as cared
    from game.tile x
    join game.tile_state s on s.challenge_id = x.challenge_id and s.tile_key = x.tile_key
    where x.challenge_id = c.id
  ) tiles
  where c.id = p_challenge
$$;

-- Öffentliche Challenges, die laufen oder geplant sind und deren Gebiet den Punkt enthält,
-- mit einem Puffer von 1 km für Ränder und unbebaute Lücken. Private Challenges nie.
create or replace function public.find_challenges(p_lat double precision, p_lon double precision)
returns jsonb
language plpgsql stable
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_point geography;
begin
  if p_lat is null or p_lon is null or p_lat not between -90 and 90 or p_lon not between -180 and 180 then
    raise exception 'Ungültiger Standort.' using errcode = 'P0001', hint = 'invalid_point';
  end if;
  v_point := st_setsrid(st_makepoint(round(p_lon::numeric, 2)::double precision,
                                     round(p_lat::numeric, 2)::double precision), 4326)::geography;
  return coalesce((
    select jsonb_agg(game.challenge_card(x.id) order by x.dist, x.starts_at)
    from (
      select c.id, c.starts_at, st_distance(c.area, v_point) as dist
      from game.challenge c
      where c.visibility = 'public'
        and c.status in ('scheduled', 'running')
        and st_dwithin(c.area, v_point, 1000)
      order by dist, c.starts_at
      limit 10
    ) x
  ), '[]'::jsonb);
end
$$;

-- Ortssuche, solange es keine Quelle für Postleitzahl und Ort gibt: sucht nur in den Namen
-- öffentlicher Challenges und ihrer Kommunen. Eine reine Postleitzahl findet deshalb nichts.
create or replace function public.search_challenges(p_query text)
returns jsonb
language plpgsql stable
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_q text := game.search_text(left(p_query, 80));
begin
  if char_length(v_q) < 2 or v_q ~ '^[0-9 ]+$' then
    return '[]'::jsonb;
  end if;
  return coalesce((
    select jsonb_agg(game.challenge_card(x.id) order by x.prio, x.name)
    from (
      select c.id, c.name,
             case when game.search_text(c.municipality) like v_q || '%' then 0
                  when game.search_text(c.name) like v_q || '%' then 1
                  else 2 end as prio
      from game.challenge c
      where c.visibility = 'public'
        and c.status in ('scheduled', 'running')
        and (position(v_q in game.search_text(c.name)) > 0
             or position(v_q in game.search_text(c.municipality)) > 0)
      order by prio, c.name
      limit 8
    ) x
  ), '[]'::jsonb);
end
$$;

-- Einladungscode oder Teamcode vorab prüfen, ohne beizutreten, damit die App vor
-- „Mitmachen“ zeigt, wofür der Code gilt. Beitreten bleibt join_challenge.
create or replace function public.challenge_by_code(p_code text)
returns jsonb
language plpgsql stable
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_code text := game.normalize_code(p_code);
  v_ch uuid;
  v_team game.team;
begin
  if char_length(v_code) < 4 then
    raise exception 'Der Code ist zu kurz.' using errcode = 'P0001', hint = 'unknown_code';
  end if;

  select id into v_ch from game.challenge where invite_code = v_code and status <> 'ended';
  if found then
    return jsonb_build_object('challenge', game.challenge_card(v_ch), 'team', null);
  end if;

  select t.* into v_team
  from game.team t
  join game.challenge c on c.id = t.challenge_id
  where replace(t.code, '-', '') = v_code and not t.is_open and c.status <> 'ended';
  if found then
    return jsonb_build_object(
      'challenge', game.challenge_card(v_team.challenge_id),
      'team', (select jsonb_build_object(
                        'id', v_team.id,
                        'name', v_team.name,
                        'color', tc.strong,
                        'color_pale', tc.pale,
                        'members', (select count(*) from game.team_member m where m.team_id = v_team.id and m.until is null))
               from game.team_color tc where tc.key = v_team.color));
  end if;

  raise exception 'Diesen Code kennen wir nicht.' using errcode = 'P0001', hint = 'unknown_code';
end
$$;

-- Vorschlag für den Namen im Spiel, aus derselben Liste wie beim Anlegen des Profils.
create or replace function public.suggest_pseudonym()
returns text
language sql volatile
security definer
set search_path = game, extensions, pg_temp
as $$ select game.random_pseudonym() $$;

-- Kommune einer Challenge setzen, nur für Admins.
create or replace function public.admin_set_municipality(p_challenge uuid, p_municipality text)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_name text := nullif(btrim(p_municipality), '');
begin
  if not game.is_admin(auth.uid()) then
    raise exception 'Nur für Admins.' using errcode = '42501';
  end if;
  if v_name is not null and char_length(v_name) not between 2 and 80 then
    raise exception 'Der Name der Kommune braucht 2 bis 80 Zeichen.' using errcode = 'P0001', hint = 'municipality_length';
  end if;
  update game.challenge set municipality = v_name where id = p_challenge;
  if not found then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
  end if;
  return game.challenge_card(p_challenge);
end
$$;

-- Eigene Challenges mit der Kommune. Gleiche Spalten wie bisher, die neue steht am Ende.
create or replace view public.my_challenges with (security_barrier = true) as
select c.id,
       c.name,
       c.template,
       c.status,
       c.starts_at,
       c.ends_at,
       c.timezone,
       c.visibility,
       c.invite_code,
       extensions.st_y(c.center::extensions.geometry) as lat,
       extensions.st_x(c.center::extensions.geometry) as lon,
       c.radius_m,
       c.rules,
       c.created_by = auth.uid() as is_creator,
       tm.team_id,
       t.name as team_name,
       t.is_open as team_is_open,
       t.color as team_color_key,
       tc.strong as team_color,
       tc.pale as team_color_pale,
       case when t.is_open then null else t.code end as team_code,
       tm.role as team_role,
       tm.since as joined_at,
       (select count(*) from game.tile x where x.challenge_id = c.id and x.playable) as playable_tiles,
       c.municipality
from game.team_member tm
join game.challenge c on c.id = tm.challenge_id
join game.team t on t.id = tm.team_id
left join game.team_color tc on tc.key = t.color
where tm.user_id = auth.uid() and tm.until is null;

revoke all on function public.find_challenges(double precision, double precision) from public;
revoke all on function public.search_challenges(text) from public;
revoke all on function public.challenge_by_code(text) from public;
revoke all on function public.suggest_pseudonym() from public;
revoke all on function public.admin_set_municipality(uuid, text) from public;

grant execute on function public.find_challenges(double precision, double precision) to anon, authenticated;
grant execute on function public.search_challenges(text) to anon, authenticated;
grant execute on function public.challenge_by_code(text) to anon, authenticated;
grant execute on function public.suggest_pseudonym() to authenticated;
grant execute on function public.admin_set_municipality(uuid, text) to authenticated;
