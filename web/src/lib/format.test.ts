import { describe, expect, it } from "vitest";
import { areaLabel, days, fromLocalInput, hostStatus, inDays, km, localInput, period, rulesText, tileFill } from "./format";
import { stepOf } from "./steps";

describe("Zeiten in Berliner Zeit", () => {
  it("Winterzeit hin und zurück", () => {
    const iso = fromLocalInput("2026-12-01T09:00");
    expect(iso).toBe("2026-12-01T08:00:00.000Z");
    expect(localInput(iso)).toBe("2026-12-01T09:00");
  });
  it("Sommerzeit hin und zurück", () => {
    const iso = fromLocalInput("2027-06-15T18:30");
    expect(iso).toBe("2027-06-15T16:30:00.000Z");
    expect(localInput(iso)).toBe("2027-06-15T18:30");
  });
  it("Unsinn ergibt null", () => {
    expect(fromLocalInput("morgen")).toBeNull();
  });
  it("Zeitraum wie im Mockup", () => {
    expect(period("2026-11-16T08:00:00Z", "2026-12-06T08:00:00Z")).toBe("16.11. bis 6.12.2026");
    expect(period("2026-12-20T08:00:00Z", "2027-01-06T08:00:00Z")).toBe("20.12.2026 bis 6.1.2027");
    expect(period(null, null)).toBe("Zeitraum offen");
    expect(period("2027-05-08T08:00:00Z", "2027-05-08T12:00:00Z")).toBe("8.5.2027, 10:00 bis 14:00 Uhr");
  });
});

describe("Texte", () => {
  it("Entfernungen", () => {
    expect(km(750)).toBe("750 m");
    expect(km(8200)).toBe("8,2 km");
  });
  it("Gebiet in Kurzform", () => {
    expect(areaLabel("municipality", [{ name: "Prüfstadt" }])).toBe("Kommune Prüfstadt");
    expect(areaLabel("circle", [], 1500)).toBe("Kreis, 1,5 km");
    expect(areaLabel(null, [])).toBe("Gebiet offen");
  });
  it("Status aus Sicht der Veranstalter", () => {
    expect(hostStatus({ status: "in_review" }).label).toBe("Angefragt");
    expect(hostStatus({ status: "created", challenge_status: "running" }).label).toBe("Läuft");
    expect(hostStatus({ status: "created", challenge_status: null }).label).toBe("Gelöscht");
  });
  it("Regelwerte in Klartext", () => {
    const t = rulesText({ duration_seconds: 1814400, min_tile_seconds: 600, tiles: "built", tile_edge_m: 75, pot_start: 15, pot_interval: 86400, pot_step: 2, pot_max: 30, fade_strong: 604800, fade_open: 1296000, public_team_min: 5 });
    expect(t.find((x) => x.label === "Dauer")?.value).toBe("21 Tage");
    expect(t.find((x) => x.label === "Mindestzeit je Kachel")?.value).toBe("10 Minuten");
    expect(t.map((x) => x.value).join(" ")).not.toMatch(/NaN|undefined/);
  });
  it("Farben der Kacheln", () => {
    expect(tileFill("strong", "#123456")).toBe("#123456");
    expect(tileFill("open", null, null, 2)).toBe("#F2C77F");
  });
  it("Fehler landen beim richtigen Schritt", () => {
    expect(stepOf("area_missing")).toBe("gebiet");
    expect(stepOf("start_past")).toBe("zeitraum");
    expect(stepOf("visibility_missing")).toBe("sicht");
    expect(stepOf("terms_missing")).toBe("anlass");
    expect(stepOf("organizer_missing")).toBe("konto");
  });
});

describe("Tage", () => {
  it("Dauer und Abstand", () => {
    expect(days(1)).toBe("1 Tag");
    expect(days(21)).toBe("21 Tage");
    expect(inDays(1)).toBe("morgen");
    expect(inDays(98)).toBe("in 98 Tagen");
  });
});
