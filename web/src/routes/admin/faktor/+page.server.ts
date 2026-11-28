// Zweiter Faktor für den Super-Admin (TOTP über Supabase MFA). Ohne bestätigten Faktor gibt es keine
// Freigabe und keine Verwaltung: Ein abgefangener Magic Link reicht dafür nicht.
import { fail, redirect } from "@sveltejs/kit";
import { requireUser, str } from "$lib/server/db";
import { safeNext } from "$lib/server/weiter";
import type { Actions, PageServerLoad } from "./$types";

export const load: PageServerLoad = async (event) => {
  requireUser(event);
  const weiter = safeNext(event.url.searchParams.get("weiter"), "/admin/anfragen");
  if (event.locals.aal === "aal2") redirect(303, weiter);
  const { data } = await event.locals.supabase.auth.mfa.listFactors();
  const verified = (data?.totp ?? []).filter((f) => f.status === "verified");
  return { weiter, factorId: verified[0]?.id ?? null };
};

export const actions: Actions = {
  einrichten: async (event) => {
    requireUser(event);
    const mfa = event.locals.supabase.auth.mfa;
    const { data: list } = await mfa.listFactors();
    // Halb eingerichtete Faktoren von früheren Versuchen entfernen.
    for (const f of list?.all ?? []) if (f.status === "unverified") await mfa.unenroll({ factorId: f.id });
    const { data, error } = await mfa.enroll({ factorType: "totp", friendlyName: `Stadtsammeln Web ${new Date().toISOString().slice(0, 10)}` });
    if (error || !data) return fail(400, { error: "Einrichten hat nicht geklappt. Bitte versuche es noch einmal." });
    return { enroll: { factorId: data.id, qr: data.totp.qr_code, secret: data.totp.secret } };
  },
  bestaetigen: async (event) => {
    requireUser(event);
    const form = await event.request.formData();
    const factorId = str(form, "factorId");
    const code = str(form, "code").replace(/\s/g, "");
    const weiter = safeNext(str(form, "weiter"), "/admin/anfragen");
    if (!/^[0-9]{6}$/.test(code)) return fail(400, { error: "Der Code hat sechs Ziffern.", factorId });
    const { error } = await event.locals.supabase.auth.mfa.challengeAndVerify({ factorId, code });
    if (error) return fail(400, { error: "Der Code stimmt nicht. Achte auf die Uhrzeit des Handys.", factorId });
    redirect(303, weiter);
  },
};
