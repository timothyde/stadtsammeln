# Mitmach-Challenge: Web-App

**Stand:** 02.12.2026, Schritte 1 bis 3 der Reihenfolge gebaut (Datenbank, Anlege-Job, Web-App in `web/`), in `main` und mit Timothys OK in die Cloud eingespielt, dort per Skript von Ende zu Ende geprüft (technisches Konzept, „Web-App“). Lokal im Browser durchgespielt: Anmeldung, Kontaktdaten, Anfrage, Vorschau, Freigabe mit zweitem Faktor, Anlegen, Suche in der App (`find_challenges`), Ändern, Starten, Beenden, Absagen, Löschen, Ablehnen, Konto löschen. Schritt 4 läuft seit 28.11.2026 unter https://stadtsammeln.timothy.de (Hetzner-Server mit `hosting/`, Grundkarte vorerst von OpenFreeMap), seit dem Abend gegen Supabase auf demselben Server statt gegen die Cloud ([umzug-hetzner.md](intern/umzug-hetzner.md)). Der Mailversand über Lettermint läuft seit 28.11. abends. Seiten seit 28.11. abends im Code in eine öffentliche und eine Konto-Gruppe geteilt, mit einer gemeinsamen Anmeldeprüfung (siehe „Umsetzung“, Öffentlich und Konto). Was beim Bau anders entschieden wurde, steht unter „Umsetzung“. Seit 28.11.2026 (in `main`, auf dem Server für ganz Deutschland, in der Cloud bis zum Umzug Nordrhein-Westfalen) kommen Suche, Grenzen, Stadtteile und Kacheln aus eigenen Daten aus OpenStreetMap statt von Overpass und aus `gemeinden.json` (`osm/README.md`). Die Landingpage ist seit 28.11.2026 für Kommunen neu geschrieben, mit „Sie“ und einer bedienbaren Telefon-Vorschau der App, deren Karte die Altstadt von Werne aus OpenStreetMap zeigt (seit dem Abend wie die App mit Punkten in den Sechsecken und einer Münze hinter Punktzahlen, auch in der Rangliste der Challenge-Seite), und mit zwei KI-generierten Fotos: Sammelnde im Kopf, ein voller Sack in der Vorschau (siehe „Landingpage“). Das Logo ist seit 28.11.2026 die Kachel als zugebundener Müllsack, auch als Favicon und App-Icon. Seit 02.12.2026 führt „Für iPhone testen“ auf der Landingpage zum öffentlichen TestFlight-Test. Impressum und Datenschutzerklärung sind seit 29.11.2026 ohne Platzhalter live (Betreiberangaben aus `PUBLIC_*`-Variablen, Abschnitt zu den Mails an Kommunen; siehe „Datenschutz und Recht“).

Die Web-App bündelt drei Dinge: die **Landingpage** des Projekts, **Challenge-Anfragen**, die jede Person stellen kann, und die **Freigabe** durch den Super-Admin, der dort auch alle Challenges der Plattform verwaltet. Bisher legt nur Timothy Challenges per CLI an (`create_challenge`, `scripts/stadt-challenge.ts`). Künftig fragen Menschen, Vereine, Schulen und Kommunen eine Challenge über die Web-App an. Timothy prüft und gibt frei, erst danach erscheint sie in der App. Auch Städte laufen im ersten Schritt über diesen einen Server, eine eigene Instanz für eine Kommune ist nicht vorgesehen.

Die Spielregeln stehen im [Gamification-Konzept](intern/konzept.md), wie gebaut wird im [technischen Konzept](technik.md). Für die Web-App gilt dasselbe wie für die Apps: Regeln rechnet nur Postgres, geschrieben wird nur über SQL-Funktionen, gelesen über Sichten mit Row Level Security.

## Auf einen Blick

- **Anfragen nur mit Konto:** Man meldet sich per Magic Link an. Name, Anschrift und E-Mail sind Pflicht, damit Timothy prüfen kann, wer anfragt, und im Zweifel nachhalten kann. Die Daten sieht nur der Super-Admin, öffentlich stehen sie nie.
- **Gebiet frei wählbar:**
  - ein Kreis,
  - eine selbst gezeichnete Fläche,
  - eine Kommune,
  - ein Stadtbezirk oder Stadtteil,
  - ein Postleitzahlgebiet,
  - mehrere solcher Zonen zusammen.
- **Freigabe von Hand:** Timothy prüft, ändert bei Bedarf, gibt frei oder lehnt mit Begründung ab. Nach der Freigabe legt ein Job auf dem Hetzner-Server die Challenge an, mit demselben Code wie heute.
- **Alle Challenges im Blick:** Der Super-Admin sieht jede Challenge der Plattform, auch die ohne Anfrage. Er kann sie vorzeitig beenden, vor dem Start absagen, das Ende verschieben und Name und Sichtbarkeit ändern, Regelwerte nur bis zum Start.
- **In die App:** öffentliche Challenges über die Suche im Erststart (`find_challenges`), private nur per Einladungscode.
- **Veranstalter** sehen ihre Challenge in Zahlen und auf der öffentlichen Karte, nie Personen, Runden oder Spuren.
- **Technik:** SvelteKit in TypeScript, `@supabase/ssr`, MapLibre GL JS, auf einem Hetzner-Server hinter Caddy, seit 28.11.2026 abends gegen Supabase auf demselben Server (vorher Supabase Cloud).

## Rollen

| Rolle | Wer | Darf |
|---|---|---|
| Besuchende | alle, ohne Konto | Landingpage, Spielregeln, öffentliche Challenges, App laden |
| Veranstalter | Konto mit Magic Link und hinterlegten Kontaktdaten | Challenges anfragen, eigene Anfragen ändern oder zurückziehen, solange nicht entschieden ist, eigene Challenges ansehen |
| Super-Admin | die vorhandene Rolle `admin` im Profil, also Timothy, laut Abschnitt 4 des Gamification-Konzepts später eine zweite benannte Person | alle Anfragen prüfen, ändern, freigeben, ablehnen, alle Challenges verwalten (beenden, absagen, ändern, löschen), Veranstalter sperren, alles im `admin_log` |

- **Veranstalter sehen keine Spieldaten von Personen.** Ihre Ansicht zeigt nur, was ohnehin öffentlich ist, dazu Zahlen ohne Personenbezug und bei privaten Runden den Einladungscode. Personen, Pseudonyme, Runden, Spuren, Fotos und Meldungen bleiben beim Projekt. So bleibt das Projekt allein Verantwortlicher für die Spieldaten, und es entsteht keine gemeinsame Verantwortlichkeit nach Art. 26 DSGVO mit jedem Verein.
- **Moderation** (Teams umbenennen, Runden annullieren, Konten sperren) bleibt beim Super-Admin. Veranstalter können nur melden, wie alle anderen auch.
- **Ein Konto für Web und App?** Das Veranstalterkonto ist ein E-Mail-Konto in derselben Supabase-Auth. In der App spielt man weiter mit einem anonymen Konto. Wer beides verbinden will, kann das später über „Konto sichern“ mit derselben Adresse.
- **Super-Admin mit zweitem Faktor:** Die `admin_*`-Funktionen der Web-App verlangen eine Sitzung mit TOTP (Supabase MFA, `aal2` im Token). Ein abgefangener Magic Link reicht damit nicht für die Freigabe.

## Konto und Kontaktdaten

