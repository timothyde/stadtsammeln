-- Frischt die Demo-Challenge auf: zwei Wochen Spiel in ganz Werne, relativ zu jetzt, entstanden
-- über die Regelfunktionen des Servers.
--
-- 1. Löscht alle Runden, Sammelminuten und Wertungen der Demo-Challenge, auch die echter
--    Mitspielender. Teams und Mitgliedschaften bleiben, auch die echter Konten.
-- 2. Setzt Start auf jetzt minus 14 Tage und Ende auf jetzt plus 21 Tage und rechnet jede spielbare
--    Kachel mit game.recompute_tile neu (ohne Wertungen: Starttopf seit dem Start, keine Teamfarbe).
-- 3. Legt Reviere fest (zwei Teams am Treffpunkt, eins in der Ortsmitte, zwei Teams und vier
--    Einzelne an den dichtesten Stellen der Stadt), plant Besuche je Kachel, bündelt sie zu Runden
--    der Demo-Konten und spielt sie in zeitlicher Reihenfolge nach, so wie send_track es tut:
--    game.add_collect schreibt die Sammelminuten, ab min_tile_seconds am Tag wertet
--    game.score_tile die Kachel (Topf, Lagefaktor, game.update_owner für Teamfarbe und
--    „umkämpft“, game.release_due für die öffentliche Karte). Zum Schluss werden die Runden
--    gezählt wie mit finish_round, nur ohne Sackfoto.
--
-- Treffpunkt ist der Ort, von dem aus die Demo gemeinsam gespielt wird (das Landhaus). Er steht in
-- app_metadata.meeting_point von demo-leitung, gesetzt von scripts/demo.sh anlegen. Alle Lagen
-- kommen aus der Datenbank (Treffpunkt, Mittelpunkt der Challenge, Kacheln), hier stehen nur
-- Abstände. Zufall über md5 der Kachel, so entsteht bei jedem Auffrischen dasselbe Bild, nur zu
-- anderen Uhrzeiten.
--
-- Aufruf über scripts/demo.sh auffrischen. Alles in einer Transaktion.

begin;
set local search_path = game, extensions, public, pg_temp;

-- Gleichverteilt in [0, 1), fest je Text.
create function pg_temp.demo_rand(p text) returns double precision
language sql immutable
as $$ select ('x' || lpad(substr(md5(p), 1, 12), 16, '0'))::bit(64)::bigint / 281474976710656.0 $$;

-- Altersbereiche der Runden in Tagen vor jetzt. Gewählt für die früheren Demo-Regeln (kräftig 3 Tage,
-- offen nach 7, Fenster 7 Tage):
--   strong  0,1–2,2  kräftige Teamfarbe
--   pale    3,6–6,2  blasse Teamfarbe, und mit strong zusammen im Fenster für „umkämpft“
--   small   7,8–10,5 wieder offen, kleiner Topf (unter 40 % von pot_max)
--   early  10,6–13,2 erste Runde nach dem Start, danach offen mit kleinem bis mittlerem Topf
-- Seit 28.11.2026 gelten die Regeln der Kommune (kräftig 7 Tage, offen nach 15, Topf 2 je Tag ab 15,
-- Fenster 15 Tage). Dann sind strong und pale kräftig, small und early blass, und nach zwei Wochen
-- ist keine Kachel eines Reviers wieder offen, wie in einer echten Challenge nach zwei Wochen.
-- Wer abends oder nachts läge, rückt auf den frühen Abend davor, höchstens 0,6 Tage; die
-- Bereiche halten dafür Abstand zu den Grenzen.
create temp table demo_bucket (bucket text primary key, ord integer, lo double precision, hi double precision) on commit drop;
insert into demo_bucket values
  ('early', 1, 10.6, 13.2), ('small', 2, 7.8, 10.5), ('pale', 3, 3.6, 6.2), ('strong', 4, 0.1, 2.2);

