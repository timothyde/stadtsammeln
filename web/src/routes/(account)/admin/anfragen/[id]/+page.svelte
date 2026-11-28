<script lang="ts">
  import { enhance } from "$app/forms";
  import { invalidate } from "$app/navigation";
  import Map from "$lib/components/Map.svelte";
  import { areaLabel, dateTime, km, localInput, longDate, num, ORG_KIND, period, REQUEST_STATUS, rulesText } from "$lib/format";

  let { data, form } = $props();
  const r = $derived(data.r);
  const st = $derived(REQUEST_STATUS[r.status] ?? { label: r.status, tone: "" });
  const open = $derived(["submitted", "in_review"].includes(r.status));
  const v = $derived((form && "values" in form && form.values ? form.values : null) as Record<string, string> | null);
  const errorsNoPreview = $derived(r.errors.filter((e) => e.code !== "terms_missing"));
  const sentence = (t: string) => (/[.!?]$/.test(t) ? t : `${t}.`);

  // Das Öffnen setzt „In Prüfung“, die Liste daneben wurde parallel geladen: einmal nachladen.
  let synced = "";
  $effect(() => {
    const item = data.list?.find((x) => x.id === r.id);
    if (item && item.status !== r.status && synced !== r.id + r.status) {
      synced = r.id + r.status;
      invalidate("admin:anfragen");
    }
  });
  const mail = $derived(r.email ? `mailto:${r.email}?subject=${encodeURIComponent(`Deine Anfrage „${r.name ?? "Challenge"}“`)}` : null);
</script>

<svelte:head><title>{r.name ?? "Anfrage"} · Anfragen</title></svelte:head>

