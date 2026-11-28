-- Sichten für die App. Sie gehören postgres und filtern selbst nach auth.uid()
-- und Mitgliedschaft; security_barrier verhindert, dass Filter der App daran vorbeigreifen.

-- Eigenes Profil.
create or replace view public.my_profile with (security_barrier = true) as
select p.user_id,
       p.pseudonym,
       p.ranking_consent,
       p.role,
       p.role = 'admin' as is_admin,
       p.age_confirmed_at,
       p.consent_at,
       p.created_at
from game.profile p
where p.user_id = auth.uid();

-- Challenges, in denen man Mitglied ist, mit dem eigenen Team.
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
       (select count(*) from game.tile x where x.challenge_id = c.id and x.playable) as playable_tiles
from game.team_member tm
join game.challenge c on c.id = tm.challenge_id
join game.team t on t.id = tm.team_id
left join game.team_color tc on tc.key = t.color
where tm.user_id = auth.uid() and tm.until is null;

-- Kopfzeile: Anteil gepflegt, Zeit übrig, eigenes Team mit Platz, eigene Punkte.
create or replace view public.challenge_header with (security_barrier = true) as
with me as (
  select tm.challenge_id, tm.team_id
  from game.team_member tm
  where tm.user_id = auth.uid() and tm.until is null
)
select c.id as challenge_id,
       c.name,
       c.status,
       c.starts_at,
       c.ends_at,
       greatest(0, extract(epoch from (c.ends_at - now())))::integer as seconds_left,
       tiles.playable as playable_tiles,
       tiles.cared as cared_tiles,
       case when tiles.playable > 0 then round(100.0 * tiles.cared / tiles.playable, 1) else 0 end as cared_percent,
       t.id as team_id,
       t.name as team_name,
       t.is_open as team_is_open,
       tc.strong as team_color,
       tc.pale as team_color_pale,
       coalesce(tr.points, 0) as team_points,
       tr.rank as team_rank,
       (select count(*) from game.team_ranking(c.id) x where x.rank is not null and (x.members > 0 or x.points > 0)) as team_count,
       lead.name as first_team_name,
       lead.points as first_team_points,
       case when tr.rank is not null then lead.points - tr.points end as gap_to_first,
       mine.points as my_points,
       mine.pending as my_points_pending,
       mine.tiles as my_tiles,
       mine.bags as my_bags,
       case when act.n >= (c.rules ->> 'active_min')::integer then act.n end as active_now,
       (c.rules ->> 'min_tile_seconds')::integer as min_tile_seconds
from me
join game.challenge c on c.id = me.challenge_id
join game.team t on t.id = me.team_id
left join game.team_color tc on tc.key = t.color
cross join lateral (
  select count(*) filter (where x.playable) as playable,
         count(*) filter (where x.playable and game.fade_state(s.public_last_scored_at, now(), c.rules) <> 'open') as cared
  from game.tile x
  join game.tile_state s on s.challenge_id = x.challenge_id and s.h3 = x.h3
  where x.challenge_id = c.id
) tiles
left join lateral (
  select r.points, r.rank from game.team_ranking(c.id) r where r.team_id = t.id
) tr on true
left join lateral (
  select case when tt.id = t.id or r.members >= (c.rules ->> 'public_team_min')::integer then tt.name
              else 'Ein kleines Team' end as name,
         r.points
  from game.team_ranking(c.id) r
  join game.team tt on tt.id = r.team_id
  where r.rank = 1
  order by r.points desc
  limit 1
) lead on true
cross join lateral (
  select coalesce(sum(s.points) filter (where s.valid), 0) as points,
         coalesce(sum(s.points) filter (where not s.valid), 0) as pending,
         count(distinct s.h3) as tiles,
         (select coalesce(sum(r.bags), 0) from game.round r
          where r.challenge_id = c.id and r.user_id = auth.uid() and r.status = 'counted') as bags
  from game.score s
  where s.challenge_id = c.id and s.user_id = auth.uid()
) mine
cross join lateral (
  select count(distinct r.user_id) as n from game.round r where r.challenge_id = c.id and r.status = 'running'
) act;