- **Anmelden per Magic Link** über Supabase Auth. Die Mail enthält zusätzlich einen sechsstelligen Code für den Fall, dass man den Link auf einem anderen Gerät öffnet. Ein Passwort gibt es nicht. Den Code zeigt die Mail nur, wenn die Vorlagen „Confirm signup“ und „Magic Link“ in den Auth-Einstellungen `{{ .Token }}` enthalten. Die lokalen Standardvorlagen haben nur den Link.
- **Pflichtangaben** vor der ersten Anfrage:
  - Vor- und Nachname,
  - Anschrift mit Straße, Hausnummer, Postleitzahl und Ort,
  - die bestätigte E-Mail aus der Anmeldung.

  Freiwillig sind Organisation (Verein, Schule, Kommune, Unternehmen) und Telefon. Wer für eine Organisation anfragt, gibt deren Anschrift an.
- **Wozu:** Timothy soll im Zweifel prüfen und nachhalten können, wer eine Challenge veranstaltet, etwa bei einer Beschwerde, einem Unfall oder Missbrauch. Das Formular sagt das so: „Deine Anschrift sieht nur der Betreiber. Sie steht nirgends öffentlich und dient nur dazu, nachvollziehen zu können, wer eine Challenge veranstaltet.“
- **Abgrenzung zum Datenschutzversprechen:** „Keine Wohnadresse“ gilt für Spielende. Die App fragt nie nach einer Adresse und speichert keinen Standort außerhalb von Runden. Die Anschrift der Veranstalter ist davon getrennt: eigene Tabelle, keine Verbindung zu Spieldaten, nur für den Super-Admin lesbar.
- **Ändern und löschen** unter „Konto“. Ist eine eigene Challenge geplant oder läuft sie, löscht das Konto erst nach deren Ende, bis dahin ist es gesperrt. Das sagt die Seite vorher.

## Challenge anfragen

Ein Formular in vier Schritten, Entwürfe speichert der Server:

1. **Gebiet** auf einer Karte, eine von fünf Arten:
   - **Kommune:** Suche nach Name oder Gemeindeschlüssel in den eigenen Daten aus OpenStreetMap (`search_places`, mit Kreis und OSM-Relation; bis 28.11.2026 ein mitgebrachtes Gemeindeverzeichnis `gemeinden.json`). Die Grenze kommt über den amtlichen Gemeindeschlüssel aus denselben Daten (`osm_zone`), wie in `scripts/stadt-challenge.ts`.
   - **Stadtbezirk oder Stadtteil:** Verwaltungsgrenzen unterhalb der Kommune aus OpenStreetMap (`boundary=administrative`, `admin_level` 9 und 10). Ebenen und Abdeckung schwanken je Stadt, manche Stadtteile gibt es nur als `place=suburb` ohne Fläche. Das Formular bietet nur an, was eine Grenze hat. Das ist der Weg für große Städte. Köln hätte als Ganzes rund 28.000 Kacheln, erlaubt sind höchstens 12.000.
   - **Postleitzahlgebiet:** Grenzen aus OpenStreetMap (`boundary=postal_code` mit `postal_code`), also Daten von OpenStreetMap unter ODbL, keine amtlichen. Wie vollständig sie in Deutschland sind, ist ungeprüft.
   - **Kreis** um einen Punkt auf der Karte, 300 m bis 5 km, für Aktionen vor Ort.
   - **Selbst gezeichnet:** eine Fläche auf der Karte, etwa ein Quartier oder ein Gewerbegebiet.

   Mehrere Zonen derselben Art (zwei Postleitzahlgebiete, drei Stadtteile) lassen sich zu einem Gebiet zusammenfassen. Die Karte zeigt sofort Fläche und ungefähre Kachelzahl. Wie viele Kacheln spielbar sind, rechnet erst der Job nach dem Absenden (siehe „Anlegen“). Grenzen sind höchstens 12.000 Kacheln samt Ring und nur Deutschland, weil Gemeindeschlüssel, Zeitzone und Texte darauf ausgelegt sind. Eine Grenze für die Reichweite gibt es nicht: Werne reicht 8,2 km vom Mittelpunkt (siehe „Was die App dafür braucht“). Jede Fläche, gleich welcher Art, sieht Timothy bei der Prüfung auf der Karte, bevor etwas angelegt wird. Hinweis unter der Karte: „Das Gebiet sehen alle, die mitmachen. Zeichne keinen Kreis um deine Wohnung.“
2. **Zeitraum und Vorlage:** Start und Ende. Zur Wahl stehen die Vorlagen „Kommune, 21 Tage“ und „Kurztest vor Ort“ aus `game.rule_template`, mit ihren Werten in Klartext (Mindestzeit, Topf, Verblassen). Einzelne Werte ändert nur der Super-Admin.
3. **Öffentlich oder privat:**
   - Öffentlich heißt: in der App über Standort und Ortssuche zu finden, auf der Landingpage gelistet, Teams aus der ganzen Gegend.
   - Privat heißt: nur mit Einladungscode, etwa für einen Verein, eine Schulklasse ab 16 oder einen Test vor Ort, nach dem Ende samt allen Daten gelöscht.
4. **Anlass und Absenden:** Namensvorschlag, kurze Beschreibung („Wer seid ihr, was habt ihr vor?“), bei Organisationen die Frage, ob sie öffentlich als Veranstalter genannt werden möchte. Dazu die Zustimmung zu den Bedingungen für Veranstalter:
   - kein Auftreten im Namen einer Stadt ohne deren Auftrag,
   - „Sicher sammeln“ gilt,
   - Versicherung und Material klärt die Veranstaltung selbst,
   - der Betreiber kann ablehnen oder beenden.

Nach dem Absenden kommt eine Bestätigung per Mail, und Timothy bekommt eine Mail „Neue Anfrage“ ohne Kontaktdaten, nur mit Link.

**Grenzen gegen Missbrauch:**

- höchstens drei offene Anfragen je Konto,
- die Ratenbegrenzung der Anmeldemails von Supabase,
- ein verstecktes Feld gegen Bots.

Kein Captcha eines Dritten. Gegen alles andere hilft, dass jede Anfrage von Hand geprüft wird.

**„Challenge anregen“ in der App:** Der Leerzustand im Erststart verlinkt auf das Formular. Die Kommune aus der Suche steht im Fragment der Adresse (`/anfragen#ags=05978040`), das der Browser nicht an den Server schickt. So landet nicht einmal die Kommune, die aus dem Standort folgt, in einem Log.

## Freigabe

Die Übersicht zeigt alle Anfragen mit Status:

- **Neu:** abgeschickt, Vorschau läuft oder ist fertig.
- **In Prüfung:** Timothy hat sie geöffnet (`admin_review_request` setzt den Status beim Öffnen) oder geändert.
- **Freigegeben:** Der Job legt an, oder die Challenge ist angelegt.
- **Abgelehnt** mit Begründung.
- **Zurückgezogen** von der anfragenden Person.
- **Abgesagt:** Die angelegte Challenge wurde vor dem Start abgesagt, mit Begründung (siehe „Challenges verwalten“).

Die Prüfung einer Anfrage zeigt:

