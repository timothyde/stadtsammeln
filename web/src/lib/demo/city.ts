// Ausgedachte „Musterstadt“ für das Telefon-Mockup der Landingpage: Fluss, Park, Straßen und Sechsecke
// mit Spitze oben, alles in Karteneinheiten ohne Bezug zu echten Orten. Kein Standort, keine echte Karte.
// Punkte und Töpfe sind feste Beispielwerte zum Anzeigen, die Spielregeln rechnet nur der Server.

export const R = 22;
export const W = Math.sqrt(3) * R;
export const COLS = 15;
export const ROWS = 19;

export type TeamId = "own" | "fox" | "crumb" | "sack";
export type Kind = "strong" | "pale" | "contested" | "cared" | "potFull" | "potHalf" | "open";

export const TEAMS: Record<TeamId, { name: string; c: string; pale: string }> = {
  own: { name: "Zangenbande", c: "#7F77DD", pale: "#CECBF6" },
  fox: { name: "Grüne Füchse", c: "#1D9E75", pale: "#9FE1CB" },
  crumb: { name: "Krümelkommando", c: "#D4537E", pale: "#F4C0D1" },
  sack: { name: "Sack & Pack", c: "#D85A30", pale: "#F5C4B3" },
};

/** Die anderen Teams der Rangliste mit festen Punkten. */
export const RIVALS = [
  { name: "Grüne Füchse", c: "#1D9E75", p: 1268, m: 14 },
  { name: "Krümelkommando", c: "#D4537E", p: 1105, m: 9 },
  { name: "Sack & Pack", c: "#D85A30", p: 980, m: 7 },
  { name: "Müllmöwen", c: "#378ADD", p: 812, m: 6 },
];
export const START_POINTS = 1240;
export const OPEN_TEAM = { name: "Offenes Team", c: "#B4B2A9", p: 2140 };

const FILL: Record<string, string> = { cared: "#B4B2A9", potFull: "#F2C77F", potHalf: "#F6E0B9", open: "#D9D6CC" };
const POT: Record<Kind, number> = { potFull: 30, potHalf: 15, open: 6, cared: 8, strong: 4, pale: 16, contested: 12 };

type Pt = [number, number];
const STREETS: { name: string; w: number; pts: Pt[] }[] = [
  { name: "Hauptstraße", w: 9, pts: [[-200, 238], [800, 202]] },
  { name: "Mühlenstraße", w: 7, pts: [[263, -200], [247, 860]] },
  { name: "Schulstraße", w: 6, pts: [[20, 860], [130, 420], [171, 222], [208, -200]] },
  { name: "Lindenweg", w: 5, pts: [[-200, 302], [140, 284], [247, 318]] },
  { name: "Parkweg", w: 5, pts: [[-200, 468], [120, 498], [247, 524]] },
  { name: "Am Kanal", w: 6, pts: [[398, -200], [392, 200], [404, 420], [390, 860]] },
  { name: "Gartenstraße", w: 5, pts: [[247, 410], [400, 396]] },
  { name: "Bergstraße", w: 5, pts: [[-200, 136], [263, 100]] },
];
const RIVER: Pt[] = [[480, -240], [455, 140], [472, 300], [446, 460], [462, 900]];
const PARK: Pt[] = [[18, 432], [96, 414], [178, 452], [206, 540], [152, 612], [58, 622], [4, 560]];

export interface Tile {
  i: number;
  col: number;
  row: number;
  x: number;
  y: number;
  kind: Kind;
  team: TeamId | null;
  pot: number;
  factor: number;
  name: string;
  init: { kind: Kind; team: TeamId | null; pot: number };
}

function rng(seed: number) {
  return () => (seed = (seed * 16807) % 2147483647) / 2147483647;
}
function distSeg(px: number, py: number, ax: number, ay: number, bx: number, by: number) {
  const dx = bx - ax, dy = by - ay;
  const t = Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)));
  return Math.hypot(px - ax - t * dx, py - ay - t * dy);
}
function distLine(pts: Pt[], x: number, y: number) {
  let d = Infinity;
  for (let i = 1; i < pts.length; i++) d = Math.min(d, distSeg(x, y, pts[i - 1][0], pts[i - 1][1], pts[i][0], pts[i][1]));
  return d;
}
function inPoly(poly: Pt[], x: number, y: number) {
  let c = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const [xi, yi] = poly[i], [xj, yj] = poly[j];
    if (yi > y !== yj > y && x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) c = !c;
  }
  return c;
}

export function hexPoints(x: number, y: number) {
  const h = W / 2;
  return [[x, y - R], [x + h, y - R / 2], [x + h, y + R / 2], [x, y + R], [x - h, y + R / 2], [x - h, y - R / 2]]
    .map((p) => p[0].toFixed(1) + "," + p[1].toFixed(1))
    .join(" ");
}

