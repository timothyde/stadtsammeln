// Telefon-Vorschau der Landingpage: Werne rund um den Marktplatz, mit ausgedachten Teams und Punkten.
// Straßen, Namen und Wasser stammen aus OpenStreetMap: scripts/demo-karte.ts erzeugt die Grundkarte als Bilder
// in static/demo/ und je Kachel Name und Lagefaktor in werne.json. Beim Besuch kommt nichts von außen.
// Teams, Töpfe und Punkte sind feste Beispielwerte zum Anzeigen, die Spielregeln rechnet nur der Server.

import { COLS, MAP_BOX, R, ROWS, UNIT_M, W, cellCenter, hexAt, hexPoints } from "./grid";
import werne from "./werne.json";

export { COLS, R, ROWS, UNIT_M, W, hexAt, hexPoints };

/** Kamera der Runde: Punkt bei (x, y) auf dem 390 Punkte breiten Bildschirm, k-fach vergrößert. */
export const CAM = { k: 2, x: 195, y: 330 };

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

export const grid: (Tile | null)[][] = [];
export const tiles: Tile[] = [];
export const tileAt = (col: number, row: number) => (grid[row] && grid[row][col]) || null;

(function buildCity() {
  const rnd = rng(11);
  const cells = new Map(werne.cells.map((c) => [c[0] + "," + c[1], c]));
  // Reviere der Teams um ausgedachte Mittelpunkte; dazwischen Töpfe, wo lange niemand war.
  const seeds: [TeamId, number, number, number][] = [["own", 228, 330, 125], ["fox", 300, 92, 118], ["crumb", 92, 525, 105], ["sack", 575, 330, 120]];
  for (let row = 0; row < ROWS; row++) {
    grid[row] = [];
    for (let col = 0; col < COLS; col++) {
      const [x, y] = cellCenter(col, row);
      const u = rnd();
      const c = cells.get(col + "," + row);
      if (!c) { grid[row][col] = null; continue; }
      const t: Tile = { i: tiles.length, col, row, x, y, kind: "open", team: null, pot: 0, factor: c[3], name: werne.names[c[2]], init: { kind: "open", team: null, pot: 0 } };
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
      t.pot = POT[t.kind];
      grid[row][col] = t;
      tiles.push(t);
    }
  }
})();

/** Startkachel am Marktplatz, dann die beiden Kacheln, die der Selbstlauf wertet. */
export const S = tileAt(5, 9)!;
export const A = tileAt(3, 8)!;
export const B = tileAt(4, 6)!;
Object.assign(S, { kind: "strong", team: "own" });
Object.assign(A, { kind: "potFull", team: null, pot: 30, factor: 1 });
Object.assign(B, { kind: "contested", team: "fox", pot: 12, factor: 1.5 });
for (const t of tiles) t.init = { kind: t.kind, team: t.team, pot: t.pot };

export const fillOf = (t: Tile) =>
  t.kind === "strong" || t.kind === "contested" ? TEAMS[t.team!].c : t.kind === "pale" ? TEAMS[t.team!].pale : FILL[t.kind];
export const valueOf = (t: Tile) => 5 + Math.round(t.pot * t.factor);
export function resetTiles() {
  for (const t of tiles) Object.assign(t, t.init);
}

/**
 * Karte als SVG wie in der App: Grundkarte (Bild), darüber die Kacheln, darüber Straßen und Namen (Bild).
 * Hell für den Startbildschirm, dunkel mit Kamera für die Runde.
 */
