-- Tabellen der Mitmach-Challenge.
--
-- Alle Tabellen liegen im Schema game, das die API nicht freigibt. Die App liest
-- über Sichten in public und schreibt nur über Funktionen (security definer).
-- RLS ist auf jeder Tabelle an und sperrt ohne Policies jeden direkten Zugriff.

create schema if not exists game;
comment on schema game is 'Tabellen und Spielregeln. Nicht über die API freigegeben: lesen über Sichten in public, schreiben über Funktionen.';

revoke all on schema game from public;
-- Nur für die Hilfsfunktionen, die Storage- und Realtime-Policies aufrufen.
grant usage on schema game to authenticated, service_role;

-- Postgres gibt neue Funktionen sonst allen zum Ausführen frei.
alter default privileges in schema game revoke execute on functions from public;
alter default privileges in schema public revoke execute on functions from public;
alter default privileges in schema public revoke execute on functions from anon;

-- Vorlagen für challenge.rules. Zeiten in Sekunden, Tempo in km/h.
create table game.rule_template (
  key text primary key,
  name text not null,
  description text not null,
  rules jsonb not null,
  sort int not null default 0
);

insert into game.rule_template (key, name, description, rules, sort) values
('kommune_21', 'Kommune, 21 Tage',
 'Öffentliche Challenge über 21 Tage: nur bebautes Gebiet, 10 Minuten je Kachel, fremde Wertungen nach 30 Minuten.',
 '{
   "duration_seconds": 1814400,
   "tiles": "built",
   "osm_date": "2026-11-01",
   "min_tile_seconds": 600,
   "base_points": 5,
   "pot_start": 15, "pot_step": 2, "pot_interval": 86400, "pot_max": 30, "pot_after_score": 0,
   "pot_level_ratios": [0.4, 0.8],
   "location_counts": [3, 10], "location_factors": [1.0, 1.5, 2.0],
   "fade_strong": 604800, "fade_open": 1296000,
   "team_window": 1296000, "contested_ratio": 0.67,
   "round_min": 600, "round_max": 10800, "idle_end": 1200,
   "speed_min_kmh": 0.5, "speed_max_kmh": 4, "still_max_seconds": 180,
   "gap_max_seconds": 120, "accuracy_max_m": 50, "simulated_counts": false,
   "daily_max_seconds": 14400,
   "track_buffer_seconds": 900, "send_interval_seconds": 30,
   "photo_required": true, "bags_max": 3, "bags_hint_min": 2,
   "report_after_days": 7, "report_after_score_days": 3,
   "foreign_delay": 1800, "foreign_after_round_end": true,
   "public_team_min": 5, "active_min": 3,
   "team_changes_max": 1, "unique_team_colors": false,
   "visibility": "public"
 }'::jsonb, 1),
('kurztest', 'Kurztest vor Ort',
 'Ein paar Stunden mit Einladungscode: alle Kacheln im Kreis, 3 Minuten je Kachel, alles sofort sichtbar.',
 '{
   "duration_seconds": 14400,
   "tiles": "all",
   "osm_date": null,
   "min_tile_seconds": 180,
   "base_points": 5,
   "pot_start": 15, "pot_step": 2, "pot_interval": 600, "pot_max": 30, "pot_after_score": 0,
   "pot_level_ratios": [0.4, 0.8],
   "location_counts": [3, 10], "location_factors": [1.0, 1.5, 2.0],
   "fade_strong": 1800, "fade_open": 3600,
   "team_window": 3600, "contested_ratio": 0.67,
   "round_min": 180, "round_max": 10800, "idle_end": 600,
   "speed_min_kmh": 0.5, "speed_max_kmh": 4, "still_max_seconds": 180,
   "gap_max_seconds": 120, "accuracy_max_m": 50, "simulated_counts": true,
   "daily_max_seconds": 14400,
   "track_buffer_seconds": 900, "send_interval_seconds": 15,
   "photo_required": true, "bags_max": 3, "bags_hint_min": 2,
   "report_after_days": 0, "report_after_score_days": 0,
   "foreign_delay": 0, "foreign_after_round_end": false,
   "public_team_min": 1, "active_min": 1,
   "team_changes_max": 3, "unique_team_colors": true,
   "visibility": "invite"
 }'::jsonb, 2);

