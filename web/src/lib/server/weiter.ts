/** Nur Pfade dieser Seite als Ziel nach der Anmeldung, keine fremden Adressen. */
export function safeNext(v: string | null | undefined, fallback = "/meine"): string {
  if (!v || !v.startsWith("/") || v.startsWith("//") || v.startsWith("/\\")) return fallback;
  return v;
}