-- Öffentliche Karte: alle spielbaren Kacheln mit dem freigegebenen Stand.
-- Farbe und Name nur bei Teams ab public_team_min Mitgliedern, sonst „gepflegt“.
create or replace view public.map_public with (security_barrier = true) as
select t.challenge_id,
       t.h3,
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
join game.tile_state s on s.challenge_id = t.challenge_id and s.h3 = t.h3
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

-- Teamkarte, live: Kacheln in Teamfarbe und solche, in denen das Team Teamminuten hat.
create or replace view public.map_team with (security_barrier = true) as
with me as (
  select tm.challenge_id, tm.team_id
  from game.team_member tm
  join game.team t on t.id = tm.team_id
  where tm.user_id = auth.uid() and tm.until is null and not t.is_open
),
mins as (
  select cm.challenge_id, cm.h3, cm.team_id, count(distinct cm.minute) as n
  from game.collect_minute cm
  join me on me.challenge_id = cm.challenge_id
  join game.challenge c on c.id = cm.challenge_id
  join game.team t on t.id = cm.team_id and not t.is_open
  where cm.minute > now() - game.secs(c.rules, 'team_window')
  group by cm.challenge_id, cm.h3, cm.team_id
)
select s.challenge_id,
       s.h3,
       game.fade_state(s.last_scored_at, now(), c.rules) as state,
       s.team_id = me.team_id as ours,
       ot.name as owner_name,
       otc.strong as owner_color,
       otc.pale as owner_color_pale,
       coalesce(ot.is_open, false) as owner_is_open,
       s.contested,
       coalesce((select mm.n from mins mm where mm.challenge_id = s.challenge_id and mm.h3 = s.h3
                 and mm.team_id = me.team_id), 0) as our_minutes,
       coalesce((select max(mm.n) from mins mm where mm.challenge_id = s.challenge_id and mm.h3 = s.h3
                 and mm.team_id <> me.team_id), 0) as other_minutes,
       s.last_scored_at,
       s.last_scored_at + game.secs(c.rules, 'fade_strong') as pale_at,
       s.last_scored_at + game.secs(c.rules, 'fade_open') as open_at,
       game.pot_at(s.pot_base, s.pot_since, least(now(), c.ends_at), c.rules) as pot,
       (c.rules ->> 'base_points')::integer
         + game.pot_points(game.pot_at(s.pot_base, s.pot_since, least(now(), c.ends_at), c.rules), t.factor) as value_now
from me
join game.tile_state s on s.challenge_id = me.challenge_id
join game.tile t on t.challenge_id = s.challenge_id and t.h3 = s.h3
join game.challenge c on c.id = s.challenge_id
left join game.team ot on ot.id = s.team_id
left join game.team_color otc on otc.key = ot.color
where s.team_id = me.team_id
   or exists (select 1 from mins mm where mm.challenge_id = s.challenge_id and mm.h3 = s.h3
              and mm.team_id = me.team_id);

-- Eigene Kacheln im Fenster fade_open, mit Rand nur für einen selbst.
create or replace view public.map_own with (security_barrier = true) as
select sc.challenge_id,
       sc.h3,
       max(sc.scored_at) as last_scored_at,
       sum(sc.points) as points,
       bool_or(not sc.valid) as provisional
from game.score sc
join game.challenge c on c.id = sc.challenge_id
where sc.user_id = auth.uid()
  and sc.scored_at > now() - game.secs(c.rules, 'fade_open')
group by sc.challenge_id, sc.h3;

