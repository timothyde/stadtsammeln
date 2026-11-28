-- Web-App (unterlagen/web.md): Veranstalter, Challenge-Anfragen, Protokoll der Admins, Mails.
--
-- Wie überall liegen die Tabellen im Schema game, RLS an, ohne Policies. Die Web-App liest über
-- Sichten in public und schreibt nur über Funktionen. Gebiete der Anfragen (gezeichnete Flächen,
-- Mittelpunkte von Kreisen) gelten wie Standortdaten: nie in Logs, URLs oder im Protokoll.
--
-- Diese Migration liegt zeitlich nach 20261128130000_erststart.sql und 20261128140000_end_only_running.sql
-- (beide auf anderen Branches). Die Spalte municipality legt sie wie die Erststart-Migration mit
-- „if not exists“ an, damit das Ergebnis in jeder Reihenfolge stimmt.

-- Challenge ---------------------------------------------------------------------------------

alter table game.challenge add column if not exists municipality text
  check (municipality is null or char_length(municipality) between 2 and 80);
alter table game.challenge add column if not exists municipality_ags text
  check (municipality_ags is null or municipality_ags ~ '^[0-9]{8}$');
-- Öffentlicher Hinweis, etwa „Wegen Sturmschäden vorzeitig beendet“. Zeigen App und Challenge-Seite.
alter table game.challenge add column if not exists notice text
  check (notice is null or char_length(notice) between 3 and 280);
-- „Veranstaltet von …“, nur wenn eine Organisation das wollte. Private Personen stehen nie hier.
alter table game.challenge add column if not exists host_name text
  check (host_name is null or char_length(host_name) between 2 and 120);

-- Veranstalter ------------------------------------------------------------------------------
-- Kontaktdaten für Anfragen. Sieht nur der Super-Admin, öffentlich stehen sie nie. Keine Verbindung
-- zu Spieldaten: Das Konto ist ein E-Mail-Konto der Web-App, gespielt wird mit einem anonymen Konto.

create table game.organizer (
  user_id uuid primary key references auth.users (id) on delete cascade,
  first_name text not null check (char_length(first_name) between 1 and 80),
  last_name text not null check (char_length(last_name) between 1 and 80),
  street text not null check (char_length(street) between 2 and 120),
  house_number text not null check (char_length(house_number) between 1 and 20),
  postal_code text not null check (postal_code ~ '^[0-9]{5}$'),
  city text not null check (char_length(city) between 2 and 80),
  organization text check (organization is null or char_length(organization) between 2 and 120),
  organization_kind text check (organization_kind in ('verein', 'schule', 'kommune', 'unternehmen', 'sonstige')),
  phone text check (phone is null or phone ~ '^[0-9 +()/-]{6,30}$'),
  blocked_at timestamptz,
  blocked_reason text check (blocked_reason is null or char_length(blocked_reason) <= 1000),
  -- Konto löschen mit geplanter oder laufender Challenge: gesperrt bis zu deren Ende, dann gelöscht.
  delete_after timestamptz,
  -- 12 Monate ohne Anfrage: Erinnerung, 30 Tage später gelöscht.
  reminded_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (organization_kind is null or organization is not null)
);

-- Anfragen ----------------------------------------------------------------------------------