/** Sechseck unter einem Punkt (Spalte und Zeile, ungerade Zeilen nach rechts versetzt). */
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

export const grid: (Tile | null)[][] = [];
export const tiles: Tile[] = [];
export const tileAt = (col: number, row: number) => (grid[row] && grid[row][col]) || null;

(function buildCity() {
  const rnd = rng(11);
  const seeds: [TeamId, number, number, number][] = [["own", 228, 330, 125], ["fox", 300, 92, 118], ["crumb", 92, 525, 105], ["sack", 575, 330, 120]];
  for (let row = 0; row < ROWS; row++) {
    grid[row] = [];
    for (let col = 0; col < COLS; col++) {
      const x = W * (col + 0.5 * (row & 1)) + W / 2, y = 1.5 * R * row + R;
      const u = rnd();
      if (distLine(RIVER, x, y) < 30) { grid[row][col] = null; continue; }
      const t: Tile = { i: tiles.length, col, row, x, y, kind: "open", team: null, pot: 0, factor: 1, name: "", init: { kind: "open", team: null, pot: 0 } };
      const near = seeds.map((s) => [s[0], Math.hypot(x - s[1], y - s[2]) / s[3]] as const).sort((a, b) => a[1] - b[1]);
      const [t1, r1] = near[0], [t2, r2] = near[1];
      if (r1 < 1) {
        const border = ((t1 === "own" && t2 === "fox") || (t1 === "fox" && t2 === "own")) && r2 < 1.1;
        if (border && u < 0.55) { t.kind = "contested"; t.team = t1; }
        else if (u < 0.6 - r1 * 0.15) { t.kind = "strong"; t.team = t1; }
        else if (u < 0.84) { t.kind = "pale"; t.team = t1; }
        else t.kind = u < 0.92 ? "cared" : "potHalf";
      } else {
        t.kind = r1 > 1.35 ? (u < 0.55 ? "potFull" : u < 0.85 ? "potHalf" : "open")
                           : (u < 0.3 ? "potFull" : u < 0.62 ? "potHalf" : u < 0.78 ? "cared" : "open");
      }
      grid[row][col] = t;
      tiles.push(t);
    }
  }
  for (const t of tiles) {
    t.pot = POT[t.kind];
    if (distLine(STREETS[0].pts, t.x, t.y) < 14 || distLine(STREETS[1].pts, t.x, t.y) < 14) t.factor = 1.5;
    if (inPoly(PARK, t.x, t.y)) { t.name = "Stadtpark"; continue; }
    const d = STREETS.map((s) => [s.name, distLine(s.pts, t.x, t.y)] as const).sort((a, b) => a[1] - b[1]);
    if (d[0][1] < 15 && d[1][1] < 22) {
      const [a, b] = [d[0][0], d[1][0]].sort();
      t.name = a.endsWith("straße") && b.endsWith("straße") ? "Ecke " + a.slice(0, -6) + "-/" + b : "Ecke " + a + "/" + b;
    } else t.name = d[0][1] < 15 ? d[0][0] : "Kachel bei " + d[0][0];
  }
  const nearest = (x: number, y: number) => tiles.reduce((a, b) => (Math.hypot(b.x - x, b.y - y) < Math.hypot(a.x - x, a.y - y) ? b : a));
  Object.assign(nearest(248, 212), { name: "Marktplatz", factor: 2 });
  Object.assign(nearest(398, 205), { name: "Haltestelle Kanalbrücke", factor: 2 });
  Object.assign(nearest(110, 520), { name: "Spielplatz im Stadtpark", kind: "potFull", team: null, pot: 30 });
})();

/** Startkachel, dann die beiden Kacheln, die der Selbstlauf wertet. */
export const S = tileAt(5, 9)!;
export const A = tileAt(3, 8)!;
export const B = tileAt(4, 6)!;
Object.assign(S, { kind: "strong", team: "own" });
Object.assign(A, { kind: "potFull", team: null, pot: 30, factor: 1, name: "Spielplatz Lindenweg" });
Object.assign(B, { kind: "contested", team: "fox", pot: 12, factor: 1.5 });
for (const t of tiles) t.init = { kind: t.kind, team: t.team, pot: t.pot };

export const fillOf = (t: Tile) =>
  t.kind === "strong" || t.kind === "contested" ? TEAMS[t.team!].c : t.kind === "pale" ? TEAMS[t.team!].pale : FILL[t.kind];
export const valueOf = (t: Tile) => 5 + Math.round(t.pot * t.factor);
export function resetTiles() {
  for (const t of tiles) Object.assign(t, t.init);
}

