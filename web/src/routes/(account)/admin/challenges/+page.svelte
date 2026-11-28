<script lang="ts">
  import { page } from "$app/state";
</script>

<svelte:head><title>Alle Challenges · Stadtsammeln</title></svelte:head>

{#if page.url.searchParams.get("geloescht") === "abgesagt"}
  <p class="notice ok" role="status">Abgesagt und gelöscht. Die Veranstalter bekommen eine Mail mit der Begründung.</p>
{:else if page.url.searchParams.has("geloescht")}
  <p class="notice ok" role="status">Gelöscht. Die Anfrage bleibt mit Name und Entscheidung im Protokoll.</p>
{/if}
<div class="empty" style="padding: 48px 18px">Wähle links eine Challenge.</div>
