// Prüft das Sechseckraster: gleiche Kanten, Winkel 120°, Zuordnung = nächster Mittelpunkt.
//   deno test supabase/functions/_shared/grid_test.ts
// Der Mittelpunkt ist erfunden, keine echte Spur.

import { cellKey, globalGrid, gridForTiles, HexGrid, parseKey } from "./grid.ts";

const CENTER = { lat: 51.2, lon: 8.3 };
const EDGE = 75;

// Entfernung auf der Kugel (Haversine), unabhängig vom Raster gerechnet.
function ground(a: { lat: number; lon: number }, b: { lat: number; lon: number }): number {
  const rad = (d: number) => (d * Math.PI) / 180;
  const h = Math.sin(rad(b.lat - a.lat) / 2) ** 2 +
    Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(rad(b.lon - a.lon) / 2) ** 2;
  return 2 * 6371008.8 * Math.asin(Math.sqrt(h));
}

Deno.test("Mittelpunkt liegt genau in Kachel 0,0", () => {
  const grid = new HexGrid(CENTER, EDGE);
  assertEquals(grid.keyAt(CENTER), "0,0");
  const c = grid.cellCenter({ q: 0, r: 0 });
  assertClose(c.lat, CENTER.lat, 1e-9); // 1e-9° sind etwa 0,1 mm
  assertClose(c.lon, CENTER.lon, 1e-9);
});

Deno.test("Hin und zurück stimmt auf Millimeter", () => {
  const grid = new HexGrid(CENTER, EDGE);
  for (const [x, y] of [[0, 0], [1500, -2300], [-4900, 4900], [3000, 3000]]) {
    const p = grid.toLatLon(x, y);
    const [x2, y2] = grid.toXY(p);
    assertClose(x2, x, 1e-3);
    assertClose(y2, y, 1e-3);
  }
});

Deno.test("Alle Kanten gleich lang, alle Winkel 120° (Ebene exakt, Boden auf 0,5 %)", () => {
  const grid = new HexGrid(CENTER, EDGE);
  const { all } = grid.cellsWithin(3000);
  let groundMin = Infinity;
  let groundMax = 0;
  for (const c of all) {
    const xy = grid.cornersXY(c);
    for (let i = 0; i < 6; i++) {
      const a = xy[i], b = xy[(i + 1) % 6], z = xy[(i + 2) % 6];
      assertClose(Math.hypot(b[0] - a[0], b[1] - a[1]), EDGE, 1e-9);
      const v1 = [a[0] - b[0], a[1] - b[1]], v2 = [z[0] - b[0], z[1] - b[1]];
      const angle = (Math.acos((v1[0] * v2[0] + v1[1] * v2[1]) / (EDGE * EDGE)) * 180) / Math.PI;
      assertClose(angle, 120, 1e-6);
    }
    const ring = grid.outline(c).slice(0, 6).map(([lon, lat]) => ({ lat, lon }));
    for (let i = 0; i < 6; i++) {
      const d = ground(ring[i], ring[(i + 1) % 6]);
      groundMin = Math.min(groundMin, d);
      groundMax = Math.max(groundMax, d);
    }
  }
  if (groundMin < EDGE * 0.995 || groundMax > EDGE * 1.005) {
    throw new Error(`Kanten auf dem Boden ${groundMin.toFixed(2)} bis ${groundMax.toFixed(2)} m`);
  }
});

Deno.test("Nachbarn teilen Ecken, Mittelpunkte liegen √3 · Kante auseinander", () => {
  const grid = new HexGrid(CENTER, EDGE);
  const c = { q: 4, r: -7 };
  const [cx, cy] = grid.cellXY(c);
  const corners = grid.cornersXY(c);
  for (const n of grid.neighbors(c)) {
    const [nx, ny] = grid.cellXY(n);
    assertClose(Math.hypot(nx - cx, ny - cy), Math.sqrt(3) * EDGE, 1e-9);
    const shared = grid.cornersXY(n).filter(([x, y]) => corners.some(([u, v]) => Math.hypot(x - u, y - v) < 1e-6));
    assertEquals(shared.length, 2);
  }
});

Deno.test("Ein Punkt gehört zu der Kachel mit dem nächsten Mittelpunkt", () => {
  const grid = new HexGrid(CENTER, EDGE);
  const { all } = grid.cellsWithin(700);
  const centers = all.map((c) => ({ key: cellKey(c), xy: grid.cellXY(c) }));
  let seed = 12345;
  const rnd = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
  for (let i = 0; i < 2000; i++) {
    const x = (rnd() - 0.5) * 1000, y = (rnd() - 0.5) * 1000;
    let best = "", bestD = Infinity;
    for (const c of centers) {
      const d = Math.hypot(c.xy[0] - x, c.xy[1] - y);
      if (d < bestD) [best, bestD] = [c.key, d];
    }
    assertEquals(cellKey(grid.cellAtXY(x, y)), best);
    assertEquals(grid.keyAt(grid.toLatLon(x, y)), best);
  }
});

