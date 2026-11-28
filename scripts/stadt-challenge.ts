// Legt eine Challenge für das Gebiet einer Kommune an: Stadtgrenze aus OpenStreetMap statt eines
// Kreises. Rechnet mit demselben Code wie die Edge Function create_challenge (grid.ts, osm.ts),
// läuft aber am Rechner, weil Overpass und das Raster für eine ganze Stadt länger brauchen, als
// eine Edge Function darf.
//
//   deno run --allow-net --allow-env scripts/stadt-challenge.ts [--probe] < body.json
//
// Mit --probe wird nur gerechnet und nichts angelegt: Ausgabe sind Mittelpunkt und Kacheln als JSON
// (mit Koordinaten, nur zum Weiterreichen in eine Pipe, nicht in Dateien oder Logs).
//
// Body wie bei create_challenge, nur mit Gemeindeschlüssel statt Mittelpunkt und Radius:
//   {name, ags, template?, overrides?, starts_at?, ends_at?, timezone?, visibility?}
// ags ist der amtliche Gemeindeschlüssel (Werne: 05978040). visibility ist "public" oder "invite",
// ohne Angabe gilt die Vorlage, sonst "invite". Der Mittelpunkt ist der Ort mit dem
// Namen der Kommune (place=town/city/village), sonst die Mitte der Grenze. radius_m der Challenge
// ist der größte Abstand vom Mittelpunkt zur Grenze, höchstens 5 km; die App braucht ihn nur für
// den Kartenausschnitt.
//
// Umgebung: SUPABASE_URL, SUPABASE_ANON_KEY, ADMIN_TOKEN (Zugangstoken eines Admins, für
// admin_create_challenge) und SUPABASE_SERVICE_ROLE_KEY (Umrisse in den Speicher).
// Ausgabe wie create_challenge, ohne Koordinaten: {id, invite_code, tiles, playable, named, ...}.

import { HexGrid, type LatLon } from "../supabase/functions/_shared/grid.ts";
import { buildTiles, distance, fetchOverpass, type OsmElement, overpassQuery, tilesGeoJson } from "../supabase/functions/_shared/osm.ts";

type Body = {
  name?: string;
  ags?: string;
  template?: string;
  overrides?: Record<string, unknown>;
  starts_at?: string;
  ends_at?: string;
  timezone?: string;
  visibility?: string;
};

function env(name: string): string {
  const v = Deno.env.get(name);
  if (!v) throw new Error(`Umgebungsvariable fehlt: ${name}`);
  return v;
}

function fail(message: string): never {
  console.error(message);
  Deno.exit(1);
}

const body: Body = JSON.parse(await new Response(Deno.stdin.readable).text());
const name = (body.name ?? "").trim();
const ags = (body.ags ?? "").trim();
const template = body.template ?? "kommune_21";
if (name.length < 3) fail("Der Name braucht mindestens 3 Zeichen.");
if (!/^[0-9]{8}$/.test(ags)) fail("Der Gemeindeschlüssel braucht 8 Ziffern.");
if (body.visibility !== undefined && body.visibility !== "public" && body.visibility !== "invite") {
  fail('visibility ist "public" oder "invite".');
}

const probe = Deno.args.includes("--probe");
const url = env("SUPABASE_URL");
const anon = env("SUPABASE_ANON_KEY");
const token = env("ADMIN_TOKEN");
const service = probe ? "" : env("SUPABASE_SERVICE_ROLE_KEY");

// Regeln wie in admin_create_challenge: Vorlage, einzelne Werte überschrieben.
const tplRes = await fetch(`${url}/rest/v1/rule_templates?key=eq.${encodeURIComponent(template)}&select=key,rules`, {
  headers: { apikey: anon, Authorization: `Bearer ${token}` },
});
const tpl = (await tplRes.json()) as { key: string; rules: Record<string, unknown> }[];
if (!tplRes.ok || !Array.isArray(tpl) || tpl.length !== 1) fail("Unbekannte Vorlage.");
const rules = { ...tpl[0].rules, ...(body.overrides ?? {}) };
const mode = rules.tiles === "built" ? "built" : "all";
const osmDate = typeof rules.osm_date === "string" ? rules.osm_date : null;
const edge = Number(rules.tile_edge_m);
if (!Number.isFinite(edge) || edge < 30 || edge > 300) fail("Die Kantenlänge der Kacheln braucht 30 bis 300 m.");
const date = osmDate ? `[date:"${osmDate}T00:00:00Z"]` : "";

// Stadtgrenze: Relation mit dem Gemeindeschlüssel, Außen- und Innenringe aus den Wegen.
const boundary = await fetchOverpass(
  `[out:json][timeout:90]${date};
relation["boundary"="administrative"]["de:amtlicher_gemeindeschluessel"="${ags}"];
out geom;`,
  120000,
);
if (boundary.length !== 1) fail(`Grenze zu ${ags}: ${boundary.length} Relationen statt einer.`);
const relation = boundary[0];
const city = relation.tags?.name ?? ags;

type Ring = LatLon[];
const same = (a: LatLon, b: LatLon) => Math.abs(a.lat - b.lat) < 1e-9 && Math.abs(a.lon - b.lon) < 1e-9;
function rings(role: string): Ring[] {
  const parts = (relation.members ?? [])
    .filter((m) => m.type === "way" && m.role === role && m.geometry && m.geometry.length > 1)
    .map((m) => m.geometry!.map((p) => ({ lat: p.lat, lon: p.lon })));
  const out: Ring[] = [];
  while (parts.length) {
    let ring = parts.shift()!;
    while (!same(ring[0], ring[ring.length - 1])) {
      const end = ring[ring.length - 1];
      const i = parts.findIndex((g) => same(g[0], end) || same(g[g.length - 1], end));
      if (i < 0) fail(`Grenze von ${city} ist nicht geschlossen.`);
      const g = parts.splice(i, 1)[0];
      ring = ring.concat(same(g[0], end) ? g.slice(1) : g.reverse().slice(1));
    }
    out.push(ring);
  }
  return out;
}
const outer = rings("outer");
const inner = rings("inner");
if (!outer.length) fail(`Grenze von ${city} hat keine Außenringe.`);

