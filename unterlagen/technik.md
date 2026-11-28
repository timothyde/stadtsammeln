# Mitmach-Challenge: Technisches Konzept

**Stand:** 28.11.2026

Ergänzt das [Gamification-Konzept](konzept.md). Die Spielregeln stehen dort, hier steht, wie sie gebaut werden. Was sich durch die Technik am Gamification-Konzept ändert, steht unter „Abweichungen“. Alle Zahlen sind wie dort Startwerte.

## Auf einen Blick

- **Zwei native Apps, iOS zuerst** (Swift und SwiftUI), Android danach (Kotlin und Compose). Beide bleiben dünn: Sie schicken Standort, Foto und Antworten, alles andere entscheidet der Server. Dadurch können zwei Codebasen bei den Regeln nicht auseinanderlaufen.
- **Supabase als Server:** Postgres mit PostGIS, anonyme Anmeldung, Realtime, Speicher für Fotos, Edge Functions, EU-Region Irland.
- **Challenges sind Daten.** Gebiet, Zeitraum und Regeln stehen je Challenge in der Datenbank. Ein Admin legt sie in der App an, einen Kurztest vor Ort in ein paar Minuten.
- **Live:** eigene Kacheln und die des Teams sofort, fremde nach Ende der Runde, „gerade aktiv“ als Zahl.
- **Erster Meilenstein:** ein Kurztest beim Retreat am Sonntag, 29.11.2026, in Werne.

## Begriffe

- **Challenge:** ein Zeitraum mit Gebiet und Regeln, etwa die Testrunde Köln, ein Kurztest vor Ort oder später die 21 Tage einer Kommune. Im Gamification-Konzept heißt das „Zeitraum“.
- **Runde:** ein Sammelgang, wie der Knopf in der Mitte des Prototyps.
- **Kachel:** eine H3-Zelle in Auflösung 10 im Gebiet einer Challenge.
- **Wertung:** eine Kachel, die eine Person an einem Tag gewertet hat, mit ihren Punkten.

Bezeichner im Code sind englisch (`challenge`, `round`, `tile`, `score`), damit Postgres, die API und Swift ohne Sonderzeichen auskommen. Texte in der App und Unterlagen sind deutsch.

## Abweichungen vom Gamification-Konzept

Entschieden am 28.11.2026:

1. **Native Apps statt Web-App.** Abschnitt 8 hatte native Apps unter „Bewusst nicht“ und „Später“. Wachhalten und Tastensperre der Web-App entfallen, die Aufzeichnung läuft mit gesperrtem Bildschirm weiter (löst EN-8).
2. **Kein Zeitdruck durchs Retreat.** Ziel ist gleich die vollständige App. Die Abbruchregel aus Abschnitt 8 gilt weiter für jede öffentliche Challenge. Der Kurztest am Sonntag ist keine: Mit dabei sind nur Teilnehmende des Retreats mit Einladungscode und ihrer Zustimmung, danach wird die Challenge samt allen Daten gelöscht.
3. **Anonyme Konten zählen voll.** Punkte zählen ohne E-Mail-Adresse. Eine Adresse verknüpft man nur, um das Konto auf ein neues Gerät mitzunehmen. Die Kontogrenzen aus Abschnitt 4 (E-Mail ohne Plus-Zusatz, drei Konten je IP-Adresse) entfallen. Mehrfachkonten nimmt das Projekt in Kauf (BT-9), weil es ohnehin auf Freiwilligkeit setzt. Die Prüfung der Spur bleibt, weil sie auch GPS-Fehler abfängt. Die Frist „24 Stunden für Runden ohne bestätigtes Konto“ entfällt, Strecken gelten für alle 7 Tage.
4. **Fremde Kacheln erscheinen zeitnah** statt im Tagesstand um 4 Uhr (siehe „Live-Stand“).
5. **Challenges sind konfigurierbar** statt einer festen Testrunde. Die 21 Tage bleiben die Vorlage für Kommunen, die Testrunde Köln ist eine Challenge mit dieser Vorlage.

## Architektur

