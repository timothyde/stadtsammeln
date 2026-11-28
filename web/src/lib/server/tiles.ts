// Kacheln für die Karten der Web-App. Die Web-App rechnet kein Raster: Sie zeichnet die Sechsecke
// aus der Vorschau des Jobs (Schlüssel „q,r“ im globalen Raster, ältere Vorschauen um den Mittelpunkt) oder aus
// den Umrissen im Speicher und färbt sie mit dem öffentlichen Stand aus Postgres.

import { gridForTiles, parseKey } from "../../../../supabase/functions/_shared/grid.ts";
import { tileFill } from "$lib/format";

type PreviewTile = { tile_key: string; name?: string; playable: boolean; lat?: number; lon?: number };

const round = (ring: number[][]) => ring.map(([x, y]) => [Math.round(x * 1e6) / 1e6, Math.round(y * 1e6) / 1e6]);

/** Vorschau einer Anfrage: spielbare Kacheln lila, übrige grau. */
export function previewGeoJson(tiles: PreviewTile[] | null, center: { lat: number; lon: number } | null, edge: number) {
  if (!tiles?.length || !center) return { type: "FeatureCollection", features: [] };
  const grid = gridForTiles(tiles, center, edge);
  return {
    type: "FeatureCollection",
    features: tiles.map((t) => ({
      type: "Feature",
      properties: { fill: t.playable ? "#7F77DD" : "#D9D6CC", name: t.name ?? "" },
      geometry: { type: "Polygon", coordinates: [round(grid.outline(parseKey(t.tile_key)))] },
    })),
  };
}

type Outline = { type: string; features: { properties: { tile_key: string }; geometry: unknown }[] };
type State = { k: string; s: string; c?: string; p?: string; l?: number };

/** Umrisse aus dem Speicher mit dem öffentlichen Stand (challenge_page_map) eingefärbt. */
export function stateGeoJson(outline: Outline, states: State[]) {
  const byKey = new Map(states.map((s) => [s.k, s]));
  return {
    type: "FeatureCollection",
    features: outline.features.map((f) => {
      const s = byKey.get(f.properties.tile_key);
      return {
        type: "Feature",
        properties: { fill: s ? tileFill(s.s, s.c, s.p, s.l) : tileFill("open") },
        geometry: f.geometry,
      };
    }),
  };
}