function inRing(p: LatLon, ring: Ring): boolean {
  let inside = false;
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const a = ring[i], b = ring[j];
    if ((a.lat > p.lat) !== (b.lat > p.lat) && p.lon < ((b.lon - a.lon) * (p.lat - a.lat)) / (b.lat - a.lat) + a.lon) {
      inside = !inside;
    }
  }
  return inside;
}
const inArea = (p: LatLon) => outer.some((r) => inRing(p, r)) && !inner.some((r) => inRing(p, r));

const all = outer.flat();
const box: [number, number, number, number] = [
  Math.min(...all.map((p) => p.lat)),
  Math.min(...all.map((p) => p.lon)),
  Math.max(...all.map((p) => p.lat)),
  Math.max(...all.map((p) => p.lon)),
];
const pad = 0.002; // gut 150 m, damit Straßen und Flächen am Rand vollständig sind
const bb: [number, number, number, number] = [box[0] - pad, box[1] - pad, box[2] + pad, box[3] + pad];

// Mittelpunkt: der Ort mit dem Namen der Kommune, sonst die Mitte der Grenze.
const places = await fetchOverpass(
  `[out:json][timeout:60]${date};
node["place"~"^(city|town|village)$"]["name"="${city.replace(/"/g, '\\"')}"](${bb.map((x) => x.toFixed(6)).join(",")});
out;`,
  90000,
);
const mid = { lat: (box[0] + box[2]) / 2, lon: (box[1] + box[3]) / 2 };
const place = places.filter((e) => e.lat !== undefined && inArea({ lat: e.lat!, lon: e.lon! }))
  .sort((a, b) => distance(mid, { lat: a.lat!, lon: a.lon! }) - distance(mid, { lat: b.lat!, lon: b.lon! }))[0];
const center: LatLon = place ? { lat: place.lat!, lon: place.lon! } : mid;
const reach = Math.max(...all.map((p) => distance(center, p)));

// Kacheln: Raster um den Mittelpunkt, nur mit Mittelpunkt in der Stadtgrenze.
const grid = new HexGrid(center, edge);
console.error(`${city}: Grenze mit ${all.length} Punkten, bis ${(reach / 1000).toFixed(1)} km vom Mittelpunkt (${place ? "Ort" : "Mitte der Grenze"}). Frage OpenStreetMap …`);
const query = overpassQuery(bb, osmDate, mode === "built").replace("[timeout:25]", "[timeout:240]");
const elements: OsmElement[] = await fetchOverpass(query, 300000);
console.error(`${elements.length} Elemente aus OpenStreetMap, rechne Kacheln …`);
const tiles = buildTiles(center, reach + edge, elements, mode, grid, inArea);
const playable = tiles.filter((t) => t.playable);
if (!playable.length) fail("Keine spielbaren Kacheln im Gebiet.");

// GeoJSON für die Fläche der Challenge, [lon, lat].
const toGeo = (r: Ring) => r.map((p) => [p.lon, p.lat]);
const area = outer.length === 1
  ? { type: "Polygon", coordinates: [toGeo(outer[0]), ...inner.map(toGeo)] }
  : { type: "MultiPolygon", coordinates: outer.map((o) => [toGeo(o), ...inner.filter((i) => inRing(i[0], o)).map(toGeo)]) };

console.error(`${tiles.length} Kacheln, ${playable.length} spielbar.`);
if (probe) {
  console.log(JSON.stringify({ city, center, reach_m: Math.round(reach), tiles }));
  Deno.exit(0);
}
console.error("Lege die Challenge an …");
const rpc = await fetch(`${url}/rest/v1/rpc/admin_create_challenge`, {
  method: "POST",
  headers: { apikey: anon, Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
  body: JSON.stringify({
    p: {
      name,
      template,
      overrides: body.overrides ?? {},
      center,
      radius_m: Math.max(300, Math.min(5000, Math.round(reach))),
      area,
      starts_at: body.starts_at ?? null,
      ends_at: body.ends_at ?? null,
      timezone: body.timezone ?? "Europe/Berlin",
      // Ohne das Feld nimmt admin_create_challenge die Vorlage oder "invite". So entstand die
      // Demo Werne als invite, obwohl scripts/demo.sh "public" schickt.
      visibility: body.visibility ?? null,
      osm_date: osmDate,
      osm_fetched_at: new Date().toISOString(),
      tiles,
    },
  }),
});
const created = await rpc.json();
if (!rpc.ok) fail("admin_create_challenge: " + (created?.message ?? JSON.stringify(created)));

const upload = await fetch(`${url}/storage/v1/object/tiles/${created.id}.geojson`, {
  method: "POST",
  headers: { apikey: service, Authorization: `Bearer ${service}`, "Content-Type": "application/geo+json", "x-upsert": "true" },
  body: tilesGeoJson(tiles, grid),
});
const named = playable.filter((t) => !t.name.startsWith("Kachel ")).length;
console.log(JSON.stringify({
  ...created,
  city,
  named,
  osm: true,
  reach_m: Math.round(reach),
  ...(upload.ok ? {} : { warning: "Umrisse nicht gespeichert: " + (await upload.text()) }),
}));

