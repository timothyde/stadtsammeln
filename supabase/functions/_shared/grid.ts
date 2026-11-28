// Kachelraster: regelmäßige Sechsecke auf einer Ebene in transversaler Mercator-Projektion auf dem
// WGS-84-Ellipsoid (Krüger-Reihe nach Karney 2011). Die Projektion ist winkeltreu: Kanten sind auf
// dem Boden gleich lang, Innenwinkel 120°. Ein Raster im Gradnetz oder auf dem Ikosaeder wie bei H3
// verzerrt dagegen (H3 in Werne: Kanten 68 bis 75 m, Winkel 115° bis 124°).
//
// Globales Raster (seit 28.11.2026): Neue Challenges nehmen ihre Kacheln aus einem festen Raster
// für ganz Deutschland, vorab gerechnet aus einem Auszug von OpenStreetMap (osm/README.md).
// Ursprung 51° N, 10,5° O (etwa die Mitte Deutschlands), Kante 75 m auf der Ebene. Abseits des
// Mittelmeridians sind die Kanten auf dem Boden etwas kürzer, an den Grenzen im Osten und Westen
// bis etwa 0,12 % (74,91 bis 75,00 m); innerhalb einer Stadt ändert sich das um weniger als 0,01 %.
// Die Spitze zeigt nach Gitter-Nord, gegen geografisch Nord bis etwa 3,6° gedreht (in Werne etwa
// 2,3°). Der Schlüssel einer Kachel („q,r“) ist damit überall in Deutschland derselbe.
//
// Ältere Challenges (bis 28.11.2026) haben eine eigene Ebene mit dem Mittelpunkt der Challenge als
// Ursprung und Maßstab 1 dort; ihre Kacheln stehen fertig in game.tile. `gridForTiles` erkennt an
// den Kacheln, welches Raster gilt.
//
// Aufbau: Sechsecke mit der Spitze nach (Gitter-)Nord, axiale Koordinaten (q, r), Ost = +q,
// Nord = +r, das Sechseck (0, 0) liegt genau im Ursprung. Der Server ordnet Spurpunkte den
// Kacheln nach dem nächsten Mittelpunkt zu (Postgres, `send_track`). Bei diesem Raster ist das
// genau das Sechseck. Hier wird nur beim Anlegen einer Challenge gerechnet; die Apps bekommen die
// Umrisse fertig.
export const GLOBAL_ORIGIN = { lat: 51, lon: 10.5 } as const;
export const GLOBAL_EDGE = 75;

export type LatLon = { lat: number; lon: number };
export type Cell = { q: number; r: number };
type XY = [number, number];

const A = 6378137; // WGS 84, große Halbachse in m
const F = 1 / 298.257223563;
const E = Math.sqrt(F * (2 - F)); // erste Exzentrizität
const N = F / (2 - F); // dritte Abflachung
const RECT = (A / (1 + N)) * (1 + N ** 2 / 4 + N ** 4 / 64); // Radius des Meridianquadranten / (π/2)

// Krüger-Reihen bis zur vierten Ordnung in n.
const ALPHA = [
  N / 2 - (2 / 3) * N ** 2 + (5 / 16) * N ** 3 + (41 / 180) * N ** 4,
  (13 / 48) * N ** 2 - (3 / 5) * N ** 3 + (557 / 1440) * N ** 4,
  (61 / 240) * N ** 3 - (103 / 140) * N ** 4,
  (49561 / 161280) * N ** 4,
];
const BETA = [
  N / 2 - (2 / 3) * N ** 2 + (37 / 96) * N ** 3 - (1 / 360) * N ** 4,
  (1 / 48) * N ** 2 + (1 / 15) * N ** 3 - (437 / 1440) * N ** 4,
  (17 / 480) * N ** 3 - (37 / 840) * N ** 4,
  (4397 / 161280) * N ** 4,
];

const rad = (d: number) => (d * Math.PI) / 180;
const deg = (r: number) => (r * 180) / Math.PI;
const SQRT3 = Math.sqrt(3);

/** Länge und Breite (Bogenmaß, Länge relativ zum Mittelmeridian) → Meter vom Äquator und Mittelmeridian. */
function forward(lat: number, dLon: number): XY {
  const tau = Math.tan(lat);
  const sigma = Math.sinh(E * Math.atanh((E * tau) / Math.hypot(1, tau)));
  const tauP = tau * Math.hypot(1, sigma) - sigma * Math.hypot(1, tau);
  const xiP = Math.atan2(tauP, Math.cos(dLon));
  const etaP = Math.asinh(Math.sin(dLon) / Math.hypot(tauP, Math.cos(dLon)));
  let xi = xiP;
  let eta = etaP;
  for (let j = 1; j <= 4; j++) {
    xi += ALPHA[j - 1] * Math.sin(2 * j * xiP) * Math.cosh(2 * j * etaP);
    eta += ALPHA[j - 1] * Math.cos(2 * j * xiP) * Math.sinh(2 * j * etaP);
  }
  return [RECT * eta, RECT * xi];
}

