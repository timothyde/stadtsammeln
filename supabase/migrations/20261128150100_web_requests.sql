-- Web-App: Kontaktdaten und Anfragen der Veranstalter, Prüfung und Freigabe durch den Super-Admin
-- (unterlagen/web.md, „Konto und Kontaktdaten“, „Challenge anfragen“, „Freigabe“).
-- Alle Regeln (Pflichtfelder, Zeitraum, Größe, Überschneidung, Grenzen je Konto, Statuswechsel)
-- stehen hier, die Web-App zeigt nur an, was zurückkommt.

-- Hilfen ------------------------------------------------------------------------------------

-- Konto mit bestätigter E-Mail, nicht anonym. Gibt die Adresse zurück.
create or replace function game.require_email_account(p_user uuid)
returns text
language plpgsql stable
security definer
set search_path = game, auth, pg_temp
as $$
declare
  v_email text;
  v_confirmed timestamptz;
  v_anon boolean;
begin
  if p_user is null then
    raise exception 'Bitte zuerst anmelden.' using errcode = '28000';
  end if;
  select u.email, u.email_confirmed_at, coalesce(u.is_anonymous, false)
  into v_email, v_confirmed, v_anon
  from auth.users u where u.id = p_user;
  if v_anon or v_email is null or v_confirmed is null then
    raise exception 'Bitte mit deiner E-Mail-Adresse anmelden.' using errcode = '28000', hint = 'email_required';
  end if;
  return v_email;
end
$$;

-- Veranstalter mit Kontaktdaten, nicht gesperrt, nicht in Löschung.
create or replace function game.require_organizer(p_user uuid)
returns game.organizer
language plpgsql stable
set search_path = game, pg_temp
as $$
declare
  v game.organizer;
begin
  perform game.require_email_account(p_user);
  select * into v from game.organizer where user_id = p_user;
  if not found then
    raise exception 'Bitte zuerst deine Kontaktdaten eintragen.' using errcode = 'P0001', hint = 'organizer_missing';
  end if;
  if v.blocked_at is not null then
    raise exception 'Dein Konto ist gesperrt. Bei Fragen schreib uns.' using errcode = '42501', hint = 'organizer_blocked';
  end if;
  if v.delete_after is not null then
    raise exception 'Dein Konto wird gelöscht, sobald deine Challenge vorbei ist.' using errcode = '42501', hint = 'organizer_deleting';
  end if;
  return v;
end
$$;

-- Kurzfassung einer Anfrage für Protokoll und „geändert“: ohne Koordinaten.
create or replace function game.request_summary(r game.challenge_request)
returns jsonb
language sql stable
as $$
  select jsonb_build_object(
    'name', r.name,
    'municipality', r.municipality,
    'area', jsonb_build_object(
      'kind', r.area_kind,
      'zones', (select coalesce(jsonb_agg(coalesce(z ->> 'name', z ->> 'postal_code', z ->> 'ags')), '[]'::jsonb)
                from jsonb_array_elements(r.zones) z),
      'drawn', r.drawn is not null,
      'circle_radius_m', r.circle_radius_m,
      'drawn_hash', case when r.drawn is not null then md5(extensions.st_asbinary(r.drawn::extensions.geometry)) end,
      'circle_hash', case when r.circle_center is not null then md5(extensions.st_asbinary(r.circle_center::extensions.geometry)) end),
    'starts_at', r.starts_at,
    'ends_at', r.ends_at,
    'template', r.template,
    'overrides', r.overrides,
    'visibility', r.visibility,
    'host_public', r.host_public,
    'description', r.description)
$$;

-- Unterschiede zweier Kurzfassungen: {feld: {before, after}}. Prüfsummen der Flächen bleiben intern.
create or replace function game.summary_diff(p_before jsonb, p_after jsonb)
returns jsonb
language sql immutable
as $$
  select coalesce(jsonb_object_agg(k, jsonb_build_object(
           'before', case when k = 'area' then (p_before -> k) - 'drawn_hash' - 'circle_hash' else p_before -> k end,
           'after', case when k = 'area' then (p_after -> k) - 'drawn_hash' - 'circle_hash' else p_after -> k end)), '{}'::jsonb)
  from jsonb_object_keys(p_after) k
  where (p_before -> k) is distinct from (p_after -> k)
$$;

-- Übernimmt Änderungen an einer Anfrage aus p. Nur vorhandene Schlüssel ändern etwas.
--   area: {kind, zones: [...], drawn: GeoJSON, circle: {lat, lon, radius_m}}
--   name, description, starts_at, ends_at, template, visibility, host_public,
--   nur Super-Admin: municipality, municipality_ags, overrides
-- Ändern sich Gebiet oder Raster, rechnet der Job die Vorschau neu. Gibt die Unterschiede zurück.
create or replace function game.request_apply(p_request uuid, p jsonb, p_admin boolean)
returns jsonb
language plpgsql
set search_path = game, extensions, pg_temp
as $$
declare
  v_old game.challenge_request;
  v game.challenge_request;
  a jsonb;
  z jsonb;
  v_zones jsonb := '[]'::jsonb;
  v_geom geometry;
  v_txt text;
  v_lat double precision;
  v_lon double precision;
  v_r integer;
  v_tpl jsonb;
  v_area_changed boolean := false;
  v_grid_changed boolean := false;
  v_diff jsonb;
