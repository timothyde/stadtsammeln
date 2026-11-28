// Erzeugt src/lib/server/gemeinden.json: alle Kommunen in Deutschland mit Gemeindeschlüssel,
// Name und Kreis aus OpenStreetMap (Overpass, nur Tags, keine Geometrie). Einmal ausführen und
// committen; neu bei Gebietsreformen.
//
//   node scripts/gemeinden.mjs

import { writeFileSync } from "node:fs";

const query = `[out:csv(::id, "de:amtlicher_gemeindeschluessel", "de:regionalschluessel", name, admin_level; true; "\\t")][timeout:180];
area["ISO3166-1"="DE"][admin_level=2]->.de;
relation(area.de)["boundary"="administrative"]["admin_level"~"^(4|5|6|7|8)$"]["de:amtlicher_gemeindeschluessel"];
out;`;

const endpoints = ["https://overpass-api.de/api/interpreter", "https://maps.mail.ru/osm/tools/overpass/api/interpreter"];
let text = null;
for (const url of endpoints) {
  try {
    const res = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded", "User-Agent": "stadtsammeln-web/0.1 (AGPL)" },
      body: "data=" + encodeURIComponent(query),
    });
    if (res.ok) {
      text = await res.text();
      break;
    }
    console.error(url, res.status);
  } catch (e) {
    console.error(url, e.message);
  }
}
if (!text) process.exit(1);

const rows = text.trim().split("\n").slice(1).map((l) => l.split("\t"));
const kreise = new Map();
const out = new Map();
for (const [id, ags, rs, name, level] of rows) {
  if (/^[0-9]{5}$/.test(ags) || (/^[0-9]{5}$/.test(rs) && !/^[0-9]{8}$/.test(ags))) kreise.set(ags.length === 5 ? ags : rs, name);
}
for (const [id, ags, , name, level] of rows) {
  if (!/^[0-9]{8}$/.test(ags) || !name) continue;
  // Kreisfreie Städte haben eine Grenze als Kreis (Stufe 6) und eine als Gemeinde; eine genügt.
  if (out.has(ags) && Number(out.get(ags).level) >= Number(level)) continue;
  out.set(ags, { ags, name, level: Number(level), relation: Number(id) });
}
const list = [...out.values()]
  .map((g) => ({ ags: g.ags, name: g.name, kreis: kreise.get(g.ags.slice(0, 5)) ?? null, relation: g.relation }))
  .sort((a, b) => a.name.localeCompare(b.name, "de"));
writeFileSync(new URL("../src/lib/server/gemeinden.json", import.meta.url), JSON.stringify(list));
console.log(`${list.length} Kommunen, ${kreise.size} Kreise`);
