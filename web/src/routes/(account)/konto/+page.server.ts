import { redirect } from "@sveltejs/kit";
import { asFail, organizer, requireUser, rpc, str } from "$lib/server/db";
import { safeNext } from "$lib/server/weiter";
import type { Actions, PageServerLoad } from "./$types";

const FIELDS = ["first_name", "last_name", "street", "house_number", "postal_code", "city", "organization", "organization_kind", "phone"] as const;

export const load: PageServerLoad = async (event) => {
  requireUser(event);
  const weiter = event.url.searchParams.get("weiter");
  return { organizer: await organizer(event.locals), weiter: weiter ? safeNext(weiter) : null, saved: event.url.searchParams.has("gespeichert") };
};

export const actions: Actions = {
  speichern: async (event) => {
    requireUser(event);
    const form = await event.request.formData();
    const values = Object.fromEntries(FIELDS.map((f) => [f, str(form, f)]));
    const weiter = str(form, "weiter");
    try {
      await rpc(event.locals, "set_organizer", { p: values });
    } catch (e) {
      return asFail(e, values);
    }
    redirect(303, weiter ? safeNext(weiter) : "/konto?gespeichert");
  },
  loeschen: async (event) => {
    requireUser(event);
    const form = await event.request.formData();
    if (form.get("bestaetigt") !== "ja") return { deleteError: "Bitte bestätige, dass du das Konto löschen willst." };
    let res: { deleted: boolean; delete_after?: string };
    try {
      res = await rpc(event.locals, "delete_organizer");
    } catch (e) {
      return asFail(e);
    }
    if (res.deleted) {
      await event.locals.supabase.auth.signOut({ scope: "local" }).catch(() => {});
      for (const c of event.cookies.getAll()) if (c.name.startsWith("sb-")) event.cookies.delete(c.name, { path: "/" });
      redirect(303, "/?konto=geloescht");
    }
    return { deleteAfter: res.delete_after };
  },
};
