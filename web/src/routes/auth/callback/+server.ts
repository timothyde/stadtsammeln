import { redirect } from "@sveltejs/kit";
import type { EmailOtpType } from "@supabase/supabase-js";
import { safeNext } from "$lib/server/weiter";
import type { RequestHandler } from "./$types";

// Ziel des Magic Links: tauscht den Code (PKCE) gegen die Sitzung im Cookie.
export const GET: RequestHandler = async ({ url, locals }) => {
  const weiter = safeNext(url.searchParams.get("weiter"));
  const code = url.searchParams.get("code");
  const tokenHash = url.searchParams.get("token_hash");
  const type = url.searchParams.get("type") as EmailOtpType | null;
  let ok = false;
  if (code) {
    ok = !(await locals.supabase.auth.exchangeCodeForSession(code)).error;
  } else if (tokenHash && type) {
    ok = !(await locals.supabase.auth.verifyOtp({ token_hash: tokenHash, type })).error;
  }
  redirect(303, ok ? weiter : `/anmelden?fehler=link&weiter=${encodeURIComponent(weiter)}`);
};
