<script lang="ts">
  // Karte einer Challenge wie auf der Landingpage im Mockup: Status, Zeitraum, Name, Kommune, Zahlen.
  import { CHALLENGE_STATUS, days, longDate, num, period } from "$lib/format";
  import type { Card } from "$lib/types";

  let { c, href = `/challenge/${c.id}` }: { c: Card; href?: string } = $props();
  const st = $derived(CHALLENGE_STATUS[c.status] ?? { label: c.status, tone: "" });
  const durationDays = $derived(Math.round((new Date(c.ends_at).getTime() - new Date(c.starts_at).getTime()) / 86400000));
</script>

<a class="cc" {href}>
  <span class="top"><span class="badge {st.tone}">{st.label}</span><span class="tiny muted">{period(c.starts_at, c.ends_at)}</span></span>
  <h3>{c.name}</h3>
  <span class="small muted">
    {#if c.municipality}Kommune {c.municipality}{/if}{#if c.host_name}{c.municipality ? " · " : ""}veranstaltet von {c.host_name}{/if}
  </span>
  {#if c.status === "running"}
    <span class="pct"><b>{num(c.cared_percent)} %</b> gesäubert</span>
    <span class="progress" aria-hidden="true"><span style="width: {Math.min(100, c.cared_percent)}%"></span></span>
    <span class="facts tiny">
      <span>noch {days(c.days_left)}</span><span>{num(c.members)} dabei</span><span>{num(c.teams)} Teams</span><span>{num(c.bags)} Säcke</span>
    </span>
  {:else}
    <span class="pct"><b>startet am {longDate(c.starts_at).replace(/ \d{4}$/, "")}</b></span>
    <span class="facts tiny"><span>{days(durationDays)}</span><span>{num(c.playable_tiles)} Kacheln</span><span>Teams gründen ab Start</span></span>
  {/if}
  {#if c.notice}<span class="notice info small">{c.notice}</span>{/if}
</a>

<style>
  .cc { display: flex; flex-direction: column; gap: 8px; background: #fff; border: 1px solid var(--line); border-radius: var(--radius); padding: 20px; color: var(--ink); text-decoration: none; }
  .cc:hover { border-color: var(--violet-3); color: var(--ink); }
  .top { display: flex; justify-content: space-between; gap: 8px; align-items: center; flex-wrap: wrap; }
  .pct b { font-family: var(--display); font-size: 20px; }
  .facts { display: flex; flex-wrap: wrap; gap: 4px 14px; color: var(--ink-2); }
</style>
