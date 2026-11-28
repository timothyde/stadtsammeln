<script lang="ts">
  import { enhance } from "$app/forms";
  import { areaLabel, period } from "$lib/format";
  import { STEPS, stepOf } from "$lib/steps";

  let { data, form } = $props();
  const r = $derived(data.request);
  const o = $derived(data.organizer);
  const v = $derived((form && "values" in form && form.values ? form.values : null) as Record<string, unknown> | null);
  const hint = $derived(form && "hint" in form ? form.hint : null);
  // Nach dem Absenden zeigen die Fehler aus der Datenbank, was fehlt, sonst der gespeicherte Stand.
  const issues = $derived(
    (form && "errors" in form && Array.isArray(form.errors) ? form.errors : r.errors).filter((e: { code: string }) => e.code !== "terms_missing" || !!form),
  );
  const label = (k: string) => k === "konto" ? "Konto" : STEPS.find((s) => s.key === k)?.label ?? k;
</script>

<svelte:head><title>Anlass · Challenge anfragen</title></svelte:head>

<div class="split">
  <form method="post" action="?/absenden" class="stack-lg" use:enhance={() => async ({ update }) => update({ reset: false })}>
    <h2 style="font-size: 24px">Worum geht es?</h2>
    {#if form && "saved" in form}<p class="notice ok small" role="status">Gespeichert.</p>{/if}
    {#if form && "error" in form && form.error && !("errors" in form && form.errors)}<p class="notice bad" role="alert">{form.error}</p>{/if}

    <input type="hidden" name="has_org" value={o?.organization ? "1" : "0"} />
    <div class="sr-only" aria-hidden="true"><label for="website">Website</label><input id="website" name="website" type="text" tabindex="-1" autocomplete="off" /></div>

    <div class="field">
      <label for="name">Namensvorschlag</label>
      <input id="name" name="name" type="text" maxlength="80" value={String(v?.name ?? r.name ?? "")} aria-invalid={hint === "name" ? "true" : undefined} />
      <span class="help">Den Namen öffentlicher Challenges legen wir fest, etwa „Mitmach-Challenge Werne“. Dein Vorschlag hilft dabei.</span>
    </div>
    <div class="field">
      <label for="description">Wer seid ihr, was habt ihr vor?</label>
      <textarea id="description" name="description" maxlength="2000" rows="6" aria-invalid={hint === "description" ? "true" : undefined}>{String(v?.description ?? r.description ?? "")}</textarea>
      <span class="help">Nur für die Prüfung, nicht öffentlich. Wünsche zu Regelwerten gern hier.</span>
    </div>
    {#if o?.organization}
      <label class="check">
        <input type="checkbox" name="host_public" value="ja" checked={Boolean(v?.host_public ?? r.host_public)} />
        <span>„Veranstaltet von {o.organization}“ öffentlich nennen</span>
      </label>
    {/if}

    <fieldset class="box stack" style="gap: 10px">
      <legend>Bedingungen für Veranstalter</legend>
      <ul class="small terms">
        <li>Wir treten nicht im Namen einer Stadt auf, ohne deren Auftrag.</li>
        <li>„Sicher sammeln“ gilt für alle, die mitmachen.</li>
        <li>Versicherung und Material klären wir als Veranstaltung selbst.</li>
        <li>Der Betreiber kann die Anfrage ablehnen und die Challenge beenden.</li>
      </ul>
      <label class="check"><input type="checkbox" name="terms" value="ja" checked={Boolean(v?.terms) || !!r.terms_accepted_at} /> <span>Ich stimme den Bedingungen zu.</span></label>
    </fieldset>

    {#if r.status !== "draft"}<p class="notice info small">Die Anfrage ist abgeschickt. Änderungen gehen, bis wir entschieden haben; der Server rechnet die Vorschau dann neu.</p>{/if}
    {#if issues.length && r.status === "draft"}
      <div class="notice warn" role={form ? "alert" : undefined}>
        <b>Vor dem Absenden fehlt noch:</b>
        <ul>
          {#each issues as e}
            {@const s = stepOf(e.code)}
            <li>{e.message} {#if s !== "anlass"}<a href={s === "konto" ? "/konto" : `/anfragen/${r.id}/${s}`}>Zu „{label(s)}“</a>{/if}</li>
          {/each}
        </ul>
      </div>
    {/if}

    <div class="row" style="justify-content: space-between">
      <div class="row">
        <button class="btn ghost" type="submit" formaction="?/speichern" name="zurueck" value="1">← Sichtbarkeit</button>
        <button class="btn secondary" type="submit" formaction="?/speichern">Entwurf speichern</button>
      </div>
      {#if r.status === "draft"}
        <button class="btn" type="submit">Anfrage absenden</button>
      {:else}
        <a class="btn" href="/meine/{r.id}">Zur Anfrage</a>
      {/if}
    </div>
  </form>

  <aside class="card stack" style="gap: 10px; align-self: start">
    <h3>Deine Anfrage</h3>
    <dl class="facts">
      <dt>Gebiet</dt><dd>{areaLabel(r.area_kind, r.zones, r.circle_radius_m)}</dd>
      <dt>Zeitraum</dt><dd>{period(r.starts_at, r.ends_at)}</dd>
      <dt>Vorlage</dt><dd>{r.template_name ?? "–"}</dd>
      <dt>Sichtbarkeit</dt><dd>{r.visibility === "public" ? "öffentlich" : r.visibility === "invite" ? "privat mit Code" : "–"}</dd>
    </dl>
    <p class="tiny muted">Nach dem Absenden bekommst du eine Bestätigung per Mail. Bis wir entscheiden, kannst du die Anfrage zurückziehen.</p>
  </aside>
</div>

<style>
  .terms { margin: 0; padding-left: 20px; display: flex; flex-direction: column; gap: 4px; }
  h3 { font-size: 18px; }
</style>
