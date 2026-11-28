// Fläche und ungefähre Kachelzahl für das Formular. GET: das gespeicherte Gebiet (Grenzen aus
// OpenStreetMap über den Server). POST: Schätzung für einen Kreis oder eine Zeichnung, bevor sie
// gespeichert ist. Koordinaten gehen nur im Body, nie in die URL oder ins Log.
import { error, json } from "@sveltejs/kit";
import { DbError, requireUser, rpc } from "$lib/server/db";
import { zonesGeometry } from "$lib/server/osm";
import { loadRequest } from "$lib/server/requests";
import type { RequestHandler } from "./$types";

type Estimate = { area_km2: number; tiles_approx: number; tiles_max: number; too_large: boolean; in_germany: boolean; tile_edge_m: number };

async function estimate(locals: App.Locals, area: unknown, template: string | null): Promise<Estimate | null> {
  try {
    return await rpc<Estimate>(locals, "estimate_area", { p_area: area, p_template: template ?? "kommune_21" });
  } catch (e) {
    if (e instanceof DbError && e.hint === "area_invalid") return null;
    throw e;
  }
}

const headers = { "Cache-Control": "private, no-store" };

export const GET: RequestHandler = async (event) => {
  requireUser(event);
  const r = await loadRequest(event.locals, event.params.id);
  let geojson: unknown = null;
  let failed: string[] = [];
  if (["municipality", "district", "postal_code"].includes(r.area_kind ?? "") && r.zones.length) {
    const z = await zonesGeometry(event.locals, r.area_kind!, r.zones as Record<string, unknown>[]);
    geojson = z.geojson;
    failed = z.failed;
  } else if (r.area_geojson) {
    geojson = r.area_geojson;
  }
  const est = geojson ? await estimate(event.locals, geojson, r.template) : null;
  return json({ geojson, estimate: est, failed }, { headers });
};

export const POST: RequestHandler = async (event) => {
  requireUser(event);
  const r = await loadRequest(event.locals, event.params.id);
  let body: { circle?: { lat: number; lon: number; radius_m: number }; drawn?: unknown };
  try {
    body = await event.request.json();
  } catch {
    error(400, "Ungültige Anfrage.");
  }
  const area = body.circle
    ? { circle: { lat: Number(body.circle.lat), lon: Number(body.circle.lon), radius_m: Number(body.circle.radius_m) } }
    : body.drawn;
  if (!area) error(400, "Ungültige Anfrage.");
  return json({ estimate: await estimate(event.locals, area, r.template) }, { headers });
};