export function mapSvg(dark: boolean) {
  const id = dark ? "dm" : "lm";
  const v = dark ? "dunkel" : "hell";
  const c = dark ? { op: 0.9, stroke: "#16151F", sw: 0.9 } : { op: 0.75, stroke: "#FFFFFF", sw: 0.8 };
  const img = (name: string) =>
    '<image href="/demo/werne-' + name + '.svg" x="' + MAP_BOX.x + '" y="' + MAP_BOX.y + '" width="' + MAP_BOX.w + '" height="' + MAP_BOX.h + '" preserveAspectRatio="none"/>';
  const k = 1.45 / CAM.k; // Punkt und Rand der Runde gleich groß wie früher bei 1,45
  let s = '<svg xmlns="http://www.w3.org/2000/svg" ' +
    (dark ? 'width="390" height="600"' : 'viewBox="30 130 560 360" preserveAspectRatio="xMidYMid slice"') + ' aria-hidden="true" focusable="false">';
  s += '<defs><pattern id="' + id + '-st" width="7" height="7" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect width="2.6" height="7" fill="#BA7517" fill-opacity=".85"/>' +
    '<animateTransform attributeName="patternTransform" type="translate" from="0 0" to="7 0" dur="1.6s" repeatCount="indefinite" additive="sum"/></pattern>' +
    (dark ? '<clipPath id="' + id + '-clip"><polygon id="' + id + '-clipp" points=""/></clipPath>' : "") + "</defs>";
  s += dark
    ? '<g id="' + id + '-cam" transform="translate(' + CAM.x + " " + CAM.y + ") scale(" + CAM.k + ") translate(" + (-S.x).toFixed(2) + " " + (-S.y).toFixed(2) + ')">'
    : "<g>";
  s += img(v);
  // Je Kachel ein Polygon in derselben Reihenfolge wie tiles, run.ts greift über den Index darauf zu.
  s += '<g class="ad-tiles" fill-opacity="' + c.op + '" stroke="' + c.stroke + '" stroke-width="' + c.sw + '">';
  for (const t of tiles) s += '<polygon points="' + hexPoints(t.x, t.y) + '" fill="' + fillOf(t) + '"/>';
  s += '</g><g class="ad-cont" fill="url(#' + id + '-st)" stroke="#BA7517" stroke-width="2">';
  for (const t of tiles) s += '<polygon points="' + hexPoints(t.x, t.y) + '"' + (t.kind === "contested" ? "" : ' display="none"') + "/>";
  s += "</g>";
  if (dark) s += '<g clip-path="url(#' + id + '-clip)"><rect id="' + id + '-fill" x="0" y="0" width="' + (W + 2).toFixed(1) + '" height="0" fill="#7F77DD"/></g>';
  s += img(v + "-oben");
  s += '<defs>' + coinSymbol(id) + "</defs>";
  s += '<g id="' + id + '-lbls" class="ad-lbls" pointer-events="none">' + labelsSvg(dark, new Set(), dark ? S : null) + "</g>";
  if (dark) {
    s += '<polygon id="' + id + '-cur" points="" fill="none" stroke="#FFFFFF" stroke-width="' + (2.6 * k).toFixed(2) + '" stroke-linejoin="round"/>';
    s += '<g id="' + id + '-dot" transform="translate(' + S.x.toFixed(2) + " " + S.y.toFixed(2) + ')"><g transform="scale(' + k.toFixed(3) + ')">' +
      '<circle class="ad-ping" r="8" fill="#2F6FE4" opacity=".5"/><circle r="6.5" fill="#2F6FE4" stroke="#FFFFFF" stroke-width="2.6"/></g></g>';
  } else {
    s += '<g transform="translate(' + S.x.toFixed(1) + " " + S.y.toFixed(1) + ')"><circle class="ad-ping" r="11" fill="#2F6FE4" opacity=".5"/><circle r="9.5" fill="#2F6FE4" stroke="#FFFFFF" stroke-width="3.5"/></g>';
  }
  return s + "</g></svg>";
}

type LabelKind = "value" | "top" | "full" | "done";

// Schilder wie in der App (ios/Stadtsammeln/Views/TilePoints.swift): Füllung, Rand, Schrift, hell und dunkel.
const PILL: Record<LabelKind, [light: [string, string, string], dark: [string, string, string]]> = {
  top: [["#EF9F27", "#FFFFFF", "#412402"], ["#EF9F27", "#141325", "#412402"]],
  full: [["rgba(255,255,255,.97)", "#EF9F27", "#854F0B"], ["rgba(20,19,37,.92)", "#EF9F27", "#F2C77F"]],
  done: [["rgba(255,255,255,.95)", "#E4E1D8", "#0F6E56"], ["rgba(20,19,37,.9)", "rgba(255,255,255,.2)", "#9FE1CB"]],
  value: [["rgba(255,255,255,.95)", "#E4E1D8", "#854F0B"], ["rgba(20,19,37,.9)", "rgba(255,255,255,.2)", "#F2C77F"]],
};

/** Münze wie in der App (Coin.swift), einmal je Karte; die Variante mit hellem Rand für Schilder in Amber. */
function coinSymbol(id: string) {
  const coin = '<circle cx="12" cy="12" r="12" fill="#BA7517"/><circle cx="12" cy="12" r="9.36" fill="#EF9F27"/>' +
    '<path d="M12 5.9l5.28 3.05v6.1L12 18.1l-5.28-3.05v-6.1z" fill="#BA7517"/>';
  return '<symbol id="' + id + '-coin" viewBox="0 0 24 24">' + coin + "</symbol>" +
    '<symbol id="' + id + '-coinr" viewBox="0 0 24 24"><circle cx="12" cy="12" r="12" fill="#FFFFFF"/><g transform="translate(3 3) scale(.75)">' + coin + "</g></symbol>";
}

