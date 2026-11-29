import { describe, expect, it } from "vitest";
import { readOperator } from "./operator";

// Ausgedachte Angaben, keine echte Person.
const full = {
  PUBLIC_OPERATOR_NAME: "Erika Mustermann",
  PUBLIC_OPERATOR_STREET: "Musterstraße 1",
  PUBLIC_OPERATOR_CITY: "12345 Musterstadt",
  PUBLIC_CONTACT_EMAIL: "kontakt@example.org",
};

describe("readOperator", () => {
  it("ist vollständig, wenn Name, Anschrift und E-Mail gesetzt sind", () => {
    const op = readOperator(full);
    expect(op.complete).toBe(true);
    expect(op.missing).toEqual([]);
    expect(op.name).toBe("Erika Mustermann");
    expect(op.city).toBe("12345 Musterstadt");
  });

  it("nennt die fehlenden Variablen, auch bei leeren oder nur aus Leerzeichen bestehenden Werten", () => {
    const op = readOperator({ ...full, PUBLIC_OPERATOR_STREET: "   ", PUBLIC_CONTACT_EMAIL: "" });
    expect(op.complete).toBe(false);
    expect(op.missing).toEqual(["PUBLIC_OPERATOR_STREET", "PUBLIC_CONTACT_EMAIL"]);
  });

  it("ist ohne jede Angabe unvollständig", () => {
    const op = readOperator({});
    expect(op.complete).toBe(false);
    expect(op.missing).toHaveLength(4);
  });

  it("nimmt die Aufsichtsbehörde nur mit einer http(s)-Adresse als Link", () => {
    expect(readOperator({ ...full, PUBLIC_DPA_NAME: "Behörde", PUBLIC_DPA_URL: "https://dpa.example.org/" }).authorityUrl).toBe("https://dpa.example.org/");
    expect(readOperator({ ...full, PUBLIC_DPA_URL: "javascript:alert(1)" }).authorityUrl).toBe("");
    expect(readOperator({ ...full, PUBLIC_DPA_URL: "kein link" }).authorityUrl).toBe("");
    expect(readOperator(full).authority).toBe("");
  });
});
