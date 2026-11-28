// Löscht eine Challenge samt allen Daten: zuerst Sackfotos und Umrisse über die
// Storage-API (SQL darf Dateien nicht löschen), dann alles Übrige über
// public.delete_challenge. So endet der Kurztest. Nur für Admins.
//
// POST {challenge_id}

import { cors, json, requireAdmin, serviceClient } from "../_shared/supabase.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Nur POST." }, 405);

  const db = await requireAdmin(req);
  if (db instanceof Response) return db;

  let id: string;
  try {
    id = String((await req.json()).challenge_id ?? "");
  } catch {
    return json({ error: "Body ist kein JSON." }, 400);
  }
  if (!/^[0-9a-f-]{36}$/.test(id)) return json({ error: "challenge_id fehlt." }, 400);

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

  const { data, error } = await db.rpc("delete_challenge", { p_challenge: id });
  if (error) return json({ error: error.message }, 400);
  return json({ ...(data as Record<string, unknown>), photos });
});