-- Acht Teamfarben, kräftig und blass. Bernstein bleibt für Topf und „umkämpft“.
create table game.team_color (
  key text primary key,
  name text not null,
  strong text not null,
  pale text not null,
  sort int not null
);

insert into game.team_color (key, name, strong, pale, sort) values
('lila', 'Lila', '#7F77DD', '#CECBF6', 1),
('tuerkis', 'Türkis', '#1D9E75', '#9FE1CB', 2),
('koralle', 'Koralle', '#D85A30', '#F5C4B3', 3),
('magenta', 'Magenta', '#D4537E', '#F4C0D1', 4),
('blau', 'Blau', '#378ADD', '#B5D4F4', 5),
('gruen', 'Grün', '#639922', '#C0DD97', 6),
('schiefer', 'Schiefer', '#5F5E5A', '#D3D1C7', 7),
('rot', 'Rot', '#A32D2D', '#F7C1C1', 8);

create table game.challenge (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 3 and 80),
  template text not null references game.rule_template (key),
  rules jsonb not null,
  center extensions.geography(Point, 4326) not null,
  radius_m integer check (radius_m between 300 and 5000),
  area extensions.geography not null,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  timezone text not null default 'Europe/Berlin',
  visibility text not null default 'invite' check (visibility in ('public', 'invite')),
  invite_code text unique,
  status text not null default 'draft' check (status in ('draft', 'scheduled', 'running', 'ended')),
  osm_date date,
  osm_fetched_at timestamptz,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  check (ends_at > starts_at)
);

-- Statische Kachelliste (ODbL). Alle Zellen des Gebiets, auch nicht spielbare,
-- damit ein Spurpunkt über den nächsten Mittelpunkt in der richtigen Kachel landet.
create table game.tile (
  challenge_id uuid not null references game.challenge (id) on delete cascade,
  h3 text not null check (h3 ~ '^[0-9a-f]{15}$'),
  center extensions.geography(Point, 4326) not null,
  factor numeric(3, 1) not null default 1.0 check (factor between 1.0 and 3.0),
  name text not null,
  playable boolean not null default true,
  poi_count integer not null default 0,
  primary key (challenge_id, h3)
);
create index tile_center_idx on game.tile using gist (center);

create table game.team (
  id uuid primary key default gen_random_uuid(),
  challenge_id uuid not null references game.challenge (id) on delete cascade,
  name text not null check (char_length(name) between 2 and 40),
  color text references game.team_color (key),
  code text not null unique,
  is_open boolean not null default false,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  check (is_open or color is not null)
);
create unique index team_one_open on game.team (challenge_id) where is_open;
create unique index team_name_unique on game.team (challenge_id, lower(name));

create table game.tile_state (
  challenge_id uuid not null,
  h3 text not null,
  -- Topf: Wert zum Zeitpunkt pot_since, wächst nach challenge.rules.
  pot_base numeric(6, 2) not null,
  pot_since timestamptz not null,
  last_scored_at timestamptz,
  team_id uuid references game.team (id) on delete set null,
  contested boolean not null default false,
  -- Stand für fremde Augen, freigegeben nach foreign_delay.
  public_pot_base numeric(6, 2) not null,
  public_pot_since timestamptz not null,
  public_last_scored_at timestamptz,
  public_team_id uuid references game.team (id) on delete set null,
  updated_at timestamptz not null default now(),
  primary key (challenge_id, h3),
  foreign key (challenge_id, h3) references game.tile (challenge_id, h3) on delete cascade
);

create table game.profile (
  user_id uuid primary key references auth.users (id) on delete cascade,
  pseudonym text not null check (char_length(pseudonym) between 2 and 24),
  ranking_consent boolean,
  role text not null default 'player' check (role in ('player', 'admin')),
  age_confirmed_at timestamptz,
  consent_at timestamptz,
  created_at timestamptz not null default now()
);

