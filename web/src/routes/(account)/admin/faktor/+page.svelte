<script lang="ts">
  import { enhance } from "$app/forms";
  let { data, form } = $props();
  const enroll = $derived(form && "enroll" in form ? form.enroll : null);
  const factorId = $derived(enroll?.factorId ?? (form && "factorId" in form ? form.factorId : null) ?? data.factorId);
</script>

<svelte:head><title>Zweiter Faktor · Stadtsammeln</title></svelte:head>

<section class="wrap narrow page stack-lg">
  <div class="stack" style="gap: 8px">
    <p class="eyebrow">Super-Admin</p>
    <h1>Zweiter Faktor</h1>
    <p class="muted">Freigaben und die Verwaltung der Challenges gehen nur mit einem Code aus einer Authenticator-App, zusätzlich zur Anmeldung per Mail.</p>
  </div>
  {#if form && "error" in form && form.error}<p class="notice bad" role="alert">{form.error}</p>{/if}

  {#if !data.factorId && !enroll}
    <form method="post" action="?/einrichten" class="card stack" use:enhance>
      <p>Noch kein zweiter Faktor eingerichtet. Du brauchst eine Authenticator-App, etwa die Passwörter-App des iPhones, 1Password oder Aegis.</p>
      <div><button class="btn" type="submit">Einrichten</button></div>
    </form>
  {:else}
    <form method="post" action="?/bestaetigen" class="card stack" use:enhance>
      {#if enroll}
        <p>Scanne den Code mit deiner Authenticator-App und gib dann die sechs Ziffern ein.</p>
        <img src={enroll.qr} alt="QR-Code für die Authenticator-App" width="200" height="200" style="background: #fff; border-radius: 12px" />
        <details><summary>Code von Hand eingeben</summary><p class="small" style="font-family: ui-monospace, monospace; word-break: break-all">{enroll.secret}</p></details>
      {:else}
        <p>Gib den Code aus deiner Authenticator-App ein.</p>
      {/if}
      <input type="hidden" name="factorId" value={factorId} />
      <input type="hidden" name="weiter" value={data.weiter} />
      <div class="field" style="max-width: 220px">
        <label for="code">Code</label>
        <input id="code" name="code" type="text" inputmode="numeric" autocomplete="one-time-code" pattern={"[0-9 ]{6,7}"} maxlength="7" required />
      </div>
      <div><button class="btn" type="submit">Bestätigen</button></div>
    </form>
  {/if}
</section>
