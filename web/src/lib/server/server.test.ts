import { describe, expect, it } from "vitest";
import { municipalityByAgs, searchMunicipalities } from "./osm";
import { previewGeoJson } from "./tiles";
import { authCookieName, visitorAddress } from "./supabase";
import { safeNext } from "./weiter";

// Die Suche läuft in Postgres (search_places, supabase/checks/osm.sql); hier nur die Aufrufe.
function fakeLocals(rows: Record<string, unknown>[], calls: { fn: string; args: Record<string, unknown> }[] = []) {
  return {
    supabase: {
      rpc: async (fn: string, args: Record<string, unknown>) => {
        calls.push({ fn, args });
        return { data: rows, error: null };
      },
    },
  } as unknown as App.Locals;
}

const werne = { kind: "municipality", key: "05978040", name: "Werne", label: "Kreis Unna", ags: "05978040", relation: 163021 };
const plz = { kind: "postal_code", key: "59368", name: "59368 Werne", label: null, ags: "05978040", relation: 1 };

describe("Suche nach Kommunen", () => {
  it("nimmt nur Kommunen aus der Suche", async () => {
    const calls: { fn: string; args: Record<string, unknown> }[] = [];
    const r = await searchMunicipalities(fakeLocals([werne, plz], calls), " Werne ");
    expect(r).toEqual([{ ags: "05978040", name: "Werne", kreis: "Kreis Unna", relation: 163021 }]);
    expect(calls[0]).toEqual({ fn: "search_places", args: { p_q: "Werne", p_limit: 12 } });
  });
  it("braucht mindestens zwei Zeichen, Ziffern nur als Gemeindeschlüssel", async () => {
    const calls: { fn: string; args: Record<string, unknown> }[] = [];
    expect(await searchMunicipalities(fakeLocals([werne], calls), "W")).toEqual([]);
    expect(await searchMunicipalities(fakeLocals([werne], calls), "5936")).toEqual([]);
    expect(calls).toEqual([]);
  });
  it("prüft den Gemeindeschlüssel", async () => {
    expect(await municipalityByAgs(fakeLocals([werne]), "123")).toBeNull();
    expect((await municipalityByAgs(fakeLocals([werne]), "05978040"))?.name).toBe("Werne");
    expect(await municipalityByAgs(fakeLocals([werne]), "05978032")).toBeNull();
  });
});

describe("Weiterleitung nach der Anmeldung", () => {
  it("nur eigene Pfade", () => {
    expect(safeNext("/anfragen")).toBe("/anfragen");
    expect(safeNext("https://example.invalid/")).toBe("/meine");
    expect(safeNext("//example.invalid")).toBe("/meine");
    expect(safeNext("/\\example.invalid")).toBe("/meine");
    expect(safeNext(null, "/admin")).toBe("/admin");
  });
});

describe("Vorschau als Sechsecke", () => {
  it("zeichnet spielbare und übrige Kacheln um den Mittelpunkt (künstlich, 0° N 0° O)", () => {
    const fc = previewGeoJson([{ tile_key: "0,0", playable: true }, { tile_key: "1,0", playable: false }], { lat: 0.01, lon: 0.01 }, 75);
    expect(fc.features).toHaveLength(2);
    const ring = (fc.features[0] as { geometry: { coordinates: number[][][] } }).geometry.coordinates[0];
    expect(ring.length).toBeGreaterThanOrEqual(7);
    expect((fc.features[1] as { properties: { fill: string } }).properties.fill).toBe("#D9D6CC");
  });
  it("ohne Mittelpunkt leer", () => {
    expect(previewGeoJson([{ tile_key: "0,0", playable: true }], null, 75).features).toEqual([]);
  });
});

describe("Verbindung zu Supabase", () => {
  it("bildet den Cookie-Namen aus der öffentlichen Adresse wie supabase-js", () => {
    expect(authCookieName("https://api.stadtsammeln.timothy.de")).toBe("sb-api-auth-token");
    expect(authCookieName("http://127.0.0.1:54321")).toBe("sb-127-auth-token");
  });
  it("gibt die Adresse des Besuchers weiter, ohne sie alle zusammen", () => {
    expect(visitorAddress(() => "2001:db8::1")).toBe("2001:db8::1");
    expect(visitorAddress(() => "")).toBe("web");
    expect(visitorAddress(() => { throw new Error("Address header was specified"); })).toBe("web");
  });
});
