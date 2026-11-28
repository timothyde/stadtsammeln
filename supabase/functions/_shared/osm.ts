// Kacheln aus dem Sechseckraster (grid.ts) und OpenStreetMap: Kacheln eines Kreises, Lage
// (Zahl der Orte), spielbar und Namen. Rechnet nur; die Regeln (Lagefaktor, Topf) rechnet Postgres.
//
// Namen nach „Entschieden nach dem Prototyp“ im Gamification-Konzept:
// (1) auffälligster benannter Ort (Spielplatz, Haltestelle, Schule, Platz, Park),
// (2) sonst Kreuzung oder Straße mit dem längsten Abschnitt in der Kachel,
// (3) sonst „Kachel bei …“ mit der nächsten Straße. Nie Hausnummern (addr:* wird nicht gelesen).

import { cellKey, HexGrid, type LatLon, parseKey } from "./grid.ts";

export type { LatLon };

export type TileOut = {
  tile_key: string;
  lat: number;
  lon: number;
  name: string;
  playable: boolean;
  poi_count: number;
};

export type OsmElement = {
  type: "node" | "way" | "relation";
  id: number;
  lat?: number;
  lon?: number;
  center?: { lat: number; lon: number };
  tags?: Record<string, string>;
  nodes?: number[];
  geometry?: { lat: number; lon: number }[];
  members?: { type: string; role: string; geometry?: { lat: number; lon: number }[] }[];
};

const EARTH = 6371008.8;
const rad = (d: number) => (d * Math.PI) / 180;
const deg = (r: number) => (r * 180) / Math.PI;

export function distance(a: LatLon, b: LatLon): number {
  const dLat = rad(b.lat - a.lat);
  const dLon = rad(b.lon - a.lon);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLon / 2) ** 2;
  return 2 * EARTH * Math.asin(Math.sqrt(h));
}

function destination(c: LatLon, bearing: number, meters: number): LatLon {
  const d = meters / EARTH;
  const lat1 = rad(c.lat);
  const lon1 = rad(c.lon);
  const lat2 = Math.asin(Math.sin(lat1) * Math.cos(d) + Math.cos(lat1) * Math.sin(d) * Math.cos(bearing));
  const lon2 = lon1 + Math.atan2(Math.sin(bearing) * Math.sin(d) * Math.cos(lat1), Math.cos(d) - Math.sin(lat1) * Math.sin(lat2));
  return { lat: deg(lat2), lon: deg(lon2) };
}

/** Kreis als GeoJSON-Polygon mit 72 Ecken, [lon, lat]. */
export function circlePolygon(c: LatLon, radius: number): number[][][] {
  const ring: number[][] = [];
  for (let i = 0; i < 72; i++) {
    const p = destination(c, (i / 72) * 2 * Math.PI, radius);
    ring.push([p.lon, p.lat]);
  }
  ring.push(ring[0]);
  return [ring];
}

export function bbox(c: LatLon, radius: number): [number, number, number, number] {
  const r = radius + 150;
  const s = destination(c, Math.PI, r).lat;
  const n = destination(c, 0, r).lat;
  const w = destination(c, -Math.PI / 2, r).lon;
  const e = destination(c, Math.PI / 2, r).lon;
  return [s, w, n, e];
}

const STREETS = "primary|secondary|tertiary|unclassified|residential|living_street|pedestrian|service|footway|path|track|cycleway|road";

export function overpassQuery(b: [number, number, number, number], osmDate: string | null, withLanduse: boolean): string {
  const bb = b.map((x) => x.toFixed(6)).join(",");
  const date = osmDate ? `[date:"${osmDate}T00:00:00Z"]` : "";
  const landuse = withLanduse
    ? `(
  way["landuse"](${bb});
  relation["landuse"](${bb});
  way["leisure"~"^(park|playground|pitch|garden)$"](${bb});
  way["place"="square"](${bb});
  way["amenity"~"^(school|parking)$"](${bb});
  way["highway"="motorway"](${bb});
  way["railway"="rail"](${bb});
)->.areas;
.areas out body geom;`
    : "";
  return `[out:json][timeout:25]${date};
(
  node["highway"="bus_stop"](${bb});
  node["railway"~"^(tram_stop|halt|station)$"](${bb});
  nwr["shop"](${bb});
  nwr["amenity"~"^(restaurant|cafe|fast_food|bar|pub|biergarten|ice_cream|school|bbq)$"](${bb});
  nwr["leisure"~"^(playground|park)$"](${bb});
  nwr["place"~"^(square|locality|hamlet|neighbourhood|quarter)$"](${bb});
  nwr["natural"~"^(wood|water|wetland|heath)$"]["name"](${bb});
  nwr["landuse"="forest"]["name"](${bb});
)->.pois;
.pois out center tags;
way["highway"~"^(${STREETS})$"]["name"](${bb})->.streets;
.streets out body geom;
way["waterway"~"^(river|stream|canal|ditch|brook)$"]["name"](${bb})->.water;
.water out tags geom;
${landuse}`;
}