- Kontakt (Name, Anschrift, E-Mail, Organisation, seit wann das Konto besteht, frühere Anfragen),
- Gebiet auf der Karte mit der Vorschau des Jobs (Kacheln, davon spielbar, Reichweite vom Mittelpunkt, Name des Mittelpunkts),
- Zeitraum, Vorlage, Sichtbarkeit, Anlass,
- Warnungen: Überschneidung mit einer anderen öffentlichen Challenge, sehr kleines oder sehr großes Gebiet, Name einer Stadt ohne Absender aus deren Verwaltung.

**Aktionen:**

- **Ändern:** Name, Kommune, Zeitraum, Vorlage, einzelne Regelwerte (`overrides` wie bei `admin_create_challenge`), Sichtbarkeit, mit einer freiwilligen Begründung fürs Protokoll. Die anfragende Person sieht die geänderten Werte. Das Gebiet bietet die Oberfläche nicht zum Ändern an; dafür gibt es die Rückfrage, und die Person ändert die Anfrage selbst.
- **Erneut versuchen:** Scheitert der Job (früher vor allem, weil Overpass nicht antwortete), steht der Fehler an der Anfrage, und ein Knopf stellt sie wieder in die Warteschlange (`admin_retry_request`).
- **Freigeben:** Postgres prüft noch einmal, vor allem, dass sich keine zwei öffentlichen Challenges in Gebiet und Zeitraum überschneiden. Private dürfen sich überschneiden, weil sie nur per Code zu finden sind. Damit ist offene Frage 4 im Gamification-Konzept unter „Erststart“ für öffentliche Challenges beantwortet: eine je Ort und Zeit. Dann übernimmt der Job.
- **Ablehnen** nur mit Begründung, die per Mail an die anfragende Person geht.
- **Rückfragen** gehen per Mail aus der Ansicht heraus (`mailto:` an die Adresse des Kontos). Einen eigenen Status dafür gibt es vorerst nicht.

Jede Entscheidung steht mit Begründung im `admin_log` (wer, wann, was), das damit gebaut wird.

**Name öffentlicher Challenges:** Den legt Timothy fest, etwa „Mitmach-Challenge Werne“. Der Vorschlag der anfragenden Person ist nur ein Vorschlag. Eine Organisation erscheint als „Veranstaltet von …“ nur, wenn sie das wollte. Private Personen stehen nie öffentlich da. Partner und Logos gibt es weiter erst mit einer Vereinbarung (Abschnitt 6 des Gamification-Konzepts).

## Anlegen nach der Freigabe

`create_challenge` als Edge Function kann nur Kreise. Für eine Kommune reicht die Laufzeit einer Edge Function nicht, deshalb läuft `scripts/stadt-challenge.ts` heute am Rechner. Die Web-App bekommt darum einen **Anlege-Job** auf dem Hetzner-Server, einen kleinen Deno-Dienst mit demselben Code (`grid.ts`, `osm.ts`):

1. **Fläche besorgen** je nach Art:
   - Grenze über Gemeindeschlüssel, OSM-Relation oder Postleitzahl aus den eigenen Daten (`osm_zone`, bis 28.11.2026 Overpass),
   - bei einem Kreis `circlePolygon`,
   - eine gezeichnete Fläche, wie sie ist,
   - mehrere Zonen vereinigt.

   Die Fläche liegt danach als GeoJSON an der Anfrage.
   Mehrere Zonen werden vorher zu einem MultiPolygon vereinigt. Dann liegt ein Punkt im Gebiet, wenn ein Polygon ihn im Außenring hat und nicht in einem seiner eigenen Löcher. Das heutige `inArea` in `stadt-challenge.ts` („in irgendeinem Außenring und in keinem Innenring“) passt nur für eine Zone: Ein Loch in Zone A würde sonst Teile von Zone B ausstanzen, die es überdecken. Den Mittelpunkt verankert nur das Raster. Bei Kommunen ist es wie heute der Ort mit dem Namen der Kommune, bei gezeichneten Flächen und Zonen ein Punkt in der Fläche nahe ihrem Schwerpunkt.
2. **Vorschau** gleich nach dem Absenden, ohne etwas anzulegen, wie `--probe`: Kacheln, spielbar, Reichweite, Mittelpunkt. Das Ergebnis geht an die Anfrage, damit Timothy es bei der Prüfung sieht.
3. **Anlegen** nach der Freigabe: Kacheln mit Mittelpunkt in der Fläche aus dem globalen Raster, ihre Werte aus `osm_tiles` (bis 28.11.2026: eigenes Raster, Overpass und `buildTiles`), dann die Challenge über eine Funktion nur für den Dienst. Danach kommen die Umrisse in den Speicher, und der Status wechselt auf „angelegt“ mit Verweis auf die Challenge. Kommune und Gemeindeschlüssel stehen an der Challenge (Spalte `municipality` aus der Erststart-Migration der Session `app-wie-prototyp`).

`stadt-challenge.ts` trennt dafür „Fläche besorgen“ und „aus Fläche anlegen“, abgestimmt mit der Session `demo-daten`, die das Skript gebaut hat. Die Edge Function `create_challenge` bleibt für Kreise, die ein Admin in der App anlegt.

Der Job holt Arbeit per Abfrage alle 30 Sekunden (`job_next_request`). Er läuft mit dem Dienstschlüssel, der nur in einer Umgebungsdatei auf dem Server liegt (nur für den Dienst lesbar, nie im Repository). `admin_create_challenge` reicht dafür nicht: Die Funktion prüft `game.is_admin(auth.uid())` und ist nur für `authenticated` freigegeben, das Skript nutzt heute ein `ADMIN_TOKEN` und den Dienstschlüssel nur für die Umrisse. Der Job bekommt deshalb eigene Funktionen nur für `service_role` (`job_create_challenge` ruft dieselbe Logik auf, das ist eine Migration). Sie nehmen nur Anfragen im passenden Status und übernehmen den Super-Admin, der freigegeben hat, aus der Anfrage ins `admin_log`. Ein eigenes Admin-Konto für den Job wäre die Alternative ohne Migration, hätte aber alle Rechte eines Admins auf dem Server liegen.

**Was die App dafür braucht:**

- **Kartenausschnitt:** `game.challenge.radius_m` ist auf 300 bis 5.000 m begrenzt, und die App rahmt die Karte mit Mittelpunkt und `radius_m` × 1,1. Bei Werne (8,2 km) schneidet das schon ab. Die App sollte auf die Fläche rahmen, die als `area` an der Challenge steht. Sonst braucht es eine Migration für `radius_m`.
- **Kachelzahl:** Die API liefert seit dem 28.11. bis zu 10.000 Zeilen je Abfrage (`max_rows`). Werne hat 5.637 Kacheln, davon 1.566 spielbar. Die Grenze von 12.000 Kacheln samt Ring hält die spielbaren in der Praxis darunter. Für größere Gebiete muss die App seitenweise laden.
- **Edge Function:** Die Version von `create_challenge` in der Cloud war älter als `supabase/functions/_shared/osm.ts` auf main. Auf dem Server laufen seit 28.11.2026 die Edge Functions aus `main`.

## Wie eine Challenge in die App kommt

