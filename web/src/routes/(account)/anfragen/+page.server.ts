import { fail, redirect } from "@sveltejs/kit";
import { asFail, organizer, rows, rpc, str } from "$lib/server/db";
import { municipalityByAgs } from "$lib/server/osm";
import type { MyRequest } from "$lib/types";
import type { Actions, PageServerLoad } from "./$types";

export const load: PageServerLoad = async ({ locals }) => {
  if (!locals.user || locals.user.is_anonymous) return { state: "login" as const, organizer: null, drafts: [] };
  const o = await organizer(locals);
  if (!o?.complete) return { state: "contact" as const, organizer: o, drafts: [] };
  const drafts = await rows<Pick<MyRequest, "id" | "name" | "area_kind" | "zones" | "updated_at" | "municipality">>(
    locals, "my_requests", (q) => q.eq("status", "draft").order("updated_at", { ascending: false }),
    "id, name, area_kind, zones, updated_at, municipality",
  );
  return { state: "ready" as const, organizer: o, drafts };
};

export const actions: Actions = {
  neu: async ({ request, locals }) => {
    if (!locals.user || locals.user.is_anonymous) redirect(303, "/anmelden?weiter=/anfragen");
    const form = await request.formData();
    // Verstecktes Feld gegen Bots: Menschen lassen es leer.
    if (str(form, "website")) return fail(400, { error: "Das hat nicht geklappt." });
    const g = await municipalityByAgs(locals, str(form, "ags"));
    let id: string;
    try {
      const r = await rpc<MyRequest>(locals, "save_request", {
        p_request: null,
        p: g ? { area: { kind: "municipality", zones: [{ ags: g.ags, name: g.name }] }, template: "kommune_21" } : { template: "kommune_21" },
      });
      id = r.id;
    } catch (e) {
      return asFail(e);
    }
    redirect(303, `/anfragen/${id}/gebiet`);
  },
};
