// Texte der Mails an Veranstalter und Super-Admin (unterlagen/web.md, „Mails an die Veranstalter“).
// Nur Text, keine Bilder und keine Zählpixel. Keine Koordinaten, keine Kontaktdaten anderer.

export type Mail = {
  id: number;
  kind: string;
  to: string;
  first_name: string | null;
  request_id: string | null;
  challenge_id: string | null;
  data: Record<string, unknown>;
};

const TZ = "Europe/Berlin";

export function date(v: unknown): string {
  if (typeof v !== "string") return "";
  return new Intl.DateTimeFormat("de-DE", { timeZone: TZ, day: "numeric", month: "long", year: "numeric" }).format(new Date(v));
}

export function dateTime(v: unknown): string {
  if (typeof v !== "string") return "";
  return new Intl.DateTimeFormat("de-DE", {
    timeZone: TZ, day: "numeric", month: "long", year: "numeric", hour: "2-digit", minute: "2-digit",
  }).format(new Date(v)) + " Uhr";
}

const str = (v: unknown) => (typeof v === "string" ? v : "");

const FIELDS: Record<string, string> = {
  name: "Name",
  visibility: "Sichtbarkeit",
  starts_at: "Start",
  ends_at: "Ende",
  template: "Vorlage",
  notice: "Hinweis",
};

function fieldValue(key: string, v: unknown): string {
  if (key === "starts_at" || key === "ends_at") return dateTime(v);
  if (key === "visibility") return v === "public" ? "öffentlich" : "privat";
  return typeof v === "string" ? v : JSON.stringify(v);
}

/** Betreff und Text einer Mail. `web` ist die Adresse der Web-App ohne Schrägstrich am Ende. */
export function renderMail(m: Mail, web: string): { subject: string; text: string } {
  const d = m.data ?? {};
  const name = str(d.name) || "deine Challenge";
  const hello = m.first_name ? `Hallo ${m.first_name},` : "Hallo,";
  const mine = `${web}/meine`;
  const page = m.challenge_id ? `${web}/challenge/${m.challenge_id}` : mine;
  const code = str(d.invite_code);
  const bye = "\n\nViele Grüße\nStadtsammeln\n\nDiese Mail kommt, weil du über stadtsammeln eine Challenge angefragt hast.";
  const reason = str(d.reason);

  switch (m.kind) {
    case "request_submitted":
      return {
        subject: `Anfrage eingegangen: ${name}`,
        text: `${hello}\n\ndanke für deine Anfrage „${name}“. Wir sehen sie uns an und melden uns in der Regel binnen einer Woche. ` +
          `Bis zur Entscheidung kannst du sie noch ändern oder zurückziehen:\n${mine}${bye}`,
      };
    case "request_new":
      return {
        subject: `Neue Anfrage: ${name}${d.municipality ? ` (${str(d.municipality)})` : ""}`,
        text: `Eine neue Anfrage wartet auf die Prüfung:\n${web}/admin/anfragen/${m.request_id}\n\nDie Vorschau des Anlege-Jobs ` +
          `steht dort, sobald sie gerechnet ist.`,
      };
    case "request_approved":
      return {
        subject: `Freigegeben: ${name}`,
        text: `${hello}\n\ndeine Challenge „${name}“ ist freigegeben. Sie läuft vom ${dateTime(d.starts_at)} bis zum ${dateTime(d.ends_at)}.` +
          (code
            ? `\n\nSie ist privat. Mitmachen geht mit diesem Code in der App: ${code}\nDen Code gibst du selbst weiter.`
            : `\n\nSie ist öffentlich und in der App in der Nähe zu finden. Die Seite zum Weitergeben:\n${page}`) +
          (reason ? `\n\nAnmerkung: ${reason}` : "") +
          `\n\nAlles zu deiner Challenge:\n${mine}${bye}`,
      };
    case "request_rejected":
      return {
        subject: `Nicht freigegeben: ${name}`,
        text: `${hello}\n\nwir können „${name}“ leider nicht freigeben.\n\nBegründung: ${reason || "–"}\n\n` +
          `Du kannst eine neue Anfrage stellen, wenn sich etwas geändert hat:\n${web}/anfragen${bye}`,
      };
    case "challenge_started":
      return {
        subject: `Gestartet: ${name}`,
        text: `${hello}\n\n„${name}“ läuft jetzt, bis zum ${dateTime(d.ends_at)}.` +
          (code ? ` Der Code zum Mitmachen: ${code}` : "") + `\n\nStand und Teams:\n${mine}${bye}`,
      };
    case "challenge_ended": {
      const card = (d.card ?? {}) as Record<string, unknown>;
      const teams = Array.isArray(d.teams) ? (d.teams as Record<string, unknown>[]) : [];
      const top = teams.slice(0, 3).map((t, i) => `${i + 1}. ${str(t.name)} (${t.points ?? 0} Punkte)`).join("\n");
      return {
        subject: `Beendet: ${name}`,
        text: `${hello}\n\n„${name}“ ist zu Ende. Danke an alle, die mitgemacht haben.\n\n` +
          `Gepflegte Kacheln: ${card.cared_percent ?? 0} %\nSäcke: ${card.bags ?? 0}\nMitmachende: ${card.members ?? 0}` +
          (top ? `\n\nEndstand:\n${top}` : "") + `\n\nDie Auswertung:\n${page}${bye}`,
      };
    }
    case "challenge_changed": {
      const changes = (d.changes ?? {}) as Record<string, unknown>;
      const lines = Object.entries(changes).filter(([k]) => FIELDS[k])
        .map(([k, v]) => `- ${FIELDS[k]}: ${fieldValue(k, v)}`);
      if (d.rules_changed) lines.push("- Regelwerte angepasst");
      return {
        subject: `Geändert: ${name}`,
        text: `${hello}\n\nan „${name}“ hat sich etwas geändert:\n${lines.join("\n") || "- Details"}` +
          (reason ? `\n\nBegründung: ${reason}` : "") + (code ? `\n\nDer Code zum Mitmachen: ${code}` : "") +
          `\n\n${mine}${bye}`,
      };
    }
    case "challenge_ended_early":
      return {
        subject: `Vorzeitig beendet: ${name}`,
        text: `${hello}\n\n„${name}“ wurde vorzeitig beendet.\n\nBegründung: ${reason || "–"}\n\nDer Stand bis dahin bleibt sichtbar:\n${page}${bye}`,
      };
    case "challenge_cancelled":
      return {
        subject: `Abgesagt: ${name}`,
        text: `${hello}\n\n„${name}“ (geplanter Start ${dateTime(d.starts_at)}) wurde abgesagt.\n\nBegründung: ${reason || "–"}\n\n` +
          `Wenn du die Challenge zu einem anderen Termin willst, stell gern eine neue Anfrage:\n${web}/anfragen${bye}`,
      };
    case "organizer_reminder":
      return {
        subject: "Dein Konto bei stadtsammeln",
        text: `${hello}\n\ndu hast dich seit einem Jahr nicht mehr angemeldet. Wenn du dein Konto behalten willst, melde dich ` +
          `bis zum ${date(d.delete_on)} einmal an:\n${web}/anmelden\n\nSonst löschen wir es mit deinen Kontaktdaten. ` +
          `Challenges, die schon gelaufen sind, bleiben ohne deinen Namen stehen.\n\nViele Grüße\nStadtsammeln`,
      };
    default:
      throw new Error(`Unbekannte Mail: ${m.kind}`);
  }
}
