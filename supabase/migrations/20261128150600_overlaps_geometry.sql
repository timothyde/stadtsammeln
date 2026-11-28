-- Überschneidung mit öffentlichen Challenges über Geometry statt Geography.
-- In der Cloud (PostGIS 3.3.7) scheiterte die Freigabe einer Anfrage für Olfen über die API mit
-- „lwgeom_distance_spheroid returned negative!“: st_intersects auf Geography rechnet über einen
-- Abstand auf dem Sphäroid und nutzt bei wiederholten Aufrufen mit derselben Fläche einen
-- zwischengespeicherten Baum. Direkt in SQL ließ es sich nicht nachstellen.
-- st_intersects auf Geometry (GEOS, Längen- und Breitengrade) entscheidet dasselbe für Gebiete in
-- Deutschland, die Fläche der Schnittmenge bleibt wie bisher in m² auf dem Sphäroid.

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
    and st_intersects(c.area::geometry, p_area::geometry)
    and st_area(st_intersection(c.area::geometry, p_area::geometry)::geography) > 5000
  union all
  select 'request', r.id, coalesce(r.name, 'Anfrage ohne Namen'), r.starts_at, r.ends_at
  from game.challenge_request r
  where p_area is not null and p_from is not null and p_to is not null
    and r.status = 'approved' and r.visibility = 'public' and r.area is not null
    and r.id is distinct from p_request
    and r.starts_at < p_to and r.ends_at > p_from
    and st_intersects(r.area::geometry, p_area::geometry)
    and st_area(st_intersection(r.area::geometry, p_area::geometry)::geography) > 5000
$$;