/** Fragt zwei Overpass-Server gleichzeitig und nimmt die erste Antwort. Nach
 *  `deadlineMs` wird abgebrochen; dann legt create_challenge die Kacheln ohne OSM an. */
export async function fetchOverpass(query: string, deadlineMs = 30000): Promise<OsmElement[]> {
  const endpoints = ["https://maps.mail.ru/osm/tools/overpass/api/interpreter", "https://overpass-api.de/api/interpreter"];
  const abort = new AbortController();
  const timer = setTimeout(() => abort.abort(), deadlineMs);
  try {
    return await Promise.any(endpoints.map(async (url) => {
      const res = await fetch(url, {
        method: "POST",
        signal: abort.signal,
        headers: {
          "Content-Type": "application/x-www-form-urlencoded",
          "User-Agent": "stadtsammeln-create-challenge/0.1 (AGPL)",
        },
        body: "data=" + encodeURIComponent(query),
      });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const body = await res.json();
      if (!Array.isArray(body.elements)) throw new Error("keine Elemente");
      return body.elements as OsmElement[];
    }));
  } catch (e) {
    const errors = e instanceof AggregateError ? e.errors.map((x) => (x as Error).message).join("; ") : (e as Error).message;
    throw new Error("Overpass nicht erreichbar (" + errors + ")");
  } finally {
    clearTimeout(timer);
    abort.abort();
  }
}

/** Ohne OSM: Namen aus Himmelsrichtung und Abstand zum Mittelpunkt, z. B. „Nordost, 250 m“. */
export function fallbackNames(tiles: TileOut[], center: LatLon) {
  for (const t of tiles) {
    const d = distance(center, t);
    if (d < 60) {
      t.name = "Mitte";
      continue;
    }
    const y = Math.sin(rad(t.lon - center.lon)) * Math.cos(rad(t.lat));
    const x = Math.cos(rad(center.lat)) * Math.sin(rad(t.lat)) -
      Math.sin(rad(center.lat)) * Math.cos(rad(t.lat)) * Math.cos(rad(t.lon - center.lon));
    const bearing = (deg(Math.atan2(y, x)) + 360) % 360;
    t.name = `${SECTORS[Math.round(bearing / 45) % 8]}, ${Math.round(d / 50) * 50} m`;
  }
}

function point(e: OsmElement): LatLon | null {
  if (e.lat !== undefined && e.lon !== undefined) return { lat: e.lat, lon: e.lon };
  if (e.center) return { lat: e.center.lat, lon: e.center.lon };
  return null;
}

type Category = "playground" | "stop" | "school" | "square" | "park" | "locality" | "nature";
const PRIORITY: Category[] = ["playground", "stop", "school", "square", "park", "locality", "nature"];

function category(t: Record<string, string>): Category | null {
  if (t.leisure === "playground") return "playground";
  if (t.highway === "bus_stop" || ["tram_stop", "halt", "station"].includes(t.railway ?? "")) return "stop";
  if (t.amenity === "school") return "school";
  if (t.place === "square") return "square";
  if (t.leisure === "park") return "park";
  if (["locality", "hamlet", "neighbourhood", "quarter"].includes(t.place ?? "")) return "locality";
  if (t.natural || t.landuse === "forest") return t.name ? "nature" : null;
  return null;
}

/** Zählt für den Lagefaktor: Haltestellen, Geschäfte, Gastronomie, Schulen, Spiel- und Grillplätze. */
function countsForLocation(t: Record<string, string>): boolean {
  if (t.highway === "bus_stop") return true;
  if (["tram_stop", "halt", "station"].includes(t.railway ?? "")) return true;
  if (t.shop) return true;
  if (["restaurant", "cafe", "fast_food", "bar", "pub", "biergarten", "ice_cream", "school", "bbq"].includes(t.amenity ?? "")) return true;
  if (t.leisure === "playground") return true;
  return false;
}

