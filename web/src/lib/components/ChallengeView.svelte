<script lang="ts">
  // Kopf, Zahlen, Karte und Teamrangliste einer Challenge, wie öffentlich. Genutzt von der
  // Challenge-Seite, der Ansicht der Veranstalter und der Detailansicht des Super-Admins.
  import Map from "$lib/components/Map.svelte";
  import { CHALLENGE_STATUS, days, longDate, num, period } from "$lib/format";
  import type { Card, TeamRank } from "$lib/types";

  let {
    c,
    teams = [],
    area = null,
    bbox = null,
    inviteCode = null,
    heading = "h1",
  }: {
    c: Card;
    teams?: TeamRank[];
    area?: { type: string; coordinates: unknown } | null;
    bbox?: [number, number, number, number] | null;
    inviteCode?: string | null;
    heading?: "h1" | "h2";
  } = $props();

  const st = $derived(CHALLENGE_STATUS[c.status] ?? { label: c.status, tone: "" });
  const legend = [
    ["#7F77DD", "Teamfarbe"],
    ["#CECBF6", "verblasst"],
    ["#F2C77F", "voller Topf"],
    ["#E4E1D8", "offen"],
  ];
</script>

<div class="stack-lg">
  <div class="stack" style="gap: 10px">
    <div class="row"><span class="badge {st.tone}">{st.label}</span><span class="badge">{c.visibility === "public" ? "öffentlich" : "privat"}</span><span class="small muted">{period(c.starts_at, c.ends_at)}</span></div>
    <svelte:element this={heading} class="title">{c.name}</svelte:element>
    <p class="muted">
      {#if c.municipality}Kommune {c.municipality}{/if}{#if c.host_name}{c.municipality ? " · " : ""}veranstaltet von {c.host_name}{/if}
      {#if c.status === "running"}· noch {days(c.days_left)}{:else if c.status === "scheduled"}· startet am {longDate(c.starts_at)}{/if}
    </p>
    {#if c.notice}<p class="notice info">{c.notice}</p>{/if}
  </div>

  {#if inviteCode && c.visibility === "invite"}
    <div class="code row">
      <div class="stack grow" style="gap: 2px"><span class="eyebrow">Einladungscode</span><span class="small muted">Privat: Nur wer den Code hat, kann in der App beitreten.</span></div>
      <b class="mono">{inviteCode}</b>
    </div>
  {/if}

  <div class="stack" style="gap: 8px">
    <div class="row" style="justify-content: space-between">
      <span><b class="pct">{num(c.cared_percent, 1)} %</b> gesäubert</span>
      <span class="small muted">{num(c.cared_tiles)} von {num(c.playable_tiles)} Kacheln</span>
    </div>
    <span class="progress" aria-hidden="true"><span style="width: {Math.min(100, c.cared_percent)}%"></span></span>
    <p class="tiny muted">Gesäubert heißt: In der Kachel wurde in dieser Challenge mindestens einmal gesammelt und gewertet.</p>
  </div>

  <div class="stats">
    <div class="stat"><b>{num(c.members)}</b><span>Teilnehmende</span></div>
    <div class="stat"><b>{num(c.teams)}</b><span>Teams</span></div>
    <div class="stat"><b>{num(c.cared_tiles)}</b><span>Kacheln gesäubert</span></div>
    <div class="stat"><b>{num(c.bags)}</b><span>Säcke, selbst angegeben</span></div>
  </div>

  <div class="stack" style="gap: 8px">
    <Map {area} {bbox} tilesUrl="/challenge/{c.id}/karte" label="Karte der Challenge {c.name}" tall />
    <div class="legend">{#each legend as [col, l]}<span><i style="background: {col}"></i>{l}</span>{/each}</div>
    <p class="tiny muted">Öffentlicher Stand, verzögert. Teamfarben erst ab {num(Number(c.rules?.public_team_min ?? 1))} Personen im Team.</p>
  </div>

  <section class="stack" style="gap: 10px">
    <h2 class="h3">Teams</h2>
    {#if teams.length}
      <div class="table-wrap">
        <table class="list">
          <thead><tr><th>Platz</th><th>Team</th><th>Dabei</th><th>Punkte</th></tr></thead>
          <tbody>
            {#each teams as t}
              <tr>
                <td>{t.rank}</td>
                <td><span class="row" style="gap: 8px"><span class="hex dot" style="background: {t.color ?? '#B4B2A9'}"></span>{t.name ?? "Kleines Team"}</span></td>
                <td>{num(t.members)}</td>
                <td><span class="pts">{num(t.points)}</span></td>
              </tr>
            {/each}
          </tbody>
        </table>
      </div>
    {:else}
      <p class="empty">Noch keine Teams.</p>
    {/if}
  </section>
</div>

<style>
  .title { font-size: clamp(28px, 4.5vw, 42px); }
  .pct { font-family: var(--display); font-size: 28px; }
  .h3 { font-size: 20px; }
  .dot { width: 14px; height: 16px; }
  .code { background: var(--violet-5); border: 1px solid var(--violet-4); border-radius: var(--radius-sm); padding: 14px 18px; }
  .mono { font-family: ui-monospace, "SF Mono", Menlo, monospace; font-size: 26px; letter-spacing: 0.12em; color: var(--night); }
</style>
