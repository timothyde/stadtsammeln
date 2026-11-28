<script lang="ts">
  import { page } from "$app/state";
  import { enhance } from "$app/forms";
  import ChallengeView from "$lib/components/ChallengeView.svelte";
  import Map from "$lib/components/Map.svelte";
  import { areaLabel, dateTime, hostStatus, km, longDate, num, period } from "$lib/format";

  let { data, form } = $props();
  const r = $derived(data.request);
  const c = $derived(data.challenge);
  const st = $derived(hostStatus(r));

  const bar = ["Angefragt", "In Prüfung", "Freigegeben", "Geplant", "Läuft", "Beendet"];
  const at = $derived(
    r.status === "submitted" ? 0 : r.status === "in_review" ? 1 : r.status === "approved" ? 2
      : r.status === "created" ? (r.challenge_status === "running" ? 4 : r.challenge_status === "ended" || !r.challenge_status ? 5 : 3) : -1,
  );
  const open = $derived(["submitted", "in_review"].includes(r.status));
  const FIELD: Record<string, string> = {
    name: "Name", municipality: "Kommune", area: "Gebiet", starts_at: "Start", ends_at: "Ende", template: "Vorlage",
    overrides: "Regelwerte", visibility: "Sichtbarkeit", host_public: "Veranstalter nennen", description: "Beschreibung",
  };
  function show(k: string, v: unknown): string {
    if (v === null || v === undefined || v === "") return "–";
    if (k === "starts_at" || k === "ends_at") return dateTime(String(v));
    if (k === "visibility") return v === "public" ? "öffentlich" : "privat";
    if (k === "host_public") return v ? "ja" : "nein";
    if (k === "area" && typeof v === "object") {
      const a = v as { kind?: string; zones?: string[]; circle_radius_m?: number };
      return areaLabel(a.kind ?? null, (a.zones ?? []).map((n) => ({ name: n })), a.circle_radius_m);
    }
    if (typeof v === "object") return Object.entries(v as Record<string, unknown>).map(([a, b]) => `${a}: ${b}`).join(", ") || "–";
    return String(v);
  }

  let area = $state<{ type: string; coordinates: unknown } | null>(null);
  $effect(() => {
    if (c) return;
    if (r.area_geojson) {
      area = r.area_geojson;
      return;
    }
    fetch(`/anfragen/${r.id}/flaeche`).then((x) => x.ok ? x.json() : null).then((j) => { if (j?.geojson) area = j.geojson; });
  });
</script>

<svelte:head><title>{c?.name ?? r.name ?? "Anfrage"} · Meine Challenges</title></svelte:head>

