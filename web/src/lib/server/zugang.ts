// Wer welche Seiten erreicht. Die Seiten liegen in zwei Gruppen unter src/routes:
//   (public)   Landingpage, Spielregeln, Challenge-Seiten, Impressum, Datenschutz. Ohne Konto, ohne
//              Anfrage bei Supabase Auth, solange kein Sitzungs-Cookie da ist.
//   (account)  Anfragen, eigene Challenges, Konto, Admin. Nur mit Konto (E-Mail, nicht anonym).
// Dazu außerhalb der Gruppen nur Anmelden, Abmelden und der Rückweg vom Magic Link.
//
// Die Prüfung für (account) läuft in hooks.server.ts vor jeder Anfrage, also auch vor Formularaktionen
// und +server-Endpunkten. Eine Layout-Load-Funktion schützt die nicht: Aktionen laufen vor den
// Load-Funktionen, Endpunkte haben keine. Admin und zweiter Faktor prüft (account)/admin/+layout.server.ts,
// Rechte prüft ohnehin die Datenbank.

import type { User } from "@supabase/supabase-js";

export const KONTO_GRUPPE = "/(account)";
export const OEFFENTLICH_GRUPPE = "/(public)";

/** Seiten der Gruppe (account) mit eigener Ansicht für Gäste. Die Seite prüft dann selbst. */
export const GAST_ANSICHT = new Set([
  // Einstieg „Challenge anfragen“: erklärt Gästen, warum es ein Konto braucht, und behält #ags=
  // aus „Challenge anregen“, das bei einer Weiterleitung verloren ginge.
  "/(account)/anfragen",
]);

/** Ordner direkt unter src/routes außerhalb der beiden Gruppen. */
export const OHNE_GRUPPE = new Set(["anmelden", "abmelden", "auth"]);

export function hatKonto(user: User | null): boolean {
  return !!user && !user.is_anonymous && !!user.email;
}

/**
 * Antwort für Anfragen ohne Konto an die Gruppe (account), sonst null. Seiten leiten nach /anmelden
 * weiter (wie requireUser), Formularaktionen über use:enhance bekommen dieselbe Weiterleitung als
 * Ergebnis, das SvelteKit im Browser ausführt. Anonyme Sitzungen ohne E-Mail: 403.
 */
export function zugang(routeId: string | null, user: User | null, request: Request, url: URL): Response | null {
  if (!routeId || !(routeId === KONTO_GRUPPE || routeId.startsWith(KONTO_GRUPPE + "/"))) return null;
  if (GAST_ANSICHT.has(routeId) || hatKonto(user)) return null;
  const headers = { "Cache-Control": "private, no-store" };
  if (user) return new Response("Dafür braucht es ein Konto mit E-Mail.", { status: 403, headers });
  const location = `/anmelden?weiter=${encodeURIComponent(url.pathname)}`;
  if (request.method === "POST" && request.headers.get("x-sveltekit-action") === "true") {
    return Response.json({ type: "redirect", status: 303, location }, { headers });
  }
  return new Response(null, { status: 303, headers: { ...headers, location } });
}
