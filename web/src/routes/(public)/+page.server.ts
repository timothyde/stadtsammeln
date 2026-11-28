import { env } from "$env/dynamic/public";
import { rpc } from "$lib/server/db";
import type { Card } from "$lib/types";
import type { PageServerLoad } from "./$types";


export const load: PageServerLoad = async ({ locals, setHeaders }) => {
  let challenges: Card[] = [];
  try {
    challenges = await rpc<Card[]>(locals, "list_public_challenges");
  } catch (e) {
    console.error("Liste der Challenges:", (e as Error).message);
  }
  if (!locals.user) setHeaders({ "Cache-Control": "public, max-age=60" });
  return { challenges, appLink: env.PUBLIC_APP_LINK || null };
};
