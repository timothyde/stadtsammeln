<script lang="ts">
  // Landingpage für Kommunen, Vereine und Schulen, Ansprache mit „Sie“. Im Kopf läuft die App im Kleinen
  // (AppDemo) mit einer Beispielkarte von Werne; die Challenges darunter kommen echt aus der Datenbank.
  import { page } from "$app/state";
  import { env } from "$env/dynamic/public";
  import AppDemo from "$lib/components/AppDemo.svelte";
  import ChallengeCard from "$lib/components/ChallengeCard.svelte";

  let { data } = $props();

  const gains = [
    { c: "#7F77DD", t: "Mitmachen ohne Termin", d: "Drei Wochen lang sammeln Menschen, wann es ihnen passt: auf dem Weg zur Arbeit, beim Spaziergang, als Verein oder Schulklasse. Ohne Anmeldeliste und ohne Treffpunkt." },
    { c: "#F2C77F", t: "Dorthin, wo lange niemand war", d: "Jedes Sechseck sammelt Punkte an, solange dort niemand gesammelt hat. Das lenkt in vergessene Ecken, an Haltestellen, Spielplätze und Plätze." },
    { c: "#1D9E75", t: "Erfolg, den man sieht", d: "Sie sehen Anteil gesäubert, Teilnehmende, Teams und Säcke. Die öffentliche Seite mit Karte und Teamrangliste können Sie verlinken, etwa im Amtsblatt oder in den sozialen Medien." },
    { c: "#B4B2A9", t: "Kein Müll bleibt liegen", d: "Jede Runde endet mit einem Foto vom Sack. Der kommt in die eigene Restmülltonne oder zum Abholort einer angemeldeten Aktion, nie neben einen Papierkorb." },
    { c: "#D85A30", t: "Sicher sammeln", d: "Vor der ersten Runde zeigt die App, worauf es ankommt: feste Handschuhe, Spritzen nie anfassen, nur auf Gehwegen, Plätzen und Grünflächen." },
    { c: "#26215C", t: "Kostenlos und datensparsam", d: "Kein Vertrag, keine Werbung, keine Tracker. Die App fragt nie nach einer Adresse, und niemand sieht, wer wo gesammelt hat." },
  ];

  const flow = [
    { t: "Anfragen", d: "Melden Sie sich mit Ihrer E-Mail-Adresse an und wählen Sie Gebiet und Zeitraum: die ganze Kommune, einen Stadtteil, ein Postleitzahlgebiet oder einen Kreis um Ihren Treffpunkt." },
    { t: "Prüfung", d: "Wir sehen uns jede Anfrage von Hand an und melden uns per E-Mail, meist innerhalb einer Woche." },
    { t: "Start", d: "Die Challenge erscheint in der App. Wer in Ihrem Gebiet die App öffnet, findet sie über den Standort, gründet ein Team oder tritt einem bei." },
    { t: "Ergebnis", d: "Sie sehen jederzeit Anteil gesäubert, Teilnehmende, Teams und Säcke. Sieben Tage nach dem Ende steht die Rangliste fest." },
  ];

  const faq = [
    { q: "Was kostet das?", a: "Nichts. Es gibt keinen Vertrag und keine Lizenzgebühr. Stadtsammeln ist ein unabhängiges Projekt, der Quellcode steht unter der Lizenz AGPL offen.", link: env.PUBLIC_SOURCE_URL ? { href: env.PUBLIC_SOURCE_URL, text: "Zum Quellcode" } : undefined },
    { q: "Wer stellt Material und Versicherung?", a: "Das klärt die Veranstaltung selbst, wie bei einer Sammelaktion ohne App. Die App zeigt vor der ersten Runde „Sicher sammeln“: feste Handschuhe, möglichst eine Greifzange, Spritzen nie anfassen, sondern dem Mängelmelder melden, nur auf Gehwegen, Plätzen und Grünflächen." },
    { q: "Was passiert mit dem gesammelten Müll?", a: "Bis zu einem vollen Sack nehmen die Sammelnden mit in ihre Restmülltonne. Mehr geht nur als angemeldete Aktion über den Abfallbetrieb, an deren Abholort. Säcke im öffentlichen Raum abzustellen, ist nicht erlaubt." },
    { q: "Wer kann mitmachen?", a: "Alle ab 16 Jahren. Kinder sammeln in der Runde einer erwachsenen Person mit. Die App gibt es zurzeit für das iPhone als Testversion über TestFlight, bald im App Store. Android folgt." },
    { q: "Wie groß darf das Gebiet sein?", a: "Eine Kleinstadt oder Mittelstadt passt als Ganzes in eine Challenge, bis zu 12.000 Sechsecke. Große Städte teilen wir in Stadtteile oder Postleitzahlgebiete. Zurzeit geht das für Kommunen in Nordrhein-Westfalen, weitere Länder folgen." },
    { q: "Sehen wir, wer wo gesammelt hat?", a: "Nein. Sie sehen Zahlen ohne Personenbezug und die öffentliche Karte. Namen, Runden und Strecken der Mitspielenden bleiben beim Projekt, auch für Veranstalter." },
    { q: "Kann unsere Kommune als Veranstalter genannt werden?", a: "Ja, wenn Sie das möchten. Dann steht Ihre Kommune als Veranstalter auf der Seite der Challenge. Den Namen der Challenge schlagen Sie bei der Anfrage vor." },
  ];

  const privacy = [
    { t: "Keine Wohnadresse", d: "Die App fragt nie danach und merkt sich keinen Ort außerhalb einer Runde." },
    { t: "Standort nur beim Sammeln", d: "Aufgezeichnet wird nur während einer Runde. Die Strecke ist nach 7 Tagen gelöscht." },
    { t: "Niemand sieht, wer wo war", d: "Wer im Team welche Kachel gewertet hat, steht nirgends. Fremde Teams sehen Kacheln erst nach dem Ende einer Runde." },
    { t: "Spielen ohne E-Mail", d: "Konten in der App sind anonym. Eine Adresse braucht nur, wer sein Konto auf ein neues Handy mitnehmen will." },
    { t: "Keine Tracker", d: "Keine Werbung, keine Analyse. Schriften und Karte kommen vom eigenen Server." },
    { t: "Server in der EU", d: "Spieldaten und Web-App liegen auf Servern in der EU." },
  ];