```
iOS-App (SwiftUI)              Supabase, EU-Region Irland
  Standort (CoreLocation)        Auth: anonym, später E-Mail-Code
  Karte (MapLibre Native)  --->  Postgres + PostGIS: Tabellen, RLS, Regeln als SQL-Funktionen
  Kamera (AVFoundation)          Realtime: Broadcast je Challenge und je Team
  supabase-swift                 Storage: Sackfotos, privat
                                 Edge Function: Challenge anlegen (H3, OpenStreetMap)
                                 pg_cron: Runden beenden, Freigaben, Mitternacht, Löschjobs
Grundkarte: PMTiles aus OpenStreetMap im eigenen Speicher
```

- **Die App schreibt nie direkt in Tabellen.** Gelesen wird über Sichten mit Row Level Security, geschrieben nur über SQL-Funktionen (`security definer`), die `auth.uid()` prüfen.
- **Alle Spielregeln rechnet Postgres:** Kachel, Sammelzeit, Punkte, Teamfarbe, Verblassen. Android baut später nur die Oberfläche nach.
- **Kacheln hängen am H3-Index, gespeichert ist nur ihr Mittelpunkt.** Supabase hat keine H3-Erweiterung (geprüft am 28.11.2026), deshalb findet ein Spurpunkt seine Kachel über den nächsten Mittelpunkt (`order by center <-> point limit 1` über einen räumlichen Index). Bei Sechsecken ist das genau die Kachel, in der der Punkt liegt. Die Verzerrung von H3 macht bei 150 m Zentimeter aus, GPS irrt um 5 bis 10 m. Dafür stehen alle Zellen des Gebiets in der Tabelle, auch gesperrte und unbebaute, sonst rutscht ein Punkt aus einer Lücke in die Nachbarkachel. H3 braucht nur das Anlegen einer Challenge (h3-js), Umrisse nur die Karte.
- **Realtime brauchen nur zwei Dinge:** die Teamkarte und die Freigabe fremder Wertungen. Alles andere holt die App beim Öffnen.

## Datenmodell

| Tabelle | Inhalt | Frist |
|---|---|---|
| `challenge` | Name, Gebiet (Polygon), Start, Ende, Zeitzone, `rules` (JSON, siehe Vorlagen), Sichtbarkeit (öffentlich oder mit Einladungscode), Status (Entwurf, läuft, beendet), OSM-Stand | |
| `tile` | Challenge, H3-Index (Schlüssel), Mittelpunkt, Lagefaktor, Name, spielbar (nein bei gesperrten und unbebauten Zellen). Statisch, unter ODbL. Alle Spieldaten hängen an Challenge und H3-Index | mit der Challenge |
| `tile_state` | Topf (Wert und seit wann er wächst), zuletzt gewertet, Teamfarbe, Stand für fremde Augen | mit der Challenge |
| `profile` | Pseudonym, Personenrangliste ja, nein oder offen, Rolle (Spieler, Admin), „mindestens 16“ bestätigt am | Konto |
| `team`, `team_member` | Team je Challenge mit Farbe und Beitrittscode, dazu automatisch das offene Team; Mitglieder mit Rolle, seit, bis | Konto bzw. Challenge |
| `round` | Person, Team, Start, Ende mit Grund, Status (läuft, wartet auf Foto, zählt, zählt nicht), Säcke, Wohin, Fotopfad | Konto |
| `track_point` | Runde, Serverzeit, Gerätezeit, Ort, Genauigkeit, Kachel, simuliert | 7 Tage |
| `collect_minute` | Person, Team, Kachel, Minute; eine Zeile je Minute mit Sammelzeit | 35 Tage, danach Summen ohne Ort |
| `score` | Kachel, Person, Team, Runde, Tag, Grundwert, Topf, Lagefaktor, Punkte, gültig (erst mit Sackfoto), fest (ab Mitternacht) | 35 Tage, danach Summen ohne Ort |
| `report` | Gegencheck: Kachel, Person, Zeit, Foto, wirksam | Foto bis zur Entscheidung |
| `badge` | Person, Abzeichen, Stufe, seit | Konto |
| `admin_log` | wer, wann, was, Begründung (DB-10) | 12 Monate |

Sichten für die App: `map_own` (eigene Kacheln der letzten 15 Tage, mit Rand), `map_team`, `map_public` (verzögert, Teamfarbe nur ab Mindestgröße), `ranking_team`, `ranking_person` und `challenge_header` (Anteil gepflegt, Tage übrig, eigener Platz).

Rechenregeln, die keinen eigenen Job brauchen:

