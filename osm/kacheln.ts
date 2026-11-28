// Rechnet die Kacheln des globalen Rasters (supabase/functions/_shared/grid.ts) vorab aus einem
// Auszug von OpenStreetMap: je Kachel ihre Stufe (unten), ihren Grundnamen und die Zahl der Orte
// für den Lagefaktor. Ablauf und Aufruf in osm/README.md, gestartet von osm/aufbereiten.sh.
//
//   deno run -A osm/kacheln.ts teilen  <merkmale.geojsonseq> <ordner>   Merkmale in Blöcke teilen
//   deno run -A osm/kacheln.ts rechnen <ordner> <teil>/<teile> [--nah]  Blöcke rechnen
//
// „teilen“ liest die Ausgabe von `osmium export`, behält nur, was die Regeln brauchen, rechnet die
// Koordinaten einmal in die Ebene des Rasters um (Meter) und schreibt jedes Merkmal in die Blöcke
// von 25 × 25 km, die es samt 1 km Rand berührt. „rechnen“ geht die Blöcke eines Teils durch und
// schreibt die Kacheln, deren Mittelpunkt im Block liegt, als TSV (q, r, Stufe, Orte, Name).
//
// Name wie bisher beim Anlegen über Overpass: auffälligster benannter Ort, sonst Kreuzung, sonst
// längste Straße, sonst „Am <Gewässer>“, sonst „Kachel bei <nächste Straße bis 400 m>“, sonst
// „Kachel ohne Straße“.
//
// Stufe (welche davon spielbar ist, legt die Challenge mit der Regel `tiles` fest, tiles.ts):
// - 2 bebaut: Mittelpunkt in einer Siedlungs- oder Grünfläche oder mindestens 100 m benannte Straße
//   (wie bisher), dazu seit 28.11.2026 Kacheln mit mindestens 50 m begehbarem Weg, wenn höchstens
//   zwei Ringe weiter (etwa 260 m) eine solche bebaute Kachel liegt: Ufer, Wege in Grünanlagen und
//   am Ortsrand. Der See selbst bleibt draußen, weil dort kein Weg ist.
// - 1 begehbar: mindestens 50 m Weg (Straße, Fuß-, Rad-, Feldweg, Treppe, auch ohne Namen), weiter
//   draußen.
// - 0 sonst, und immer, wenn der Mittelpunkt in einer gesperrten Fläche (Industrie, Gleisanlage,
//   Friedhof …) oder höchstens 10 m von Autobahn oder Gleis liegt.
// Gespeichert werden Kacheln mit Stufe 1 oder 2 oder etwas Eigenem (Ort, Straße, Gewässer); mit
// --nah auch alle übrigen bis 400 m von einer Straße („Kachel bei …“). Was fehlt, hat Stufe 0 und
// heißt beim Anlegen „Kachel ohne Straße“.

import { globalGrid } from "../supabase/functions/_shared/grid.ts";
import {
  BLOCKED_LANDUSE,
  BUILT_LANDUSE,
  type Category,
  category,
  corner,
  countsForLocation,
  placeName,
  PRIORITY,
  STREETS,
} from "../supabase/functions/_shared/osm.ts";

const grid = globalGrid();
const EDGE = grid.edge;
const BLOCK = 25000; // Kantenlänge eines Blocks in m (klein genug für dichte Städte mit allen Wegen)
const MARGIN = 1000; // Rand: Straßen bis 400 m für „Kachel bei …“, dazu Spielraum
const NEAR = 400;
const BLOCK_LINE = 10;
const WALK_MIN = 50; // m Weg in der Kachel für Stufe 1 und 2
const WALK_RINGS = 2; // Abstand zur nächsten bebauten Kachel für Stufe 2

// Kurzform eines Merkmals in den Blockdateien: Rollen, Kennung, die nötigen Tags, Geometrie in
// Metern der Ebene auf 0,1 m gerundet.
const ROLE = { street: 1, water: 2, area: 4, poi: 8, blockLine: 16, walk: 32 } as const;
type XY = [number, number];
export type Rec = {
  k: number; // Rollen
  i: number; // OSM-Kennung (Ways; Nodes und Relationen ohne Bedeutung)
  t: Record<string, string>; // Tags für die Regeln
  p?: XY; // Punkt (Ort)
  l?: XY[]; // Linie (Straße, Gewässer, Autobahn, Gleis)
  n?: number[]; // Knoten der Linie (Kreuzungen)
  a?: XY[][][]; // Fläche: Polygone aus Außenring und Löchern
};

