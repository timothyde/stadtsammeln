// Löscht eine Challenge samt allen Daten: zuerst Sackfotos und Umrisse über die
// Storage-API (SQL darf Dateien nicht löschen), dann alles Übrige über
// public.delete_challenge. So endet der Kurztest. Nur für Admins.
//
// POST {challenge_id, reason?, confirm_name?}
//
// Vorher fragt sie public.delete_challenge mit p_check_only, ob gelöscht werden darf. In der
// Web-App (Super-Admin mit zweitem Faktor) sind Begründung und bei beendeten Challenges der
// eingetippte Name Pflicht; scheitert das, bleiben die Fotos stehen. Die App schickt nur challenge_id.

import { cors, json, requireAdmin, serviceClient } from "../_shared/supabase.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Nur POST." }, 405);

  const db = await requireAdmin(req);
  if (db instanceof Response) return db;

  let id: string;
  let reason: string | null;
  let confirmName: string | null;
  try {
    const body = await req.json();
    id = String(body.challenge_id ?? "");
    reason = typeof body.reason === "string" ? body.reason : null;
    confirmName = typeof body.confirm_name === "string" ? body.confirm_name : null;
  } catch {
    return json({ error: "Body ist kein JSON." }, 400);
  }
  if (!/^[0-9a-f-]{36}$/.test(id)) return json({ error: "challenge_id fehlt." }, 400);
  const args = { p_challenge: id, p_reason: reason, p_confirm_name: confirmName };

  const check = await db.rpc("delete_challenge", { ...args, p_check_only: true });
  if (check.error) return json({ error: check.error.message, hint: check.error.hint }, 400);

  const storage = serviceClient().storage;
  let photos = 0;
  for (;;) {
    const { data, error } = await storage.from("bags").list(id, { limit: 1000 });
    if (error) return json({ error: "Fotos nicht lesbar: " + error.message }, 500);
    if (!data.length) break;
    const paths = data.map((f) => `${id}/${f.name}`);
    const removed = await storage.from("bags").remove(paths);
    if (removed.error) return json({ error: "Fotos nicht gelöscht: " + removed.error.message }, 500);
    photos += paths.length;
    if (data.length < 1000) break;
  }
  const outline = await storage.from("tiles").remove([`${id}.geojson`]);
  if (outline.error) return json({ error: "Umrisse nicht gelöscht: " + outline.error.message }, 500);

  const { data, error } = await db.rpc("delete_challenge", { ...args, p_check_only: false });
  if (error) return json({ error: error.message, hint: error.hint }, 400);
  return json({ ...(data as Record<string, unknown>), photos });
});
