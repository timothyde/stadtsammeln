import { fail, redirect } from "@sveltejs/kit";
import { asFail, requireUser, rpc, str } from "$lib/server/db";
import { districtsOf, municipalityByAgs, searchMunicipalities } from "$lib/server/osm";
import { loadRequest } from "$lib/server/requests";
import type { Zone } from "$lib/types";
import type { Actions, PageServerLoad } from "./$types";

const KINDS = ["municipality", "district", "postal_code", "circle", "drawn"] as const;
type Kind = (typeof KINDS)[number];
const kindOf = (v: string | null | undefined, fallback: Kind = "municipality"): Kind => (KINDS as readonly string[]).includes(v ?? "") ? (v as Kind) : fallback;

export const load: PageServerLoad = async ({ url, parent }) => {
  const { request } = await parent();
  return { art: kindOf(url.searchParams.get("art"), kindOf(request.area_kind)) };
};

async function saveArea(locals: App.Locals, id: string, area: Record<string, unknown>) {
  await rpc(locals, "save_request", { p_request: id, p: { area } });
}

export const actions: Actions = {
  suchen: async (event) => {
    requireUser(event);
    const form = await event.request.formData();
    const q = str(form, "q").slice(0, 80);
    const art = kindOf(str(form, "art"));
    const results = await searchMunicipalities(event.locals, q);
    return { search: { q, art, results } };
  },

  stadtteile: async (event) => {
    requireUser(event);
    const form = await event.request.formData();
    const g = await municipalityByAgs(event.locals, str(form, "ags"));
    if (!g) return fail(400, { error: "Kommune nicht gefunden." });
    try {
      const list = await districtsOf(event.locals, g.ags);
      return { districts: { gemeinde: g, list } };
    } catch (e) {
      console.error("Stadtteile:", (e as Error).message);
      return fail(503, { error: "Die Stadtteile ließen sich gerade nicht laden. Versuch es in einer Minute noch einmal." });
    }
  },

  hinzufuegen: async (event) => {
    requireUser(event);
    const r = await loadRequest(event.locals, event.params.id);
    const form = await event.request.formData();
    const art = kindOf(str(form, "art"));
    let zone: Zone;
    if (art === "municipality") {
      const g = await municipalityByAgs(event.locals, str(form, "ags"));
      if (!g) return fail(400, { error: "Kommune nicht gefunden." });
      zone = { ags: g.ags, name: g.name };
    } else if (art === "district") {
      const g = await municipalityByAgs(event.locals, str(form, "ags"));
      const relation = Number(str(form, "relation"));
      if (!g || !Number.isInteger(relation) || relation <= 0) return fail(400, { error: "Stadtteil nicht gefunden." });
      zone = { relation, name: str(form, "name").slice(0, 80), ags: g.ags, municipality: g.name };
    } else if (art === "postal_code") {
      const plz = str(form, "postal_code");
      if (!/^[0-9]{5}$/.test(plz)) return fail(400, { error: "Postleitzahlen haben 5 Ziffern.", hint: "postal_code" });
      zone = { postal_code: plz };
    } else {
      return fail(400, { error: "Unbekannte Art von Gebiet." });
    }
    const keep = r.area_kind === art ? r.zones : [];
    const key = (z: Zone) => z.ags && !z.relation ? `m${z.ags}` : z.relation ? `d${z.relation}` : `p${z.postal_code}`;
    if (keep.some((z) => key(z) === key(zone))) return { added: true };
    try {
      await saveArea(event.locals, r.id, { kind: art, zones: [...keep, zone] });
    } catch (e) {
      return asFail(e);
    }
    return { added: true };
  },

  entfernen: async (event) => {
    requireUser(event);
    const r = await loadRequest(event.locals, event.params.id);
    const form = await event.request.formData();
    const i = Number(str(form, "index"));
    const zones = r.zones.filter((_, j) => j !== i);
    try {
      await saveArea(event.locals, r.id, { kind: r.area_kind, zones });
    } catch (e) {
      return asFail(e);
    }
    return { removed: true };
  },

  kreis: async (event) => {
    requireUser(event);
    const form = await event.request.formData();
    const lat = Number(str(form, "lat"));
    const lon = Number(str(form, "lon"));
    const radius = Number(str(form, "radius_m"));
    if (!Number.isFinite(lat) || !Number.isFinite(lon) || !str(form, "lat")) {
      return fail(400, { error: "Tippe auf die Karte, um den Mittelpunkt zu setzen.", hint: "circle" });
    }
    try {
      await saveArea(event.locals, event.params.id, { kind: "circle", circle: { lat, lon, radius_m: radius } });
    } catch (e) {
      return asFail(e);
    }
    return { saved: true };
  },

  zeichnen: async (event) => {
    requireUser(event);
    const form = await event.request.formData();
    let drawn: unknown = null;
    try {
      drawn = JSON.parse(str(form, "drawn") || "null");
    } catch {
      drawn = null;
    }
    if (!drawn || typeof drawn !== "object") return fail(400, { error: "Zeichne zuerst eine Fläche auf der Karte.", hint: "drawn_invalid" });
    try {
      await saveArea(event.locals, event.params.id, { kind: "drawn", drawn });
    } catch (e) {
      return asFail(e);
    }
    return { saved: true };
  },

  weiter: async (event) => {
    requireUser(event);
    redirect(303, `/anfragen/${event.params.id}/zeitraum`);
  },
};
