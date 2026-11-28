// Grundkarte der Telefon-Vorschau auf der Landingpage: der Stadtkern von Werne rund um den Marktplatz, aus
// OpenStreetMap. Liest einen Auszug von Protomaps (dev.pmtiles, siehe static/karte/README.md), rechnet in die
// Karteneinheiten der Vorschau um (grid.ts, eine Kachel mit 75 m Kante wie im Spiel) und schreibt:
//
//   static/demo/werne-{hell,dunkel}.svg        Grund, Grün, Wasser, Gebäude (unter den Kacheln)
//   static/demo/werne-{hell,dunkel}-oben.svg   Straßen und Namen (über den Kacheln, wie in der App)
//   src/lib/demo/werne.json                    je Kachel Name und Lagefaktor, Kacheln im Wasser fehlen
//
// Beim Besuch wird nichts davon neu gerechnet oder von außen geladen. Neu erzeugen (Node 23 oder neuer):
//
//   node scripts/demo-karte.ts <pfad/zu/dev.pmtiles>
//
// Kartendaten © OpenStreetMap-Mitwirkende (ODbL).

import { mkdir, open, writeFile } from "node:fs/promises";
import { VectorTile } from "@mapbox/vector-tile";
import Pbf from "pbf";
import { PMTiles } from "pmtiles";
import { COLS, MAP_BOX, ROWS, UNIT_M, cellCenter, hexAt } from "../src/lib/demo/grid.ts";

type P = [number, number];
type Feature = { layer: string; kind: string; detail: string; name: string; type: number; parts: P[][] };

const file = process.argv[2];
if (!file) throw new Error("Pfad zu dev.pmtiles fehlt");

// Marktplatz Werne liegt in der Mitte der Startkachel S (Spalte 5, Zeile 9).
const LAT0 = 51.66273, LON0 = 7.63553;
const [SX, SY] = cellCenter(5, 9);
const phi = (LAT0 * Math.PI) / 180;
const M_LAT = 111132.954 - 559.822 * Math.cos(2 * phi) + 1.175 * Math.cos(4 * phi);
const M_LON = 111412.84 * Math.cos(phi) - 93.5 * Math.cos(3 * phi);
const toWorld = (lon: number, lat: number): P => [SX + ((lon - LON0) * M_LON) / UNIT_M, SY - ((lat - LAT0) * M_LAT) / UNIT_M];
const toGeo = (x: number, y: number): P => [LON0 + ((x - SX) * UNIT_M) / M_LON, LAT0 - ((y - SY) * UNIT_M) / M_LAT];

// Kacheln des Auszugs (Web-Mercator, Zoom 15) über dem Ausschnitt.
const Z = 15, N = 2 ** Z;
const mx = (lon: number) => ((lon + 180) / 360) * N;
const my = (lat: number) => ((1 - Math.log(Math.tan((lat * Math.PI) / 180) + 1 / Math.cos((lat * Math.PI) / 180)) / Math.PI) / 2) * N;
const lonOf = (x: number) => (x / N) * 360 - 180;
const latOf = (y: number) => (180 / Math.PI) * Math.atan(Math.sinh(Math.PI - (2 * Math.PI * y) / N));

const fh = await open(file);
const pm = new PMTiles({
  getKey: () => file,
  getBytes: async (offset: number, length: number) => {
    const b = Buffer.alloc(length);
    await fh.read(b, 0, length, offset);
    return { data: b.buffer.slice(b.byteOffset, b.byteOffset + length) as ArrayBuffer };
  },
});

const [lonW, latN] = toGeo(MAP_BOX.x, MAP_BOX.y);
const [lonE, latS] = toGeo(MAP_BOX.x + MAP_BOX.w, MAP_BOX.y + MAP_BOX.h);
const features: Feature[] = [];
for (let tx = Math.floor(mx(lonW)); tx <= Math.floor(mx(lonE)); tx++) {
  for (let ty = Math.floor(my(latN)); ty <= Math.floor(my(latS)); ty++) {
    const tile = await pm.getZxy(Z, tx, ty);
    if (!tile) continue;
    const vt = new VectorTile(new Pbf(new Uint8Array(tile.data)));
    for (const [layer, l] of Object.entries(vt.layers)) {
      for (let i = 0; i < l.length; i++) {
        const f = l.feature(i);
        const p = f.properties;
        const parts = f.loadGeometry().map((ring) => ring.map((q) => toWorld(lonOf(tx + q.x / l.extent), latOf(ty + q.y / l.extent))));
        features.push({ layer, kind: String(p.kind ?? ""), detail: String(p.kind_detail ?? ""), name: String(p.name ?? ""), type: f.type, parts });
      }
    }
  }
}
await fh.close();

