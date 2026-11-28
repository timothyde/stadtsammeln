// Sechseckraster der Telefon-Vorschau: Spitze oben, ungerade Zeilen nach rechts versetzt, in Karteneinheiten.
// Eine Einheit sind 75 m / R, so dass eine Kachel wie im Spiel 75 m Kante hat. Gebraucht von city.ts und vom
// Generator der Grundkarte (scripts/demo-karte.ts).

export const R = 22;
export const W = Math.sqrt(3) * R;
export const COLS = 15;
export const ROWS = 19;
/** Meter je Karteneinheit. */
export const UNIT_M = 75 / R;
/** Ausschnitt der vorberechneten Grundkarte (static/demo/), mit Rand, damit die Kamera der Runde nie ins Leere schaut. */
export const MAP_BOX = { x: -110, y: -180, w: 810, h: 970 } as const;

export const cellCenter = (col: number, row: number): [number, number] => [W * (col + 0.5 * (row & 1)) + W / 2, 1.5 * R * row + R];

export function hexPoints(x: number, y: number) {
  const h = W / 2;
  return [[x, y - R], [x + h, y - R / 2], [x + h, y + R / 2], [x, y + R], [x - h, y + R / 2], [x - h, y - R / 2]]
    .map((p) => p[0].toFixed(1) + "," + p[1].toFixed(1))
    .join(" ");
}

/** Sechseck unter einem Punkt (Spalte und Zeile). */
export function hexAt(x: number, y: number) {
  const px = x - W / 2, py = y - R;
  const q = ((Math.sqrt(3) / 3) * px - py / 3) / R, r = ((2 / 3) * py) / R, s = -q - r;
  let rq = Math.round(q), rr = Math.round(r);
  const rs = Math.round(s);
  const dq = Math.abs(rq - q), dr = Math.abs(rr - r), ds = Math.abs(rs - s);
  if (dq > dr && dq > ds) rq = -rr - rs;
  else if (dr > ds) rr = -rq - rs;
  return { col: rq + (rr - (rr & 1)) / 2, row: rr };
}
