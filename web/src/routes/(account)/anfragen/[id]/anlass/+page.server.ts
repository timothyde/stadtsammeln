import { fail, redirect } from "@sveltejs/kit";
import { asFail, requireUser, rpc, str } from "$lib/server/db";
import type { Actions } from "./$types";

function fields(form: FormData, hasOrg: boolean) {
  const p: Record<string, unknown> = { name: str(form, "name").slice(0, 120), description: str(form, "description").slice(0, 2400) };
  if (hasOrg) p.host_public = form.get("host_public") === "ja";
  return p;
}

export const actions: Actions = {
  speichern: async (event) => {
    requireUser(event);
    const form = await event.request.formData();
    const values = fields(form, form.get("has_org") === "1");
    try {
      await rpc(event.locals, "save_request", { p_request: event.params.id, p: values });
    } catch (e) {
      return asFail(e, values);
    }
    if (form.get("zurueck")) redirect(303, `/anfragen/${event.params.id}/sicht`);
    return { saved: true };
  },
  absenden: async (event) => {
    requireUser(event);
    const form = await event.request.formData();
    if (str(form, "website")) return fail(400, { error: "Das hat nicht geklappt." });
    const values = fields(form, form.get("has_org") === "1");
    try {
      await rpc(event.locals, "save_request", { p_request: event.params.id, p: values });
      await rpc(event.locals, "submit_request", { p_request: event.params.id, p_terms: form.get("terms") === "ja" });
    } catch (e) {
      return asFail(e, { ...values, terms: form.get("terms") === "ja" });
    }
    redirect(303, `/anfragen/${event.params.id}/fertig`);
  },
};
