// Legt eine Challenge an: Kreis um einen Punkt → regelmäßige Sechsecke (Raster in _shared/grid.ts,
// Kantenlänge aus rules.tile_edge_m), Lage und Namen aus OpenStreetMap (Overpass),
// Umrisse als GeoJSON in den Speicher.
// Nur für Admins. Schreibt über public.admin_create_challenge, die Regeln rechnet Postgres.
//
// POST {name, lat, lon, radius_m, template?, starts_at?, ends_at?, overrides?, timezone?}
// Antwort {id, invite_code, tiles, playable, named, osm, starts_at, ends_at, warning?}
//
// Koordinaten kommen im Body und landen nie im Log.

import { cors, json, requireAdmin, serviceClient } from "../_shared/supabase.ts";
import { HexGrid } from "../_shared/grid.ts";
import { bbox, buildTiles, circlePolygon, fallbackNames, fetchOverpass, overpassQuery, tilesGeoJson } from "../_shared/osm.ts";

// Grenzen für die Kantenlänge und die Zahl der Kacheln, damit ein falscher Wert keine
// Million Zeilen anlegt. Die Vorlagen liegen bei 75 m.
const EDGE_MIN = 30;
const EDGE_MAX = 300;
const TILES_MAX = 12000;

type Body = {
  name?: string;
  lat?: number;
  lon?: number;
  radius_m?: number;
  template?: string;
  starts_at?: string;
  ends_at?: string;
  timezone?: string;
  overrides?: Record<string, unknown>;
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Nur POST." }, 405);

  const db = await requireAdmin(req);
  if (db instanceof Response) return db;

  let body: Body;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Body ist kein JSON." }, 400);
  }

  const name = (body.name ?? "").trim();
  const lat = Number(body.lat);
  const lon = Number(body.lon);
  const radius = Math.round(Number(body.radius_m ?? 500));
  const template = body.template ?? "kurztest";
  if (name.length < 3) return json({ error: "Der Name braucht mindestens 3 Zeichen." }, 400);
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) {
    return json({ error: "Mittelpunkt fehlt." }, 400);
  }
  if (radius < 300 || radius > 5000) return json({ error: "Der Kreis braucht 300 m bis 5 km." }, 400);

  const { data: tpl, error: tplError } = await db.from("rule_templates").select("key, rules").eq("key", template).single();
  if (tplError || !tpl) return json({ error: "Unbekannte Vorlage." }, 400);
  const rules = { ...(tpl.rules as Record<string, unknown>), ...(body.overrides ?? {}) };
  const mode = rules.tiles === "built" ? "built" : "all";
  const osmDate = typeof rules.osm_date === "string" ? rules.osm_date : null;
  const edge = Number(rules.tile_edge_m);
  if (!Number.isFinite(edge) || edge < EDGE_MIN || edge > EDGE_MAX) {
    return json({ error: `Die Kantenlänge der Kacheln braucht ${EDGE_MIN} bis ${EDGE_MAX} m.` }, 400);
  }

  const center = { lat, lon };
  const grid = new HexGrid(center, edge);
  if (grid.cellsWithin(radius).all.length > TILES_MAX) {
    return json({ error: "Zu viele Kacheln: Kreis verkleinern oder Kacheln größer wählen." }, 400);
  }
  // OSM liefert Namen und Lagefaktor. Ist Overpass zu langsam, entstehen die Kacheln
  // trotzdem: alle spielbar, Faktor 1,0, Namen aus Richtung und Abstand.
  let osm = true;
  let tiles;
  try {
    const elements = await fetchOverpass(overpassQuery(bbox(center, radius), osmDate, mode === "built"));
    tiles = buildTiles(center, radius, elements, mode, grid);
  } catch (e) {
    console.error("create_challenge: Overpass", (e as Error).message);
    osm = false;
    tiles = buildTiles(center, radius, [], "all", grid);
    fallbackNames(tiles.filter((t) => t.playable), center);
  }
  const fetchedAt = osm ? new Date().toISOString() : null;

  const { data: created, error } = await db.rpc("admin_create_challenge", {
    p: {
      name,
      template,
      overrides: body.overrides ?? {},
      center,
      radius_m: radius,
      area: { type: "Polygon", coordinates: circlePolygon(center, radius) },
      starts_at: body.starts_at ?? null,
      ends_at: body.ends_at ?? null,
      timezone: body.timezone ?? "Europe/Berlin",
      osm_date: osmDate,
      osm_fetched_at: fetchedAt,
      tiles,
    },
  });
  if (error) {
    console.error("create_challenge: admin_create_challenge", error.code, error.message);
    return json({ error: error.message }, 400);
  }

  const id = (created as { id: string }).id;
  const upload = await serviceClient().storage.from("tiles").upload(
    `${id}.geojson`,
    new Blob([tilesGeoJson(tiles, grid)], { type: "application/geo+json" }),
    { contentType: "application/geo+json", upsert: true },
  );
  if (upload.error) {
    console.error("create_challenge: Umrisse", upload.error.message);
    return json({ ...created, warning: "Umrisse nicht gespeichert: " + upload.error.message }, 207);
  }

  const named = osm ? tiles.filter((t) => t.playable && !t.name.startsWith("Kachel ")).length : 0;
  return json({ ...created, named, osm, ...(osm ? {} : { warning: "OpenStreetMap war nicht erreichbar: Kacheln ohne Namen, alle mit Faktor 1,0." }) });
});