create table game.challenge_request (
  id uuid primary key default gen_random_uuid(),
  -- Nach den Fristen ohne Person (null), Gebiet, Zeitraum und Entscheidung bleiben.
  user_id uuid references auth.users (id) on delete set null,
  status text not null default 'draft'
    check (status in ('draft', 'submitted', 'in_review', 'approved', 'created', 'rejected', 'withdrawn', 'cancelled')),

  -- Gebiet, wie angefragt. Zonen tragen nur Kennungen (Gemeindeschlüssel, OSM-Relation,
  -- Postleitzahl) und Namen, nie Koordinaten. Gezeichnete Flächen und Kreise stehen in eigenen Spalten.
  area_kind text check (area_kind in ('municipality', 'district', 'postal_code', 'circle', 'drawn')),
  zones jsonb not null default '[]'::jsonb
    check (jsonb_typeof(zones) = 'array' and jsonb_array_length(zones) <= 10),
  drawn extensions.geography,
  circle_center extensions.geography(Point, 4326),
  circle_radius_m integer check (circle_radius_m between 300 and 5000),

  -- Vom Anlege-Job: Fläche (vereinigte Zonen), Mittelpunkt und Vorschau.
  area extensions.geography,
  center extensions.geography(Point, 4326),
  center_name text check (center_name is null or char_length(center_name) <= 120),
  preview jsonb,          -- {tiles, playable, named, reach_m, osm, tile_edge_m, computed_at}
  preview_tiles jsonb,    -- Kacheln wie für game.insert_challenge: [{tile_key, lat, lon, name, playable, poi_count}]

  municipality text check (municipality is null or char_length(municipality) between 2 and 80),
  municipality_ags text check (municipality_ags is null or municipality_ags ~ '^[0-9]{8}$'),
  name text check (name is null or char_length(name) between 3 and 80),
  description text check (description is null or char_length(description) <= 2000),
  starts_at timestamptz,
  ends_at timestamptz,
  template text references game.rule_template (key),
  overrides jsonb not null default '{}'::jsonb check (jsonb_typeof(overrides) = 'object'),
  visibility text check (visibility in ('public', 'invite')),
  host_public boolean not null default false,
  terms_accepted_at timestamptz,

  -- Was der Super-Admin geändert hat, {feld: {vorher, nachher}}. Die anfragende Person sieht es.
  admin_changes jsonb not null default '{}'::jsonb,
  submitted_at timestamptz,
  reviewed_at timestamptz,
  decided_at timestamptz,
  decided_by uuid references auth.users (id) on delete set null,
  decision_reason text check (decision_reason is null or char_length(decision_reason) <= 2000),
  -- Vorzeitig beendet oder abgesagt, für die Ansicht der Veranstalter.
  closed_reason text check (closed_reason is null or char_length(closed_reason) <= 2000),
  closed_at timestamptz,

  -- Arbeit für den Anlege-Job.
  job_task text check (job_task in ('preview', 'create', 'tiles')),  -- tiles: Umrisse in den Speicher laden
  job_locked_until timestamptz,
  job_attempts integer not null default 0,
  job_error text,

  challenge_id uuid references game.challenge (id) on delete set null,
  challenge_name text,       -- bleibt, wenn die Challenge gelöscht ist
  challenge_ends_at timestamptz,
  anonymized_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (starts_at is null or ends_at is null or ends_at > starts_at),
  check ((circle_center is null) = (circle_radius_m is null))
);
create index challenge_request_user_idx on game.challenge_request (user_id);
create index challenge_request_status_idx on game.challenge_request (status);
create index challenge_request_job_idx on game.challenge_request (updated_at) where job_task is not null;
create unique index challenge_request_challenge_idx on game.challenge_request (challenge_id) where challenge_id is not null;

-- Protokoll der Admins (DB-10), 12 Monate. Ohne Fremdschlüssel auf Challenge und Anfrage, damit es
-- das Löschen überdauert. Vorher und nachher ohne Koordinaten: bei Gebieten nur Art und Zonen.
create table game.admin_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  actor uuid references auth.users (id) on delete set null,
  via text not null check (via in ('web', 'app', 'job', 'system')),
  action text not null,
  challenge_id uuid,
  challenge_name text,
  request_id uuid,
  organizer_id uuid,
  reason text check (reason is null or char_length(reason) <= 2000),
  before jsonb,
  after jsonb
);
create index admin_log_challenge_idx on game.admin_log (challenge_id, at desc);
create index admin_log_request_idx on game.admin_log (request_id, at desc);
create index admin_log_at_idx on game.admin_log (at);

