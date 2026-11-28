-- Frischt die Demo-Challenge auf: zwei Wochen Spiel, relativ zu jetzt, entstanden über die
-- Regelfunktionen des Servers.
--
-- 1. Löscht alle Runden, Sammelminuten und Wertungen der Demo-Challenge, auch die echter
--    Mitspielender. Teams und Mitgliedschaften bleiben, auch die echter Konten.
-- 2. Setzt Start auf jetzt minus 14 Tage und Ende auf jetzt plus 21 Tage und rechnet jede Kachel
--    mit game.recompute_tile neu (ohne Wertungen: Starttopf seit dem Start, keine Teamfarbe).
-- 3. Plant Besuche je Kachel (Reviere der Teams, Grenzen, Landhaus, Ränder), bündelt sie zu
--    Runden der Demo-Konten und spielt sie in zeitlicher Reihenfolge nach, so wie send_track es
--    tut: game.add_collect schreibt die Sammelminuten, ab min_tile_seconds am Tag wertet
--    game.score_tile die Kachel (Topf, Lagefaktor, game.update_owner für Teamfarbe und
--    „umkämpft“, game.release_due für die öffentliche Karte). Zum Schluss werden die Runden
--    gezählt wie mit finish_round, nur ohne Sackfoto.
--
-- Lage und Abstände kommen aus den Kacheln der Challenge in der Datenbank. Die Reviere stehen als
-- Richtung und Abstand vom Mittelpunkt hier, nie als Koordinaten. Zufall über md5 der Kachel, so
-- entsteht bei jedem Auffrischen dasselbe Bild, nur zu anderen Uhrzeiten.
--
-- Aufruf über scripts/demo.sh auffrischen. Alles in einer Transaktion.

begin;
set local search_path = game, extensions, public, pg_temp;

-- Gleichverteilt in [0, 1), fest je Text.
create function pg_temp.demo_rand(p text) returns double precision
language sql immutable
as $$ select ('x' || lpad(substr(md5(p), 1, 12), 16, '0'))::bit(64)::bigint / 281474976710656.0 $$;

-- Altersbereiche der Runden in Tagen vor jetzt. Mit den Regeln aus supabase/demo/rules.json
-- (kräftig 3 Tage, offen nach 7, Topf 1 je Tag ab 15, Fenster 7 Tage) ergibt das:
--   strong  0,1–2,2  kräftige Teamfarbe
--   pale    3,6–6,2  blasse Teamfarbe, und mit strong zusammen im Fenster für „umkämpft“
--   small   7,8–10,5 wieder offen, kleiner Topf (unter 40 % von pot_max)
--   early  10,6–13,2 erste Runde nach dem Start, danach offen mit kleinem bis mittlerem Topf
-- Wer abends oder nachts läge, rückt auf den frühen Abend davor, höchstens 0,6 Tage; die
-- Bereiche halten dafür Abstand zu den Grenzen.
create temp table demo_bucket (bucket text primary key, ord integer, lo double precision, hi double precision) on commit drop;
insert into demo_bucket values
  ('early', 1, 10.6, 13.2), ('small', 2, 7.8, 10.5), ('pale', 3, 3.6, 6.2), ('strong', 4, 0.1, 2.2);

create temp table demo_team (team_id uuid, name text, ord integer, scale double precision,
                             home extensions.geography) on commit drop;
create temp table demo_member (team_id uuid, user_id uuid, n integer, cnt integer) on commit drop;
create temp table demo_tile (tile_key text primary key, az double precision, d_center double precision,
                             team_a uuid, team_b uuid, rel_a double precision, ratio double precision,
                             kind text) on commit drop;
create temp table demo_visit (tile_key text, actor uuid, bucket text, lane integer, minutes double precision) on commit drop;
create temp table demo_session (sid integer primary key, actor uuid, bucket text, lane integer, no integer,
                                user_id uuid, start_at timestamptz, seconds double precision,
                                duration interval, round_id uuid) on commit drop;