const KEEP_TAGS = ["name", "highway", "railway", "shop", "amenity", "leisure", "place", "natural", "landuse", "waterway", "area"];
const STREET_RE = new RegExp(`^(${STREETS})$`);
const WATERWAYS = ["river", "stream", "canal", "ditch", "brook"];
// Begehbar: alle Wege außer Autobahnen, Kraftfahrstraßen und gesperrten.
const NOT_WALKABLE = ["motorway", "motorway_link", "trunk", "trunk_link", "construction", "proposed", "raceway", "bus_guideway"];
const AREA_LEISURE = ["park", "playground", "pitch", "garden"];
const AREA_AMENITY = ["school", "parking"];
const POI_NATURAL = ["wood", "water", "wetland", "heath"];
const POI_PLACE = ["square", "locality", "hamlet", "neighbourhood", "quarter"];
const POI_AMENITY = ["restaurant", "cafe", "fast_food", "bar", "pub", "biergarten", "ice_cream", "school", "bbq"];

type Props = Record<string, unknown>;
type Geometry = { type: string; coordinates: unknown };

/** Welche Rollen ein Merkmal für die Regeln spielt (wie die Abfragen in osm.ts bisher). */
export function roles(p: Props, g: Geometry): number {
  const s = (k: string) => (typeof p[k] === "string" ? (p[k] as string) : undefined);
  const name = s("name")?.trim();
  const line = g.type === "LineString";
  const poly = g.type === "Polygon" || g.type === "MultiPolygon";
  const node = s("@type") === "node";
  let k = 0;
  if (line && name && STREET_RE.test(s("highway") ?? "") && s("area") !== "yes") k |= ROLE.street;
  if (line && name && WATERWAYS.includes(s("waterway") ?? "")) k |= ROLE.water;
  if (line && (s("highway") === "motorway" || s("railway") === "rail")) k |= ROLE.blockLine;
  const hw = s("highway");
  if (line && hw && !NOT_WALKABLE.includes(hw) && s("area") !== "yes" && !["private", "no"].includes(s("access") ?? "")) {
    k |= ROLE.walk;
  }
  if (poly) {
    const lu = s("landuse") ?? "";
    if (
      BUILT_LANDUSE.includes(lu) || BLOCKED_LANDUSE.includes(lu) || AREA_LEISURE.includes(s("leisure") ?? "") ||
      s("place") === "square" || AREA_AMENITY.includes(s("amenity") ?? "") || s("amenity") === "grave_yard"
    ) k |= ROLE.area;
  }
  // Orte wie bisher die Abfrage mit „out center“: Haltestellen nur als Knoten, sonst alles.
  const poi = (node && s("highway") === "bus_stop") ||
    (node && ["tram_stop", "halt", "station"].includes(s("railway") ?? "")) ||
    s("shop") !== undefined ||
    POI_AMENITY.includes(s("amenity") ?? "") ||
    ["playground", "park"].includes(s("leisure") ?? "") ||
    POI_PLACE.includes(s("place") ?? "") ||
    (name !== undefined && (POI_NATURAL.includes(s("natural") ?? "") || s("landuse") === "forest"));
  if (poi) k |= ROLE.poi;
  return k;
}

const round = (v: number) => Math.round(v * 10) / 10;
const toXY = (c: number[]): XY => {
  const [x, y] = grid.toXY({ lat: c[1], lon: c[0] });
  return [round(x), round(y)];
};

/** Mittelpunkt des Umrisses (wie Overpass „out center“). */
function boxCenter(points: XY[]): XY {
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (const [x, y] of points) {
    if (x < x0) x0 = x;
    if (x > x1) x1 = x;
    if (y < y0) y0 = y;
    if (y > y1) y1 = y;
  }
  return [round((x0 + x1) / 2), round((y0 + y1) / 2)];
}