// ---------- Geometrie ----------

const inBox = (parts: P[][], m = 0) =>
  parts.some((pts) => pts.some(([x, y]) => x > MAP_BOX.x - m && x < MAP_BOX.x + MAP_BOX.w + m && y > MAP_BOX.y - m && y < MAP_BOX.y + MAP_BOX.h + m));

function simplify(pts: P[], tol: number): P[] {
  if (pts.length <= 2) return pts;
  const keep = new Uint8Array(pts.length);
  const last = pts.length - 1, mid = last >> 1;
  keep[0] = keep[mid] = keep[last] = 1;
  // Ringe enden am Anfangspunkt; mit einem Anker in der Mitte gibt es immer eine echte Sehne.
  const stack: [number, number][] = [[0, mid], [mid, last]];
  while (stack.length) {
    const [a, b] = stack.pop()!;
    const [ax, ay] = pts[a], [bx, by] = pts[b];
    const dx = bx - ax, dy = by - ay, len = Math.hypot(dx, dy) || 1;
    let best = -1, bestD = tol;
    for (let i = a + 1; i < b; i++) {
      const d = Math.abs(dy * pts[i][0] - dx * pts[i][1] + bx * ay - by * ax) / len;
      if (d > bestD) { bestD = d; best = i; }
    }
    if (best > 0) { keep[best] = 1; stack.push([a, best], [best, b]); }
  }
  return pts.filter((_, i) => keep[i]);
}

const area = (pts: P[]) => {
  let s = 0;
  for (let i = 0, j = pts.length - 1; i < pts.length; j = i++) s += (pts[j][0] - pts[i][0]) * (pts[j][1] + pts[i][1]);
  return s / 2;
};

/** Pfad mit relativen ganzzahligen Schritten, kompakt für viele Linien in einem einzigen <path>. */
function pathD(lines: P[][], closed: boolean) {
  let d = "";
  for (const pts of lines) {
    if (pts.length < 2) continue;
    let px = Math.round(pts[0][0]), py = Math.round(pts[0][1]);
    let seg = "";
    for (let i = 1; i < pts.length; i++) {
      const x = Math.round(pts[i][0]), y = Math.round(pts[i][1]);
      const dx = x - px, dy = y - py;
      if (!dx && !dy) continue;
      seg += (dx < 0 ? "" : " ") + dx + (dy < 0 ? "" : " ") + dy;
      px = x; py = y;
    }
    if (!seg) continue;
    d += "M" + Math.round(pts[0][0]) + " " + Math.round(pts[0][1]) + "l" + seg.trimStart() + (closed ? "z" : "");
  }
  return d;
}

function inRing(ring: P[], x: number, y: number) {
  let c = false;
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const [xi, yi] = ring[i], [xj, yj] = ring[j];
    if (yi > y !== yj > y && x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) c = !c;
  }
  return c;
}
const inFeature = (f: Feature, x: number, y: number) => f.parts.reduce((c, ring) => (inRing(ring, x, y) ? !c : c), false);

function distLine(pts: P[], x: number, y: number) {
  let d = Infinity;
  for (let i = 1; i < pts.length; i++) {
    const [ax, ay] = pts[i - 1], [bx, by] = pts[i];
    const dx = bx - ax, dy = by - ay;
    const t = Math.max(0, Math.min(1, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy || 1)));
    d = Math.min(d, Math.hypot(x - ax - t * dx, y - ay - t * dy));
  }
  return d;
}

// ---------- Ebenen ----------

