-- Anfragen der Veranstalter: Zeitraum und Sichtbarkeit der angelegten Challenge dazu.
-- Gestartet, verschoben oder vorzeitig beendet weicht er vom Vorschlag der Anfrage ab.
-- Neue Spalten hinten angehängt, damit `create or replace view` die bestehenden behält.

create or replace view public.my_requests with (security_barrier = true) as
select r.id,
       r.status,
       r.area_kind,
       r.zones,
       extensions.st_asgeojson(game.request_shape(r), 6)::jsonb as area_geojson,
       extensions.st_y(r.circle_center::extensions.geometry) as circle_lat,
       extensions.st_x(r.circle_center::extensions.geometry) as circle_lon,
       r.circle_radius_m,
       case when r.drawn is not null then extensions.st_asgeojson(r.drawn, 6)::jsonb end as drawn_geojson,
       r.municipality,
       r.municipality_ags,
       r.name,
       r.description,
       r.starts_at,
       r.ends_at,
       r.template,
       t.name as template_name,
       r.overrides,
       game.merge_rules(r.template, r.overrides) as rules,
       r.visibility,
       r.host_public,
       r.terms_accepted_at,
       r.admin_changes,
       r.submitted_at,
       r.decided_at,
       r.decision_reason,
       r.closed_reason,
       r.closed_at,
       r.preview - 'computed_at' as preview,
       r.center_name,
       r.job_task = 'preview' as preview_pending,
       game.request_errors(r, 'submit') as errors,
       r.challenge_id,
       coalesce(c.name, r.challenge_name) as challenge_name,
       c.status as challenge_status,
       r.created_at,
       r.updated_at,
       c.starts_at as challenge_starts_at,
       c.ends_at as challenge_ends_at,
       c.visibility as challenge_visibility
from game.challenge_request r
left join game.rule_template t on t.key = r.template
left join game.challenge c on c.id = r.challenge_id
where r.user_id = auth.uid();
