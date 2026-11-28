import { fail, redirect } from "@sveltejs/kit";
import { str } from "$lib/server/db";
import { safeNext } from "$lib/server/weiter";
import type { Actions, PageServerLoad } from "./$types";

export const load: PageServerLoad = ({ locals, url }) => {
  const weiter = safeNext(url.searchParams.get("weiter"));
  if (locals.user && !locals.user.is_anonymous) redirect(303, weiter);
  return { weiter, fehler: url.searchParams.get("fehler") };
};

function authMessage(message: string, status?: number): string {
  if (status === 429 || /rate limit|security purposes/i.test(message)) {
    return "Gerade wurden zu viele Mails verschickt. Bitte warte eine Minute und versuche es noch einmal.";
  }
  if (/expired|invalid/i.test(message)) return "Der Code ist abgelaufen oder falsch. Fordere bitte einen neuen an.";
  return "Das hat nicht geklappt. Bitte versuche es noch einmal.";
}

export const actions: Actions = {
  senden: async ({ request, locals, url }) => {
    const form = await request.formData();
    const email = str(form, "email").toLowerCase();
    const weiter = safeNext(str(form, "weiter"));
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) {
      return fail(400, { email, error: "Bitte gib eine gültige E-Mail-Adresse an." });
    }
    const { error } = await locals.supabase.auth.signInWithOtp({
      email,
      options: { emailRedirectTo: `${url.origin}/auth/callback?weiter=${encodeURIComponent(weiter)}`, shouldCreateUser: true },
    });
    if (error) return fail(400, { email, error: authMessage(error.message, error.status) });
    return { sent: true, email };
  },
  code: async ({ request, locals }) => {
    const form = await request.formData();
    const email = str(form, "email").toLowerCase();
    const token = str(form, "token").replace(/\s/g, "");
    const weiter = safeNext(str(form, "weiter"));
    if (!/^[0-9]{6}$/.test(token)) return fail(400, { email, sent: true, error: "Der Code hat sechs Ziffern." });
    const { error } = await locals.supabase.auth.verifyOtp({ email, token, type: "email" });
    if (error) return fail(400, { email, sent: true, error: authMessage(error.message, error.status) });
    redirect(303, weiter);
  },
};
