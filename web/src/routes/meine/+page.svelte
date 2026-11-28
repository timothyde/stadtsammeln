<script lang="ts">
  import RequestItem from "$lib/components/RequestItem.svelte";
  let { data } = $props();
  const open = $derived(data.requests.filter((r) => ["draft", "submitted", "in_review", "approved"].includes(r.status)));
  // Angelegt, aber gelöscht (keine Challenge mehr) zählt zu „Abgeschlossen“.
  const created = $derived(data.requests.filter((r) => r.status === "created" && r.challenge_status));
  const closed = $derived(data.requests.filter((r) => ["rejected", "withdrawn", "cancelled"].includes(r.status) || (r.status === "created" && !r.challenge_status)));
</script>

<svelte:head><title>Meine Challenges · Stadtsammeln</title></svelte:head>

<section class="wrap page stack-lg">
  <div class="row" style="justify-content: space-between">
    <div class="stack" style="gap: 6px">
      <h1>Meine Challenges</h1>
      <p class="muted">Deine Anfragen und Challenges, nur in Zahlen. Wer wo gesammelt hat, sieht niemand, auch du nicht.</p>
    </div>
    <a class="btn" href="/anfragen">Challenge anfragen</a>
  </div>

  {#if !data.requests.length}
    <div class="empty stack" style="align-items: center">
      <p>Noch keine Anfrage.</p>
      <a class="btn dashed" href="/anfragen">Erste Challenge anfragen</a>
    </div>
  {/if}

  {#if created.length}
    <section class="stack" style="gap: 10px"><h2 class="h">Challenges</h2><div class="grid">{#each created as r (r.id)}<RequestItem {r} />{/each}</div></section>
  {/if}
  {#if open.length}
    <section class="stack" style="gap: 10px"><h2 class="h">Offene Anfragen</h2><div class="grid">{#each open as r (r.id)}<RequestItem {r} />{/each}</div></section>
  {/if}
  {#if closed.length}
    <section class="stack" style="gap: 10px"><h2 class="h">Abgeschlossen</h2><div class="grid">{#each closed as r (r.id)}<RequestItem {r} />{/each}</div></section>
  {/if}
</section>

<style>
  .h { font-size: 20px; }
</style>