- **Öffentlich:** Ab „angelegt“ findet der Erststart sie über `find_challenges` (Standort) und `search_challenges` (Ort). Beide sind in der Session `app-wie-prototyp` als Migration `20261128130000_erststart.sql` entworfen. Vor dem Start zeigt die App „startet am …“, wie im Gamification-Konzept unter „Erststart“, offene Frage 2, vorgeschlagen. Mit dem Start (`admin_start_challenge` oder zur Startzeit) kann man mitmachen.
- **Privat:** nie in der Suche. Den Einladungscode sehen die Veranstalter in ihrer Ansicht und geben ihn weiter. Die App prüft ihn mit `challenge_by_code`.
- **Mails an die Veranstalter:** „Freigegeben“ mit dem Datum und bei privaten Runden dem Code, „Abgelehnt“ mit der Begründung, „Gestartet“ und „Beendet“ mit dem Endstand. Dazu „Geändert“, „Vorzeitig beendet“ und „Abgesagt“ aus „Challenges verwalten“. „Gestartet“ entfällt, wenn die Challenge binnen 15 Minuten nach „Freigegeben“ startet. „Geändert“ geht nur bei Name, Sichtbarkeit, Zeitraum, Vorlage oder Regelwerten raus, nicht beim öffentlichen Hinweis.

## Challenges verwalten

Neben den Anfragen hat der Super-Admin eine zweite Übersicht: alle Challenges der Plattform, öffentliche wie private. Dazu gehören auch die ohne Anfrage, also Kurztests aus der App, Städte aus `scripts/stadt-challenge.ts` und die Demo.

- **Liste:**
  - Filter nach Status (läuft, geplant, beendet, alle), Suche nach Name und Kommune, laufende oben.
  - Je Challenge: Name, Gebiet, öffentlich oder privat, Zeitraum mit den Tagen bis zum Start oder Ende, Teilnehmende, Teams, Anteil gesäubert, offene Meldungen.
  - Dazu die Herkunft: Anfrage mit Veranstalter, in der App angelegt oder per Skript.
- **Detail:**
  - Kopf, Zahlen und Karte wie in der Ansicht der Veranstalter.
  - Nur für den Super-Admin: Veranstalter mit Verweis auf die Anfrage, Vorlage mit allen Regelwerten und Überschreibungen, Einladungscode, Verlauf aus dem `admin_log`.
  - Teams, Runden und Meldungen gehören zur Moderation, also zum Admin-Skript aus Abschnitt 4 des Gamification-Konzepts. Die Detailansicht verweist nur dorthin. Die Zahl offener Meldungen gibt es erst, wenn „Melden“ gebaut ist.

**Was sich wann ändern lässt:**

| | geplant | läuft | beendet |
|---|---|---|---|
| Name, öffentlicher Hinweis | ja | ja | ja |
| Sichtbarkeit | ja | ja | nein |
| Start | ja, oder sofort starten | nein | nein |
| Ende | ja | ja, nicht vor jetzt | nein |
| Vorlage und Regelwerte | ja | nein | nein |
| Gebiet | nur über Absagen und neue Freigabe | nein | nein |
| Beenden oder entfernen | absagen | vorzeitig beenden | löschen |

- **Regelwerte nur bis zum Start:** Ändern sich Mindestzeit, Topf oder Verblassen mitten in der Challenge, spielen die einen unter alten und die anderen unter neuen Regeln. Braucht eine laufende Challenge andere Regeln, wird sie beendet und neu angelegt.
- **Gebiet:** Die Kacheln hängen an der Challenge. Für ein neues Gebiet wird die Challenge vor dem Start abgesagt und die Anfrage mit dem neuen Gebiet noch einmal freigegeben, dann legt der Job neu an.
- **Ende verschieben** geht in beide Richtungen, nur nicht vor jetzt. Bei öffentlichen Challenges prüft Postgres die Überschneidung noch einmal, wie bei der Freigabe.
- **Sichtbarkeit:**
  - Von öffentlich auf privat verschwindet die Challenge aus Suche und Landingpage. Wer dabei ist, bleibt dabei. Sie bekommt einen Einladungscode, den die Veranstalter sehen.
  - Von privat auf öffentlich prüft Postgres die Überschneidung. Der Code gilt weiter.
- **Vorzeitig beenden:** `admin_end_challenge` gibt es schon. Die Funktion setzt das Ende auf jetzt und schließt laufende Runden wie zum regulären Ende (`close_round(…, 'challenge_end')`). Die Wertung bis dahin bleibt stehen.
  - Neu ist die Pflicht zur Begründung. Sie bleibt intern im `admin_log` und geht per Mail an die Veranstalter.
  - Neu ist auch ein freiwilliger öffentlicher Hinweis (höchstens 280 Zeichen), den die App und die Challenge-Seite zeigen, etwa „Wegen Sturmschäden vorzeitig beendet“.
- **Absagen vor dem Start:** Für geplante Challenges taugt `admin_end_challenge` heute nicht. Das Ende läge vor dem Start, und die Prüfung `ends_at > starts_at` der Tabelle schlägt fehl.
  - Absagen löscht die Challenge deshalb über `delete_challenge`. Vor dem Start gibt es noch keine Runden, höchstens Beitritte und Teams (`join_challenge` nimmt alles an, was nicht beendet ist).
  - Die Anfrage dazu bekommt den Status „Abgesagt“ mit der Begründung, die Veranstalter bekommen eine Mail.
  - Wer schon beigetreten war, landet beim nächsten Öffnen wieder im Erststart. Wie die App eine gelöschte Challenge heute behandelt, ist ungeprüft.
- **Löschen** erst nach dem Ende. `delete_challenge` entfernt alles, was an der Challenge hängt, auch Fotos und Ranglisten. Deshalb muss man den Namen eintippen. Eine laufende Challenge wird zuerst beendet.
- **Schutz und Protokoll:** wie bei der Freigabe nur mit zweitem Faktor (`aal2`). Jede Aktion steht mit Begründung im `admin_log`, mit den Werten vorher und nachher. In der Web-App ist die Begründung Pflicht (mindestens 5 Zeichen), beim Ändern einer Anfrage freiwillig.
- **Wer davon erfährt:** Die Veranstalter bekommen eine Mail. Mitspielende sehen den neuen Stand beim nächsten Laden der App. Eine Mitteilung aufs Handy gibt es dafür nicht, die hängt an der offenen Frage 1 im Gamification-Konzept unter „Erststart“.

## Ansicht der eigenen Challenge

- **Status:** angefragt, freigegeben, geplant, läuft, beendet, abgesagt. Bei Anfragen zusätzlich die Werte, die Timothy geändert hat, bei vorzeitigem Ende oder Absage die Begründung.
- **Kopf wie in der App:** Name, Kommune, Zeitraum, Tage übrig, Anteil gesäubert mit der Erklärung von „gesäubert“.
- **Zahlen:**
  - Teilnehmende,
  - Teams,
  - gesäuberte Kacheln,
  - Säcke (selbst angegeben),
  - Teamrangliste wie öffentlich, also Farbe und Name nur ab `public_team_min`.
- **Karte** im öffentlichen Stand (wie `map_public`, verzögert und ohne Teamfarben kleiner Teams).
- **Teilen:** bei privaten Runden der Einladungscode, bei öffentlichen der Link zur Challenge-Seite.
- **Nach dem Anlegen zählt die Challenge:** Liste und Detail zeigen Zeitraum, Sichtbarkeit und Status der Challenge, nicht mehr den Vorschlag der Anfrage (etwa nach „Jetzt starten“ oder vorzeitigem Ende). Ist sie gelöscht, steht die Anfrage als „Gelöscht“ unter „Abgeschlossen“.
- **Aktionen:** Anfrage ändern oder zurückziehen, solange nicht entschieden ist. Nach der Freigabe laufen Änderungen über eine Mail an Timothy.

