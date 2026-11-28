// Eine Arbeit des Anlege-Jobs: Vorschau, Anlegen oder Umrisse (unterlagen/web.md, „Anlegen nach
// der Freigabe“). Rechnet mit supabase/functions/_shared (grid.ts, tiles.ts, area.ts) wie
// scripts/stadt-challenge.ts und die Edge Function create_challenge. Grenzen und Kacheln kommen aus
// den eigenen Daten aus OpenStreetMap in Postgres (osm/README.md), nicht mehr von Overpass.
//
// Ins Log kommen nur Kennung, Aufgabe und Zahlen, nie Koordinaten oder Kontaktdaten.

import {
  type Area,
  areaFromGeoJson,
  areaGeoJson,
  areaTiles,
  countCells,
  fetchZone,
  middle,
  reach,
  type Zone,
} from "../../supabase/functions/_shared/area.ts";
import { gridForTiles, type LatLon } from "../../supabase/functions/_shared/grid.ts";
import { circlePolygon, tilesGeoJson, type TileOut } from "../../supabase/functions/_shared/osm.ts";
import { osmStand, type Rpc } from "../../supabase/functions/_shared/tiles.ts";

export const TILES_MAX = 12000;

export type Job = {
  id: string;
  version: string;
  task: "preview" | "create" | "tiles";
  attempt: number;
  area_kind: "municipality" | "district" | "postal_code" | "circle" | "drawn" | null;
  zones: Record<string, unknown>[];
  drawn: { type: string; coordinates: unknown } | null;
  circle: { lat: number; lon: number; radius_m: number } | null;
  municipality: string | null;
  rules: Record<string, unknown>;
  center: LatLon | null;
  tile_edge_m: number;
  tiles: TileOut[] | null;
  challenge_id: string | null;
};

export interface Db {
  rpc<T = unknown>(fn: string, args?: Record<string, unknown>): Promise<T>;
  upload(bucket: string, path: string, body: string, contentType: string): Promise<void>;
}

export type Log = (line: string) => void;

const short = (id: string) => id.slice(0, 8);
const rpcOf = (db: Db): Rpc => (fn, args) => db.rpc(fn, args);

/** Zonen der Anfrage in das Format von area.ts. */
export function toZones(kind: Job["area_kind"], zones: Record<string, unknown>[]): Zone[] {
  return zones.map((z) => {
    if (kind === "municipality") return { kind, ags: String(z.ags), name: String(z.name ?? "") };
    if (kind === "district") {
      return { kind, relation: Number(z.relation), name: String(z.name ?? ""), municipality: z.municipality as string | undefined };
    }
    if (kind === "postal_code") return { kind, postal_code: String(z.postal_code), name: z.name as string | undefined };
    throw new Error("Zonen gibt es nur für Kommune, Stadtteil und Postleitzahl.");
  });
}

/** Fläche, Mittelpunkt und Name des Mittelpunkts für eine Anfrage. */
export async function resolveArea(db: Db, job: Job): Promise<{ area: Area; center: LatLon; centerName: string | null }> {
  if (job.area_kind === "drawn") {
    if (!job.drawn) throw new Error("Die gezeichnete Fläche fehlt.");
    return { area: areaFromGeoJson(job.drawn), center: middle(areaFromGeoJson(job.drawn)), centerName: null };
  }
  if (job.area_kind === "circle") {
    if (!job.circle) throw new Error("Der Kreis fehlt.");
    const c = { lat: job.circle.lat, lon: job.circle.lon };
    return { area: areaFromGeoJson({ type: "Polygon", coordinates: circlePolygon(c, job.circle.radius_m) }), center: c, centerName: null };
  }
  const zones = toZones(job.area_kind, job.zones ?? []);
  if (!zones.length) throw new Error("Die Anfrage hat keine Zonen.");
  const area: Area = [];
  const names: string[] = [];
  const centers: (LatLon | null)[] = [];
  for (const z of zones) {
    const found = await fetchZone(rpcOf(db), z);
    area.push(...found.area);
    names.push(found.name);
    centers.push(found.center);
  }
  // Kommune: der Ort mit dem Namen der (ersten) Kommune. Stadtteile und Postleitzahlen: Mitte der Fläche.
  if (job.area_kind === "municipality") {
    const name = (zones[0] as { name: string }).name || names[0];
    return { area, center: centers[0] ?? middle(area), centerName: name };
  }
  const first = zones[0];
  const label = first.kind === "district" ? first.name : first.kind === "postal_code" ? (first.name ?? first.postal_code) : names[0];
  return { area, center: middle(area), centerName: zones.length > 1 ? `${label} und ${zones.length - 1} weitere` : label };
}

