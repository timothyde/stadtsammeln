// Kommunen, Stadtteile und Grenzen für das Formular „Challenge anfragen“. Die Suche läuft über die
// eigene Liste (gemeinden.json), weil öffentliche Dienste Vorschläge beim Tippen nicht erlauben.
// Grenzen holt der Server bei Overpass, der Browser spricht nie mit Dritten. Ins Log kommen nur
// Namen und Zahlen, nie Koordinaten.

import gemeinden from "./gemeinden.json" with { type: "json" };
import { type Area, areaGeoJson, fetchZone, type Zone } from "../../../../supabase/functions/_shared/area.ts";
import { fetchOverpass } from "../../../../supabase/functions/_shared/osm.ts";

export type Gemeinde = { ags: string; name: string; kreis: string; relation: number };
const LIST = gemeinden as Gemeinde[];

const fold = (s: string) =>
  s.toLowerCase().replace(/ä/g, "a").replace(/ö/g, "o").replace(/ü/g, "u").replace(/ß/g, "ss")
    .normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[^a-z0-9]+/g, " ").trim();
const FOLDED = LIST.map((g) => ({ g, f: fold(g.name) }));

/** Suche nach Name oder Gemeindeschlüssel, Treffer am Wortanfang zuerst. */
export function searchMunicipalities(q: string, limit = 12): Gemeinde[] {
  const t = q.trim();
  if (/^[0-9]{8}$/.test(t)) return LIST.filter((g) => g.ags === t);
  const f = fold(t);
  if (f.length < 2) return [];
  const exact: Gemeinde[] = [];
  const prefix: Gemeinde[] = [];
  const word: Gemeinde[] = [];
  const inside: Gemeinde[] = [];
  for (const { g, f: name } of FOLDED) {
    if (name === f) exact.push(g);
    else if (name.startsWith(f)) prefix.push(g);
    else if (name.includes(" " + f)) word.push(g);
    else if (name.includes(f)) inside.push(g);
  }
  const byLen = (a: Gemeinde, b: Gemeinde) => a.name.length - b.name.length || a.name.localeCompare(b.name, "de");
  return [...exact, ...prefix.sort(byLen), ...word.sort(byLen), ...inside.sort(byLen)].slice(0, limit);
}

export function municipalityByAgs(ags: string | null | undefined): Gemeinde | null {
  if (!ags || !/^[0-9]{8}$/.test(ags)) return null;
  return LIST.find((g) => g.ags === ags) ?? null;
}

// Zwischenspeicher: Grenzen ändern sich selten, Overpass ist langsam und knapp.
type Entry<T> = { at: number; value: T };
const DAY = 24 * 3600 * 1000;
function cache<T>(max: number) {
  const m = new Map<string, Entry<T>>();
  return {
    get(k: string): T | undefined {
      const e = m.get(k);
      if (!e || Date.now() - e.at > DAY) return undefined;
      m.delete(k);
      m.set(k, e);
      return e.value;
    },
    set(k: string, value: T) {
      m.set(k, { at: Date.now(), value });
      while (m.size > max) m.delete(m.keys().next().value!);
    },
  };
}

export type District = { relation: number; name: string; level: number };
const districtCache = cache<District[]>(200);

/** Stadtbezirke und Stadtteile mit Grenze (admin_level 9 und 10) innerhalb einer Kommune. */
export async function districtsOf(ags: string): Promise<District[]> {
  if (!/^[0-9]{8}$/.test(ags)) return [];
  const hit = districtCache.get(ags);
  if (hit) return hit;
  const els = await fetchOverpass(
    `[out:json][timeout:60];
relation["boundary"="administrative"]["de:amtlicher_gemeindeschluessel"="${ags}"]->.g;
.g map_to_area->.a;
relation(area.a)["boundary"="administrative"]["admin_level"~"^(9|10)$"]["name"];
out tags;`,
    70000,
  );
  const list = els
    .filter((e) => e.type === "relation" && e.tags?.name)
    .map((e) => ({ relation: e.id, name: e.tags!.name, level: Number(e.tags!.admin_level ?? 10) }))
    .sort((a, b) => a.level - b.level || a.name.localeCompare(b.name, "de"));
  districtCache.set(ags, list);
  return list;
}

// Vereinfachen (Douglas-Peucker in Grad, etwa 10 m), damit die Karte im Formular schnell lädt. Die
// echte Fläche für Vorschau und Anlegen holt der Job selbst in voller Auflösung.
type Pt = { lat: number; lon: number };
function simplify(ring: Pt[], tol: number): Pt[] {
  if (ring.length <= 8) return ring;
  const keep = new Uint8Array(ring.length);
  keep[0] = keep[ring.length - 1] = 1;
  const stack: [number, number][] = [[0, ring.length - 1]];
  while (stack.length) {
    const [a, b] = stack.pop()!;
    let best = -1, dmax = 0;
    const A = ring[a], B = ring[b];
    const dx = B.lon - A.lon, dy = B.lat - A.lat;
    const len = Math.hypot(dx, dy) || 1e-12;
    for (let i = a + 1; i < b; i++) {
      const P = ring[i];
      const d = Math.abs(dy * (P.lon - A.lon) - dx * (P.lat - A.lat)) / len;
      if (d > dmax) { dmax = d; best = i; }
    }
    if (best > 0 && dmax > tol) {
      keep[best] = 1;
      stack.push([a, best], [best, b]);
    }
  }
  const out = ring.filter((_, i) => keep[i]);
  return out.length >= 4 ? out : ring;
}

function simplifyArea(area: Area, tol = 0.0001): Area {
  return area.map((p) => ({ outer: simplify(p.outer, tol), holes: p.holes.map((h) => simplify(h, tol)).filter((h) => h.length >= 4) }));
}

const zoneCache = cache<{ geojson: ReturnType<typeof areaGeoJson>; name: string }>(300);

const zoneKey = (z: Zone) => z.kind === "municipality" ? `m:${z.ags}` : z.kind === "district" ? `d:${z.relation}` : `p:${z.postal_code}`;

/** Grenze einer Zone als vereinfachtes MultiPolygon. */
export async function zoneGeometry(z: Zone) {
  const k = zoneKey(z);
  const hit = zoneCache.get(k);
  if (hit) return hit;
  const { area, name } = await fetchZone(z, null);
  const value = { geojson: areaGeoJson(simplifyArea(area)), name };
  zoneCache.set(k, value);
  return value;
}

/** Zonen einer Anfrage (wie in challenge_request.zones) zu einem MultiPolygon für die Karte. */
export async function zonesGeometry(kind: string, zones: Record<string, unknown>[]) {
  const coords: number[][][][] = [];
  const names: string[] = [];
  const failed: string[] = [];
  for (const raw of zones) {
    const z: Zone | null = kind === "municipality"
      ? { kind, ags: String(raw.ags ?? ""), name: String(raw.name ?? "") }
      : kind === "district"
      ? { kind, relation: Number(raw.relation), name: String(raw.name ?? "") }
      : kind === "postal_code"
      ? { kind, postal_code: String(raw.postal_code ?? "") }
      : null;
    if (!z) continue;
    try {
      const g = await zoneGeometry(z);
      coords.push(...g.geojson.coordinates);
      names.push(g.name);
    } catch (e) {
      failed.push(String(raw.name ?? raw.postal_code ?? raw.ags ?? "Zone"));
      console.error("Grenze nicht geladen:", (e as Error).message);
    }
  }
  return { geojson: coords.length ? { type: "MultiPolygon" as const, coordinates: coords } : null, names, failed };
}