export function toRec(f: { properties: Props; geometry: Geometry }): Rec | null {
  const p = f.properties ?? {};
  const g = f.geometry;
  if (!g) return null;
  const k = roles(p, g);
  if (!k) return null;
  const t: Record<string, string> = {};
  for (const key of KEEP_TAGS) if (typeof p[key] === "string") t[key] = p[key] as string;
  const rec: Rec = { k, i: Number(p["@id"] ?? 0), t };
  if (g.type === "Point") {
    rec.p = toXY(g.coordinates as number[]);
  } else if (g.type === "LineString") {
    rec.l = (g.coordinates as number[][]).map(toXY);
    if (k & ROLE.street) rec.n = (p["@way_nodes"] as number[] | undefined) ?? [];
    if (k & ROLE.poi) rec.p = boxCenter(rec.l);
  } else if (g.type === "Polygon" || g.type === "MultiPolygon") {
    const polys = g.type === "Polygon" ? [g.coordinates as number[][][]] : (g.coordinates as number[][][][]);
    const a = polys.map((rings) => rings.map((ring) => ring.map(toXY)));
    if (k & ROLE.area) rec.a = a;
    if (k & ROLE.poi) rec.p = boxCenter(a.flatMap((poly) => poly[0]));
  } else {
    return null;
  }
  return rec;
}

function recBox(r: Rec): [number, number, number, number] {
  const pts: XY[] = r.a ? r.a.flatMap((poly) => poly[0]) : r.l ? r.l : r.p ? [r.p] : [];
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (const [x, y] of pts) {
    if (x < x0) x0 = x;
    if (x > x1) x1 = x;
    if (y < y0) y0 = y;
    if (y > y1) y1 = y;
  }
  return [x0, y0, x1, y1];
}

// ---------------------------------------------------------------- teilen

async function split(input: string, dir: string) {
  await Deno.mkdir(dir, { recursive: true });
  for await (const e of Deno.readDir(dir)) if (e.name.endsWith(".jsonl")) await Deno.remove(`${dir}/${e.name}`);
  const buffers = new Map<string, string[]>();
  const sizes = new Map<string, number>();
  const encoder = new TextEncoder();
  const flush = async (key: string) => {
    const lines = buffers.get(key);
    if (!lines?.length) return;
    await Deno.writeFile(`${dir}/${key}.jsonl`, encoder.encode(lines.join("")), { append: true });
    buffers.set(key, []);
    sizes.set(key, 0);
  };
  const file = await Deno.open(input);
  let read = 0, kept = 0;
  const started = Date.now();
  for await (const line of file.readable.pipeThrough(new TextDecoderStream()).pipeThrough(new TextLineStream())) {
    if (!line) continue;
    read++;
    // GeoJSON-Sequenz: Datensätze können mit dem Trennzeichen RS (0x1e) beginnen.
    const json = line.charCodeAt(0) === 0x1e ? line.slice(1) : line;
    const rec = toRec(JSON.parse(json));
    if (!rec) continue;
    kept++;
    const [x0, y0, x1, y1] = recBox(rec);
    const out = JSON.stringify(rec) + "\n";
    for (let bx = Math.floor((x0 - MARGIN) / BLOCK); bx <= Math.floor((x1 + MARGIN) / BLOCK); bx++) {
      for (let by = Math.floor((y0 - MARGIN) / BLOCK); by <= Math.floor((y1 + MARGIN) / BLOCK); by++) {
        const key = `${bx}_${by}`;
        const list = buffers.get(key) ?? [];
        list.push(out);
        buffers.set(key, list);
        const size = (sizes.get(key) ?? 0) + out.length;
        sizes.set(key, size);
        if (size > 4_000_000) await flush(key);
      }
    }
    if (read % 2_000_000 === 0) console.error(`teilen: ${read} gelesen, ${kept} behalten, ${Math.round((Date.now() - started) / 1000)} s`);
  }
  for (const key of buffers.keys()) await flush(key);
  console.error(`teilen: ${read} Merkmale gelesen, ${kept} behalten, ${buffers.size} Blöcke`);
}

