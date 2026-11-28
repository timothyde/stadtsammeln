<script lang="ts">
  import { enhance } from "$app/forms";
  import ChallengeView from "$lib/components/ChallengeView.svelte";
  import { dateTime, localInput, LOG_ACTION, longDate, num, ORIGIN, REQUEST_STATUS, rulesText } from "$lib/format";

  let { data, form } = $props();
  const c = $derived(data.c);
  const before = $derived(c.status === "scheduled" || c.status === "draft");
  const running = $derived(c.status === "running");
  const ended = $derived(c.status === "ended");
  let confirmName = $state("");

  function changes(e: { before: Record<string, unknown> | null; after: Record<string, unknown> | null }): string {
    if (!e.after) return "";
    return Object.keys(e.after).filter((k) => !e.before || JSON.stringify(e.before[k]) !== JSON.stringify(e.after?.[k])).map((k) => {
      const a = e.before?.[k];
      const b = e.after?.[k];
      const f = (x: unknown) => (typeof x === "string" && /^\d{4}-\d{2}-\d{2}T/.test(x) ? dateTime(x) : typeof x === "object" ? JSON.stringify(x) : String(x ?? "–"));
      return e.before ? `${k}: ${f(a)} → ${f(b)}` : `${k}: ${f(b)}`;
    }).join(" · ");
  }
</script>

<svelte:head><title>{c.name} · Alle Challenges</title></svelte:head>