const SUFFIXES = ["straße", "strasse", "weg", "gasse", "allee", "ring", "pfad", "damm"];

function corner(a: string, b: string): string {
  const [x, y] = [a, b].sort((p, q) => p.localeCompare(q, "de"));
  for (const s of SUFFIXES) {
    if (x.toLowerCase().endsWith(s) && y.toLowerCase().endsWith(s) && x.length > s.length && !x.includes(" ")) {
      // „Paul-Gerhardt-Straße“ endet schon auf einen Bindestrich: „Ecke Paul-Gerhardt-/Selmer Landstraße“.
      return `Ecke ${x.slice(0, x.length - s.length).replace(/-$/, "")}-/${y}`;
    }
  }
  return `Ecke ${x} / ${y}`;
}

function placeName(cat: Category, name: string | undefined, street: string | undefined): string | null {
  const clean = name?.trim();
  switch (cat) {
    case "playground":
      if (clean) return /spielplatz/i.test(clean) ? clean : `Spielplatz ${clean}`;
      return street ? `Spielplatz ${street}` : null;
    case "stop":
      return clean ? (/haltestelle/i.test(clean) ? clean : `Haltestelle ${clean}`) : null;
    default:
      return clean ?? null;
  }
}

// Punkt in Polygon (Strahl), Ringe als [lat, lon].
function inRing(p: LatLon, ring: { lat: number; lon: number }[]): boolean {
  let inside = false;
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const a = ring[i], b = ring[j];
    if ((a.lat > p.lat) !== (b.lat > p.lat) && p.lon < ((b.lon - a.lon) * (p.lat - a.lat)) / (b.lat - a.lat) + a.lon) {
      inside = !inside;
    }
  }
  return inside;
}

function areaContains(e: OsmElement, p: LatLon): boolean {
  if (e.type === "way" && e.geometry && e.geometry.length > 3) return inRing(p, e.geometry);
  if (e.type === "relation" && e.members) {
    const outer = e.members.filter((m) => m.role === "outer" && m.geometry).some((m) => inRing(p, m.geometry!));
    const inner = e.members.filter((m) => m.role === "inner" && m.geometry).some((m) => inRing(p, m.geometry!));
    return outer && !inner;
  }
  return false;
}

const BUILT_LANDUSE = ["residential", "commercial", "retail", "village_green", "recreation_ground", "religious", "education", "construction"];
const BLOCKED_LANDUSE = ["railway", "industrial", "quarry", "landfill", "military"];

/** Bebaut: Mittelpunkt in Siedlungs-, Verkehrs- oder Grünfläche, nicht in Gleis-, Betriebs- oder Autobahnfläche.
 *  Vereinfachung des „mehr als die Hälfte“ aus Abschnitt 2: geprüft wird der Mittelpunkt. */
function isBuilt(p: LatLon, areas: OsmElement[], streetMeters: number): boolean {
  let built = false;
  for (const a of areas) {
    const t = a.tags ?? {};
    if (!areaContains(a, p)) continue;
    if (BLOCKED_LANDUSE.includes(t.landuse ?? "") || t.highway === "motorway" || t.railway === "rail") return false;
    if (BUILT_LANDUSE.includes(t.landuse ?? "") || t.leisure || t.place === "square" || t.amenity) built = true;
  }
  // Straßen im Siedlungsgebiet ohne Flächen in OSM: ab 100 m benannter Straße in der Kachel.
  return built || streetMeters >= 100;
}

/** Kacheln eines Gebiets (etwa der Stadtgrenze) statt eines Kreises: Mittelpunkt im Gebiet, dazu wie
 *  beim Kreis ein Ring Nachbarn als nicht spielbarer Rand. `radius` muss das Gebiet umfassen. */
function cellsInArea(grid: HexGrid, radius: number, area: (p: LatLon) => boolean) {
  const inner = grid.cellsWithin(radius).inner.filter((c) => area(grid.cellCenter(c)));
  const seen = new Map(inner.map((c) => [cellKey(c), c]));
  for (const c of inner) {
    for (const n of grid.neighbors(c)) if (!seen.has(cellKey(n))) seen.set(cellKey(n), n);
  }
  return { inner, all: [...seen.values()] };
}

