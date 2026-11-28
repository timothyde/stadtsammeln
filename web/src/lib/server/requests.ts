// Anfragen der Veranstalter: Laden aus my_requests und die Schritte des Formulars.
import { error } from "@sveltejs/kit";
import { row, rows } from "$lib/server/db";
import type { MyRequest, Template } from "$lib/types";

export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function loadRequest(locals: App.Locals, id: string): Promise<MyRequest> {
  if (!UUID.test(id)) error(404, "Anfrage nicht gefunden.");
  const r = await row<MyRequest>(locals, "my_requests", (q) => (q as { eq: (c: string, v: string) => unknown }).eq("id", id));
  if (!r) error(404, "Anfrage nicht gefunden.");
  return r;
}

export function templates(locals: App.Locals) {
  return rows<Template>(locals, "rule_templates", (q) => q.order("sort"));
}
