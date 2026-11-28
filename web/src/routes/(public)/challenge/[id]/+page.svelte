<script lang="ts">
  import ChallengeView from "$lib/components/ChallengeView.svelte";
  let { data } = $props();
  const p = $derived(data.page);
</script>

<svelte:head>
  <title>{p.name} · Stadtsammeln</title>
  {#if p.visibility !== "public"}<meta name="robots" content="noindex" />{/if}
</svelte:head>

<section class="wrap page stack-lg">
  <a class="small" href={p.viewer === "admin" ? `/admin/challenges/${p.id}` : p.viewer === "host" ? "/meine" : "/#challenges"}>← {p.viewer === "admin" ? "Zur Verwaltung" : p.viewer === "host" ? "Meine Challenges" : "Alle Challenges"}</a>
  <ChallengeView c={p} teams={p.teams_ranking} area={p.area_geojson} bbox={p.bbox} inviteCode={p.invite_code} />
  <div class="card row" style="justify-content: space-between">
    <div class="stack grow" style="gap: 4px">
      <h2 style="font-size: 20px">Mitmachen</h2>
      <p class="small muted">{p.visibility === "public" ? "Die App findet die Challenge über deinen Standort oder deinen Ort." : "Private Challenge: Beitreten geht in der App nur mit dem Einladungscode."}</p>
    </div>
    <a class="btn" href="/#app">App laden</a>
  </div>
</section>
