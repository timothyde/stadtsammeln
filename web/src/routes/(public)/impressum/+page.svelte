<script lang="ts">
  import { env } from "$env/dynamic/public";
  import { readOperator } from "$lib/operator";

  const op = readOperator(env);
</script>

<svelte:head><title>Impressum · Stadtsammeln</title><meta name="robots" content="noindex" /></svelte:head>

<article class="wrap narrow page stack-lg">
  <h1>Impressum</h1>
  {#if !op.complete}
    <p class="notice warn">Die Angaben zum Betreiber fehlen: {op.missing.join(", ")} {op.missing.length === 1 ? "ist" : "sind"} nicht gesetzt (siehe hosting/README.md).</p>
  {/if}
  <section class="stack" style="gap: 6px">
    <h2>Angaben nach § 5 DDG</h2>
    <p>{op.name}<br />{op.street}<br />{op.city}</p>
  </section>
  <section class="stack" style="gap: 6px">
    <h2>Kontakt</h2>
    <p>E-Mail: <a href="mailto:{op.email}">{op.email}</a></p>
    <p class="small muted">Auch Kontaktstelle für Behörden und für Nutzerinnen und Nutzer nach dem Digital Services Act. Wir antworten auf Deutsch und Englisch.</p>
  </section>
  <section class="stack" style="gap: 6px">
    <h2>Verantwortlich für den Inhalt nach § 18 Abs. 2 MStV</h2>
    <p>{op.name}, Anschrift wie oben.</p>
  </section>
  <section class="stack" style="gap: 6px">
    <h2>Hinweis</h2>
    <p>Stadtsammeln ist ein unabhängiges, nicht kommerzielles Projekt und kein Angebot einer Stadt oder eines Abfallbetriebs. Der {#if env.PUBLIC_SOURCE_URL}<a href={env.PUBLIC_SOURCE_URL} rel="noopener">Quellcode</a>{:else}Quellcode{/if} steht unter der AGPL.</p>
    <p>Kartendaten © OpenStreetMap-Mitwirkende, verfügbar unter der Open Database License.</p>
  </section>
</article>