create table game.team_member (
  id bigint generated always as identity primary key,
  team_id uuid not null references game.team (id) on delete cascade,
  challenge_id uuid not null references game.challenge (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  role text not null default 'member' check (role in ('founder', 'member')),
  since timestamptz not null default now(),
  until timestamptz
);
create unique index team_member_active on game.team_member (challenge_id, user_id) where until is null;
create index team_member_team_idx on game.team_member (team_id) where until is null;
create index team_member_user_idx on game.team_member (user_id) where until is null;

create table game.round (
  id uuid primary key default gen_random_uuid(),
  challenge_id uuid not null references game.challenge (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  team_id uuid references game.team (id) on delete set null,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  end_reason text check (end_reason in ('user', 'idle', 'max', 'challenge_end')),
  status text not null default 'running' check (status in ('running', 'awaiting_photo', 'counted', 'void')),
  void_reason text check (void_reason in ('too_short', 'no_photo', 'admin')),
  collect_seconds real not null default 0,
  last_active_at timestamptz,
  still_since timestamptz,
  bags numeric(2, 1) check (bags in (0.5, 1, 2, 3)),
  destination text check (destination in ('home_bin', 'pickup')),
  photo_path text,
  finished_at timestamptz
);
create unique index round_one_running on game.round (user_id) where status = 'running';
create index round_challenge_status_idx on game.round (challenge_id, status);

-- Spurpunkte, 7 Tage. Ort nie in Logs.
create table game.track_point (
  id bigint generated always as identity primary key,
  round_id uuid not null references game.round (id) on delete cascade,
  server_time timestamptz not null,
  device_time timestamptz not null,
  location extensions.geography(Point, 4326) not null,
  accuracy real not null,
  h3 text,
  simulated boolean not null default false,
  received_at timestamptz not null default now()
);
create index track_point_round_idx on game.track_point (round_id, server_time);
create index track_point_received_idx on game.track_point (received_at);

-- Eine Zeile je Person, Kachel und Minute mit der Sammelzeit in dieser Minute.
create table game.collect_minute (
  challenge_id uuid not null references game.challenge (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  h3 text not null,
  minute timestamptz not null,
  team_id uuid references game.team (id) on delete set null,
  round_id uuid references game.round (id) on delete cascade,
  seconds real not null check (seconds between 0 and 60),
  primary key (challenge_id, user_id, h3, minute)
);
create index collect_minute_tile_idx on game.collect_minute (challenge_id, h3, minute);
create index collect_minute_round_idx on game.collect_minute (round_id);

-- Wertungen: eine je Person, Kachel und Tag.
create table game.score (
  id uuid primary key default gen_random_uuid(),
  challenge_id uuid not null references game.challenge (id) on delete cascade,
  h3 text not null,
  user_id uuid not null references auth.users (id) on delete cascade,
  team_id uuid references game.team (id) on delete set null,
  round_id uuid not null references game.round (id) on delete cascade,
  day date not null,
  scored_at timestamptz not null default now(),
  base_points integer not null,
  pot numeric(6, 2) not null,
  factor numeric(3, 1) not null,
  points integer not null,
  valid boolean not null default false,
  final boolean not null default false,
  released boolean not null default false,
  team_after uuid references game.team (id) on delete set null,
  unique (challenge_id, user_id, h3, day),
  foreign key (challenge_id, h3) references game.tile (challenge_id, h3) on delete cascade
);
create index score_challenge_team_idx on game.score (challenge_id, team_id) where valid;
create index score_round_idx on game.score (round_id);
create index score_unreleased_idx on game.score (challenge_id) where not released;

alter table game.rule_template enable row level security;
alter table game.team_color enable row level security;
alter table game.challenge enable row level security;
alter table game.tile enable row level security;
alter table game.tile_state enable row level security;
alter table game.team enable row level security;
alter table game.profile enable row level security;
alter table game.team_member enable row level security;
alter table game.round enable row level security;
alter table game.track_point enable row level security;
alter table game.collect_minute enable row level security;
alter table game.score enable row level security;

revoke all on all tables in schema game from public, anon, authenticated;
