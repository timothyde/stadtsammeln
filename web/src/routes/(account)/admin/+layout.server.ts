// Alles unter /admin: nur Super-Admins, außer /admin/faktor mit bestätigtem zweitem Faktor (aal2).
// Angemeldet sein muss man schon für die Gruppe (account), das prüft hooks.server.ts.
// Die Datenbank prüft das noch einmal (game.require_admin), die Web-App leitet nur weiter.
import { error, redirect } from "@sveltejs/kit";
import { requireUser, rpc } from "$lib/server/db";
import type { LayoutServerLoad } from "./$types";

export const load: LayoutServerLoad = async (event) => {
  requireUser(event);
  const isAdmin = await rpc<boolean>(event.locals, "is_admin");
  if (!isAdmin) error(403, "Nur für Admins.");
  if (event.route.id !== "/(account)/admin/faktor" && event.locals.aal !== "aal2") {
    redirect(303, `/admin/faktor?weiter=${encodeURIComponent(event.url.pathname)}`);
  }
  return {};
};
