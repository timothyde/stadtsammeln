<script lang="ts">
  import { page } from "$app/state";
  import ChallengeCard from "$lib/components/ChallengeCard.svelte";
  import { days, num } from "$lib/format";

  let { data } = $props();
  const running = $derived(data.challenges.find((c) => c.status === "running") ?? null);

  // Sechsecke im Kopf, nur Schmuck: lila Teamfarben, verblasst, gelber Topf.
  const hexes = [
    [0, 0, "#7F77DD"], [1, 0, "#534AB7"], [2, 0, "#CECBF6"], [3, 0, "#E4E1D8"],
    [0, 1, "#AFA9EC"], [1, 1, "#7F77DD"], [2, 1, "#F2C77F"], [3, 1, "#CECBF6"],
    [0, 2, "#E4E1D8"], [1, 2, "#CECBF6"], [2, 2, "#7F77DD"], [3, 2, "#534AB7"],
    [0, 3, "#CECBF6"], [1, 3, "#E4E1D8"], [2, 3, "#AFA9EC"], [3, 3, "#F2C77F"],
  ] as const;

  const steps = [
    { t: "Runde starten", d: "Die Karte zeigt die Sechsecke um dich herum. Gelb heißt: Hier war lange niemand, der Topf ist voll." },
    { t: "Zehn Minuten im Sechseck", d: "Ein Ring zählt die Minuten. Nach zehn Minuten vibriert das Handy, die Kachel ist gewertet." },
    { t: "Sackfoto, dann nach Hause", d: "Fotografiere nur das Gesammelte. Der Sack kommt in deine Restmülltonne oder zum Abholort einer angemeldeten Aktion." },
    { t: "Farbe fürs Team", d: "Die Kachel trägt 15 Tage die Farbe deines Teams und verblasst dann. Wer wieder hingeht, holt sie zurück." },
  ];

  const privacy = [
    { t: "Keine Wohnadresse", d: "Die App fragt nie danach und merkt sich keinen Ort außerhalb einer Runde." },
    { t: "Standort nur beim Sammeln", d: "Aufgezeichnet wird nur während einer Runde. Die Strecke ist nach 7 Tagen gelöscht." },
    { t: "Niemand sieht, wer wo war", d: "Wer im Team welche Kachel gewertet hat, steht nirgends. Fremde sehen Kacheln erst nach dem Ende einer Runde." },
    { t: "Spielen ohne E-Mail", d: "Konten in der App sind anonym. Eine Adresse braucht nur, wer sein Konto aufs neue Handy mitnehmen will." },
    { t: "Keine Tracker", d: "Keine Werbung, keine Analyse. Schriften und Karte kommen vom eigenen Server." },
    { t: "Server in der EU", d: "Spieldaten liegen in Irland, die Web-App läuft auf einem eigenen Server in der EU." },
  ];
</script>

<svelte:head>
  <title>Stadtsammeln · Saubere Stadt, Sechseck für Sechseck</title>
  <meta name="description" content="Müllsammel-Challenge für Kommunen, Vereine und Schulen. Kostenlos, Open Source, ohne Tracker." />
</svelte:head>

