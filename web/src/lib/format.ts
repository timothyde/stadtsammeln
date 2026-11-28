// Anzeige von Daten, Zahlen und Status. Zeiten immer in Europe/Berlin, wie die Challenges.

const TZ = "Europe/Berlin";

export function date(v: string | null | undefined, opts: { year?: boolean } = {}): string {
  if (!v) return "–";
  const d = new Date(v);
  const f = new Intl.DateTimeFormat("de-DE", { timeZone: TZ, day: "numeric", month: "numeric", ...(opts.year === false ? {} : { year: "numeric" }) });
  return f.format(d);
}

export function dateTime(v: string | null | undefined): string {
  if (!v) return "–";
  return new Intl.DateTimeFormat("de-DE", { timeZone: TZ, day: "numeric", month: "numeric", year: "numeric", hour: "2-digit", minute: "2-digit" })
    .format(new Date(v)) + " Uhr";
}

export function longDate(v: string | null | undefined): string {
  if (!v) return "–";
  return new Intl.DateTimeFormat("de-DE", { timeZone: TZ, day: "numeric", month: "long", year: "numeric" }).format(new Date(v));
}

/** „16.11. bis 6.12.2026“, über Jahre hinweg mit beiden Jahren, an einem Tag mit Uhrzeiten. */
export function period(from: string | null | undefined, to: string | null | undefined): string {
  if (!from || !to) return "Zeitraum offen";
  const y = (v: string) => new Intl.DateTimeFormat("de-DE", { timeZone: TZ, year: "numeric" }).format(new Date(v));
  if (date(from) === date(to)) {
    const t = (v: string) => new Intl.DateTimeFormat("de-DE", { timeZone: TZ, hour: "2-digit", minute: "2-digit" }).format(new Date(v));
    return `${date(from)}, ${t(from)} bis ${t(to)} Uhr`;
  }
  return `${date(from, { year: y(from) !== y(to) })} bis ${date(to)}`;
}

/** Wert für <input type="datetime-local"> in Berliner Zeit. */
export function localInput(v: string | null | undefined): string {
  if (!v) return "";
  const parts = Object.fromEntries(
    new Intl.DateTimeFormat("sv-SE", { timeZone: TZ, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hour12: false })
      .formatToParts(new Date(v)).map((p) => [p.type, p.value]),
  );
  return `${parts.year}-${parts.month}-${parts.day}T${parts.hour === "24" ? "00" : parts.hour}:${parts.minute}`;
}

/** Eingabe aus datetime-local (Berliner Zeit) als ISO mit Versatz. */
export function fromLocalInput(v: string): string | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})$/.exec(v.trim());
  if (!m) return null;
  const [y, mo, d, h, mi] = m.slice(1).map(Number);
  // Versatz von Berlin zu diesem Zeitpunkt bestimmen (Sommer- oder Winterzeit).
  const guess = Date.UTC(y, mo - 1, d, h, mi);
  const asBerlin = new Date(new Date(guess).toLocaleString("en-US", { timeZone: TZ }));
  const asUtc = new Date(new Date(guess).toLocaleString("en-US", { timeZone: "UTC" }));
  const offset = asBerlin.getTime() - asUtc.getTime();
  return new Date(guess - offset).toISOString();
}

export function num(v: number | string | null | undefined, digits = 0): string {
  if (v === null || v === undefined || v === "") return "–";
  return new Intl.NumberFormat("de-DE", { maximumFractionDigits: digits, minimumFractionDigits: 0 }).format(Number(v));
}

export function km(m: number | null | undefined): string {
  if (m === null || m === undefined) return "–";
  return m < 1000 ? `${num(m)} m` : `${num(m / 1000, 1)} km`;
}

export function minutes(seconds: number | null | undefined): string {
  if (!seconds && seconds !== 0) return "–";
  if (seconds >= 86400 && seconds % 86400 === 0) return `${num(seconds / 86400)} ${seconds === 86400 ? "Tag" : "Tage"}`;
  if (seconds >= 3600 && seconds % 3600 === 0) return `${num(seconds / 3600)} ${seconds === 3600 ? "Stunde" : "Stunden"}`;
  return `${num(seconds / 60)} Minuten`;
}

export function days(n: number | null | undefined): string {
  if (n === null || n === undefined) return "";
  return n === 1 ? "1 Tag" : `${num(n)} Tage`;
}

/** „in 3 Tagen“, „morgen“ (Dativ, nicht „in 3 Tage“). */
export function inDays(n: number | null | undefined): string {
  if (n === null || n === undefined) return "";
  if (n <= 0) return "heute";
  return n === 1 ? "morgen" : `in ${num(n)} Tagen`;
}

// Status ---------------------------------------------------------------------------------------

export const REQUEST_STATUS: Record<string, { label: string; tone: string }> = {
  draft: { label: "Entwurf", tone: "" },
  submitted: { label: "Neu", tone: "violet" },
  in_review: { label: "In Prüfung", tone: "warn" },
  approved: { label: "Freigegeben", tone: "ok" },
  created: { label: "Angelegt", tone: "ok" },
  rejected: { label: "Abgelehnt", tone: "bad" },
  withdrawn: { label: "Zurückgezogen", tone: "" },
  cancelled: { label: "Abgesagt", tone: "bad" },
};