const GREEN = new Set(["park", "forest", "wood", "grass", "meadow", "cemetery", "recreation_ground", "playground", "garden", "allotments", "village_green", "nature_reserve", "golf_course", "pitch", "scrub", "heath", "grave_yard"]);
const WATER_AREA = new Set(["water", "lake", "river", "basin", "reservoir", "canal", "dock", "ocean", "riverbank"]);
const ROAD_W: Record<string, number> = { highway: 4.6, major_road: 3.6, medium_road: 3.0, minor_road: 2.2, other: 1.8, path: 0.9 };

const polys = (pred: (f: Feature) => boolean, tol: number, minArea = 0) =>
  features.filter((f) => f.type === 3 && pred(f) && inBox(f.parts))
    .flatMap((f) => f.parts.map((r) => simplify(r, tol)).filter((r) => r.length > 2 && Math.abs(area(r)) >= minArea));
const lines = (pred: (f: Feature) => boolean, tol: number) =>
  features.filter((f) => f.type === 2 && pred(f) && inBox(f.parts, 20)).flatMap((f) => f.parts.map((r) => simplify(r, tol)));

const green = pathD(polys((f) => f.layer === "landuse" && GREEN.has(f.kind), 0.6, 4), true);
const waterArea = pathD(polys((f) => f.layer === "water" && WATER_AREA.has(f.kind), 0.5), true);
const waterLines = (kinds: string[]) => pathD(lines((f) => f.layer === "water" && kinds.includes(f.kind), 0.5), false);
const buildings = pathD(polys((f) => f.layer === "buildings" && f.kind === "building", 1.0, 14), true);
// Gehwege, Querungen und Treppen zeichnet die Vorschau nicht, sie wären auf dem Handy nur Rauschen.
const SKIP_PATH = new Set(["sidewalk", "crossing", "steps", "corridor", "platform"]);
const roadsOf = (kind: string) => pathD(lines((f) => f.layer === "roads" && f.kind === kind && !SKIP_PATH.has(f.detail), 0.6), false);
const roads = Object.fromEntries(Object.keys(ROAD_W).map((k) => [k, roadsOf(k)]));
const rail = pathD(lines((f) => f.layer === "roads" && f.kind === "rail", 0.5), false);

// ---------- Straßennamen ----------

type Label = { name: string; x: number; y: number; a: number; major: boolean };
const named = features.filter((f) => f.layer === "roads" && f.type === 2 && f.name && f.kind in ROAD_W && f.kind !== "highway");
const RANK: Record<string, number> = { major_road: 0, medium_road: 1, minor_road: 2, other: 3, path: 4 };
const FONT = 5.5;

function placeLabel(pts: P[], text: string, size: number) {
  const len = text.length * size * 0.56 + 6;
  const segs: number[] = [0];
  for (let i = 1; i < pts.length; i++) segs.push(segs[i - 1] + Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]));
  const total = segs[segs.length - 1];
  if (total < len) return null;
  const at = (s: number): P => {
    let i = 1;
    while (i < segs.length - 1 && segs[i] < s) i++;
    const t = (s - segs[i - 1]) / (segs[i] - segs[i - 1] || 1);
    return [pts[i - 1][0] + t * (pts[i][0] - pts[i - 1][0]), pts[i - 1][1] + t * (pts[i][1] - pts[i - 1][1])];
  };
  const a = at(total / 2 - len / 2), b = at(total / 2 + len / 2);
  // Nur gerade Stücke: kein Punkt dazwischen weiter als 1,5 Einheiten von der Sehne.
  const dev = pts.filter((_, i) => segs[i] > total / 2 - len / 2 && segs[i] < total / 2 + len / 2).map((p) => distLine([a, b], p[0], p[1]));
  if (Math.max(0, ...dev) > 1.5) return null;
  let ang = (Math.atan2(b[1] - a[1], b[0] - a[0]) * 180) / Math.PI;
  if (ang > 90) ang -= 180;
  if (ang < -90) ang += 180;
  return { x: (a[0] + b[0]) / 2, y: (a[1] + b[1]) / 2, a: ang };
}