- **Topf** zum Zeitpunkt t: `min(pot_max, Basis + pot_step × (t − seit) / pot_interval)`. Zum Start der Challenge Basis 15, nach einer Wertung 0, nach einer wirksamen Meldung 2.
- **Verblassen** ergibt sich aus „zuletzt gewertet“: bis `fade_strong` kräftig, bis `fade_open` blass, danach offen.
- **Teamfarbe** ist das selbst angelegte Team mit den meisten verschiedenen Minuten in `collect_minute` im Fenster `team_window`, neu gerechnet bei jeder Wertung der Kachel.

## Ablauf einer Runde

1. **Start:** `start_round(challenge)` prüft Zeitraum, Teilnahme und dass keine andere Runde läuft.
2. **Aufzeichnen:** Die App liest den Standort alle paar Sekunden (`CLLocationUpdate.liveUpdates` mit `CLBackgroundActivitySession`, ab iOS 17). Die Freigabe „Beim Verwenden“ reicht, weil die Runde im Vordergrund startet, nach „Immer“ fragt die App nie. Simulierte Standorte markiert sie (`sourceInformation.isSimulatedBySoftware`).
3. **Senden:** Alle 30 Sekunden geht ein Stapel an `send_track(round, device_now, points)`. Ohne Netz puffert die App bis 15 Minuten. Der Server rechnet die Gerätezeit über den Versatz zur eigenen Uhr um und verwirft, was älter als 15 Minuten ist.
4. **Werten:** Der Server ordnet die Punkte Kacheln zu, rechnet Tempo und Sammelzeit nach Abschnitt 2 (0,5 bis 4 km/h, Stillstand bis drei Minuten eingeschlossen, nie über 6 km/h) und schreibt Sammelminuten. Erreicht eine Person in einer Kachel an dem Tag die Mindestzeit, entsteht eine Wertung: Grundwert plus Topf mal Lagefaktor, dann ist der Topf leer und die Teamfarbe neu gerechnet. Die Antwort enthält, was die App anzeigt: Kachel mit Name, Minuten heute, Topf, gerade gewertet.
5. **Ende:** `end_round(round)`, sonst beendet ein Job die Runde nach 20 Minuten Stillstand oder drei Stunden.
6. **Abschluss:** Die App lädt das Sackfoto hoch (`bags/<challenge>/<round>.jpg`, nur in den eigenen Pfad) und ruft `finish_round(round, bags, destination)`. Erst dann werden die Wertungen der Runde gültig und zählen für Team und Ranglisten, bis dahin sieht man sie selbst als vorläufig. Ohne Foto bis Mitternacht fallen sie weg, und der Server rechnet die Kacheln neu.
7. **Mitternacht:** Ein Job teilt Töpfe, wo Personen gleichzeitig in einer Kachel gesammelt haben (Abschnitt 3), und schreibt die Punkte fest.

## Live-Stand

Im Gamification-Konzept sieht man die eigenen Kacheln und die des eigenen Teams schon live, den Fortschritt während des Tages also. Nur fremde Teams standen im Tagesstand um 4 Uhr. Neu erscheint auch fremde Aktivität zeitnah, ohne dass jemand eine einzelne Person in Echtzeit verfolgen kann:

- **Eigene Kacheln:** sofort, aus den Antworten von `send_track`.
- **Eigenes Team:** sofort über den privaten Realtime-Kanal `team:<id>` (Broadcast aus der Datenbank, per RLS nur für Mitglieder). Wer im Team welche Kachel gewertet hat, steht wie bisher nirgends.
- **Fremde Teams und die Karte ohne Konto:** Eine Wertung erscheint, sobald die Runde beendet ist, frühestens 30 Minuten nach der Wertung (`foreign_delay`). Ein Job gibt fällige Wertungen jede Minute frei und meldet sie auf dem Kanal `challenge:<id>`. Farbe und Name zeigen nur Teams ab fünf Mitgliedern, sonst steht dort „gepflegt“, wie bisher.
- **Gerade aktiv:** als Zahl je Challenge, später je Stadtteil, ab drei Personen (`active_min`), etwa „In Ehrenfeld sammeln gerade 5“. Daran sieht man, wo etwas los ist, aber nicht, wer wo steht.
- Der Tagesstand um 4 Uhr bleibt für offene Daten und API.

**Warum verzögert:** Eine fremde Kachel, die live die Farbe wechselt, verrät, dass dort seit zehn Minuten jemand steht, oft allein und nahe der eigenen Wohnung. Im Kurztest kennen sich alle, dort steht alles auf sofort.