export const CHALLENGE_STATUS: Record<string, { label: string; tone: string }> = {
  draft: { label: "Entwurf", tone: "" },
  scheduled: { label: "geplant", tone: "violet" },
  running: { label: "läuft", tone: "ok" },
  ended: { label: "beendet", tone: "" },
};

/** Status der eigenen Challenge aus Sicht der Veranstalter: angefragt bis beendet. */
export function hostStatus(r: { status: string; challenge_status?: string | null }): { label: string; tone: string } {
  if (r.status === "created" && r.challenge_status) {
    return { scheduled: { label: "Geplant", tone: "violet" }, running: { label: "Läuft", tone: "ok" }, ended: { label: "Beendet", tone: "" }, draft: { label: "Geplant", tone: "violet" } }[r.challenge_status] ??
      { label: "Angelegt", tone: "ok" };
  }
  // Angelegt, aber die Challenge gibt es nicht mehr (nach dem Ende gelöscht).
  if (r.status === "created") return { label: "Gelöscht", tone: "" };
  if (r.status === "submitted" || r.status === "in_review") return { label: "Angefragt", tone: "violet" };
  return REQUEST_STATUS[r.status] ?? { label: r.status, tone: "" };
}

export const AREA_KIND: Record<string, string> = {
  municipality: "Kommune",
  district: "Stadtteile",
  postal_code: "Postleitzahl",
  circle: "Kreis",
  drawn: "Selbst gezeichnet",
};

export const ORG_KIND: Record<string, string> = {
  verein: "Verein",
  schule: "Schule",
  kommune: "Kommune",
  unternehmen: "Unternehmen",
  sonstige: "Sonstige",
};

export const ORIGIN: Record<string, string> = {
  request: "Anfrage",
  app: "in der App angelegt",
  script: "per Skript",
  demo: "Demo",
};

/** Kurzfassung eines Gebiets aus den Zonen einer Anfrage. */
export function areaLabel(kind: string | null, zones: { name?: string; postal_code?: string; ags?: string }[] | null, radius?: number | null): string {
  if (!kind) return "Gebiet offen";
  if (kind === "circle") return radius ? `Kreis, ${km(radius)}` : "Kreis";
  if (kind === "drawn") return "Selbst gezeichnete Fläche";
  const names = (zones ?? []).map((z) => z.name || z.postal_code || z.ags).filter(Boolean);
  if (!names.length) return AREA_KIND[kind];
  return `${AREA_KIND[kind]} ${names.join(", ")}`;
}

/** Regelwerte einer Vorlage in Klartext. */
export function rulesText(r: Record<string, unknown> | null | undefined): { label: string; value: string }[] {
  if (!r) return [];
  const n = (k: string) => Number(r[k] ?? 0);
  return [
    { label: "Dauer", value: minutes(n("duration_seconds")) },
    { label: "Mindestzeit je Kachel", value: minutes(n("min_tile_seconds")) },
    { label: "Kacheln", value: r.tiles === "all" ? "das ganze Gebiet" : r.tiles === "built" ? "bebautes Gebiet mit Wegen am Rand" : "alle Kacheln mit Weg" },
    { label: "Kantenlänge", value: `${num(n("tile_edge_m"))} m` },
    { label: "Topf", value: `${num(n("pot_start"))} Punkte, wächst alle ${minutes(n("pot_interval"))} um ${num(n("pot_step"))} bis ${num(n("pot_max"))}` },
    { label: "Teamfarbe kräftig", value: minutes(n("fade_strong")) },
    { label: "Verblasst nach", value: minutes(n("fade_open")) },
    { label: "Teams öffentlich ab", value: `${num(n("public_team_min"))} ${n("public_team_min") === 1 ? "Person" : "Personen"}` },
  ];
}

/** Farbe einer Kachel im öffentlichen Stand: Teamfarbe, verblasst oder Topf. */
export function tileFill(s: string, color?: string | null, pale?: string | null, pot?: number | null): string {
  if (s === "strong") return color || "#7F77DD";
  if (s === "pale") return pale || "#CECBF6";
  if ((pot ?? 0) >= 2) return "#F2C77F";
  if ((pot ?? 0) === 1) return "#F7DFB3";
  return "#E4E1D8";
}

export function initials(email: string | null | undefined): string {
  return (email ?? "?").trim().charAt(0).toUpperCase() || "?";
}

export const LOG_ACTION: Record<string, string> = {
  request_updated: "Anfrage geändert",
  request_approved: "Anfrage freigegeben",
  request_rejected: "Anfrage abgelehnt",
  challenge_created: "Challenge angelegt",
  challenge_started: "Gestartet",
  challenge_updated: "Challenge geändert",
  challenge_ended_early: "Vorzeitig beendet",
  challenge_cancelled: "Abgesagt",
  challenge_deleted: "Gelöscht",
  organizer_blocked: "Veranstalter gesperrt",
  organizer_unblocked: "Sperre aufgehoben",
};
