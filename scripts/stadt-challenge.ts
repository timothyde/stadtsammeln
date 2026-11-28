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

import { areaGeoJson, areaTiles, fetchZone, findCenter, reach as areaReach } from "../supabase/functions/_shared/area.ts";
import { tilesGeoJson } from "../supabase/functions/_shared/osm.ts";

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
const osmDate = typeof rules.osm_date === "string" ? rules.osm_date : null;
const edge = Number(rules.tile_edge_m);
if (!Number.isFinite(edge) || edge < 30 || edge > 300) fail("Die Kantenlänge der Kacheln braucht 30 bis 300 m.");

// Stadtgrenze und Mittelpunkt wie im Anlege-Job der Web-App (supabase/functions/_shared/area.ts).
let zone;
try {
  zone = await fetchZone({ kind: "municipality", ags, name: "" }, osmDate);
} catch (e) {
  fail((e as Error).message);
}
const city = zone.name;
const { center, place } = await findCenter(zone.area, city, osmDate);
const reach = areaReach(center, zone.area);

console.error(`${city}: Grenze bis ${(reach / 1000).toFixed(1)} km vom Mittelpunkt (${place ? "Ort" : "Mitte der Grenze"}). Frage OpenStreetMap …`);
const { tiles, grid, elements } = await areaTiles(zone.area, center, rules);
console.error(`${elements} Elemente aus OpenStreetMap, Kacheln gerechnet.`);
const playable = tiles.filter((t) => t.playable);
if (!playable.length) fail("Keine spielbaren Kacheln im Gebiet.");
const area = areaGeoJson(zone.area);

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

