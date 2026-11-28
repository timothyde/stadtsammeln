-- Teamminuten: eine Personenminute zählt nur für die Kachel mit den meisten Sekunden in
-- dieser Minute (bei Gleichstand der kleinere Kachelschlüssel). Wer auf einer Kachelgrenze
-- läuft, erzeugt so keine vollen Teamminuten in mehreren Kacheln mehr. Danach zählen wie
-- bisher verschiedene Minuten je Team und Kachel, mehrere Handys also nicht mehrfach.

create or replace function game.team_minutes(p_challenge uuid, p_from timestamptz, p_to timestamptz)
returns table (team_id uuid, h3 text, n integer)
language sql
stable
as $$
  select w.team_id, w.h3, count(distinct w.minute)::integer
  from (
    select cm.team_id, cm.h3, cm.minute,
           row_number() over (partition by cm.user_id, cm.minute
                              order by cm.seconds desc, cm.h3) as rn
    from game.collect_minute cm
    where cm.challenge_id = p_challenge
      and cm.minute > p_from
      and cm.minute <= p_to
  ) w
  join game.team t on t.id = w.team_id and not t.is_open
  where w.rn = 1
  group by w.team_id, w.h3
$$;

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
  from game.team_minutes(p_challenge, p_at - game.secs(v_rules, 'team_window'), p_at) m
  where m.h3 = p_h3;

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
