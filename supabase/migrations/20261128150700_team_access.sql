-- Offene und geschlossene Teams.
-- Wer ein Team gründet, wählt, ob jede*r aus der Challenge ohne Code beitreten darf („offen“) oder nur mit
-- Teamcode („nur mit Code“, wie bisher und weiter der Standard). Offene Teams stehen in der Teamliste der
-- App mit „Beitreten“, geschlossene erst ab public_team_min Mitgliedern und ohne Code.
--
-- Nicht zu verwechseln mit dem Sammelteam (team.is_open, in der App „ohne Team“): Das gibt es genau einmal
-- je Challenge, es hat keine Farbe und steht außer Konkurrenz.
--
-- Weil in offene Teams Fremde kommen, sieht ein offenes Team seine Teamkarte nur mit dem Stand für fremde
-- Augen (foreign_delay, foreign_after_round_end) und bekommt Live-Meldungen auf team:<id> ohne Kachel. Sonst
-- könnte jede*r per Beitritt live sehen, wo die anderen gerade sammeln. Die Meldungen ohne Kachel gelten ab
-- jetzt auch für das Sammelteam, das bisher jede Wertung seiner Mitglieder mit Kachel bekam.

alter table game.team add column join_without_code boolean not null default false;
alter table game.team add constraint team_open_is_not_listed check (not (is_open and join_without_code));

-- Das Sammelteam heißt jetzt „Ohne Team“, damit „offen“ nur noch Teams ohne Code meint.
update game.team t set name = 'Ohne Team'
where t.is_open and t.name = 'Offenes Team'
  and not exists (select 1 from game.team x where x.challenge_id = t.challenge_id and lower(x.name) = 'ohne team');

create or replace function game.handle_new_challenge()
returns trigger
language plpgsql
as $$
begin
  insert into game.team (challenge_id, name, color, code, is_open)
  values (new.id, 'Ohne Team', null, game.team_code('Offen'), true);
  return new;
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
    'join_without_code', t.join_without_code,
    'color_key', t.color,
    'color', tc.strong,
    'color_pale', tc.pale,
    'code', case when t.is_open then null else t.code end
  )
  from game.team t
  left join game.team_color tc on tc.key = t.color
  where t.id = p_team
$$;

-- Gründen, jetzt mit Zugang. Ohne p_join_without_code wie bisher nur mit Code.
drop function public.create_team(uuid, text, text);

create function public.create_team(p_challenge uuid, p_name text, p_color text,
                                   p_join_without_code boolean default false)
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
  if lower(v_name) like 'offenes team%' or lower(v_name) like 'ohne team%' then
    raise exception 'Diesen Namen trägt schon das Sammelteam.' using errcode = 'P0001', hint = 'team_name_taken';
  end if;
  if not exists (select 1 from game.team_color where key = p_color) then
    raise exception 'Diese Farbe gibt es nicht.' using errcode = 'P0001', hint = 'unknown_color';
  end if;
  if exists (select 1 from game.team where challenge_id = p_challenge and lower(name) = lower(v_name)) then
    raise exception 'Diesen Namen hat schon ein Team.' using errcode = 'P0001', hint = 'team_name_taken';
  end if;
  -- Vergeben ist eine Farbe, wenn ihr Team Mitglieder hat oder offen auf welche wartet.
  if coalesce((v_rules ->> 'unique_team_colors')::boolean, false) and exists (
    select 1 from game.team t
    where t.challenge_id = p_challenge and t.color = p_color
      and (t.join_without_code
           or exists (select 1 from game.team_member m where m.team_id = t.id and m.until is null))
  ) then
    raise exception 'Die Farbe hat schon ein anderes Team.' using errcode = 'P0001', hint = 'color_taken';
  end if;

  insert into game.team (challenge_id, name, color, code, created_by, join_without_code)
  values (p_challenge, v_name, p_color, game.team_code(v_name), v_uid, coalesce(p_join_without_code, false))
  returning id into v_team;

  perform game.join_team_internal(v_uid, v_team, 'founder');
  return game.team_json(v_team);
end
$$;

-- Zugang ändern: nur wer das Team gegründet hat und noch drin ist.
create or replace function public.set_team_access(p_team uuid, p_join_without_code boolean)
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
  if p_join_without_code is null then
    raise exception 'Offen oder nur mit Code?' using errcode = 'P0001', hint = 'access_missing';
  end if;
  if not exists (
    select 1 from game.team_member m
    join game.team t on t.id = m.team_id
    join game.challenge c on c.id = t.challenge_id
    where m.team_id = p_team and m.user_id = v_uid and m.until is null and m.role = 'founder'
      and not t.is_open and c.status <> 'ended'
  ) then
    raise exception 'Den Zugang ändert nur, wer das Team gegründet hat.' using errcode = 'P0001', hint = 'not_founder';
  end if;
  update game.team set join_without_code = p_join_without_code where id = p_team;
  return game.team_json(p_team);
