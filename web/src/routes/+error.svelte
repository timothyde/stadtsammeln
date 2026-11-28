<script lang="ts">
  import { page } from "$app/state";
  const title = $derived(page.status === 404 ? "Nicht gefunden" : "Fehler");
</script>

<svelte:head><title>{title} · Stadtsammeln</title><meta name="robots" content="noindex" /></svelte:head>

<section class="wrap narrow page stack" style="gap: 12px">
  <span class="eyebrow">{page.status}</span>
  <h1>{title}</h1>
  <p class="muted">{page.error?.message ?? "Da ist etwas schiefgegangen."}</p>
  <p><a href="/">Zur Startseite</a></p>
</section>
