// Kacheln einer Challenge im öffentlichen Stand: Umrisse aus dem Speicher, eingefärbt mit
// challenge_page_map. Für Besuchende nur öffentliche Challenges, sonst Veranstalter und Admins.
import { error, json } from "@sveltejs/kit";
import { DbError, rpc } from "$lib/server/db";
import { stateGeoJson } from "$lib/server/tiles";
import type { RequestHandler } from "./$types";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const GET: RequestHandler = async ({ locals, params }) => {
  if (!UUID.test(params.id)) error(404, "Challenge nicht gefunden.");
  let states;
  try {
    states = await rpc<{ k: string; s: string; c?: string; p?: string; l?: number }[]>(locals, "challenge_page_map", { p_challenge: params.id });
  } catch (e) {
    if (e instanceof DbError && e.code === "P0002") error(404, "Challenge nicht gefunden.");
    throw e;
  }
  const { data, error: e } = await locals.supabase.storage.from("tiles").download(`${params.id}.geojson`);
  if (e || !data) return json({ type: "FeatureCollection", features: [] }, { headers: { "Cache-Control": "no-store" } });
  const outline = JSON.parse(await data.text());
  return json(stateGeoJson(outline, states), {
    headers: { "Cache-Control": locals.user ? "private, max-age=60" : "public, max-age=300" },
  });
};