-- Mails an Veranstalter und Super-Admins. Welche Mail wann an wen geht, entscheiden die Funktionen,
-- der Anlege-Job versendet sie. Die Adresse steht hier nicht, sie kommt beim Versand aus auth.users.
create table game.mail_outbox (
  id bigint generated always as identity primary key,
  kind text not null check (kind in (
    'request_submitted', 'request_new', 'request_approved', 'request_rejected',
    'challenge_started', 'challenge_ended', 'challenge_changed', 'challenge_ended_early',
    'challenge_cancelled', 'organizer_reminder')),
  to_user uuid references auth.users (id) on delete cascade,
  request_id uuid,
  challenge_id uuid,
  data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  attempts integer not null default 0,
  locked_until timestamptz,
  sent_at timestamptz,
  error text
);
create index mail_outbox_open_idx on game.mail_outbox (created_at) where sent_at is null;

alter table game.organizer enable row level security;
alter table game.challenge_request enable row level security;
alter table game.admin_log enable row level security;
alter table game.mail_outbox enable row level security;
revoke all on game.organizer, game.challenge_request, game.admin_log, game.mail_outbox
  from public, anon, authenticated;

-- Hilfen ------------------------------------------------------------------------------------

-- Wer ruft eine Admin-Funktion auf?
--   'web'  Super-Admin mit eingerichtetem zweitem Faktor in einer Sitzung mit aal2 (Web-App),
--   'mfa'  Super-Admin mit zweitem Faktor, die Sitzung hat ihn aber nicht bestätigt (aal1),
--   'app'  Admin ohne zweiten Faktor: anonyme Konten der App, die Skripte (demo-leitung),
--   null   kein Admin.
-- Wer einen Faktor eingerichtet hat, kommt ohne ihn nirgends weiter. Ein abgefangener Magic Link
-- reicht damit für keine Admin-Funktion. Die App und die Skripte arbeiten wie bisher.
create or replace function game.admin_via()
returns text
language sql stable
security definer
set search_path = game, auth, pg_temp
as $$
  select case
    when not game.is_admin(auth.uid()) then null
    when exists (select 1 from auth.mfa_factors f where f.user_id = auth.uid() and f.status = 'verified')
      then case when coalesce(auth.jwt() ->> 'aal', '') = 'aal2' then 'web' else 'mfa' end
    else 'app'
  end
$$;

-- Prüft die Rechte und gibt zurück, woher der Aufruf kommt. p_web: nur Web-App mit zweitem Faktor.
create or replace function game.require_admin(p_web boolean)
returns text
language plpgsql stable
security definer
set search_path = game, pg_temp
as $$
declare
  v text := game.admin_via();
begin
  if v is null then
    raise exception 'Nur für Admins.' using errcode = '42501';
  end if;
  if v = 'mfa' or (p_web and v <> 'web') then
    raise exception 'Bitte zuerst mit dem zweiten Faktor bestätigen.' using errcode = '42501', hint = 'mfa_required';
  end if;
  return v;
end
$$;

-- In der Web-App braucht jede Admin-Aktion eine Begründung. App und Skripte haben dafür kein Feld.
create or replace function game.require_reason(p_via text, p_reason text)
returns text
language plpgsql immutable
as $$
declare
  v text := nullif(btrim(p_reason), '');
begin
  if p_via = 'web' and (v is null or char_length(v) < 5) then
    raise exception 'Bitte eine Begründung angeben (mindestens 5 Zeichen).' using errcode = 'P0001', hint = 'reason_required';
  end if;
  if char_length(v) > 2000 then
    raise exception 'Die Begründung ist zu lang (höchstens 2.000 Zeichen).' using errcode = 'P0001', hint = 'reason_length';
  end if;
  return v;
end
$$;

