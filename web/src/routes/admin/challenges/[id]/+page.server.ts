import { error, redirect } from "@sveltejs/kit";
import { fromLocalInput } from "$lib/format";
import { asFail, DbError, rpc, str } from "$lib/server/db";
import { templates, UUID } from "$lib/server/requests";
import type { Card, GeoJSONGeometry, TeamRank } from "$lib/types";
import type { Actions, PageServerLoad } from "./$types";

export type AdminChallenge = Card & {
  invite_code: string | null; origin: string; created_at: string; osm_date: string | null; osm_fetched_at: string | null; radius_m: number;
  area_geojson: GeoJSONGeometry | null; all_rules: Record<string, unknown>; template_rules: Record<string, unknown>;
  overrides: Record<string, unknown>; rounds: number; teams_ranking: TeamRank[];
  request: { id: string; status: string; closed_reason: string | null; decision_reason: string | null; organizer: string | null; organization: string | null; email: string | null } | null;
  log: { at: string; via: string; action: string; reason: string | null; before: Record<string, unknown> | null; after: Record<string, unknown> | null; actor: string }[];
};

async function detail(locals: App.Locals, id: string) {
  try {
    return await rpc<AdminChallenge>(locals, "admin_challenge_detail", { p_challenge: id });
  } catch (e) {
    if (e instanceof DbError && e.code === "P0002") error(404, "Challenge nicht gefunden.");
    throw e;
  }
}

export const load: PageServerLoad = async ({ locals, params }) => {
  if (!UUID.test(params.id)) error(404, "Challenge nicht gefunden.");
  return { c: await detail(locals, params.id), templates: await templates(locals) };
};

const reason = (form: FormData) => str(form, "reason").slice(0, 1000) || null;

export const actions: Actions = {
  aendern: async ({ request, locals, params }) => {
    const form = await request.formData();
    const c = await detail(locals, params.id);
    // Nur Geänderte schicken: Postgres sperrt je Status, was sich nicht ändern darf.
    const p: Record<string, unknown> = {};
    const name = str(form, "name");
    if (name && name !== c.name) p.name = name;
    if (form.has("notice") && (str(form, "notice") || null) !== (c.notice ?? null)) p.notice = str(form, "notice");
    if (form.has("visibility") && str(form, "visibility") !== c.visibility) p.visibility = str(form, "visibility");
    for (const f of ["starts_at", "ends_at"] as const) {
      if (!form.has(f)) continue;
      const iso = fromLocalInput(str(form, f));
      if (iso && Math.abs(new Date(iso).getTime() - new Date(c[f]).getTime()) >= 60000) p[f] = iso;
    }
    if (form.has("template") && str(form, "template") !== c.template) p.template = str(form, "template");
    if (form.has("overrides")) {
      const raw = str(form, "overrides");
      let ov: Record<string, unknown>;
      try {
        ov = raw ? JSON.parse(raw) : {};
      } catch {
        return asFail(new DbError("Die Überschreibungen sind kein gültiges JSON.", "overrides", "22023", null));
      }
      if (JSON.stringify(ov) !== JSON.stringify(c.overrides ?? {})) p.overrides = ov;
    }
    if (!Object.keys(p).length) return { done: "Nichts geändert." };
    try {
      await rpc(locals, "admin_update_challenge", { p_challenge: params.id, p, p_reason: reason(form) });
    } catch (e) {
      return asFail(e);
    }
    // Eine Mail gibt es nur für Änderungen, die Veranstalter betreffen (nicht für den Hinweis).
    const mail = Object.keys(p).some((k) => k !== "notice") && !!c.request?.organizer;
    return { done: mail ? "Gespeichert. Die Veranstalter bekommen eine Mail." : "Gespeichert." };
  },
  starten: async ({ request, locals, params }) => {
    const form = await request.formData();
    try {
      await rpc(locals, "admin_start_challenge", { p_challenge: params.id, p_reason: reason(form) });
    } catch (e) {
      return asFail(e);
    }
    return { done: "Gestartet." };
  },
  beenden: async ({ request, locals, params }) => {
    const form = await request.formData();
    try {
      await rpc(locals, "admin_end_challenge", { p_challenge: params.id, p_reason: reason(form), p_notice: str(form, "notice") || null });
    } catch (e) {
      return asFail(e);
    }
    return { done: "Beendet. Die Wertung bis jetzt bleibt stehen." };
  },
  loeschen: async ({ request, locals, params }) => {
    const form = await request.formData();
    // Über die Edge Function, weil nur sie Fotos und Umrisse im Speicher löschen darf.
    const { data, error: e } = await locals.supabase.functions.invoke("delete_challenge", {
      body: { challenge_id: params.id, reason: reason(form), confirm_name: str(form, "confirm_name") || null },
    });
    if (e) {
      let body: { error?: string; hint?: string } = {};
      try {
        body = await (e as { context?: Response }).context?.json();
      } catch {
        body = {};
      }
      return asFail(new DbError(body.error ?? "Löschen hat nicht geklappt. Läuft die Edge Function?", body.hint ?? null, "P0001", null));
    }
    const cancelled = (data as { action?: string } | null)?.action === "challenge_cancelled";
    redirect(303, `/admin/challenges?geloescht=${cancelled ? "abgesagt" : "1"}`);
  },
};
