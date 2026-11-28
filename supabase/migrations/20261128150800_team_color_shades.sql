-- Mehr Teamfarben und immer eine Auswahl.
-- Bisher gab es acht Farben. Mit unique_team_colors war damit nach acht Teams Schluss: In der Retreat-Challenge
-- (fünf offene, drei geschlossene Teams) konnte niemand mehr ein Team gründen.
--
-- 1. Sechs Farbfamilien bekommen eine dunkle Abstufung (die 800er-Stufe derselben Skala, blass die 200er).
--    Die App zeigt die Farben in Reihen zu acht, die dunklen stehen so unter ihrer hellen Schwester. Schiefer
--    und Rot sind schon dunkel und bekommen keine: Kastanie und Bordeaux lägen sonst zu nah an Rot, dunkles
--    Schiefer am Rahmen der ausgewählten Kachel. Bernstein und Grau bleiben für die Karte reserviert (Topf,
--    umkämpft, gesäubert, offen).
-- 2. unique_team_colors gilt nur, solange eine Farbe frei ist. Sind alle vergeben, darf ein neues Team eine
--    Farbe mit einem anderen teilen. So kann man immer ein Team gründen.

insert into game.team_color (key, name, strong, pale, sort) values
('lila_dunkel', 'Dunkellila', '#3C3489', '#AFA9EC', 9),
('tuerkis_dunkel', 'Petrol', '#085041', '#5DCAA5', 10),
('koralle_dunkel', 'Kastanie', '#712B13', '#F0997B', 11),
('magenta_dunkel', 'Bordeaux', '#72243E', '#ED93B1', 12),
('blau_dunkel', 'Nachtblau', '#0C447C', '#85B7EB', 13),
('gruen_dunkel', 'Tannengrün', '#27500A', '#97C459', 14)
on conflict (key) do nothing;

-- Vergeben ist eine Farbe, wenn ihr Team Mitglieder hat oder offen auf welche wartet (wie in
-- challenge_team_colors). Abgelehnt wird sie nur, solange es noch eine freie gibt.
create or replace function public.create_team(p_challenge uuid, p_name text, p_color text,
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
  v_blocked boolean;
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
  if coalesce((v_rules ->> 'unique_team_colors')::boolean, false) then
    with used as (
      select distinct t.color from game.team t
      where t.challenge_id = p_challenge and t.color is not null
        and (t.join_without_code
             or exists (select 1 from game.team_member m where m.team_id = t.id and m.until is null))
    )
    select p_color in (select color from used)
           and exists (select 1 from game.team_color tc where tc.key not in (select color from used))
    into v_blocked;
    if v_blocked then
      raise exception 'Die Farbe hat schon ein anderes Team.' using errcode = 'P0001', hint = 'color_taken';
    end if;
  end if;

  insert into game.team (challenge_id, name, color, code, created_by, join_without_code)
  values (p_challenge, v_name, p_color, game.team_code(v_name), v_uid, coalesce(p_join_without_code, false))
  returning id into v_team;

  perform game.join_team_internal(v_uid, v_team, 'founder');
  return game.team_json(v_team);
end
$$;