/** Startbild der Karte als SVG: hell für den Startbildschirm, dunkel mit Kamera für die Runde. */
export function mapSvg(dark: boolean) {
  const id = dark ? "dm" : "lm";
  const c = dark
    ? { bg: "#1E1C33", street: "#3A3762", water: "#24335A", park: "#1D3531", label: "#7C78AA", op: 0.68, stroke: "rgba(255,255,255,.4)", sw: 0.9 }
    : { bg: "#EFEDE6", street: "#FFFFFF", water: "#BFD4E8", park: "#D3E4C5", label: "#7D7A72", op: 0.8, stroke: "#FFFFFF", sw: 1.1 };
  const path = (pts: Pt[]) => "M" + pts.map((p) => p[0] + "," + p[1]).join(" L");
  let s = '<svg xmlns="http://www.w3.org/2000/svg" ' +
    (dark ? 'width="390" height="600"' : 'viewBox="30 130 560 360" preserveAspectRatio="xMidYMid slice"') + ' aria-hidden="true" focusable="false">';
  s += '<defs><pattern id="' + id + '-st" width="7" height="7" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect width="2.6" height="7" fill="#BA7517" fill-opacity=".85"/>' +
    '<animateTransform attributeName="patternTransform" type="translate" from="0 0" to="7 0" dur="1.6s" repeatCount="indefinite" additive="sum"/></pattern>' +
    (dark ? '<clipPath id="' + id + '-clip"><polygon id="' + id + '-clipp" points=""/></clipPath>' : "") + "</defs>";
  s += dark ? '<g id="' + id + '-cam" transform="translate(195 330) scale(1.45) translate(' + (-S.x).toFixed(2) + " " + (-S.y).toFixed(2) + ')">' : "<g>";
  s += '<rect x="-700" y="-700" width="2000" height="2100" fill="' + c.bg + '"/>';
  s += '<polygon points="' + PARK.map((p) => p.join(",")).join(" ") + '" fill="' + c.park + '"/>';
  s += '<path d="' + path(RIVER) + '" fill="none" stroke="' + c.water + '" stroke-width="46" stroke-linecap="round" stroke-linejoin="round"/>';
  // Je Kachel ein Polygon in derselben Reihenfolge wie tiles, run.ts greift über den Index darauf zu.
  s += '<g class="ad-tiles" fill-opacity="' + c.op + '" stroke="' + c.stroke + '" stroke-width="' + c.sw + '">';
  for (const t of tiles) s += '<polygon points="' + hexPoints(t.x, t.y) + '" fill="' + fillOf(t) + '"/>';
  s += '</g><g class="ad-cont" fill="url(#' + id + '-st)" stroke="#BA7517" stroke-width="2">';
  for (const t of tiles) s += '<polygon points="' + hexPoints(t.x, t.y) + '"' + (t.kind === "contested" ? "" : ' display="none"') + "/>";
  s += '</g><g opacity="' + (dark ? 0.5 : 0.85) + '">';
  for (const st of STREETS) s += '<path d="' + path(st.pts) + '" fill="none" stroke="' + c.street + '" stroke-width="' + st.w * (dark ? 0.55 : 0.8) + '" stroke-linecap="round" stroke-linejoin="round"/>';
  s += "</g>";
  if (dark) {
    s += '<g font-family="Inter, system-ui, sans-serif" font-size="6.5" letter-spacing="1.4" fill="' + c.label + '" font-weight="600">' +
      '<text x="300" y="196" transform="rotate(-2 300 196)">HAUPTSTRASSE</text><text x="58" y="566">STADTPARK</text>' +
      '<text x="0" y="0" transform="translate(258 470) rotate(-88)">MÜHLENSTRASSE</text><text x="0" y="0" transform="translate(470 120) rotate(80)">KANAL</text></g>';
    s += '<g clip-path="url(#' + id + '-clip)"><rect id="' + id + '-fill" x="0" y="0" width="' + (W + 2).toFixed(1) + '" height="0" fill="#7F77DD"/></g>';
    s += '<polygon id="' + id + '-cur" points="" fill="none" stroke="#FFFFFF" stroke-width="2.6" stroke-linejoin="round"/>';
    s += '<g id="' + id + '-dot" transform="translate(' + S.x.toFixed(2) + " " + S.y.toFixed(2) + ')"><circle class="ad-ping" r="8" fill="#2F6FE4" opacity=".5"/><circle r="6.5" fill="#2F6FE4" stroke="#FFFFFF" stroke-width="2.6"/></g>';
  } else {
    s += '<text x="318" y="300" font-family="Inter, system-ui, sans-serif" font-size="19" font-weight="600" fill="#5F5E5A" fill-opacity=".55" text-anchor="middle">Musterstadt</text>';
    s += '<g transform="translate(' + S.x.toFixed(1) + " " + S.y.toFixed(1) + ')"><circle class="ad-ping" r="11" fill="#2F6FE4" opacity=".5"/><circle r="9.5" fill="#2F6FE4" stroke="#FFFFFF" stroke-width="3.5"/></g>';
  }
  return s + "</g></svg>";
}