-- Eigene Sammelzeit heute je Kachel, für „heute noch 4 Minuten, dann zählt sie“.
create or replace view public.my_today with (security_barrier = true) as
select cm.challenge_id,
       cm.h3,
       round(sum(cm.seconds))::integer as seconds,
       max((c.rules ->> 'min_tile_seconds')::integer) as min_seconds,
       exists (
         select 1 from game.score s
         where s.challenge_id = cm.challenge_id and s.user_id = auth.uid() and s.h3 = cm.h3
           and s.day = game.local_day(c.timezone, now())
       ) as scored
from game.collect_minute cm
join game.challenge c on c.id = cm.challenge_id
where cm.user_id = auth.uid()
  and cm.minute >= game.day_start(c.timezone, game.local_day(c.timezone, now()))
group by cm.challenge_id, cm.h3, c.timezone;

-- Teamrangliste. Das offene Team steht außer Konkurrenz (rank null).
create or replace view public.ranking_team with (security_barrier = true) as
with me as (
  select tm.challenge_id, tm.team_id
  from game.team_member tm
  where tm.user_id = auth.uid() and tm.until is null
)
select me.challenge_id,
       r.team_id,
       case when t.id = me.team_id or t.is_open or r.members >= (c.rules ->> 'public_team_min')::integer
            then t.name else 'Ein kleines Team' end as name,
       case when t.id = me.team_id or r.members >= (c.rules ->> 'public_team_min')::integer
            then tc.strong end as color,
       t.is_open,
       r.points,
       r.members,
       r.rank,
       t.id = me.team_id as is_mine
from me
join game.challenge c on c.id = me.challenge_id
cross join lateral game.team_ranking(c.id) r
join game.team t on t.id = r.team_id
left join game.team_color tc on tc.key = t.color
where r.members > 0 or r.points > 0;

-- Personenrangliste: nur mit Zustimmung und unter Pseudonym, die eigene Zeile immer.
create or replace view public.ranking_person with (security_barrier = true) as
with me as (
  select tm.challenge_id, tm.team_id, t.is_open
  from game.team_member tm
  join game.team t on t.id = tm.team_id
  where tm.user_id = auth.uid() and tm.until is null
),
pts as (
  select s.challenge_id, s.user_id, sum(s.points) as points, count(*) as tiles
  from game.score s
  join me on me.challenge_id = s.challenge_id
  where s.valid
  group by s.challenge_id, s.user_id
),
listed as (
  select pts.*, p.pseudonym, coalesce(p.ranking_consent, false) as consent, p.user_id = auth.uid() as is_me
  from pts
  join game.profile p on p.user_id = pts.user_id
  where p.ranking_consent or p.user_id = auth.uid()
)
select l.challenge_id,
       l.pseudonym,
       l.points,
       l.tiles,
       l.is_me,
       l.consent,
       case when l.consent then rank() over (partition by l.challenge_id, l.consent order by l.points desc) end as rank,
       exists (
         select 1 from game.team_member m
         join me on me.challenge_id = m.challenge_id
         where m.user_id = l.user_id and m.challenge_id = l.challenge_id and m.until is null
           and m.team_id = me.team_id and not me.is_open
       ) as in_my_team
from listed l;

-- Eigene Runden, für das Fortsetzen nach einem Neustart der App.
create or replace view public.my_rounds with (security_barrier = true) as
select r.id,
       r.challenge_id,
       r.status,
       r.started_at,
       r.ended_at,
       r.end_reason,
       r.void_reason,
       round(r.collect_seconds)::integer as collect_seconds,
       r.bags,
       r.destination,
       coalesce((select sum(s.points) from game.score s where s.round_id = r.id), 0) as points,
       (select count(*) from game.score s where s.round_id = r.id) as tiles_scored
from game.round r
where r.user_id = auth.uid();

