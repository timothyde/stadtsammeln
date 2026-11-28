<script lang="ts">
  import { enhance } from "$app/forms";
  let { data, form } = $props();
  const vis = $derived(data.request.visibility ?? (data.request.template === "kurztest" ? "invite" : "public"));
</script>

<svelte:head><title>Sichtbarkeit · Challenge anfragen</title></svelte:head>

<form method="post" action="?/speichern" class="stack-lg" style="max-width: 860px" use:enhance>
  <h2 style="font-size: 24px">Öffentlich oder privat?</h2>
  {#if form?.error}<p class="notice bad" role="alert">{form.error}</p>{/if}
  <div class="choices" style="grid-template-columns: repeat(auto-fit, minmax(min(100%, 320px), 1fr))">
    <label class="choice">
      <input type="radio" name="visibility" value="public" checked={vis === "public"} />
      <span class="box">
        <b>Öffentlich</b>
        <small>In der App über Standort und Ortssuche zu finden, auf der Startseite gelistet, Teams aus der ganzen Gegend. Je Ort und Zeit gibt es nur eine öffentliche Challenge.</small>
      </span>
    </label>
    <label class="choice">
      <input type="radio" name="visibility" value="invite" checked={vis === "invite"} />
      <span class="box">
        <b>Privat</b>
        <small>Nur mit Einladungscode, etwa für einen Verein, eine Schulklasse ab 16 oder einen Test vor Ort. Nach dem Ende samt allen Daten gelöscht.</small>
      </span>
    </label>
  </div>
  <div class="row" style="justify-content: space-between">
    <button class="btn ghost" type="submit" name="zurueck" value="1">← Zeitraum</button>
    <button class="btn" type="submit">Weiter: Anlass</button>
  </div>
</form>
