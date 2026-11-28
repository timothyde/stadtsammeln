// Regeln für die Kacheln aus OpenStreetMap: Lage (Zahl der Orte), bebaut und Namen. Gerechnet wird
// vorab für das globale Raster (osm/kacheln.ts), beim Anlegen nur noch, was von der Challenge abhängt
// (tiles.ts). Die Regeln (Lagefaktor, Topf) rechnet Postgres.
//
// Namen nach „Entschieden nach dem Prototyp“ im Gamification-Konzept:
// (1) auffälligster benannter Ort (Spielplatz, Haltestelle, Schule, Platz, Park),
// (2) sonst Kreuzung oder Straße mit dem längsten Abschnitt in der Kachel,
// (3) sonst „Kachel bei …“ mit der nächsten Straße. Nie Hausnummern (addr:* wird nicht gelesen).

import { HexGrid, type LatLon, parseKey } from "./grid.ts";

export type { LatLon };

export type TileOut = {
  tile_key: string;
  lat: number;
  lon: number;
  name: string;
  playable: boolean;
  poi_count: number;
};

const EARTH = 6371008.8;
const rad = (d: number) => (d * Math.PI) / 180;
const deg = (r: number) => (r * 180) / Math.PI;

export function distance(a: LatLon, b: LatLon): number {
  const dLat = rad(b.lat - a.lat);
  const dLon = rad(b.lon - a.lon);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLon / 2) ** 2;
  return 2 * EARTH * Math.asin(Math.sqrt(h));
}

function destination(c: LatLon, bearing: number, meters: number): LatLon {
  const d = meters / EARTH;
  const lat1 = rad(c.lat);
  const lon1 = rad(c.lon);
  const lat2 = Math.asin(Math.sin(lat1) * Math.cos(d) + Math.cos(lat1) * Math.sin(d) * Math.cos(bearing));
  const lon2 = lon1 + Math.atan2(Math.sin(bearing) * Math.sin(d) * Math.cos(lat1), Math.cos(d) - Math.sin(lat1) * Math.sin(lat2));
  return { lat: deg(lat2), lon: deg(lon2) };
}

/** Kreis als GeoJSON-Polygon mit 72 Ecken, [lon, lat]. */
export function circlePolygon(c: LatLon, radius: number): number[][][] {
  const ring: number[][] = [];
  for (let i = 0; i < 72; i++) {
    const p = destination(c, (i / 72) * 2 * Math.PI, radius);
    ring.push([p.lon, p.lat]);
  }
  ring.push(ring[0]);
  return [ring];
}

export const STREETS = "primary|secondary|tertiary|unclassified|residential|living_street|pedestrian|service|footway|path|track|cycleway|road";

export type Category = "playground" | "stop" | "school" | "square" | "park" | "locality" | "nature";
export const PRIORITY: Category[] = ["playground", "stop", "school", "square", "park", "locality", "nature"];

export function category(t: Record<string, string>): Category | null {
  if (t.leisure === "playground") return "playground";
  if (t.highway === "bus_stop" || ["tram_stop", "halt", "station"].includes(t.railway ?? "")) return "stop";
  if (t.amenity === "school") return "school";
  if (t.place === "square") return "square";
  if (t.leisure === "park") return "park";
  if (["locality", "hamlet", "neighbourhood", "quarter"].includes(t.place ?? "")) return "locality";
  if (t.natural || t.landuse === "forest") return t.name ? "nature" : null;
  return null;
}

/** Zählt für den Lagefaktor: Haltestellen, Geschäfte, Gastronomie, Schulen, Spiel- und Grillplätze. */
export function countsForLocation(t: Record<string, string>): boolean {
  if (t.highway === "bus_stop") return true;
  if (["tram_stop", "halt", "station"].includes(t.railway ?? "")) return true;
  if (t.shop) return true;
  if (["restaurant", "cafe", "fast_food", "bar", "pub", "biergarten", "ice_cream", "school", "bbq"].includes(t.amenity ?? "")) return true;
  if (t.leisure === "playground") return true;
  return false;
}

