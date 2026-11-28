// Gebiete statt Kreise: Grenzen aus den eigenen Daten aus OpenStreetMap (osm.boundary: Kommune über
// den Gemeindeschlüssel, Stadtteil über die Relation, Postleitzahl), gezeichnete Flächen und Kreise.
// Dazu Mittelpunkt, Reichweite und die Kacheln aus dem globalen Raster (tiles.ts). Genutzt vom
// Anlege-Job (jobs/anlegen), von scripts/stadt-challenge.ts und der Web-App.
//
// Rechnet nur. Koordinaten gehen nie in Logs: Fehlermeldungen nennen Namen und Zahlen.

import { type Cell, globalGrid, type HexGrid, type LatLon, withRing } from "./grid.ts";
import { distance, type TileOut } from "./osm.ts";
import { checkEdge, fetchBaseTiles, finishTiles, type Rpc, tileMode } from "./tiles.ts";

export type Ring = LatLon[];
/** Ein Polygon mit Außenring und Löchern. Ein Gebiet sind ein oder mehrere davon. */
export type Polygon = { outer: Ring; holes: Ring[] };
export type Area = Polygon[];

/** Zonen wie in challenge_request.zones. */
export type Zone =
  | { kind: "municipality"; ags: string; name: string }
  | { kind: "district"; relation: number; name: string; municipality?: string; ags?: string }
  | { kind: "postal_code"; postal_code: string; name?: string };

export function inRing(p: LatLon, ring: Ring): boolean {
  let inside = false;
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const a = ring[i], b = ring[j];
    if ((a.lat > p.lat) !== (b.lat > p.lat) && p.lon < ((b.lon - a.lon) * (p.lat - a.lat)) / (b.lat - a.lat) + a.lon) {
      inside = !inside;
    }
  }
  return inside;
}

export function inArea(area: Area): (p: LatLon) => boolean {
  return (p) => area.some((poly) => inRing(p, poly.outer) && !poly.holes.some((h) => inRing(p, h)));
}

/** [Süd, West, Nord, Ost] wie bei bbox() in osm.ts. */
export function areaBox(area: Area): [number, number, number, number] {
  let s = 90, w = 180, n = -90, e = -180;
  for (const poly of area) {
    for (const p of poly.outer) {
      s = Math.min(s, p.lat);
      n = Math.max(n, p.lat);
      w = Math.min(w, p.lon);
      e = Math.max(e, p.lon);
    }
  }
  return [s, w, n, e];
}

export function padBox(b: [number, number, number, number], pad = 0.002): [number, number, number, number] {
  return [b[0] - pad, b[1] - pad, b[2] + pad, b[3] + pad];
}

/** Größter Abstand vom Mittelpunkt zur Grenze, in Metern. */
export function reach(center: LatLon, area: Area): number {
  let r = 0;
  for (const poly of area) for (const p of poly.outer) r = Math.max(r, distance(center, p));
  return r;
}

/** Fläche in m² (sphärisch, nach der Formel für Polygone auf der Kugel). */
export function areaM2(area: Area): number {
  const R = 6371008.8;
  const ringArea = (ring: Ring) => {
    let sum = 0;
    for (let i = 0; i < ring.length; i++) {
      const a = ring[i], b = ring[(i + 1) % ring.length];
      sum += ((b.lon - a.lon) * Math.PI / 180) * (2 + Math.sin(a.lat * Math.PI / 180) + Math.sin(b.lat * Math.PI / 180));
    }
    return Math.abs((sum * R * R) / 2);
  };
  return area.reduce((t, poly) => t + ringArea(poly.outer) - poly.holes.reduce((h, r) => h + ringArea(r), 0), 0);
}

const toGeo = (r: Ring) => r.map((p) => [p.lon, p.lat]);

export function areaGeoJson(area: Area): { type: "MultiPolygon"; coordinates: number[][][][] } {
  return { type: "MultiPolygon", coordinates: area.map((poly) => [toGeo(poly.outer), ...poly.holes.map(toGeo)]) };
}

type GeoJsonGeometry = { type: string; coordinates: unknown };

export function areaFromGeoJson(g: GeoJsonGeometry): Area {
  const ring = (c: number[][]): Ring => c.map(([lon, lat]) => ({ lat, lon }));
  const poly = (c: number[][][]): Polygon => ({ outer: ring(c[0]), holes: c.slice(1).map(ring) });
  if (g.type === "Polygon") return [poly(g.coordinates as number[][][])];
  if (g.type === "MultiPolygon") return (g.coordinates as number[][][][]).map(poly);
  throw new Error("Fläche ist kein Polygon.");
}

/** Ein Punkt in der Fläche nahe dem Schwerpunkt des größten Außenrings. Liegt der Schwerpunkt
 *  selbst draußen (Ring, Sichel), der nächste Punkt eines Probenrasters, der drinnen liegt. */
