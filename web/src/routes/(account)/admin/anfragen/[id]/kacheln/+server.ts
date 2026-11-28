// Vorschau des Jobs als Sechsecke für die Prüfkarte, nur für den Super-Admin (Sicht admin_requests).
import { error, json } from "@sveltejs/kit";
import { row } from "$lib/server/db";
import { UUID } from "$lib/server/requests";
import { previewGeoJson } from "$lib/server/tiles";
import type { RequestHandler } from "./$types";

export const GET: RequestHandler = async ({ locals, params }) => {
  if (!locals.user || locals.aal !== "aal2") error(403, "Nur für Admins mit zweitem Faktor.");
  if (!UUID.test(params.id)) error(404, "Anfrage nicht gefunden.");
  const r = await row<{ preview_tiles: { tile_key: string; name: string; playable: boolean }[] | null; center_lat: number | null; center_lon: number | null; rules: { tile_edge_m?: number }; preview: { tile_edge_m?: number } | null }>(
    locals, "admin_requests", (q) => (q as { eq: (c: string, v: string) => unknown }).eq("id", params.id), "preview_tiles, center_lat, center_lon, rules, preview",
  );
  if (!r) error(404, "Anfrage nicht gefunden.");
  const center = r.center_lat !== null && r.center_lon !== null ? { lat: r.center_lat, lon: r.center_lon } : null;
  return json(previewGeoJson(r.preview_tiles, center, Number(r.preview?.tile_edge_m ?? r.rules?.tile_edge_m ?? 75)), { headers: { "Cache-Control": "private, no-store" } });
};
