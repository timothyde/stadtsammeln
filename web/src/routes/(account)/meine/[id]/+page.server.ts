import { redirect } from "@sveltejs/kit";
import { asFail, requireUser, rpc } from "$lib/server/db";
import { loadRequest } from "$lib/server/requests";
import type { ChallengePage } from "../../../(public)/challenge/[id]/+page.server";
import type { Actions, PageServerLoad } from "./$types";

export const load: PageServerLoad = async (event) => {
  requireUser(event);
  const request = await loadRequest(event.locals, event.params.id);
  let challenge: ChallengePage | null = null;
  if (request.status === "created" && request.challenge_id) {
    try {
      challenge = await rpc<ChallengePage>(event.locals, "challenge_page", { p_challenge: request.challenge_id });
    } catch {
      challenge = null;
    }
  }
  return { request, challenge };
};

export const actions: Actions = {
  zurueckziehen: async (event) => {
    requireUser(event);
    try {
      const res = await rpc<{ deleted?: boolean }>(event.locals, "withdraw_request", { p_request: event.params.id });
      if (res?.deleted) redirect(303, "/meine");
    } catch (e) {
      return asFail(e);
    }
    return { withdrawn: true };
  },
};
