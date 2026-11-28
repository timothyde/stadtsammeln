// Aufrufe der Funktionen in Postgres. Regeln prüft nur die Datenbank, die Web-App zeigt ihre
// Meldungen (deutsch, mit hint als Schlüssel für das Feld).

import { error, fail, redirect, type RequestEvent } from "@sveltejs/kit";

export class DbError extends Error {
  constructor(message: string, readonly hint: string | null, readonly code: string | null, readonly detail: string | null) {
    super(message);
  }
}

type Locals = App.Locals;

export async function rpc<T = unknown>(locals: Locals, fn: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error: e } = await locals.supabase.rpc(fn, args);
  if (e) throw new DbError(e.message, e.hint ?? null, e.code ?? null, e.details ?? null);
  return data as T;
}

/** Für Formularaktionen: Fehler der Datenbank als fail(400) mit Meldung und Feld. */
export function asFail(e: unknown, values: Record<string, unknown> = {}) {
  if (e instanceof DbError) {
    let errors: { code: string; message: string }[] | null = null;
    try {
      errors = e.detail ? JSON.parse(e.detail) : null;
    } catch {
      errors = null;
    }
    return fail(e.code === "42501" ? 403 : 400, { error: e.message, hint: e.hint, errors, values });
  }
  throw e;
}

export function requireUser(event: Pick<RequestEvent, "locals" | "url">) {
  if (!event.locals.user) redirect(303, `/anmelden?weiter=${encodeURIComponent(event.url.pathname)}`);
  if (event.locals.user.is_anonymous || !event.locals.user.email) error(403, "Dafür braucht es ein Konto mit E-Mail.");
  return event.locals.user;
}

/** Super-Admin: Admin-Rolle und, sobald ein zweiter Faktor eingerichtet ist, mit ihm bestätigt. */
export async function requireAdmin(event: Pick<RequestEvent, "locals" | "url">) {
  const user = requireUser(event);
  const isAdmin = await rpc<boolean>(event.locals, "is_admin");
  if (!isAdmin) error(403, "Nur für Admins.");
  if (event.locals.aal !== "aal2") redirect(303, `/admin/faktor?weiter=${encodeURIComponent(event.url.pathname)}`);
  return user;
}

export function str(form: FormData, name: string): string {
  const v = form.get(name);
  return typeof v === "string" ? v.trim() : "";
}

/** Zeilen einer Sicht (RLS und Bedingungen in der Sicht). */
export async function rows<T>(
  locals: Locals,
  viewName: string,
  // deno-lint-ignore no-explicit-any
  build: (q: any) => any = (q) => q,
  columns = "*",
): Promise<T[]> {
  const { data, error: e } = await build(locals.supabase.from(viewName).select(columns));
  if (e) throw new DbError(e.message, e.hint ?? null, e.code ?? null, e.details ?? null);
  return (data ?? []) as T[];
}

export async function row<T>(locals: Locals, viewName: string, build: (q: unknown) => unknown = (q) => q, columns = "*"): Promise<T | null> {
  const list = await rows<T>(locals, viewName, (q) => (build(q) as { limit: (n: number) => unknown }).limit(1), columns);
  return list[0] ?? null;
}

export type Organizer = {
  user_id: string; email: string; email_confirmed_at: string | null; account_created_at: string;
  first_name: string | null; last_name: string | null; street: string | null; house_number: string | null;
  postal_code: string | null; city: string | null; organization: string | null; organization_kind: string | null; phone: string | null;
  complete: boolean; blocked: boolean; delete_after: string | null; is_admin: boolean; open_requests: number; open_requests_max: number;
};

export function organizer(locals: Locals) {
  return row<Organizer>(locals, "my_organizer");
}