// Zeilenweise lesen ohne Abhängigkeit von der Standardbibliothek.
class TextLineStream extends TransformStream<string, string> {
  constructor() {
    let rest = "";
    super({
      transform(chunk, ctl) {
        const parts = (rest + chunk).split("\n");
        rest = parts.pop() ?? "";
        for (const p of parts) ctl.enqueue(p.endsWith("\r") ? p.slice(0, -1) : p);
      },
      flush(ctl) {
        if (rest) ctl.enqueue(rest);
      },
    });
  }
}

// ---------------------------------------------------------------- rechnen

const OFF = 32768;
const key = (q: number, r: number) => (q + OFF) * 65536 + (r + OFF);
const unkey = (k: number): [number, number] => [Math.floor(k / 65536) - OFF, (k % 65536) - OFF];
const SQRT3 = Math.sqrt(3);
const centerXY = (q: number, r: number): XY => [EDGE * SQRT3 * (q + r / 2), EDGE * 1.5 * r];
const cellAt = (x: number, y: number): number => {
  const c = grid.cellAtXY(x, y);
  return key(c.q, c.r);
};
const dist = (a: XY, b: XY) => Math.hypot(a[0] - b[0], a[1] - b[1]);

function inRing(p: XY, ring: XY[]): boolean {
  let inside = false;
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const a = ring[i], b = ring[j];
    if ((a[1] > p[1]) !== (b[1] > p[1]) && p[0] < ((b[0] - a[0]) * (p[1] - a[1])) / (b[1] - a[1]) + a[0]) inside = !inside;
  }
  return inside;
}

function segDist(p: XY, a: XY, b: XY): number {
  const dx = b[0] - a[0], dy = b[1] - a[1];
  const len2 = dx * dx + dy * dy;
  const t = len2 ? Math.max(0, Math.min(1, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / len2)) : 0;
  return Math.hypot(p[0] - (a[0] + t * dx), p[1] - (a[1] + t * dy));
}

type CellData = {
  poi: number;
  places: { cat: Category; name?: string; d: number }[];
  lens: Map<string, number> | null;
  meters: number;
  walk: number;
  water: string | null;
  crossings: [string, string][] | null;
  built: boolean;
  blocked: boolean;
};

/** Stufe 2 bebaut, 1 begehbar, 0 nichts davon (Kopf der Datei). */
export type Level = 0 | 1 | 2;
export type TileRow = { q: number; r: number; level: Level; poi: number; name: string; own: boolean; viaWalk: boolean };

