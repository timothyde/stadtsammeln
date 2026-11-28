import { describe, expect, it } from "vitest";
import { municipalityByAgs, searchMunicipalities } from "./osm";
import { previewGeoJson } from "./tiles";
import { safeNext } from "./weiter";

describe("Suche nach Kommunen", () => {
  it("findet über den Namen, Wortanfang zuerst", () => {
    const r = searchMunicipalities("Werne");
    expect(r[0].ags).toBe("05978040");
  });
  it("findet ohne Umlaute und über den Gemeindeschlüssel", () => {
    expect(searchMunicipalities("koln")[0]?.name).toBe("Köln");
    expect(searchMunicipalities("05978032")[0]?.name).toBe("Selm");
  });
  it("braucht mindestens zwei Zeichen", () => {
    expect(searchMunicipalities("W")).toEqual([]);
  });
  it("prüft den Gemeindeschlüssel", () => {
    expect(municipalityByAgs("123")).toBeNull();
    expect(municipalityByAgs("05978040")?.name).toBe("Werne");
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
