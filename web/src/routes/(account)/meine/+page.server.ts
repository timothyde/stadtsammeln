import { requireUser, rows } from "$lib/server/db";
import type { MyRequest } from "$lib/types";
import type { PageServerLoad } from "./$types";

export const load: PageServerLoad = async (event) => {
  requireUser(event);
  const requests = await rows<MyRequest>(event.locals, "my_requests", (q) => q.order("updated_at", { ascending: false }),
    "id, status, area_kind, zones, circle_radius_m, municipality, name, starts_at, ends_at, visibility, challenge_id, challenge_name, challenge_status, challenge_starts_at, challenge_ends_at, challenge_visibility, updated_at, submitted_at");
  return { requests };
};
