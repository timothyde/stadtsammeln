<script lang="ts">
  import { page } from "$app/state";
  import { CHALLENGE_STATUS, days, inDays, num, ORIGIN, period } from "$lib/format";

  let { data, children } = $props();
  const qs = $derived(new URLSearchParams({ ...(data.filter !== "alle" ? { status: data.filter } : {}), ...(data.q ? { q: data.q } : {}) }).toString());
  const running = $derived(data.counts.laeuft ?? 0);
  const planned = $derived(data.counts.geplant ?? 0);
</script>

<svelte:head><title>Alle Challenges · Stadtsammeln</title></svelte:head>

<section class="wrap wide page stack-lg">
  <div class="row" style="justify-content: space-between; align-items: flex-end">
    <div class="stack" style="gap: 6px">
      <h1>Alle Challenges</h1>
      <p class="muted">{num(data.counts.alle)} insgesamt, {num(running)} {running === 1 ? "läuft" : "laufen"}, {num(planned)} geplant. Öffentliche und private, auch ohne Anfrage.</p>
    </div>
    <form method="get" class="row" role="search">
      {#if data.filter !== "alle"}<input type="hidden" name="status" value={data.filter} />{/if}
      <label for="suche" class="sr-only">Suche</label>
      <input id="suche" name="q" type="search" value={data.q} placeholder="Name oder Kommune" style="width: 220px; min-height: 40px; border-radius: 999px; padding: 8px 14px" />
    </form>
  </div>
  <nav class="pills" aria-label="Filter">
    {#each Object.entries(data.filters) as [k, label]}
      <a class="pill" href="{page.url.pathname}?{new URLSearchParams({ ...(k !== 'alle' ? { status: k } : {}), ...(data.q ? { q: data.q } : {}) })}" aria-current={data.filter === k ? "page" : undefined}>{label} <span class="count">{data.counts[k]}</span></a>
    {/each}
  </nav>
  <div class="board">
    <div class="side">
      {#each data.list as c (c.id)}
        {@const st = CHALLENGE_STATUS[c.status] ?? { label: c.status, tone: "" }}
        <a class="item" href="/admin/challenges/{c.id}{qs ? `?${qs}` : ''}" aria-current={page.params.id === c.id ? "page" : undefined}>
          <span class="l1"><span>{c.name}</span><span class="badge {st.tone}">{st.label}</span></span>
          <span class="l2">{c.municipality ?? "ohne Kommune"} · {c.visibility === "invite" ? "privat" : "öffentlich"} · {c.request_id ? (c.organization ?? c.organizer_name ?? "Anfrage") : ORIGIN[c.origin] ?? c.origin}</span>
          <span class="l3">{period(c.starts_at, c.ends_at)}{c.status === "running" ? ` · noch ${days(c.card.days_left)}` : c.card.days_to_start ? ` · ${inDays(c.card.days_to_start)}` : ""} · {num(c.members)} dabei · {num(c.card.teams)} Teams · {num(c.card.cared_percent)} %</span>
        </a>
      {:else}
        <p class="empty">Keine Challenge passt zu Filter und Suche.</p>
      {/each}
    </div>
    <div class="detail">{@render children()}</div>
  </div>
</section>