create or replace function game.log_admin(
  p_via text, p_action text, p_challenge uuid, p_request uuid, p_organizer uuid,
  p_reason text, p_before jsonb, p_after jsonb, p_actor uuid default null)
returns void
language sql
as $$
  insert into game.admin_log (actor, via, action, challenge_id, challenge_name, request_id, organizer_id, reason, before, after)
  values (coalesce(p_actor, auth.uid()), p_via, p_action, p_challenge,
          (select name from game.challenge where id = p_challenge),
          p_request, p_organizer, p_reason, nullif(p_before, '{}'::jsonb), nullif(p_after, '{}'::jsonb))
$$;

create or replace function game.queue_mail(p_kind text, p_user uuid, p_request uuid, p_challenge uuid, p_data jsonb)
returns void
language sql
as $$
  insert into game.mail_outbox (kind, to_user, request_id, challenge_id, data)
  select p_kind, p_user, p_request, p_challenge, coalesce(p_data, '{}'::jsonb)
  where p_user is not null
$$;

-- Super-Admins mit E-Mail-Adresse bekommen „Neue Anfrage“ (ohne Kontaktdaten, nur mit Verweis).
create or replace function game.web_admins()
returns setof uuid
language sql stable
as $$
  select p.user_id
  from game.profile p
  join auth.users u on u.id = p.user_id
  where p.role = 'admin' and u.email is not null and not coalesce(u.is_anonymous, false)
    and coalesce(u.raw_app_meta_data ->> 'demo', '') = ''
$$;

-- Fläche einer Kachel in m² (regelmäßiges Sechseck mit Kante tile_edge_m).
create or replace function game.tile_area_m2(p_rules jsonb)
returns double precision
language sql immutable
as $$ select 1.5 * sqrt(3) * power(coalesce((p_rules ->> 'tile_edge_m')::double precision, 75), 2) $$;

-- Grob Deutschland: Gemeindeschlüssel, Zeitzone und Texte sind darauf ausgelegt.
create or replace function game.in_germany(p extensions.geography)
returns boolean
language sql immutable
set search_path = extensions, pg_temp
as $$ select st_coveredby(p::geometry, st_makeenvelope(5.8, 47.2, 15.1, 55.1, 4326)) $$;

-- Regeln einer Anfrage oder Challenge: Vorlage, einzelne Werte überschrieben, neue Schlüssel nicht.
create or replace function game.merge_rules(p_template text, p_overrides jsonb)
returns jsonb
language sql stable
security definer
set search_path = game, pg_temp
as $$
  select t.rules || coalesce((
    select jsonb_object_agg(e.key, e.value)
    from jsonb_each(coalesce(p_overrides, '{}'::jsonb)) e
    where t.rules ? e.key
  ), '{}'::jsonb)
  from game.rule_template t where t.key = p_template
$$;

-- Gebiet einer Anfrage, wie es zu sehen ist: die Fläche des Jobs, sonst die gezeichnete Fläche oder der Kreis.
create or replace function game.request_shape(r game.challenge_request)
returns extensions.geography
language sql stable
set search_path = extensions, pg_temp
as $$
  select coalesce(r.area, r.drawn,
                  case when r.circle_center is not null then st_buffer(r.circle_center, r.circle_radius_m, 18) end)
$$;

-- Öffentliche Challenges und freigegebene öffentliche Anfragen, die sich mit Gebiet und Zeitraum
-- überschneiden. Eine gemeinsame Grenze ist keine Überschneidung: erst ab 5.000 m² gemeinsamer Fläche.
create or replace function game.public_overlaps(p_area extensions.geography, p_from timestamptz, p_to timestamptz,
                                                p_challenge uuid, p_request uuid)
