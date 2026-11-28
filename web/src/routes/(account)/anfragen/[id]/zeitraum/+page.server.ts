import { fail, redirect } from "@sveltejs/kit";
import { fromLocalInput } from "$lib/format";
import { asFail, requireUser, rpc, str } from "$lib/server/db";
import { templates } from "$lib/server/requests";
import type { Actions, PageServerLoad } from "./$types";

export const load: PageServerLoad = async ({ locals }) => ({ templates: await templates(locals) });

export const actions: Actions = {
  speichern: async (event) => {
    requireUser(event);
    const form = await event.request.formData();
    const template = str(form, "template");
    const startRaw = str(form, "starts_at");
    const endRaw = str(form, "ends_at");
    const values = { template, starts_at: startRaw, ends_at: endRaw };
    const starts = startRaw ? fromLocalInput(startRaw) : null;
    let ends = endRaw ? fromLocalInput(endRaw) : null;
    if ((startRaw && !starts) || (endRaw && !ends)) return fail(400, { error: "Start oder Ende ist kein gültiges Datum.", hint: "period", values });
    // Ohne Ende: Start plus die Dauer der Vorlage, wie im Formular angekündigt.
    if (starts && !ends && template) {
      const list = await templates(event.locals);
      const t = list.find((x) => x.key === template);
      const d = Number(t?.rules.duration_seconds ?? 0);
      if (d > 0) ends = new Date(new Date(starts).getTime() + d * 1000).toISOString();
    }
    try {
      await rpc(event.locals, "save_request", { p_request: event.params.id, p: { template: template || null, starts_at: starts ?? "", ends_at: ends ?? "" } });
    } catch (e) {
      return asFail(e, values);
    }
    redirect(303, `/anfragen/${event.params.id}/${form.get("zurueck") ? "gebiet" : "sicht"}`);
  },
};
