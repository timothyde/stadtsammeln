-- Prüft die Demo-Challenge so, wie die App sie liest: als Rolle authenticated mit der Nutzer-ID in
-- request.jwt.claims, einmal als Mitglied eines Demo-Teams (Fuchs07, Grüne Füchse) und einmal als
-- frisches Konto, das nur den Einladungscode eingibt. Dazu „umkämpft“ aus Sicht je eines Mitglieds
-- aller Demo-Teams. Das frische Konto entsteht in der Transaktion und verschwindet mit dem Rollback.
--
-- Ausgabe: eine Zeile je Prüfung mit ok und Zahlen, ohne Koordinaten.
--   scripts/demo.sh prüfen

begin;
set local search_path = game, extensions, public, pg_temp;

create temp table _check (n serial, who text, name text, ok boolean, detail text) on commit drop;

do $demo$
declare
  v_leader uuid;
  v_ch game.challenge;
  v_member uuid;
  v_fresh uuid := gen_random_uuid();
  v_playable integer;
  h record;
  p record;
  t record;
  v_who text;
  v_user uuid;
  v_contested text[] := '{}';
  v_keys text[];
  v_n integer;
  v_rt record;
  v_rp record;
  v_total integer;
  v_team_min integer;
  v_named integer;
  v_small integer;
  v_member_small boolean;
