// Kommunen, Stadtteile und Grenzen für das Formular „Challenge anfragen“. Alles kommt aus den
// eigenen Daten aus OpenStreetMap in Postgres (osm/README.md, Funktionen search_places, osm_zone,
// osm_districts); der Server spricht mit keinem fremden Dienst, der Browser sowieso nicht. Ins Log
// kommen nur Namen und Zahlen, nie Koordinaten.

import { areaFromGeoJson, areaGeoJson, type Zone } from "../../../../supabase/functions/_shared/area.ts";
import { rpc } from "./db";

type Locals = App.Locals;

export type Gemeinde = { ags: string; name: string; kreis: string | null; relation: number };

type PlaceRow = { kind: string; key: string; name: string; label: string | null; ags: string | null; relation: number | null };

const toGemeinde = (p: PlaceRow): Gemeinde => ({ ags: p.key, name: p.name, kreis: p.label, relation: p.relation ?? 0 });

/** Suche nach Name oder Gemeindeschlüssel, Treffer am Wortanfang zuerst. */
export async function searchMunicipalities(locals: Locals, q: string, limit = 12): Promise<Gemeinde[]> {
  const t = q.trim();
  if (t.length < 2 || (/^[0-9]+$/.test(t) && !/^[0-9]{8}$/.test(t))) return [];
  const rows = await rpc<PlaceRow[]>(locals, "search_places", { p_q: t, p_limit: limit });
  return rows.filter((p) => p.kind === "municipality").map(toGemeinde);
}

export async function municipalityByAgs(locals: Locals, ags: string | null | undefined): Promise<Gemeinde | null> {
  if (!ags || !/^[0-9]{8}$/.test(ags)) return null;
  const rows = await rpc<PlaceRow[]>(locals, "search_places", { p_q: ags, p_limit: 1 });
  const hit = rows.find((p) => p.kind === "municipality" && p.key === ags);
  return hit ? toGemeinde(hit) : null;
}

export type District = { relation: number; name: string; level: number };

/** Stadtbezirke und Stadtteile mit Grenze (admin_level 9 und 10) innerhalb einer Kommune. */
export async function districtsOf(locals: Locals, ags: string): Promise<District[]> {
  if (!/^[0-9]{8}$/.test(ags)) return [];
  return await rpc<District[]>(locals, "osm_districts", { p_ags: ags });
}

type ZoneRow = { name: string; geojson: { type: string; coordinates: unknown } } | null;

const zoneArgs = (z: Zone) =>
  z.kind === "municipality"
    ? { p_kind: "municipality", p_key: z.ags }
    : z.kind === "district"
    ? { p_kind: "district", p_key: String(z.relation) }
    : { p_kind: "postal_code", p_key: z.postal_code };

/** Grenze einer Zone, auf etwa 10 m vereinfacht, damit die Karte im Formular schnell lädt. Die
 *  echte Fläche für Vorschau und Anlegen holt der Job selbst in voller Auflösung. */
export async function zoneGeometry(locals: Locals, z: Zone) {
  const row = await rpc<ZoneRow>(locals, "osm_zone", { ...zoneArgs(z), p_simplify: true });
  if (!row?.geojson) throw new Error("Keine Grenze in den Daten aus OpenStreetMap.");
  return { geojson: areaGeoJson(areaFromGeoJson(row.geojson)), name: row.name };
}

/** Zonen einer Anfrage (wie in challenge_request.zones) zu einem MultiPolygon für die Karte. */
export async function zonesGeometry(locals: Locals, kind: string, zones: Record<string, unknown>[]) {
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
      const g = await zoneGeometry(locals, z);
      coords.push(...g.geojson.coordinates);
      names.push(g.name);
    } catch (e) {
      failed.push(String(raw.name ?? raw.postal_code ?? raw.ags ?? "Zone"));
      console.error("Grenze nicht geladen:", (e as Error).message);
    }
  }
  return { geojson: coords.length ? { type: "MultiPolygon" as const, coordinates: coords } : null, names, failed };
}