end
$$;

-- Teamliste einer Challenge für die App: offene Teams immer, geschlossene erst ab public_team_min
-- Mitgliedern (dann sind Name und Farbe ohnehin öffentlich), das Sammelteam nie. Ohne Code.
-- Lesen dürfen Mitglieder der Challenge und bei öffentlichen Challenges alle Angemeldeten.
create or replace function public.challenge_teams(p_challenge uuid)
returns table (id uuid, name text, color_key text, color text, color_pale text,
               join_without_code boolean, members bigint, points bigint, rank bigint, is_mine boolean)
language sql stable
security definer
set search_path = game, extensions, pg_temp
as $$
  select t.id, t.name, t.color, tc.strong, tc.pale, t.join_without_code,
         coalesce(r.members, 0), coalesce(r.points, 0), r.rank,
         t.id is not distinct from game.current_team(c.id, auth.uid())
  from game.challenge c
  join game.team t on t.challenge_id = c.id and not t.is_open
  left join game.team_color tc on tc.key = t.color
  left join game.team_ranking(c.id) r on r.team_id = t.id
  where c.id = p_challenge
    and c.status <> 'ended'
    and auth.uid() is not null
    and (c.visibility = 'public' or game.current_team(c.id, auth.uid()) is not null)
    and (t.join_without_code or coalesce(r.members, 0) >= (c.rules ->> 'public_team_min')::integer
         or t.id is not distinct from game.current_team(c.id, auth.uid()))
  order by t.join_without_code desc, coalesce(r.members, 0) desc, lower(t.name)
$$;

-- Beitritt ohne Code in ein offenes Team. Wer der Challenge noch nicht beigetreten ist, kommt bei
-- öffentlichen Challenges gleich mit hinein, sonst braucht es zuerst den Einladungscode.
create or replace function public.join_open_team(p_team uuid)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_profile game.profile;
  v_team game.team;
  v_ch game.challenge;
begin
  if v_uid is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '28000';
  end if;
  v_profile := game.ensure_profile(v_uid);
  if v_profile.age_confirmed_at is null then
    raise exception 'Bitte zuerst bestätigen, dass du mindestens 16 Jahre alt bist.'
      using errcode = 'P0001', hint = 'age_not_confirmed';
  end if;
  select * into v_team from game.team where id = p_team;
  if not found or v_team.is_open then
    raise exception 'Team nicht gefunden.' using errcode = 'P0001', hint = 'unknown_team';
  end if;
  select * into v_ch from game.challenge where id = v_team.challenge_id;
  if v_ch.status = 'ended' then
    raise exception 'Die Challenge ist vorbei.' using errcode = 'P0001', hint = 'challenge_ended';
  end if;
  if game.current_team(v_ch.id, v_uid) is null and v_ch.visibility <> 'public' then
    raise exception 'Tritt zuerst der Challenge bei.' using errcode = 'P0001', hint = 'not_member';
  end if;
  if not v_team.join_without_code then
    raise exception 'Diesem Team trittst du nur mit dem Code bei.' using errcode = 'P0001', hint = 'code_required';
  end if;
  perform game.join_team_internal(v_uid, v_team.id, 'member');
  return game.challenge_json(v_ch.id, v_uid);
end
$$;

-- Eigenes Team: dazu der Zugang (Spalte am Ende, damit die Sicht ersetzt werden kann).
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
       (select max(x.points) from game.team_ranking(t.challenge_id) x where x.rank = 1) - coalesce(r.points, 0) as gap_to_first,
       t.join_without_code
from game.team_member tm
join game.team t on t.id = tm.team_id and not t.is_open
join game.challenge c on c.id = t.challenge_id
left join game.team_color tc on tc.key = t.color
left join lateral (select * from game.team_ranking(t.challenge_id) x where x.team_id = t.id) r on true
where tm.user_id = auth.uid() and tm.until is null;

-- Teamfarben je Challenge: Offene Teams halten ihre Farbe auch ohne Mitglieder, weil sie in der Teamliste
-- zum Beitreten stehen (wie in create_team).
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
           and (t.join_without_code
                or exists (select 1 from game.team_member m where m.team_id = t.id and m.until is null))
       ) as taken
from game.team_member tm
cross join game.team_color tc
where tm.user_id = auth.uid() and tm.until is null;