</script>

<svelte:head>
  <title>Stadtsammeln · Saubere Stadt, Sechseck für Sechseck</title>
  <meta name="description" content="Müllsammel-Challenge für Kommunen, Vereine und Schulen. Kostenlos, ohne Vertrag, ohne Werbung, Quellcode offen." />
</svelte:head>

{#if page.url.searchParams.get("konto") === "geloescht"}
  <div class="wrap" style="padding-top: 16px"><p class="notice ok" role="status">Dein Konto ist gelöscht, mit Kontaktdaten und Anmeldung.</p></div>
{/if}

<section class="hero">
  <div class="wrap hero-in">
    <div class="copy">
      <p class="kicker">Müllsammel-Challenge für Kommunen, Vereine und Schulen</p>
      <h1>Saubere Stadt, Sechseck für Sechseck</h1>
      <p class="lead">Stadtsammeln macht Müllsammeln zum Teamspiel. Ihr Gebiet wird in Sechsecke geteilt. Wer zehn Minuten in einem Sechseck sammelt, färbt es in der Farbe seines Teams. Sie sehen, wie viel Ihrer Straßen und Plätze gesäubert ist.</p>
      <div class="cta">
        <a class="btn light" href="/anfragen">Challenge anfragen</a>
        <a class="btn outline-light" href="#ablauf">So läuft es ab</a>
      </div>
      <p class="fine">Kostenlos, ohne Vertrag, ohne Werbung. Der Quellcode ist offen.</p>
    </div>
    <div class="hero-photo">
      <img src="/bilder/sammeln-1536.webp" srcset="/bilder/sammeln-768.webp 768w, /bilder/sammeln-1536.webp 1536w" sizes="(min-width: 1000px) and (max-width: 1279px) 620px, 100vw" width="1536" height="1024" alt="Vier Menschen sammeln mit Greifzangen und Säcken Müll an einer Straße mit Bäumen und Backsteinhäusern." decoding="async" />
      <p>Bild: KI-generiert</p>
    </div>
    <AppDemo />
  </div>
</section>

<section id="nutzen" class="wrap section">
  <div class="sec-head">
    <h2>Was Ihre Kommune davon hat</h2>
    <p>Bürgerinnen und Bürger räumen ihre Stadt selbst auf, im eigenen Takt und mit sichtbarem Ergebnis.</p>
  </div>
  <dl class="gains">
    {#each gains as g}
      <div class="gain"><span class="hex" style="background: {g.c}" aria-hidden="true"></span><dt>{g.t}</dt><dd>{g.d}</dd></div>
    {/each}
  </dl>
</section>

<section id="ablauf" class="band">
  <div class="wrap">
    <div class="sec-head">
      <h2>So kommt die Challenge in Ihre Stadt</h2>
      <p>Von der Anfrage bis zum Start vergeht meist gut eine Woche.</p>
    </div>
    <ol class="flow">
      {#each flow as f, i}
        <li><span class="hex" aria-hidden="true">{i + 1}</span><h3>{f.t}</h3><p>{f.d}</p></li>
      {/each}
    </ol>
    <div class="ask">
      <div><h3>Challenge für Ihre Stadt anfragen</h3><p>Die Anfrage dauert wenige Minuten. Sie brauchen eine E-Mail-Adresse sowie Name und Anschrift der Veranstaltung.</p></div>
      <a class="btn light" href="/anfragen">Challenge anfragen</a>
    </div>
  </div>
</section>

<section id="challenges" class="wrap section">
  <div class="sec-head">
    <h2>Laufende und geplante Challenges</h2>
    <p>Öffentliche Challenges findet die App über den Standort oder den Ortsnamen.</p>
  </div>
  <div class="grid">
    {#each data.challenges as c (c.id)}
      <ChallengeCard {c} />
    {/each}
    <div class="cc-empty">
      <h3>Ihre Stadt fehlt?</h3>
      <p class="small muted">Fragen Sie eine Challenge an, als Kommune, Verein, Schule oder Nachbarschaft. Wir prüfen jede Anfrage von Hand.</p>
      <div><a class="btn dashed" href="/anfragen">Challenge anfragen</a></div>
    </div>
  </div>
</section>

<section id="fragen" class="wrap section">
  <div class="sec-head"><h2>Häufige Fragen</h2></div>
  <div class="faq">
    {#each faq as f}
      <details><summary>{f.q}</summary><p>{f.a}{#if f.link}{" "}<a href={f.link.href} rel="noopener">{f.link.text}</a>{/if}</p></details>
    {/each}
  </div>
</section>

<section id="datenschutz" class="wrap section">
  <div class="sec-head">
    <h2>Datenschutz in Klartext</h2>
    <p>Die App braucht den Standort, damit eine Runde zählt. Mehr nicht.</p>
  </div>
  <dl class="privacy">
    {#each privacy as p}
      <div><dt>{p.t}</dt><dd>{p.d}</dd></div>
    {/each}
  </dl>
  <p class="pr-note">Wer eine Challenge veranstaltet, hinterlegt Name und Anschrift. Die sieht nur der Betreiber, öffentlich stehen sie nie. Mehr in der <a href="/datenschutz">Datenschutzerklärung</a>.</p>
</section>

<section id="app" class="wrap section">
  <div class="appbox">
    <div class="app-t">
      <h2>App laden</h2>
      <p>Für das iPhone, zuerst als Test über TestFlight, dann im App Store. Android folgt, auch über F-Droid.</p>
    </div>
    <div class="app-b">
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
  /* Dunkler Kopf, in dem das Telefon die Hauptrolle spielt; darunter ruhige Abschnitte auf Papier. */
  .hero { background: var(--night); color: #fff; overflow: hidden; }
  /* Sammelnde als Fotoband über die ganze Breite: auf dem Handy zwischen Text und Telefon, breit unter beiden.
     Das Foto ist grau und nimmt über mix-blend-mode das Nachtblau an, oben und unten läuft es in den Grund aus. */
  .hero-photo { position: relative; grid-column: 1 / -1; margin-inline: calc(50% - 50vw); height: clamp(260px, 30vw, 440px); }
  .hero-photo img { display: block; width: 100%; height: 100%; object-fit: cover; object-position: 62% 74%; mix-blend-mode: luminosity; opacity: 0.62; }
  .hero-photo::after { content: ""; position: absolute; inset: -2px 0; background: linear-gradient(180deg, var(--night) 0%, rgb(38 33 92 / 0.82) 7%, rgb(38 33 92 / 0.5) 16%, rgb(38 33 92 / 0.2) 26%, rgb(38 33 92 / 0) 36%, rgb(38 33 92 / 0) 64%, rgb(38 33 92 / 0.2) 74%, rgb(38 33 92 / 0.5) 84%, rgb(38 33 92 / 0.82) 93%, var(--night) 100%); }
  .hero-photo p { position: absolute; z-index: 1; right: var(--gutter); bottom: 10px; font-size: 11px; color: rgb(255 255 255 / 0.55); }
  @media (min-width: 1000px) { .hero-photo { grid-row: 2; margin-top: -24px; margin-bottom: -80px; } .hero-photo::after { background: linear-gradient(180deg, var(--night) 0%, rgb(38 33 92 / 0.82) 7%, rgb(38 33 92 / 0.5) 16%, rgb(38 33 92 / 0.2) 26%, rgb(38 33 92 / 0) 38%); } }
  .hero-in { display: grid; grid-template-columns: minmax(0, 1fr); gap: 44px; padding-top: 44px; padding-bottom: 64px; align-items: center; }
  @media (min-width: 1000px) { .hero-in { grid-template-columns: minmax(0, 1fr) auto; gap: 56px; padding-top: 64px; padding-bottom: 80px; } }
  /* Bis 1279 px stehen die Schritte unter dem Telefon, die rechte Spalte wird hoch: Text oben ausrichten. */
  @media (min-width: 1000px) and (max-width: 1279px) {
    .hero-in { align-items: start; } .copy { padding-top: 56px; }
    /* Links unter dem Text ist Platz: Dort steht das Foto als Kachel, das Telefon reicht über beide Zeilen. */
    .hero-in > :global(.ad-demo) { grid-row: 1 / span 2; }
    .hero-photo { grid-column: 1; grid-row: 2; margin: 0; height: 340px; border-radius: var(--radius); overflow: hidden; }
    .hero-photo::after { background: none; }
  }
  .copy { display: flex; flex-direction: column; gap: 22px; max-width: 34rem; }
  .kicker { color: var(--violet-4); font-size: 15px; font-weight: 500; }
  .hero h1 { font-size: clamp(40px, 6.2vw, 64px); letter-spacing: -0.02em; line-height: 1.02; }
  .lead { font-size: clamp(17px, 1.6vw, 19px); color: #e8e6fb; line-height: 1.55; }
  .cta { display: flex; flex-wrap: wrap; gap: 12px; }
  .cta .btn { min-height: 48px; padding: 14px 22px; font-size: 16px; }
  .fine { font-size: 14px; color: var(--violet-4); }
  @media (max-width: 640px) {
    .hero-in { padding-top: 28px; padding-bottom: 48px; gap: 36px; }
    .copy { gap: 18px; }
    .cta .btn { flex: 1 1 auto; }
  }

  .section { padding-top: 72px; }
  .sec-head { display: flex; flex-direction: column; gap: 10px; max-width: 40rem; margin-bottom: 36px; }
  .sec-head h2 { font-size: clamp(26px, 3.4vw, 34px); }
  .sec-head p { color: var(--muted); font-size: 17px; }

  .gains { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 300px), 1fr)); gap: 36px 40px; margin: 0; }
  .gain { display: grid; grid-template-columns: 30px 1fr; gap: 6px 16px; }
  .gain .hex { width: 26px; height: 30px; margin-top: 2px; grid-row: span 2; }
  .gain dt { font-family: var(--display); font-weight: 600; font-size: 19px; line-height: 1.3; }
  .gain dd { margin: 0; color: var(--ink-2); font-size: 15.5px; line-height: 1.55; }

  .band { background: var(--soft); margin-top: 72px; padding-top: 64px; padding-bottom: 72px; }
  .band .sec-head { margin-bottom: 40px; }
  .flow { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 28px; position: relative; }
  .flow::before { content: ""; position: absolute; left: 18px; right: 18px; top: 20px; height: 2px; background: repeating-linear-gradient(90deg, var(--violet-3) 0 6px, transparent 6px 12px); }
  .flow li { position: relative; display: flex; flex-direction: column; gap: 8px; }
  .flow .hex { width: 36px; height: 41px; background: var(--night); color: #fff; display: grid; place-items: center; font-family: var(--display); font-weight: 600; font-size: 16px; margin-bottom: 8px; }
  .flow li:last-child .hex { background: var(--violet-2); }
  .flow h3 { font-size: 20px; }
  .flow p { color: var(--ink-2); font-size: 15.5px; line-height: 1.55; }
  @media (max-width: 860px) {
    .flow { grid-template-columns: minmax(0, 1fr); gap: 22px; }
    .flow::before { left: 17px; right: auto; top: 20px; bottom: 20px; width: 2px; height: auto; background: repeating-linear-gradient(180deg, var(--violet-3) 0 6px, transparent 6px 12px); }
    .flow li { display: grid; grid-template-columns: 36px 1fr; gap: 4px 16px; }
    .flow .hex { grid-row: span 2; margin-bottom: 0; }
  }
  .ask { margin-top: 48px; display: flex; flex-wrap: wrap; gap: 16px 28px; align-items: center; background: var(--night); color: #fff; border-radius: 22px; padding: 28px 30px; }
  .ask div { flex: 1 1 20rem; display: flex; flex-direction: column; gap: 6px; }
  .ask h3 { font-size: 24px; }
  .ask p { color: #e8e6fb; font-size: 15.5px; }

  .cc-empty { border: 1.5px dashed var(--violet-3); border-radius: var(--radius); padding: 20px; background: var(--violet-5); display: flex; flex-direction: column; gap: 10px; }

  .faq { max-width: 48rem; display: flex; flex-direction: column; border-top: 1px solid var(--line-2); }
  .faq details { border-bottom: 1px solid var(--line-2); }
  .faq summary { list-style: none; cursor: pointer; display: flex; justify-content: space-between; align-items: center; gap: 16px; padding: 18px 2px; font-family: var(--display); font-weight: 600; font-size: 18px; }
  .faq summary::-webkit-details-marker { display: none; }
  .faq summary::after { content: ""; width: 12px; height: 12px; border-right: 2px solid var(--violet); border-bottom: 2px solid var(--violet); transform: rotate(45deg) translateY(-3px); flex: none; transition: transform .2s; }
  .faq details[open] summary::after { transform: rotate(-135deg) translateY(-3px); }
  .faq details p { padding: 0 2px 20px; color: var(--ink-2); max-width: 42rem; }

  .privacy { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 270px), 1fr)); gap: 26px 36px; margin: 0; }
  .privacy div { display: flex; flex-direction: column; gap: 4px; border-top: 2px solid var(--night); padding-top: 14px; }
  .privacy dt { font-weight: 600; font-size: 16px; }
  .privacy dd { margin: 0; color: var(--muted); font-size: 15px; }
  .pr-note { margin-top: 26px; font-size: 14px; color: var(--muted); max-width: 48rem; }

  .appbox { display: flex; flex-wrap: wrap; gap: 20px; align-items: center; justify-content: space-between; background: var(--night); color: #fff; border-radius: 22px; padding: 28px 30px; }
  .app-t { flex: 1 1 22rem; display: flex; flex-direction: column; gap: 6px; }
  .app-t h2 { font-size: 28px; }
  .app-t p { color: #e8e6fb; }
  .app-b { display: flex; flex-wrap: wrap; gap: 12px; }
</style>
