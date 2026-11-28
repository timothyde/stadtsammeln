<script lang="ts">
  let { data } = $props();
</script>

<svelte:head><title>Anfrage abgeschickt · Stadtsammeln</title></svelte:head>

<div class="narrow stack-lg" style="margin: 0 auto; text-align: center; align-items: center">
  <span class="hex" style="width: 64px; height: 72px; background: var(--violet-2)" aria-hidden="true"></span>
  <h1>Danke, deine Anfrage ist da</h1>
  <p class="muted">Du bekommst gleich eine Bestätigung per Mail. Wir sehen uns Gebiet und Zeitraum an und melden uns, meist innerhalb einer Woche. Bis wir entschieden haben, kannst du die Anfrage noch zurückziehen.</p>
  <div class="row" style="justify-content: center">
    <a class="btn" href="/meine/{data.request.id}">Anfrage ansehen</a>
    <a class="btn secondary" href="/">Zur Startseite</a>
  </div>
</div>
