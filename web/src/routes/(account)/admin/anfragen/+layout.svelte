<script lang="ts">
  import { page } from "$app/state";
  import { areaLabel, period, REQUEST_STATUS } from "$lib/format";

  let { data, children } = $props();
  const qs = $derived(data.filter === "alle" ? "" : `?status=${data.filter}`);
  const openCount = $derived((data.counts.neu ?? 0) + (data.counts.pruefung ?? 0));
</script>

<svelte:head><title>Anfragen · Stadtsammeln</title></svelte:head>

<section class="wrap wide page stack-lg">
  <div class="stack" style="gap: 6px">
    <h1>Anfragen</h1>
    <p class="muted">{openCount === 0 ? "Keine offene Anfrage." : openCount === 1 ? "Eine offene Anfrage." : `${openCount} offene Anfragen.`} Kontaktdaten sieht nur der Super-Admin.</p>
  </div>
  <nav class="pills" aria-label="Filter">
    {#each Object.entries(data.filters) as [k, label]}
      <a class="pill" href="{page.url.pathname}{k === 'alle' ? '' : `?status=${k}`}" aria-current={data.filter === k ? "page" : undefined}>{label} <span class="count">{data.counts[k]}</span></a>
    {/each}
  </nav>
  <div class="board">
    <div class="side">
      {#each data.list as r (r.id)}
        {@const st = REQUEST_STATUS[r.status] ?? { label: r.status, tone: "" }}
        <a class="item" href="/admin/anfragen/{r.id}{qs}" aria-current={page.params.id === r.id ? "page" : undefined}>
          <span class="l1"><span>{r.name ?? "Ohne Namen"}</span><span class="badge {st.tone}">{st.label}</span></span>
          <span class="l2">{r.organization ?? [r.first_name, r.last_name].filter(Boolean).join(" ")} · {areaLabel(r.area_kind, r.zones, r.circle_radius_m)}</span>
          <span class="l3">{period(r.starts_at, r.ends_at)} · {r.visibility === "invite" ? "privat" : "öffentlich"}{r.job_task === "preview" ? " · Vorschau läuft" : ""}{r.job_error ? " · Job-Fehler" : ""}</span>
          {#if r.warnings?.length}<span class="badge warn" style="align-self: flex-start">{r.warnings.length} {r.warnings.length === 1 ? "Hinweis" : "Hinweise"}</span>{/if}
        </a>
      {:else}
        <p class="empty">Keine Anfrage in diesem Filter.</p>
      {/each}
    </div>
    <div class="detail">{@render children()}</div>
  </div>
</section>
