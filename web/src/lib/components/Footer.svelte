<script lang="ts">
  import { env } from "$env/dynamic/public";
</script>

<footer>
  <div class="wrap foot">
    <div class="stack" style="gap: 6px">
      <a class="brand" href="/">Stadtsammeln</a>
      <p>Unabhängiges Projekt, kein Angebot einer Stadt oder eines Abfallbetriebs. Quellcode unter AGPL.</p>
      <p>Karte © OpenStreetMap-Mitwirkende</p>
    </div>
    <nav aria-label="Weitere Seiten" class="links">
      <a href="/spielregeln">Spielregeln</a>
      <a href="/spielregeln#sicher">Sicher sammeln</a>
      {#if env.PUBLIC_SOURCE_URL}<a href={env.PUBLIC_SOURCE_URL} rel="noopener">Quellcode</a>{/if}
      <a href="/impressum">Impressum</a>
      <a href="/datenschutz">Datenschutzerklärung</a>
      <a href="/anmelden">Anmelden</a>
    </nav>
  </div>
</footer>

<style>
  footer { border-top: 1px solid var(--line); background: var(--soft); color: var(--muted); font-size: 14px; margin-top: 48px; }
  .foot { display: flex; flex-wrap: wrap; gap: 20px 48px; justify-content: space-between; padding-top: 32px; padding-bottom: 40px; }
  .brand { color: var(--ink); text-decoration: none; font-family: var(--display); font-weight: 600; font-size: 16px; }
  .links { display: flex; flex-wrap: wrap; gap: 8px 20px; align-content: flex-start; }
  .links a { color: var(--muted); }
  .links a:hover { color: var(--violet-dark); }
</style>
