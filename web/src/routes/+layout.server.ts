import { rpc } from "$lib/server/db";
import type { LayoutServerLoad } from "./$types";

export const load: LayoutServerLoad = async ({ locals }) => {
  const u = locals.user;
  if (!u || u.is_anonymous) return { user: null };
  let isAdmin = false;
  try {
    isAdmin = await rpc<boolean>(locals, "is_admin");
  } catch {
    isAdmin = false;
  }
  return { user: { id: u.id, email: u.email ?? null, isAdmin, aal2: locals.aal === "aal2" } };
};
