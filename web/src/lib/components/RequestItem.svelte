<script lang="ts">
  import { areaLabel, hostStatus, period } from "$lib/format";
  import type { MyRequest } from "$lib/types";
  let { r, current = false }: { r: Pick<MyRequest, "id" | "status" | "area_kind" | "zones" | "circle_radius_m" | "name" | "starts_at" | "ends_at" | "visibility" | "challenge_name" | "challenge_status" | "challenge_starts_at" | "challenge_ends_at" | "challenge_visibility">; current?: boolean } = $props();
  const st = $derived(hostStatus(r));
  // Nach dem Anlegen zählt die Challenge: gestartet, verschoben oder vorzeitig beendet.
  const vis = $derived(r.challenge_visibility ?? r.visibility);
</script>

<a class="item" href={r.status === "draft" ? `/anfragen/${r.id}/gebiet` : `/meine/${r.id}`} aria-current={current ? "page" : undefined}>
  <span class="l1"><span>{r.challenge_name ?? r.name ?? "Ohne Namen"}</span><span class="badge {st.tone}">{st.label}</span></span>
  <span class="l2">{areaLabel(r.area_kind, r.zones, r.circle_radius_m)} · {vis === "invite" ? "privat" : vis === "public" ? "öffentlich" : "Sichtbarkeit offen"}</span>
  <span class="l3">{period(r.challenge_starts_at ?? r.starts_at, r.challenge_ends_at ?? r.ends_at)}</span>
</a>
