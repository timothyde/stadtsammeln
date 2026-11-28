// Grenzen und Orte aus der Ausgabe von `osmium export` (osm/aufbereiten.sh) als TSV für die
// Ladetabellen osm.load_boundary und osm.load_place (supabase/migrations/20261128160000_osm.sql).
//
//   deno run -A osm/grenzen.ts <grenzen.geojsonseq> <grenzen.tsv> <orte.tsv>

const [input, outBoundaries, outPlaces] = Deno.args;
if (!input || !outBoundaries || !outPlaces) {
  console.error("Aufruf: grenzen.ts <grenzen.geojsonseq> <grenzen.tsv> <orte.tsv>");
  Deno.exit(2);
}

const tsv = (s: string | number | null | undefined) =>
  s === null || s === undefined || s === "" ? "\\N" : String(s).replace(/\\/g, "\\\\").replace(/\t/g, "\\t").replace(/\n/g, "\\n").replace(/\r/g, "\\r");

// Koordinaten auf 7 Nachkommastellen (etwa 1 cm), das hält die Dateien klein.
const roundCoords = (c: unknown): unknown => Array.isArray(c) ? (typeof c[0] === "number" ? c.map((x: number) => Math.round(x * 1e7) / 1e7) : c.map(roundCoords)) : c;

const b = await Deno.open(outBoundaries, { write: true, create: true, truncate: true });
const p = await Deno.open(outPlaces, { write: true, create: true, truncate: true });
const bw = b.writable.getWriter();
const pw = p.writable.getWriter();
const enc = new TextEncoder();
let boundaries = 0, places = 0;
let rest = "";
const file = await Deno.open(input);
const handle = async (line: string) => {
  if (!line) return;
  const f = JSON.parse(line.charCodeAt(0) === 0x1e ? line.slice(1) : line);
  const t = f.properties ?? {};
  const g = f.geometry;
  if (!g) return;
  if (g.type === "Point") {
    if (!t.name || !["city", "town", "village", "suburb", "quarter"].includes(t.place)) return;
    await pw.write(enc.encode(`${tsv(t.name.trim())}\t${tsv(t.place)}\t${g.coordinates[0]}\t${g.coordinates[1]}\n`));
    places++;
    return;
  }
  if (g.type !== "Polygon" && g.type !== "MultiPolygon") return;
  if (t["@type"] !== "relation") return;
  const boundary = t.boundary;
  if (boundary !== "administrative" && boundary !== "postal_code") return;
  const level = boundary === "administrative" ? Number(t.admin_level) : null;
  if (boundary === "administrative" && !(level !== null && level >= 4 && level <= 10)) return;
  const geojson = JSON.stringify({ type: g.type, coordinates: roundCoords(g.coordinates) });
  await bw.write(enc.encode([
    t["@id"], level, boundary, t.name, t["de:amtlicher_gemeindeschluessel"], t["de:regionalschluessel"], t.postal_code, geojson,
  ].map(tsv).join("\t") + "\n"));
  boundaries++;
};
for await (const chunk of file.readable.pipeThrough(new TextDecoderStream())) {
  const parts = (rest + chunk).split("\n");
  rest = parts.pop() ?? "";
  for (const line of parts) await handle(line);
}
await handle(rest);
await bw.close();
await pw.close();
console.error(`grenzen: ${boundaries} Grenzen, ${places} Orte`);
