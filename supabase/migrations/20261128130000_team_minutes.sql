-- Teamminuten: eine Personenminute zählt nur für eine Kachel.
--
-- Bisher war eine Teamminute „eine Minute mit Sammelzeit in der Kachel“, egal wie wenige Sekunden.
-- Springen die GPS-Punkte an einer Kachelgrenze hin und her, erzeugte eine einzelne Person in
-- derselben Minute volle Teamminuten in zwei Kacheln, an einer Ecke in drei. Das verfälschte
-- Teamfarbe und „umkämpft“.
--
-- Neu: Jede Personenminute (Person, Minute) zählt nur für die Kachel, in der die Person in dieser
-- Minute die meisten Sekunden gesammelt hat. Bei Gleichstand (Unterschiede unter einer Zehntelsekunde
-- gelten als gleich, die Sekunden sind real) gewinnt der kleinere Kachelschlüssel, nach Zeichen
-- sortiert (collate "C"), damit Cloud und lokale Datenbank gleich entscheiden. Danach zählen weiter
-- verschiedene Minuten je Team und Kachel, mehrere Handys eines Teams in derselben Minute also einmal.
--
-- Betroffen sind die beiden Stellen, die Teamminuten zählen: game.update_owner (Teamfarbe, „umkämpft“)
-- und public.map_team (our_minutes, other_minutes). Sie rufen beide game.team_minutes auf, damit die
-- Regel nur einmal steht. Punkte (score), Sammelzeit (collect_minute) und my_today ändern sich nicht:
-- sie rechnen mit sum(seconds) je Kachel, und beim Kachelwechsel wird die Zeit schon aufgeteilt.

-- Die dominante Kachel je Personenminute einer Challenge, für Minuten nach p_from (und bis p_to,
-- wenn gesetzt). Läuft mit den Rechten des Besitzers, weil die Sichten sie mit den Rechten der
-- lesenden Person aufrufen; wie game.team_ranking.
create or replace function game.team_minutes(p_challenge uuid, p_from timestamptz, p_to timestamptz default null)
returns table (user_id uuid, minute timestamptz, tile_key text, team_id uuid)
language sql
stable
security definer
set search_path = game, pg_temp
as $$
  select distinct on (cm.user_id, cm.minute) cm.user_id, cm.minute, cm.tile_key, cm.team_id
  from game.collect_minute cm
  where cm.challenge_id = p_challenge
    and cm.minute > p_from
    and (p_to is null or cm.minute <= p_to)
  order by cm.user_id, cm.minute, round(cm.seconds::numeric, 1) desc, cm.tile_key collate "C"
$$;

revoke execute on function game.team_minutes(uuid, timestamptz, timestamptz) from public, anon;
grant execute on function game.team_minutes(uuid, timestamptz, timestamptz) to authenticated;

-- Teamfarbe: das selbst angelegte Team mit den meisten verschiedenen Minuten im Fenster
-- team_window, in denen ein Mitglied in der Kachel die meisten Sekunden gesammelt hat.
-- Ohne solches Team ist die Kachel „gepflegt“ (offenes Team).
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
  from (
    select tm.team_id, count(distinct tm.minute)::integer as n
    from game.team_minutes(p_challenge, p_at - game.secs(v_rules, 'team_window'), p_at) tm
    join game.team t on t.id = tm.team_id and not t.is_open
    where tm.tile_key = p_tile_key
    group by tm.team_id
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
  where challenge_id = p_challenge and tile_key = p_tile_key;

  return v_owner;
end
$$;

-- Teamkarte, live: Kacheln in Teamfarbe und solche, in denen das Team Teamminuten hat.
-- Die Spalten bleiben, nur mins zählt jetzt die dominanten Minuten (game.team_minutes).
create or replace view public.map_team with (security_barrier = true) as
with me as (
  select tm.challenge_id, tm.team_id
  from game.team_member tm
  join game.team t on t.id = tm.team_id
  where tm.user_id = auth.uid() and tm.until is null and not t.is_open
),
mins as (
  select me.challenge_id, tm.tile_key, tm.team_id, count(distinct tm.minute) as n
  from me
  join game.challenge c on c.id = me.challenge_id
  cross join lateral game.team_minutes(me.challenge_id, now() - game.secs(c.rules, 'team_window')) tm
  join game.team t on t.id = tm.team_id and not t.is_open
  group by me.challenge_id, tm.tile_key, tm.team_id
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