/** Rechnet die Kacheln mit Mittelpunkt im Rechteck [x0, x1) × [y0, y1) aus den Merkmalen. */
export function computeBlock(recs: Rec[], x0: number, y0: number, x1: number, y1: number, near: boolean): TileRow[] {
  // Gerechnet wird mit einem Rand von zwei Ringen, damit Stufe 2 die Nachbarn kennt; ausgegeben
  // werden nur die Kacheln mit Mittelpunkt im Block.
  const PAD = (WALK_RINGS + 1) * SQRT3 * EDGE;
  const ex0 = x0 - PAD, ey0 = y0 - PAD, ex1 = x1 + PAD, ey1 = y1 + PAD;
  const inBlock = (k: number) => {
    const [q, r] = unkey(k);
    const [x, y] = centerXY(q, r);
    return x >= x0 && x < x1 && y >= y0 && y < y1;
  };
  const inPadded = (k: number) => {
    const [q, r] = unkey(k);
    const [x, y] = centerXY(q, r);
    return x >= ex0 && x < ex1 && y >= ey0 && y < ey1;
  };
  const cells = new Map<number, CellData>();
  const cell = (k: number): CellData => {
    let c = cells.get(k);
    if (!c) {
      c = { poi: 0, places: [], lens: null, meters: 0, walk: 0, water: null, crossings: null, built: false, blocked: false };
      cells.set(k, c);
    }
    return c;
  };
  const paddedCache = new Map<number, boolean>();
  const padded = (k: number) => {
    let v = paddedCache.get(k);
    if (v === undefined) {
      v = inPadded(k);
      paddedCache.set(k, v);
    }
    return v;
  };

  const byId = (a: Rec, b: Rec) => a.i - b.i;
  const streets = recs.filter((r) => r.k & ROLE.street).sort(byId);
  const walks = recs.filter((r) => r.k & ROLE.walk);
  const waters = recs.filter((r) => r.k & ROLE.water).sort(byId);

  // Orte: Zahl für den Lagefaktor und Kandidaten für den Namen.
  for (const r of recs) {
    if (!(r.k & ROLE.poi) || !r.p) continue;
    const k = cellAt(r.p[0], r.p[1]);
    if (!padded(k)) continue;
    const c = cell(k);
    if (countsForLocation(r.t)) c.poi++;
    const cat = category(r.t);
    if (cat) {
      const [q, rr] = unkey(k);
      c.places.push({ cat, name: r.t.name, d: dist(r.p, centerXY(q, rr)) });
    }
  }

  // Straßen: Länge je Kachel in Stücken bis 10 m, Knoten für Kreuzungen, Punkte für „Kachel bei“.
  const nodeNames = new Map<number, Set<string>>();
  const nodeCell = new Map<number, number>();
  const vertices = new Map<number, { p: XY; name: string }[]>();
  for (const s of streets) {
    const name = s.t.name.trim();
    const g = s.l!;
    for (let i = 0; i < g.length; i++) {
      const id = s.n?.[i];
      const kv = cellAt(g[i][0], g[i][1]);
      if (id !== undefined) {
        let set = nodeNames.get(id);
        if (!set) nodeNames.set(id, (set = new Set()));
        set.add(name);
        nodeCell.set(id, kv);
      }
      let vl = vertices.get(kv);
      if (!vl) vertices.set(kv, (vl = []));
      vl.push({ p: g[i], name });
      if (i === 0) continue;
      const a = g[i - 1], b = g[i];
      const len = dist(a, b);
      const steps = Math.max(1, Math.ceil(len / 10));
      for (let j = 0; j < steps; j++) {
        const f = (j + 0.5) / steps;
        const k = cellAt(a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f);
        if (!padded(k)) continue;
        const c = cell(k);
        if (!c.lens) c.lens = new Map();
        c.lens.set(name, (c.lens.get(name) ?? 0) + len / steps);
        c.meters += len / steps;
      }
    }
  }
  for (const [id, names] of nodeNames) {
    if (names.size < 2) continue;
    const k = nodeCell.get(id)!;
    if (!padded(k)) continue;
    const c = cell(k);
    const arr = [...names];
    if (!c.crossings) c.crossings = [];
    for (let i = 0; i < arr.length; i++) for (let j = i + 1; j < arr.length; j++) c.crossings.push([arr[i], arr[j]]);
  }

  // Begehbare Wege: Länge je Kachel in Stücken bis 10 m, mit und ohne Namen.
  for (const w of walks) {
    const g = w.l;
    if (!g) continue;
    for (let i = 1; i < g.length; i++) {
      const a = g[i - 1], b = g[i];
      const len = dist(a, b);
      const steps = Math.max(1, Math.ceil(len / 10));
      for (let j = 0; j < steps; j++) {
        const f = (j + 0.5) / steps;
        const k = cellAt(a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f);
        if (!padded(k)) continue;
        cell(k).walk += len / steps;
      }
    }
  }

  // Gewässer: das erste je Kachel.
  for (const w of waters) {
    for (const p of w.l!) {
      const k = cellAt(p[0], p[1]);
      if (!padded(k)) continue;
      const c = cell(k);
      if (c.water === null) c.water = w.t.name.trim();
    }
  }

  // Flächen: Mittelpunkte darin bebaut oder gesperrt.
  for (const r of recs) {
    if (!(r.k & ROLE.area) || !r.a) continue;
    const t = r.t;
    const blocked = BLOCKED_LANDUSE.includes(t.landuse ?? "") || t.amenity === "grave_yard";
    const built = BUILT_LANDUSE.includes(t.landuse ?? "") || !!t.leisure || t.place === "square" || !!t.amenity;
    if (!blocked && !built) continue;
    for (const poly of r.a) {
      const [bx0, by0, bx1, by1] = recBox({ k: 0, i: 0, t: {}, a: [poly] });
      if (bx1 < ex0 - EDGE || bx0 > ex1 + EDGE || by1 < ey0 - EDGE || by0 > ey1 + EDGE) continue;
      const range = grid.cellRange(Math.max(bx0, ex0 - EDGE), Math.max(by0, ey0 - EDGE), Math.min(bx1, ex1 + EDGE), Math.min(by1, ey1 + EDGE));
      for (let rr = range.r0; rr <= range.r1; rr++) {
        for (let q = range.q0; q <= range.q1; q++) {
          const c0 = centerXY(q, rr);
          if (c0[0] < bx0 || c0[0] > bx1 || c0[1] < by0 || c0[1] > by1) continue;
          if (c0[0] < ex0 || c0[0] >= ex1 || c0[1] < ey0 || c0[1] >= ey1) continue;
          if (!inRing(c0, poly[0]) || poly.slice(1).some((h) => inRing(c0, h))) continue;
          const c = cell(key(q, rr));
          if (blocked) c.blocked = true;
          else c.built = true;
        }
      }
    }
  }

  // Autobahn und Gleis: Mittelpunkt höchstens 10 m daneben ist gesperrt.
  for (const r of recs) {
    if (!(r.k & ROLE.blockLine) || !r.l) continue;
    const g = r.l;
    for (let i = 1; i < g.length; i++) {
      const a = g[i - 1], b = g[i];
      const steps = Math.max(1, Math.ceil(dist(a, b) / 20));
      const seen = new Set<number>();
      for (let j = 0; j <= steps; j++) {
        const f = j / steps;
        const k = cellAt(a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f);
        if (seen.has(k) || !padded(k)) continue;
        seen.add(k);
        const [q, rr] = unkey(k);
        if (segDist(centerXY(q, rr), a, b) <= BLOCK_LINE) cell(k).blocked = true;
      }
    }
  }

  // Nächste Straße bis 400 m: Punkte der Straßen je Kachel, gesucht in den Ringen darum.
  const rings = Math.ceil(NEAR / (SQRT3 * EDGE)) + 1;
  const nearestStreet = (q: number, r: number): string | undefined => {
    const p = centerXY(q, r);
    let best: string | undefined;
    let bestD = NEAR;
    for (let dq = -rings; dq <= rings; dq++) {
      for (let dr = Math.max(-rings, -dq - rings); dr <= Math.min(rings, -dq + rings); dr++) {
        const list = vertices.get(key(q + dq, r + dr));
        if (!list) continue;
        for (const v of list) {
          const d = dist(p, v.p);
          if (d < bestD) {
            bestD = d;
            best = v.name;
          }
        }
      }
    }
    return best;
  };

  if (near) {
    // Alle Kacheln im Block bis 400 m von einer Straße bekommen „Kachel bei …“.
    for (const kv of vertices.keys()) {
      const [q, r] = unkey(kv);
      for (let dq = -rings; dq <= rings; dq++) {
        for (let dr = Math.max(-rings, -dq - rings); dr <= Math.min(rings, -dq + rings); dr++) {
          const k = key(q + dq, r + dr);
          if (!cells.has(k) && inBlock(k)) cell(k);
        }
      }
    }
  }

  // Bebaut wie bisher, für den Abstand der Wege.
  const builtBase = new Set<number>();
  for (const [k, c] of cells) if (!c.blocked && (c.built || c.meters >= 100)) builtBase.add(k);
  const nearBuilt = (q: number, r: number): boolean => {
    for (let dq = -WALK_RINGS; dq <= WALK_RINGS; dq++) {
      for (let dr = Math.max(-WALK_RINGS, -dq - WALK_RINGS); dr <= Math.min(WALK_RINGS, -dq + WALK_RINGS); dr++) {
        if (builtBase.has(key(q + dq, r + dr))) return true;
      }
    }
    return false;
  };

  const out: TileRow[] = [];
  for (const [k, c] of cells) {
    if (!inBlock(k)) continue;
    const [q, r] = unkey(k);
    const lens = c.lens;
    let longest: [string, number] | undefined;
    if (lens) for (const e of lens) if (!longest || e[1] > longest[1]) longest = e;

    let name: string | null = null;
    const pl = c.places.sort((a, b) => PRIORITY.indexOf(a.cat) - PRIORITY.indexOf(b.cat) || Number(!a.name) - Number(!b.name) || a.d - b.d);
    for (const x of pl) {
      name = placeName(x.cat, x.name, longest?.[0]);
      if (name) break;
    }
    if (!name && c.crossings?.length && lens) {
      const best = c.crossings.sort((a, b) => ((lens.get(b[0]) ?? 0) + (lens.get(b[1]) ?? 0)) - ((lens.get(a[0]) ?? 0) + (lens.get(a[1]) ?? 0)))[0];
      name = corner(best[0], best[1]);
    }
    if (!name && longest) name = longest[0];
    if (!name && c.water) name = `Am ${c.water}`;
    const own = name !== null || c.poi > 0;
    const walk = !c.blocked && c.walk >= WALK_MIN;
    const viaWalk = !builtBase.has(k) && walk && nearBuilt(q, r);
    const level: Level = builtBase.has(k) || viaWalk ? 2 : walk ? 1 : 0;
    if (!name) {
      const s = nearestStreet(q, r);
      name = s ? `Kachel bei ${s}` : "Kachel ohne Straße";
    }
    // Ohne Eigenes, Stufe 0 und ohne Straße in der Nähe: nichts zu speichern.
    if (!own && level === 0 && name === "Kachel ohne Straße") continue;
    out.push({ q, r, level, poi: c.poi, name: name.slice(0, 80), own, viaWalk });
  }
  return out;
}

