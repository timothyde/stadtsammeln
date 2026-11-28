import { rows } from "$lib/server/db";
import type { LayoutServerLoad } from "./$types";

export type AdminRequestItem = {
  id: string; status: string; name: string | null; municipality: string | null; area_kind: string | null;
  zones: { name?: string; postal_code?: string; ags?: string }[]; circle_radius_m: number | null; starts_at: string | null; ends_at: string | null;
  visibility: string | null; submitted_at: string | null; organization: string | null; first_name: string | null; last_name: string | null;
  job_task: string | null; job_error: string | null; warnings: { code: string; message: string }[]; challenge_status: string | null;
};

const FILTERS: Record<string, { label: string; status: string[] | null }> = {
  alle: { label: "Alle", status: null },
  neu: { label: "Neu", status: ["submitted"] },
  pruefung: { label: "In Prüfung", status: ["in_review"] },
  frei: { label: "Freigegeben", status: ["approved", "created"] },
  abgelehnt: { label: "Abgelehnt", status: ["rejected"] },
};

export const load: LayoutServerLoad = async ({ locals, url, depends }) => {
  depends("admin:anfragen");
  const all = await rows<AdminRequestItem>(locals, "admin_requests", (q) => q.order("submitted_at", { ascending: false }),
    "id, status, name, municipality, area_kind, zones, circle_radius_m, starts_at, ends_at, visibility, submitted_at, organization, first_name, last_name, job_task, job_error, warnings, challenge_status");
  const filter = FILTERS[url.searchParams.get("status") ?? ""] ? url.searchParams.get("status")! : "alle";
  const counts = Object.fromEntries(Object.entries(FILTERS).map(([k, f]) => [k, f.status ? all.filter((r) => f.status!.includes(r.status)).length : all.length]));
  const list = FILTERS[filter].status ? all.filter((r) => FILTERS[filter].status!.includes(r.status)) : all;
  // Offene oben, dann nach Eingang.
  const order = ["submitted", "in_review", "approved", "created", "rejected", "withdrawn", "cancelled"];
  list.sort((a, b) => order.indexOf(a.status) - order.indexOf(b.status) || String(b.submitted_at).localeCompare(String(a.submitted_at)));
  return { list, filter, counts, filters: Object.fromEntries(Object.entries(FILTERS).map(([k, f]) => [k, f.label])) };
};
