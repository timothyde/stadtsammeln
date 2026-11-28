// Legt eine Challenge an: Kreis um einen Punkt → die Sechsecke des globalen Rasters darin
// (_shared/grid.ts, Kante 75 m), Lage und Namen aus den vorab gerechneten Kacheln in osm.tile
// (osm/README.md), Umrisse als GeoJSON in den Speicher.
// Nur für Admins. Schreibt über public.admin_create_challenge, die Regeln rechnet Postgres.
//
// POST {name, lat, lon, radius_m, template?, starts_at?, ends_at?, overrides?, timezone?}
// Antwort {id, invite_code, tiles, playable, named, osm, starts_at, ends_at, warning?}
//
// Koordinaten kommen im Body und landen nie im Log.

import { cors, json, requireAdmin, serviceClient } from "../_shared/supabase.ts";
import { globalGrid } from "../_shared/grid.ts";
import { circlePolygon, tilesGeoJson } from "../_shared/osm.ts";
import { checkEdge, fetchBaseTiles, finishTiles, osmStand, type Rpc, tileMode } from "../_shared/tiles.ts";

// Höchstzahl der Kacheln samt Ring, damit ein falscher Wert keine Million Zeilen anlegt.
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
  const mode = tileMode(rules);
  try {
    checkEdge(rules);
  } catch (e) {
    return json({ error: (e as Error).message }, 400);
  }

  const center = { lat, lon };
  const grid = globalGrid();
  const cells = grid.cellsAround(center, radius);
  if (cells.all.length > TILES_MAX) {
    return json({ error: "Zu viele Kacheln: Kreis verkleinern." }, 400);
  }
  const rpc: Rpc = async <T>(fn: string, args?: Record<string, unknown>) => {
    const { data, error } = await db.rpc(fn, args ?? {});
    if (error) throw new Error(`${fn}: ${error.message}`);
    return data as T;
  };
  let tiles;
  let stand;
  try {
    stand = await osmStand(rpc);
    tiles = finishTiles(grid, center, cells.inner, cells.all, await fetchBaseTiles(rpc, cells.all), mode);
  } catch (e) {
    console.error("create_challenge: Kacheln", (e as Error).message);
    return json({ error: (e as Error).message }, 500);
  }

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
      osm_date: stand.extract_date,
      osm_fetched_at: stand.loaded_at,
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

  const named = tiles.filter((t) => t.playable && !t.name.startsWith("Kachel ")).length;
  return json({ ...created, named, osm: true });
});
