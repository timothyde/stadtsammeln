// Tests für Gebietsmodul, Mails und Ablauf des Jobs. Alle Flächen sind künstlich und liegen im
// Atlantik bei 0° N, 0° O (wie supabase/checks/team_minutes.sql), keine echten Orte.
//
//   deno task test

import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@1.0.13";
import {
  type Area,
  areaFromGeoJson,
  areaGeoJson,
  areaM2,
  assembleRings,
  countCells,
  inArea,
  middle,
  reach,
} from "../../supabase/functions/_shared/area.ts";
import { renderMail } from "./mails.ts";
import { type Db, drainRequests, type Job } from "./work.ts";

const M = 1 / 111320; // Grad je Meter am Äquator

function square(lat: number, lon: number, halfM: number) {
  const d = halfM * M;
  return [
    { lat: lat - d, lon: lon - d },
    { lat: lat - d, lon: lon + d },
    { lat: lat + d, lon: lon + d },
    { lat: lat + d, lon: lon - d },
    { lat: lat - d, lon: lon - d },
  ];
}

Deno.test("Ringe aus Wegen zusammensetzen, auch umgedreht", () => {
  const [a, b, c, d] = square(0.01, 0.01, 500);
  const members = [
    { type: "way", role: "outer", geometry: [a, b] },
    { type: "way", role: "outer", geometry: [d, c] }, // falsch herum
    { type: "way", role: "outer", geometry: [b, c] },
    { type: "way", role: "outer", geometry: [d, a] },
  ];
  const rings = assembleRings(members, "outer", "Testgrenze");
  assertEquals(rings.length, 1);
  assertEquals(rings[0].length, 5);
});

Deno.test("Offene Grenze meldet den Namen, keine Koordinaten", () => {
  const [a, b, c] = square(0.01, 0.01, 500);
  let message = "";
  try {
    assembleRings([{ type: "way", role: "outer", geometry: [a, b, c] }], "outer", "Testgrenze");
  } catch (e) {
    message = (e as Error).message;
  }
  assertEquals(message, "Die Grenze von Testgrenze ist nicht geschlossen.");
});

Deno.test("Vereinigte Zonen: Ein Loch in A stanzt B nicht aus", () => {
  const a = { outer: square(0.01, 0.01, 1000), holes: [square(0.01, 0.01, 200)] };
  const b = { outer: square(0.01, 0.01, 300), holes: [] };
  const area: Area = [a, b];
  assert(inArea(area)({ lat: 0.01, lon: 0.01 }), "Mitte gehört über B zum Gebiet");
  assert(!inArea([a])({ lat: 0.01, lon: 0.01 }), "ohne B ist die Mitte ein Loch");
  assert(!inArea(area)({ lat: 0.03, lon: 0.03 }));
});

Deno.test("Fläche, Reichweite und GeoJSON", () => {
  const area: Area = [{ outer: square(0.01, 0.01, 500), holes: [] }];
  const m2 = areaM2(area);
  assert(Math.abs(m2 - 1_000_000) < 5000, `Fläche ${m2}`);
  const r = reach({ lat: 0.01, lon: 0.01 }, area);
  assert(Math.abs(r - 707) < 5, `Reichweite ${r}`);
  const back = areaFromGeoJson(areaGeoJson(area));
  assertEquals(back[0].outer.length, 5);
});

Deno.test("Mittelpunkt liegt in der Fläche, auch bei einem Ring", () => {
  const ring: Area = [{ outer: square(0.01, 0.01, 1000), holes: [square(0.01, 0.01, 800)] }];
  const c = middle(ring);
  assert(inArea(ring)(c), "Mittelpunkt im Ring");
});

Deno.test("Kacheln zählen: Quadrat von 1 km² mit 75 m Kante", () => {
  const area: Area = [{ outer: square(0.01, 0.01, 500), holes: [] }];
  const n = countCells(area, { lat: 0.01, lon: 0.01 }, 75);
  // Ein Sechseck mit 75 m Kante hat 14.614 m², also gut 68 im Quadrat, dazu der Ring.
  assert(n.inner > 60 && n.inner < 76, `innen ${n.inner}`);
  assert(n.all > n.inner);
});

const kinds = [
  "request_submitted", "request_new", "request_approved", "request_rejected", "challenge_started",
  "challenge_ended", "challenge_changed", "challenge_ended_early", "challenge_cancelled", "organizer_reminder",
];

