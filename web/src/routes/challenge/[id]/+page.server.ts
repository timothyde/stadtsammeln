import { error } from "@sveltejs/kit";
import { DbError, rpc } from "$lib/server/db";
import type { Card, TeamRank } from "$lib/types";
import type { PageServerLoad } from "./$types";

export type ChallengePage = Card & {
  viewer: "public" | "host" | "admin";
  teams_ranking: TeamRank[];
  invite_code: string | null;
  area_geojson: { type: string; coordinates: unknown } | null;
  bbox: [number, number, number, number] | null;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const load: PageServerLoad = async ({ locals, params, setHeaders }) => {
  if (!UUID.test(params.id)) error(404, "Challenge nicht gefunden.");
  try {
    const page = await rpc<ChallengePage>(locals, "challenge_page", { p_challenge: params.id });
    if (!locals.user) setHeaders({ "Cache-Control": "public, max-age=120" });
    return { page };
  } catch (e) {
    if (e instanceof DbError && e.code === "P0002") error(404, "Challenge nicht gefunden.");
    throw e;
  }
};
