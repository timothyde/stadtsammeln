// Gebiete statt Kreise: Grenzen aus OpenStreetMap (Kommune über den Gemeindeschlüssel, Stadtteil
// über die Relation, Postleitzahl), gezeichnete Flächen und Kreise. Dazu Mittelpunkt, Reichweite
// und die Kacheln. Genutzt vom Anlege-Job (jobs/anlegen) und von scripts/stadt-challenge.ts.
//
// Rechnet nur. Koordinaten gehen nie in Logs: Fehlermeldungen nennen Namen und Zahlen.

import { HexGrid, type LatLon } from "./grid.ts";
import { buildTiles, distance, fetchOverpass, type OsmElement, overpassQuery, type TileOut } from "./osm.ts";

export type Ring = LatLon[];
/** Ein Polygon mit Außenring und Löchern. Ein Gebiet sind ein oder mehrere davon. */
export type Polygon = { outer: Ring; holes: Ring[] };
export type Area = Polygon[];

/** Zonen wie in challenge_request.zones. */
export type Zone =
  | { kind: "municipality"; ags: string; name: string }
  | { kind: "district"; relation: number; name: string; municipality?: string; ags?: string }
  | { kind: "postal_code"; postal_code: string; name?: string };

const same = (a: LatLon, b: LatLon) => Math.abs(a.lat - b.lat) < 1e-9 && Math.abs(a.lon - b.lon) < 1e-9;

/** Setzt Wege einer Relation (Rolle outer oder inner) zu geschlossenen Ringen zusammen. */
export function assembleRings(members: OsmElement["members"], role: string, label: string): Ring[] {
  const parts = (members ?? [])
    .filter((m) => m.type === "way" && m.role === role && m.geometry && m.geometry.length > 1)
    .map((m) => m.geometry!.map((p) => ({ lat: p.lat, lon: p.lon })));
  const out: Ring[] = [];
  while (parts.length) {
    let ring = parts.shift()!;
    while (!same(ring[0], ring[ring.length - 1])) {
      const end = ring[ring.length - 1];
      const i = parts.findIndex((g) => same(g[0], end) || same(g[g.length - 1], end));
      if (i < 0) throw new Error(`Die Grenze von ${label} ist nicht geschlossen.`);
      const g = parts.splice(i, 1)[0];
      ring = ring.concat(same(g[0], end) ? g.slice(1) : g.reverse().slice(1));
    }
    out.push(ring);
  }
  return out;
}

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

/** Ordnet Innenringe dem Außenring zu, in dem sie liegen. */
export function polygonsFromRings(outer: Ring[], inner: Ring[]): Area {
  return outer.map((o) => ({ outer: o, holes: inner.filter((i) => inRing(i[0], o)) }));
}

export function relationArea(relation: OsmElement, label: string): Area {
  const outer = assembleRings(relation.members, "outer", label);
  if (!outer.length) throw new Error(`Die Grenze von ${label} hat keine Außenringe.`);
  return polygonsFromRings(outer, assembleRings(relation.members, "inner", label));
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

const dateFilter = (osmDate: string | null) => (osmDate ? `[date:"${osmDate}T00:00:00Z"]` : "");
const quote = (s: string) => s.replace(/\\/g, "\\\\").replace(/"/g, '\\"');

/** Grenze einer Zone aus OpenStreetMap. */
export async function fetchZone(zone: Zone, osmDate: string | null): Promise<{ area: Area; name: string }> {
  let selector: string;
  let label: string;
  if (zone.kind === "municipality") {
    if (!/^[0-9]{8}$/.test(zone.ags)) throw new Error("Der Gemeindeschlüssel braucht 8 Ziffern.");
    selector = `relation["boundary"="administrative"]["de:amtlicher_gemeindeschluessel"="${zone.ags}"]`;
    label = zone.name || zone.ags;
  } else if (zone.kind === "district") {
    if (!Number.isInteger(zone.relation) || zone.relation <= 0) throw new Error("Die Relation des Stadtteils fehlt.");
    selector = `relation(${zone.relation})`;
    label = zone.name;
  } else {
    if (!/^[0-9]{5}$/.test(zone.postal_code)) throw new Error("Postleitzahlen haben 5 Ziffern.");
    selector = `relation["boundary"="postal_code"]["postal_code"="${zone.postal_code}"]`;
    label = zone.postal_code;
  }
  const found = await fetchOverpass(`[out:json][timeout:90]${dateFilter(osmDate)};\n${selector};\nout geom;`, 120000);
  if (found.length !== 1) throw new Error(`Grenze von ${label}: ${found.length} Relationen statt einer.`);
  return { area: relationArea(found[0], label), name: found[0].tags?.name ?? label };
}

/** Mittelpunkt: der Ort mit dem Namen (place=city/town/village/suburb) im Gebiet, sonst die Mitte. */
export async function findCenter(area: Area, name: string | null, osmDate: string | null): Promise<{ center: LatLon; place: boolean }> {
  const fallback = middle(area);
  if (!name) return { center: fallback, place: false };
  const bb = padBox(areaBox(area));
  let places: OsmElement[] = [];
  try {
    places = await fetchOverpass(
      `[out:json][timeout:60]${dateFilter(osmDate)};
node["place"~"^(city|town|village|suburb|quarter)$"]["name"="${quote(name)}"](${bb.map((x) => x.toFixed(6)).join(",")});
out;`,
      90000,
    );
  } catch {
    return { center: fallback, place: false };
  }
  const inside = inArea(area);
  const place = places.filter((e) => e.lat !== undefined && inside({ lat: e.lat!, lon: e.lon! }))
    .sort((a, b) => distance(fallback, { lat: a.lat!, lon: a.lon! }) - distance(fallback, { lat: b.lat!, lon: b.lon! }))[0];
  return place ? { center: { lat: place.lat!, lon: place.lon! }, place: true } : { center: fallback, place: false };
}

/** Wie viele Kacheln samt Ring höchstens entstehen (schnell, ohne OpenStreetMap). */
export function countCells(area: Area, center: LatLon, edge: number): { inner: number; all: number } {
  const grid = new HexGrid(center, edge);
  const inside = inArea(area);
  const inner = grid.cellsWithin(reach(center, area) + edge).inner.filter((c) => inside(grid.cellCenter(c)));
  const keys = new Set(inner.map((c) => `${c.q},${c.r}`));
  for (const c of inner) for (const n of grid.neighbors(c)) keys.add(`${n.q},${n.r}`);
  return { inner: inner.length, all: keys.size };
}

/** Kacheln eines Gebiets mit Lage und Namen aus OpenStreetMap. */
export async function areaTiles(
  area: Area,
  center: LatLon,
  rules: Record<string, unknown>,
): Promise<{ tiles: TileOut[]; grid: HexGrid; elements: number }> {
  const edge = Number(rules.tile_edge_m);
  if (!Number.isFinite(edge) || edge < 30 || edge > 300) throw new Error("Die Kantenlänge der Kacheln braucht 30 bis 300 m.");
  const mode = rules.tiles === "built" ? "built" : "all";
  const osmDate = typeof rules.osm_date === "string" ? rules.osm_date : null;
  const grid = new HexGrid(center, edge);
  const query = overpassQuery(padBox(areaBox(area)), osmDate, mode === "built").replace("[timeout:25]", "[timeout:240]");
  const elements = await fetchOverpass(query, 300000);
  const tiles = buildTiles(center, reach(center, area) + edge, elements, mode, grid, inArea(area));
  return { tiles, grid, elements: elements.length };
}
