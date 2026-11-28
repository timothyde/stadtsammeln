import type { User } from "@supabase/supabase-js";
import { describe, expect, it } from "vitest";
import { GAST_ANSICHT, OHNE_GRUPPE, zugang } from "./zugang";

const konto = { id: "u1", email: "a@example.invalid", is_anonymous: false } as User;
const anonym = { id: "u2", email: undefined, is_anonymous: true } as unknown as User;
const url = new URL("http://localhost/meine/abc");
const get = new Request(url);
const post = (enhance: boolean) =>
  new Request(url, { method: "POST", headers: enhance ? { "x-sveltekit-action": "true", accept: "application/json" } : {} });

describe("Zugang nach Gruppe", () => {
  it("lässt öffentliche Seiten und Anmelden ohne Konto durch", () => {
    for (const id of ["/(public)", "/(public)/challenge/[id]", "/(public)/challenge/[id]/karte", "/anmelden", "/auth/callback", null]) {
      expect(zugang(id, null, get, url)).toBeNull();
    }
  });
  it("leitet Seiten der Konto-Gruppe ohne Anmeldung nach /anmelden weiter", () => {
    const r = zugang("/(account)/meine/[id]", null, get, url)!;
    expect(r.status).toBe(303);
    expect(r.headers.get("location")).toBe("/anmelden?weiter=%2Fmeine%2Fabc");
    expect(r.headers.get("cache-control")).toBe("private, no-store");
  });
  it("schützt auch Formularaktionen und Endpunkte", async () => {
    const plain = zugang("/(account)/konto", null, post(false), url)!;
    expect(plain.status).toBe(303);
    const enhanced = zugang("/(account)/konto", null, post(true), url)!;
    expect(enhanced.status).toBe(200);
    expect(await enhanced.json()).toEqual({ type: "redirect", status: 303, location: "/anmelden?weiter=%2Fmeine%2Fabc" });
    expect(zugang("/(account)/anfragen/[id]/flaeche", null, post(false), url)?.status).toBe(303);
    expect(zugang("/(account)/admin/anfragen/[id]/kacheln", null, get, url)?.status).toBe(303);
  });
  it("verlangt ein Konto mit E-Mail", () => {
    expect(zugang("/(account)/meine", anonym, get, url)?.status).toBe(403);
    expect(zugang("/(account)/meine", konto, get, url)).toBeNull();
  });
  it("lässt Seiten mit eigener Gastansicht selbst prüfen", () => {
    expect(zugang("/(account)/anfragen", null, get, url)).toBeNull();
    expect(zugang("/(account)/anfragen/[id]/gebiet", null, get, url)?.status).toBe(303);
  });
  it("prüft nur die Gruppe selbst, keine ähnlich benannten Pfade", () => {
    expect(zugang("/(account)x/seite", null, get, url)).toBeNull();
    expect(zugang("/(account)", null, get, url)?.status).toBe(303);
  });
});

describe("Aufbau von src/routes", () => {
  // Alle Routendateien, ohne sie zu laden.
  const dateien = Object.keys(import.meta.glob("/src/routes/**/+*")).map((p) => p.slice("/src/routes/".length));
  it("jede Seite liegt in (public), (account) oder ist Anmelden, Abmelden, Rückweg", () => {
    const oben = new Set(dateien.filter((p) => p.includes("/")).map((p) => p.split("/")[0]));
    const fremd = [...oben].filter((n) => n !== "(public)" && n !== "(account)" && !OHNE_GRUPPE.has(n));
    expect(fremd).toEqual([]);
    expect(dateien.filter((p) => !p.includes("/")).sort()).toEqual(["+error.svelte", "+layout.server.ts", "+layout.svelte"]);
    expect(oben.has("(public)") && oben.has("(account)")).toBe(true);
  });
  it("Seiten mit Gastansicht gibt es wirklich", () => {
    for (const id of GAST_ANSICHT) expect(dateien).toContain(id.slice(1) + "/+page.server.ts");
  });
});