## Landingpage

Seit 28.11.2026 richtet sich die Seite an Kommunen, Vereine und Schulen und spricht sie mit „Sie“ an. Spielende erreicht die App selbst. Eine Ansicht für Kommunen zeigt die Seite bewusst nicht.

- **Oben:** „Saubere Stadt, Sechseck für Sechseck“, ein Absatz zur Idee (Gebiet in Sechsecke geteilt, zehn Minuten färben ein Sechseck in der Teamfarbe, die Kommune sieht, wie viel gesäubert ist), „Challenge anfragen“ und „So läuft es ab“, darunter „Kostenlos, ohne Vertrag, ohne Werbung. Der Quellcode ist offen.“
- **Fotos** (seit 28.11.2026), damit Müll und Sammeln auch zu sehen sind:
  - Sammelnde mit Greifzangen und Säcken als Fotoband im Kopf. Auf dem Handy steht es zwischen Text und Telefon, von 1000 bis 1279 px als Kachel unter dem Text, darüber über die ganze Breite am unteren Rand. Das Bild liegt als Graustufen-WebP in `static/bilder/` (768 und 1536 px) und nimmt das Nachtblau über `mix-blend-mode: luminosity` an.
  - Ein voller Sack mit Flaschen, Dosen und Bechern auf Pflaster erscheint in der Vorschau nach dem Auslösen des Sackfotos (`static/demo/sackfoto.webp`). Er ersetzt den gezeichneten Beutel.
  - Beide sind mit Codex (Bildgenerierung von OpenAI) erzeugt und auf der Seite als „KI-generiert“ gekennzeichnet. Es sind keine echten Personen und kein echter Ort, Gesichter sind nicht zu erkennen.
- **Logo** (seit 28.11.2026): die Kachel als zugebundener Müllsack, oben Knoten und Zipfel, darunter Raffalten. Es steht in der Kopfzeile (`Header.svelte`, als SVG), als `static/favicon.svg` und als App-Icon. Das App-Icon zeigt nur den Sack auf Nachtblau, ohne die Wabe aus mehreren Sechsecken. Seine Quelle liegt in `ios/AppIcon.svg`, gerendert wird es ohne Alphakanal (Befehl im Kommentar der Datei).
- **Telefon mit der App** (`AppDemo.svelte`, `lib/demo/`): eine Runde im Zeitraffer, zehn Minuten dauern vier Sekunden. Erst der Startbildschirm, dann die Runde: Der Punkt geht in zwei Sechsecke, der Ring zählt, die Kachel füllt sich in der Teamfarbe und wird gewertet. Danach kommen Sackfoto, „Wohin kommt der Sack?“, Ergebnis mit Grundwert und Topf und die Rangliste. Daneben stehen die vier Schritte zum Anspringen und ein Knopf für Pause. Die Vorschau läuft von selbst und lässt sich bedienen: Sechseck antippen, Punkt ziehen oder Pfeiltasten. Nach 15 Sekunden ohne Eingabe läuft sie weiter.
  - Die Karte zeigt die Altstadt von Werne rund um den Marktplatz (seit 28.11.2026, vorher eine ausgedachte Musterstadt). Straßen, Gebäude, Wasser und Namen stammen aus OpenStreetMap. `web/scripts/demo-karte.ts` liest sie einmalig aus dem Auszug für die Entwicklung (`static/karte/dev.pmtiles`) und legt sie fertig ab: je eine helle und eine dunkle Grundkarte als SVG unter und über den Kacheln in `static/demo/` und je Kachel Name und Lagefaktor in `lib/demo/werne.json`. Das Raster hat wie im Spiel 75 m Kante. Neu erzeugen mit `node scripts/demo-karte.ts <pfad/zur/dev.pmtiles>` in `web/`. Beim Besuch lädt die Vorschau nur diese Dateien vom eigenen Server, keine Kacheln von Dritten. Darunter steht „© OpenStreetMap-Mitwirkende“ (ODbL).
  - Wie in der App stehen die Punkte in den Sechsecken, als Schild mit Münze (seit 28.11.2026 abends, technisches Konzept, „Punkte auf der Karte“): auf der Startkarte nur die wertvollsten (Amber) und die vollen Töpfe (weiß mit Amber-Rand), wo sie sich drängen, bleiben die wertvolleren; in der Runde alle, heute gewertete mit Haken, die eigene Kachel unter dem Punkt ohne. Die Münze steht auch hinter allen anderen Punktzahlen der Vorschau („Ihr:“, „Platz 1:“, „Lohnt sich“, Meldung, Ring, Ergebnis, Abrechnung, Rangliste). `labelsSvg` in `city.ts` zeichnet die Schilder, `run.ts` erneuert sie nach jeder Wertung und beim Wechsel der Kachel.
  - Teams, Reviere, Töpfe und Punkte sind ausgedacht (`city.ts`), es gibt keine Spuren und keine Anfrage an den Server. Der Punkt startet auf dem Marktplatz. Die Zahlen zeigen nur Beispiele aus `konzept.md` (Grundwert 5, Topf bis 30, Lagefaktor). Die Spielregeln rechnet weiter nur der Server.
  - Ohne Bewegung (`prefers-reduced-motion`) startet die Vorschau angehalten und springt ohne Animation. Außerhalb des Bildschirms und im Hintergrund pausiert sie. Für Screenreader gibt es eine Beschreibung und eine Live-Region, die nur nach eigenen Eingaben spricht.
- **Was Ihre Kommune davon hat:** sechs Punkte. Mitmachen ohne Termin, Dorthin, wo lange niemand war, Erfolg, den man sieht, Kein Müll bleibt liegen, Sicher sammeln, Kostenlos und datensparsam.
- **So kommt die Challenge in Ihre Stadt:** Anfragen, Prüfung, Start, Ergebnis, dazu ein Kasten „Challenge anfragen“.
- **Laufende und geplante Challenges:** öffentliche Challenges mit Kommune, Zeitraum, Teilnehmenden und Anteil gesäubert, dazu „Ihre Stadt fehlt?“. Jede hat eine eigene Seite mit Kopf, Zahlen und öffentlicher Karte. Private erscheinen nie.
- **Häufige Fragen:**
  - Kosten,
  - Material und Versicherung,
  - wohin der Müll kommt,
  - wer mitmachen kann (ab 16),
  - Größe des Gebiets (bis 12.000 Sechsecke, zurzeit NRW),
  - ob Veranstalter sehen, wer wo gesammelt hat (nein),
  - Nennung als Veranstalter.
- **Datenschutz in Klartext:**
  - keine Wohnadresse,
  - Standort nur während einer Runde,
  - Strecken nach 7 Tagen gelöscht,
  - wer im Team wo gesammelt hat, sieht niemand,
  - spielen ohne E-Mail,
  - keine Tracker,
  - Server in der EU.
- **App laden:** TestFlight, später App Store, Android folgt.
- **Unten:** Spielregeln mit „Sicher sammeln“, Quellcode unter AGPL, „Unabhängiges Projekt, kein Angebot einer Stadt“, Impressum, Datenschutz. Seit 28.11.2026 verlinken Fuß („Quellcode“), die Frage „Was kostet das?“ („Zum Quellcode“) und das Impressum das öffentliche Repo, über `PUBLIC_SOURCE_URL`; das Compose setzt als Vorgabe https://github.com/timothyde/stadtsammeln, ein Fork setzt mit `SOURCE_URL` sein eigenes (die AGPL verlangt den Quellcode der laufenden Fassung).

