// Verbindung des Servers der Web-App zu Supabase (hooks.server.ts).
//
// Auf dem Server spricht die Web-App Supabase im Docker-Netz an (SUPABASE_INTERNAL_URL, dort
// http://api-gw:8000) statt über die öffentliche Adresse. Auth zählt seine Rate Limits nach
// X-Real-IP. Den Kopf setzt die Web-App auf die Adresse des Besuchers, die Caddy ihr mitgibt
// (ADDRESS_HEADER=x-real-ip), sonst teilten sich alle Veranstalter die Grenzen für Codes und
// Anmeldungen (hosting/README.md, „Adressen“).

/**
 * Name des Sitzungs-Cookies wie bei supabase-js, aus der öffentlichen Adresse gebildet. So bleibt er
 * gleich, auch wenn die Web-App Supabase über eine andere Adresse anspricht, und niemand wird abgemeldet.
 */
export function authCookieName(publicUrl: string): string {
  return `sb-${new URL(publicUrl).hostname.split(".")[0]}-auth-token`;
}

/**
 * Adresse des Besuchers für X-Real-IP. Fehlt sie (Anfrage nicht über Caddy), zählt Auth diese
 * Anfragen gemeinsam unter „web“. Ohne den Kopf zählte Auth gar nicht.
 */
export function visitorAddress(getClientAddress: () => string): string {
  try {
    return getClientAddress().trim() || "web";
  } catch {
    return "web";
  }
}