create temp table demo_seg (sid integer, rn integer, tile_key text, seconds double precision, gap double precision,
                            seg_from timestamptz, seg_to timestamptz) on commit drop;
create temp table demo_out (n serial, what text, value text) on commit drop;

do $demo$
declare
  v_leader uuid;
  v_ch game.challenge;
  v_rules jsonb;
  v_now timestamptz := date_trunc('second', now());
  v_open uuid;
  v_key text;
  v_min double precision;
  v_round_min double precision;
  v_daily double precision;
  v_cap double precision;
  v_secs double precision;
  v_day date;
  v_count integer;
  v_scores integer := 0;
  v_hour double precision;
  r record;
  v_prev_user uuid;
  v_prev_start timestamptz;
  v_prev_end timestamptz;
  v_start timestamptz;
begin
  select id into v_leader from auth.users where email = 'demo-leitung@demo.stadtsammeln.invalid';
  select count(*) into v_count from game.challenge where created_by = v_leader;
  if v_leader is null or v_count <> 1 then
    raise exception 'Keine Demo-Challenge gefunden (erst scripts/demo.sh anlegen).';
  end if;
  select * into v_ch from game.challenge where created_by = v_leader;
  v_open := game.open_team(v_ch.id);

  -- 1. Spieldaten löschen. score, collect_minute und track_point hängen per Kaskade an round.
  delete from game.round where challenge_id = v_ch.id;
  delete from game.collect_minute where challenge_id = v_ch.id;
  delete from game.score where challenge_id = v_ch.id;

  -- 2. Zeitraum relativ zu jetzt, Kacheln auf den Anfang.
  update game.challenge
  set starts_at = v_now - interval '14 days', ends_at = v_now + interval '21 days', status = 'running'
  where id = v_ch.id
  returning * into v_ch;
  v_rules := v_ch.rules;
  v_min := (v_rules ->> 'min_tile_seconds')::double precision;
  v_round_min := (v_rules ->> 'round_min')::double precision;
  v_daily := (v_rules ->> 'daily_max_seconds')::double precision;

  for v_key in select tile_key from game.tile where challenge_id = v_ch.id order by tile_key loop
    perform game.recompute_tile(v_ch.id, v_key);
  end loop;

  -- 3a. Reviere: Heimat jedes Teams als Richtung (Grad von Nord) und Abstand vom Mittelpunkt.
  -- scale > 1 macht das Revier größer (gewichteter Abstand), passend zur Teamgröße.
  insert into demo_team (team_id, name, ord, scale, home)
  select t.id, d.name, d.ord, d.scale, st_project(v_ch.center, d.dist, radians(d.az))
  from (values
    ('Grüne Füchse',   1,  10.0, 470.0, 0.90),
    ('Krümelkommando', 2,  82.0, 500.0, 0.80),
    ('Sack & Pack',    3, 154.0, 480.0, 1.05),
    ('Lippe-Libellen', 4, 226.0, 480.0, 1.00),
    ('Zangenbande',    5, 298.0, 470.0, 1.15)
  ) d(name, ord, az, dist, scale)
  join game.team t on t.challenge_id = v_ch.id and t.name = d.name;
  if (select count(*) from demo_team) <> 5 then
    raise exception 'Es fehlen Demo-Teams (gefunden: %).', (select count(*) from demo_team);
  end if;

  -- Nur Demo-Konten spielen nach, echte Mitglieder nicht.
  insert into demo_member (team_id, user_id, n, cnt)
  select tm.team_id, tm.user_id,
         (row_number() over (partition by tm.team_id order by u.email) - 1)::integer,
         (count(*) over (partition by tm.team_id))::integer
  from game.team_member tm
  join auth.users u on u.id = tm.user_id
  where tm.challenge_id = v_ch.id and tm.until is null
    and u.email ~ '^demo-[0-9]+@demo\.stadtsammeln\.invalid$';

  -- 3b. Kacheln: nächstes und zweitnächstes Revier, Abstand zum Mittelpunkt.
  insert into demo_tile (tile_key, az, d_center, team_a, team_b, rel_a, ratio)
  select t.tile_key,
         coalesce(degrees(st_azimuth(v_ch.center, t.center)), 0),
         st_distance(v_ch.center, t.center),
         a.team_id, b.team_id, a.rel, a.rel / nullif(b.rel, 0)
  from game.tile t
  cross join lateral (
    select dt.team_id, st_distance(dt.home, t.center) / dt.scale as rel
    from demo_team dt order by 2 limit 1
  ) a
  cross join lateral (
    select dt.team_id, st_distance(dt.home, t.center) / dt.scale as rel
    from demo_team dt order by 2 offset 1 limit 1
  ) b
  where t.challenge_id = v_ch.id and t.playable;

  -- Art der Kachel:
  --   landhaus   Mitte und erster Ring, nur Einzelne aus dem offenen Team → „gesäubert“
  --   contested  nahe der Grenze zweier Reviere, beide Teams im Fenster → „umkämpft“
  --   core       Kern des Reviers → kräftig
  --   mid        um den Kern → blass
  --   outer      Rand des Reviers → wieder offen mit kleinem Topf
  --   wild       nie gewertet → offen mit großem Topf (am Rand und als Lücken in den Revieren),
  --              ein Teil davon „cared“ (gesäubert)
  update demo_tile set kind = case
    when d_center < 160 then 'landhaus'
    when ratio > 0.86 and rel_a < 430 then 'contested'
    when rel_a < 260 then case when pg_temp.demo_rand('k' || tile_key) < 0.12 then 'mid'
                               when pg_temp.demo_rand('k' || tile_key) > 0.94 then 'wild'
                               else 'core' end
    when rel_a < 420 then case when pg_temp.demo_rand('k' || tile_key) < 0.15 then 'core'
                               when pg_temp.demo_rand('k' || tile_key) > 0.92 then 'outer'
                               when pg_temp.demo_rand('k' || tile_key) > 0.82 then 'wild'
                               else 'mid' end
    when rel_a < 600 then case when pg_temp.demo_rand('k' || tile_key) < 0.3 then 'wild' else 'outer' end
    else 'wild'
  end;
  update demo_tile set kind = 'cared' where kind = 'wild' and pg_temp.demo_rand('c' || tile_key) < 0.2;

  -- 3c. Besuche: Kachel, Team (beim offenen Team das offene Team), Altersbereich, Spur, Minuten.
  -- Die Spur trennt Runden desselben Teams im selben Altersbereich.
  insert into demo_visit (tile_key, actor, bucket, lane, minutes)
  -- Kern: erste Runde, oft eine zweite, immer eine frische; manchmal eine zweite Person,
  -- manchmal nur zwei Minuten (Teamminuten ohne Wertung).
  select tile_key, team_a, 'early', 0, 4 + 3 * pg_temp.demo_rand('e1' || tile_key)
  from demo_tile where kind = 'core' and pg_temp.demo_rand('e0' || tile_key) < 0.8
  union all
  select tile_key, team_a, 'pale', 0, 3 + 3 * pg_temp.demo_rand('p1' || tile_key)
  from demo_tile where kind = 'core' and pg_temp.demo_rand('p0' || tile_key) < 0.5
  union all
  select tile_key, team_a, 'strong', 0, 4 + 4 * pg_temp.demo_rand('s1' || tile_key)
  from demo_tile where kind = 'core'
  union all
  select tile_key, team_a, 'strong', 1, 3 + 2 * pg_temp.demo_rand('s3' || tile_key)
  from demo_tile where kind = 'core' and pg_temp.demo_rand('s2' || tile_key) < 0.35
  union all
  select tile_key, team_a, 'strong', 2, 2
  from demo_tile where kind = 'core' and pg_temp.demo_rand('x0' || tile_key) < 0.15
  -- Um den Kern: erste Runde, zuletzt vor drei bis sechs Tagen.
  union all
  select tile_key, team_a, 'early', 0, 4 + 3 * pg_temp.demo_rand('e1' || tile_key)
  from demo_tile where kind = 'mid' and pg_temp.demo_rand('e0' || tile_key) < 0.6
  union all
  select tile_key, team_a, 'pale', 0, 4 + 3 * pg_temp.demo_rand('p1' || tile_key)
  from demo_tile where kind = 'mid'
  -- Rand: einmal, vor gut einer oder knapp zwei Wochen.
  union all
  select tile_key, team_a, case when pg_temp.demo_rand('o0' || tile_key) < 0.35 then 'early' else 'small' end, 0,
         3 + 3 * pg_temp.demo_rand('o1' || tile_key)
  from demo_tile where kind = 'outer'
  -- Grenze: beide Teams zweimal im Fenster, das zweite etwas kürzer.
  union all
  select tile_key, team_a, 'early', 0, 4 + 3 * pg_temp.demo_rand('e1' || tile_key)
  from demo_tile where kind = 'contested' and pg_temp.demo_rand('e0' || tile_key) < 0.5
  union all
  select tile_key, team_a, 'pale', 0, 5 + 2 * pg_temp.demo_rand('ca1' || tile_key)
  from demo_tile where kind = 'contested'
  union all
  select tile_key, team_a, 'strong', 0, 5 + 2 * pg_temp.demo_rand('ca2' || tile_key)
  from demo_tile where kind = 'contested'
  union all
  select tile_key, team_b, 'pale', 1, 4 + 2 * pg_temp.demo_rand('cb1' || tile_key)
  from demo_tile where kind = 'contested'
  union all
  select tile_key, team_b, 'strong', 1, 4 + 2 * pg_temp.demo_rand('cb2' || tile_key)
  from demo_tile where kind = 'contested'
  -- Landhaus: Einzelne ohne Team, meist frisch, ein paar Kacheln nur blass.
  union all
  select tile_key, v_open, 'early', 0, 4 + 2 * pg_temp.demo_rand('le' || tile_key)
  from demo_tile where kind = 'landhaus' and pg_temp.demo_rand('l0' || tile_key) < 0.6
  union all
  select tile_key, v_open, 'pale', 0, 3 + 3 * pg_temp.demo_rand('lp1' || tile_key)
  from demo_tile where kind = 'landhaus'
    and (pg_temp.demo_rand('lp' || tile_key) < 0.3 or pg_temp.demo_rand('lp2' || tile_key) < 0.5)
  union all
  select tile_key, v_open, 'strong', 0, 3 + 3 * pg_temp.demo_rand('ls1' || tile_key)
  from demo_tile where kind = 'landhaus' and pg_temp.demo_rand('lp' || tile_key) >= 0.3
  union all
  select tile_key, v_open, 'strong', 1, 3 + 2 * pg_temp.demo_rand('ls3' || tile_key)
  from demo_tile where kind = 'landhaus' and pg_temp.demo_rand('lp' || tile_key) >= 0.3
    and pg_temp.demo_rand('ls2' || tile_key) < 0.5
  -- Draußen gesäubert: Einzelne ohne Team.
  union all
  select tile_key, v_open, case when pg_temp.demo_rand('c1' || tile_key) < 0.5 then 'strong' else 'pale' end, 0,
         3 + 3 * pg_temp.demo_rand('c2' || tile_key)
  from demo_tile where kind = 'cared';

  -- 3d. Runden: je Team, Altersbereich und Spur die Kacheln rund um den Mittelpunkt sortiert,
  -- fünf hintereinander sind eine Runde.
  insert into demo_session (sid, actor, bucket, lane, no)
  select row_number() over (order by actor, bucket, lane, no)::integer, actor, bucket, lane, no
  from (
    select distinct v.actor, v.bucket, v.lane,
           ((row_number() over (partition by v.actor, v.bucket, v.lane order by t.az, t.d_center, t.tile_key) - 1) / 5)::integer as no
    from demo_visit v join demo_tile t on t.tile_key = v.tile_key
  ) s;

  insert into demo_seg (sid, rn, tile_key, seconds, gap)
  select s.sid,
         (row_number() over (partition by s.sid order by t.az, t.d_center, t.tile_key))::integer,
         v.tile_key,
         round(v.minutes * 60 + 25 * pg_temp.demo_rand('j' || v.tile_key || v.bucket || v.lane || v.actor)),
         round(40 + 80 * pg_temp.demo_rand('g' || v.tile_key || v.bucket || v.lane || v.actor))
  from (
    select v.*, ((row_number() over (partition by v.actor, v.bucket, v.lane order by t.az, t.d_center, t.tile_key) - 1) / 5)::integer as no
    from demo_visit v join demo_tile t on t.tile_key = v.tile_key
  ) v
  join demo_tile t on t.tile_key = v.tile_key
  join demo_session s on s.actor = v.actor and s.bucket = v.bucket and s.lane = v.lane and s.no = v.no;

  -- Person, Dauer und Beginn je Runde.
  update demo_session s
  set user_id = m.user_id,
      seconds = x.seconds,
      duration = make_interval(secs => 60 + x.total),
      start_at = v_now - make_interval(secs => 86400 * (b.lo + (b.hi - b.lo)
                   * pg_temp.demo_rand('t' || s.actor || s.bucket || s.lane || s.no)))
  from demo_bucket b,
       (select sid, sum(seconds) as seconds, sum(seconds + gap) as total from demo_seg group by sid) x,
       demo_member m
  where b.bucket = s.bucket and x.sid = s.sid and m.team_id = s.actor
    and m.n = floor(m.cnt * pg_temp.demo_rand('u' || s.actor || s.bucket || s.lane || s.no))::integer;

  -- Zu kurze Runden zählen im Spiel nicht (round_min), sie entfallen.
  delete from demo_seg g using demo_session s where s.sid = g.sid and s.seconds < v_round_min;
  delete from demo_session where seconds < v_round_min or user_id is null;

  -- Tagsüber sammeln: Wer nach 19 Uhr oder vor 8 Uhr läge, rückt auf den frühen Abend davor.
  for r in select sid, start_at from demo_session loop
    v_hour := extract(epoch from (r.start_at at time zone v_ch.timezone)::time) / 3600.0;
    if v_hour >= 19 then
      update demo_session set start_at = start_at - make_interval(secs => (v_hour - 17.5) * 3600) where sid = r.sid;
    elsif v_hour < 8 then
      update demo_session
      set start_at = start_at - make_interval(secs => (v_hour + 6 + 0.5 * pg_temp.demo_rand('n' || r.sid)) * 3600)
      where sid = r.sid;
    end if;
  end loop;

  -- Eine Person sammelt nie an zwei Orten zugleich: Überschneidungen rücken hinter die vorige Runde,
  -- und wo das zu nah an jetzt käme, davor.
  v_prev_user := null;
  for r in select sid, user_id, start_at, duration from demo_session order by user_id, start_at, sid loop
    if r.user_id is distinct from v_prev_user then
      v_prev_user := r.user_id;
      v_prev_start := r.start_at;
      v_prev_end := r.start_at + r.duration;
      continue;
    end if;
    v_start := r.start_at;
    if v_start < v_prev_end + interval '15 minutes' then
      v_start := v_prev_end + interval '15 minutes';
      if v_start + r.duration > v_now - interval '10 minutes' then
        v_start := v_prev_start - r.duration - interval '15 minutes';
      end if;
      update demo_session set start_at = v_start where sid = r.sid;
    end if;
    v_prev_start := least(v_prev_start, v_start);
    v_prev_end := greatest(v_prev_end, v_start + r.duration);
  end loop;

  -- Abschnitte hintereinander, mit kurzen Wegen dazwischen.
  update demo_seg g
  set seg_from = s.start_at + interval '60 seconds' + make_interval(secs => o.offs),
      seg_to = s.start_at + interval '60 seconds' + make_interval(secs => o.offs + g.seconds)
  from demo_session s,
       (select sid, rn, coalesce(sum(seconds + gap) over (partition by sid order by rn
                                 rows between unbounded preceding and 1 preceding), 0) as offs
        from demo_seg) o
  where s.sid = g.sid and o.sid = g.sid and o.rn = g.rn;

  update demo_session set round_id = gen_random_uuid();

  insert into game.round (id, challenge_id, user_id, team_id, started_at, ended_at, end_reason, status,
                          collect_seconds, last_active_at)
  select s.round_id, v_ch.id, s.user_id, s.actor, s.start_at,
         (select max(g.seg_to) from demo_seg g where g.sid = s.sid) + interval '60 seconds',
         'user', 'awaiting_photo', 0,
         (select max(g.seg_to) from demo_seg g where g.sid = s.sid)
  from demo_session s;

  -- 3e. Nachspielen in zeitlicher Reihenfolge, wie send_track: Sammelzeit, dann Wertung ab der
  -- Mindestzeit des Tages, höchstens eine je Person, Kachel und Tag.
  for r in
    select g.tile_key, g.seg_from, g.seg_to, s.user_id, s.actor as team_id, s.round_id
    from demo_seg g join demo_session s on s.sid = g.sid
    order by g.seg_to, s.sid
  loop
    v_day := game.local_day(v_ch.timezone, r.seg_to);
    select greatest(0, v_daily - coalesce(sum(cm.seconds), 0)) into v_cap
    from game.collect_minute cm
    where cm.challenge_id = v_ch.id and cm.user_id = r.user_id
      and cm.minute >= game.day_start(v_ch.timezone, v_day) and cm.minute < game.day_start(v_ch.timezone, v_day + 1);
    perform game.add_collect(v_ch.id, r.user_id, r.team_id, r.round_id, r.tile_key, r.seg_from, r.seg_to, v_cap);

    select coalesce(sum(cm.seconds), 0) into v_secs
    from game.collect_minute cm
    where cm.challenge_id = v_ch.id and cm.user_id = r.user_id and cm.tile_key = r.tile_key
      and cm.minute >= game.day_start(v_ch.timezone, v_day) and cm.minute < game.day_start(v_ch.timezone, v_day + 1);
    if v_secs >= v_min and not exists (
      select 1 from game.score s
      where s.challenge_id = v_ch.id and s.user_id = r.user_id and s.tile_key = r.tile_key and s.day = v_day
    ) then
      if game.score_tile(v_ch.id, r.tile_key, r.user_id, r.team_id, r.round_id, r.seg_to) is not null then
        v_scores := v_scores + 1;
      end if;
    end if;
  end loop;

  -- 3f. Abschluss wie finish_round: Runde zählt, Wertungen gültig. Ein Sackfoto gibt es in der Demo nicht.
  update game.round rd
  set status = 'counted',
      collect_seconds = coalesce((select sum(cm.seconds) from game.collect_minute cm where cm.round_id = rd.id), 0),
      bags = (array[0.5, 1, 1, 1, 2, 2, 3])[1 + floor(7 * pg_temp.demo_rand('b' || s.sid || s.actor))::integer],
      destination = case when pg_temp.demo_rand('d' || s.sid || s.actor) < 0.75 then 'home_bin' else 'pickup' end,
      finished_at = rd.ended_at + interval '3 minutes'
  from demo_session s
  where s.round_id = rd.id;
  update game.score set valid = true where challenge_id = v_ch.id;

  insert into demo_out (what, value) values
    ('Challenge', v_ch.name || ' · Code ' || v_ch.invite_code),
    ('Zeitraum', to_char(v_ch.starts_at at time zone v_ch.timezone, 'DD.MM. HH24:MI') || ' bis '
                 || to_char(v_ch.ends_at at time zone v_ch.timezone, 'DD.MM. HH24:MI')),
    ('Runden', (select count(*) from game.round where challenge_id = v_ch.id)::text),
    ('Wertungen', v_scores::text),
    ('Kacheln je Art', (select string_agg(kind || ' ' || n, ', ' order by kind)
                        from (select kind, count(*) n from demo_tile group by kind) k));
end
$demo$;

select what, value from demo_out order by n;

commit;