begin
  select * into v_old from game.challenge_request where id = p_request for update;
  v := v_old;
  p := coalesce(p, '{}'::jsonb);

  -- Gebiet -------------------------------------------------------------
  if p ? 'area' then
    a := coalesce(p -> 'area', '{}'::jsonb);
    v.area_kind := nullif(a ->> 'kind', '');
    if v.area_kind is not null and v.area_kind not in ('municipality', 'district', 'postal_code', 'circle', 'drawn') then
      raise exception 'Unbekannte Art von Gebiet.' using errcode = '22023', hint = 'area_kind';
    end if;
    v.zones := '[]'::jsonb;
    v.drawn := null;
    v.circle_center := null;
    v.circle_radius_m := null;

    if v.area_kind in ('municipality', 'district', 'postal_code') then
      if jsonb_typeof(coalesce(a -> 'zones', '[]'::jsonb)) <> 'array' then
        raise exception 'Zonen fehlen.' using errcode = '22023', hint = 'zones';
      end if;
      for z in select * from jsonb_array_elements(coalesce(a -> 'zones', '[]'::jsonb)) loop
        if v.area_kind = 'municipality' then
          if coalesce(z ->> 'ags', '') !~ '^[0-9]{8}$' or char_length(btrim(coalesce(z ->> 'name', ''))) not between 2 and 80 then
            raise exception 'Kommune braucht Gemeindeschlüssel (8 Ziffern) und Namen.' using errcode = '22023', hint = 'zones';
          end if;
          z := jsonb_build_object('ags', z ->> 'ags', 'name', btrim(z ->> 'name'));
        elsif v.area_kind = 'district' then
          if coalesce(z ->> 'relation', '') !~ '^[0-9]{1,12}$' or char_length(btrim(coalesce(z ->> 'name', ''))) not between 2 and 80 then
            raise exception 'Stadtteil braucht eine OSM-Relation und einen Namen.' using errcode = '22023', hint = 'zones';
          end if;
          if coalesce(z ->> 'ags', '') <> '' and z ->> 'ags' !~ '^[0-9]{8}$' then
            raise exception 'Der Gemeindeschlüssel braucht 8 Ziffern.' using errcode = '22023', hint = 'zones';
          end if;
          z := jsonb_strip_nulls(jsonb_build_object('relation', (z ->> 'relation')::bigint, 'name', btrim(z ->> 'name'),
                                                    'municipality', nullif(btrim(coalesce(z ->> 'municipality', '')), ''),
                                                    'ags', nullif(z ->> 'ags', '')));
        else
          if coalesce(z ->> 'postal_code', '') !~ '^[0-9]{5}$' then
            raise exception 'Postleitzahlen haben 5 Ziffern.' using errcode = '22023', hint = 'zones';
          end if;
          z := jsonb_strip_nulls(jsonb_build_object('postal_code', z ->> 'postal_code',
                                                    'name', nullif(btrim(coalesce(z ->> 'name', '')), '')));
        end if;
        if not v_zones @> jsonb_build_array(z) then
          v_zones := v_zones || jsonb_build_array(z);
        end if;
      end loop;
      if jsonb_array_length(v_zones) > 10 then
        raise exception 'Höchstens zehn Zonen in einem Gebiet.' using errcode = '22023', hint = 'zones';
      end if;
      v.zones := v_zones;
      if v.area_kind = 'municipality' and jsonb_array_length(v_zones) > 0 then
        v.municipality := v_zones -> 0 ->> 'name';
        v.municipality_ags := v_zones -> 0 ->> 'ags';
      elsif v.area_kind = 'district' and jsonb_array_length(v_zones) > 0 then
        v.municipality := coalesce(v_zones -> 0 ->> 'municipality', v.municipality);
        v.municipality_ags := coalesce(v_zones -> 0 ->> 'ags', v.municipality_ags);
      end if;

    elsif v.area_kind = 'drawn' and jsonb_typeof(a -> 'drawn') = 'object' then
      begin
        v_geom := st_setsrid(st_geomfromgeojson((a -> 'drawn')::text), 4326);
      exception when others then
        raise exception 'Die gezeichnete Fläche ist kein gültiges GeoJSON.' using errcode = '22023', hint = 'drawn_invalid';
      end;
      if geometrytype(v_geom) not in ('POLYGON', 'MULTIPOLYGON') then
        raise exception 'Die gezeichnete Fläche muss eine Fläche sein.' using errcode = '22023', hint = 'drawn_invalid';
      end if;
      if st_npoints(v_geom) > 5000 then
        raise exception 'Die Fläche hat zu viele Ecken (höchstens 5.000).' using errcode = '22023', hint = 'drawn_invalid';
      end if;
      if not st_isvalid(v_geom) then
        v_geom := st_multi(st_collectionextract(st_makevalid(v_geom), 3));
      end if;
      if st_isempty(v_geom) or not game.in_germany(v_geom::geography) then
        raise exception 'Die Fläche muss in Deutschland liegen.' using errcode = '22023', hint = 'outside_germany';
      end if;
      if st_area(v_geom::geography) < 10000 then
        raise exception 'Die Fläche ist zu klein (mindestens 1 Hektar).' using errcode = '22023', hint = 'drawn_small';
      end if;
      if st_area(v_geom::geography) > 250e6 then
        raise exception 'Die Fläche ist zu groß (höchstens 250 km²). Teile sie in mehrere Challenges.' using errcode = '22023', hint = 'drawn_large';
      end if;
      v.drawn := v_geom::geography;

    elsif v.area_kind = 'circle' and jsonb_typeof(a -> 'circle') = 'object' then
      v_lat := (a -> 'circle' ->> 'lat')::double precision;
      v_lon := (a -> 'circle' ->> 'lon')::double precision;
      v_r := round((a -> 'circle' ->> 'radius_m')::numeric)::integer;
      if v_lat is null or v_lon is null then
        raise exception 'Der Mittelpunkt des Kreises fehlt.' using errcode = '22023', hint = 'circle';
      end if;
      if v_r is null or v_r not between 300 and 5000 then
        raise exception 'Der Kreis braucht 300 m bis 5 km.' using errcode = '22023', hint = 'circle_radius';
      end if;
      v.circle_center := st_setsrid(st_makepoint(v_lon, v_lat), 4326)::geography;
      if not game.in_germany(v.circle_center) then
        raise exception 'Der Kreis muss in Deutschland liegen.' using errcode = '22023', hint = 'outside_germany';
      end if;
      v.circle_radius_m := v_r;
    end if;

    v_area_changed := v.area_kind is distinct from v_old.area_kind
      or v.zones is distinct from v_old.zones
      or v.circle_radius_m is distinct from v_old.circle_radius_m
      or (v.drawn is null) <> (v_old.drawn is null)
      or (v.drawn is not null and not st_equals(v.drawn::geometry, v_old.drawn::geometry))
      or (v.circle_center is null) <> (v_old.circle_center is null)
      or (v.circle_center is not null and not st_equals(v.circle_center::geometry, v_old.circle_center::geometry));
  end if;

  -- Übrige Felder ------------------------------------------------------
  if p ? 'name' then
    v.name := nullif(btrim(p ->> 'name'), '');
    if char_length(v.name) not between 3 and 80 then
      raise exception 'Der Name braucht 3 bis 80 Zeichen.' using errcode = '22023', hint = 'name';
    end if;
  end if;
  if p ? 'description' then
    v.description := nullif(btrim(p ->> 'description'), '');
    if char_length(v.description) > 2000 then
      raise exception 'Die Beschreibung hat höchstens 2.000 Zeichen.' using errcode = '22023', hint = 'description';
    end if;
  end if;
  begin
    if p ? 'starts_at' then v.starts_at := nullif(p ->> 'starts_at', '')::timestamptz; end if;
    if p ? 'ends_at' then v.ends_at := nullif(p ->> 'ends_at', '')::timestamptz; end if;
  exception when others then
    raise exception 'Start oder Ende ist kein gültiges Datum.' using errcode = '22023', hint = 'period';
  end;
  if v.starts_at is not null and v.ends_at is not null and v.ends_at <= v.starts_at then
    raise exception 'Das Ende muss nach dem Start liegen.' using errcode = '22023', hint = 'period';
  end if;
  if p ? 'template' then
    v.template := nullif(p ->> 'template', '');
    if v.template is not null and not exists (select 1 from game.rule_template t where t.key = v.template) then
      raise exception 'Unbekannte Vorlage.' using errcode = '22023', hint = 'template';
    end if;
  end if;
  if p ? 'visibility' then
    v.visibility := nullif(p ->> 'visibility', '');
    if v.visibility is not null and v.visibility not in ('public', 'invite') then
      raise exception 'Sichtbarkeit ist öffentlich oder privat.' using errcode = '22023', hint = 'visibility';
    end if;
  end if;
  if p ? 'host_public' then
    v.host_public := coalesce((p ->> 'host_public')::boolean, false);
  end if;

  if p_admin then
    if p ? 'municipality' then
      v.municipality := nullif(btrim(p ->> 'municipality'), '');
      if char_length(v.municipality) not between 2 and 80 then
        raise exception 'Der Name der Kommune braucht 2 bis 80 Zeichen.' using errcode = '22023', hint = 'municipality';
      end if;
    end if;
    if p ? 'municipality_ags' then
      v.municipality_ags := nullif(btrim(p ->> 'municipality_ags'), '');
      if v.municipality_ags !~ '^[0-9]{8}$' then
        raise exception 'Der Gemeindeschlüssel braucht 8 Ziffern.' using errcode = '22023', hint = 'municipality_ags';
      end if;
    end if;
    if p ? 'overrides' then
      if jsonb_typeof(coalesce(p -> 'overrides', '{}'::jsonb)) <> 'object' then
        raise exception 'Überschreibungen sind ein Objekt.' using errcode = '22023', hint = 'overrides';
      end if;
      select t.rules into v_tpl from game.rule_template t where t.key = coalesce(v.template, 'kommune_21');
      if exists (select 1 from jsonb_each(coalesce(p -> 'overrides', '{}'::jsonb)) e
                 where not v_tpl ? e.key or jsonb_typeof(e.value) <> jsonb_typeof(v_tpl -> e.key)) then
        raise exception 'Unbekannter Regelwert oder falscher Typ.' using errcode = '22023', hint = 'overrides';
      end if;
      -- Nur Werte, die von der Vorlage abweichen.
      v.overrides := coalesce((select jsonb_object_agg(e.key, e.value)
                               from jsonb_each(coalesce(p -> 'overrides', '{}'::jsonb)) e
                               where e.value is distinct from v_tpl -> e.key), '{}'::jsonb);
      if (game.merge_rules(coalesce(v.template, 'kommune_21'), v.overrides) ->> 'tile_edge_m')::numeric not between 30 and 300 then
        raise exception 'Die Kantenlänge der Kacheln braucht 30 bis 300 m.' using errcode = '22023', hint = 'overrides';
      end if;
    end if;
  end if;

  -- Raster: Kantenlänge und „nur bebaut“ entscheiden über die Kacheln, dann neu rechnen.
  v_grid_changed := (game.merge_rules(v.template, v.overrides) -> 'tile_edge_m') is distinct from
                    (game.merge_rules(v_old.template, v_old.overrides) -> 'tile_edge_m')
                 or (game.merge_rules(v.template, v.overrides) -> 'tiles') is distinct from
                    (game.merge_rules(v_old.template, v_old.overrides) -> 'tiles');

  if v_area_changed then
    v.area := null;
    v.center := null;
    v.center_name := null;
    v.preview := null;
    v.preview_tiles := null;
  end if;
  if (v_area_changed or v_grid_changed) and v.status <> 'draft' and v.area_kind is not null then
    v.job_task := 'preview';
    v.job_attempts := 0;
    v.job_error := null;
    v.job_locked_until := null;
  end if;

  v_diff := game.summary_diff(game.request_summary(v_old), game.request_summary(v));
  if v_diff = '{}'::jsonb and not v_area_changed then
    return '{}'::jsonb;
  end if;

  update game.challenge_request set
    area_kind = v.area_kind, zones = v.zones, drawn = v.drawn, circle_center = v.circle_center,
    circle_radius_m = v.circle_radius_m, area = v.area, center = v.center, center_name = v.center_name,
    preview = v.preview, preview_tiles = v.preview_tiles, municipality = v.municipality,
    municipality_ags = v.municipality_ags, name = v.name, description = v.description,
    starts_at = v.starts_at, ends_at = v.ends_at, template = v.template, overrides = v.overrides,
    visibility = v.visibility, host_public = v.host_public, job_task = v.job_task,
    job_attempts = v.job_attempts, job_error = v.job_error, job_locked_until = v.job_locked_until,
    updated_at = now()
  where id = p_request;
  return v_diff;
