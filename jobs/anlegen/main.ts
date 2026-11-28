// Anlege-Job der Web-App: fragt alle 30 Sekunden nach Arbeit (Vorschau, Anlegen, Umrisse) und
// verschickt die Mails aus der Outbox. Läuft mit dem Dienstschlüssel auf dem Server.
//
//   deno task start           # Dauerbetrieb
//   deno task once            # einmal alles abarbeiten, dann beenden (zum Testen)
//
// Umgebung: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, WEB_URL (Adresse der Web-App),
// optional SMTP_HOST, SMTP_PORT, SMTP_USER, SMTP_PASS, SMTP_SECURE (true für Port 465),
// MAIL_FROM, JOB_INTERVAL_S (Standard 30). Ohne SMTP_HOST bleiben Mails in der Outbox.

import nodemailer from "npm:nodemailer@6.9.16";
import { renderMail, type Mail } from "./mails.ts";
import { type Db, drainRequests } from "./work.ts";

function env(name: string, fallback?: string): string {
  const v = Deno.env.get(name) ?? fallback;
  if (!v) throw new Error(`Umgebungsvariable fehlt: ${name}`);
  return v;
}

const url = env("SUPABASE_URL").replace(/\/$/, "");
const key = env("SUPABASE_SERVICE_ROLE_KEY");
const web = env("WEB_URL", "http://localhost:5173").replace(/\/$/, "");
const interval = Number(env("JOB_INTERVAL_S", "30")) * 1000;
const once = Deno.args.includes("--once");
const log = (line: string) => console.log(`${new Date().toISOString()} ${line}`);

const headers = { apikey: key, Authorization: `Bearer ${key}` };

export const db: Db = {
  async rpc<T>(fn: string, args: Record<string, unknown> = {}): Promise<T> {
    const res = await fetch(`${url}/rest/v1/rpc/${fn}`, {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify(args),
    });
    const text = await res.text();
    const body = text ? JSON.parse(text) : null;
    if (!res.ok) throw new Error(`${fn}: ${body?.message ?? res.status}${body?.hint ? ` (${body.hint})` : ""}`);
    return body as T;
  },
  async upload(bucket, path, body, contentType) {
    const res = await fetch(`${url}/storage/v1/object/${bucket}/${path}`, {
      method: "POST",
      headers: { ...headers, "Content-Type": contentType, "x-upsert": "true" },
      body,
    });
    if (!res.ok) throw new Error(`Speicher: ${res.status} ${(await res.text()).slice(0, 200)}`);
  },
};

const smtpHost = Deno.env.get("SMTP_HOST");
const transport = smtpHost
  ? nodemailer.createTransport({
    host: smtpHost,
    port: Number(Deno.env.get("SMTP_PORT") ?? 587),
    secure: Deno.env.get("SMTP_SECURE") === "true",
    auth: Deno.env.get("SMTP_USER") ? { user: Deno.env.get("SMTP_USER"), pass: Deno.env.get("SMTP_PASS") } : undefined,
  })
  : null;
const from = Deno.env.get("MAIL_FROM") ?? "Stadtsammeln <hallo@stadtsammeln.invalid>";

async function sendMails(): Promise<number> {
  if (!transport) return 0;
  const mails = await db.rpc<Mail[]>("job_next_mails", { p_limit: 20 });
  for (const m of mails) {
    try {
      const { subject, text } = renderMail(m, web);
      await transport.sendMail({ from, to: m.to, subject, text });
      await db.rpc("job_mail_done", { p_mail: m.id });
    } catch (e) {
      log(`Mail ${m.id} (${m.kind}): ${(e as Error).message}`);
      await db.rpc("job_mail_done", { p_mail: m.id, p_error: (e as Error).message });
    }
  }
  if (mails.length) log(`${mails.length} Mails verschickt`);
  return mails.length;
}

let running = true;
for (const sig of ["SIGTERM", "SIGINT"] as const) {
  Deno.addSignalListener(sig, () => {
    running = false;
    log("Beende nach der laufenden Arbeit");
  });
}

log(`Anlege-Job gestartet${once ? " (einmal)" : `, alle ${interval / 1000} s`}${transport ? "" : ", ohne SMTP"}`);
while (running) {
  try {
    const n = await drainRequests(db, log);
    const m = await sendMails();
    if (once && n === 0 && m === 0) break;
    if (once) continue;
  } catch (e) {
    log(`Fehler: ${(e as Error).message}`);
    if (once) Deno.exit(1);
  }
  await new Promise((r) => setTimeout(r, interval));
}
Deno.exit(0);