-- Teamkarte. Geschlossene Teams wie bisher live. Offene Teams mit dem freigegebenen Stand (public_*), ihre
-- Teamminuten nur bis now() - foreign_delay und bei foreign_after_round_end nicht aus laufenden Runden
-- des Teams, „umkämpft“ gar nicht. Die Spalten bleiben gleich.
create or replace view public.map_team with (security_barrier = true) as
with me as (
  select tm.challenge_id, tm.team_id, t.join_without_code as delayed
  from game.team_member tm
  join game.team t on t.id = tm.team_id
  where tm.user_id = auth.uid() and tm.until is null and not t.is_open
),
upto as (
  select me.challenge_id, me.team_id, me.delayed, c.rules,
         case when not me.delayed then now()
              else least(now() - game.secs(c.rules, 'foreign_delay'),
                         coalesce((select min(r.started_at) from game.round r
                                   where r.challenge_id = c.id and r.team_id = me.team_id and r.status = 'running'
                                     and coalesce((c.rules ->> 'foreign_after_round_end')::boolean, true)),
                                  'infinity'::timestamptz))
         end as t
  from me
  join game.challenge c on c.id = me.challenge_id
),
mins as (
  select u.challenge_id, x.tile_key, x.team_id, x.n::bigint as n
  from upto u
  cross join lateral game.team_minutes(u.challenge_id, u.t - game.secs(u.rules, 'team_window'), u.t) x
),
st as (
  select u.challenge_id, u.team_id as my_team, u.delayed, s.tile_key,
         case when u.delayed then s.public_team_id else s.team_id end as owner,
         case when u.delayed then s.public_last_scored_at else s.last_scored_at end as scored_at,
         case when u.delayed then s.public_pot_base else s.pot_base end as pot_base,
         case when u.delayed then s.public_pot_since else s.pot_since end as pot_since,
         case when u.delayed then false else s.contested end as contested
  from upto u
  join game.tile_state s on s.challenge_id = u.challenge_id
)
select s.challenge_id,
       s.tile_key,
       game.fade_state(s.scored_at, now(), c.rules) as state,
       s.owner = s.my_team as ours,
       ot.name as owner_name,
       otc.strong as owner_color,
       otc.pale as owner_color_pale,
       coalesce(ot.is_open, false) as owner_is_open,
       s.contested,
       coalesce((select mm.n from mins mm where mm.challenge_id = s.challenge_id and mm.tile_key = s.tile_key
                 and mm.team_id = s.my_team), 0) as our_minutes,
       coalesce((select max(mm.n) from mins mm where mm.challenge_id = s.challenge_id and mm.tile_key = s.tile_key
                 and mm.team_id <> s.my_team), 0) as other_minutes,
       s.scored_at as last_scored_at,
       s.scored_at + game.secs(c.rules, 'fade_strong') as pale_at,
       s.scored_at + game.secs(c.rules, 'fade_open') as open_at,
       game.pot_at(s.pot_base, s.pot_since, least(now(), c.ends_at), c.rules) as pot,
       (c.rules ->> 'base_points')::integer
         + game.pot_points(game.pot_at(s.pot_base, s.pot_since, least(now(), c.ends_at), c.rules), t.factor) as value_now
from st s
join game.tile t on t.challenge_id = s.challenge_id and t.tile_key = s.tile_key
join game.challenge c on c.id = s.challenge_id
left join game.team ot on ot.id = s.owner
left join game.team_color otc on otc.key = ot.color
where s.owner = s.my_team
   or exists (select 1 from mins mm where mm.challenge_id = s.challenge_id and mm.tile_key = s.tile_key
              and mm.team_id = s.my_team);

-- Live-Meldungen auf team:<id>: offene Teams und das Sammelteam bekommen sie ohne Kachel. Die App lädt
-- daraufhin nur neu. Den Kanal selbst abzulehnen geht nicht, weil die App dann endlos neu verbindet.
create or replace function game.notify(p_topic text, p_event text, p_payload jsonb)
returns void
language plpgsql
as $$
declare
  v_payload jsonb := p_payload;
begin
  if p_topic like 'team:%' and exists (
    select 1 from game.team t where t.id::text = substr(p_topic, 6) and (t.is_open or t.join_without_code)
  ) then
    v_payload := p_payload - 'tile_key';
  end if;
  perform realtime.send(v_payload, p_event, p_topic, true);
exception when others then
  raise warning 'Realtime-Nachricht an % nicht gesendet: %', p_topic, sqlerrm;
end
$$;

revoke execute on function game.team_json(uuid) from public, anon, authenticated;
revoke execute on function public.create_team(uuid, text, text, boolean) from public, anon;
revoke execute on function public.set_team_access(uuid, boolean) from public, anon;
revoke execute on function public.challenge_teams(uuid) from public, anon;
revoke execute on function public.join_open_team(uuid) from public, anon;
grant execute on function public.create_team(uuid, text, text, boolean) to authenticated;
grant execute on function public.set_team_access(uuid, boolean) to authenticated;
grant execute on function public.challenge_teams(uuid) to authenticated;
grant execute on function public.join_open_team(uuid) to authenticated;