Deno.test("Jede Mail hat Betreff und Text ohne Lücken", () => {
  for (const kind of kinds) {
    const { subject, text } = renderMail({
      id: 1, kind, to: "test@example.invalid", first_name: "Erika", request_id: "r1", challenge_id: "c1",
      data: {
        name: "Prüf-Challenge", starts_at: "2026-12-01T09:00:00Z", ends_at: "2026-12-22T09:00:00Z",
        reason: "Prüfung", delete_on: "2026-12-31", changes: { name: "Neu", ends_at: "2026-12-20T09:00:00Z" },
        card: { cared_percent: 12.5, bags: 7, members: 9 }, teams: [{ name: "Team A", points: 12 }],
      },
    }, "https://web.example.invalid");
    assert(subject.length > 5, kind);
    assert(!/undefined|null|NaN|\[object/.test(subject + text), `${kind}: ${text}`);
  }
});

Deno.test("Freigabe: privat mit Code, öffentlich mit Link", () => {
  const base = { id: 1, kind: "request_approved", to: "x@example.invalid", first_name: null, request_id: "r", challenge_id: "c" };
  const priv = renderMail({ ...base, data: { name: "P", invite_code: "ABC123", starts_at: "2026-12-01T09:00:00Z" } }, "https://w");
  assertStringIncludes(priv.text, "ABC123");
  const pub = renderMail({ ...base, data: { name: "Ö", starts_at: "2026-12-01T09:00:00Z" } }, "https://w");
  assertStringIncludes(pub.text, "https://w/challenge/c");
  assertStringIncludes(pub.text, "Hallo,");
});

Deno.test("Job: Vorschau einer gezeichneten Fläche, dann Anlegen und Umrisse", async () => {
  // OpenStreetMap ohne Netz: leere Antwort.
  const realFetch = globalThis.fetch;
  globalThis.fetch = (() => Promise.resolve(new Response(JSON.stringify({ elements: [] })))) as typeof fetch;
  const calls: { fn: string; args?: Record<string, unknown> }[] = [];
  const uploads: string[] = [];
  const drawn = areaGeoJson([{ outer: square(0.01, 0.01, 400), holes: [] }]);
  const queue: Job[] = [{
    id: "11111111-aaaa", version: "v1", task: "preview", attempt: 1, area_kind: "drawn", zones: [], drawn, circle: null,
    municipality: null, rules: { tile_edge_m: 75, tiles: "all" }, center: null, tile_edge_m: 75, tiles: null, challenge_id: null,
  }];
  let stored: unknown[] = [];
  const db: Db = {
    rpc<T>(fn: string, args?: Record<string, unknown>) {
      calls.push({ fn, args });
      if (fn === "job_next_request") return Promise.resolve((queue.shift() ?? null) as T);
      if (fn === "job_set_area") return Promise.resolve({ stale: false, area_km2: 0.64 } as T);
      if (fn === "job_set_preview") {
        stored = args!.p_tiles as unknown[];
        return Promise.resolve({ stale: false } as T);
      }
      return Promise.resolve({ stale: false, challenge_id: "cccccccc-1", status: "scheduled" } as T);
    },
    upload(_bucket, path) {
      uploads.push(path);
      return Promise.resolve();
    },
  };
  const lines: string[] = [];
  try {
    assertEquals(await drainRequests(db, (l) => lines.push(l)), 1);
  } finally {
    globalThis.fetch = realFetch;
  }
  assert(stored.length > 40, `Kacheln ${stored.length}`);
  assert(calls.some((c) => c.fn === "job_set_area" && (c.args!.p_area as { type: string }).type === "MultiPolygon"));
  // Kein Log mit Koordinaten.
  assert(lines.every((l) => !/\d+\.\d{3,}/.test(l)), lines.join("\n"));

  queue.push({ ...(calls[0].args as unknown as Job), id: "11111111-aaaa", version: "v2", task: "tiles", attempt: 1,
    area_kind: "drawn", zones: [], drawn: null, circle: null, municipality: null, rules: {},
    center: { lat: 0.01, lon: 0.01 }, tile_edge_m: 75, tiles: stored as Job["tiles"], challenge_id: "cccccccc-1" });
  await drainRequests(db, () => {});
  assertEquals(uploads, ["cccccccc-1.geojson"]);
  assert(calls.some((c) => c.fn === "job_tiles_done"));
});

Deno.test("Job: Fehler gehen an job_fail und halten die Schleife nicht an", async () => {
  const queue: Job[] = [{
    id: "22222222-bbbb", version: "v1", task: "preview", attempt: 2, area_kind: "drawn", zones: [], drawn: null, circle: null,
    municipality: null, rules: { tile_edge_m: 75 }, center: null, tile_edge_m: 75, tiles: null, challenge_id: null,
  }];
  const failed: string[] = [];
  const db: Db = {
    rpc<T>(fn: string, args?: Record<string, unknown>) {
      if (fn === "job_next_request") return Promise.resolve((queue.shift() ?? null) as T);
      if (fn === "job_fail") failed.push(String(args!.p_error));
      return Promise.resolve(null as T);
    },
    upload: () => Promise.resolve(),
  };
  assertEquals(await drainRequests(db, () => {}), 1);
  assertEquals(failed, ["Die gezeichnete Fläche fehlt."]);
});