export function buildTiles(
  center: LatLon,
  radius: number,
  elements: OsmElement[],
  mode: "all" | "built",
  grid: HexGrid,
  area?: (p: LatLon) => boolean,
): TileOut[] {
  const { inner: innerCells, all: allCells } = area ? cellsInArea(grid, radius, area) : grid.cellsWithin(radius);
  const inner = new Set(innerCells.map(cellKey));
  const centers = new Map<string, LatLon>(allCells.map((c) => [cellKey(c), grid.cellCenter(c)]));
  const all = [...centers.keys()];
  const cellSet = new Set(all);

  const poiCount = new Map<string, number>();
  const places = new Map<string, { cat: Category; name?: string; d: number }[]>();
  const streetLen = new Map<string, Map<string, number>>();
  const nodeNames = new Map<number, Set<string>>();
  const nodeCell = new Map<number, string>();
  const streets: OsmElement[] = [];
  const waters: OsmElement[] = [];
  const areas: OsmElement[] = [];

  for (const e of elements) {
    const t = e.tags ?? {};
    const isStreet = e.type === "way" && t.highway && t.name && e.geometry && e.nodes && t.area !== "yes" &&
      new RegExp(`^(${STREETS})$`).test(t.highway);
    if (isStreet) {
      streets.push(e);
      continue;
    }
    if (e.type === "way" && t.waterway && t.name && e.geometry) {
      waters.push(e);
      continue;
    }
    // Flächen kommen nur aus der Abfrage mit Geometrie, Orte nur mit Mittelpunkt.
    if (e.geometry || e.members) {
      areas.push(e);
      continue;
    }
    const p = point(e);
    if (!p) continue;
    const h = grid.keyAt(p);
    if (!cellSet.has(h)) continue;
    if (countsForLocation(t)) poiCount.set(h, (poiCount.get(h) ?? 0) + 1);
    const cat = category(t);
    if (cat) {
      const list = places.get(h) ?? [];
      list.push({ cat, name: t.name, d: distance(p, centers.get(h)!) });
      places.set(h, list);
    }
  }

  // Straßenlängen je Kachel: Abschnitte in Stücke von höchstens 10 m teilen.
  for (const s of streets) {
    const name = s.tags!.name.trim();
    const g = s.geometry!;
    for (let i = 0; i < g.length; i++) {
      const id = s.nodes![i];
      const set = nodeNames.get(id) ?? new Set<string>();
      set.add(name);
      nodeNames.set(id, set);
      nodeCell.set(id, grid.keyAt(g[i]));
      if (i === 0) continue;
      const a = g[i - 1], b = g[i];
      const len = distance(a, b);
      const steps = Math.max(1, Math.ceil(len / 10));
      for (let k = 0; k < steps; k++) {
        const f = (k + 0.5) / steps;
        const h = grid.keyAt({ lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f });
        if (!cellSet.has(h)) continue;
        const m = streetLen.get(h) ?? new Map<string, number>();
        m.set(name, (m.get(name) ?? 0) + len / steps);
        streetLen.set(h, m);
      }
    }
  }

  // Kreuzungen: Knoten, an denen Straßen mit verschiedenen Namen zusammenkommen.
  const crossings = new Map<string, [string, string][]>();
  for (const [id, names] of nodeNames) {
    if (names.size < 2) continue;
    const h = nodeCell.get(id)!;
    if (!cellSet.has(h)) continue;
    const arr = [...names];
    const list = crossings.get(h) ?? [];
    for (let i = 0; i < arr.length; i++) for (let j = i + 1; j < arr.length; j++) list.push([arr[i], arr[j]]);
    crossings.set(h, list);
  }

  // Gewässer je Kachel, als Name „Am …“, wenn keine Straße durch die Kachel führt.
  const waterIn = new Map<string, string>();
  for (const w of waters) {
    for (const q of w.geometry!) {
      const h = grid.keyAt(q);
      if (cellSet.has(h) && !waterIn.has(h)) waterIn.set(h, w.tags!.name.trim());
    }
  }

  const nearestStreet = (p: LatLon): string | undefined => {
    let best: string | undefined;
    let bestD = 400;
    for (const s of streets) {
      for (const q of s.geometry!) {
        const d = distance(p, q);
        if (d < bestD) {
          bestD = d;
          best = s.tags!.name.trim();
        }
      }
    }
    return best;
  };

  const out: TileOut[] = [];
  for (const h of all) {
    const p = centers.get(h)!;
    const lens = streetLen.get(h);
    const longest = lens ? [...lens.entries()].sort((a, b) => b[1] - a[1])[0] : undefined;
    const meters = lens ? [...lens.values()].reduce((s, x) => s + x, 0) : 0;

    let name: string | null = null;
    const pl = (places.get(h) ?? []).sort((a, b) =>
      PRIORITY.indexOf(a.cat) - PRIORITY.indexOf(b.cat) || Number(!a.name) - Number(!b.name) || a.d - b.d
    );
    for (const x of pl) {
      name = placeName(x.cat, x.name, longest?.[0]);
      if (name) break;
    }
    if (!name) {
      const cr = crossings.get(h);
      if (cr && cr.length && lens) {
        const best = cr.sort((a, b) => ((lens.get(b[0]) ?? 0) + (lens.get(b[1]) ?? 0)) - ((lens.get(a[0]) ?? 0) + (lens.get(a[1]) ?? 0)))[0];
        name = corner(best[0], best[1]);
      }
    }
    if (!name && longest) name = longest[0];
    if (!name && waterIn.has(h)) name = `Am ${waterIn.get(h)}`;
    if (!name) {
      const near = nearestStreet(p);
      name = near ? `Kachel bei ${near}` : "Kachel ohne Straße";
    }

    const insideCircle = inner.has(h);
    const playable = insideCircle && (mode === "all" || isBuilt(p, areas, meters));
    out.push({ tile_key: h, lat: p.lat, lon: p.lon, name: name.slice(0, 80), playable, poi_count: poiCount.get(h) ?? 0 });
  }
  disambiguate(out.filter((t) => t.playable), center);
  return out;
}

