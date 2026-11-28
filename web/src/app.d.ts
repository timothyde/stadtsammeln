import type { Session, SupabaseClient, User } from "@supabase/supabase-js";

declare global {
  namespace App {
    interface Locals {
      supabase: SupabaseClient;
      /** Geprüft über auth.getUser(), nicht nur aus dem Cookie. */
      user: User | null;
      session: Session | null;
      /** aal2, wenn die Sitzung mit dem zweiten Faktor bestätigt ist. */
      aal: "aal1" | "aal2" | null;
    }
    interface PageData {
      user: { id: string; email: string | null; isAdmin: boolean; aal2: boolean } | null;
    }
    interface Error {
      message: string;
    }
  }
}

export {};