{#if page.url.searchParams.get("konto") === "geloescht"}
  <div class="wrap" style="padding-top: 16px"><p class="notice ok" role="status">Dein Konto ist gelöscht, mit Kontaktdaten und Anmeldung.</p></div>
{/if}
<section class="hero">
  <div class="wrap hero-in">
    <div class="stack-lg copy">
      <p class="eyebrow light">Müllsammel-Challenge · kostenlos · Open Source</p>
      <h1>Saubere Stadt, Sechseck für Sechseck</h1>
      <ul class="three">
        <li>Sammle Müll in einem Sechseck, bis es zählt. Dann trägt es die Farbe deines Teams.</li>
        <li>Wo lange niemand war, wartet ein voller Topf mit Extrapunkten.</li>
        <li>Deine Kommune sieht, wie viel ihrer Straßen und Plätze gesäubert ist.</li>
      </ul>
      <div class="row">
        <a class="btn light" href="#app">App laden</a>
        <a class="btn outline-light" href="/anfragen">Challenge für deine Stadt anfragen</a>
      </div>
    </div>
    <div class="art" aria-hidden={running ? undefined : "true"}>
      <div class="honey">
        {#each hexes as [x, y, c]}
          <span class="hex" style="left: {x * 64 + (y % 2) * 32}px; top: {y * 54}px; background: {c}"></span>
        {/each}
      </div>
      {#if running}
        <a class="live" href="/challenge/{running.id}">
          <span class="row" style="justify-content: space-between; gap: 8px"><b>{running.municipality ?? running.name}</b><span class="tiny">noch {days(running.days_left)}</span></span>
          <span class="tiny">{num(running.cared_percent)} % gesäubert · {num(running.members)} dabei · {num(running.teams)} Teams</span>
        </a>
      {/if}
    </div>
  </div>
</section>

<section id="so" class="wrap section stack-lg">
  <div class="stack" style="gap: 8px">
    <h2>So geht eine Runde</h2>
    <p class="muted">Mit Beutel, Handschuhen und der App. Punkte zählt der Server, nicht das Handy.</p>
  </div>
  <ol class="steps">
    {#each steps as s, i}
      <li class="card stack" style="gap: 8px">
        <span class="eyebrow violet">Schritt {i + 1}</span>
        <h3>{s.t}</h3>
        <p class="small muted">{s.d}</p>
      </li>
    {/each}
  </ol>
  <div class="notice info row" style="justify-content: space-between">
    <span>Vor der ersten Runde zeigt die App „Sicher sammeln“: Spritzen nie anfassen, nur auf Gehwegen, Plätzen und Grünflächen.</span>
    <a href="/spielregeln">Spielregeln lesen</a>
  </div>
</section>

<section id="challenges" class="wrap section stack-lg">
  <div class="stack" style="gap: 8px">
    <h2>Laufende und geplante Challenges</h2>
    <p class="muted">Öffentliche Challenges findet die App über deinen Standort oder deinen Ort. Private Runden stehen hier nicht, sie gehen nur per Code.</p>
  </div>
  <div class="grid">
    {#each data.challenges as c (c.id)}
      <ChallengeCard {c} />
    {/each}
    <div class="cc-empty stack" style="gap: 10px">
      <h3>Deine Stadt fehlt?</h3>
      <p class="small muted">Frag eine Challenge an, als Kommune, Verein, Schule oder Nachbarschaft. Wir prüfen jede Anfrage von Hand.</p>
      <div><a class="btn dashed" href="/anfragen">Challenge anfragen</a></div>
    </div>
  </div>
</section>

<section id="kommunen" class="band">
  <div class="wrap section split">
    <div class="stack-lg">
      <div class="stack" style="gap: 8px">
        <p class="eyebrow violet">Für Kommunen, Vereine und Schulen</p>
        <h2>Eine Challenge für euer Gebiet</h2>
        <p class="muted">Ganze Kommune, ein Stadtteil, ein Postleitzahlgebiet, ein Kreis um euren Treffpunkt oder eine selbst gezeichnete Fläche. Öffentlich für alle oder privat mit Code. Kostenlos, ohne Vertrag.</p>
      </div>
      <ol class="how">
        <li><b>Anfragen.</b> Konto per Anmeldelink, Name und Anschrift hinterlegen, Gebiet und Zeitraum wählen.</li>
        <li><b>Prüfung.</b> Wir sehen uns Gebiet und Zeitraum an und melden uns per Mail, meist innerhalb einer Woche.</li>
        <li><b>Los geht's.</b> Nach der Freigabe erscheint die Challenge in der App. Ihr seht Teilnehmende, Teams und den Anteil gesäubert.</li>
      </ol>
      <div><a class="btn" href="/anfragen">Challenge anfragen</a></div>
    </div>
    <div class="stack">
      <div class="card stack" style="gap: 8px">
        <h3>Was ihr seht</h3>
        <ul class="small">
          <li>Anteil gesäubert, Teilnehmende, Teams und Säcke</li>
          <li>die öffentliche Karte und die Teamrangliste</li>
          <li>bei privaten Runden den Einladungscode</li>
        </ul>
      </div>
      <div class="card stack" style="gap: 8px">
        <h3>Was ihr nicht seht</h3>
        <p class="small">Wer wo gesammelt hat. Namen, Runden und Strecken der Mitspielenden bleiben beim Projekt, auch für Veranstalter.</p>
      </div>
      <p class="small muted">Unabhängiges Projekt, kein Angebot einer Stadt. Partner und Logos nennen wir erst mit einer Vereinbarung.</p>
    </div>
  </div>
</section>

<section id="datenschutz" class="wrap section stack-lg">
  <div class="stack" style="gap: 8px">
    <h2>Datenschutz in Klartext</h2>
    <p class="muted">Die App braucht deinen Standort, damit eine Runde zählt. Mehr nicht.</p>
  </div>
  <div class="grid">
    {#each privacy as p}
      <div class="card stack" style="gap: 6px">
        <span class="hex mark" aria-hidden="true"></span>
        <h3>{p.t}</h3>
        <p class="small muted">{p.d}</p>
      </div>
    {/each}
  </div>
  <p class="small muted">Wer eine Challenge veranstaltet, hinterlegt Name und Anschrift. Die sieht nur der Betreiber, damit im Zweifel klar ist, wer eine Challenge verantwortet. Öffentlich stehen sie nie. Mehr in der <a href="/datenschutz">Datenschutzerklärung</a>.</p>
</section>

<section id="app" class="wrap section">
  <div class="appbox row">
    <div class="stack grow" style="gap: 8px">
      <h2>App laden</h2>
      <p>Für das iPhone, zuerst als Test über TestFlight, dann im App Store. Android folgt, auch über F-Droid.</p>
    </div>
    <div class="row">
      {#if data.appLink}
        <a class="btn light" href={data.appLink} rel="noopener">Für iPhone testen</a>
      {:else}
        <span class="btn light" aria-disabled="true">Für iPhone testen <span class="placeholder">[TESTFLIGHT-LINK]</span></span>
      {/if}
      <span class="btn outline-light" aria-disabled="true">Android folgt</span>
    </div>
  </div>
</section>

<style>
  .hero { background: var(--night); color: #fff; }
  .hero-in { display: grid; gap: 32px; grid-template-columns: minmax(0, 1fr); padding-top: 56px; padding-bottom: 64px; align-items: center; }
  @media (min-width: 900px) { .hero-in { grid-template-columns: minmax(0, 1.3fr) minmax(0, 1fr); } }
  .eyebrow.light { color: var(--violet-4); }
  .hero h1 { font-size: clamp(36px, 6vw, 58px); }
  .three { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 10px; color: #e8e6fb; font-size: 18px; }
  .three li { padding-left: 26px; position: relative; }
  .three li::before { content: ""; position: absolute; left: 0; top: 6px; width: 14px; height: 16px; background: var(--violet-2); clip-path: polygon(50% 0, 100% 25%, 100% 75%, 50% 100%, 0 75%, 0 25%); }
  .three li:nth-child(2)::before { background: var(--gold); }
  .three li:nth-child(3)::before { background: var(--violet-4); }
  .art { position: relative; min-height: 260px; display: flex; flex-direction: column; align-items: center; gap: 18px; }
  .honey { position: relative; width: 288px; height: 222px; }
  .honey .hex { position: absolute; width: 60px; height: 68px; }
  .live { display: flex; flex-direction: column; gap: 4px; background: #fff; color: var(--ink); text-decoration: none; border-radius: 16px; padding: 12px 16px; min-width: 260px; }
  .live:hover { color: var(--ink); outline: 2px solid var(--violet-2); }
  .section { padding-top: 56px; padding-bottom: 8px; }
  .steps { list-style: none; margin: 0; padding: 0; display: grid; gap: 16px; grid-template-columns: repeat(auto-fit, minmax(min(100%, 240px), 1fr)); }
  .cc-empty { border: 1.5px dashed var(--violet-3); border-radius: var(--radius); padding: 20px; background: var(--violet-5); }
  .band { background: var(--soft); margin-top: 56px; padding-bottom: 56px; }
  .how { margin: 0; padding-left: 22px; display: flex; flex-direction: column; gap: 10px; }
  ul.small { margin: 0; padding-left: 20px; }
  .mark { width: 22px; height: 25px; background: var(--violet-2); }
  .appbox { background: var(--night); color: #fff; border-radius: var(--radius); padding: 28px; gap: 20px; justify-content: space-between; }
  .appbox p { color: #e8e6fb; }
</style>
