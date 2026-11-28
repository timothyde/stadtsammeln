import { error } from "@sveltejs/kit";
import { fromLocalInput } from "$lib/format";
import { asFail, DbError, rpc, str } from "$lib/server/db";
import { municipalityByAgs } from "$lib/server/osm";
import { templates, UUID } from "$lib/server/requests";
import type { DbIssue, GeoJSONGeometry, Zone } from "$lib/types";
import type { Actions, PageServerLoad } from "./$types";

export type AdminRequest = {
  id: string; status: string; area_kind: string | null; zones: Zone[]; area_geojson: GeoJSONGeometry | null;
  center_lat: number | null; center_lon: number | null; center_name: string | null;
  circle_lat: number | null; circle_lon: number | null; circle_radius_m: number | null;
  municipality: string | null; municipality_ags: string | null; name: string | null; description: string | null;
  starts_at: string | null; ends_at: string | null; template: string | null; template_name: string | null;
  template_rules: Record<string, unknown>; overrides: Record<string, unknown>; rules: Record<string, unknown>;
  visibility: string | null; host_public: boolean; admin_changes: Record<string, unknown> | null;
  submitted_at: string | null; reviewed_at: string | null; decided_at: string | null; decision_reason: string | null; closed_reason: string | null;
  preview: { tiles?: number; playable?: number; reach_m?: number; area_km2?: number; too_large?: boolean; named?: number; osm?: boolean; osm_date?: string } | null;
  job_task: string | null; job_attempts: number; job_error: string | null;
  challenge_id: string | null; challenge_name: string | null; challenge_status: string | null;
  warnings: DbIssue[]; errors: DbIssue[];
  user_id: string; first_name: string | null; last_name: string | null; street: string | null; house_number: string | null;
  postal_code: string | null; city: string | null; organization: string | null; organization_kind: string | null; phone: string | null;
  blocked_at: string | null; blocked_reason: string | null; email: string | null; account_created_at: string | null; earlier_requests: number;
  created_at: string; updated_at: string;
};

export const load: PageServerLoad = async ({ locals, params, depends }) => {
  if (!UUID.test(params.id)) error(404, "Anfrage nicht gefunden.");
  depends("admin:anfrage");
  let r: AdminRequest | null;
  try {
    // Öffnen macht aus „Neu“ „In Prüfung“.
    r = await rpc<AdminRequest | null>(locals, "admin_review_request", { p_request: params.id });
  } catch (e) {
    if (e instanceof DbError && e.code === "P0002") error(404, "Anfrage nicht gefunden.");
    throw e;
  }
  if (!r) error(404, "Anfrage nicht gefunden.");
  return { r, templates: await templates(locals) };
};

function reason(form: FormData) {
  return str(form, "reason").slice(0, 1000) || null;
}

export const actions: Actions = {
  aendern: async ({ request, locals, params }) => {
    const form = await request.formData();
    const p: Record<string, unknown> = {};
    for (const f of ["name", "template", "visibility"]) p[f] = str(form, f) || null;
    const ags = str(form, "municipality_ags");
    p.municipality = str(form, "municipality") || null;
    p.municipality_ags = ags || null;
    if (ags && !p.municipality) p.municipality = (await municipalityByAgs(locals, ags))?.name ?? null;
    for (const f of ["starts_at", "ends_at"]) {
      const raw = str(form, f);
      p[f] = raw ? fromLocalInput(raw) ?? raw : "";
    }
    const ov = str(form, "overrides");
    try {
      p.overrides = ov ? JSON.parse(ov) : {};
    } catch {
      return asFail(new DbError("Die Überschreibungen sind kein gültiges JSON.", "overrides", "22023", null), { ...p, overrides: ov });
    }
    try {
      await rpc(locals, "admin_update_request", { p_request: params.id, p, p_reason: reason(form) });
    } catch (e) {
      return asFail(e, { ...p, overrides: ov });
    }
    return { done: "Gespeichert. Ändert sich Gebiet oder Raster, rechnet der Job die Vorschau neu." };
  },
  freigeben: async ({ request, locals, params }) => {
    const form = await request.formData();
    try {
      await rpc(locals, "admin_approve_request", { p_request: params.id, p_reason: reason(form) });
    } catch (e) {
      return asFail(e);
    }
    return { done: "Freigegeben. Der Job legt die Challenge an und schickt die Mail." };
  },
  ablehnen: async ({ request, locals, params }) => {
    const form = await request.formData();
    try {
      await rpc(locals, "admin_reject_request", { p_request: params.id, p_reason: reason(form) });
    } catch (e) {
      return asFail(e);
    }
    return { done: "Abgelehnt. Die Begründung geht per Mail an die anfragende Person." };
  },
  erneut: async ({ locals, params }) => {
    try {
      await rpc(locals, "admin_retry_request", { p_request: params.id });
    } catch (e) {
      return asFail(e);
    }
    return { done: "Der Job versucht es noch einmal." };
  },
  sperren: async ({ request, locals }) => {
    const form = await request.formData();
    const blocked = str(form, "blocked") === "ja";
    try {
      await rpc(locals, "admin_block_organizer", { p_user: str(form, "user_id"), p_blocked: blocked, p_reason: reason(form) });
    } catch (e) {
      return asFail(e);
    }
    return { done: blocked ? "Veranstalter gesperrt." : "Sperre aufgehoben." };
  },
};