<div class="stack-lg">
  {#if form && "done" in form}<p class="notice ok" role="status">{form.done}</p>{/if}
  {#if form && "error" in form && form.error}<p class="notice bad" role="alert">{form.error}</p>{/if}

  <ChallengeView {c} teams={c.teams_ranking} area={c.area_geojson} inviteCode={c.invite_code} heading="h2" />

  <section class="card stack" style="gap: 10px">
    <span class="eyebrow">Nur für dich</span>
    <dl class="facts">
      <dt>Herkunft</dt>
      <dd>
        {#if c.request}
          Anfrage von {c.request.organization ?? c.request.organizer ?? "gelöschtem Konto"} · <a href="/admin/anfragen/{c.request.id}">zur Anfrage</a>
          <span class="badge">{REQUEST_STATUS[c.request.status]?.label ?? c.request.status}</span>
        {:else}{ORIGIN[c.origin] ?? c.origin}{/if}
      </dd>
      <dt>Einladungscode</dt><dd><b style="font-family: ui-monospace, monospace; letter-spacing: .08em">{c.invite_code ?? "–"}</b> {c.visibility === "public" ? "(gilt, falls sie privat wird)" : ""}</dd>
      <dt>Vorlage</dt><dd>{c.template_name}</dd>
      <dt>Überschrieben</dt><dd>{Object.keys(c.overrides ?? {}).length ? Object.entries(c.overrides).map(([k, v]) => `${k} = ${JSON.stringify(v)}`).join(", ") : "nichts"}</dd>
      <dt>Runden</dt><dd>{num(c.rounds)}</dd>
      <dt>Angelegt</dt><dd>{dateTime(c.created_at)}{c.osm_date ? ` · OpenStreetMap-Stand ${longDate(c.osm_date)}` : ""}</dd>
    </dl>
    <details><summary class="small">Alle Regelwerte</summary>
      <dl class="facts small" style="margin-top: 8px">{#each rulesText(c.all_rules) as x}<dt>{x.label}</dt><dd>{x.value}</dd>{/each}</dl>
    </details>
    <p class="tiny muted">Teams, Runden und Meldungen moderiert das Admin-Skript, nicht die Web-App.</p>
  </section>

  <form method="post" action="?/aendern" class="card stack" use:enhance={() => async ({ update }) => update({ reset: false })}>
    <h3>Ändern</h3>
    <p class="small muted">Was je Status geht, prüft Postgres: Start und Regelwerte nur bis zum Start, das Ende nicht vor jetzt, nach dem Ende nur Name und Hinweis. Das Gebiet ändert sich nur über Absagen und eine neue Freigabe.</p>
    <div class="fields">
      <div class="field"><label for="name">Name</label><input id="name" name="name" type="text" maxlength="80" value={c.name} /></div>
      <div class="field"><label for="visibility">Sichtbarkeit</label>
        <select id="visibility" name="visibility" disabled={ended}><option value="public" selected={c.visibility === "public"}>öffentlich</option><option value="invite" selected={c.visibility === "invite"}>privat</option></select></div>
    </div>
    <div class="field">
      <label for="notice">Öffentlicher Hinweis <span class="opt">zeigen App und Challenge-Seite</span></label>
      <input id="notice" name="notice" type="text" maxlength="280" value={c.notice ?? ""} placeholder="z. B. Wegen Sturmschäden vorzeitig beendet" />
    </div>
    <div class="fields">
      <div class="field"><label for="starts_at">Start</label><input id="starts_at" name="starts_at" type="datetime-local" value={localInput(c.starts_at)} disabled={!before} /></div>
      <div class="field"><label for="ends_at">Ende</label><input id="ends_at" name="ends_at" type="datetime-local" value={localInput(c.ends_at)} disabled={ended} /></div>
    </div>
    <div class="fields">
      <div class="field"><label for="template">Vorlage</label>
        <select id="template" name="template" disabled={!before}>{#each data.templates as t}<option value={t.key} selected={c.template === t.key}>{t.name}</option>{/each}</select></div>
      <div class="field"><label for="overrides">Überschreibungen <span class="opt">JSON</span></label>
        <input id="overrides" name="overrides" type="text" value={Object.keys(c.overrides ?? {}).length ? JSON.stringify(c.overrides) : ""} disabled={!before} style="font-family: ui-monospace, monospace; font-size: 14px" /></div>
    </div>
    <div class="field"><label for="reason-u">Begründung <span class="opt">Pflicht, steht im Protokoll</span></label><input id="reason-u" name="reason" type="text" minlength="5" maxlength="500" required /></div>
    <div><button class="btn secondary" type="submit">Änderungen speichern</button></div>
  </form>

  <section class="danger-zone">
    <span class="eyebrow">Gefahrenzone</span>
    {#if before}
      <form method="post" action="?/starten" class="confirm start" use:enhance>
        <b>Jetzt starten</b>
        <p class="small">Startet sofort statt am {longDate(c.starts_at)}. Das Ende bleibt.</p>
        <div class="field"><label for="reason-s">Begründung</label><input id="reason-s" name="reason" type="text" minlength="5" maxlength="500" required /></div>
        <div><button class="btn" type="submit">Jetzt starten</button></div>
      </form>
      <form method="post" action="?/loeschen" class="confirm" use:enhance={({ cancel }) => { if (!confirm(`„${c.name}“ absagen und löschen?`)) cancel(); }}>
        <b>Absagen und löschen</b>
        <p class="small">Vor dem Start gibt es noch keine Runden. Die Anfrage bekommt den Status „Abgesagt“, die Veranstalter eine Mail mit der Begründung. Wer schon beigetreten ist, landet wieder im Erststart.</p>
        <div class="field"><label for="reason-c">Begründung</label><textarea id="reason-c" name="reason" rows="2" minlength="5" maxlength="1000" required></textarea></div>
        <div><button class="btn danger" type="submit">Absagen und löschen</button></div>
      </form>
    {:else if running}
      <form method="post" action="?/beenden" class="confirm" use:enhance={({ cancel }) => { if (!confirm(`„${c.name}“ jetzt beenden?`)) cancel(); }}>
        <b>Vorzeitig beenden</b>
        <p class="small">Setzt das Ende auf jetzt und schließt laufende Runden wie zum regulären Ende. Die Wertung bis dahin bleibt stehen. Die Begründung bleibt intern und geht per Mail an die Veranstalter.</p>
        <div class="field"><label for="reason-e">Begründung</label><textarea id="reason-e" name="reason" rows="2" minlength="5" maxlength="1000" required></textarea></div>
        <div class="field"><label for="notice-e">Öffentlicher Hinweis <span class="opt">freiwillig</span></label><input id="notice-e" name="notice" type="text" maxlength="280" /></div>
        <div><button class="btn danger" type="submit">Jetzt beenden</button></div>
      </form>
    {:else if ended}
      <form method="post" action="?/loeschen" class="confirm" use:enhance>
        <b>Endgültig löschen</b>
        <p class="small">Entfernt alles, was an der Challenge hängt, auch Fotos und Ranglisten. Zum Bestätigen den Namen eintippen.</p>
        <div class="field"><label for="reason-d">Begründung</label><input id="reason-d" name="reason" type="text" minlength="5" maxlength="500" required /></div>
        <div class="field"><label for="confirm_name">Name der Challenge</label><input id="confirm_name" name="confirm_name" type="text" autocomplete="off" bind:value={confirmName} required /></div>
        <div><button class="btn danger" type="submit" disabled={confirmName.trim() !== c.name}>Endgültig löschen</button></div>
      </form>
    {/if}
  </section>

  <section class="stack" style="gap: 10px">
    <h3>Verlauf</h3>
    {#if c.log.length}
      <ol class="timeline">
        {#each c.log as e}
          <li>
            <div class="stack" style="gap: 2px">
              <span class="when">{dateTime(e.at)} · {e.actor}{e.via === "app" ? " (App)" : ""}</span>
              <span><b>{LOG_ACTION[e.action] ?? e.action}</b>{e.reason ? `: ${e.reason}` : ""}</span>
              {#if changes(e)}<span class="tiny muted">{changes(e)}</span>{/if}
            </div>
          </li>
        {/each}
      </ol>
    {:else}
      <p class="empty">Noch keine Einträge im Protokoll.</p>
    {/if}
  </section>
</div>

<style>
  h3 { font-size: 18px; }
</style>
