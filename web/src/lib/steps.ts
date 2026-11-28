// Schritte des Formulars „Challenge anfragen“, für Server und Browser.
export const STEPS = [
  { key: "gebiet", label: "Gebiet" },
  { key: "zeitraum", label: "Zeitraum und Regeln" },
  { key: "sicht", label: "Öffentlich oder privat" },
  { key: "anlass", label: "Anlass und Absenden" },
] as const;

/** Zu welchem Schritt ein Fehler aus game.request_errors gehört. */
export function stepOf(code: string): string {
  if (["area_missing", "too_many_tiles", "no_playable", "preview_pending", "preview_stale", "overlap"].includes(code)) return "gebiet";
  if (["period_missing", "start_past", "too_short", "too_long", "template_missing"].includes(code)) return "zeitraum";
  if (code === "visibility_missing") return "sicht";
  if (code.startsWith("organizer")) return "konto";
  return "anlass";
}
