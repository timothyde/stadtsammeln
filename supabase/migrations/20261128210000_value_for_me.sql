-- Was die angemeldete Person in einer Kachel jetzt bekäme, fertig vom Server, und wann der Tag endet.
--
-- Bis hierher wählte die App selbst: 0 bei my_today.scored, sonst value_now aus map_team, ersatzweise aus
-- map_public. Das war ein Stück Spielregel in Swift, das Android hätte nachbauen müssen. Die Sicht setzt die
-- bestehenden Sichten zusammen, statt ihre Regeln zu wiederholen: Was eine Person live sehen darf, entscheidet
-- weiter allein map_team (geschlossene Teams live, offene Teams mit dem Stand für fremde Augen, das Sammelteam
-- „Ohne Team“ hat keine Teamkarte, siehe 20261128150700_team_access.sql).
--
-- Bewusst unverändert: Der öffentliche Topf bleibt um foreign_delay und bis nach Rundenende verzögert
-- (Datenschutz), und ein geteilter Topf, der erst um Mitternacht feststeht, wird nicht vorab gerechnet. Die
-- Zahl kann deshalb höher sein als die spätere Wertung.
--
-- Nur hinzugefügt, nichts geändert: Ältere App-Builds lesen die neuen Sichten nicht und laufen weiter.

-- Eine Zeile je spielbarer Kachel, nur in laufenden Challenges und nur für Mitglieder.
--   scored_today:      heute schon selbst gewertet (my_today.scored), dann value_for_me = 0 und keine Teile
--   value_for_me:      sonst value_now der Teamkarte, wo es eine Zeile gibt, sonst der öffentlichen Karte
--   base_points:       Grundwert aus challenge.rules
--   pot_points_for_me: Punkte aus dem Topf, round(Topf × Lagefaktor) wie in der Wertung, aus derselben Quelle
--                      abgeleitet, base_points + pot_points_for_me = value_for_me also immer
--   factor:            Lagefaktor der Kachel
-- Mit den Teilen zeigt das Kachelblatt die Rechnung („5 Grundwert“, „44 Topf (22 × 2, belebt)“), ohne dass
-- die App sie nachrechnet.
create or replace view public.map_for_me with (security_barrier = true) as
select p.challenge_id,
       p.tile_key,
       coalesce(td.scored, false) as scored_today,
       case when coalesce(td.scored, false) then 0 else v.value end as value_for_me,
       case when not coalesce(td.scored, false) then v.base end as base_points,
       case when not coalesce(td.scored, false) then v.value - v.base end as pot_points_for_me,
       p.factor
from public.map_public p
join game.challenge c on c.id = p.challenge_id
left join public.map_team tm on tm.challenge_id = p.challenge_id and tm.tile_key = p.tile_key
left join public.my_today td on td.challenge_id = p.challenge_id and td.tile_key = p.tile_key
cross join lateral (
  select coalesce(tm.value_now, p.value_now) as value, (c.rules ->> 'base_points')::integer as base
) v
where c.status = 'running'
  and now() >= c.starts_at and now() < c.ends_at
  and exists (
    select 1 from game.team_member m
    where m.challenge_id = c.id and m.user_id = auth.uid() and m.until is null
  );

-- Der Tag der Challenge, wie ihn Wertung und my_today zählen: Kalendertag in der Zeitzone der Challenge
-- (game.local_day). Die App lädt zur Grenze einmal neu, damit „heute schon gewertet“ verschwindet, und rechnet
-- die Grenze nicht selbst. seconds_left zählt ab der Abfrage, so stört eine falsch gehende Uhr im Handy nicht.
-- Nur laufende Challenges, nur für Mitglieder.
create or replace view public.challenge_day with (security_barrier = true) as
select c.id as challenge_id,
       d.day,
       d.ends_at,
       greatest(0, ceil(extract(epoch from d.ends_at - now())))::integer as seconds_left
from game.challenge c
cross join lateral (
  select game.local_day(c.timezone, now()) as day,
         game.day_start(c.timezone, game.local_day(c.timezone, now()) + 1) as ends_at
) d
where c.status = 'running'
  and now() >= c.starts_at and now() < c.ends_at
  and exists (
    select 1 from game.team_member m
    where m.challenge_id = c.id and m.user_id = auth.uid() and m.until is null
  );

revoke all on public.map_for_me from public, anon, authenticated;
grant select on public.map_for_me to authenticated;
revoke all on public.challenge_day from public, anon, authenticated;
grant select on public.challenge_day to authenticated;