/**
 * Punkte je Kachel wie in der App: was man dort jetzt bekäme, heute schon gewertete mit Haken. Die Zahl ist
 * hier der ausgedachte Wert aus valueOf, in der App kommt sie vom Server. Hell (Startkarte, herausgezoomt)
 * stehen nur die wertvollsten und die vollen Töpfe, wo sie sich drängen, bleiben die wertvolleren. Dunkel
 * (Runde) stehen alle, nur nicht die eigene Kachel unter dem Punkt.
 */
export function labelsSvg(dark: boolean, today: Set<number>, hide: Tile | null) {
  const id = dark ? "dm" : "lm";
  // Maße des Schilds in der App (13 pt Schrift, 21 pt hoch) in Karteneinheiten. Die Startkarte zeigt hier
  // mehr von der Stadt als in der App, die Schilder sind deshalb etwas kleiner; in der Runde mit ihrer
  // Kamera etwa volle Größe.
  const u = dark ? 0.5 : 0.8;
  const fs = 13 * u, h = 21 * u, pad = 7 * u, coin = 10 * u, gap = 2 * u;
  const value = (t: Tile) => (today.has(t.i) ? 0 : valueOf(t));
  const open = tiles.map(value).filter((v) => v > 0).sort((a, b) => b - a);
  const cut = open[Math.floor(open.length / 10)];
  const isTop = (v: number) => open.length > 0 && v > open[open.length - 1] && (cut === open[0] ? v === open[0] : v > cut);
  const isFull = (t: Tile) => t.kind === "potFull";

  const items = [];
  for (const t of tiles) {
    if (t === hide) continue;
    const v = value(t);
    const kind: LabelKind = v === 0 ? "done" : isTop(v) ? "top" : isFull(t) ? "full" : "value";
    if (!dark && kind !== "top" && kind !== "full") continue;
    const text = "+" + v;
    // Ziffern gleich breit, etwa 0,6 der Schriftgröße; der Haken ist 12 pt breit.
    const w = Math.max(h, (kind === "done" ? 12 * u : text.length * 0.6 * fs + gap + coin) + 2 * pad);
    items.push({ t, kind, text, w, rank: (kind === "top" ? 0 : 1000) - v });
  }
  if (!dark) items.sort((a, b) => a.rank - b.rank);

  const placed: { x0: number; y0: number; x1: number; y1: number }[] = [];
  let s = "";
  for (const it of items) {
    const { t, kind, w } = it;
    const box = { x0: t.x - w / 2, y0: t.y - h / 2, x1: t.x + w / 2, y1: t.y + h / 2 };
    if (!dark) {
      if (placed.some((p) => box.x0 < p.x1 + 4 && box.x1 > p.x0 - 4 && box.y0 < p.y1 + 4 && box.y1 > p.y0 - 4)) continue;
      placed.push(box);
    }
    const [fill, stroke, ink] = PILL[kind][dark ? 1 : 0];
    const n = (x: number) => x.toFixed(2);
    s += '<rect x="' + n(box.x0) + '" y="' + n(box.y0) + '" width="' + n(w) + '" height="' + n(h) + '" rx="' + n(h / 2) + '" fill="' + fill +
      '" stroke="' + stroke + '" stroke-width="' + n((kind === "top" || kind === "full" ? 1.5 : 0.75) * u) + '"/>';
    if (kind === "done") {
      const c = 6 * u;
      s += '<path d="M' + n(t.x - c) + " " + n(t.y + 0.2 * c) + "l" + n(0.65 * c) + " " + n(0.65 * c) + "l" + n(1.35 * c) + " " + n(-1.5 * c) +
        '" fill="none" stroke="' + ink + '" stroke-width="' + n(2 * u) + '" stroke-linecap="round" stroke-linejoin="round"/>';
    } else {
      const cx = box.x1 - pad - coin;
      s += '<text x="' + n(cx - gap) + '" y="' + n(t.y + 0.36 * fs) + '" text-anchor="end" fill="' + ink + '">' + it.text + "</text>";
      s += '<use href="#' + id + (kind === "top" ? "-coinr" : "-coin") + '" x="' + n(cx) + '" y="' + n(t.y - coin / 2) + '" width="' + n(coin) + '" height="' + n(coin) + '"/>';
    }
  }
  return '<g font-size="' + fs + '" font-weight="600" style="font-variant-numeric:tabular-nums">' + s + "</g>";
}
