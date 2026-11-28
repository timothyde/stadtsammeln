// Supabase spricht nur der Server an, mit der Sitzung im Cookie (httpOnly, SameSite=Lax). Der
// Browser lädt nichts von Dritten. Ins Log kommen keine Kontaktdaten, Flächen oder Koordinaten.

import { createServerClient } from "@supabase/ssr";
import { env } from "$env/dynamic/public";
import { env as privateEnv } from "$env/dynamic/private";
import type { Handle, HandleServerError } from "@sveltejs/kit";
import { authCookieName, visitorAddress } from "$lib/server/supabase";
import { zugang } from "$lib/server/zugang";

function claims(token: string | undefined): Record<string, unknown> {
  if (!token) return {};
  try {
    const b64 = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    const bytes = Uint8Array.from(atob(b64.padEnd(Math.ceil(b64.length / 4) * 4, "=")), (ch) => ch.charCodeAt(0));
    return JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return {};
  }
}

export const handle: Handle = async ({ event, resolve }) => {
  const secure = event.url.protocol === "https:";
  const publicUrl = env.PUBLIC_SUPABASE_URL!;
  // Auf dem Server im Docker-Netz, mit der Adresse des Besuchers für die Rate Limits von Auth.
  event.locals.supabase = createServerClient(privateEnv.SUPABASE_INTERNAL_URL || publicUrl, env.PUBLIC_SUPABASE_ANON_KEY!, {
    global: { headers: { "X-Real-IP": visitorAddress(() => event.getClientAddress()) } },
    cookies: {
      getAll: () => event.cookies.getAll(),
      setAll: (list) => {
        for (const { name, value, options } of list) {
          event.cookies.set(name, value, { ...options, path: "/", httpOnly: true, sameSite: "lax", secure });
        }
      },
    },
    cookieOptions: { name: authCookieName(publicUrl), httpOnly: true, sameSite: "lax", secure },
  });

  event.locals.user = null;
  event.locals.session = null;
  event.locals.aal = null;
  // Ohne Sitzungs-Cookie keine Abfrage bei Supabase.
  if (event.cookies.getAll().some((c) => c.name.startsWith("sb-") && c.name.includes("-auth-token"))) {
    const { data: { session } } = await event.locals.supabase.auth.getSession();
    if (session) {
      // getUser prüft das Token beim Auth-Dienst, das Cookie allein reicht nicht.
      const { data: { user } } = await event.locals.supabase.auth.getUser();
      if (user) {
        event.locals.user = user;
        event.locals.session = session;
        event.locals.aal = (claims(session.access_token).aal as "aal1" | "aal2") ?? "aal1";
      }
    }
  }

  // Gruppe (account) nur mit Konto, auch für Formularaktionen und Endpunkte (siehe $lib/server/zugang).
  const response = zugang(event.route.id, event.locals.user, event.request, event.url) ?? await resolve(event, {
    filterSerializedResponseHeaders: (name) => name === "content-range" || name === "x-supabase-api-version",
  });
  response.headers.set("Referrer-Policy", "same-origin");
  response.headers.set("X-Content-Type-Options", "nosniff");
  response.headers.set("Permissions-Policy", "geolocation=(), camera=(), microphone=(), interest-cohort=()");
  if (event.locals.user) response.headers.set("Cache-Control", "private, no-store");
  return response;
};

export const handleError: HandleServerError = ({ error, status }) => {
  // Nur die Meldung, nie Formularinhalte.
  if (status !== 404) console.error("Fehler", status, (error as Error)?.message);
  return { message: status === 404 ? "Seite nicht gefunden." : "Da ist etwas schiefgegangen." };
};