begin
  select id into v_leader from auth.users where email = 'demo-leitung@demo.stadtsammeln.invalid';
  select * into v_ch from game.challenge where created_by = v_leader;
  if v_ch.id is null then
    raise exception 'Keine Demo-Challenge gefunden.';
  end if;
  select count(*) into v_playable from game.tile where challenge_id = v_ch.id and playable;
  select id into v_member from auth.users where email = 'demo-01@demo.stadtsammeln.invalid';

  -- Teams mit Farbe und Namen für alle: ab public_team_min aktiven Mitgliedern. Kleinere stehen auf
  -- der Karte als gesäubert und in der Rangliste als „Ein kleines Team“, außer für ihre Mitglieder.
  v_team_min := (v_ch.rules ->> 'public_team_min')::integer;
  select count(*) filter (where x.members >= v_team_min), count(*) filter (where x.members < v_team_min)
  into v_named, v_small
  from (select te.id, (select count(*) from game.team_member m where m.team_id = te.id and m.until is null) as members
        from game.team te
        where te.challenge_id = v_ch.id and not te.is_open
          and exists (select 1 from game.score sc where sc.team_id = te.id)) x;
  select count(*) < v_team_min into v_member_small
  from game.team_member m
  where m.until is null and m.team_id = (select team_id from game.team_member
                                         where user_id = v_member and challenge_id = v_ch.id and until is null);

  -- Frisches Konto: anonym angemeldet, Alter bestätigt, Einladungscode eingegeben.
  insert into auth.users (id, aud, role, is_anonymous, created_at, updated_at)
  values (v_fresh, 'authenticated', 'authenticated', true, now(), now());
  perform set_config('request.jwt.claims', json_build_object('sub', v_fresh, 'role', 'authenticated')::text, true);
  perform public.confirm_age();
  perform public.join_challenge(v_ch.invite_code);

  foreach v_who in array array['Mitglied', 'Frisch'] loop
    v_user := case when v_who = 'Mitglied' then v_member else v_fresh end;
    perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
    set local role authenticated;

    select * into h from public.challenge_header where challenge_id = v_ch.id;
    select count(*) as n,
           count(*) filter (where state = 'strong' and team_color is not null) as strong_color,
           count(*) filter (where state = 'pale' and team_color is not null) as pale_color,
           count(*) filter (where state <> 'open' and team_color is null) as cared,
           count(*) filter (where state = 'open' and pot_level = 0) as open_small,
           count(*) filter (where state = 'open' and pot_level = 1) as open_mid,
           count(*) filter (where state = 'open' and pot_level = 2) as open_big,
           count(distinct team_color) as colors
    into p from public.map_public where challenge_id = v_ch.id;
    select count(*) as n,
           count(*) filter (where ours and state = 'strong') as ours_strong,
           count(*) filter (where ours and state = 'pale') as ours_pale,
           count(*) filter (where contested) as contested,
           count(*) filter (where not ours and our_minutes > 0) as foreign_with_minutes
    into t from public.map_team where challenge_id = v_ch.id;
    select count(*) as n,
           count(*) filter (where not is_open and rank is not null and points > 0) as ranked,
           count(*) filter (where name = 'Ein kleines Team') as hidden,
           count(*) filter (where is_open and rank is null) as open_outside,
           string_agg(name || ' ' || points, ' · ' order by points desc) as list
    into v_rt from public.ranking_team where challenge_id = v_ch.id;
    select count(*) as n, count(*) filter (where is_me) as me, max(points) as top
    into v_rp from public.ranking_person where challenge_id = v_ch.id;
    reset role;

    insert into _check (who, name, ok, detail) values
      (v_who, 'challenge_header: eine Zeile, läuft, Zeit übrig',
       h.challenge_id is not null and h.status = 'running' and h.seconds_left > 0,
       format('status=%s tage_übrig=%s', h.status, round(h.seconds_left / 86400.0, 1))),
      (v_who, 'challenge_header: Anteil gesäubert, Teams, Erster',
       h.cared_percent > 0 and h.team_count = 5 and h.first_team_name is not null,
       format('gesäubert=%s%% (%s von %s) teams=%s erster=%s (%s)', h.cared_percent, h.cared_tiles,
              h.playable_tiles, h.team_count, h.first_team_name, h.first_team_points)),
      (v_who, 'challenge_header: eigenes Team und Punkte',
       case when v_who = 'Mitglied' then h.team_name = 'Grüne Füchse' and h.team_rank is not null and h.my_points > 0
            else h.team_is_open and h.team_rank is null and h.my_points = 0 end,
       format('team=%s platz=%s teampunkte=%s meine=%s', h.team_name, h.team_rank, h.team_points, h.my_points)),
      (v_who, 'map_public: alle spielbaren Kacheln, Farben der Teams ab public_team_min',
       p.n = v_playable and p.colors = v_named and v_named >= 3,
       format('kacheln=%s farben=%s erwartet=%s', p.n, p.colors, v_named)),
      (v_who, 'map_public: kräftig und blass in Teamfarbe, gesäubert',
       p.strong_color > 0 and p.pale_color > 0 and p.cared > 0,
       format('kräftig=%s blass=%s gesäubert=%s', p.strong_color, p.pale_color, p.cared)),
      -- Nach zwei Wochen ist unter den Regeln der Kommune keine gewertete Kachel wieder offen, offen sind
      -- die unberührten, und deren Topf ist voll.
      (v_who, 'map_public: unberührte Kacheln offen mit großem Topf',
       p.open_big > 0,
       format('topf_klein=%s topf_mittel=%s topf_groß=%s', p.open_small, p.open_mid, p.open_big)),
      (v_who, 'map_team',
       case when v_who = 'Mitglied' then t.ours_strong > 0 and t.ours_pale > 0 else t.n = 0 end,
       format('zeilen=%s eigene_kräftig=%s eigene_blass=%s umkämpft=%s fremd_mit_minuten=%s',
              t.n, t.ours_strong, t.ours_pale, t.contested, t.foreign_with_minutes)),
      (v_who, 'ranking_team: fünf Teams mit Punkten, kleine ohne Namen, Sammelteam außer Konkurrenz',
       v_rt.ranked = 5 and v_rt.hidden = v_small - case when v_who = 'Mitglied' and v_member_small then 1 else 0 end
         and v_rt.open_outside = 1,
       v_rt.list),
      (v_who, 'ranking_person: gefüllt',
       v_rp.n >= 20 and v_rp.top > 0 and (v_who = 'Frisch' or v_rp.me = 1),
       format('zeilen=%s eigene=%s höchste=%s', v_rp.n, v_rp.me, v_rp.top));
  end loop;

  -- „Umkämpft“ sieht nur das Team auf der eigenen Teamkarte: je Team ein Mitglied fragen.
  for v_user in
    select distinct on (tm.team_id) tm.user_id
    from game.team_member tm
    join game.team te on te.id = tm.team_id and not te.is_open
    where tm.challenge_id = v_ch.id and tm.until is null
    order by tm.team_id, tm.user_id
  loop
    perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
    set local role authenticated;
    select array_agg(tile_key) into v_keys from public.map_team where challenge_id = v_ch.id and contested;
    reset role;
    v_contested := v_contested || coalesce(v_keys, '{}');
  end loop;
  select count(distinct x) into v_n from unnest(v_contested) x;
  insert into _check (who, name, ok, detail) values
    ('Alle Teams', 'map_team: mindestens drei umkämpfte Kacheln', v_n >= 3, format('umkämpft=%s', v_n));

  perform set_config('request.jwt.claims', '', true);

  -- Haben die Regelfunktionen mit den Zeitpunkten in der Vergangenheit richtig gerechnet?
  -- Nachgerechnet aus den Tabellen, unabhängig von der Reihenfolge beim Auffrischen.

  -- Topf jeder Wertung: aus der vorigen Wertung der Kachel (danach pot_after_score) oder dem Start (pot_start).
  select count(*) filter (where s.pot <> game.pot_at(
           case when s.prev_at is null then (v_ch.rules ->> 'pot_start')::numeric
                else (v_ch.rules ->> 'pot_after_score')::numeric end,
           coalesce(s.prev_at, v_ch.starts_at), s.scored_at, v_ch.rules)),
         count(*)
  into v_n, v_total
  from (select sc.pot, sc.scored_at,
               lag(sc.scored_at) over (partition by sc.tile_key order by sc.scored_at) as prev_at
        from game.score sc where sc.challenge_id = v_ch.id) s;
  insert into _check (who, name, ok, detail) values
    ('Regeln', 'Topf jeder Wertung passt zur vorigen Wertung', v_n = 0 and v_total > 0,
     format('wertungen=%s abweichend=%s', v_total, v_n));

  -- Zustand je Kachel: zuletzt gewertet, Teamfarbe und „umkämpft“ wie game.update_owner zum Zeitpunkt der
  -- letzten Wertung. Der öffentliche Stand ist gleich, weil jede Runde länger als foreign_delay zurückliegt.
  with last as (
    select distinct on (sc.tile_key) sc.tile_key, sc.scored_at
    from game.score sc where sc.challenge_id = v_ch.id
    order by sc.tile_key, sc.scored_at desc
  ),
  mins as (
    select l.tile_key, m.team_id, m.n,
           rank() over (partition by l.tile_key order by m.n desc) as rk,
           max(m.n) over (partition by l.tile_key) as top
    from last l
    cross join lateral game.team_minutes(v_ch.id, l.scored_at - game.secs(v_ch.rules, 'team_window'), l.scored_at) m
    where m.tile_key = l.tile_key
  ),
  expect as (
    select l.tile_key, l.scored_at,
           (select array_agg(m.team_id) from mins m where m.tile_key = l.tile_key and m.rk = 1) as leaders,
           coalesce((select count(*) > 1 and (array_agg(m.n order by m.n desc))[2]
                       >= (array_agg(m.n order by m.n desc))[1] * (v_ch.rules ->> 'contested_ratio')::numeric
                     from mins m where m.tile_key = l.tile_key), false) as contested
    from last l
  )
  select count(*) filter (where st.last_scored_at is distinct from e.scored_at) as bad_time,
         count(*) filter (where (e.leaders is null and st.team_id is distinct from game.open_team(v_ch.id))
                             or (e.leaders is not null and not coalesce(st.team_id = any (e.leaders), false))) as bad_owner,
         count(*) filter (where st.contested <> e.contested) as bad_contested,
         count(*) filter (where st.public_last_scored_at is distinct from st.last_scored_at
                             or st.public_team_id is distinct from st.team_id) as bad_public,
         count(*) as tiles
  into p
  from expect e join game.tile_state st on st.challenge_id = v_ch.id and st.tile_key = e.tile_key;
  insert into _check (who, name, ok, detail) values
    ('Regeln', 'Zuletzt gewertet, Teamfarbe und umkämpft wie zur letzten Wertung',
     p.bad_time = 0 and p.bad_owner = 0 and p.bad_contested = 0 and p.tiles > 0,
     format('kacheln=%s abweichend: zeit=%s farbe=%s umkämpft=%s', p.tiles, p.bad_time, p.bad_owner, p.bad_contested)),
    ('Regeln', 'Öffentlicher Stand gleich dem eigenen (nach foreign_delay)', p.bad_public = 0,
     format('abweichend=%s', p.bad_public));

  -- Wertung erst ab der Mindestzeit des Tages, eine je Person, Kachel und Tag (die Tabelle erzwingt das).
  select count(*) into v_n
  from game.score sc
  where sc.challenge_id = v_ch.id
    and (sc.day <> game.local_day(v_ch.timezone, sc.scored_at)
         or (select coalesce(sum(cm.seconds), 0) from game.collect_minute cm
             where cm.challenge_id = v_ch.id and cm.user_id = sc.user_id and cm.tile_key = sc.tile_key
               and cm.minute >= game.day_start(v_ch.timezone, sc.day) and cm.minute <= sc.scored_at)
            < (v_ch.rules ->> 'min_tile_seconds')::double precision);
  insert into _check (who, name, ok, detail) values
    ('Regeln', 'Jede Wertung erst nach der Mindestzeit am selben Tag', v_n = 0, format('abweichend=%s', v_n));

  -- Runden: zwischen Start und jetzt, tagsüber, gezählt, je Person ohne Überschneidung.
  select count(*) filter (where rd.started_at < v_ch.starts_at or rd.ended_at > now()) as outside,
         count(*) filter (where extract(hour from rd.started_at at time zone v_ch.timezone) not between 7 and 19) as night,
         count(*) filter (where rd.status <> 'counted') as not_counted,
         count(*) filter (where exists (
           select 1 from game.round o
           where o.challenge_id = rd.challenge_id and o.user_id = rd.user_id and o.id <> rd.id
             and o.started_at < rd.ended_at and rd.started_at < o.ended_at)) as overlapping,
         count(*) as rounds
  into t
  from game.round rd where rd.challenge_id = v_ch.id;
  insert into _check (who, name, ok, detail) values
    ('Regeln', 'Runden zwischen Start und jetzt, tagsüber, gezählt, ohne Überschneidung',
     t.outside = 0 and t.night = 0 and t.not_counted = 0 and t.overlapping = 0 and t.rounds > 0,
     format('runden=%s außerhalb=%s nachts=%s nicht_gezählt=%s überschneidend=%s',
            t.rounds, t.outside, t.night, t.not_counted, t.overlapping));
end
$demo$;

select n, who, name, ok, detail from _check order by n;

rollback;
