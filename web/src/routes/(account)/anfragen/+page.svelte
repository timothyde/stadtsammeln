<script lang="ts">
  import { enhance } from "$app/forms";
  import { replaceState } from "$app/navigation";
  import { onMount } from "svelte";
  import { areaLabel, dateTime } from "$lib/format";

  let { data, form } = $props();
  let ags = $state("");

  // „Challenge anregen“ aus der App: Die Kommune steht im Fragment (#ags=…), das nie an den Server
  // geht. Wir merken sie uns im Tab, bis die Anfrage angelegt ist, und nehmen sie aus der Adresse.
  onMount(() => {
    const m = /(?:^|[#&])ags=([0-9]{8})(?:&|$)/.exec(location.hash);
    try {
      if (m) sessionStorage.setItem("anfragen.ags", m[1]);
      ags = sessionStorage.getItem("anfragen.ags") ?? "";
    } catch {
      ags = m?.[1] ?? "";
    }
    // Erst nach dem Start des Routers, sonst wirft replaceState.
    if (m) setTimeout(() => replaceState(location.pathname + location.search, {}), 0);
  });
  function used() {
    try { sessionStorage.removeItem("anfragen.ags"); } catch { /* egal */ }
  }
</script>

<svelte:head><title>Challenge anfragen · Stadtsammeln</title></svelte:head>

<section class="wrap narrow page stack-lg">
  <div class="stack" style="gap: 8px">
    <p class="eyebrow">Challenge anfragen</p>
    <h1>Eine Challenge für euer Gebiet</h1>
    <p class="muted">In vier Schritten: Gebiet, Zeitraum und Regeln, öffentlich oder privat, Anlass. Wir prüfen jede Anfrage von Hand und melden uns per Mail, meist innerhalb einer Woche. Kostenlos, ohne Vertrag.</p>
  </div>

  {#if form?.error}<p class="notice bad" role="alert">{form.error}</p>{/if}

  {#if data.state === "login"}
    <div class="card stack">
      <h2 style="font-size: 22px">Zuerst anmelden</h2>
      <p>Anfragen gehen nur mit Konto. Du bekommst einen Anmeldelink per Mail, ein Passwort gibt es nicht.</p>
      <div><a class="btn" href="/anmelden?weiter=/anfragen">Anmelden</a></div>
      {#if ags}<p class="small muted">Die Kommune aus der App merken wir uns in diesem Tab bis nach der Anmeldung.</p>{/if}
    </div>
  {:else if data.state === "contact"}
    <div class="card stack">
      <h2 style="font-size: 22px">Kontaktdaten hinterlegen</h2>
      <p>Vor der ersten Anfrage brauchen wir Name und Anschrift. Die sieht nur der Betreiber, öffentlich stehen sie nie.</p>
      <div><a class="btn" href="/konto?weiter=/anfragen">Kontaktdaten eingeben</a></div>
    </div>
  {:else}
    {#if data.organizer?.blocked}
      <p class="notice bad">Dein Konto ist gesperrt. Anfragen sind nicht möglich.</p>
    {:else}
      <form method="post" action="?/neu" class="card stack" use:enhance={() => { used(); return async ({ update }) => update(); }}>
        <input type="hidden" name="ags" value={ags} />
        <div class="sr-only" aria-hidden="true"><label for="website">Website</label><input id="website" name="website" type="text" tabindex="-1" autocomplete="off" /></div>
        <h2 style="font-size: 22px">Neue Anfrage</h2>
        {#if ags}<p class="notice info small">Die Kommune aus der App ist schon als Gebiet eingetragen. Du kannst sie im ersten Schritt ändern.</p>{/if}
        <p class="small muted">Offene Anfragen: {data.organizer?.open_requests} von höchstens {data.organizer?.open_requests_max}.</p>
        <div><button class="btn" type="submit" disabled={(data.organizer?.open_requests ?? 0) >= (data.organizer?.open_requests_max ?? 3)}>Anfrage beginnen</button></div>
      </form>
    {/if}

    {#if data.drafts.length}
      <section class="stack" style="gap: 10px">
        <h2 style="font-size: 20px">Entwürfe</h2>
        {#each data.drafts as d (d.id)}
          <a class="item" href="/anfragen/{d.id}/gebiet">
            <span class="l1"><span>{d.name ?? "Ohne Namen"}</span><span class="badge">Entwurf</span></span>
            <span class="l2">{areaLabel(d.area_kind, d.zones)}</span>
            <span class="l3">zuletzt geändert {dateTime(d.updated_at)}</span>
          </a>
        {/each}
        <p class="tiny muted">Entwürfe löschen wir nach 30 Tagen ohne Änderung.</p>
      </section>
    {/if}
    <p class="small"><a href="/meine">Meine Challenges und abgeschickte Anfragen</a></p>
  {/if}
</section>
