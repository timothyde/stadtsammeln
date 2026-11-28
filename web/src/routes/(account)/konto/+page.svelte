<script lang="ts">
  import { enhance } from "$app/forms";
  import { longDate, ORG_KIND } from "$lib/format";

  let { data, form } = $props();
  const o = $derived(data.organizer);
  // Nach einem Fehler die eingegebenen Werte behalten.
  const v = $derived((form && "values" in form && form.values ? form.values : o ?? {}) as Record<string, string | null>);
  const hint = $derived(form && "hint" in form ? form.hint : null);
  const err = (f: string) => (hint === f ? (form as { error?: string })?.error : null);
</script>

<svelte:head><title>Konto · Stadtsammeln</title></svelte:head>

<section class="wrap narrow page stack-lg">
  <div class="stack" style="gap: 8px">
    <p class="eyebrow">Konto</p>
    <h1>Deine Kontaktdaten</h1>
    <p class="muted">Angemeldet als <b>{o?.email}</b>. Name und Anschrift brauchen wir, bevor du eine Challenge anfragst.</p>
  </div>

  {#if data.saved}<p class="notice ok" role="status">Gespeichert.</p>{/if}
  {#if o?.blocked}<p class="notice bad">Dein Konto ist gesperrt. Anfragen sind nicht möglich. Bei Fragen schreib uns.</p>{/if}
  {#if o?.delete_after}<p class="notice warn">Dein Konto wird gelöscht, sobald deine Challenge vorbei ist (am {longDate(o.delete_after)}). Bis dahin ist es gesperrt.</p>{/if}
  {#if form && "error" in form && form.error && !["first_name", "last_name", "street", "house_number", "postal_code", "city", "organization", "organization_kind", "phone"].includes(String(hint))}
    <p class="notice bad" role="alert">{form.error}</p>
  {/if}

  <form method="post" action="?/speichern" class="card stack-lg" use:enhance>
    {#if data.weiter}<input type="hidden" name="weiter" value={data.weiter} />{/if}
    <div class="fields">
      <div class="field">
        <label for="first_name">Vorname</label>
        <input id="first_name" name="first_name" type="text" autocomplete="given-name" required maxlength="80" value={v.first_name ?? ""} aria-invalid={err("first_name") ? "true" : undefined} />
        {#if err("first_name")}<span class="err">{err("first_name")}</span>{/if}
      </div>
      <div class="field">
        <label for="last_name">Nachname</label>
        <input id="last_name" name="last_name" type="text" autocomplete="family-name" required maxlength="80" value={v.last_name ?? ""} aria-invalid={err("last_name") ? "true" : undefined} />
        {#if err("last_name")}<span class="err">{err("last_name")}</span>{/if}
      </div>
    </div>
    <div class="fields">
      <div class="field">
        <label for="street">Straße</label>
        <input id="street" name="street" type="text" autocomplete="address-line1" required maxlength="120" value={v.street ?? ""} aria-invalid={err("street") ? "true" : undefined} />
        {#if err("street")}<span class="err">{err("street")}</span>{/if}
      </div>
      <div class="field small-field">
        <label for="house_number">Hausnummer</label>
        <input id="house_number" name="house_number" type="text" required maxlength="20" value={v.house_number ?? ""} aria-invalid={err("house_number") ? "true" : undefined} />
        {#if err("house_number")}<span class="err">{err("house_number")}</span>{/if}
      </div>
    </div>
    <div class="fields">
      <div class="field small-field">
        <label for="postal_code">Postleitzahl</label>
        <input id="postal_code" name="postal_code" type="text" inputmode="numeric" autocomplete="postal-code" required pattern={"[0-9]{5}"} maxlength="5" value={v.postal_code ?? ""} aria-invalid={err("postal_code") ? "true" : undefined} />
        {#if err("postal_code")}<span class="err">{err("postal_code")}</span>{/if}
      </div>
      <div class="field">
        <label for="city">Ort</label>
        <input id="city" name="city" type="text" autocomplete="address-level2" required maxlength="80" value={v.city ?? ""} aria-invalid={err("city") ? "true" : undefined} />
        {#if err("city")}<span class="err">{err("city")}</span>{/if}
      </div>
    </div>
    <p class="notice info small">Deine Anschrift sieht nur der Betreiber. Sie steht nirgends öffentlich und dient nur dazu, nachvollziehen zu können, wer eine Challenge veranstaltet.</p>

    <fieldset class="stack" style="gap: 12px">
      <legend>Organisation <span class="opt">freiwillig</span></legend>
      <p class="small muted">Wer für eine Organisation anfragt, gibt oben deren Anschrift an.</p>
      <div class="fields">
        <div class="field">
          <label for="organization">Name der Organisation <span class="opt">freiwillig</span></label>
          <input id="organization" name="organization" type="text" autocomplete="organization" maxlength="120" value={v.organization ?? ""} aria-invalid={err("organization") ? "true" : undefined} />
          {#if err("organization")}<span class="err">{err("organization")}</span>{/if}
        </div>
        <div class="field">
          <label for="organization_kind">Art</label>
          <select id="organization_kind" name="organization_kind">
            <option value="">–</option>
            {#each Object.entries(ORG_KIND) as [k, l]}<option value={k} selected={v.organization_kind === k}>{l}</option>{/each}
          </select>
        </div>
      </div>
      <div class="field">
        <label for="phone">Telefon <span class="opt">freiwillig</span></label>
        <input id="phone" name="phone" type="tel" autocomplete="tel" maxlength="30" value={v.phone ?? ""} aria-invalid={err("phone") ? "true" : undefined} />
        {#if err("phone")}<span class="err">{err("phone")}</span>{/if}
      </div>
    </fieldset>
    <div class="row"><button class="btn" type="submit">{data.weiter ? "Speichern und weiter" : "Speichern"}</button></div>
  </form>

  {#if o && !o.is_admin && !o.delete_after}
    <section class="danger-zone">
      <span class="eyebrow">Konto löschen</span>
      <p class="small">Löscht Konto, Kontaktdaten und Entwürfe, offene Anfragen werden zurückgezogen. Ist eine deiner Challenges geplant oder läuft sie, löschen wir erst nach deren Ende, bis dahin ist das Konto gesperrt.</p>
      {#if form && "deleteError" in form}<p class="err small">{form.deleteError}</p>{/if}
      {#if form && "deleteAfter" in form && form.deleteAfter}<p class="notice warn small">Vorgemerkt: Wir löschen das Konto nach dem Ende deiner Challenge am {longDate(form.deleteAfter)}.</p>{/if}
      <form method="post" action="?/loeschen" class="stack" style="gap: 10px">
        <label class="check"><input type="checkbox" name="bestaetigt" value="ja" required /> Ich will mein Konto löschen.</label>
        <div><button class="btn danger secondary" type="submit">Konto löschen</button></div>
      </form>
    </section>
  {/if}
</section>

<style>
  .small-field { max-width: 200px; }
</style>
