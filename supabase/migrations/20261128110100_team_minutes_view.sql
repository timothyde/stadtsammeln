-- Teamkarte mit den Teamminuten je Personenminute nur einmal (siehe 20261128110000).

create or replace view public.map_team with (security_barrier = true) as
with me as (
  select tm.challenge_id, tm.team_id
  from game.team_member tm
  join game.team t on t.id = tm.team_id
  where tm.user_id = auth.uid() and tm.until is null and not t.is_open
),
mins as (
  select c.id as challenge_id, tm.h3, tm.team_id, tm.n::bigint as n
  from (select distinct challenge_id from me) mc
  join game.challenge c on c.id = mc.challenge_id
  cross join lateral game.team_minutes(c.id, now() - game.secs(c.rules, 'team_window'), now()) tm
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

