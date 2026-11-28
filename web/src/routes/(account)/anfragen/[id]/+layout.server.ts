import { redirect } from "@sveltejs/kit";
import { organizer, requireUser } from "$lib/server/db";
import { loadRequest } from "$lib/server/requests";
import type { LayoutServerLoad } from "./$types";

export const load: LayoutServerLoad = async (event) => {
  requireUser(event);
  const request = await loadRequest(event.locals, event.params.id);
  const done = event.route.id?.endsWith("/fertig");
  if (!["draft", "submitted", "in_review"].includes(request.status) && !done) redirect(303, `/meine/${request.id}`);
  return { request, organizer: await organizer(event.locals) };
};