returns table (kind text, id uuid, name text, starts_at timestamptz, ends_at timestamptz)
language sql stable
security definer
set search_path = game, extensions, pg_temp
as $$
  select 'challenge', c.id, c.name, c.starts_at, c.ends_at
  from game.challenge c
  where p_area is not null and p_from is not null and p_to is not null
    and c.visibility = 'public' and c.status <> 'ended'
    and c.id is distinct from p_challenge
    and c.starts_at < p_to and c.ends_at > p_from
    and st_intersects(c.area, p_area)
    and st_area(st_intersection(c.area::geometry, p_area::geometry)::geography) > 5000
  union all
  select 'request', r.id, coalesce(r.name, 'Anfrage ohne Namen'), r.starts_at, r.ends_at
  from game.challenge_request r
  where p_area is not null and p_from is not null and p_to is not null
    and r.status = 'approved' and r.visibility = 'public' and r.area is not null
    and r.id is distinct from p_request
    and r.starts_at < p_to and r.ends_at > p_from
    and st_intersects(r.area, p_area)
    and st_area(st_intersection(r.area::geometry, p_area::geometry)::geography) > 5000
$$;

-- Was eine Anfrage noch braucht. p_for: 'submit' (Absenden) oder 'approve' (Freigabe).
-- Zurück kommt eine Liste {code, message}, leer heißt: alles da.
create or replace function game.request_errors(r game.challenge_request, p_for text)
returns jsonb
language plpgsql stable
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  e jsonb := '[]'::jsonb;
  v_rules jsonb;
  v_overlap text;
  v_org game.organizer;
begin
  select * into v_org from game.organizer o where o.user_id = r.user_id;
  if v_org.user_id is null then
    e := e || jsonb_build_object('code', 'organizer_missing', 'message', 'Kontaktdaten fehlen.');
  elsif v_org.blocked_at is not null then
    e := e || jsonb_build_object('code', 'organizer_blocked', 'message', 'Das Konto ist gesperrt.');
  end if;

  if r.area_kind is null then
    e := e || jsonb_build_object('code', 'area_missing', 'message', 'Wähle ein Gebiet.');
  elsif r.area_kind in ('municipality', 'district', 'postal_code') and jsonb_array_length(r.zones) = 0 then
    e := e || jsonb_build_object('code', 'area_missing', 'message', 'Wähle mindestens eine Zone.');
  elsif r.area_kind = 'drawn' and r.drawn is null then
    e := e || jsonb_build_object('code', 'area_missing', 'message', 'Zeichne eine Fläche auf der Karte.');
  elsif r.area_kind = 'circle' and r.circle_center is null then
    e := e || jsonb_build_object('code', 'area_missing', 'message', 'Setze den Mittelpunkt des Kreises auf der Karte.');
  end if;

  if r.name is null then
    e := e || jsonb_build_object('code', 'name_missing', 'message', 'Gib einen Namen vor.');
  end if;
  if r.starts_at is null or r.ends_at is null then
    e := e || jsonb_build_object('code', 'period_missing', 'message', 'Wähle Start und Ende.');
  elsif r.starts_at < now() then
    e := e || jsonb_build_object('code', 'start_past', 'message', 'Der Start liegt in der Vergangenheit.');
  elsif r.ends_at - r.starts_at < interval '1 hour' then
    e := e || jsonb_build_object('code', 'too_short', 'message', 'Eine Challenge dauert mindestens eine Stunde.');
  elsif r.ends_at - r.starts_at > interval '60 days' then
    e := e || jsonb_build_object('code', 'too_long', 'message', 'Eine Challenge dauert höchstens 60 Tage.');
  end if;
  if r.template is null then
    e := e || jsonb_build_object('code', 'template_missing', 'message', 'Wähle eine Vorlage.');
  end if;
  if r.visibility is null then
    e := e || jsonb_build_object('code', 'visibility_missing', 'message', 'Wähle öffentlich oder privat.');
  end if;
  if r.description is null or char_length(r.description) < 10 then
    e := e || jsonb_build_object('code', 'description_missing',
                                 'message', 'Beschreibe kurz, wer ihr seid und was ihr vorhabt (mindestens 10 Zeichen).');
  end if;
  if r.terms_accepted_at is null then
    e := e || jsonb_build_object('code', 'terms_missing', 'message', 'Stimme den Bedingungen für Veranstalter zu.');
  end if;

  if p_for = 'approve' then
    if r.job_task = 'preview' or r.preview is null or r.area is null then
      e := e || jsonb_build_object('code', 'preview_pending', 'message', 'Die Vorschau des Jobs fehlt noch.');
    else
      v_rules := game.merge_rules(r.template, r.overrides);
      if (r.preview ->> 'tiles')::integer > 12000 then
        e := e || jsonb_build_object('code', 'too_many_tiles',
                                     'message', 'Zu viele Kacheln: höchstens 12.000 samt Ring. Gebiet verkleinern oder in Stadtteile teilen.');
      end if;
      if coalesce((r.preview ->> 'playable')::integer, 0) = 0 then
        e := e || jsonb_build_object('code', 'no_playable', 'message', 'Im Gebiet ist keine Kachel spielbar.');
      end if;
      if (r.preview ->> 'tile_edge_m')::numeric is distinct from (v_rules ->> 'tile_edge_m')::numeric then
        e := e || jsonb_build_object('code', 'preview_stale', 'message', 'Die Vorschau passt nicht zur Kantenlänge der Vorlage.');
      end if;
      if r.visibility = 'public' then
        select string_agg(o.name, ', ') into v_overlap
        from game.public_overlaps(r.area, r.starts_at, r.ends_at, r.challenge_id, r.id) o;
        if v_overlap is not null then
          e := e || jsonb_build_object('code', 'overlap',
                                       'message', 'Überschneidet sich mit einer öffentlichen Challenge: ' || v_overlap || '.');
        end if;
      end if;
    end if;
  end if;
  return e;
