import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2.45.4";

export const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json; charset=utf-8" },
  });
}

function env(...names: string[]): string {
  for (const n of names) {
    const v = Deno.env.get(n);
    if (v) return v;
  }
  throw new Error(`Umgebungsvariable fehlt: ${names.join(" oder ")}`);
}

/** Client mit dem Token der Person: RLS und auth.uid() gelten wie in der App. */
export function userClient(req: Request): SupabaseClient {
  const auth = req.headers.get("Authorization") ?? "";
  return createClient(env("SUPABASE_URL"), env("SUPABASE_ANON_KEY"), {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

/** Client mit Dienstschlüssel, nur für den Speicher (Umrisse schreiben, Fotos löschen). */
export function serviceClient(): SupabaseClient {
  return createClient(env("SUPABASE_URL"), env("SUPABASE_SERVICE_ROLE_KEY"), {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

/** Prüft das Token über die Datenbank: nur Admins kommen weiter. */
export async function requireAdmin(req: Request): Promise<SupabaseClient | Response> {
  if (!req.headers.get("Authorization")?.startsWith("Bearer ")) {
    return json({ error: "Bitte anmelden." }, 401);
  }
  const db = userClient(req);
  const { data, error } = await db.rpc("is_admin");
  if (error) return json({ error: "Anmeldung ungültig." }, 401);
  if (data !== true) return json({ error: "Nur für Admins." }, 403);
  return db;
}
