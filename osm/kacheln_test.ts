// Prüft die Stufen der Vorabrechnung an erfundenen Merkmalen in Metern der Ebene (keine echten Orte).
//   deno test osm/kacheln_test.ts

import { globalGrid } from "../supabase/functions/_shared/grid.ts";
import { computeBlock, type Rec, roles, type TileRow } from "./kacheln.ts";

const grid = globalGrid();
type XY = [number, number];

let id = 1;
function line(tags: Record<string, string>, pts: XY[]): Rec {
  return { k: roles(tags, { type: "LineString", coordinates: [] }), i: id++, t: tags, l: pts, n: [] };
}
function area(tags: Record<string, string>, [x0, y0, x1, y1]: number[]): Rec {
  const ring: XY[] = [[x0, y0], [x1, y0], [x1, y1], [x0, y1], [x0, y0]];
  return { k: roles(tags, { type: "Polygon", coordinates: [] }), i: id++, t: tags, a: [[ring]] };
}
function levelAt(rows: TileRow[], x: number, y: number): number {
  const c = grid.cellAtXY(x, y);
  return rows.find((t) => t.q === c.q && t.r === c.r)?.level ?? 0;
}
function assertEquals(a: unknown, b: unknown, what: string) {
  if (a !== b) throw new Error(`${what}: ${a} statt ${b}`);
}

const recs = [
  area({ landuse: "residential" }, [200, 200, 600, 600]),
  // Weg ohne Namen am Rand der Siedlung, weiter nach Osten bis weit hinaus.
  line({ highway: "footway" }, [[620, 400], [1700, 400]]),
  // Friedhof mit Weg: gesperrt.
  area({ landuse: "cemetery" }, [1200, 1200, 1600, 1600]),
  line({ highway: "path" }, [[1250, 1400], [1550, 1400]]),
  // Privater Weg zählt nicht.
  line({ highway: "service", access: "private" }, [[200, 1600], [600, 1600]]),
  // Autobahn ist kein Weg.
  line({ highway: "motorway", name: "A 1" }, [[200, 1900], [900, 1900]]),
];
const rows = computeBlock(recs, 0, 0, 2000, 2000, false);

Deno.test("Siedlung ist bebaut (Stufe 2)", () => {
  assertEquals(levelAt(rows, 400, 400), 2, "Mitte der Siedlung");
});

Deno.test("Weg bis zwei Ringe neben der Siedlung: Stufe 2, weiter draußen: Stufe 1", () => {
  assertEquals(levelAt(rows, 700, 400), 2, "direkt daneben");
  assertEquals(levelAt(rows, 850, 400), 2, "zwei Ringe daneben");
  assertEquals(levelAt(rows, 1300, 400), 1, "weit draußen");
  if (!rows.some((t) => t.viaWalk)) throw new Error("keine Kachel über den Weg");
});

Deno.test("Friedhof, privater Weg und Autobahn: Stufe 0", () => {
  assertEquals(levelAt(rows, 1400, 1400), 0, "Friedhof");
  assertEquals(levelAt(rows, 400, 1600), 0, "privater Weg");
  assertEquals(levelAt(rows, 500, 1900), 0, "Autobahn");
});

Deno.test("Ohne Weg und ohne Bebauung: Stufe 0", () => {
  assertEquals(levelAt(rows, 1000, 1000), 0, "leere Fläche");
});
