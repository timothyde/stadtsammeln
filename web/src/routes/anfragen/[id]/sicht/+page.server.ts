import { redirect } from "@sveltejs/kit";
import { asFail, requireUser, rpc, str } from "$lib/server/db";
import type { Actions } from "./$types";

export const actions: Actions = {
  speichern: async (event) => {
    requireUser(event);
    const form = await event.request.formData();
    const visibility = str(form, "visibility");
    try {
      await rpc(event.locals, "save_request", { p_request: event.params.id, p: { visibility: visibility || null } });
    } catch (e) {
      return asFail(e, { visibility });
    }
    redirect(303, `/anfragen/${event.params.id}/${form.get("zurueck") ? "zeitraum" : "anlass"}`);
  },
};