## Technik

- **SvelteKit** in TypeScript mit Server-Rendering (`adapter-node`). Die Formulare funktionieren auch ohne JavaScript, die Karte braucht es. Vorgerendert wird nichts: Kopfzeile und Live-Zahlen hängen an Sitzung und Datenbank, die Umgebung (`$env/dynamic`) kommt erst zur Laufzeit. Stattdessen bekommen Besuche ohne Sitzung `Cache-Control: public` mit kurzer Laufzeit.
- **Supabase:** `@supabase/ssr` mit der Sitzung im Cookie (`httpOnly`, `SameSite=Lax`), dasselbe Projekt und dieselbe Auth wie die App. Der anon-Schlüssel steht in der Web-App, der Dienstschlüssel nur im Anlege-Job.
- **Karte:** MapLibre GL JS mit einer eigenen Grundkarte als PMTiles (Auszug Deutschland aus OpenStreetMap), die Caddy vom selben Server ausliefert. So lädt kein Besuch Kacheln von Dritten, und das Ziel „eigene Grundkarte“ aus dem technischen Konzept ist für das Web gleich erfüllt. Die App kann später dieselbe Datei nutzen. Zeichnen mit Terra Draw. Kacheln (Sechsecke) zeigt die Web-App nur aus den Umrissen im Speicher oder der Vorschau des Jobs, sie rechnet kein Raster selbst. **Seit 28.11.2026 vorerst nicht:** Bis es die eigene Grundkarte gibt, lädt die Web-App wie die App den Stil „positron“ von OpenFreeMap; die Datenschutzerklärung nennt das (`hosting/README.md`, Schritt 4).
- **Regeln nur in Postgres:** Die Web-App zeigt Vorlagen und Zahlen, die der Server liefert. Prüfungen rechnen SQL-Funktionen:
  - Zeitraum,
  - Größe,
  - Überschneidung,
  - Grenzen je Konto,
  - erlaubte Statuswechsel.
- **Neu in der Datenbank** (Schema `game`, Bezeichner englisch, nur Entwurf):
  - Tabelle `organizer` (Konto, Name, Anschrift, Organisation, Telefon, gesperrt, Zeitstempel) und Tabelle `challenge_request` (Konto, Status, Gebietsart und Quelle, Fläche, Mittelpunkt, Radius, Vorschau, Kommune und Gemeindeschlüssel, Name, Zeitraum, Vorlage, Überschreibungen, Sichtbarkeit, Anlass, „öffentlich nennen“, Entscheidung mit Begründung, Verweis auf die Challenge).
  - Für Veranstalter: `set_organizer`, `save_request`, `submit_request`, `withdraw_request`, `delete_organizer`, `estimate_area`, dazu die Sichten `my_organizer`, `my_requests` (mit Zeitraum, Sichtbarkeit und Status der angelegten Challenge) und `my_hosted_challenges` (nur Zahlen ohne Personenbezug; der Name `my_challenges` war in der App schon vergeben).
  - Für den Super-Admin: `admin_review_request`, `admin_update_request`, `admin_approve_request`, `admin_reject_request`, `admin_retry_request` und `admin_block_organizer`, dazu die Sicht `admin_requests`.
  - Für „Challenges verwalten“: die Sicht `admin_challenges` (alle Challenges mit Zahlen und Herkunft) und `admin_update_challenge` (Name, Hinweis, Sichtbarkeit, Start, Ende, Vorlage und Überschreibungen, mit Begründung). Postgres prüft dort je Status, was sich ändern darf, und die Überschneidung. `admin_start_challenge`, `admin_end_challenge` und die Edge Function `delete_challenge` bekommen eine Begründung und schreiben ins `admin_log`. Die Challenge bekommt eine Spalte `notice` für den öffentlichen Hinweis.
  - Für die Detailansicht: `admin_challenge_detail` und `admin_log_entries`.
  - Für den Job: `job_next_request`, `job_set_area`, `job_set_preview`, `job_create_challenge`, `job_tiles_done`, `job_fail`, dazu `job_next_mails` und `job_mail_done` für die Mails.
  - Für Besuchende ohne Konto: `list_public_challenges`, `challenge_page` und `challenge_page_map` (Rolle `anon`, wie die Erststart-Funktionen).
- **Mails:** Supabase Auth und die Web-App versenden über denselben SMTP-Dienst in der EU mit Vertrag zur Auftragsverarbeitung. Den braucht das technische Konzept ohnehin für E-Mail-Codes. Die Web-App selbst schickt nichts: Postgres legt jede Mail in eine Warteschlange (`game.mail_outbox`), der Anlege-Job verschickt sie per SMTP. Ohne SMTP bleiben sie dort liegen. Den Inhalt löscht er nach dem Versand, den Eintrag nach 30 Tagen.

## Betrieb

- **Ein Hetzner-Server** mit Docker Compose, ohne Coolify, wie im technischen Konzept unter „Hosting“:
  - Caddy (Zertifikate, Auslieferung der PMTiles, Reverse Proxy),
  - die Web-App,
  - der Anlege-Job.

  Seit 28.11.2026 läuft Supabase auf demselben Server, dafür auf CX33 (4 vCPU, 8 GB) gehoben.
- **Gegen Supabase auf demselben Server** (`https://api.stadtsammeln.timothy.de`) seit 28.11.2026 abends, vorher gegen Supabase Cloud in Irland. Der Umzug hat nur Adresse und Schlüssel getauscht ([umzug-hetzner.md](intern/umzug-hetzner.md)).
- Compose, Caddyfile und Umgebung als Vorlage (ohne Werte) liegen unter `hosting/` im Repository, mit README, die Web-App unter `web/`, Dockerfiles in `web/` und `jobs/anlegen/`. Beide Images bauen auf dem Server und laufen dort seit 28.11.2026, zusammen mit Supabase. Ein CI-Job, der das Image baut und auf den Server spielt, fehlt noch.
- **Logs:**
  - Caddy schreibt keine vollständigen IP-Adressen (gekürzt) und löscht nach 7 Tagen.
  - Gebiete und Kontaktdaten gehen nur im Body, nie in der URL. Gezeichnete Flächen und Mittelpunkte von Kreisen gelten wie Standortdaten, weil sie eine Wohnadresse verraten können. Sie stehen nie in Logs, URLs, Commits oder Testdateien.
  - Funktionen und Job schreiben keine Koordinaten und keine Kontaktdaten ins Log.
- **Pflege** wie im technischen Konzept: Sicherheitsupdates per `unattended-upgrades`, Ausfallüberwachung, Images etwa monatlich erneuern. Neue Anfragen kommen per Mail, eine Antwort binnen einer Woche ist das Ziel.

## Datenschutz und Recht

