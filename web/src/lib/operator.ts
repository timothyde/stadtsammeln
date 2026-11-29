// Angaben zum Betreiber für Impressum und Datenschutzerklärung. Sie stehen nicht im Repository,
// sondern kommen zur Laufzeit aus PUBLIC_*-Variablen (hosting/.env, siehe hosting/README.md), damit
// ein Fork seine eigenen Angaben setzt und keine Anschrift in der Git-Historie landet.

export type Operator = {
  name: string;
  street: string;
  city: string;
  email: string;
  /** Aufsichtsbehörde, leer = allgemeiner Hinweis ohne Namen. */
  authority: string;
  authorityUrl: string;
  /** Name, Anschrift und E-Mail sind gesetzt. */
  complete: boolean;
  /** Variablen, die noch fehlen. */
  missing: string[];
};

type Env = Record<string, string | undefined>;

const REQUIRED: [keyof Pick<Operator, "name" | "street" | "city" | "email">, string][] = [
  ["name", "PUBLIC_OPERATOR_NAME"],
  ["street", "PUBLIC_OPERATOR_STREET"],
  ["city", "PUBLIC_OPERATOR_CITY"],
  ["email", "PUBLIC_CONTACT_EMAIL"],
];

/** Nur http(s)-Adressen, damit keine fremde Zeichenkette als Link im Seitentext landet. */
function webUrl(value: string): string {
  try {
    const url = new URL(value);
    return url.protocol === "https:" || url.protocol === "http:" ? url.href : "";
  } catch {
    return "";
  }
}

export function readOperator(env: Env): Operator {
  const get = (key: string) => (env[key] ?? "").trim();
  const operator = {
    name: get("PUBLIC_OPERATOR_NAME"),
    street: get("PUBLIC_OPERATOR_STREET"),
    city: get("PUBLIC_OPERATOR_CITY"),
    email: get("PUBLIC_CONTACT_EMAIL"),
    authority: get("PUBLIC_DPA_NAME"),
    authorityUrl: webUrl(get("PUBLIC_DPA_URL")),
  };
  const missing = REQUIRED.filter(([field]) => !operator[field]).map(([, variable]) => variable);
  return { ...operator, complete: missing.length === 0, missing };
}