<div class="stack-lg">
  <div class="stack" style="gap: 8px">
    <div class="row"><span class="badge {st.tone}">{st.label}</span><span class="small muted">eingegangen {dateTime(r.submitted_at)}</span>
      {#if r.challenge_id}<a class="small" href="/admin/challenges/{r.challenge_id}">Zur Challenge</a>{/if}</div>
    <h2 class="title">{r.name ?? "Ohne Namen"}</h2>
    <p class="muted">{areaLabel(r.area_kind, r.zones, r.circle_radius_m)} · {period(r.starts_at, r.ends_at)} · {r.visibility === "invite" ? "privat" : "öffentlich"} · {r.template_name}</p>
  </div>

  {#if form && "done" in form}<p class="notice ok" role="status">{form.done}</p>{/if}
  {#if form && "error" in form && form.error}<p class="notice bad" role="alert">{form.error}</p>{/if}
  {#if r.decision_reason && !open}<p class="notice">Begründung der Entscheidung: {r.decision_reason}</p>{/if}
  {#if r.closed_reason}<p class="notice warn">{r.closed_reason}</p>{/if}

  <div class="split">
    <div class="stack">
      <Map area={r.area_geojson} tilesUrl={r.preview?.tiles && !r.preview?.too_large ? `/admin/anfragen/${r.id}/kacheln` : null}
           circle={r.area_kind === "circle" && r.circle_lat !== null ? { lat: r.circle_lat, lon: r.circle_lon!, radius_m: r.circle_radius_m ?? 1000 } : null}
           label="Gebiet und Vorschau der Anfrage" tall />
      <div class="legend"><span><i style="background: #7F77DD"></i>spielbar</span><span><i style="background: #D9D6CC"></i>nicht spielbar</span></div>
      <div class="stats">
        <div class="stat"><b>{num(r.preview?.tiles)}</b><span>Kacheln samt Ring</span></div>
        <div class="stat"><b>{num(r.preview?.playable)}</b><span>spielbar</span></div>
        <div class="stat"><b>{km(r.preview?.reach_m)}</b><span>Reichweite</span></div>
        <div class="stat"><b>{num(r.preview?.area_km2, 2)}</b><span>km²</span></div>
      </div>
      <p class="small muted">
        Mittelpunkt: {r.center_name ?? "–"}.
        {#if r.job_task === "preview"}Der Job rechnet die Vorschau{r.job_attempts ? `, Versuch ${r.job_attempts}` : ""}.{/if}
        {#if r.job_task === "create"}Der Job legt die Challenge an.{/if}
        {#if r.job_task === "tiles"}Der Job lädt die Umrisse hoch.{/if}
        {#if r.preview?.osm === false}Ohne Daten aus OpenStreetMap gerechnet (zu groß).{:else if r.preview?.osm_date}Daten aus OpenStreetMap, Stand {longDate(r.preview.osm_date)}.{/if}
      </p>
      {#if r.job_error}
        <div class="notice bad row" style="justify-content: space-between">
          <span>Job-Fehler: {r.job_error}</span>
          <form method="post" action="?/erneut" use:enhance><button class="btn small secondary" type="submit">Erneut versuchen</button></form>
        </div>
      {/if}
      {#if r.warnings.length}
        <div class="notice warn"><b>Hinweise</b><ul>{#each r.warnings as w}<li>{w.message}</li>{/each}</ul></div>
      {/if}
      {#if open && errorsNoPreview.length}
        <div class="notice bad"><b>Vor der Freigabe</b><ul>{#each errorsNoPreview as e}<li>{e.message}</li>{/each}</ul></div>
      {/if}

      <section class="card stack">
        <h3>Anlass</h3>
        <p style="white-space: pre-line">{r.description ?? "–"}</p>
        {#if r.organization}<p class="small muted">{r.host_public ? `Möchte öffentlich als Veranstalter genannt werden: ${sentence(r.organization)}` : "Möchte nicht öffentlich genannt werden."}</p>{/if}
      </section>

      {#if open}
        <form method="post" action="?/aendern" class="card stack" use:enhance={() => async ({ update }) => update({ reset: false })}>
          <h3>Werte</h3>
          <p class="small muted">Die anfragende Person sieht geänderte Werte. Das Gebiet ändert sich nur über die Anfrage selbst.</p>
          <div class="field"><label for="name">Name</label><input id="name" name="name" type="text" maxlength="80" value={v?.name ?? r.name ?? ""} /></div>
          <div class="fields">
            <div class="field"><label for="municipality">Kommune</label><input id="municipality" name="municipality" type="text" maxlength="80" value={v?.municipality ?? r.municipality ?? ""} /></div>
            <div class="field"><label for="municipality_ags">Gemeindeschlüssel</label><input id="municipality_ags" name="municipality_ags" type="text" inputmode="numeric" pattern={"[0-9]{8}"} maxlength="8" value={v?.municipality_ags ?? r.municipality_ags ?? ""} /></div>
          </div>
          <div class="fields">
            <div class="field"><label for="starts_at">Start</label><input id="starts_at" name="starts_at" type="datetime-local" value={localInput(r.starts_at)} /></div>
            <div class="field"><label for="ends_at">Ende</label><input id="ends_at" name="ends_at" type="datetime-local" value={localInput(r.ends_at)} /></div>
          </div>
          <div class="fields">
            <div class="field"><label for="template">Vorlage</label>
              <select id="template" name="template">{#each data.templates as t}<option value={t.key} selected={(v?.template ?? r.template) === t.key}>{t.name}</option>{/each}</select></div>
            <div class="field"><label for="visibility">Sichtbarkeit</label>
              <select id="visibility" name="visibility"><option value="public" selected={(v?.visibility ?? r.visibility) === "public"}>öffentlich</option><option value="invite" selected={(v?.visibility ?? r.visibility) === "invite"}>privat</option></select></div>
          </div>
          <div class="field">
            <label for="overrides">Regelwerte überschreiben <span class="opt">JSON, z. B. {`{"min_tile_seconds": 480}`}</span></label>
            <textarea id="overrides" name="overrides" rows="3" style="font-family: ui-monospace, monospace; font-size: 14px">{v?.overrides ?? (Object.keys(r.overrides ?? {}).length ? JSON.stringify(r.overrides) : "")}</textarea>
          </div>
          <details><summary class="small">Regelwerte der Vorlage</summary>
            <dl class="facts small" style="margin-top: 8px">{#each rulesText(r.rules) as x}<dt>{x.label}</dt><dd>{x.value}</dd>{/each}</dl>
          </details>
          <div class="field"><label for="reason-u">Begründung <span class="opt">freiwillig, nur im Protokoll</span></label><input id="reason-u" name="reason" type="text" maxlength="500" /></div>
          <div><button class="btn secondary" type="submit">Werte speichern</button></div>
        </form>

        <div class="grid" style="grid-template-columns: repeat(auto-fit, minmax(min(100%, 280px), 1fr))">
          <form method="post" action="?/freigeben" class="confirm start" use:enhance>
            <b>Freigeben</b>
            <p class="small">Postgres prüft noch einmal, vor allem die Überschneidung mit öffentlichen Challenges. Dann legt der Job an.</p>
            <div class="field"><label for="reason-a">Begründung <span class="opt">fürs Protokoll</span></label><input id="reason-a" name="reason" type="text" minlength="5" maxlength="500" required value="Geprüft, passt." /></div>
            <div><button class="btn" type="submit" disabled={errorsNoPreview.length > 0}>Freigeben</button></div>
          </form>
          <form method="post" action="?/ablehnen" class="confirm" use:enhance>
            <b>Ablehnen</b>
            <p class="small">Die Begründung geht per Mail an die anfragende Person.</p>
            <div class="field"><label for="reason-r">Begründung</label><textarea id="reason-r" name="reason" rows="3" minlength="5" maxlength="1000" required></textarea></div>
            <div><button class="btn danger" type="submit">Ablehnen</button></div>
          </form>
        </div>
      {/if}
    </div>

    <aside class="stack" style="align-self: start">
      <section class="card stack" style="gap: 10px">
        <span class="eyebrow">Kontakt · nur für dich</span>
        <p><b>{r.first_name} {r.last_name}</b>{#if r.organization}<br />{r.organization}{r.organization_kind ? ` (${ORG_KIND[r.organization_kind] ?? r.organization_kind})` : ""}{/if}</p>
        <p class="small">{r.street} {r.house_number}<br />{r.postal_code} {r.city}</p>
        <p class="small">{r.email}{#if r.phone}<br />{r.phone}{/if}</p>
        <p class="tiny muted">Konto seit {longDate(r.account_created_at)} · {r.earlier_requests === 0 ? "keine früheren Anfragen" : `${r.earlier_requests} frühere ${r.earlier_requests === 1 ? "Anfrage" : "Anfragen"}`}</p>
        {#if mail}<a class="btn secondary small" href={mail}>Rückfrage per Mail</a>{/if}
        {#if r.blocked_at}<p class="notice bad small">Gesperrt seit {longDate(r.blocked_at)}: {r.blocked_reason}</p>{/if}
        <form method="post" action="?/sperren" class="stack" style="gap: 8px" use:enhance>
          <input type="hidden" name="user_id" value={r.user_id} />
          <input type="hidden" name="blocked" value={r.blocked_at ? "nein" : "ja"} />
          <div class="field"><label for="reason-b" class="small">Begründung</label><input id="reason-b" name="reason" type="text" minlength="5" maxlength="500" required /></div>
          <div><button class="btn small {r.blocked_at ? 'secondary' : 'danger secondary'}" type="submit">{r.blocked_at ? "Sperre aufheben" : "Veranstalter sperren"}</button></div>
        </form>
      </section>
      {#if r.admin_changes && Object.keys(r.admin_changes).length}
        <section class="card stack" style="gap: 6px">
          <span class="eyebrow">Geändert gegenüber dem Vorschlag</span>
          <ul class="small" style="margin: 0; padding-left: 18px">{#each Object.keys(r.admin_changes) as k}<li>{k}</li>{/each}</ul>
        </section>
      {/if}
    </aside>
  </div>
</div>

<style>
  .title { font-size: clamp(26px, 3.4vw, 34px); }
  h3 { font-size: 18px; }
</style>
