// Kacheln einer neuen Challenge aus den vorab gerechneten Kacheln des globalen Rasters (osm.tile,
// gerechnet von osm/aufbereiten.sh). Beim Anlegen wird nichts mehr aus OpenStreetMap geholt: Die
// Challenge wählt die Kacheln ihres Gebiets aus und rechnet nur, was von ihr abhängt:
// - spielbar: Mittelpunkt im Gebiet und die Stufe passt zur Regel `tiles` (tileMode, Standard jede
//   Kachel mit Weg); der Ring nie,
// - gleiche Namen bekommen die Himmelsrichtung vom Mittelpunkt der Challenge (disambiguate),
// - den Lagefaktor aus der Zahl der Orte rechnet Postgres mit den Regeln der Challenge.
// Genutzt von der Edge Function create_challenge, dem Anlege-Job und scripts/stadt-challenge.ts.

import { type Cell, cellKey, GLOBAL_EDGE, globalGrid, type HexGrid, type LatLon } from "./grid.ts";
import { disambiguate, type TileOut } from "./osm.ts";

/** Aufruf einer Funktion in Postgres (supabase-js, fetch oder der Job). Wirft bei Fehlern. */
export type Rpc = <T = unknown>(fn: string, args?: Record<string, unknown>) => Promise<T>;

/** Stufe aus osm/kacheln.ts: 2 bebaut (mit Wegen nahe der Bebauung), 1 begehbar, 0 nichts davon. */
export type BaseTile = { level: number; poi: number; name: string };

/** Welche Kacheln im Gebiet spielbar sind (Regel `tiles`): walkable = jede Kachel mit Weg (Stufe 1
 *  und 2, Standard seit 28.11.2026), built = Stufe 2, all = alle. */
export type TileMode = "built" | "walkable" | "all";
export function tileMode(rules: Record<string, unknown>): TileMode {
  return rules.tiles === "built" || rules.tiles === "all" ? rules.tiles : "walkable";
}
const MIN_LEVEL: Record<TileMode, number> = { built: 2, walkable: 1, all: 0 };
export type OsmStand = { extract_date: string; loaded_at: string; tiles: number };

/** Kacheln gibt es nur mit der Kante des globalen Rasters. */
export function checkEdge(rules: Record<string, unknown>): void {
  const edge = Number(rules.tile_edge_m ?? GLOBAL_EDGE);
  if (edge !== GLOBAL_EDGE) throw new Error(`Kacheln gibt es nur mit ${GLOBAL_EDGE} m Kante (vorab gerechnet).`);
}

export async function osmStand(rpc: Rpc): Promise<OsmStand> {
  const s = await rpc<OsmStand | null>("osm_stand");
  if (!s?.extract_date) throw new Error("Keine Daten aus OpenStreetMap geladen (osm/aufbereiten.sh).");
  return s;
}

/** Die gespeicherten Kacheln für die Zellen, in Stücken, damit kein Aufruf zu groß wird. */
export async function fetchBaseTiles(rpc: Rpc, cells: Cell[]): Promise<Map<string, BaseTile>> {
  const out = new Map<string, BaseTile>();
  if (!cells.length) return out;
  const rows = [...new Set(cells.map((c) => c.r))].sort((a, b) => a - b);
  const STEP = 200;
  for (let i = 0; i < rows.length; i += STEP) {
    const part = new Set(rows.slice(i, i + STEP));
    const sel = cells.filter((c) => part.has(c.r));
    const q0 = Math.min(...sel.map((c) => c.q)), q1 = Math.max(...sel.map((c) => c.q));
    const r0 = Math.min(...sel.map((c) => c.r)), r1 = Math.max(...sel.map((c) => c.r));
    const got = await rpc<[number, number, number, number, string][]>("osm_tiles", { p_q0: q0, p_q1: q1, p_r0: r0, p_r1: r1 });
    for (const [q, r, level, poi, name] of got ?? []) out.set(`${q},${r}`, { level, poi, name });
  }
  return out;
}

/** Kacheln der Challenge: `inner` sind die Zellen im Gebiet, `all` dazu der Ring. Kacheln ohne
 *  gespeicherte Daten haben Stufe 0 und keine Straße in der Nähe (osm/kacheln.ts). */
export function finishTiles(
  grid: HexGrid,
  center: LatLon,
  inner: Cell[],
  all: Cell[],
  base: Map<string, BaseTile>,
  mode: TileMode,
): TileOut[] {
  const innerSet = new Set(inner.map(cellKey));
  const out: TileOut[] = all.map((c) => {
    const k = cellKey(c);
    const b = base.get(k);
    const p = grid.cellCenter(c);
    return {
      tile_key: k,
      lat: p.lat,
      lon: p.lon,
      name: b?.name ?? "Kachel ohne Straße",
      playable: innerSet.has(k) && (b?.level ?? 0) >= MIN_LEVEL[mode],
      poi_count: b?.poi ?? 0,
    };
  });
  disambiguate(out.filter((t) => t.playable), center);
  return out;
}

export { globalGrid };