end
$$;

-- Hinweise für die Prüfung, keine Fehler: Überschneidung, Größe, Name einer Stadt, früher Start.
create or replace function game.request_warnings(r game.challenge_request)
returns jsonb
language plpgsql stable
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  w jsonb := '[]'::jsonb;
  v_overlap text;
  v_kind text;
begin
  if r.area is not null then
    select string_agg(o.name || case when r.visibility = 'public' then '' else ' (öffentlich)' end, ', ') into v_overlap
    from game.public_overlaps(r.area, r.starts_at, r.ends_at, r.challenge_id, r.id) o;
    if v_overlap is not null then
      w := w || jsonb_build_object('code', 'overlap', 'message',
                                   case when r.visibility = 'public'
                                        then 'Überschneidet sich mit ' || v_overlap || '. Öffentlich geht nur eine je Ort und Zeit.'
                                        else 'Liegt im Gebiet von ' || v_overlap || '. Privat ist das erlaubt.' end);
    end if;
  end if;
  if r.preview is not null then
    if (r.preview ->> 'playable')::integer < 30 then
      w := w || jsonb_build_object('code', 'small', 'message', 'Sehr kleines Gebiet: ' || (r.preview ->> 'playable') || ' spielbare Kacheln.');
    end if;
    if (r.preview ->> 'tiles')::integer > 8000 then
      w := w || jsonb_build_object('code', 'large', 'message', 'Sehr großes Gebiet: ' || (r.preview ->> 'tiles') || ' Kacheln samt Ring.');
    end if;
  end if;
  select o.organization_kind into v_kind from game.organizer o where o.user_id = r.user_id;
  if v_kind is distinct from 'kommune'
     and (r.name ~* '(^|\s)(stadt|gemeinde|kommune|kreis)(\s|$)'
          or (r.municipality is not null and position(lower(r.municipality) in lower(coalesce(r.name, ''))) > 0)) then
    w := w || jsonb_build_object('code', 'city_name',
                                 'message', 'Der Name nennt eine Stadt oder Kommune, die Anfrage kommt aber nicht aus deren Verwaltung.');
  end if;
  if r.starts_at is not null and r.starts_at < now() + interval '3 days' and r.starts_at > now() then
    w := w || jsonb_build_object('code', 'start_soon', 'message', 'Der Start ist in weniger als drei Tagen.');
  end if;
  if r.job_error is not null then
    w := w || jsonb_build_object('code', 'job_error', 'message', 'Der Anlege-Job meldet: ' || r.job_error);
  end if;
  return w;
