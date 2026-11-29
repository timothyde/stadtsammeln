<script lang="ts">
  import { env } from "$env/dynamic/public";
  import { readOperator } from "$lib/operator";

  const op = readOperator(env);
</script>

<svelte:head><title>Datenschutz · Stadtsammeln</title><meta name="robots" content="noindex" /></svelte:head>

<article class="wrap narrow page stack-lg">
  <div class="stack" style="gap: 8px">
    <h1>Datenschutzerklärung</h1>
    <p class="muted">Für diese Website, das Anfragen von Challenges und unsere Mails an Kommunen. Zur App steht hier bisher nur die Grundkarte, die übrigen Hinweise zur App folgen.</p>
  </div>
  {#if !op.complete}
    <p class="notice warn">Die Angaben zum Verantwortlichen fehlen: {op.missing.join(", ")} {op.missing.length === 1 ? "ist" : "sind"} nicht gesetzt (siehe hosting/README.md).</p>
  {/if}

  <section class="stack" style="gap: 8px">
    <h2>Verantwortlich</h2>
    <p>{op.name}, {op.street}, {op.city}, E-Mail <a href="mailto:{op.email}">{op.email}</a>.</p>
  </section>

  <section class="stack" style="gap: 8px">
    <h2>Beim Besuch</h2>
    <ul>
      <li><b>Keine Tracker, keine Analyse, keine Werbung.</b> Schriften kommen vom eigenen Server. Nur Seiten mit Karte laden die Grundkarte von OpenFreeMap (siehe „Empfänger“).</li>
      <li><b>Server-Logs:</b> Der Webserver speichert Zeit, aufgerufene Seite und eine gekürzte IP-Adresse, um Störungen und Angriffe zu erkennen (Art. 6 Abs. 1 lit. f DSGVO). Die Logs löschen wir nach 7 Tagen.</li>
      <li><b>Cookies:</b> Ein Cookie gibt es nur nach der Anmeldung, für die Sitzung. Es ist technisch notwendig, deshalb gibt es kein Banner.</li>
    </ul>
  </section>

  <section class="stack" style="gap: 8px">
    <h2>Konto für Veranstalter</h2>
    <ul>
      <li><b>Anmeldung</b> mit E-Mail-Adresse und einem Link oder Code per Mail. Ein Passwort gibt es nicht.</li>
      <li><b>Kontaktdaten:</b> Vor- und Nachname, Anschrift, freiwillig Organisation und Telefon. Sie sieht nur der Betreiber. Sie stehen nirgends öffentlich und dienen dazu, nachvollziehen zu können, wer eine Challenge veranstaltet, etwa bei einer Beschwerde, einem Unfall oder Missbrauch.</li>
      <li><b>Anfragen:</b> Gebiet, Zeitraum, Vorlage, Sichtbarkeit, Name und Beschreibung. Das Gebiet sehen nach der Freigabe alle, die mitmachen. Zeichne deshalb keinen Kreis um deine Wohnung.</li>
      <li><b>Rechtsgrundlagen:</b> Konto und Anfrage zur Durchführung der Challenge (Art. 6 Abs. 1 lit. b DSGVO), das Nachhalten bei Missbrauch aus dem berechtigten Interesse an einem sicheren Spiel (lit. f).</li>
      <li><b>Was Veranstalter sehen:</b> nur Zahlen ohne Personenbezug, die öffentliche Karte und die Teamrangliste wie öffentlich. Personen, Runden und Strecken der Mitspielenden bleiben beim Projekt.</li>
    </ul>
  </section>

  <section id="kommunen" class="stack" style="gap: 8px">
    <h2>Kontaktaufnahme mit Kommunen</h2>
    <p>Diese Information nach Art. 14 DSGVO gilt für alle, die wir als Ansprechperson einer Kommune oder eines Landkreises anschreiben, ohne dass sie sich vorher bei uns gemeldet haben.</p>
    <ul>
      <li><b>Zweck:</b> Wir stellen die Mitmach-Challenge Stadtsammeln vor und bieten an, dass die Kommune sie für sich nutzt. Dafür schreiben wir in den nächsten Wochen (Stand: November 2026) rund 550 Ansprechpersonen in Kommunen und Landkreisen per Mail an.</li>
      <li><b>Daten:</b> Name, Funktion, dienstliche E-Mail-Adresse, Telefonnummer, Anschrift der Dienststelle, soweit angegeben, und die Kommune oder der Landkreis. Antwortest du, kommt deine Antwort dazu.</li>
      <li><b>Herkunft:</b> Die Angaben stammen aus den öffentlich einsehbaren Kontaktangaben der Kommunen bei STADTRADELN (stadtradeln.de), nicht von dir selbst.</li>
      <li><b>Rechtsgrundlage:</b> Unser berechtigtes Interesse, Kommunen zu erreichen, die Stadtsammeln für ihr Gebiet nutzen können (Art. 6 Abs. 1 lit. f DSGVO). Wir schreiben nur an dienstliche Adressen, die für eine Mitmach-Aktion der Kommune öffentlich als Kontakt genannt sind.</li>
      <li><b>Empfänger:</b> Wir geben die Angaben nicht weiter. Die Mails gehen über unser Postfach bei IONOS SE in Montabaur (Auftragsverarbeiter).</li>
      <li><b>Speicherdauer:</b> Solange der Kontakt besteht. Sagst du ab oder antwortest du nicht, löschen wir deine Angaben 6 Monate nach unserer Mail.</li>
      <li><b>Widerspruch:</b> Du kannst der Verarbeitung jederzeit widersprechen (Art. 21 DSGVO). Ein formloser Hinweis genügt, etwa eine kurze Antwort auf unsere Mail oder eine Mail an <a href="mailto:{op.email}">{op.email}</a>. Wir löschen deine Angaben dann und schreiben dich nicht mehr an.</li>
    </ul>
    <p>Deine übrigen Rechte stehen unten unter „Deine Rechte“. Legst du später ein Konto an, gilt dafür der Abschnitt „Konto für Veranstalter“.</p>
  </section>

  <section class="stack" style="gap: 8px">
    <h2>Fristen</h2>
    <div class="table-wrap">
      <table class="list">
        <thead><tr><th>Daten</th><th>Gelöscht</th></tr></thead>
        <tbody>
          <tr><td>Entwurf einer Anfrage</td><td>nach 30 Tagen ohne Änderung</td></tr>
          <tr><td>Abgelehnte, zurückgezogene oder abgesagte Anfrage</td><td>90 Tage nach der Entscheidung</td></tr>
          <tr><td>Freigegebene Anfrage</td><td>6 Monate nach dem Ende der Challenge ohne Person, danach bleiben Gebiet, Zeitraum und Entscheidung</td></tr>
          <tr><td>Konto mit Kontaktdaten</td><td>jederzeit unter „Konto“, mit geplanter oder laufender Challenge nach deren Ende; ohne Anfrage seit 12 Monaten erinnern wir per Mail und löschen 30 Tage später</td></tr>
          <tr><td>Angaben von Ansprechpersonen in Kommunen, die wir anschreiben</td><td>nach einer Absage oder ohne Antwort 6 Monate nach unserer Mail, sonst wenn der Kontakt endet; auf Widerspruch sofort</td></tr>
          <tr><td>Protokoll der Entscheidungen</td><td>nach 12 Monaten</td></tr>
          <tr><td>Mails aus der Warteschlange</td><td>Inhalt nach dem Versand, der Eintrag nach 30 Tagen</td></tr>
          <tr><td>Server-Logs</td><td>nach 7 Tagen</td></tr>
          <tr><td>Sicherungen der Datenbank</td><td>nach 7 Tagen; was du gelöscht hast, ist damit spätestens 7 Tage später auch aus den Sicherungen verschwunden</td></tr>
        </tbody>
      </table>
    </div>
  </section>

  <section class="stack" style="gap: 8px">
    <h2>Empfänger</h2>
    <ul>
      <li><b>Hosting von Website, Datenbank und Anmeldung:</b> Hetzner Online GmbH in Gunzenhausen, Server in Nürnberg, mit Vertrag zur Auftragsverarbeitung. Datenbank, Anmeldung und Speicher betreiben wir dort selbst, auch die Sicherungen liegen nur auf diesem Server.</li>
      <li><b>Mailversand:</b> Lettermint B.V. in Zwolle, Niederlande, Server in Europa, mit Vertrag zur Auftragsverarbeitung. Er verschickt Anmeldecodes und Mails zu deinen Anfragen und sieht dafür deine E-Mail-Adresse und den Inhalt der Mail.</li>
      <li><b>Grundkarte auf dieser Website und in der App:</b> Seiten mit Karte und die App laden die Grundkarte bisher von OpenFreeMap (tiles.openfreemap.org), betrieben von Hyperknot Software Kft. in Ungarn, nach deren Angaben eventuell über das Netzwerk von Cloudflare (USA). Dabei sieht der Dienst deine IP-Adresse und welchen Kartenausschnitt dein Browser oder die App lädt. Zeigt die Karte deine Umgebung, etwa während einer Runde, verrät der Ausschnitt ungefähr, wo du bist. Konto, Anfragen, Spur und Fotos gehen nie dorthin. Laut OpenFreeMap enthalten die normalen Zugriffsprotokolle keine IP-Adressen, Fehlerprotokolle mit IP-Adresse werden nach 7 Tagen gelöscht, Cookies gibt es nicht. Rechtsgrundlage ist unser berechtigtes Interesse an einer Karte ohne eigenen Kartenserver (Art. 6 Abs. 1 lit. f DSGVO). Vor der ersten öffentlichen Challenge ersetzen wir OpenFreeMap durch eine eigene Grundkarte.</li>
    </ul>
  </section>

  <section class="stack" style="gap: 8px">
    <h2>Deine Rechte</h2>
    <p>Du hast das Recht auf Auskunft, Berichtigung, Löschung, Einschränkung der Verarbeitung, Datenübertragbarkeit und Widerspruch gegen Verarbeitungen aus berechtigtem Interesse. Schreib dafür an <a href="mailto:{op.email}">{op.email}</a>. Beschweren kannst du dich bei einer Datenschutz-Aufsichtsbehörde.{#if op.authority}{" "}Für uns zuständig ist:{" "}{#if op.authorityUrl}<a href={op.authorityUrl} rel="noopener">{op.authority}</a>{:else}{op.authority}{/if}.{/if}</p>
  </section>
</article>

<style>
  ul { margin: 0; padding-left: 20px; display: flex; flex-direction: column; gap: 8px; }
</style>