## Challenge anlegen

- **Admins** sind Profile mit der Rolle Admin, gesetzt per SQL, laut Abschnitt 4 mindestens zwei benannte Personen.
- **In der App**, nur für Admins: Name, Gebiet als Kreis um den eigenen Standort oder einen Punkt auf der Karte (300 m bis 5 km), Start und Ende, Vorlage und Sichtbarkeit. Einzelne Werte der Vorlage lassen sich überschreiben. Danach zeigt die App die Kacheln zur Vorschau, mit „Starten“ beginnt die Challenge (oder zur Startzeit).
- **Edge Function `create_challenge`:** rechnet die H3-Zellen des Gebiets (h3-js, `polygonToCells`), holt über die Overpass-API aus OpenStreetMap Flächennutzung, Orte für den Lagefaktor und Namen, für Kommunen zum Stand eines Datums (`[date:…]`), markiert unbebaute Zellen als nicht spielbar (Abschnitt 2), benennt die Kacheln nach der Regel aus „Entschieden nach dem Prototyp“, schreibt `tile` mit allen Zellen und `tile_state` mit dem Starttopf. Die Umrisse der spielbaren Kacheln legt sie einmal als GeoJSON in den Speicher, nur für die Karte.
- **Für ganze Städte** läuft derselbe Code als Skript am Rechner (`deno run`, die OSM-Relation der Kommune als Gebiet), weil Overpass und H3 für Köln länger brauchen, als eine Edge Function laufen darf.
- **Löschen:** `delete_challenge` entfernt alles, was an einer Challenge hängt, auch die Fotos. So endet der Kurztest.

**Vorlagen** (`rules` je Challenge, Zeiten in Sekunden):

| Regel | Schlüssel | Kommune, 21 Tage | Kurztest vor Ort |
|---|---|---|---|
| Kacheln | `tiles` | nur bebautes Gebiet | alle im Kreis |
| Mindestzeit je Kachel | `min_tile_seconds` | 10 Minuten | 3 Minuten |
| Topf | `pot_start`, `pot_step`, `pot_interval`, `pot_max` | Start 15, 2 je Tag, höchstens 30 | Start 15, 2 je 10 Minuten, höchstens 30 |
| Verblassen | `fade_strong`, `fade_open` | kräftig 7 Tage, offen nach 15 | kräftig 30 Minuten, offen nach 60 |
| Fenster für die Teamfarbe | `team_window` | 15 Tage | 60 Minuten |
| Runde | `round_min`, `round_max`, `idle_end` | 10 Minuten bis 3 Stunden, Ende nach 20 Minuten Stillstand | 3 Minuten bis 3 Stunden, Ende nach 10 Minuten |
| Tempo | `speed_min_kmh`, `speed_max_kmh` | 0,5 bis 4 km/h | gleich |
| Sackfoto | `photo_required` | Pflicht | Pflicht, damit der Ablauf mitgetestet wird |
| Gegencheck | `report_after` | Konto ab 7 Tagen mit Wertungen an 3 Tagen | sofort |
| Fremde Wertungen sichtbar | `foreign_delay` | nach Rundenende, frühestens nach 30 Minuten | sofort |
| Farbe und Name öffentlich | `public_team_min` | ab 5 Mitgliedern | ab 1 |
| „Gerade aktiv“ | `active_min` | ab 3 Personen | ab 1 |
| Sichtbarkeit | | öffentlich | mit Einladungscode |

## iOS-App