export function middle(area: Area): LatLon {
  const biggest = [...area].sort((a, b) => areaM2([b]) - areaM2([a]))[0];
  const r = biggest.outer;
  let x = 0, y = 0, f = 0;
  for (let i = 0; i < r.length - 1; i++) {
    const a = r[i], b = r[i + 1];
    const c = a.lon * b.lat - b.lon * a.lat;
    x += (a.lon + b.lon) * c;
    y += (a.lat + b.lat) * c;
    f += c;
  }
  const b = areaBox([biggest]);
  const centroid = Math.abs(f) > 1e-12 ? { lat: y / (3 * f), lon: x / (3 * f) } : { lat: (b[0] + b[2]) / 2, lon: (b[1] + b[3]) / 2 };
  const inside = inArea(area);
  if (inside(centroid)) return centroid;
  let best: LatLon | null = null;
  let bestD = Infinity;
  const steps = 40;
  for (let i = 0; i <= steps; i++) {
    for (let j = 0; j <= steps; j++) {
      const p = { lat: b[0] + ((b[2] - b[0]) * i) / steps, lon: b[1] + ((b[3] - b[1]) * j) / steps };
      if (!inside(p)) continue;
      const d = distance(centroid, p);
      if (d < bestD) {
        bestD = d;
        best = p;
      }
    }
  }
  return best ?? r[0];
}

type ZoneRow = {
  name: string;
  ags: string | null;
  relation: number;
  center: LatLon | null;
  geojson: { type: string; coordinates: unknown };
};

const zoneKey = (zone: Zone): { kind: string; key: string; label: string } => {
  if (zone.kind === "municipality") {
    if (!/^[0-9]{8}$/.test(zone.ags)) throw new Error("Der Gemeindeschlüssel braucht 8 Ziffern.");
    return { kind: "municipality", key: zone.ags, label: zone.name || zone.ags };
  }
  if (zone.kind === "district") {
    if (!Number.isInteger(zone.relation) || zone.relation <= 0) throw new Error("Die Relation des Stadtteils fehlt.");
    return { kind: "district", key: String(zone.relation), label: zone.name };
  }
  if (!/^[0-9]{5}$/.test(zone.postal_code)) throw new Error("Postleitzahlen haben 5 Ziffern.");
  return { kind: "postal_code", key: zone.postal_code, label: zone.postal_code };
};

/** Grenze einer Zone aus osm.boundary. `center` ist bei Kommunen der Ort mit ihrem Namen. */
export async function fetchZone(rpc: Rpc, zone: Zone, simplify = false): Promise<{ area: Area; name: string; center: LatLon | null; ags: string | null }> {
  const { kind, key, label } = zoneKey(zone);
  const row = await rpc<ZoneRow | null>("osm_zone", { p_kind: kind, p_key: key, p_simplify: simplify });
  if (!row?.geojson) throw new Error(`Keine Grenze für ${label} in den Daten aus OpenStreetMap.`);
  return { area: areaFromGeoJson(row.geojson), name: row.name ?? label, center: row.center, ags: row.ags };
}

/** Gitterzellen, deren Mittelpunkt im Gebiet liegt. */
export function cellsInArea(grid: HexGrid, area: Area): Cell[] {
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (const poly of area) {
    for (const p of poly.outer) {
      const [x, y] = grid.toXY(p);
      x0 = Math.min(x0, x);
      y0 = Math.min(y0, y);
      x1 = Math.max(x1, x);
      y1 = Math.max(y1, y);
    }
  }
  if (!Number.isFinite(x0)) return [];
  const inside = inArea(area);
  const range = grid.cellRange(x0, y0, x1, y1);
  const out: Cell[] = [];
  for (let r = range.r0; r <= range.r1; r++) {
    for (let q = range.q0; q <= range.q1; q++) {
      const [x, y] = grid.cellXY({ q, r });
      if (x < x0 - grid.edge || x > x1 + grid.edge || y < y0 - grid.edge || y > y1 + grid.edge) continue;
      if (inside(grid.cellCenter({ q, r }))) out.push({ q, r });
    }
  }
  return out;
}

/** Wie viele Kacheln samt Ring höchstens entstehen (schnell, ohne Datenbank). */
export function countCells(area: Area): { inner: number; all: number } {
  const grid = globalGrid();
  const inner = cellsInArea(grid, area);
  return { inner: inner.length, all: withRing(grid, inner).length };
}

/** Kacheln eines Gebiets aus dem globalen Raster, mit Lage und Namen aus osm.tile. */
export async function areaTiles(
  rpc: Rpc,
  area: Area,
  center: LatLon,
  rules: Record<string, unknown>,
): Promise<{ tiles: TileOut[]; grid: HexGrid; stored: number }> {
  checkEdge(rules);
  const mode = tileMode(rules);
  const grid = globalGrid();
  const inner = cellsInArea(grid, area);
  const all = withRing(grid, inner);
  const base = await fetchBaseTiles(rpc, all);
  return { tiles: finishTiles(grid, center, inner, all, base, mode), grid, stored: base.size };
}