const SECTORS = ["Nord", "Nordost", "Ost", "Südost", "Süd", "Südwest", "West", "Nordwest"];

/** Gleiche Namen bekommen die Himmelsrichtung vom Mittelpunkt der Challenge, bei Bedarf den Abstand. */
function disambiguate(tiles: TileOut[], center: LatLon) {
  const groups = new Map<string, TileOut[]>();
  for (const t of tiles) groups.set(t.name, [...(groups.get(t.name) ?? []), t]);
  for (const [name, list] of groups) {
    if (list.length < 2) continue;
    for (const t of list) {
      if (distance(center, t) < 100) {
        t.name = `${name} · Mitte`;
        continue;
      }
      const y = Math.sin(rad(t.lon - center.lon)) * Math.cos(rad(t.lat));
      const x = Math.cos(rad(center.lat)) * Math.sin(rad(t.lat)) -
        Math.sin(rad(center.lat)) * Math.cos(rad(t.lat)) * Math.cos(rad(t.lon - center.lon));
      const bearing = (deg(Math.atan2(y, x)) + 360) % 360;
      t.name = `${name} · ${SECTORS[Math.round(bearing / 45) % 8]}`;
    }
  }
  // Liegen zwei gleichnamige Kacheln in derselben Richtung, entscheidet der Abstand.
  const again = new Map<string, TileOut[]>();
  for (const t of tiles) again.set(t.name, [...(again.get(t.name) ?? []), t]);
  for (const [name, list] of again) {
    if (list.length < 2) continue;
    for (const t of list) t.name = `${name}, ${Math.round(distance(center, t) / 10) * 10} m`;
  }
  const seen = new Map<string, number>();
  for (const t of tiles) {
    const n = (seen.get(t.name) ?? 0) + 1;
    seen.set(t.name, n);
    if (n > 1) t.name = `${t.name} (${n})`;
  }
}

/** Umrisse der spielbaren Kacheln für die Karte. */
export function tilesGeoJson(tiles: TileOut[], grid: HexGrid): string {
  return JSON.stringify({
    type: "FeatureCollection",
    features: tiles.filter((t) => t.playable).map((t) => ({
      type: "Feature",
      properties: { tile_key: t.tile_key },
      geometry: { type: "Polygon", coordinates: [grid.outline(parseKey(t.tile_key))] },
    })),
  });
}