export async function runPreview(db: Db, job: Job, log: Log): Promise<void> {
  const { area, center, centerName } = await resolveArea(db, job);
  const set = await db.rpc<{ stale: boolean; area_km2?: number }>("job_set_area", {
    p_request: job.id, p_version: job.version, p_area: areaGeoJson(area), p_center: center, p_center_name: centerName,
  });
  if (set.stale) {
    log(`Vorschau ${short(job.id)}: veraltet, wird neu geholt`);
    return;
  }
  const edge = Number(job.rules.tile_edge_m);
  const reachM = Math.round(reach(center, area));
  const count = countCells(area);
  const stand = await osmStand(rpcOf(db));
  const base = {
    tile_edge_m: edge,
    reach_m: reachM,
    area_km2: set.area_km2 ?? null,
    osm_date: stand.extract_date,
    grid: "global",
  };
  if (count.all > TILES_MAX) {
    await db.rpc("job_set_preview", {
      p_request: job.id, p_version: job.version,
      p_preview: { ...base, tiles: count.all, playable: count.inner, osm: false, too_large: true }, p_tiles: [],
    });
    log(`Vorschau ${short(job.id)}: zu groß, ${count.all} Kacheln samt Ring`);
    return;
  }
  const { tiles, stored } = await areaTiles(rpcOf(db), area, center, job.rules);
  const playable = tiles.filter((t) => t.playable);
  const named = playable.filter((t) => !t.name.startsWith("Kachel ")).length;
  const res = await db.rpc<{ stale: boolean }>("job_set_preview", {
    p_request: job.id, p_version: job.version,
    p_preview: { ...base, osm: true, named, stored }, p_tiles: tiles,
  });
  log(`Vorschau ${short(job.id)}: ${tiles.length} Kacheln, ${playable.length} spielbar, ${named} mit Namen${res.stale ? " (veraltet)" : ""}`);
}

export async function runCreate(db: Db, job: Job, log: Log): Promise<void> {
  const res = await db.rpc<{ stale: boolean; challenge_id?: string; status?: string }>("job_create_challenge", {
    p_request: job.id, p_version: job.version,
  });
  log(res.stale ? `Anlegen ${short(job.id)}: veraltet` : `Anlegen ${short(job.id)}: Challenge ${short(res.challenge_id!)} (${res.status})`);
}

export async function runTiles(db: Db, job: Job, log: Log): Promise<void> {
  if (!job.center || !job.tiles?.length || !job.challenge_id) throw new Error("Mittelpunkt, Kacheln oder Challenge fehlen.");
  const grid = gridForTiles(job.tiles, job.center, job.tile_edge_m);
  await db.upload("tiles", `${job.challenge_id}.geojson`, tilesGeoJson(job.tiles, grid), "application/geo+json");
  await db.rpc("job_tiles_done", { p_request: job.id, p_version: job.version });
  log(`Umrisse ${short(job.id)}: ${job.tiles.filter((t) => t.playable).length} Kacheln im Speicher`);
}

/** Holt und erledigt Arbeit, bis keine mehr da ist. Gibt die Zahl der Arbeiten zurück. */
export async function drainRequests(db: Db, log: Log, max = 20): Promise<number> {
  let done = 0;
  while (done < max) {
    const job = await db.rpc<Job | null>("job_next_request");
    if (!job) break;
    done++;
    try {
      if (job.task === "preview") await runPreview(db, job, log);
      else if (job.task === "create") await runCreate(db, job, log);
      else await runTiles(db, job, log);
    } catch (e) {
      const message = (e as Error).message;
      log(`${job.task} ${short(job.id)}: Fehler im Versuch ${job.attempt}: ${message}`);
      await db.rpc("job_fail", { p_request: job.id, p_error: message });
    }
  }
  return done;
}