const SUFFIXES = ["straße", "strasse", "weg", "gasse", "allee", "ring", "pfad", "damm"];

export function corner(a: string, b: string): string {
  const [x, y] = [a, b].sort((p, q) => p.localeCompare(q, "de"));
  for (const s of SUFFIXES) {
    if (x.toLowerCase().endsWith(s) && y.toLowerCase().endsWith(s) && x.length > s.length && !x.includes(" ")) {
      // „Paul-Gerhardt-Straße“ endet schon auf einen Bindestrich: „Ecke Paul-Gerhardt-/Selmer Landstraße“.
      return `Ecke ${x.slice(0, x.length - s.length).replace(/-$/, "")}-/${y}`;
    }
  }
  return `Ecke ${x} / ${y}`;
}

export function placeName(cat: Category, name: string | undefined, street: string | undefined): string | null {
  const clean = name?.trim();
  switch (cat) {
    case "playground":
      if (clean) return /spielplatz/i.test(clean) ? clean : `Spielplatz ${clean}`;
      return street ? `Spielplatz ${street}` : null;
    case "stop":
      return clean ? (/haltestelle/i.test(clean) ? clean : `Haltestelle ${clean}`) : null;
    default:
      return clean ?? null;
  }
}

export const BUILT_LANDUSE = ["residential", "commercial", "retail", "village_green", "recreation_ground", "religious", "education", "construction"];
export const BLOCKED_LANDUSE = ["railway", "industrial", "quarry", "landfill", "military", "cemetery"];

const SECTORS = ["Nord", "Nordost", "Ost", "Südost", "Süd", "Südwest", "West", "Nordwest"];

/** Gleiche Namen bekommen die Himmelsrichtung vom Mittelpunkt der Challenge, bei Bedarf den Abstand. */
export function disambiguate(tiles: TileOut[], center: LatLon) {
  const groups = new Map<string, TileOut[]>();
  for (const t of tiles) groups.set(t.name, [...(groups.get(t.name) ?? []), t]);
  for (const [name, list] of groups) {
    if (list.length < 2) continue;
    for (const t of list) {
      if (distance(center, t) < 100) {
        t.name = `${name} · Mitte`;
        continue;
      }
      const y = Math.sin(rad(t.lon - center.lon)) * Math.cos(rad(t.lat));
      const x = Math.cos(rad(center.lat)) * Math.sin(rad(t.lat)) -
        Math.sin(rad(center.lat)) * Math.cos(rad(t.lat)) * Math.cos(rad(t.lon - center.lon));
      const bearing = (deg(Math.atan2(y, x)) + 360) % 360;
      t.name = `${name} · ${SECTORS[Math.round(bearing / 45) % 8]}`;
    }
  }
  // Liegen zwei gleichnamige Kacheln in derselben Richtung, entscheidet der Abstand.
  const again = new Map<string, TileOut[]>();
  for (const t of tiles) again.set(t.name, [...(again.get(t.name) ?? []), t]);
  for (const [name, list] of again) {
    if (list.length < 2) continue;
    for (const t of list) t.name = `${name}, ${Math.round(distance(center, t) / 10) * 10} m`;
  }
  const seen = new Map<string, number>();
  for (const t of tiles) {
    const n = (seen.get(t.name) ?? 0) + 1;
    seen.set(t.name, n);
    if (n > 1) t.name = `${t.name} (${n})`;
  }
}

/** Umrisse der spielbaren Kacheln für die Karte. */
export function tilesGeoJson(tiles: TileOut[], grid: HexGrid): string {
  return JSON.stringify({
    type: "FeatureCollection",
    features: tiles.filter((t) => t.playable).map((t) => ({
      type: "Feature",
      properties: { tile_key: t.tile_key },
      geometry: { type: "Polygon", coordinates: [grid.outline(parseKey(t.tile_key))] },
    })),
  });
}