end
$$;

-- Teams einer Challenge, wie öffentlich: Farbe und Name nur ab public_team_min Mitgliedern.
create or replace function game.public_team_ranking(p_challenge uuid)
returns jsonb
language sql stable
security definer
set search_path = game, pg_temp
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'rank', r.rank,
           'name', case when r.members >= (c.rules ->> 'public_team_min')::integer then t.name else 'Ein kleines Team' end,
           'color', case when r.members >= (c.rules ->> 'public_team_min')::integer then tc.strong end,
           'color_pale', case when r.members >= (c.rules ->> 'public_team_min')::integer then tc.pale end,
           'members', r.members,
           'points', r.points)
         order by r.rank, r.points desc), '[]'::jsonb)
  from game.challenge c
  cross join lateral game.team_ranking(c.id) r
  join game.team t on t.id = r.team_id
  left join game.team_color tc on tc.key = t.color
  where c.id = p_challenge and r.rank is not null and (r.members > 0 or r.points > 0)
$$;

-- Was Web-App und Landingpage über eine Challenge zeigen: Kopf und Zahlen ohne Personenbezug.
create or replace function game.web_card(p_challenge uuid)
returns jsonb
language sql stable
security definer
set search_path = game, extensions, pg_temp
as $$
  select jsonb_build_object(
    'id', c.id,
    'name', c.name,
    'municipality', c.municipality,
    'host_name', c.host_name,
    'notice', c.notice,
    'status', c.status,
    'visibility', c.visibility,
    'starts_at', c.starts_at,
    'ends_at', c.ends_at,
    'timezone', c.timezone,
    'days_left', case when c.status = 'ended' then 0
                      else greatest(0, ceil(extract(epoch from (c.ends_at - greatest(now(), c.starts_at))) / 86400))::integer end,
    'days_to_start', case when c.starts_at > now() then ceil(extract(epoch from (c.starts_at - now())) / 86400)::integer end,
    'members', (select count(*) from game.team_member m where m.challenge_id = c.id and m.until is null),
    'teams', (select count(*) from game.team t
              where t.challenge_id = c.id and not t.is_open
                and exists (select 1 from game.team_member m where m.team_id = t.id and m.until is null)),
    'playable_tiles', tiles.playable,
    'cared_tiles', tiles.cared,
    'cared_percent', case when tiles.playable > 0 then round(100.0 * tiles.cared / tiles.playable, 1) else 0 end,
    'bags', (select coalesce(sum(r.bags), 0) from game.round r where r.challenge_id = c.id and r.status = 'counted'),
    'template', c.template,
    'template_name', (select t.name from game.rule_template t where t.key = c.template),
    'rules', (select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb)
              from jsonb_each(c.rules) e
              where e.key in ('min_tile_seconds', 'pot_start', 'pot_step', 'pot_interval', 'pot_max',
                              'fade_strong', 'fade_open', 'public_team_min', 'tile_edge_m', 'foreign_delay'))
  )
  from game.challenge c
  cross join lateral (
    select count(*) filter (where x.playable) as playable,
           count(*) filter (where x.playable and game.fade_state(s.public_last_scored_at, now(), c.rules) <> 'open') as cared
    from game.tile x
    join game.tile_state s on s.challenge_id = x.challenge_id and s.tile_key = x.tile_key
    where x.challenge_id = c.id
  ) tiles
  where c.id = p_challenge
$$;