- Swift 6 und SwiftUI, ab iOS 17 (wegen `CLLocationUpdate` und `CLBackgroundActivitySession`).
- Pakete: `supabase-swift` (Auth, Datenbank, Realtime, Speicher) und MapLibre Native. Kein H3 auf dem Gerät: Die Umrisse kommen als GeoJSON aus dem Speicher, die aktuelle Kachel bestimmt die App bis zur nächsten Serverantwort selbst über den nächsten Mittelpunkt.
- `Info.plist`: `NSLocationWhenInUseUsageDescription`, `NSCameraUsageDescription` und der Hintergrundmodus `location`. Während der Runde zeigt iOS die blaue Standortanzeige.
- **Kamera** nur in der App (AVFoundation), kein Zugriff auf die Fotomediathek. Das Bild wird auf 1.200 Pixel und rund 300 KB verkleinert und neu kodiert, damit keine Metadaten wie Ort oder Gerät mitgehen.
- **Mindestzeit erreicht:** Vibration und Ton, bei gesperrtem Bildschirm eine lokale Mitteilung. Später eine Live Activity auf dem Sperrbildschirm mit Kachel und Minuten.
- **Anmeldung:** beim ersten Start `signInAnonymously()`, die Sitzung liegt im Schlüsselbund. „Konto sichern“ verknüpft später eine E-Mail-Adresse per Code.
- **Bildschirme** wie im [Prototyp](../prototyp/): Start (Kopfzeile, Karte, nächster Zug, Team, Serie, verblasst bald), Runde (Karte und Sparansicht), Sackfoto, Wohin, Ergebnis, Team, Ranglisten, Ich, Kachelblatt mit Gegencheck, dazu die erste Nutzung aus Abschnitt 7 und für Admins „Challenge anlegen“.

## Android (danach)

Kotlin mit Jetpack Compose, MapLibre Native, Standort in einem Vordergrunddienst (`foregroundServiceType="location"`), `supabase-kt`. Standort über den `LocationManager` des Systems statt über Google-Dienste, damit die App auch über F-Droid laufen kann. Die Funktionen auf dem Server bleiben dieselben, neu ist nur die Oberfläche.

## Grundkarte

- **Ziel wie in Abschnitt 8:** ein eigener Auszug aus OpenStreetMap als PMTiles im eigenen Speicher, ein ruhiger Kartenstil, damit die Kacheln wirken, mit „© OpenStreetMap-Mitwirkende“. Ob MapLibre Native PMTiles direkt liest, beim Einbau prüfen, sonst liefert ein kleiner Kachelserver aus.
- **Für den Kurztest** reicht übergangsweise OpenFreeMap (kostenlos, ohne Schlüssel). Das ist ein Dienst Dritter und vor einer öffentlichen Challenge zu ersetzen.

## Hosting

**Start in Supabase Cloud**, EU-Region Irland (`eu-west-1`), mit dem Vertrag zur Auftragsverarbeitung von Supabase (entschieden am 28.11.2026). Das Gamification-Konzept verlangt einen Hoster in der EU, Supabase ist aber ein US-Unternehmen mit EU-Region. Vor der ersten öffentlichen Challenge entscheidet die Folgenabschätzung, ob es dabei bleibt oder das Projekt zu Hetzner umzieht.

Damit ein Umzug klein bleibt, liegt alles von Anfang an als Code in `supabase/`: Migrationen, SQL-Funktionen, Edge Functions, Testdaten und Einstellungen. Eingerichtet wird über die Supabase CLI, nicht von Hand im Dashboard. Das Zugangstoken für die CLI liegt in `supabase.key` im Projektordner und kommt nie ins Repository.

**Selbst gehostet bei Hetzner,** falls nötig, ohne Coolify oder andere Verwaltungssoftware:

- Ein Server mit 4 vCPU und 8 GB Arbeitsspeicher (grob 10 bis 20 € im Monat), darauf das offizielle Docker Compose von Supabase mit Postgres, Anmeldung (`ENABLE_ANONYMOUS_USERS=true`), API, Realtime, Speicher und Edge Functions.
- Caddy davor als Reverse Proxy, der die Zertifikate selbst holt.
- Sackfotos und Backups in Hetzners Object Storage (S3-kompatibel): Der Speicherdienst von Supabase schreibt die Fotos direkt dorthin, ein Cron-Job legt nachts einen `pg_dump` daneben. Dazu kommen die Server-Backups von Hetzner.
- Compose, Caddyfile und Cron-Job liegen als Dateien unter `hosting/` im Repository. Migrationen spielt `supabase db push --db-url …` ein wie in der Cloud, Edge Functions kopiert ein CI-Job auf den Server, weil `supabase functions deploy` nur für die Cloud geht.
- **Pflege:** etwa monatlich ein Supabase-Update nach Lesen der Änderungen, Sicherheitsupdates per `unattended-upgrades`, eine Ausfallüberwachung und einmal im Quartal ein Backup zur Probe zurückspielen. Grob ein bis zwei Stunden im Monat.
- **Gegenüber der Cloud fehlen** das Zurückspringen auf einen beliebigen Zeitpunkt und das Dashboard für Logs und Nutzung.
- **Umzug:** Dump der Datenbank einspielen, Fotos kopieren, in den Apps Adresse und Schlüssel tauschen.

