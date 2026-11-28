<script lang="ts">
  // Karte mit Grundkarte: im Betrieb der Stil „positron“ von OpenFreeMap wie in der App (PUBLIC_BASEMAP
  // ist dann eine https-Adresse), in der Entwicklung oder später eigene PMTiles mit Glyphen und Sprites
  // vom eigenen Server (PUBLIC_BASEMAP ist ein Pfad). Zeigt ein Gebiet,
  // Kacheln (Sechsecke mit Farbe in properties.fill) und optional einen Kreis. Im Modus „circle“ setzt
  // ein Tippen den Mittelpunkt, im Modus „draw“ zeichnet Terra Draw ein Polygon.
  // Koordinaten gehen nie in die URL und nie ins Log.
  import "maplibre-gl/dist/maplibre-gl.css";
  import { onMount } from "svelte";
  import { env } from "$env/dynamic/public";

  type Geo = { type: string; [k: string]: unknown };
  type LatLon = { lat: number; lon: number };

  let {
    area = null,
    tiles = null,
    tilesUrl = null,
    circle = null,
    drawn = null,
    bbox = null,
    mode = "view",
    label = "Karte",
    tall = false,
    oncircle,
    ondraw,
  }: {
    area?: Geo | null;
    tiles?: Geo | null;
    /** Kacheln von einem Endpunkt der Web-App nachladen (große Mengen, nicht im HTML). */
    tilesUrl?: string | null;
    circle?: { lat: number; lon: number; radius_m: number } | null;
    drawn?: Geo | null;
    bbox?: [number, number, number, number] | null;
    mode?: "view" | "circle" | "draw";
    label?: string;
    tall?: boolean;
    oncircle?: (p: LatLon) => void;
    ondraw?: (g: Geo | null) => void;
  } = $props();

  let el: HTMLDivElement;
  // deno-lint-ignore no-explicit-any
  let map: any = null;
  // deno-lint-ignore no-explicit-any
  let draw: any = null;
  let loaded = $state(false);
  let failed = $state(false);

  const EMPTY = { type: "FeatureCollection", features: [] };

  function circleGeo(c: { lat: number; lon: number; radius_m: number }) {
    const pts: number[][] = [];
    const dLat = c.radius_m / 111320;
    const dLon = dLat / Math.cos((c.lat * Math.PI) / 180);
    for (let i = 0; i <= 64; i++) {
      const a = (i / 64) * 2 * Math.PI;
      pts.push([c.lon + dLon * Math.cos(a), c.lat + dLat * Math.sin(a)]);
    }
    return {
      type: "FeatureCollection",
      features: [
        { type: "Feature", properties: {}, geometry: { type: "Polygon", coordinates: [pts] } },
        { type: "Feature", properties: { center: true }, geometry: { type: "Point", coordinates: [c.lon, c.lat] } },
      ],
    };
  }

  function asCollection(g: Geo | null) {
    if (!g) return EMPTY;
    if (g.type === "FeatureCollection") return g;
    if (g.type === "Feature") return { type: "FeatureCollection", features: [g] };
    return { type: "FeatureCollection", features: [{ type: "Feature", properties: {}, geometry: g }] };
  }

  function boundsOf(...gs: (Geo | null)[]): [number, number, number, number] | null {
    let w = 180, s = 90, e = -180, n = -90, any = false;
    const walk = (c: unknown) => {
      if (Array.isArray(c) && typeof c[0] === "number") {
        any = true;
        w = Math.min(w, c[0] as number); e = Math.max(e, c[0] as number);
        s = Math.min(s, c[1] as number); n = Math.max(n, c[1] as number);
      } else if (Array.isArray(c)) c.forEach(walk);
    };
    for (const g of gs) {
      if (!g) continue;
      const col = asCollection(g) as { features: { geometry: { coordinates: unknown } }[] };
      for (const f of col.features) walk(f.geometry?.coordinates);
    }
    return any ? [w, s, e, n] : null;
  }

  function fit() {
    if (!map) return;
    const b = bbox ?? boundsOf(area, tiles, drawn, circle ? (circleGeo(circle) as Geo) : null);
    if (b) map.fitBounds([[b[0], b[1]], [b[2], b[3]]], { padding: 32, duration: 0, maxZoom: 15 });
  }

  function setData(id: string, data: unknown) {
    const src = map?.getSource(id);
    if (src) src.setData(data);
  }

  onMount(() => {
    let destroyed = false;
    (async () => {
      try {
        const basemap = env.PUBLIC_BASEMAP || "/karte/dev.pmtiles";
        // Fertiger Stil eines fremden Dienstes; die Adresse muss auch in der CSP stehen (svelte.config.js).
        const external = basemap.startsWith("https://");
        const [{ default: maplibregl }, pm, basemaps] = await Promise.all([
          import("maplibre-gl"),
          external ? null : import("pmtiles"),
          external ? null : import("@protomaps/basemaps"),
        ]);
        if (destroyed) return;
        let style: unknown = basemap;
        if (pm && basemaps) {
          const g = globalThis as unknown as { __pmtiles?: boolean };
          if (!g.__pmtiles) {
            maplibregl.addProtocol("pmtiles", new pm.Protocol().tile);
            g.__pmtiles = true;
          }
          const origin = location.origin;
          style = {
            version: 8,
            glyphs: `${origin}/karte/fonts/{fontstack}/{range}.pbf`,
            sprite: `${origin}/karte/sprites/light`,
            sources: {
              protomaps: { type: "vector", url: `pmtiles://${origin}${basemap}`, attribution: "© OpenStreetMap-Mitwirkende" },
            },
            layers: basemaps.layers("protomaps", basemaps.namedFlavor("light"), { lang: "de" }),
          };
        }
        map = new maplibregl.Map({
          container: el,
          // deno-lint-ignore no-explicit-any
          style: style as any,
          center: [10.4, 51.2],
          zoom: 5,
          attributionControl: { compact: true },
          cooperativeGestures: false,
          dragRotate: false,
          pitchWithRotate: false,
        });
        map.touchZoomRotate.disableRotation();
        map.addControl(new maplibregl.NavigationControl({ showCompass: false }), "top-right");
        map.on("load", async () => {
          map.addSource("tiles", { type: "geojson", data: asCollection(tiles) });
          map.addLayer({ id: "tiles-fill", type: "fill", source: "tiles", paint: { "fill-color": ["coalesce", ["get", "fill"], "#7F77DD"], "fill-opacity": 0.85 } });
          map.addLayer({ id: "tiles-line", type: "line", source: "tiles", paint: { "line-color": "#ffffff", "line-width": 0.6, "line-opacity": 0.8 } });
          map.addSource("area", { type: "geojson", data: asCollection(area) });
          map.addLayer({ id: "area-fill", type: "fill", source: "area", paint: { "fill-color": "#7F77DD", "fill-opacity": tiles ? 0 : 0.3 } });
          map.addLayer({ id: "area-line", type: "line", source: "area", paint: { "line-color": "#534AB7", "line-width": 2 } });
          map.addSource("circle", { type: "geojson", data: circle ? circleGeo(circle) : EMPTY });
          map.addLayer({ id: "circle-fill", type: "fill", source: "circle", filter: ["==", "$type", "Polygon"], paint: { "fill-color": "#7F77DD", "fill-opacity": 0.45 } });
          map.addLayer({ id: "circle-line", type: "line", source: "circle", filter: ["==", "$type", "Polygon"], paint: { "line-color": "#534AB7", "line-width": 2 } });
          map.addLayer({ id: "circle-center", type: "circle", source: "circle", filter: ["==", "$type", "Point"], paint: { "circle-radius": 7, "circle-color": "#26215C", "circle-stroke-color": "#ffffff", "circle-stroke-width": 3 } });

          map.on("click", (e: { lngLat: { lat: number; lng: number } }) => {
            if (mode === "circle" && oncircle) oncircle({ lat: e.lngLat.lat, lon: e.lngLat.lng });
          });

          if (mode === "draw") {
            const [{ TerraDraw, TerraDrawPolygonMode, TerraDrawSelectMode }, { TerraDrawMapLibreGLAdapter }] = await Promise.all([
              import("terra-draw"),
              import("terra-draw-maplibre-gl-adapter"),
            ]);
            draw = new TerraDraw({
              adapter: new TerraDrawMapLibreGLAdapter({ map }),
              modes: [
                new TerraDrawPolygonMode({ styles: { fillColor: "#7F77DD", fillOpacity: 0.4, outlineColor: "#534AB7", outlineWidth: 2, closingPointColor: "#ffffff", closingPointOutlineColor: "#534AB7" } }),
                new TerraDrawSelectMode({ flags: { polygon: { feature: { draggable: true, coordinates: { midpoints: true, draggable: true, deletable: true } } } } }),
              ],
            });
            draw.start();
            if (drawn) {
              const geometry = drawn.type === "MultiPolygon"
                ? { type: "Polygon", coordinates: (drawn.coordinates as number[][][][])[0] }
                : drawn;
              draw.addFeatures([{ type: "Feature", properties: { mode: "polygon" }, geometry, id: crypto.randomUUID() }]);
              draw.setMode("select");
            } else {
              draw.setMode("polygon");
            }
            const emit = () => {
              const f = draw.getSnapshot().find((x: { geometry: { type: string } }) => x.geometry.type === "Polygon");
              ondraw?.(f ? f.geometry : null);
            };
            draw.on("finish", () => {
              emit();
              draw.setMode("select");
            });
            draw.on("change", (_ids: unknown, type: string) => {
              if (type === "update" || type === "delete") emit();
            });
          }
          loaded = true;
          fit();
          if (tilesUrl) {
            try {
              const res = await fetch(tilesUrl, { credentials: "same-origin" });
              if (res.ok) {
                const fc = await res.json();
                setData("tiles", fc);
                map.setPaintProperty("area-fill", "fill-opacity", fc.features?.length ? 0 : 0.3);
                if (!area && !bbox) {
                  const b = boundsOf(fc);
                  if (b) map.fitBounds([[b[0], b[1]], [b[2], b[3]]], { padding: 32, duration: 0, maxZoom: 15 });
                }
              }
            } catch {
              // Ohne Kacheln bleibt das Gebiet sichtbar.
            }
          }
        });
        map.on("error", (e: { error?: { message?: string } }) => {
          // Fehlende Grundkarte: Gebiet und Kacheln bleiben sichtbar.
          if (!loaded && /pmtiles|Failed to fetch/i.test(e.error?.message ?? "")) failed = true;
        });
      } catch {
        failed = true;
      }
    })();
    return () => {
      destroyed = true;
      draw?.stop();
      map?.remove();
    };
  });

  /** Für „Neu zeichnen“. */
  export function clearDrawing() {
    if (!draw) return;
    draw.clear();
    draw.setMode("polygon");
    ondraw?.(null);
  }

  $effect(() => {
    const t = tiles;
    if (loaded && !tilesUrl) {
      setData("tiles", asCollection(t));
      map.setPaintProperty("area-fill", "fill-opacity", t ? 0 : 0.3);
    }
  });
  $effect(() => {
    const a = area;
    if (loaded) {
      setData("area", asCollection(a));
      if (a) fit();
    }
  });
  $effect(() => {
    const c = circle;
    if (loaded) setData("circle", c ? circleGeo(c) : EMPTY);
  });
</script>

<div class="map" class:tall bind:this={el} role="region" aria-label={label}></div>
{#if failed}<p class="tiny muted">Die Grundkarte ist gerade nicht erreichbar. Gebiet und Kacheln stimmen trotzdem.</p>{/if}

<style>
  .map :global(.maplibregl-ctrl-attrib) { font-size: 11px; background: rgba(255, 255, 255, 0.8); border-radius: 6px; }
  .map :global(canvas) { outline: none; }
</style>