Deno.test("Kacheln im Kreis: Mittelpunkte höchstens Radius entfernt, dazu ein Ring", () => {
  const grid = new HexGrid(CENTER, EDGE);
  const { inner, all } = grid.cellsWithin(500);
  const keys = new Set(all.map(cellKey));
  assertEquals(keys.size, all.length);
  for (const c of inner) {
    const [x, y] = grid.cellXY(c);
    if (Math.hypot(x, y) > 500) throw new Error("außerhalb");
    for (const n of grid.neighbors(c)) if (!keys.has(cellKey(n))) throw new Error("Nachbar fehlt");
  }
  // Fläche des Kreises geteilt durch Fläche eines Sechsecks ≈ Zahl der Kacheln.
  const expected = (Math.PI * 500 ** 2) / ((3 * Math.sqrt(3) / 2) * EDGE ** 2);
  if (Math.abs(inner.length - expected) > expected * 0.1) throw new Error(`${inner.length} statt etwa ${expected}`);
});

Deno.test("Schlüssel: Text q,r, ohne −0", () => {
  const grid = new HexGrid(CENTER, EDGE);
  assertEquals(cellKey({ q: -3, r: 5 }), "-3,5");
  assertEquals(parseKey("-3,5"), { q: -3, r: 5 });
  assertEquals(grid.keyAt(grid.toLatLon(-1, -1)), "0,0");
  let bad = false;
  try {
    parseKey("0,0;drop");
  } catch {
    bad = true;
  }
  assertEquals(bad, true);
});

function assertEquals(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`erwartet ${JSON.stringify(expected)}, bekommen ${JSON.stringify(actual)}`);
  }
}

function assertClose(actual: number, expected: number, tol: number) {
  if (!(Math.abs(actual - expected) <= tol)) throw new Error(`erwartet ${expected} ± ${tol}, bekommen ${actual}`);
}

// Globales Raster: Ecken in einigen Orten am Rand und in der Mitte Deutschlands (Rathausplätze,
// keine Spuren). Kanten auf dem Boden 74,90 bis 75,00 m, innerhalb einer Stadt gleich lang.
const PLACES = [
  { name: "Werne", lat: 51.664, lon: 7.634 },
  { name: "Aachen", lat: 50.776, lon: 6.084 },
  { name: "Görlitz", lat: 51.153, lon: 14.987 },
  { name: "Flensburg", lat: 54.784, lon: 9.436 },
  { name: "Lörrach", lat: 47.615, lon: 7.661 },
];

// Kurze Entfernung auf dem Ellipsoid (WGS 84) über die Krümmungsradien, für 75 m auf weit unter
// 1 mm genau. Haversine rechnet auf der Kugel und liegt in Deutschland je nach Richtung bis 0,3 % daneben.
function ellipsoid(a: { lat: number; lon: number }, b: { lat: number; lon: number }): number {
  const rad = (d: number) => (d * Math.PI) / 180;
  const e2 = 0.00669437999014;
  const phi = rad((a.lat + b.lat) / 2);
  const w = 1 - e2 * Math.sin(phi) ** 2;
  const m = (6378137 * (1 - e2)) / w ** 1.5;
  const n = 6378137 / Math.sqrt(w);
  return Math.hypot(rad(b.lat - a.lat) * m, rad(b.lon - a.lon) * n * Math.cos(phi));
}

Deno.test("Globales Raster: Kanten 74,90 bis 75,00 m in ganz Deutschland, in einer Stadt gleich", () => {
  const grid = globalGrid();
  for (const p of PLACES) {
    const { all } = grid.cellsAround(p, 2000);
    let min = Infinity, max = 0;
    for (const c of all) {
      const ring = grid.outline(c).map(([lon, lat]) => ({ lat, lon }));
      for (let i = 0; i < 6; i++) {
        const d = ellipsoid(ring[i], ring[i + 1]);
        min = Math.min(min, d);
        max = Math.max(max, d);
      }
    }
    if (min < 74.9 || max > 75.001) throw new Error(`${p.name}: Kanten ${min.toFixed(3)} bis ${max.toFixed(3)} m`);
    // Innerhalb von 2 km um den Ort ändert sich der Maßstab um weniger als 0,01 %.
    if ((max - min) / min > 0.0001) throw new Error(`${p.name}: ungleich ${min.toFixed(3)} bis ${max.toFixed(3)} m`);
  }
});

Deno.test("Globales Raster: Ort liegt in seiner Kachel, Schlüssel hin und zurück", () => {
  const grid = globalGrid();
  for (const p of PLACES) {
    const c = grid.cellAt(p);
    if (ellipsoid(grid.cellCenter(c), p) > 75.2) throw new Error(`${p.name}: Mittelpunkt zu weit`);
    assertEquals(grid.keyAt(grid.cellCenter(c)), cellKey(c));
  }
});

Deno.test("Raster erkennen: globale Kacheln und alte um den Mittelpunkt", () => {
  const g = globalGrid();
  const c = g.cellAt(PLACES[0]);
  const p = g.cellCenter(c);
  const center = PLACES[0];
  const global = gridForTiles([{ tile_key: cellKey(c), lat: p.lat, lon: p.lon }], center, 75);
  assertEquals(global.center.lat, 51);
  const local = new HexGrid(center, 75);
  const q = local.cellCenter({ q: 2, r: -1 });
  const old = gridForTiles([{ tile_key: "2,-1", lat: q.lat, lon: q.lon }], center, 75);
  assertEquals(old.center.lat, center.lat);
});