- **Impressum** nach § 5 DDG mit ladungsfähiger Anschrift und einer Kontaktadresse für Behörden und Nutzer, dazu „Verantwortlich für den Inhalt“ nach § 18 Abs. 2 MStV. Bis zur Vereinsgründung ist das Timothy als benannte natürliche Person (offene Entscheidung „Verantwortlicher“ im Gamification-Konzept). Seit 29.11.2026 live: Name, Anschrift (wie auf timothy.de/legal) und `hello@timothy.de`, ohne Telefon, ohne USt-IdNr. (noch keine, Antrag steht im Hub). Impressum und Datenschutzerklärung lesen die Angaben zur Laufzeit aus `PUBLIC_OPERATOR_NAME`, `PUBLIC_OPERATOR_STREET`, `PUBLIC_OPERATOR_CITY`, `PUBLIC_CONTACT_EMAIL` sowie der Aufsichtsbehörde aus `PUBLIC_DPA_NAME` und `PUBLIC_DPA_URL` (`web/src/lib/operator.ts`; im Compose als `OPERATOR_NAME`, `OPERATOR_STREET`, `OPERATOR_CITY`, `CONTACT_EMAIL`, `DPA_NAME`, `DPA_URL` aus `hosting/.env`). Die Anschrift steht damit nicht im öffentlichen Repository, ein Fork setzt seine eigene. Fehlt eine der vier Betreiberangaben, zeigen beide Seiten einen Hinweis statt der Angaben, es gibt keine Platzhalter mehr. Auf dem Server stehen sie seit 29.11.2026 in `hosting/.env`; nach einer Änderung reicht `docker compose up -d web`, ohne neuen Build.
- **Datenschutzerklärung** um die Web-App ergänzt, ohne Entwurf-Kasten, Aufsichtsbehörde ist die LDI Nordrhein-Westfalen (Vorgabe im Compose). Rechtsgrundlagen (juristisch ungeprüft):
  - Konto und Anfrage: Art. 6 Abs. 1 lit. b DSGVO.
  - Nachhalten bei Missbrauch: lit. f, das Interesse ist ein sicheres Spiel.
  - **Mails an Kommunen** (Abschnitt „Kontaktaufnahme mit Kommunen“, Sprungmarke `/datenschutz#kommunen`, Information nach Art. 14 DSGVO): rund 550 Ansprechpersonen aus den öffentlichen STADTRADELN-Kontaktangaben (Name, Funktion, dienstliche Mail, Telefon, Anschrift der Dienststelle, Kommune), Zweck Vorstellen der Challenge, Rechtsgrundlage lit. f, Löschen nach einer Absage oder ohne Antwort 6 Monate nach der Mail, Widerspruch formlos. Die erste Mail an jede Person sollte auf diese Sprungmarke verweisen (Art. 14 Abs. 3). Die Liste selbst liegt nie im Repository.

  Dazu kommen die Empfänger (Hoster, Supabase, Mailversand, für die Mails an Kommunen das Postfach bei IONOS) und die Fristen unten.
- **Offen bei Impressum und Datenschutzerklärung:**
  - Die Rechtsgrundlagen und Texte sind nicht juristisch geprüft. Bei den Mails an Kommunen gehört dazu, ob ein Anschreiben ohne vorherige Einwilligung nach § 7 UWG zulässig ist.
  - Die Hinweise zur App (Standort, Fotos, Spuren, Konto der Mitspielenden) fehlen noch, die Seite sagt das offen („Zur App steht hier bisher nur die Grundkarte“). Vor der ersten öffentlichen Challenge nachziehen.
  - Der Vertrag zur Auftragsverarbeitung mit IONOS (Postfach für die Mails an Kommunen) ist zu bestätigen. Läuft die Liste oder der Mailentwurf über einen KI-Dienst, gehört dieser als Empfänger in den Abschnitt.
  - Die Seite spricht wie der Rest der Datenschutzerklärung mit „du“, die Landingpage und die Mails an Kommunen siezen.
- **Keine Dritten beim Besuch:** keine Tracker, kein Analytics, Schriften (Inter, Space Grotesk) vom eigenen Server statt von Google Fonts wie im Prototyp, Grundkarte vom eigenen Server. Ein Cookie gibt es nur für die Sitzung nach der Anmeldung. Ein Banner braucht es damit nicht, weil das Cookie technisch notwendig ist.
- **Verträge zur Auftragsverarbeitung** mit Hetzner und dem Mailversand, das Verzeichnis der Verarbeitungstätigkeiten um „Veranstalter und Anfragen“ ergänzt.
- **Missbrauch:**
  - Konto mit Magic Link und Anschrift,
  - Prüfung jeder Anfrage von Hand,
  - öffentliche Namen legt Timothy fest,
  - kein Auftreten im Namen einer Stadt ohne deren Auftrag (Bedingung für Veranstalter),
  - Sperren eines Veranstalters,
  - Beenden oder Absagen einer Challenge unter „Challenges verwalten“.

**Fristen** (automatisch per pg_cron):

| Daten | Frist |
|---|---|
| Entwurf einer Anfrage | 30 Tage ohne Änderung |
| Abgelehnte oder zurückgezogene Anfrage | 90 Tage nach der Entscheidung |
| Freigegebene Anfrage mit Kontakt | 6 Monate nach Ende der Challenge, danach Gebiet, Zeitraum und Entscheidung ohne Person |
| Veranstalterkonto | sofort löschbar, mit geplanter oder laufender Challenge erst nach deren Ende; ohne Anfrage seit 12 Monaten Erinnerung, 30 Tage später gelöscht |
| `admin_log` | 12 Monate, wie im technischen Konzept |
| Server-Logs | IP gekürzt, 7 Tage |

## Reihenfolge

Erledigt sind 1 bis 3 (28.11.2026), 4 als Vorlage in `hosting/`.

1. Datenbank: `organizer`, `challenge_request`, Funktionen, Sichten, `admin_log`, Prüfungen in `supabase/checks/`.
2. Anlege-Job mit dem geteilten Code aus `stadt-challenge.ts`. Das Skript ist dafür fast schon geteilt, nur „Fläche besorgen“ hängt am Gemeindeschlüssel. Zuerst kommen Kommune und Kreis, dann gezeichnet, Stadtteil und Postleitzahl, mit `inArea` für vereinigte Zonen.
3. Web-App: Anmeldung, Kontaktdaten, Anfrage, Freigabe, Challenges verwalten, eigene Challenge, dann Landingpage und Challenge-Seiten.
4. Hetzner-Server mit Caddy, Grundkarte als PMTiles, Mailversand, Impressum und Datenschutzerklärung.
5. In der App: „Challenge anregen“ im Leerzustand auf `/anfragen` verlinken, die Karte auf die Fläche der Challenge rahmen und Kacheln seitenweise laden.

Vor dem ersten fremden Veranstalter müssen Impressum, Datenschutzerklärung, Verträge und Löschjobs stehen, wie die Abbruchregel in Abschnitt 8 des Gamification-Konzepts es für echte Konten verlangt. Impressum und Datenschutzerklärung sind seit 29.11.2026 fertig und live (siehe „Datenschutz und Recht“, dort auch, was offen bleibt).

## Umsetzung

**Seiten** (`web/src/routes/`, in den Gruppen `(public)` und `(account)`, die Adressen enthalten die Gruppen nicht):

