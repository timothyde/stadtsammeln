<script lang="ts">
  import { enhance } from "$app/forms";
  import Map from "$lib/components/Map.svelte";
  import { AREA_KIND, km, num } from "$lib/format";

  let { data, form } = $props();
  const r = $derived(data.request);
  const art = $derived(data.art);
  const sameKind = $derived(r.area_kind === art);

  type Estimate = { area_km2: number; tiles_approx: number; tiles_max: number; too_large: boolean; in_germany: boolean };
  let area = $state<{ type: string; coordinates: unknown } | null>(null);
  let est = $state<Estimate | null>(null);
  let failed = $state<string[]>([]);
  let loading = $state(false);

  // Gespeichertes Gebiet nach jedem Speichern neu holen (Grenzen holt der Server).
  $effect(() => {
    const stamp = r.updated_at + r.area_kind + art;
    void stamp;
    if (art === "circle" || art === "drawn") {
      area = null;
      est = null;
      if (sameKind && r.area_geojson) refreshSaved();
      return;
    }
    refreshSaved();
  });

  async function refreshSaved() {
    if (!sameKind) {
      area = null;
      est = null;
      return;
    }
    loading = true;
    try {
      const res = await fetch(`/anfragen/${r.id}/flaeche`);
      if (res.ok) {
        const j = await res.json();
        area = art === "circle" || art === "drawn" ? null : j.geojson;
        est = j.estimate;
        failed = j.failed ?? [];
      }
    } finally {
      loading = false;
    }
  }

  // Kreis: Mittelpunkt per Tippen, Radius per Regler. Die Koordinaten gehen nur im Body an den Server.
  let circle = $state<{ lat: number; lon: number; radius_m: number } | null>(null);
  let radius = $state(1000);
  $effect(() => {
    if (r.area_kind === "circle" && r.circle_lat !== null && r.circle_lon !== null) {
      circle = { lat: r.circle_lat, lon: r.circle_lon, radius_m: r.circle_radius_m ?? 1000 };
      radius = r.circle_radius_m ?? 1000;
    }
  });
  function setCenter(p: { lat: number; lon: number }) {
    circle = { lat: p.lat, lon: p.lon, radius_m: radius };
    estimateLive({ circle });
  }
  function setRadius() {
    if (circle) {
      circle = { ...circle, radius_m: radius };
      estimateLive({ circle });
    }
  }

  // Zeichnen mit Terra Draw.
  let drawn = $state<{ type: string } | null>(null);
  let mapRef = $state<{ clearDrawing: () => void } | null>(null);
  function onDraw(g: { type: string } | null) {
    drawn = g;
    if (g) estimateLive({ drawn: g });
    else est = null;
  }

  let timer: ReturnType<typeof setTimeout> | undefined;
  function estimateLive(body: unknown) {
    clearTimeout(timer);
    timer = setTimeout(async () => {
      const res = await fetch(`/anfragen/${r.id}/flaeche`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
      if (res.ok) est = (await res.json()).estimate;
    }, 250);
  }

  const tabs = Object.entries(AREA_KIND) as [string, string][];
  const search = $derived(form && "search" in form ? form.search : null);
  const districts = $derived(form && "districts" in form ? form.districts : null);
</script>

<svelte:head><title>Gebiet · Challenge anfragen</title></svelte:head>

<div class="split">
  <div class="stack-lg">
    <div class="stack" style="gap: 6px">
      <h2>Welches Gebiet?</h2>
      <p class="muted small">Mehrere Zonen derselben Art lassen sich zu einem Gebiet zusammenfassen, etwa zwei Postleitzahlgebiete oder drei Stadtteile.</p>
    </div>

    <nav class="pills" aria-label="Art des Gebiets">
      {#each tabs as [k, label]}
        <a class="pill" href="?art={k}" aria-current={art === k ? "page" : undefined} data-sveltekit-noscroll data-sveltekit-replacestate>{label}</a>
      {/each}
    </nav>

    {#if r.area_kind && !sameKind}
      <p class="notice warn small">Gespeichert ist gerade: {AREA_KIND[r.area_kind]}. Übernimmst du hier ein Gebiet, ersetzt es das bisherige.</p>
    {/if}
    {#if form && "error" in form && form.error}<p class="notice bad" role="alert">{form.error}</p>{/if}

    {#if sameKind && r.zones.length && ["municipality", "district", "postal_code"].includes(art)}
      <ul class="zones">
        {#each r.zones as z, i}
          <li>
            <span><b>{z.name ?? z.postal_code ?? z.ags}</b>{#if z.municipality}<span class="small muted"> · {z.municipality}</span>{/if}</span>
            <form method="post" action="?/entfernen" use:enhance><input type="hidden" name="index" value={i} /><button class="btn ghost small" type="submit">entfernen</button></form>
          </li>
        {/each}
      </ul>
    {/if}

    {#if art === "municipality" || art === "district"}
      <form method="post" action="?/suchen" class="stack" style="gap: 8px" use:enhance={() => async ({ update }) => update({ reset: false })}>
        <input type="hidden" name="art" value={art} />
        <label for="q">{art === "district" ? "Stadt, deren Stadtteile du wählen willst" : "Kommune suchen"}</label>
        <div class="row">
          <input id="q" name="q" type="search" class="grow" autocomplete="off" minlength="2" maxlength="80" required placeholder="Name oder Gemeindeschlüssel" value={search?.q ?? ""} style="flex: 1 1 220px; width: auto" />
          <button class="btn secondary" type="submit">Suchen</button>
        </div>
      </form>
      {#if search && search.art === art}
        {#if search.results.length}
          <ul class="results">
            {#each search.results as g (g.ags)}
              <li>
                <span><b>{g.name}</b> <span class="small muted">{g.kreis}</span></span>
                {#if art === "municipality"}
                  <form method="post" action="?/hinzufuegen" use:enhance><input type="hidden" name="art" value="municipality" /><input type="hidden" name="ags" value={g.ags} /><button class="btn small" type="submit" aria-label="{g.name} {sameKind && r.zones.length ? 'dazunehmen' : 'wählen'}">{sameKind && r.zones.length ? "dazunehmen" : "wählen"}</button></form>
                {:else}
                  <form method="post" action="?/stadtteile" use:enhance={() => async ({ update }) => update({ reset: false })}><input type="hidden" name="ags" value={g.ags} /><button class="btn small secondary" type="submit">Stadtteile zeigen</button></form>
                {/if}
              </li>
            {/each}
          </ul>
        {:else}
          <p class="small muted">Keine Kommune gefunden. Versuch es mit einem Teil des Namens.</p>
        {/if}
      {/if}
      {#if art === "district" && districts}
        <div class="stack" style="gap: 8px">
          <h3>Stadtteile von {districts.gemeinde.name}</h3>
          {#if districts.list.length}
            <ul class="results">
              {#each districts.list as d (d.relation)}
                <li>
                  <span>{d.name} <span class="tiny muted">{d.level === 9 ? "Bezirk" : "Stadtteil"}</span></span>
                  <form method="post" action="?/hinzufuegen" use:enhance={() => async ({ update }) => update({ reset: false })}>
                    <input type="hidden" name="art" value="district" /><input type="hidden" name="ags" value={districts.gemeinde.ags} />
                    <input type="hidden" name="relation" value={d.relation} /><input type="hidden" name="name" value={d.name} />
                    <button class="btn small" type="submit">dazunehmen</button>
                  </form>
                </li>
              {/each}
            </ul>
          {:else}
            <p class="small muted">Für {districts.gemeinde.name} gibt es in OpenStreetMap keine Stadtteile mit Grenze. Wähle die ganze Kommune, ein Postleitzahlgebiet oder zeichne selbst.</p>
          {/if}
        </div>
      {/if}
    {:else if art === "postal_code"}
      <form method="post" action="?/hinzufuegen" class="stack" style="gap: 8px" use:enhance>
        <input type="hidden" name="art" value="postal_code" />
        <label for="plz">Postleitzahl</label>
        <div class="row">
          <input id="plz" name="postal_code" type="text" inputmode="numeric" pattern={"[0-9]{5}"} maxlength="5" required style="width: 160px" />
          <button class="btn secondary" type="submit">{sameKind && r.zones.length ? "dazunehmen" : "übernehmen"}</button>
        </div>
        <p class="tiny muted">Grenzen aus OpenStreetMap (ODbL), keine amtlichen Daten. Nicht für jede Postleitzahl gibt es eine.</p>
      </form>
    {:else if art === "circle"}
      <form method="post" action="?/kreis" class="stack" style="gap: 10px" use:enhance>
        <p class="small">Tippe auf die Karte, um den Mittelpunkt zu setzen. Der Kreis hat 300 m bis 5 km.</p>
        <input type="hidden" name="lat" value={circle?.lat ?? ""} />
        <input type="hidden" name="lon" value={circle?.lon ?? ""} />
        <div class="field">
          <label for="radius">Radius: {km(radius)}</label>
          <input id="radius" name="radius_m" type="range" min="300" max="5000" step="100" bind:value={radius} oninput={setRadius} />
        </div>
        <div><button class="btn secondary" type="submit" disabled={!circle}>Kreis übernehmen</button></div>
      </form>
    {:else if art === "drawn"}
      <form method="post" action="?/zeichnen" class="stack" style="gap: 10px" use:enhance>
        <p class="small">Tippe auf der Karte Ecke für Ecke und schließe die Fläche mit einem Tippen auf den ersten Punkt. Danach lassen sich Ecken verschieben.</p>
        <input type="hidden" name="drawn" value={drawn ? JSON.stringify(drawn) : ""} />
        <div class="row">
          <button class="btn secondary" type="submit" disabled={!drawn}>Fläche übernehmen</button>
          <button class="btn ghost" type="button" onclick={() => mapRef?.clearDrawing()}>Neu zeichnen</button>
        </div>
      </form>
    {/if}

    <form method="post" action="?/weiter" class="row" style="justify-content: space-between">
      <a href="/anfragen" class="small">Später weitermachen</a>
      <button class="btn" type="submit">Weiter: Zeitraum</button>
    </form>
  </div>

  <div class="stack" style="gap: 10px">
    {#key art}
      <Map
        bind:this={mapRef}
        {area}
        circle={art === "circle" ? circle : null}
        drawn={art === "drawn" && r.area_kind === "drawn" ? r.drawn_geojson : null}
        mode={art === "circle" ? "circle" : art === "drawn" ? "draw" : "view"}
        oncircle={setCenter}
        ondraw={onDraw}
        label="Karte zum Wählen des Gebiets"
        tall
      />
    {/key}
    <noscript><p class="notice warn small">Die Karte braucht JavaScript. Kommune, Stadtteile und Postleitzahl gehen auch ohne.</p></noscript>
    <div class="estimate" aria-live="polite">
      {#if loading}
        <span class="small muted">Grenze wird geladen …</span>
      {:else if est}
        <span><b>{num(est.area_km2, 2)} km²</b> · etwa {num(est.tiles_approx)} Kacheln samt Ring</span>
        {#if est.too_large}<p class="notice bad small">Zu groß: höchstens {num(est.tiles_max)} Kacheln. Wähle Stadtteile oder zeichne kleiner.</p>{/if}
        {#if !est.in_germany}<p class="notice bad small">Das Gebiet muss in Deutschland liegen.</p>{/if}
        <span class="tiny muted">Wie viele Kacheln spielbar sind, rechnet der Server nach dem Absenden.</span>
      {:else if !failed.length}
        <span class="small muted">Noch kein Gebiet gewählt.</span>
      {/if}
      {#if failed.length}<p class="notice warn small">Grenze nicht geladen: {failed.join(", ")}. Versuch es gleich noch einmal.</p>{/if}
    </div>
    <p class="notice info small">Das Gebiet sehen alle, die mitmachen. Zeichne keinen Kreis um deine Wohnung.</p>
  </div>
</div>

<style>
  h2 { font-size: 24px; }
  h3 { font-size: 17px; }
  .zones, .results { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 8px; }
  .zones li, .results li { display: flex; justify-content: space-between; align-items: center; gap: 10px; background: #fff; border: 1px solid var(--line); border-radius: 14px; padding: 8px 8px 8px 14px; }
  .zones li { border-color: var(--violet-3); background: var(--violet-5); }
  .estimate { display: flex; flex-direction: column; gap: 6px; }
  input[type="range"] { accent-color: var(--violet); width: 100%; }
</style>
