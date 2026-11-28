<script lang="ts">
  import { env } from "$env/dynamic/public";
</script>

<svelte:head><title>Impressum · Stadtsammeln</title><meta name="robots" content="noindex" /></svelte:head>

<article class="wrap narrow page stack-lg">
  <h1>Impressum</h1>
  <p class="notice warn">Entwurf: Die markierten Angaben fehlen noch. Vor dem ersten fremden Veranstalter müssen sie stehen.</p>
  <section class="stack" style="gap: 6px">
    <h2>Angaben nach § 5 DDG</h2>
    <p><span class="placeholder">[NAME]</span><br /><span class="placeholder">[ANSCHRIFT]</span><br /><span class="placeholder">[POSTLEITZAHL UND ORT]</span></p>
  </section>
  <section class="stack" style="gap: 6px">
    <h2>Kontakt</h2>
    <p>E-Mail: <span class="placeholder">[KONTAKTADRESSE]</span></p>
    <p class="small muted">Auch Kontaktstelle für Behörden und für Nutzerinnen und Nutzer nach dem Digital Services Act. Wir antworten auf Deutsch und Englisch.</p>
  </section>
  <section class="stack" style="gap: 6px">
    <h2>Verantwortlich für den Inhalt</h2>
    <p><span class="placeholder">[NAME]</span>, Anschrift wie oben.</p>
  </section>
  <section class="stack" style="gap: 6px">
    <h2>Hinweis</h2>
    <p>Stadtsammeln ist ein unabhängiges, nicht kommerzielles Projekt und kein Angebot einer Stadt oder eines Abfallbetriebs. Der {#if env.PUBLIC_SOURCE_URL}<a href={env.PUBLIC_SOURCE_URL} rel="noopener">Quellcode</a>{:else}Quellcode{/if} steht unter der AGPL.</p>
    <p>Kartendaten © OpenStreetMap-Mitwirkende, verfügbar unter der Open Database License.</p>
  </section>
</article>