-- Eigenes, selbst angelegtes Team mit Code und Kacheln in Teamfarbe (sieht nur das Team).
create or replace view public.my_team with (security_barrier = true) as
select t.id,
       t.challenge_id,
       t.name,
       t.color as color_key,
       tc.strong as color,
       tc.pale as color_pale,
       t.code,
       tm.role,
       coalesce(r.points, 0) as points,
       r.rank,
       coalesce(r.members, 0) as members,
       (select count(*) from game.team_ranking(t.challenge_id) x where x.rank is not null and (x.members > 0 or x.points > 0)) as teams,
       (select count(*) from game.tile_state s
        where s.challenge_id = t.challenge_id and s.team_id = t.id
          and game.fade_state(s.last_scored_at, now(), c.rules) <> 'open') as tiles_in_color,
       (select max(x.points) from game.team_ranking(t.challenge_id) x where x.rank = 1) - coalesce(r.points, 0) as gap_to_first
from game.team_member tm
join game.team t on t.id = tm.team_id and not t.is_open
join game.challenge c on c.id = t.challenge_id
left join game.team_color tc on tc.key = t.color
left join lateral (select * from game.team_ranking(t.challenge_id) x where x.team_id = t.id) r on true
where tm.user_id = auth.uid() and tm.until is null;

-- Teamfarben je Challenge, mit „schon vergeben“.
create or replace view public.challenge_team_colors with (security_barrier = true) as
select tm.challenge_id,
       tc.key,
       tc.name,
       tc.strong,
       tc.pale,
       tc.sort,
       exists (
         select 1 from game.team t
         where t.challenge_id = tm.challenge_id and t.color = tc.key
           and exists (select 1 from game.team_member m where m.team_id = t.id and m.until is null)
       ) as taken
from game.team_member tm
cross join game.team_color tc
where tm.user_id = auth.uid() and tm.until is null;

-- Vorlagen für „Challenge anlegen“.
create or replace view public.rule_templates with (security_barrier = true) as
select key, name, description, rules, sort from game.rule_template;

-- Öffentliche Challenges zum Beitreten ohne Code.
create or replace view public.public_challenges with (security_barrier = true) as
select c.id, c.name, c.status, c.starts_at, c.ends_at,
       extensions.st_y(c.center::extensions.geometry) as lat,
       extensions.st_x(c.center::extensions.geometry) as lon,
       c.radius_m
from game.challenge c
where c.visibility = 'public' and c.status in ('scheduled', 'running');

-- Für Admins: alle Challenges mit Zahlen.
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
       (select count(*) from game.tile x where x.challenge_id = c.id and x.playable) as playable_tiles
from game.challenge c
where game.is_admin(auth.uid());

-- Rechte: nur angemeldete Konten lesen, niemand schreibt.
do $$
declare
  v text;
begin
  foreach v in array array['my_profile', 'my_challenges', 'challenge_header', 'map_public', 'map_team',
                           'map_own', 'my_today', 'ranking_team', 'ranking_person', 'my_rounds', 'my_team',
                           'challenge_team_colors', 'rule_templates', 'public_challenges', 'admin_challenges']
  loop
    execute format('revoke all on public.%I from public, anon, authenticated', v);
    execute format('grant select on public.%I to authenticated', v);
  end loop;
end
$$;

-- Funktionen in Sichten laufen mit den Rechten der lesenden Person. Die reinen
-- Rechenhilfen brauchen keine Tabellen; team_ranking und is_admin sind security definer.
grant execute on function game.secs(jsonb, text) to authenticated;
grant execute on function game.local_day(text, timestamptz) to authenticated;
grant execute on function game.day_start(text, date) to authenticated;
grant execute on function game.pot_at(numeric, timestamptz, timestamptz, jsonb) to authenticated;
grant execute on function game.pot_points(numeric, numeric) to authenticated;
grant execute on function game.pot_level(numeric, jsonb) to authenticated;
grant execute on function game.fade_state(timestamptz, timestamptz, jsonb) to authenticated;
grant execute on function game.team_ranking(uuid) to authenticated;
grant execute on function game.is_admin(uuid) to authenticated;
