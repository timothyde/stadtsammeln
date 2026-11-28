import { rows } from "$lib/server/db";
import type { Card } from "$lib/types";
import type { LayoutServerLoad } from "./$types";

export type AdminChallengeItem = {
  id: string; name: string; status: string; visibility: string; starts_at: string; ends_at: string; municipality: string | null;
  origin: string; organizer_name: string | null; organization: string | null; request_id: string | null; members: number; card: Card;
};

const FILTERS: Record<string, { label: string; status: string[] | null }> = {
  alle: { label: "Alle", status: null },
  laeuft: { label: "Läuft", status: ["running"] },
  geplant: { label: "Geplant", status: ["scheduled", "draft"] },
  beendet: { label: "Beendet", status: ["ended"] },
};

const fold = (s: string) => s.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "");

export const load: LayoutServerLoad = async ({ locals, url }) => {
  const all = await rows<AdminChallengeItem>(locals, "admin_challenges", (q) => q.order("starts_at", { ascending: false }),
    "id, name, status, visibility, starts_at, ends_at, municipality, origin, organizer_name, organization, request_id, members, card");
  const filter = FILTERS[url.searchParams.get("status") ?? ""] ? url.searchParams.get("status")! : "alle";
  const q = (url.searchParams.get("q") ?? "").trim().slice(0, 80);
  const counts = Object.fromEntries(Object.entries(FILTERS).map(([k, f]) => [k, f.status ? all.filter((c) => f.status!.includes(c.status)).length : all.length]));
  let list = FILTERS[filter].status ? all.filter((c) => FILTERS[filter].status!.includes(c.status)) : all;
  if (q) list = list.filter((c) => fold(`${c.name} ${c.municipality ?? ""}`).includes(fold(q)));
  const order = ["running", "scheduled", "draft", "ended"];
  list.sort((a, b) => order.indexOf(a.status) - order.indexOf(b.status) || b.starts_at.localeCompare(a.starts_at));
  return { list, filter, q, counts, filters: Object.fromEntries(Object.entries(FILTERS).map(([k, f]) => [k, f.label])) };
};