end
$$;

-- Konto und Kontaktdaten --------------------------------------------------------------------

-- Kontaktdaten setzen oder ändern. p: {first_name, last_name, street, house_number, postal_code, city,
-- organization?, organization_kind?, phone?}. Ohne Angabe bleiben Organisation und Telefon leer.
create or replace function public.set_organizer(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_old game.organizer;
  f text;
  v jsonb := '{}'::jsonb;
begin
  perform game.require_email_account(v_uid);
  select * into v_old from game.organizer where user_id = v_uid;
  if v_old.blocked_at is not null then
    raise exception 'Dein Konto ist gesperrt. Bei Fragen schreib uns.' using errcode = '42501', hint = 'organizer_blocked';
  end if;
  if v_old.delete_after is not null then
    raise exception 'Dein Konto wird gelöscht, sobald deine Challenge vorbei ist.' using errcode = '42501', hint = 'organizer_deleting';
  end if;

  foreach f in array array['first_name', 'last_name', 'street', 'house_number', 'postal_code', 'city',
                           'organization', 'organization_kind', 'phone'] loop
    v := v || jsonb_build_object(f, nullif(regexp_replace(btrim(coalesce(p ->> f, '')), '\s+', ' ', 'g'), ''));
  end loop;

  if v ->> 'first_name' is null or char_length(v ->> 'first_name') > 80 then
    raise exception 'Bitte den Vornamen angeben.' using errcode = '22023', hint = 'first_name';
  end if;
  if v ->> 'last_name' is null or char_length(v ->> 'last_name') > 80 then
    raise exception 'Bitte den Nachnamen angeben.' using errcode = '22023', hint = 'last_name';
  end if;
  if v ->> 'street' is null or char_length(v ->> 'street') not between 2 and 120 then
    raise exception 'Bitte die Straße angeben.' using errcode = '22023', hint = 'street';
  end if;
  if v ->> 'house_number' is null or char_length(v ->> 'house_number') > 20 then
    raise exception 'Bitte die Hausnummer angeben.' using errcode = '22023', hint = 'house_number';
  end if;
  if coalesce(v ->> 'postal_code', '') !~ '^[0-9]{5}$' then
    raise exception 'Die Postleitzahl hat 5 Ziffern.' using errcode = '22023', hint = 'postal_code';
  end if;
  if v ->> 'city' is null or char_length(v ->> 'city') not between 2 and 80 then
    raise exception 'Bitte den Ort angeben.' using errcode = '22023', hint = 'city';
  end if;
  if v ->> 'organization' is not null and char_length(v ->> 'organization') not between 2 and 120 then
    raise exception 'Der Name der Organisation braucht 2 bis 120 Zeichen.' using errcode = '22023', hint = 'organization';
  end if;
  if v ->> 'organization_kind' is not null
     and v ->> 'organization_kind' not in ('verein', 'schule', 'kommune', 'unternehmen', 'sonstige') then
    raise exception 'Unbekannte Art von Organisation.' using errcode = '22023', hint = 'organization_kind';
  end if;
  if v ->> 'organization' is null then
    v := v || '{"organization_kind": null}'::jsonb;
  elsif v ->> 'organization_kind' is null then
    v := v || '{"organization_kind": "sonstige"}'::jsonb;
  end if;
  if v ->> 'phone' is not null and v ->> 'phone' !~ '^[0-9 +()/-]{6,30}$' then
    raise exception 'Die Telefonnummer enthält nur Ziffern, Leerzeichen und + ( ) / -.' using errcode = '22023', hint = 'phone';
  end if;

  insert into game.organizer (user_id, first_name, last_name, street, house_number, postal_code, city,
                              organization, organization_kind, phone)
  values (v_uid, v ->> 'first_name', v ->> 'last_name', v ->> 'street', v ->> 'house_number', v ->> 'postal_code',
          v ->> 'city', v ->> 'organization', v ->> 'organization_kind', v ->> 'phone')
  on conflict (user_id) do update set
    first_name = excluded.first_name, last_name = excluded.last_name, street = excluded.street,
    house_number = excluded.house_number, postal_code = excluded.postal_code, city = excluded.city,
    organization = excluded.organization, organization_kind = excluded.organization_kind,
    phone = excluded.phone, reminded_at = null, updated_at = now();

  return (select to_jsonb(m) from public.my_organizer m);
end
$$;

-- Entfernt ein Veranstalterkonto: Entwürfe weg, offene Anfragen zurückgezogen, alle Anfragen ohne
-- Person, das Konto in auth.users gelöscht (die Kontaktdaten gehen per Kaskade mit).
create or replace function game.purge_organizer(p_user uuid)
returns void
language plpgsql
security definer
set search_path = game, auth, pg_temp
as $$
begin
  delete from game.challenge_request where user_id = p_user and status = 'draft';
  update game.challenge_request
  set status = 'withdrawn', decided_at = now(), job_task = null, updated_at = now()
  where user_id = p_user and status in ('submitted', 'in_review');
  update game.challenge_request
  set user_id = null, description = null, anonymized_at = now(), updated_at = now()
  where user_id = p_user;
  delete from auth.users where id = p_user;
end
$$;

-- Konto löschen. Mit geplanter oder laufender Challenge erst nach deren Ende, bis dahin gesperrt.
create or replace function public.delete_organizer()
returns jsonb
language plpgsql
security definer
set search_path = game, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_until timestamptz;
begin
  perform game.require_email_account(v_uid);
  if game.is_admin(v_uid) then
    raise exception 'Konten von Admins lassen sich hier nicht löschen.' using errcode = '42501', hint = 'admin_account';
  end if;
  select max(coalesce(c.ends_at, r.ends_at)) into v_until
  from game.challenge_request r
  left join game.challenge c on c.id = r.challenge_id
  where r.user_id = v_uid
    and (r.status = 'approved' or (r.status = 'created' and c.status in ('draft', 'scheduled', 'running')));
  if v_until is not null then
    update game.organizer set delete_after = v_until, updated_at = now() where user_id = v_uid;
    return jsonb_build_object('deleted', false, 'delete_after', v_until);
  end if;
  perform game.purge_organizer(v_uid);
  return jsonb_build_object('deleted', true);
end
$$;

-- Anfragen der Veranstalter -----------------------------------------------------------------

-- Entwurf anlegen (p_request null) oder ändern, solange nicht entschieden ist.
create or replace function public.save_request(p_request uuid default null, p jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid := p_request;
  v_status text;
begin
  perform game.require_organizer(v_uid);
  if v_id is null then
    if (select count(*) from game.challenge_request
        where user_id = v_uid and status in ('draft', 'submitted', 'in_review')) >= 3 then
      raise exception 'Höchstens drei offene Anfragen je Konto. Schließe erst eine ab oder zieh sie zurück.'
        using errcode = 'P0001', hint = 'too_many_open';
    end if;
    insert into game.challenge_request (user_id) values (v_uid) returning id into v_id;
  else
    select status into v_status from game.challenge_request where id = v_id and user_id = v_uid;
    if not found then
      raise exception 'Anfrage nicht gefunden.' using errcode = 'P0002';
    end if;
    if v_status not in ('draft', 'submitted', 'in_review') then
      raise exception 'Über diese Anfrage ist schon entschieden. Änderungen bitte per Mail.' using errcode = 'P0001', hint = 'already_decided';
    end if;
  end if;
  perform game.request_apply(v_id, p, false);
  return (select to_jsonb(r) from public.my_requests r where r.id = v_id);
end
$$;

-- Absenden: Zustimmung zu den Bedingungen, Pflichtangaben prüfen, Vorschau anstoßen, Mails.
create or replace function public.submit_request(p_request uuid, p_terms boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v game.challenge_request;
  v_errors jsonb;
  v_admin uuid;
begin
  perform game.require_organizer(v_uid);
  select * into v from game.challenge_request where id = p_request and user_id = v_uid for update;
  if not found then
    raise exception 'Anfrage nicht gefunden.' using errcode = 'P0002';
  end if;
  if v.status <> 'draft' then
    raise exception 'Die Anfrage ist schon abgeschickt.' using errcode = 'P0001', hint = 'already_submitted';
  end if;
  if coalesce(p_terms, false) then
    v.terms_accepted_at := coalesce(v.terms_accepted_at, now());
  end if;
  v_errors := game.request_errors(v, 'submit');
  if jsonb_array_length(v_errors) > 0 then
    raise exception '%', (select string_agg(e ->> 'message', ' ') from jsonb_array_elements(v_errors) e)
      using errcode = 'P0001', hint = 'incomplete', detail = v_errors::text;
  end if;

  update game.challenge_request
  set status = 'submitted', terms_accepted_at = v.terms_accepted_at, submitted_at = now(),
      job_task = 'preview', job_attempts = 0, job_error = null, job_locked_until = null, updated_at = now()
  where id = p_request;

  perform game.queue_mail('request_submitted', v_uid, p_request, null, jsonb_build_object('name', v.name));
  for v_admin in select * from game.web_admins() loop
    perform game.queue_mail('request_new', v_admin, p_request, null,
                            jsonb_build_object('name', v.name, 'municipality', v.municipality));
  end loop;
  return (select to_jsonb(r) from public.my_requests r where r.id = p_request);
end
$$;

-- Zurückziehen, solange nicht entschieden ist. Entwürfe verschwinden ganz.
create or replace function public.withdraw_request(p_request uuid)
returns jsonb
language plpgsql
security definer
set search_path = game, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_status text;
begin
  perform game.require_email_account(v_uid);
  select status into v_status from game.challenge_request where id = p_request and user_id = v_uid for update;
  if not found then
    raise exception 'Anfrage nicht gefunden.' using errcode = 'P0002';
  end if;
  if v_status = 'draft' then
    delete from game.challenge_request where id = p_request;
    return jsonb_build_object('id', p_request, 'deleted', true);
  end if;
  if v_status not in ('submitted', 'in_review') then
    raise exception 'Über diese Anfrage ist schon entschieden.' using errcode = 'P0001', hint = 'already_decided';
  end if;
  update game.challenge_request
  set status = 'withdrawn', decided_at = now(), job_task = null, job_locked_until = null, updated_at = now()
  where id = p_request;
  return (select to_jsonb(r) from public.my_requests r where r.id = p_request);
end
$$;

-- Fläche und ungefähre Kachelzahl für die Karte im Formular. Rechnet nur, speichert nichts.
-- p_area: GeoJSON (Polygon oder MultiPolygon) oder {circle: {lat, lon, radius_m}}.
create or replace function public.estimate_area(p_area jsonb, p_template text default 'kommune_21')
returns jsonb
language plpgsql stable
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_geom geography;
  v_rules jsonb := game.merge_rules(coalesce(p_template, 'kommune_21'), '{}'::jsonb);
  v_m2 double precision;
  v_tiles integer;
begin
  perform game.require_email_account(auth.uid());
  if v_rules is null then
    raise exception 'Unbekannte Vorlage.' using errcode = '22023', hint = 'template';
  end if;
  begin
    if p_area ? 'circle' then
      v_geom := st_buffer(st_setsrid(st_makepoint((p_area -> 'circle' ->> 'lon')::double precision,
                                                  (p_area -> 'circle' ->> 'lat')::double precision), 4326)::geography,
                          least(5000, greatest(300, (p_area -> 'circle' ->> 'radius_m')::double precision)), 18);
    else
      v_geom := st_setsrid(st_geomfromgeojson(p_area::text), 4326)::geography;
    end if;
  exception when others then
    raise exception 'Keine gültige Fläche.' using errcode = '22023', hint = 'area_invalid';
  end;
  v_m2 := st_area(v_geom);
  -- Mit Ring: eine Kachelreihe rund um das Gebiet.
  v_tiles := ceil((v_m2 + st_perimeter(v_geom) * 1.5 * (v_rules ->> 'tile_edge_m')::double precision)
                  / game.tile_area_m2(v_rules))::integer;
  return jsonb_build_object(
    'area_km2', round((v_m2 / 1e6)::numeric, 2),
    'tiles_approx', v_tiles,
    'tiles_max', 12000,
    'too_large', v_tiles > 12000,
    'in_germany', game.in_germany(v_geom),
    'tile_edge_m', (v_rules ->> 'tile_edge_m')::numeric);
end
$$;

-- Super-Admin: Anfragen ------------------------------------------------------------------------

-- Geöffnet: aus „Neu“ wird „In Prüfung“.
create or replace function public.admin_review_request(p_request uuid)
returns jsonb
language plpgsql
security definer
set search_path = game, pg_temp
as $$
begin
  perform game.require_admin(true);
  update game.challenge_request
  set status = case when status = 'submitted' then 'in_review' else status end,
      reviewed_at = coalesce(reviewed_at, now())
  where id = p_request and status in ('submitted', 'in_review');
  return (select to_jsonb(r) - 'preview_tiles' from public.admin_requests r where r.id = p_request);
end
$$;

-- Ändern: Name, Kommune, Gebiet, Zeitraum, Vorlage, Überschreibungen, Sichtbarkeit. Die anfragende
-- Person sieht die geänderten Werte (admin_changes), das Protokoll hält vorher und nachher fest.
create or replace function public.admin_update_request(p_request uuid, p jsonb, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_via text := game.require_admin(true);
  v game.challenge_request;
  v_diff jsonb;
  v_changes jsonb;
  k text;
begin
  select * into v from game.challenge_request where id = p_request for update;
  if not found then
    raise exception 'Anfrage nicht gefunden.' using errcode = 'P0002';
  end if;
  if v.status not in ('submitted', 'in_review') then
    raise exception 'Nur offene Anfragen lassen sich ändern.' using errcode = 'P0001', hint = 'not_open';
  end if;
  v_diff := game.request_apply(p_request, p, true);
  if v_diff = '{}'::jsonb then
    return (select to_jsonb(r) - 'preview_tiles' from public.admin_requests r where r.id = p_request);
  end if;
  -- Erster Wert vorher bleibt, nachher wird jeweils der neueste.
  v_changes := v.admin_changes;
  for k in select jsonb_object_keys(v_diff) loop
    v_changes := v_changes || jsonb_build_object(k, jsonb_build_object(
      'before', coalesce(v_changes -> k -> 'before', v_diff -> k -> 'before'),
      'after', v_diff -> k -> 'after'));
  end loop;
  update game.challenge_request
  set admin_changes = v_changes, status = 'in_review', reviewed_at = coalesce(reviewed_at, now())
  where id = p_request;
  perform game.log_admin(v_via, 'request_updated', v.challenge_id, p_request, v.user_id,
                         nullif(btrim(p_reason), ''),
                         (select jsonb_object_agg(key, value -> 'before') from jsonb_each(v_diff)),
                         (select jsonb_object_agg(key, value -> 'after') from jsonb_each(v_diff)));
  return (select to_jsonb(r) - 'preview_tiles' from public.admin_requests r where r.id = p_request);
end
$$;

-- Freigeben: Postgres prüft alles noch einmal (Pflichtangaben, Vorschau, Größe, Überschneidung).
-- Danach legt der Job an.
create or replace function public.admin_approve_request(p_request uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_via text := game.require_admin(true);
  v_reason text := game.require_reason(v_via, p_reason);
  v game.challenge_request;
  v_errors jsonb;
begin
  select * into v from game.challenge_request where id = p_request for update;
  if not found then
    raise exception 'Anfrage nicht gefunden.' using errcode = 'P0002';
  end if;
  if v.status not in ('submitted', 'in_review') then
    raise exception 'Nur offene Anfragen lassen sich freigeben.' using errcode = 'P0001', hint = 'not_open';
  end if;
  v_errors := game.request_errors(v, 'approve');
  if jsonb_array_length(v_errors) > 0 then
    raise exception '%', (select string_agg(e ->> 'message', ' ') from jsonb_array_elements(v_errors) e)
      using errcode = 'P0001', hint = v_errors -> 0 ->> 'code', detail = v_errors::text;
  end if;
  update game.challenge_request
  set status = 'approved', decided_at = now(), decided_by = auth.uid(), decision_reason = v_reason,
      reviewed_at = coalesce(reviewed_at, now()),
      job_task = 'create', job_attempts = 0, job_error = null, job_locked_until = null, updated_at = now()
  where id = p_request;
  perform game.log_admin(v_via, 'request_approved', null, p_request, v.user_id, v_reason, null,
                         jsonb_build_object('name', v.name, 'starts_at', v.starts_at, 'ends_at', v.ends_at,
                                            'visibility', v.visibility, 'template', v.template));
  return (select to_jsonb(r) - 'preview_tiles' from public.admin_requests r where r.id = p_request);
end
$$;

-- Ablehnen nur mit Begründung, die per Mail an die anfragende Person geht.
create or replace function public.admin_reject_request(p_request uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = game, pg_temp
as $$
declare
  v_via text := game.require_admin(true);
  v_reason text := game.require_reason('web', p_reason);
  v game.challenge_request;
begin
  select * into v from game.challenge_request where id = p_request for update;
  if not found then
    raise exception 'Anfrage nicht gefunden.' using errcode = 'P0002';
  end if;
  if not (v.status in ('submitted', 'in_review') or (v.status = 'approved' and v.challenge_id is null)) then
    raise exception 'Diese Anfrage lässt sich nicht mehr ablehnen.' using errcode = 'P0001', hint = 'not_open';
  end if;
  update game.challenge_request
  set status = 'rejected', decided_at = now(), decided_by = auth.uid(), decision_reason = v_reason,
      job_task = null, job_locked_until = null, updated_at = now()
  where id = p_request;
  perform game.queue_mail('request_rejected', v.user_id, p_request, null,
                          jsonb_build_object('name', v.name, 'reason', v_reason));
  perform game.log_admin(v_via, 'request_rejected', null, p_request, v.user_id, v_reason,
                         jsonb_build_object('status', v.status), jsonb_build_object('status', 'rejected'));
  return (select to_jsonb(r) - 'preview_tiles' from public.admin_requests r where r.id = p_request);
end
$$;

-- Vorschau neu rechnen oder nach einem Fehler des Jobs noch einmal anlegen.
create or replace function public.admin_retry_request(p_request uuid)
returns jsonb
language plpgsql
security definer
set search_path = game, pg_temp
as $$
begin
  perform game.require_admin(true);
  update game.challenge_request
  set job_task = case when status = 'approved' then 'create' else 'preview' end,
      job_attempts = 0, job_error = null, job_locked_until = null, updated_at = now()
  where id = p_request and status in ('submitted', 'in_review', 'approved') and area_kind is not null;
  if not found then
    raise exception 'Für diese Anfrage gibt es nichts zu rechnen.' using errcode = 'P0001', hint = 'nothing_to_do';
  end if;
  return (select to_jsonb(r) - 'preview_tiles' from public.admin_requests r where r.id = p_request);
end
$$;

-- Veranstalter sperren oder entsperren, mit Begründung.
create or replace function public.admin_block_organizer(p_user uuid, p_blocked boolean, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = game, pg_temp
as $$
declare
  v_via text := game.require_admin(true);
  v_reason text := game.require_reason('web', p_reason);
begin
  update game.organizer
  set blocked_at = case when p_blocked then coalesce(blocked_at, now()) end,
      blocked_reason = case when p_blocked then v_reason end,
      updated_at = now()
  where user_id = p_user;
  if not found then
    raise exception 'Veranstalter nicht gefunden.' using errcode = 'P0002';
  end if;
  perform game.log_admin(v_via, case when p_blocked then 'organizer_blocked' else 'organizer_unblocked' end,
                         null, null, p_user, v_reason, null, null);
  return jsonb_build_object('user_id', p_user, 'blocked', p_blocked);
end
$$;

-- Sichten -----------------------------------------------------------------------------------

-- Eigene Kontaktdaten mit der bestätigten Adresse aus der Anmeldung.
create or replace view public.my_organizer with (security_barrier = true) as
select u.id as user_id,
       u.email,
       u.email_confirmed_at,
       u.created_at as account_created_at,
       o.first_name, o.last_name, o.street, o.house_number, o.postal_code, o.city,
       o.organization, o.organization_kind, o.phone,
       o.user_id is not null as complete,
       o.blocked_at is not null as blocked,
       o.delete_after,
       game.is_admin(u.id) as is_admin,
       (select count(*) from game.challenge_request r
        where r.user_id = u.id and r.status in ('draft', 'submitted', 'in_review')) as open_requests,
       3 as open_requests_max
from auth.users u
left join game.organizer o on o.user_id = u.id
where u.id = auth.uid() and not coalesce(u.is_anonymous, false);

-- Eigene Anfragen. Das Gebiet ist die eigene Angabe, die Vorschau nur in Zahlen.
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
       r.updated_at
from game.challenge_request r
left join game.rule_template t on t.key = r.template
left join game.challenge c on c.id = r.challenge_id
where r.user_id = auth.uid();

-- Eigene Challenges (über eine Anfrage angelegt): nur Zahlen ohne Personenbezug, dazu der
-- Einladungscode privater Challenges. Personen, Runden, Spuren und Fotos stehen hier nie.
-- Heißt nicht my_challenges, die Sicht gibt es schon für die Mitgliedschaften in der App.
create or replace view public.my_hosted_challenges with (security_barrier = true) as
select c.id,
       r.id as request_id,
       game.web_card(c.id) as card,
       case when c.visibility = 'invite' then c.invite_code end as invite_code,
       game.public_team_ranking(c.id) as teams,
       r.closed_reason,
       r.closed_at,
       r.admin_changes,
       c.status,
       c.starts_at,
       c.ends_at
from game.challenge_request r
join game.challenge c on c.id = r.challenge_id
where r.user_id = auth.uid() and r.status = 'created';

-- Alle Anfragen außer Entwürfen, mit Kontakt, Vorschau, Warnungen und Fehlern für die Freigabe.
-- Nur für den Super-Admin mit zweitem Faktor.
create or replace view public.admin_requests with (security_barrier = true) as
select r.id,
       r.status,
       r.area_kind,
       r.zones,
       extensions.st_asgeojson(game.request_shape(r), 6)::jsonb as area_geojson,
       extensions.st_y(r.center::extensions.geometry) as center_lat,
       extensions.st_x(r.center::extensions.geometry) as center_lon,
       r.center_name,
       extensions.st_y(r.circle_center::extensions.geometry) as circle_lat,
       extensions.st_x(r.circle_center::extensions.geometry) as circle_lon,
       r.circle_radius_m,
       r.municipality,
       r.municipality_ags,
       r.name,
       r.description,
       r.starts_at,
       r.ends_at,
       r.template,
       t.name as template_name,
       t.rules as template_rules,
       r.overrides,
       game.merge_rules(r.template, r.overrides) as rules,
       r.visibility,
       r.host_public,
       r.admin_changes,
       r.submitted_at,
       r.reviewed_at,
       r.decided_at,
       r.decision_reason,
       r.closed_reason,
       r.preview,
       r.preview_tiles,
       r.job_task,
       r.job_attempts,
       r.job_error,
       r.challenge_id,
       coalesce(c.name, r.challenge_name) as challenge_name,
       c.status as challenge_status,
       game.request_warnings(r) as warnings,
       game.request_errors(r, 'approve') as errors,
       r.user_id,
       o.first_name, o.last_name, o.street, o.house_number, o.postal_code, o.city,
       o.organization, o.organization_kind, o.phone,
       o.blocked_at, o.blocked_reason,
       u.email,
       u.created_at as account_created_at,
       (select count(*) from game.challenge_request x
        where x.user_id = r.user_id and x.id <> r.id and x.status <> 'draft') as earlier_requests,
       r.created_at,
       r.updated_at
from game.challenge_request r
left join game.rule_template t on t.key = r.template
left join game.challenge c on c.id = r.challenge_id
left join game.organizer o on o.user_id = r.user_id
left join auth.users u on u.id = r.user_id
where r.status <> 'draft' and game.admin_via() = 'web';

do $$
declare
  v text;
begin
  foreach v in array array['my_organizer', 'my_requests', 'my_hosted_challenges', 'admin_requests'] loop
    execute format('revoke all on public.%I from public, anon, authenticated', v);
    execute format('grant select on public.%I to authenticated', v);
  end loop;
end
$$;

-- Die Sichten lesen auth.users und die Hilfen unten mit den Rechten der lesenden Person.
grant execute on function game.request_shape(game.challenge_request) to authenticated;
grant execute on function game.merge_rules(text, jsonb) to authenticated;
grant execute on function game.request_errors(game.challenge_request, text) to authenticated;
grant execute on function game.request_warnings(game.challenge_request) to authenticated;
grant execute on function game.in_germany(extensions.geography) to authenticated;
grant execute on function game.public_overlaps(extensions.geography, timestamptz, timestamptz, uuid, uuid) to authenticated;

-- Rechte der Funktionen ---------------------------------------------------------------------

do $$
declare
  f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where (n.nspname = 'game' and p.proname in ('require_email_account', 'require_organizer', 'request_summary',
                                                'summary_diff', 'request_apply', 'purge_organizer'))
       or (n.nspname = 'public' and p.proname in ('set_organizer', 'delete_organizer', 'save_request', 'submit_request',
                                                  'withdraw_request', 'estimate_area', 'admin_review_request',
                                                  'admin_update_request', 'admin_approve_request', 'admin_reject_request',
                                                  'admin_retry_request', 'admin_block_organizer'))
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f);
  end loop;
end
$$;

grant execute on function public.set_organizer(jsonb) to authenticated;
grant execute on function public.delete_organizer() to authenticated;
grant execute on function public.save_request(uuid, jsonb) to authenticated;
grant execute on function public.submit_request(uuid, boolean) to authenticated;
grant execute on function public.withdraw_request(uuid) to authenticated;
grant execute on function public.estimate_area(jsonb, text) to authenticated;
grant execute on function public.admin_review_request(uuid) to authenticated;
grant execute on function public.admin_update_request(uuid, jsonb, text) to authenticated;
grant execute on function public.admin_approve_request(uuid, text) to authenticated;
grant execute on function public.admin_reject_request(uuid, text) to authenticated;
grant execute on function public.admin_retry_request(uuid) to authenticated;
grant execute on function public.admin_block_organizer(uuid, boolean, text) to authenticated;