<section class="wrap page stack-lg">
  <a class="small" href="/meine">← Meine Challenges</a>

  {#if at >= 0}
    <ol class="bar" aria-label="Stand">
      {#each bar as b, i}<li class:done={i < at} class:now={i === at} aria-current={i === at ? "step" : undefined}>{b}</li>{/each}
    </ol>
  {/if}

  {#if form && "error" in form && form.error}<p class="notice bad" role="alert">{form.error}</p>{/if}
  {#if r.status === "rejected"}<div class="notice bad"><b>Abgelehnt</b> am {longDate(r.decided_at)}. {r.decision_reason}</div>{/if}
  {#if r.status === "cancelled"}<div class="notice bad"><b>Abgesagt</b>{r.closed_at ? ` am ${longDate(r.closed_at)}` : ""}. {r.closed_reason}</div>{/if}
  {#if r.status === "withdrawn"}<div class="notice">Zurückgezogen{r.decided_at ? ` am ${longDate(r.decided_at)}` : ""}.</div>{/if}
  {#if r.status === "created" && r.closed_reason}<div class="notice warn"><b>Vorzeitig beendet.</b> {r.closed_reason}</div>{/if}
  {#if r.status === "created" && !r.challenge_status}<p class="notice">Die Challenge ist gelöscht, mit allen Runden und Ranglisten. Hier steht nur noch deine Anfrage.</p>{/if}

  {#if r.admin_changes && Object.keys(r.admin_changes).length}
    <div class="card stack" style="gap: 8px">
      <h2 class="h">Von uns geändert</h2>
      <div class="table-wrap">
        <table class="list">
          <thead><tr><th>Feld</th><th>Dein Vorschlag</th><th>Jetzt</th></tr></thead>
          <tbody>
            {#each Object.entries(r.admin_changes) as [k, d]}
              <tr><td>{FIELD[k] ?? k}</td><td class="muted">{show(k, d.before)}</td><td>{show(k, d.after)}</td></tr>
            {/each}
          </tbody>
        </table>
      </div>
    </div>
  {/if}

  {#if c}
    <ChallengeView {c} teams={c.teams_ranking} area={c.area_geojson} bbox={c.bbox} inviteCode={c.invite_code} />
    <div class="card stack" style="gap: 8px">
      <h2 class="h">Teilen</h2>
      {#if c.visibility === "invite"}
        <p>Gib den Einladungscode <b>{c.invite_code}</b> an alle weiter, die mitmachen sollen. In der App: „Mit Code beitreten“.</p>
      {:else}
        <p>Link zur öffentlichen Seite: <a href="/challenge/{c.id}">{page.url.origin}/challenge/{c.id}</a></p>
      {/if}
      <p class="small muted">Änderungen nach der Freigabe bitte per Mail an uns.</p>
    </div>
  {:else}
    <div class="stack" style="gap: 8px">
      <div class="row"><span class="badge {st.tone}">{st.label}</span><span class="small muted">{period(r.starts_at, r.ends_at)}</span></div>
      <h1 style="font-size: clamp(28px, 4vw, 40px)">{r.name ?? "Ohne Namen"}</h1>
    </div>
    <div class="split">
      <div class="stack">
        <Map {area} circle={r.area_kind === "circle" && r.circle_lat !== null ? { lat: r.circle_lat, lon: r.circle_lon!, radius_m: r.circle_radius_m ?? 1000 } : null} label="Gebiet der Anfrage" />
        {#if r.preview?.tiles}
          <p class="small muted">Vorschau: {num(r.preview.tiles)} Kacheln, davon {num(r.preview.playable)} spielbar, Reichweite {km(r.preview.reach_m)}{r.center_name ? `, Mittelpunkt ${r.center_name}` : ""}.</p>
        {:else if r.preview_pending}
          <p class="small muted">Der Server rechnet gerade die Vorschau.</p>
        {/if}
      </div>
      <div class="card stack" style="gap: 10px; align-self: start">
        <dl class="facts">
          <dt>Gebiet</dt><dd>{areaLabel(r.area_kind, r.zones, r.circle_radius_m)}</dd>
          <dt>Zeitraum</dt><dd>{period(r.starts_at, r.ends_at)}</dd>
          <dt>Vorlage</dt><dd>{r.template_name ?? "–"}</dd>
          <dt>Sichtbarkeit</dt><dd>{r.visibility === "public" ? "öffentlich" : r.visibility === "invite" ? "privat mit Code" : "–"}</dd>
          {#if r.submitted_at}<dt>Abgeschickt</dt><dd>{dateTime(r.submitted_at)}</dd>{/if}
        </dl>
        {#if r.description}<p class="small" style="white-space: pre-line">{r.description}</p>{/if}
        {#if open}
          <div class="row">
            <a class="btn secondary small" href="/anfragen/{r.id}/gebiet">Ändern</a>
            <form method="post" action="?/zurueckziehen" use:enhance={({ cancel }) => { if (!confirm("Anfrage wirklich zurückziehen?")) cancel(); }}>
              <button class="btn danger secondary small" type="submit">Zurückziehen</button>
            </form>
          </div>
        {:else if r.status === "approved"}
          <p class="small muted">Freigegeben. Der Server legt die Challenge gerade an, danach erscheint sie in der App.</p>
        {/if}
      </div>
    </div>
  {/if}
</section>

<style>
  .h { font-size: 20px; }
  .bar { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(6, minmax(0, 1fr)); gap: 4px; font-size: 13px; }
  .bar li { padding: 8px 6px 0; border-top: 4px solid var(--line); color: var(--muted); text-align: center; }
  .bar li.done { border-top-color: var(--violet-3); color: var(--ink-2); }
  .bar li.now { border-top-color: var(--violet); color: var(--ink); font-weight: 600; }
  @media (max-width: 560px) { .bar { grid-template-columns: repeat(3, minmax(0, 1fr)); row-gap: 10px; } }
</style>