/** Umkehrung von `forward`: Meter → Breite und Längenunterschied im Bogenmaß. */
function inverse(x: number, y: number): { lat: number; dLon: number } {
  const xi = y / RECT;
  const eta = x / RECT;
  let xiP = xi;
  let etaP = eta;
  for (let j = 1; j <= 4; j++) {
    xiP -= BETA[j - 1] * Math.sin(2 * j * xi) * Math.cosh(2 * j * eta);
    etaP -= BETA[j - 1] * Math.cos(2 * j * xi) * Math.sinh(2 * j * eta);
  }
  const tauP = Math.sin(xiP) / Math.hypot(Math.sinh(etaP), Math.cos(xiP));
  const dLon = Math.atan2(Math.sinh(etaP), Math.cos(xiP));
  // Newton-Verfahren für tan(Breite) aus dem Tangens der konformen Breite.
  let tau = tauP;
  for (let i = 0; i < 6; i++) {
    const sigma = Math.sinh(E * Math.atanh((E * tau) / Math.hypot(1, tau)));
    const tauI = tau * Math.hypot(1, sigma) - sigma * Math.hypot(1, tau);
    tau += ((tauP - tauI) / Math.hypot(1, tauI)) * ((1 + (1 - E * E) * tau * tau) / ((1 - E * E) * Math.hypot(1, tau)));
  }
  return { lat: Math.atan(tau), dLon };
}

export function cellKey(c: Cell): string {
  return `${c.q},${c.r}`;
}

export function parseKey(key: string): Cell {
  const m = /^(-?\d+),(-?\d+)$/.exec(key);
  if (!m) throw new Error("Ungültiger Kachelschlüssel");
  return { q: Number(m[1]), r: Number(m[2]) };
}

/** Die sechs Nachbarn eines Sechsecks: Ost, West, Nordost, Nordwest, Südost, Südwest. */
const NEIGHBORS: Cell[] = [
  { q: 1, r: 0 },
  { q: -1, r: 0 },
  { q: 0, r: 1 },
  { q: -1, r: 1 },
  { q: 1, r: -1 },
  { q: 0, r: -1 },
];

export class HexGrid {
  readonly center: LatLon;
  /** Kantenlänge in Metern, zugleich der Abstand von der Mitte zu jeder Ecke. */
  readonly edge: number;
  private readonly lon0: number;
  private readonly y0: number;

  constructor(center: LatLon, edge: number) {
    if (!(edge > 0)) throw new Error("Kantenlänge fehlt");
    this.center = center;
    this.edge = edge;
    this.lon0 = rad(center.lon);
    this.y0 = forward(rad(center.lat), 0)[1];
  }

  /** Meter nach Osten und Norden vom Mittelpunkt. */
  toXY(p: LatLon): XY {
    let dLon = rad(p.lon) - this.lon0;
    if (dLon > Math.PI) dLon -= 2 * Math.PI;
    if (dLon < -Math.PI) dLon += 2 * Math.PI;
    const [x, y] = forward(rad(p.lat), dLon);
    return [x, y - this.y0];
  }

  toLatLon(x: number, y: number): LatLon {
    const { lat, dLon } = inverse(x, y + this.y0);
    return { lat: deg(lat), lon: deg(this.lon0 + dLon) };
  }

  /** Mittelpunkt des Sechsecks in Metern. */
  cellXY(c: Cell): XY {
    return [this.edge * SQRT3 * (c.q + c.r / 2), this.edge * 1.5 * c.r];
  }

  cellCenter(c: Cell): LatLon {
    const [x, y] = this.cellXY(c);
    return this.toLatLon(x, y);
  }

  /** Das Sechseck, in dem die Ebene bei (x, y) liegt: der nächste Mittelpunkt. */
  cellAtXY(x: number, y: number): Cell {
    const r = y / (1.5 * this.edge);
    const q = x / (SQRT3 * this.edge) - r / 2;
    // Auf Würfelkoordinaten runden: die Komponente mit dem größten Rundungsfehler ergibt sich aus den anderen.
    let rq = Math.round(q);
    let rr = Math.round(r);
    const rs = Math.round(-q - r);
    const dq = Math.abs(rq - q);
    const dr = Math.abs(rr - r);
    const ds = Math.abs(rs - (-q - r));
    if (dq > dr && dq > ds) rq = -rr - rs;
    else if (dr > ds) rr = -rq - rs;
    return { q: rq + 0, r: rr + 0 }; // „+ 0“ macht aus −0 eine 0
  }

  cellAt(p: LatLon): Cell {
    const [x, y] = this.toXY(p);
    return this.cellAtXY(x, y);
  }

  keyAt(p: LatLon): string {
    return cellKey(this.cellAt(p));
  }

  /** Die sechs Ecken, gegen den Uhrzeigersinn, beginnend im Nordosten (30°). */
  cornersXY(c: Cell): XY[] {
    const [cx, cy] = this.cellXY(c);
    const out: XY[] = [];
    for (let i = 0; i < 6; i++) {
      const a = rad(30 + 60 * i);
      out.push([cx + this.edge * Math.cos(a), cy + this.edge * Math.sin(a)]);
    }
    return out;
  }