const tsv = (s: string) => s.replace(/\\/g, "\\\\").replace(/\t/g, "\\t").replace(/\n/g, "\\n").replace(/\r/g, "\\r");

async function compute(dir: string, part: string, near: boolean) {
  const [i, n] = part.split("/").map(Number);
  if (!(i >= 1 && i <= n)) throw new Error("Teil als i/n angeben, etwa 1/8.");
  const blocks: string[] = [];
  for await (const e of Deno.readDir(dir)) if (e.name.endsWith(".jsonl")) blocks.push(e.name.replace(".jsonl", ""));
  blocks.sort();
  const mine = blocks.filter((_, j) => j % n === i - 1);
  const out = await Deno.open(`${dir}/kacheln-${i}.tsv`, { write: true, create: true, truncate: true });
  const writer = out.writable.getWriter();
  const enc = new TextEncoder();
  const stats = { blocks: 0, rows: 0, level2: 0, viaWalk: 0, level1: 0, own: 0 };
  for (const b of mine) {
    const [bx, by] = b.split("_").map(Number);
    const text = await Deno.readTextFile(`${dir}/${b}.jsonl`);
    const recs = text.split("\n").filter(Boolean).map((l) => JSON.parse(l) as Rec);
    const rows = computeBlock(recs, bx * BLOCK, by * BLOCK, (bx + 1) * BLOCK, (by + 1) * BLOCK, near);
    const lines = rows.map((t) => `${t.q}\t${t.r}\t${t.level}\t${t.poi}\t${tsv(t.name)}\n`).join("");
    await writer.write(enc.encode(lines));
    stats.blocks++;
    stats.rows += rows.length;
    stats.level2 += rows.filter((t) => t.level === 2).length;
    stats.viaWalk += rows.filter((t) => t.viaWalk).length;
    stats.level1 += rows.filter((t) => t.level === 1).length;
    stats.own += rows.filter((t) => t.own).length;
  }
  await writer.close();
  console.log(JSON.stringify({ part, ...stats }));
}

if (import.meta.main) {
  const [cmd, a, b] = Deno.args;
  if (cmd === "teilen" && a && b) await split(a, b);
  else if (cmd === "rechnen" && a && b) await compute(a, b, Deno.args.includes("--nah"));
  else {
    console.error("Aufruf: kacheln.ts teilen <merkmale.geojsonseq> <ordner> | rechnen <ordner> <i>/<n> [--nah]");
    Deno.exit(2);
  }
}