-- Heimat eines Teams (home_no 1–5) oder einer einzelnen Person ohne Team (6–9).
create temp table demo_home (home_no integer primary key, team_id uuid, scale double precision,
                             member_user uuid, home extensions.geography, tiles integer) on commit drop;
create temp table demo_member (team_id uuid, user_id uuid, n integer, cnt integer) on commit drop;
create temp table demo_dense (tile_key text primary key, center extensions.geography, n integer) on commit drop;
create temp table demo_tile (tile_key text primary key, center extensions.geography,
                             home_a integer, home_b integer, rel_a double precision, ratio double precision,
                             kind text) on commit drop;
create temp table demo_visit (vid serial primary key, tile_key text, home_no integer, actor uuid, bucket text,
                              lane integer, minutes double precision) on commit drop;
create temp table demo_order (vid integer primary key, home_no integer, bucket text, lane integer,
                              tile_key text, no integer, rn integer) on commit drop;
create temp table demo_session (sid integer primary key, home_no integer, actor uuid, bucket text, lane integer,
                                no integer, user_id uuid, start_at timestamptz, seconds double precision,
                                duration interval, round_id uuid) on commit drop;
create temp table demo_seg (sid integer, rn integer, tile_key text, seconds double precision, gap double precision,
                            seg_from timestamptz, seg_to timestamptz) on commit drop;
create temp table demo_out (n serial, what text, value text) on commit drop;

do $demo$
declare
  v_leader uuid;
  v_meta jsonb;
  v_meet extensions.geography;
  v_toward double precision;
  v_ch game.challenge;
  v_rules jsonb;
  v_now timestamptz := date_trunc('second', now());
  v_open uuid;
  v_key text;
  v_min double precision;
  v_round_min double precision;
  v_daily double precision;
  v_scale double precision;
  v_cap double precision;
  v_secs double precision;
  v_day date;
  v_count integer;
  v_scores integer := 0;
  v_hour double precision;
  v_delay double precision;
  v_home extensions.geography;
  r record;
  v_prev_user uuid;
  v_prev_start timestamptz;
  v_prev_end timestamptz;
  v_start timestamptz;