const labels: Label[] = [];
const byName = new Map<string, Feature[]>();
for (const f of named) byName.set(f.name, [...(byName.get(f.name) ?? []), f]);
const order = [...byName].sort((a, b) => Math.min(...a[1].map((f) => RANK[f.kind])) - Math.min(...b[1].map((f) => RANK[f.kind])));
const AREA = { x0: -90, y0: -150, x1: 680, y1: 770 };
for (const [name, fs] of order) {
  const major = fs.some((f) => f.kind === "major_road");
  const cands = fs.flatMap((f) => f.parts).map((pts) => simplify(pts, 0.8)).sort((a, b) => b.length - a.length);
  let placed = 0;
  for (const pts of cands) {
    if (placed >= 2) break;
    const l = placeLabel(pts, name, FONT);
    if (!l || l.x < AREA.x0 || l.x > AREA.x1 || l.y < AREA.y0 || l.y > AREA.y1) continue;
    if (labels.some((o) => Math.hypot(o.x - l.x, o.y - l.y) < (o.name === name ? 220 : 34))) continue;
    labels.push({ name, ...l, major });
    placed++;
  }
}

// ---------- Kacheln: Name, Lagefaktor, Wasser ----------

const waterFeatures = features.filter((f) => f.layer === "water" && f.type === 3 && WATER_AREA.has(f.kind));
const greenNamed = features.filter((f) => f.layer === "landuse" && f.type === 3 && f.name && GREEN.has(f.kind));
const majors = features.filter((f) => f.layer === "roads" && f.type === 2 && f.kind === "major_road").flatMap((f) => f.parts);
const pois = features.filter((f) => f.layer === "pois" && f.type === 1);
const names: string[] = [];
const nameIdx = (n: string) => { let i = names.indexOf(n); if (i < 0) { i = names.length; names.push(n); } return i; };
const special = new Map<string, { name: string; factor: number }>();
for (const p of pois) {
  const [x, y] = p.parts[0][0];
  const h = hexAt(x, y), key = h.col + "," + h.row;
  if (p.kind === "pedestrian" && p.name === "Marktplatz") special.set(key, { name: "Marktplatz", factor: 2 });
  else if (p.kind === "bus_station" && p.name && !special.has(key)) special.set(key, { name: "Haltestelle " + p.name, factor: 2 });
}
const cells: [number, number, number, number][] = [];
for (let row = 0; row < ROWS; row++) {
  for (let col = 0; col < COLS; col++) {
    const [x, y] = cellCenter(col, row);
    if (waterFeatures.some((f) => inFeature(f, x, y))) continue;
    const sp = special.get(col + "," + row);
    const factor = sp ? sp.factor : majors.some((pts) => distLine(pts, x, y) < 14) ? 1.5 : 1;
    let name = sp?.name ?? "";
    if (!name) {
      const near = new Map<string, number>();
      for (const f of named) for (const pts of f.parts) near.set(f.name, Math.min(near.get(f.name) ?? Infinity, distLine(pts, x, y)));
      const d = [...near].sort((a, b) => a[1] - b[1]);
      const park = greenNamed.find((f) => inFeature(f, x, y));
      if (park && (!d.length || d[0][1] > 8)) name = park.name;
      else if (d.length > 1 && d[0][1] < 15 && d[1][1] < 22) {
        const [a, b] = [d[0][0], d[1][0]].sort();
        name = a.endsWith("straße") && b.endsWith("straße") ? "Ecke " + a.slice(0, -6) + "-/" + b : "Ecke " + a + "/" + b;
      } else if (d.length) name = d[0][1] < 15 ? d[0][0] : "Kachel bei " + d[0][0];
      else name = "Kachel in Werne";
    }
    cells.push([col, row, nameIdx(name), factor]);
  }
}

// ---------- Schreiben ----------

const C = {
  hell: { bg: "#F2F2EE", green: "#DDE7D6", water: "#BCCBD4", building: "#E3E2DB", casing: "#D3D2CB", road: "#FFFFFF", roadOp: 1, rail: "#C7C6BF", label: "#6B6A66", halo: "rgba(255,255,255,.85)" },
  dunkel: { bg: "#16151F", green: "#172320", water: "#1B2436", building: "#1F1E2B", casing: "", road: "#FFFFFF", roadOp: 0.16, rail: "#FFFFFF", label: "rgba(255,255,255,.92)", halo: "rgba(0,0,0,.6)" },
};
const head = (extra = "") =>
  '<svg xmlns="http://www.w3.org/2000/svg" viewBox="' + [MAP_BOX.x, MAP_BOX.y, MAP_BOX.w, MAP_BOX.h].join(" ") + '"' + extra + ">\n" +
  "<!-- Werne, Stadtkern. Kartendaten © OpenStreetMap-Mitwirkende (ODbL), erzeugt mit web/scripts/demo-karte.ts -->\n";