-- Kacheln einer Challenge im öffentlichen Stand für die Challenge-Seiten der Web-App und die Ansicht
-- der Veranstalter, gerechnet wie die Sicht map_public der App (bei Änderungen beide anpassen).
-- Prüft keine Rechte, das tun die Aufrufer.
create or replace function game.public_tile_states(p_challenge uuid)
returns table (
  challenge_id uuid, tile_key text, name text, factor numeric(3, 1), lat double precision, lon double precision,
  state text, team_name text, team_color text, team_color_pale text, last_scored_at timestamptz,
  pale_at timestamptz, open_at timestamptz, pot numeric, pot_level smallint, value_now integer)
language sql stable
security definer
set search_path = game, extensions, pg_temp
as $$
  select t.challenge_id,
         t.tile_key,
         t.name,
         t.factor,
         st_y(t.center::geometry),
         st_x(t.center::geometry),
         st.state,
         case when vis.shown then tm.name end,
         case when vis.shown then tc.strong end,
         case when vis.shown then tc.pale end,
         s.public_last_scored_at,
         s.public_last_scored_at + game.secs(c.rules, 'fade_strong'),
         s.public_last_scored_at + game.secs(c.rules, 'fade_open'),
         pot.pot,
         game.pot_level(pot.pot, c.rules),
         (c.rules ->> 'base_points')::integer + game.pot_points(pot.pot, t.factor)
  from game.tile t
  join game.challenge c on c.id = t.challenge_id
  join game.tile_state s on s.challenge_id = t.challenge_id and s.tile_key = t.tile_key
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
  where t.challenge_id = p_challenge and t.playable
$$;

-- Hat die Person die Challenge über eine Anfrage veranstaltet?
create or replace function game.hosts(p_user uuid, p_challenge uuid)
returns boolean
language sql stable
security definer
set search_path = game, pg_temp
as $$
  select p_user is not null and exists (
    select 1 from game.challenge_request r where r.challenge_id = p_challenge and r.user_id = p_user and r.status = 'created')
$$;

-- Woher eine Challenge kommt: Anfrage, Demo, Kreis aus der App oder Stadt per Skript.
create or replace function game.challenge_origin(p_challenge uuid)
returns text
language sql stable
security definer
set search_path = game, extensions, pg_temp
as $$
  select case
    when exists (select 1 from game.challenge_request r where r.challenge_id = c.id) then 'request'
    when coalesce(u.raw_app_meta_data ->> 'demo', '') <> '' then 'demo'
    when c.radius_m is not null
         and abs(st_area(c.area) - pi() * c.radius_m ^ 2) < 0.03 * pi() * c.radius_m ^ 2 then 'app'
    else 'script'
  end
  from game.challenge c
  left join auth.users u on u.id = c.created_by
  where c.id = p_challenge
$$;

-- Neue Funktionen sind sonst für alle ausführbar (die Voreinstellung je Schema nimmt das nicht weg).
-- Aufrufbar sind sie nur über die Funktionen in public (security definer) und die Sichten unten.
do $$
declare
  f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'game' and p.proname in (
      'admin_via', 'require_admin', 'require_reason', 'log_admin', 'queue_mail', 'web_admins', 'tile_area_m2',
      'in_germany', 'merge_rules', 'request_shape', 'public_overlaps', 'request_errors', 'request_warnings',
      'public_team_ranking', 'web_card', 'public_tile_states', 'hosts', 'challenge_origin')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f);
  end loop;
end
$$;

-- Sichten laufen mit den Rechten der lesenden Person und rufen diese Hilfen auf.
grant execute on function game.admin_via() to authenticated;
grant execute on function game.public_tile_states(uuid) to authenticated;
grant execute on function game.public_team_ranking(uuid) to authenticated;
grant execute on function game.web_card(uuid) to authenticated;
grant execute on function game.hosts(uuid, uuid) to authenticated;
grant execute on function game.challenge_origin(uuid) to authenticated;