| Adresse | Gruppe | Inhalt |
|---|---|---|
| `/` | (public) | Landingpage für Kommunen mit Telefon-Vorschau der App (Karte von Werne, ausgedachte Teams) und den öffentlichen Challenges |
| `/spielregeln`, `/impressum`, `/datenschutz` | (public) | Texte; Impressum und Datenschutz lesen Name, Anschrift und E-Mail aus `PUBLIC_OPERATOR_*` und `PUBLIC_CONTACT_EMAIL`, fehlen sie, steht ein Hinweis statt der Angaben |
| `/challenge/[id]` | (public) | öffentliche Seite einer Challenge, Kacheln aus `/challenge/[id]/karte` |
| `/anmelden`, `/auth/callback` | keine | Magic Link und Code |
| `/konto` | (account) | Kontaktdaten, abmelden, Konto löschen |
| `/anfragen` | (account), mit Ansicht für Gäste | Einstieg, nimmt `#ags=` aus „Challenge anregen“ an |
| `/anfragen/[id]/gebiet`, `zeitraum`, `sicht`, `anlass`, `fertig` | (account) | die vier Schritte; Kreis und Zeichnung gehen nur im Body an `/anfragen/[id]/flaeche` |
| `/meine`, `/meine/[id]` | (account) | eigene Anfragen und Challenges |
| `/admin/faktor` | (account) | zweiten Faktor (TOTP) einrichten und bestätigen |
| `/admin/anfragen`, `/admin/anfragen/[id]` | (account) | Prüfung mit Vorschau aus `/admin/anfragen/[id]/kacheln` |
| `/admin/challenges`, `/admin/challenges/[id]` | (account) | alle Challenges verwalten |

**Entscheidungen beim Bau:**

- **Öffentlich und Konto** (entschieden am 28.11.2026): Landingpage und Web-App bleiben eine App auf einem Server, getrennt wird über die Seiten. `(public)` braucht kein Konto. Ohne Sitzungs-Cookie fragt der Server dort nicht bei Supabase Auth nach, und Gäste bekommen `Cache-Control: public` (`/` 60, `/challenge/[id]` 120 Sekunden). Alles in `(account)` prüft `hooks.server.ts` vor jeder Anfrage über `$lib/server/zugang.ts`: ohne Konto eine Weiterleitung nach `/anmelden?weiter=…`, für Formulare mit `use:enhance` als Ergebnis, das SvelteKit ausführt, ohne E-Mail 403. Die Prüfung sitzt im Hook statt in einer `+layout.server.ts`, weil Layout-Loads weder Formularaktionen (die laufen vorher) noch `+server`-Endpunkte schützen. Ausnahme ist nur `/anfragen`: Die Seite erklärt Gästen selbst, warum es ein Konto braucht, und behält `#ags=`. Admin und zweiten Faktor prüft weiter `(account)/admin/+layout.server.ts`, Rechte prüft die Datenbank. Neben den Gruppen liegen nur `/anmelden`, `/abmelden` und `/auth`. Ein Test (`zugang.test.ts`) schlägt fehl, wenn eine neue Seite außerhalb der Gruppen landet.
- **Admins nach Art der Sitzung** (`game.admin_via`): `web` mit bestätigtem zweitem Faktor (`aal2`), `mfa` mit eingerichtetem Faktor, aber ohne Bestätigung in dieser Sitzung (darf nichts), `app` für Admins ohne Faktor, die wie bisher in der App Kurztests anlegen. Funktionen nur für die Web-App verlangen `web`.
- **Anlegen in drei Schritten des Jobs** (`job_task`): `preview`, `create` und `tiles` (Umrisse in den Speicher). Scheitert das Hochladen, bleibt die Challenge angelegt und nur `tiles` wird wiederholt.
- **Grundkarte für die Entwicklung:** ein regionaler Auszug (`web/static/karte/dev.pmtiles`, etwa 20 MB, Werne und Umgebung, nicht im Git), Glyphen und Symbole liegen im Repository. Auf dem Server kommt der Deutschland-Auszug unter `PUBLIC_BASEMAP` dazu.
- **Löschen** geht über die Edge Function `delete_challenge`, weil nur sie Fotos und Umrisse im Speicher entfernen darf. Lokal braucht das `supabase functions serve`.
- **Prüfungen:** `supabase/checks/web_flow.sql` (56) und `web_retention.sql` (10), Tests der Web-App mit `npm test` in `web/`, Typprüfung mit `npm run check`.

## Mockup

[Klickbares Design-Artifact](https://claude.ai/artifact/5wP5N1TNdus4BrWTXw5sFQ) im Stil des App-Prototyps, Quelle in `prototyp/web/` (`canvas.json` und je Tafel eine `.dc.html`). Es zeigt die Landingpage, „Challenge anfragen“, die Übersicht der Anfragen mit der Freigabe für Timothy, die Übersicht aller Challenges mit Beenden, Absagen und Ändern und die Ansicht der eigenen Challenge, alles mit ausgedachten Daten.

## Offen

- **Domain und Name:** `stadtsammeln` ist Arbeitstitel, die Domain hängt am Produktnamen (technisches Konzept, „Offen“).
- **Vor dem Betrieb:** Server, Domain, Supabase auf dem Server, SMTP und Mailvorlagen sind seit 28.11.2026 eingerichtet (`hosting/README.md`). Der Mailversand über Lettermint läuft seit 28.11. abends. Es fehlt noch eine eigene Grundkarte statt OpenFreeMap. Die Platzhalter in Impressum und Datenschutz sind seit 29.11.2026 weg, die Betreibervariablen stehen in `hosting/.env` auf dem Server. Der Link zum öffentlichen TestFlight-Test steht seit 02.12.2026 als `APP_LINK` in `hosting/.env` auf dem Server (`PUBLIC_APP_LINK`), der Knopf „Für iPhone testen“ führt dorthin. `PUBLIC_SOURCE_URL` kommt aus der Vorgabe im Compose (GitHub).
- **Mails ohne SMTP:** Supabase schickt Anmeldelinks dann nur an Adressen aus dem Team des Supabase-Projekts, höchstens zwei pro Stunde, und lässt die Vorlagen im kostenlosen Tarif nicht ändern (kein Code in der Mail). Für echte Veranstalter braucht es den Mailversand.
- **Anlegen in der App** steht nicht im `admin_log`, nur Starten, Beenden und Löschen. `admin_create_challenge` müsste dafür `game.log_admin` aufrufen.
- **Kreis und Zeichnung** sind gebaut, aber im Browser nur mit Kommunen von Ende zu Ende geprüft. Ob die App mit einer gelöschten Challenge zurechtkommt, ist weiter ungeprüft.
- **Postleitzahlgebiete:** Vollständigkeit in OpenStreetMap prüfen (Lizenz ODbL wie die übrigen Daten). Für die Suche gibt es sie als `osm.place` (`search_places`).
- **Suche beim Tippen** im Formular braucht eigene Daten, weil der öffentliche Nominatim-Dienst Vorschläge beim Tippen nicht erlaubt. Seit 28.11.2026 sucht die Web-App in `osm.place` (`search_places`, ersetzt `gemeinden.json`). Der Erststart der App sucht bisher nur Challenges nach Name und Kommune (`search_challenges`) und kann dieselbe Tabelle für Postleitzahlen nutzen.
- **Kommunen mit Auftrag:** Wie eine Stadt als „amtlich“ gekennzeichnet wird und ob sie dann selbst Regelwerte ändern darf, kommt mit der ersten Kommune.
- **Zweiter Super-Admin:** Wer es wird, entscheidet sich mit dem Verein.
- **Landingpage, nächste Ausbaustufen:**
  - eine Seite oder ein PDF für Gemeinderat und Amtsblatt,
  - Stimmen und Zahlen aus der ersten echten Challenge statt der ausgedachten Teams,
  - die Vorschau mit der Karte einer laufenden Challenge,
  - „Challenge anfragen“ mit der Kommune schon ausgewählt,
  - englische Fassung.