begin
  select id, raw_app_meta_data into v_leader, v_meta
  from auth.users where email = 'demo-leitung@demo.stadtsammeln.invalid';
  select count(*) into v_count from game.challenge where created_by = v_leader;
  if v_leader is null or v_count <> 1 then
    raise exception 'Keine Demo-Challenge gefunden (erst scripts/demo.sh anlegen).';
  end if;
  if v_meta -> 'meeting_point' ->> 'lat' is null then
    raise exception 'Treffpunkt fehlt in app_metadata.meeting_point von demo-leitung (scripts/demo.sh anlegen setzt ihn).';
  end if;
  v_meet := st_setsrid(st_makepoint((v_meta -> 'meeting_point' ->> 'lon')::double precision,
                                    (v_meta -> 'meeting_point' ->> 'lat')::double precision), 4326)::geography;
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
  -- Die Minuten der Besuche (3c) sind für 3 Minuten Mindestzeit gewählt; bei längerer Mindestzeit
  -- (Kommune: 10 Minuten) wachsen sie mit, damit Wertungen und „nur Teamminuten“ erhalten bleiben.
  v_scale := greatest(1, v_min / 180);
  v_delay := coalesce((v_ch.rules ->> 'foreign_delay')::double precision, 0);

  for v_key in select tile_key from game.tile where challenge_id = v_ch.id and playable order by tile_key loop
    perform game.recompute_tile(v_ch.id, v_key);
  end loop;

  -- Nur Demo-Konten spielen nach, echte Mitglieder nicht.
  insert into demo_member (team_id, user_id, n, cnt)
  select tm.team_id, tm.user_id,
         (row_number() over (partition by tm.team_id order by u.email) - 1)::integer,
         (count(*) over (partition by tm.team_id))::integer
  from game.team_member tm
  join auth.users u on u.id = tm.user_id
  where tm.challenge_id = v_ch.id and tm.until is null
    and u.email ~ '^demo-[0-9]+@demo\.stadtsammeln\.invalid$';

  -- 3a. Reviere. Dichte je spielbarer Kachel: spielbare Kacheln im Umkreis von 500 m.
  insert into demo_dense (tile_key, center, n)
  select t.tile_key, t.center,
         (select count(*) from game.tile u
          where u.challenge_id = v_ch.id and u.playable and st_dwithin(u.center, t.center, 500))::integer
  from game.tile t where t.challenge_id = v_ch.id and t.playable;

  -- Zwei Teams am Treffpunkt, je 350 m zur Ortsmitte hin und davon weg: Ihre Grenze läuft am
  -- Treffpunkt vorbei, dort ist es umkämpft. Die Zangenbande sitzt in der Ortsmitte.
  v_toward := coalesce(st_azimuth(v_meet, v_ch.center), 0);
  insert into demo_home (home_no, team_id, scale, home)
  select d.home_no, t.id, d.scale, d.home
  from (values
    (1, 'Grüne Füchse',   1.00, st_project(v_meet, 350, v_toward)),
    (2, 'Krümelkommando', 0.90, st_project(v_meet, 350, v_toward + pi())),
    (3, 'Zangenbande',    1.15, v_ch.center)
  ) d(home_no, name, scale, home)
  join game.team t on t.challenge_id = v_ch.id and t.name = d.name;

  -- Die übrigen Teams und die vier Einzelnen nacheinander an die dichteste Stelle, die mindestens
  -- 900 m von allen bisherigen entfernt ist.
  for r in
    select d.home_no, d.name, d.scale, d.single
    from (values (4, 'Sack & Pack', 1.05, null), (5, 'Lippe-Libellen', 1.00, null),
                 (6, null, null, 0), (7, null, null, 1), (8, null, null, 2), (9, null, null, 3)
    ) d(home_no, name, scale, single)
    order by d.home_no
  loop
    v_home := null;
    select dd.center into v_home from demo_dense dd
    where not exists (select 1 from demo_home h where st_dwithin(h.home, dd.center, 900))
    order by dd.n desc, dd.tile_key limit 1;
    if v_home is null then
      raise exception 'Kein Platz für Revier %: zu wenige spielbare Kacheln.', r.home_no;
    end if;
    insert into demo_home (home_no, team_id, scale, member_user, home)
    select r.home_no,
           case when r.name is null then v_open
                else (select id from game.team where challenge_id = v_ch.id and name = r.name) end,
           r.scale,
           (select m.user_id from demo_member m where m.team_id = v_open and m.n = r.single),
           v_home;
  end loop;
  select count(*) into v_count from demo_home where team_id is not null and (home_no <= 5 or member_user is not null);
  if v_count <> 9 then
    raise exception 'Es fehlen Demo-Teams oder Einzelne (gefunden: % von 9).', v_count;
  end if;

  -- 3b. Kacheln der Einzelnen: je sechs bis neun nächste spielbare Kacheln um ihre Heimat.
  insert into demo_tile (tile_key, center, home_a, kind)
  select distinct on (x.tile_key) x.tile_key, x.center, x.home_no, 'cared'
  from (
    select h.home_no, n.tile_key, n.center, n.d, n.k,
           6 + floor(4 * pg_temp.demo_rand('k' || h.home_no))::integer as want
    from demo_home h
    cross join lateral (
      select dd.tile_key, dd.center, st_distance(dd.center, h.home) as d,
             row_number() over (order by st_distance(dd.center, h.home), dd.tile_key) as k
      from demo_dense dd order by st_distance(dd.center, h.home), dd.tile_key limit 9
    ) n
    where h.home_no >= 6
  ) x
  where x.k <= x.want
  order by x.tile_key, x.d;

  -- Übrige Kacheln: nächstes und zweitnächstes Revier, gewichtet mit der Größe des Teams.
  insert into demo_tile (tile_key, center, home_a, home_b, rel_a, ratio)
  select dd.tile_key, dd.center, a.home_no, b.home_no, a.rel, a.rel / nullif(b.rel, 0)
  from demo_dense dd
  cross join lateral (
    select h.home_no, st_distance(h.home, dd.center) / h.scale as rel
    from demo_home h where h.home_no <= 5 order by 2, 1 limit 1
  ) a
  cross join lateral (
    select h.home_no, st_distance(h.home, dd.center) / h.scale as rel
    from demo_home h where h.home_no <= 5 order by 2, 1 offset 1 limit 1
  ) b
  where not exists (select 1 from demo_tile t where t.tile_key = dd.tile_key);

  -- Art der Kachel:
  --   cared      um die Heimat einer einzelnen Person, nur das Sammelteam („ohne Team“) → „gesäubert“
  --   contested  nahe der Grenze zweier Reviere, beide Teams im Fenster → „umkämpft“
  --   core       Kern des Reviers → kräftig
  --   mid        um den Kern → blass
  --   outer      Rand des Reviers → wieder offen mit kleinem Topf
  --   wild       nie gewertet → offen mit großem Topf (der größte Teil der Stadt und Lücken in den Revieren)
  update demo_tile set kind = case
    when ratio > 0.86 and rel_a < 480 then 'contested'
    when rel_a < 260 then case when pg_temp.demo_rand('k' || tile_key) < 0.12 then 'mid'
                               when pg_temp.demo_rand('k' || tile_key) > 0.94 then 'wild'
                               else 'core' end
    when rel_a < 420 then case when pg_temp.demo_rand('k' || tile_key) < 0.15 then 'core'
                               when pg_temp.demo_rand('k' || tile_key) > 0.92 then 'outer'
                               when pg_temp.demo_rand('k' || tile_key) > 0.82 then 'wild'
                               else 'mid' end
    when rel_a < 620 then case when pg_temp.demo_rand('k' || tile_key) < 0.3 then 'wild' else 'outer' end
    else 'wild'
  end
  where kind is null;

  -- Am Treffpunkt liegen außerhalb des Orts nur Kacheln an Straßen, zu wenige für eine Grenze mit
  -- umkämpften Kacheln. Deshalb sammeln beide Teams vom Treffpunkt an den drei nächsten.
  update demo_tile t
  set kind = 'contested',
      home_a = case when st_distance(t.center, f.home) / f.scale <= st_distance(t.center, k.home) / k.scale then 1 else 2 end,
      home_b = case when st_distance(t.center, f.home) / f.scale <= st_distance(t.center, k.home) / k.scale then 2 else 1 end
  from demo_home f, demo_home k
  where f.home_no = 1 and k.home_no = 2
    and t.tile_key in (select n.tile_key from demo_tile n where n.kind <> 'cared'
                       order by st_distance(n.center, v_meet), n.tile_key limit 3);

  update demo_home h set tiles = (select count(*) from demo_tile t where t.home_a = h.home_no and t.kind <> 'wild');

  -- 3c. Besuche: Kachel, Heimat des besuchenden Teams oder der Person, Altersbereich, Spur, Minuten.
  -- Die Spur trennt Runden desselben Teams im selben Altersbereich.
  insert into demo_visit (tile_key, home_no, bucket, lane, minutes)
  -- Kern: erste Runde, oft eine zweite, immer eine frische; manchmal eine zweite Person,
  -- manchmal nur zwei Minuten (Teamminuten ohne Wertung).
  select tile_key, home_a, 'early', 0, 4 + 3 * pg_temp.demo_rand('e1' || tile_key)
  from demo_tile where kind = 'core' and pg_temp.demo_rand('e0' || tile_key) < 0.8
  union all
  select tile_key, home_a, 'pale', 0, 3 + 3 * pg_temp.demo_rand('p1' || tile_key)
  from demo_tile where kind = 'core' and pg_temp.demo_rand('p0' || tile_key) < 0.5
  union all
  select tile_key, home_a, 'strong', 0, 4 + 4 * pg_temp.demo_rand('s1' || tile_key)
  from demo_tile where kind = 'core'
  union all
  select tile_key, home_a, 'strong', 1, 3 + 2 * pg_temp.demo_rand('s3' || tile_key)
  from demo_tile where kind = 'core' and pg_temp.demo_rand('s2' || tile_key) < 0.35
  union all
  select tile_key, home_a, 'strong', 2, 2
  from demo_tile where kind = 'core' and pg_temp.demo_rand('x0' || tile_key) < 0.15
  -- Um den Kern: erste Runde, zuletzt vor drei bis sechs Tagen.
  union all
  select tile_key, home_a, 'early', 0, 4 + 3 * pg_temp.demo_rand('e1' || tile_key)
  from demo_tile where kind = 'mid' and pg_temp.demo_rand('e0' || tile_key) < 0.6
  union all
  select tile_key, home_a, 'pale', 0, 4 + 3 * pg_temp.demo_rand('p1' || tile_key)
  from demo_tile where kind = 'mid'
  -- Rand: einmal, vor gut einer oder knapp zwei Wochen.
  union all
  select tile_key, home_a, case when pg_temp.demo_rand('o0' || tile_key) < 0.35 then 'early' else 'small' end, 0,
         3 + 3 * pg_temp.demo_rand('o1' || tile_key)
  from demo_tile where kind = 'outer'
  -- Grenze: beide Teams zweimal im Fenster, das zweite etwas kürzer.
  union all
  select tile_key, home_a, 'early', 0, 4 + 3 * pg_temp.demo_rand('e1' || tile_key)
  from demo_tile where kind = 'contested' and pg_temp.demo_rand('e0' || tile_key) < 0.5
  union all
  select tile_key, home_a, 'pale', 0, 5 + 2 * pg_temp.demo_rand('ca1' || tile_key)
  from demo_tile where kind = 'contested'
  union all
  select tile_key, home_a, 'strong', 0, 5 + 2 * pg_temp.demo_rand('ca2' || tile_key)
  from demo_tile where kind = 'contested'
  union all
  select tile_key, home_b, 'pale', 1, 4 + 2 * pg_temp.demo_rand('cb1' || tile_key)
  from demo_tile where kind = 'contested'
  union all
  select tile_key, home_b, 'strong', 1, 4 + 2 * pg_temp.demo_rand('cb2' || tile_key)
  from demo_tile where kind = 'contested'
  -- Einzelne: meist frisch, ein paar Kacheln nur blass.
  union all
  select tile_key, home_a, 'early', 0, 4 + 2 * pg_temp.demo_rand('le' || tile_key)
  from demo_tile where kind = 'cared' and pg_temp.demo_rand('l0' || tile_key) < 0.6
  union all
  select tile_key, home_a, 'pale', 0, 3 + 3 * pg_temp.demo_rand('lp1' || tile_key)
  from demo_tile where kind = 'cared'
    and (pg_temp.demo_rand('lp' || tile_key) < 0.3 or pg_temp.demo_rand('lp2' || tile_key) < 0.5)
  union all
  select tile_key, home_a, 'strong', 0, 3 + 3 * pg_temp.demo_rand('ls1' || tile_key)
  from demo_tile where kind = 'cared' and pg_temp.demo_rand('lp' || tile_key) >= 0.3
  union all
  select tile_key, home_a, 'strong', 1, 3 + 2 * pg_temp.demo_rand('ls3' || tile_key)
  from demo_tile where kind = 'cared' and pg_temp.demo_rand('lp' || tile_key) >= 0.3
    and pg_temp.demo_rand('ls2' || tile_key) < 0.5;

  update demo_visit v set actor = h.team_id from demo_home h where h.home_no = v.home_no;

  -- 3d. Runden: je Heimat, Altersbereich und Spur die Kacheln rund um die Heimat sortiert,
  -- fünf hintereinander sind eine Runde.
  insert into demo_order (vid, home_no, bucket, lane, tile_key, no, rn)
  select x.vid, x.home_no, x.bucket, x.lane, x.tile_key, ((x.rn - 1) / 5)::integer, x.rn::integer
  from (
    select v.vid, v.home_no, v.bucket, v.lane, v.tile_key,
           row_number() over (partition by v.home_no, v.bucket, v.lane
                              order by coalesce(st_azimuth(h.home, t.center), 0), st_distance(h.home, t.center), t.tile_key) as rn
    from demo_visit v
    join demo_tile t on t.tile_key = v.tile_key
    join demo_home h on h.home_no = v.home_no
  ) x;

  insert into demo_session (sid, home_no, actor, bucket, lane, no)
  select row_number() over (order by s.home_no, s.bucket, s.lane, s.no)::integer, s.home_no, h.team_id, s.bucket, s.lane, s.no
  from (select distinct home_no, bucket, lane, no from demo_order) s
  join demo_home h on h.home_no = s.home_no;

  insert into demo_seg (sid, rn, tile_key, seconds, gap)
  select s.sid,
         (row_number() over (partition by s.sid order by o.rn))::integer,
         o.tile_key,
         round(v.minutes * 60 * v_scale + 25 * pg_temp.demo_rand('j' || o.tile_key || o.bucket || o.lane || o.home_no)),
         round(40 + 80 * pg_temp.demo_rand('g' || o.tile_key || o.bucket || o.lane || o.home_no))
  from demo_order o
  join demo_visit v on v.vid = o.vid
  join demo_session s on s.home_no = o.home_no and s.bucket = o.bucket and s.lane = o.lane and s.no = o.no;

  -- Person, Dauer und Beginn je Runde: bei Einzelnen die Person der Heimat, sonst ein Mitglied
  -- des Teams nach Zufall.
  update demo_session s
  set user_id = coalesce(h.member_user,
                         (select m.user_id from demo_member m
                          where m.team_id = s.actor
                            and m.n = floor(m.cnt * pg_temp.demo_rand('u' || s.home_no || s.bucket || s.lane || s.no))::integer)),
      seconds = x.seconds,
      duration = make_interval(secs => 60 + x.total),
      start_at = v_now - make_interval(secs => 86400 * (b.lo + (b.hi - b.lo)
                   * pg_temp.demo_rand('t' || s.home_no || s.bucket || s.lane || s.no)))
  from demo_bucket b,
       (select sid, sum(seconds) as seconds, sum(seconds + gap) as total from demo_seg group by sid) x,
       demo_home h
  where b.bucket = s.bucket and x.sid = s.sid and h.home_no = s.home_no;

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
  -- und wo das nach 19 Uhr enden oder zu nah an jetzt käme (nicht länger als foreign_delay her), davor.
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
      if v_start + r.duration > v_now - make_interval(secs => v_delay + 600)
         or extract(epoch from ((v_start + r.duration) at time zone v_ch.timezone)::time) / 3600.0 > 19
         or (v_start + r.duration) at time zone v_ch.timezone >= (v_start at time zone v_ch.timezone)::date + 1 then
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
      bags = (array[0.5, 1, 1, 1, 2, 2, 3])[1 + floor(7 * pg_temp.demo_rand('b' || s.sid || s.home_no))::integer],
      destination = case when pg_temp.demo_rand('d' || s.sid || s.home_no) < 0.75 then 'home_bin' else 'pickup' end,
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
    ('Reviere', (select string_agg(coalesce(t.name, 'Einzelne') || ' ' || h.tiles, ', ' order by h.home_no)
                 from demo_home h left join game.team t on t.id = h.team_id and not t.is_open)),
    ('Treffpunkt', (select count(*) from demo_tile t where st_dwithin(t.center, v_meet, 1000) and t.kind <> 'wild')::text
                   || ' von ' || (select count(*) from demo_tile t where st_dwithin(t.center, v_meet, 1000))::text
                   || ' spielbaren Kacheln im Umkreis von 1 km bespielt'),
    ('Kacheln je Art', (select string_agg(kind || ' ' || n, ', ' order by kind)
                        from (select kind, count(*) n from demo_tile group by kind) k));
end
$demo$;

select what, value from demo_out order by n;

commit;