Coolify lohnt sich erst bei mehreren Diensten oder Projekten. Für einen Server ist es eine weitere Software, die selbst Updates und 1 bis 2 GB Arbeitsspeicher braucht.

## Betrieb und Datenschutz

- **Anmeldung:** Supabase begrenzt anonyme Anmeldungen je IP-Adresse (Standard 30 je Stunde). Im WLAN einer Veranstaltung hängen alle an einer Adresse, für neun Leute reicht das, für größere Aktionen hochsetzen. E-Mail-Codes brauchen einen eigenen Versanddienst in der EU, der eingebaute von Supabase ist nur für Tests gedacht.
- **Löschjobs** per pg_cron nach der Fristentabelle in Abschnitt 4 mit den Änderungen oben.
- **Logs:** Spurpunkte gehen im Body, nie in der URL, und Funktionen schreiben keine Koordinaten ins Log.
- **Admin-Skript** aus Abschnitt 4 als SQL-Funktionen, die nur Admins aufrufen können, jeder Aufruf mit Begründung in `admin_log`.
- **Kosten:** Supabase Free genügt für den Kurztest, pausiert aber nach einer Woche ohne Nutzung, ab der Testrunde Pro für 25 $ im Monat. Dazu das Apple-Entwicklerkonto (99 $ im Jahr) und für Android einmalig 25 $ bei Google Play.

## Verteilung

- **Sonntag:** Am schnellsten installiert Xcode die App direkt auf die iPhones der Teilnehmenden, jedes Gerät wird dabei im Entwicklerkonto registriert. TestFlight für interne Tester braucht keine Prüfung durch Apple, setzt aber voraus, dass alle als Nutzer im App-Store-Connect-Team stehen. Ein öffentlicher TestFlight-Link braucht eine Beta-Prüfung, die beim ersten Build bis zu einem Tag dauern kann.
- **Öffentlich:** App Store nach der Prüfung, Android über Google Play und F-Droid.

## Fahrplan

**Kurztest am Sonntag:**

- Supabase-Projekt `stadtsammeln` (Irland, steht seit 28.11. mit anonymer Anmeldung, PostGIS und pg_cron), per CLI eingerichtet, Schema mit `challenge`, `tile`, `tile_state`, `profile`, `team`, `round`, `track_point`, `collect_minute` und `score`, dazu die Funktionen für Start, Spur, Ende und Abschluss.
- `create_challenge` für einen Kreis mit allen Kacheln, Namen und Lagefaktor aus Overpass.
- App: Start mit Karte und Kopfzeile, Runde mit Ring, Sackfoto, Wohin, Ergebnis, Team per Code, Ranglisten und „Challenge anlegen“. Teamkarte live, alles andere beim Öffnen.
- Noch nicht: Gegencheck, Topf teilen, Abzeichen, E-Mail, eigene Grundkarte.

**Vor der ersten öffentlichen Challenge:** die Muss-Liste und Abbruchregel aus Abschnitt 8 (Datenschutzerklärung mit Verantwortlichem, Verträge, Verzeichnis, Risikoabwägung, Löschjobs, Kontolöschung, Melden an Namen), Gegencheck, Topf teilen um Mitternacht, verzögerte fremde Wertungen, eigene Grundkarte, Entscheidung übers Hosting und die Prüfung im App Store.

**Danach:** Android, eine Web-Oberfläche für Kommunen ab der zweiten Kommune (Challenge anlegen, Stadtteilbericht für den Abfallwirtschaftsbetrieb), Bildabgleich der Fotos, Live Activity. App Attest erst, wenn Betrug wirklich zum Problem wird.

## Offen

- **Hosting:** ob es nach der Folgenabschätzung bei Supabase Cloud bleibt oder zu Hetzner geht (siehe „Hosting“).
- **Apple-Entwicklerkonto:** Der Name des Kontos steht im App Store als Anbieter. Das hängt am Verantwortlichen aus den offenen Entscheidungen im Gamification-Konzept.
- **Quellcode:** wo er öffentlich unter AGPL liegt (GitHub oder Codeberg).
- **Name:** `stadtsammeln` ist der Arbeitstitel des Projektordners, einen Produktnamen gibt es noch nicht.
