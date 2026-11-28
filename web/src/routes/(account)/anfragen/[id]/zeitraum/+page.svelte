<script lang="ts">
  import { enhance } from "$app/forms";
  import { localInput, rulesText } from "$lib/format";

  let { data, form } = $props();
  const r = $derived(data.request);
  const v = $derived((form && "values" in form && form.values ? form.values : null) as Record<string, string> | null);
  const tpl = $derived(v?.template ?? r.template ?? "kommune_21");
  const hint = $derived(form && "hint" in form ? form.hint : null);
  const periodIssue = $derived(r.errors.find((e) => ["start_past", "too_short", "too_long"].includes(e.code)));
</script>

<svelte:head><title>Zeitraum · Challenge anfragen</title></svelte:head>

<form method="post" action="?/speichern" class="stack-lg narrow-form" use:enhance>
  <div class="stack" style="gap: 6px">
    <h2>Wann und mit welchen Regeln?</h2>
    <p class="muted small">Zeiten in deutscher Zeit. Lässt du das Ende leer, gilt die Dauer der Vorlage.</p>
  </div>
  {#if form && "error" in form && form.error}<p class="notice bad" role="alert">{form.error}</p>{/if}
  {#if !form && periodIssue}<p class="notice warn small">{periodIssue.message}</p>{/if}

  <div class="fields">
    <div class="field">
      <label for="starts_at">Start</label>
      <input id="starts_at" name="starts_at" type="datetime-local" value={v?.starts_at ?? localInput(r.starts_at)} aria-invalid={hint === "period" ? "true" : undefined} />
    </div>
    <div class="field">
      <label for="ends_at">Ende <span class="opt">leer = Dauer der Vorlage</span></label>
      <input id="ends_at" name="ends_at" type="datetime-local" value={v?.ends_at ?? localInput(r.ends_at)} aria-invalid={hint === "period" ? "true" : undefined} />
    </div>
  </div>

  <fieldset class="stack" style="gap: 10px">
    <legend>Vorlage</legend>
    <div class="choices tpl">
      {#each data.templates as t (t.key)}
        <label class="choice">
          <input type="radio" name="template" value={t.key} checked={tpl === t.key} />
          <span class="box">
            <b>{t.name}</b>
            <small>{t.description}</small>
            <dl class="facts rules">
              {#each rulesText(t.rules) as x}<dt>{x.label}</dt><dd>{x.value}</dd>{/each}
            </dl>
          </span>
        </label>
      {/each}
    </div>
    <p class="tiny muted">Einzelne Werte ändert nur der Super-Admin, etwa auf eure Bitte in der Beschreibung.</p>
  </fieldset>

  <div class="row" style="justify-content: space-between">
    <button class="btn ghost" type="submit" name="zurueck" value="1">← Gebiet</button>
    <button class="btn" type="submit">Weiter: Öffentlich oder privat</button>
  </div>
</form>

<style>
  h2 { font-size: 24px; }
  .narrow-form { max-width: 860px; }
  .tpl { grid-template-columns: repeat(auto-fit, minmax(min(100%, 320px), 1fr)); }
  .rules { font-size: 13px; margin-top: 8px; gap: 3px 12px; }
</style>
