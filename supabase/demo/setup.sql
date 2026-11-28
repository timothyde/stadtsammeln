-- Richtet die Demo-Challenge ein, nachdem scripts/demo.sh sie über die Edge Function
-- create_challenge angelegt hat: startet sie, gibt den Demo-Konten Pseudonym und Zustimmung,
-- gründet die Teams und lässt alle beitreten, dazu drei leere offene Teams für den Retreat. Alles über dieselben Funktionen wie die App
-- (confirm_age, set_profile, join_challenge, create_team, admin_start_challenge), jeweils mit der
-- Nutzer-ID des Demo-Kontos in request.jwt.claims.
--
-- Erwartet: die Konten demo-leitung@ und demo-01@ bis demo-30@demo.stadtsammeln.invalid (legt
-- scripts/demo.sh über die Admin-API an), demo-leitung mit der Rolle Admin. Danach ist demo-leitung
-- kein Mitglied mehr; die Rolle nimmt scripts/demo.sh wieder weg.
--
-- Aufruf nur über scripts/demo.sh anlegen. Keine Koordinaten in dieser Datei.

begin;
set local search_path = game, extensions, public, pg_temp;

create temp table demo_setup_out (n serial, team text, code text, members integer) on commit drop;

do $demo$
declare
  v_leader uuid;
  v_ch game.challenge;
  v_count integer;
  p record;
  v_user uuid;
  v_code text;
begin
  select id into v_leader from auth.users where email = 'demo-leitung@demo.stadtsammeln.invalid';
  select count(*) into v_count from game.challenge where created_by = v_leader;
  if v_leader is null or v_count <> 1 then
    raise exception 'Erwartet genau eine Challenge von demo-leitung, gefunden: %', coalesce(v_count, 0);
  end if;
  select * into v_ch from game.challenge where created_by = v_leader;
  if exists (select 1 from game.team where challenge_id = v_ch.id and not is_open) then
    raise exception 'Die Demo-Challenge hat schon Teams. Zum Neuanfang erst scripts/demo.sh löschen.';
  end if;

  -- Starten wie „Ich“ → Admin → „Jetzt starten“, nur mit dem Start aus dem Anlegen (in der
  -- Vergangenheit). Die Zeiten setzt refresh.sql bei jedem Auffrischen relativ zu jetzt neu.
  perform set_config('request.jwt.claims', json_build_object('sub', v_leader, 'role', 'authenticated')::text, true);
  perform public.admin_start_challenge(v_ch.id, v_ch.starts_at);

  -- Nummer des Kontos, Team, Farbe, Pseudonym, Personenrangliste, gründet das Team.
  -- Drei Konten ohne Zustimmung zur Personenrangliste, damit sie nicht vollständig ist.
  for p in
    select * from (values
      ( 1, 'Grüne Füchse',   'gruen',   'Fuchs07',         true,  true),
      ( 2, 'Grüne Füchse',   'gruen',   'Füchsin',         false, false),
      ( 3, 'Grüne Füchse',   'gruen',   'Moosgrün',        true,  false),
      ( 4, 'Grüne Füchse',   'gruen',   'Igel38',          true,  false),
      ( 5, 'Krümelkommando', 'magenta', 'Krümel',          true,  true),
      ( 6, 'Krümelkommando', 'magenta', 'Brösel',          true,  false),
      ( 7, 'Krümelkommando', 'magenta', 'Specht12',        true,  false),
      ( 8, 'Sack & Pack',    'koralle', 'Sackträger',      true,  true),
      ( 9, 'Sack & Pack',    'koralle', 'Packesel',        true,  false),
      (10, 'Sack & Pack',    'koralle', 'Otter29',         true,  false),
      (11, 'Sack & Pack',    'koralle', 'Henkelmann',      false, false),
      (12, 'Sack & Pack',    'koralle', 'Tütenheld',       true,  false),
      (13, 'Sack & Pack',    'koralle', 'Fink64',          true,  false),
      (14, 'Lippe-Libellen', 'blau',    'Libelle03',       true,  true),
      (15, 'Lippe-Libellen', 'blau',    'Uferläuferin',    true,  false),
      (16, 'Lippe-Libellen', 'blau',    'Reiher55',        true,  false),
      (17, 'Lippe-Libellen', 'blau',    'Kanu-Kalle',      true,  false),
      (18, 'Lippe-Libellen', 'blau',    'Schilfrohr',      true,  false),
      (19, 'Zangenbande',    'lila',    'Zangen-Zoe',      true,  true),
      (20, 'Zangenbande',    'lila',    'Elster42',        true,  false),
      (21, 'Zangenbande',    'lila',    'Kippenjäger',     true,  false),
      (22, 'Zangenbande',    'lila',    'Flaschenfee',     true,  false),
      (23, 'Zangenbande',    'lila',    'Dachs81',         true,  false),
      (24, 'Zangenbande',    'lila',    'Wegwarte',        true,  false),
      (25, 'Zangenbande',    'lila',    'Lerche17',        true,  false),
      (26, 'Zangenbande',    'lila',    'Greifarm',        true,  false),
      (27, null,             null,      'Eule55',          true,  false),
      (28, null,             null,      'Biber12',         null,  false),
      (29, null,             null,      'Spaziergängerin', true,  false),
      (30, null,             null,      'Wanderwolf',      true,  false)
    ) d(n, team, color, pseudonym, consent, founder)
    order by d.founder desc, d.n
  loop
    select id into v_user from auth.users
    where email = format('demo-%s@demo.stadtsammeln.invalid', lpad(p.n::text, 2, '0'));
    if v_user is null then
      raise exception 'Demo-Konto % fehlt.', p.n;
    end if;
    perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
    perform public.confirm_age();
    perform public.set_profile(p.pseudonym, p.consent);
    perform public.join_challenge(v_ch.invite_code);
    if p.team is not null then
      if p.founder then
        -- Die zwei kleinen Teams sind offen (Beitritt ohne Code), die drei großen nur mit Code: Sie
        -- haben mindestens public_team_min (5) Mitglieder und stehen deshalb mit Schloss in der Teamliste.
        perform public.create_team(v_ch.id, p.team, p.color, p.team in ('Grüne Füchse', 'Krümelkommando'));
      else
        select code into v_code from game.team where challenge_id = v_ch.id and name = p.team;
        perform public.join_challenge(v_code);
      end if;
    end if;
  end loop;
  perform set_config('request.jwt.claims', '', true);

  -- Das Anlegekonto spielt nicht mit (wie bei der Challenge für Sonntag).
  delete from game.team_member where challenge_id = v_ch.id and user_id = v_leader;

  -- Drei leere offene Teams für die Teilnehmenden des Retreats. Gründen ginge nur mit Mitglied,
  -- deshalb direkt angelegt; offen halten sie ihre Farbe auch ohne Mitglieder.
  insert into game.team (challenge_id, name, color, code, join_without_code)
  values (v_ch.id, 'Türkise Tüten', 'tuerkis', game.team_code('Türkise Tüten'), true),
         (v_ch.id, 'Kippenjäger', 'schiefer', game.team_code('Kippenjäger'), true),
         (v_ch.id, 'Pfandpiraten', 'rot', game.team_code('Pfandpiraten'), true);

  insert into demo_setup_out (team, code, members)
  select t.name, case when t.is_open then v_ch.invite_code else t.code end,
         (select count(*) from game.team_member m where m.team_id = t.id and m.until is null)
  from game.team t
  where t.challenge_id = v_ch.id
  order by t.is_open, t.name;
end
$demo$;

select team, code, members from demo_setup_out order by n;

commit;