  /** Umriss als GeoJSON-Ring [lon, lat], geschlossen. */
  outline(c: Cell): number[][] {
    const ring = this.cornersXY(c).map(([x, y]) => {
      const p = this.toLatLon(x, y);
      return [p.lon, p.lat];
    });
    ring.push(ring[0]);
    return ring;
  }

  neighbors(c: Cell): Cell[] {
    return NEIGHBORS.map((d) => ({ q: c.q + d.q, r: c.r + d.r }));
  }

  /** Mittelpunkte in Metern: Bereich der Schlüssel, deren Mittelpunkt im Rechteck liegen kann. */
  cellRange(xMin: number, yMin: number, xMax: number, yMax: number): { q0: number; q1: number; r0: number; r1: number } {
    const r0 = Math.floor(yMin / (1.5 * this.edge)) - 1;
    const r1 = Math.ceil(yMax / (1.5 * this.edge)) + 1;
    const w = SQRT3 * this.edge;
    return {
      q0: Math.floor(xMin / w - r1 / 2) - 1,
      q1: Math.ceil(xMax / w - r0 / 2) + 1,
      r0,
      r1,
    };
  }

  /** Sechsecke, deren Mittelpunkt höchstens `radius` Meter von `around` liegt (Standard: der
   *  Ursprung des Rasters), dazu der Ring der Nachbarn wie bei `cellsWithin`. */
  cellsAround(around: LatLon, radius: number): { inner: Cell[]; all: Cell[] } {
    const [cx, cy] = this.toXY(around);
    const { q0, q1, r0, r1 } = this.cellRange(cx - radius, cy - radius, cx + radius, cy + radius);
    const inner: Cell[] = [];
    for (let r = r0; r <= r1; r++) {
      for (let q = q0; q <= q1; q++) {
        const [x, y] = this.cellXY({ q, r });
        if (Math.hypot(x - cx, y - cy) <= radius) inner.push({ q, r });
      }
    }
    return { inner, all: withRing(this, inner) };
  }

  /** Sechsecke, deren Mittelpunkt höchstens `radius` Meter vom Mittelpunkt der Challenge liegt
   *  (`inner`), und dazu ein Ring von Nachbarn darum (`all`). Der Ring ist nie spielbar, aber
   *  er steht in der Tabelle, damit ein Spurpunkt am Rand nicht in eine innere Kachel rutscht. */
  cellsWithin(radius: number): { inner: Cell[]; all: Cell[] } {
    const rMax = Math.ceil(radius / (1.5 * this.edge)) + 1;
    const qMax = Math.ceil(radius / (SQRT3 * this.edge)) + Math.ceil(rMax / 2) + 1;
    const inner: Cell[] = [];
    for (let r = -rMax; r <= rMax; r++) {
      for (let q = -qMax; q <= qMax; q++) {
        const [x, y] = this.cellXY({ q, r });
        if (Math.hypot(x, y) <= radius) inner.push({ q, r });
      }
    }
    const seen = new Map<string, Cell>(inner.map((c) => [cellKey(c), c]));
    for (const c of inner) {
      for (const n of this.neighbors(c)) {
        const k = cellKey(n);
        if (!seen.has(k)) seen.set(k, n);
      }
    }
    return { inner, all: [...seen.values()] };
  }
}

/** Die Zellen und dazu der Ring ihrer Nachbarn. */
export function withRing(grid: HexGrid, inner: Cell[]): Cell[] {
  const seen = new Map<string, Cell>(inner.map((c) => [cellKey(c), c]));
  for (const c of inner) {
    for (const n of grid.neighbors(c)) {
      const k = cellKey(n);
      if (!seen.has(k)) seen.set(k, n);
    }
  }
  return [...seen.values()];
}

/** Das globale Raster für ganz Deutschland. */
export function globalGrid(): HexGrid {
  return new HexGrid({ lat: GLOBAL_ORIGIN.lat, lon: GLOBAL_ORIGIN.lon }, GLOBAL_EDGE);
}

/** Das Raster, zu dem Kacheln gehören: das globale, wenn der Mittelpunkt der ersten Kachel dort
 *  liegt (bis 1 m), sonst das alte um den Mittelpunkt der Challenge. Für Umrisse von Kacheln, die
 *  vor der Umstellung als Vorschau gerechnet wurden. Ohne Mittelpunkte gilt das globale. */
export function gridForTiles(tiles: { tile_key: string; lat?: number; lon?: number }[], center: LatLon | null, edge: number): HexGrid {
  const g = globalGrid();
  const t = tiles.find((x) => typeof x.lat === "number" && typeof x.lon === "number");
  if (!t || !center) return g;
  const [x, y] = g.toXY({ lat: t.lat!, lon: t.lon! });
  const [cx, cy] = g.cellXY(parseKey(t.tile_key));
  return Math.hypot(x - cx, y - cy) < 1 ? g : new HexGrid(center, edge);
}