const roadOrder = ["path", "other", "minor_road", "medium_road", "major_road", "highway"];

function base(c: (typeof C)["hell"]) {
  return head() +
    '<rect x="' + MAP_BOX.x + '" y="' + MAP_BOX.y + '" width="' + MAP_BOX.w + '" height="' + MAP_BOX.h + '" fill="' + c.bg + '"/>\n' +
    '<path fill="' + c.green + '" d="' + green + '"/>\n' +
    '<path fill="' + c.water + '" d="' + waterArea + '"/>\n' +
    '<g fill="none" stroke="' + c.water + '" stroke-linecap="round" stroke-linejoin="round">' +
    '<path stroke-width="6" d="' + waterLines(["river", "canal"]) + '"/><path stroke-width="1.4" d="' + waterLines(["stream"]) + '"/>' +
    '<path stroke-width=".8" d="' + waterLines(["ditch", "drain"]) + '"/></g>\n' +
    '<path fill="' + c.building + '" d="' + buildings + '"/>\n</svg>\n';
}

function top(c: (typeof C)["hell"], dark: boolean) {
  let s = head(' font-family="Inter, Helvetica Neue, Arial, sans-serif"');
  const kinds = roadOrder.filter((k) => roads[k] && (dark || k !== "path"));
  // Jede Straßenklasse steht einmal in <defs>, Rand und Füllung zeichnen sie per <use> mit eigener Breite.
  s += "<defs>" + kinds.map((k) => '<path id="' + k + '" d="' + roads[k] + '"/>').join("") + "</defs>\n";
  s += '<g fill="none" stroke-linecap="round" stroke-linejoin="round">';
  if (rail.length) s += '<path stroke="' + c.rail + '" stroke-width="1" stroke-dasharray="3 3" opacity="' + (dark ? 0.25 : 1) + '" d="' + rail + '"/>';
  if (!dark) for (const k of kinds) s += '<use href="#' + k + '" stroke="' + c.casing + '" stroke-width="' + (ROAD_W[k] + 1.1) + '"/>';
  s += '<g stroke="' + c.road + '"' + (c.roadOp < 1 ? ' opacity="' + c.roadOp + '"' : "") + ">";
  for (const k of kinds) s += '<use href="#' + k + '" stroke-width="' + ROAD_W[k] + '"/>';
  s += "</g></g>\n";
  const size = dark ? FONT : 11;
  const shown = dark ? labels : labels.filter((l) => l.major);
  s += '<g font-size="' + size + '" font-weight="500" text-anchor="middle" fill="' + c.label + '" stroke="' + c.halo + '" stroke-width="' + (dark ? 1.2 : 2) + '" paint-order="stroke" stroke-linejoin="round">';
  for (const l of shown) {
    s += '<text transform="translate(' + l.x.toFixed(1) + " " + l.y.toFixed(1) + ") rotate(" + l.a.toFixed(1) + ')" dy=".35em">' + l.name.replace(/&/g, "&amp;") + "</text>";
  }
  return s + "</g>\n</svg>\n";
}

await mkdir("static/demo", { recursive: true });
const out: [string, string][] = [
  ["static/demo/werne-hell.svg", base(C.hell)],
  ["static/demo/werne-hell-oben.svg", top(C.hell, false)],
  ["static/demo/werne-dunkel.svg", base(C.dunkel)],
  ["static/demo/werne-dunkel-oben.svg", top(C.dunkel, true)],
  ["src/lib/demo/werne.json", JSON.stringify({ names, cells }) + "\n"],
];
for (const [path, text] of out) {
  await writeFile(path, text);
  console.log(path, (text.length / 1024).toFixed(1) + " KB");
}
console.log(cells.length + " Kacheln, " + labels.length + " Straßennamen");
