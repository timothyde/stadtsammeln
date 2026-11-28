// Formen der Daten aus Postgres (siehe supabase/migrations/2026112815*_web_*.sql).

/** game.web_card: Kopf und Zahlen einer Challenge ohne Personenbezug. */
export type Card = {
  id: string; name: string; municipality: string | null; host_name: string | null; notice: string | null;
  status: string; visibility: string; starts_at: string; ends_at: string; timezone: string;
  days_left: number | null; days_to_start: number | null;
  members: number; teams: number; playable_tiles: number; cared_tiles: number; cared_percent: number; bags: number;
  template: string; template_name: string; rules: Record<string, unknown>;
};

export type TeamRank = { rank: number; name: string | null; color: string | null; color_pale: string | null; members: number; points: number };

export type Zone = { ags?: string; name?: string; relation?: number; postal_code?: string; municipality?: string };

export type Template = { key: string; name: string; description: string; rules: Record<string, unknown>; sort: number };

export type DbIssue = { code: string; message: string };

export type MyRequest = {
  id: string; status: string; area_kind: string | null; zones: Zone[]; area_geojson: GeoJSONGeometry | null;
  circle_lat: number | null; circle_lon: number | null; circle_radius_m: number | null; drawn_geojson: GeoJSONGeometry | null;
  municipality: string | null; municipality_ags: string | null; name: string | null; description: string | null;
  starts_at: string | null; ends_at: string | null; template: string | null; template_name: string | null;
  overrides: Record<string, unknown>; rules: Record<string, unknown> | null; visibility: string | null; host_public: boolean;
  terms_accepted_at: string | null; admin_changes: Record<string, { before: unknown; after: unknown }> | null;
  submitted_at: string | null; decided_at: string | null; decision_reason: string | null; closed_reason: string | null; closed_at: string | null;
  preview: { tiles?: number; playable?: number; reach_m?: number; area_km2?: number; too_large?: boolean } | null;
  center_name: string | null; preview_pending: boolean; errors: DbIssue[];
  challenge_id: string | null; challenge_name: string | null; challenge_status: string | null; created_at: string; updated_at: string;
  challenge_starts_at: string | null; challenge_ends_at: string | null; challenge_visibility: string | null;
};

export type GeoJSONGeometry = { type: string; coordinates: unknown };
