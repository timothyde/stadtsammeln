<script lang="ts">
  import { enhance } from "$app/forms";
  let { data, form } = $props();
  const sent = $derived(Boolean(form?.sent));
</script>

<svelte:head><title>Anmelden · Stadtsammeln</title></svelte:head>

<section class="wrap narrow page stack-lg">
  <div class="stack">
    <p class="eyebrow">Für Veranstalter</p>
    <h1>Anmelden</h1>
    <p class="muted">Wir schicken dir einen Link und einen sechsstelligen Code per Mail. Ein Passwort gibt es nicht.
      Zum Mitspielen brauchst du kein Konto, nur die App.</p>
  </div>

  {#if data.fehler}
    <p class="notice bad" role="alert">Der Link hat nicht funktioniert, vielleicht in einem anderen Browser geöffnet. Gib den Code aus der Mail ein oder fordere einen neuen an.</p>
  {/if}
  {#if form?.error}
    <p class="notice bad" role="alert">{form.error}</p>
  {/if}

  {#if !sent}
    <form method="post" action="?/senden" class="card stack" use:enhance>
      <input type="hidden" name="weiter" value={data.weiter} />
      <div class="field">
        <label for="email">E-Mail-Adresse</label>
        <input id="email" name="email" type="email" autocomplete="email" required value={form?.email ?? ""} />
      </div>
      <div class="row"><button class="btn" type="submit">Link und Code schicken</button></div>
    </form>
  {:else}
    <div class="notice ok" role="status">Die Mail an <b>{form?.email}</b> ist unterwegs. Klick auf den Link darin oder gib hier den Code ein.</div>
    <form method="post" action="?/code" class="card stack" use:enhance>
      <input type="hidden" name="weiter" value={data.weiter} />
      <input type="hidden" name="email" value={form?.email ?? ""} />
      <div class="field">
        <label for="token">Code aus der Mail</label>
        <input id="token" name="token" type="text" inputmode="numeric" autocomplete="one-time-code" pattern={"[0-9 ]{6,7}"} maxlength="7" required />
      </div>
      <div class="row">
        <button class="btn" type="submit">Anmelden</button>
        <a class="btn ghost" href="/anmelden?weiter={encodeURIComponent(data.weiter)}">Andere Adresse</a>
      </div>
    </form>
  {/if}
  <p class="small muted">Mit der Anmeldung entsteht ein Konto. Was wir speichern und wann wir es löschen, steht in der <a href="/datenschutz">Datenschutzerklärung</a>.</p>
</section>
