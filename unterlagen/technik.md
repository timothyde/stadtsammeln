# Mitmach-Challenge: Technisches Konzept

**Stand:** 28.11.2026, Kurztest gebaut (Supabase in der Cloud, Edge Functions, iOS-App; siehe „Gebaut für den Kurztest“), Ring zählt zwischen den Antworten weiter, Kacheln sind regelmäßige Sechsecke statt H3 (siehe „Kachelraster“), Teamminuten zählen nur für die Kachel mit den meisten Sekunden der Minute (siehe „Datenmodell“; beides am 28.11. in die Cloud eingespielt), App sagt „gesäubert“ statt „gepflegt“, Demo-Challenge „AI For Good Retreat Challenge“ (vorher „Demo Werne“) über ganz Werne mit Vorlage „Demo“ in der Cloud, seit 28.11. öffentlich mit Kommune Werne, Challenges für ganze Städte mit `scripts/stadt-challenge.ts`, `max_rows` 10.000 (siehe „Demo-Challenge“), Web-App für Landingpage, Anfragen, Freigabe und die Verwaltung aller Challenges gebaut (Branch `claude/web-app`, siehe „Web-App“ und [web.md](web.md)), iOS-App wie im Prototyp umgebaut mit Erststart ohne Code (siehe „App wie im Prototyp“, Migration `20261128130000_erststart.sql` am 28.11. in die Cloud eingespielt, Prüfungen dort 53 von 53), `admin_end_challenge` beendet nur noch laufende Challenges (siehe „Challenge anlegen“, Vorzeitig beenden; bisher nur lokal), Kacheln auf der Karte unter Straßen und Namen, umkämpfte Kacheln mit wandernden Streifen (siehe „Kacheln in der Grundkarte“)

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
- **Kachel:** ein regelmäßiges Sechseck (Spitze nach Norden, Kante 75 m) im Gebiet einer Challenge, mit dem Schlüssel `q,r`.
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
  Kamera (UIImagePicker)         Realtime: Broadcast je Challenge und je Team
  supabase-swift                 Storage: Sackfotos und Kachelumrisse, privat
                                 Edge Functions: Challenge anlegen (Raster, OpenStreetMap) und löschen
                                 pg_cron: Runden beenden, Freigaben, Mitternacht, Löschjobs
Grundkarte: im Kurztest OpenFreeMap, später PMTiles aus OpenStreetMap im eigenen Speicher
```

- **Die App schreibt nie direkt in Tabellen.** Gelesen wird über Sichten mit Row Level Security, geschrieben nur über SQL-Funktionen (`security definer`), die `auth.uid()` prüfen. Die Tabellen liegen im Schema `game`, das die API nicht freigibt, mit RLS an und ohne Policies. Die Sichten in `public` gehören `postgres`, filtern selbst nach `auth.uid()` und sind `security_barrier`.
- **Alle Spielregeln rechnet Postgres:** Kachel, Sammelzeit, Punkte, Teamfarbe, Verblassen. Android baut später nur die Oberfläche nach.
- **Kacheln hängen am Schlüssel `q,r`, gespeichert ist nur ihr Mittelpunkt.** Ein Spurpunkt findet seine Kachel über den nächsten Mittelpunkt (`order by center <-> point limit 1` über einen räumlichen Index). Bei einem regelmäßigen Sechseckraster ist das genau die Kachel, in der der Punkt liegt, die SQL-Funktion kennt das Raster nicht. Dafür stehen alle Sechsecke des Gebiets in der Tabelle, auch gesperrte und unbebaute, dazu ein Ring darum, sonst rutscht ein Punkt aus einer Lücke in die Nachbarkachel. Das Raster rechnet nur das Anlegen einer Challenge (`supabase/functions/_shared/grid.ts`), Umrisse braucht nur die Karte. Einzelheiten unter „Kachelraster“.
- **Realtime brauchen nur zwei Dinge:** die Teamkarte und die Freigabe fremder Wertungen. Alles andere holt die App beim Öffnen.

## Datenmodell

| Tabelle | Inhalt | Frist |
|---|---|---|
| `challenge` | Name, Gebiet (Polygon), Start, Ende, Zeitzone, `rules` (JSON, siehe Vorlagen), Sichtbarkeit (öffentlich oder mit Einladungscode), Status (Entwurf, läuft, beendet), OSM-Stand | |
| `tile` | Challenge, Kachelschlüssel `tile_key` (`q,r`), Mittelpunkt, Lagefaktor, Name, spielbar (nein bei gesperrten und unbebauten Kacheln). Statisch, unter ODbL. Alle Spieldaten hängen an Challenge und Kachelschlüssel | mit der Challenge |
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

Sichten für die App: `map_own` (eigene Kacheln der letzten 15 Tage, mit Rand), `map_team`, `map_public` (verzögert, Teamfarbe nur ab Mindestgröße), `ranking_team`, `ranking_person` und `challenge_header` (Anteil gesäubert, Tage übrig, eigener Platz).

Rechenregeln, die keinen eigenen Job brauchen:

- **Topf** zum Zeitpunkt t: `min(pot_max, Basis + pot_step × (t − seit) / pot_interval)`. Zum Start der Challenge Basis 15, nach einer Wertung 0, nach einer wirksamen Meldung 2.
- **Verblassen** ergibt sich aus „zuletzt gewertet“: bis `fade_strong` kräftig, bis `fade_open` blass, danach offen.
- **Teamfarbe** ist das selbst angelegte Team mit den meisten verschiedenen Minuten in `collect_minute` im Fenster `team_window`; eine Personenminute zählt dabei nur für die Kachel mit den meisten Sekunden in dieser Minute (bei Gleichstand der kleinere Kachelschlüssel), neu gerechnet bei jeder Wertung der Kachel. Danach zählen verschiedene Minuten je Team und Kachel, mehrere Handys eines Teams in derselben Minute also einmal. Die Regel steht einmal in `game.team_minutes` (läuft mit den Rechten des Besitzers, weil `map_team` sie als eingeloggte Person aufruft) und gilt für `update_owner` (Teamfarbe und „umkämpft“) und `map_team` (`our_minutes`, `other_minutes`). Punkte, Sammelzeit und `my_today` rechnen unverändert mit `sum(seconds)` je Kachel. Eine laufende Minute kann die Kachel noch wechseln; die Farbe folgt bei der nächsten Wertung der Kachel.

## Ablauf einer Runde

1. **Start:** `start_round(challenge)` prüft Zeitraum, Teilnahme und dass keine andere Runde läuft.
2. **Aufzeichnen:** Die App liest den Standort alle paar Sekunden (`CLLocationUpdate.liveUpdates` mit `CLBackgroundActivitySession`, ab iOS 17). Die Freigabe „Beim Verwenden“ reicht, weil die Runde im Vordergrund startet, nach „Immer“ fragt die App nie. Simulierte Standorte markiert sie (`sourceInformation.isSimulatedBySoftware`).
3. **Senden:** Alle `send_interval_seconds` (Kommune 30, Kurztest 15 Sekunden) geht ein Stapel an `send_track(round, device_now, points)`. Ohne Netz puffert die App bis 15 Minuten. Der Server rechnet die Gerätezeit über den Versatz zur eigenen Uhr um und verwirft, was älter als 15 Minuten ist.
4. **Werten:** Der Server ordnet die Punkte Kacheln zu, rechnet Tempo und Sammelzeit nach Abschnitt 2 (0,5 bis 4 km/h, Stillstand bis drei Minuten eingeschlossen, nie über 6 km/h) und schreibt Sammelminuten. Erreicht eine Person in einer Kachel an dem Tag die Mindestzeit, entsteht eine Wertung: Grundwert plus Topf mal Lagefaktor, dann ist der Topf leer und die Teamfarbe neu gerechnet. Die Antwort enthält, was die App anzeigt: Kachel mit Name, Minuten heute, Topf, gerade gewertet.
5. **Ende:** `end_round(round)`, sonst beendet ein Job die Runde nach 20 Minuten Stillstand oder drei Stunden.
6. **Abschluss:** Die App lädt das Sackfoto hoch (`bags/<challenge>/<round>.jpg`, nur in den eigenen Pfad) und ruft `finish_round(round, bags, destination)`. Erst dann werden die Wertungen der Runde gültig und zählen für Team und Ranglisten, bis dahin sieht man sie selbst als vorläufig. Ohne Foto bis Mitternacht fallen sie weg, und der Server rechnet die Kacheln neu.
7. **Mitternacht:** Ein Job teilt Töpfe, wo Personen gleichzeitig in einer Kachel gesammelt haben (Abschnitt 3), und schreibt die Punkte fest.

## Live-Stand

Im Gamification-Konzept sieht man die eigenen Kacheln und die des eigenen Teams schon live, den Fortschritt während des Tages also. Nur fremde Teams standen im Tagesstand um 4 Uhr. Neu erscheint auch fremde Aktivität zeitnah, ohne dass jemand eine einzelne Person in Echtzeit verfolgen kann:

- **Eigene Kacheln:** sofort, aus den Antworten von `send_track`.
- **Eigenes Team:** sofort über den privaten Realtime-Kanal `team:<id>` (Broadcast aus der Datenbank, per RLS nur für Mitglieder). Wer im Team welche Kachel gewertet hat, steht wie bisher nirgends.
- **Fremde Teams und die Karte ohne Konto:** Eine Wertung erscheint, sobald die Runde beendet ist, frühestens 30 Minuten nach der Wertung (`foreign_delay`). Ein Job gibt fällige Wertungen jede Minute frei und meldet sie auf dem Kanal `challenge:<id>`. Farbe und Name zeigen nur Teams ab fünf Mitgliedern, sonst steht dort „gesäubert“, wie bisher.
- **Gerade aktiv:** als Zahl je Challenge, später je Stadtteil, ab drei Personen (`active_min`), etwa „In Ehrenfeld sammeln gerade 5“. Daran sieht man, wo etwas los ist, aber nicht, wer wo steht.
- Der Tagesstand um 4 Uhr bleibt für offene Daten und API.

**Warum verzögert:** Eine fremde Kachel, die live die Farbe wechselt, verrät, dass dort seit zehn Minuten jemand steht, oft allein und nahe der eigenen Wohnung. Im Kurztest kennen sich alle, dort steht alles auf sofort.

## Challenge anlegen

- **Admins** sind Profile mit der Rolle Admin, gesetzt per SQL, laut Abschnitt 4 mindestens zwei benannte Personen.
- **Anfragen über die Web-App** ([web.md](web.md), gebaut, siehe „Web-App“): Jede Person mit Konto (Magic Link, Name, Anschrift, E-Mail) fragt eine Challenge an, als Kommune, Stadtbezirk oder Stadtteil, Postleitzahlgebiet, Kreis oder gezeichnete Fläche. Der Super-Admin prüft und gibt frei, danach legt ein Job auf dem Hetzner-Server sie mit demselben Code wie `scripts/stadt-challenge.ts` an. Dort sieht er auch alle Challenges der Plattform und kann sie vorzeitig beenden, vor dem Start absagen, das Ende verschieben und Name und Sichtbarkeit ändern, Regelwerte nur bis zum Start.
- **In der App**, nur für Admins: Name, Gebiet als Kreis um den eigenen Standort oder einen Punkt auf der Karte (300 m bis 5 km), Start und Ende, Vorlage und Sichtbarkeit. Einzelne Werte der Vorlage lassen sich überschreiben. Danach zeigt die App die Kacheln zur Vorschau, mit „Starten“ beginnt die Challenge (oder zur Startzeit).
- **Edge Function `create_challenge`:** rechnet die Sechsecke des Gebiets (`grid.ts`, Kantenlänge aus `tile_edge_m`), holt über die Overpass-API aus OpenStreetMap Flächennutzung, Orte für den Lagefaktor und Namen, für Kommunen zum Stand eines Datums (`[date:…]`), markiert unbebaute Kacheln als nicht spielbar (Abschnitt 2), benennt die Kacheln nach der Regel aus „Entschieden nach dem Prototyp“, schreibt `tile` mit allen Kacheln und `tile_state` mit dem Starttopf. Die Umrisse der spielbaren Kacheln legt sie einmal als GeoJSON in den Speicher, nur für die Karte.
- **Für ganze Städte** läuft derselbe Code als Skript am Rechner, weil Overpass und das Raster für eine Stadt länger brauchen, als eine Edge Function laufen darf: `scripts/stadt-challenge.ts` (Deno) holt die Stadtgrenze über den amtlichen Gemeindeschlüssel aus OpenStreetMap, nimmt den Ort mit dem Namen der Kommune als Mittelpunkt, rechnet mit `grid.ts` und `osm.ts` die Kacheln mit Mittelpunkt in der Grenze (dazu ein nicht spielbarer Rand) und legt die Challenge über `admin_create_challenge` mit dem Token eines Admins an, die Grenze als `area`. `radius_m` ist dann nur der Kartenausschnitt der App: größter Abstand vom Mittelpunkt zur Grenze, höchstens 5 km (Prüfung in der Tabelle). Bei Städten, die weiter reichen, schneidet der erste Ausschnitt den Rand ab. Mit `--probe` rechnet es nur. Für Werne (05978040) dauert das gut eine Minute, die meiste Zeit fragt es Overpass.
- **Löschen:** Die Edge Function `delete_challenge` entfernt zuerst Sackfotos und Umrisse über die Storage-API (per SQL lässt Supabase keine Dateien löschen), dann ruft sie die SQL-Funktion `delete_challenge`, die alles Übrige per Kaskade löscht und vorher prüft, dass der Speicher leer ist. So endet der Kurztest.
- **Overpass** wird bei zwei Servern parallel gefragt (maps.mail.ru und overpass-api.de) und nach 30 Sekunden abgebrochen. Dann entstehen die Kacheln trotzdem, alle spielbar, mit Faktor 1,0 und Namen aus Richtung und Abstand („Nordost, 250 m“). Overpass braucht nur das Anlegen, nie das Spiel.
- **Bebaut** heißt vorerst: Der Mittelpunkt liegt in einer Wohn-, Gewerbe-, Handels-, Dorfanger-, Freizeit-, Kirchen-, Schul- oder Baufläche, einer Freizeitanlage (Park, Spielplatz, Platz) oder einer Fläche mit `amenity`, oder die Kachel enthält mindestens 100 m benannte Straße. Gesperrte Flächen, Autobahnen und Gleise gehen vor. Gilt nur für `tiles = built`, der Kurztest nimmt alle Kacheln im Kreis.
- **Gleiche Namen** bekommen die Himmelsrichtung vom Mittelpunkt („· Nord“), liegen zwei in derselben Richtung, zusätzlich den Abstand („, 300 m“).
- **Starten:** `admin_start_challenge` setzt den Start auf jetzt und die Töpfe auf `pot_start`. Ein Ende in der Zukunft bleibt stehen, sonst gilt Start plus `duration_seconds`.
- **Vorzeitig beenden:** `admin_end_challenge` nimmt nur Challenges mit Status „läuft“ an, setzt das Ende auf jetzt und schließt laufende Runden wie zum regulären Ende. Entwürfe, geplante und beendete Challenges lehnt die Funktion mit `hint = 'not_running'` ab. Vorher setzte sie auch geplante auf beendet, dann lag das Ende vor dem Start und die Prüfung `ends_at > starts_at` schlug fehl. Vor dem Start wird abgesagt, also über `delete_challenge` gelöscht (siehe [web.md](web.md), „Challenges verwalten“). Maßgeblich ist der Status. Ist die Startzeit gerade erreicht, läuft die Challenge erst, wenn `game.tick` sie umstellt (höchstens eine Minute). Die App zeigt „Beenden“ ohnehin nur bei laufenden.

**Vorlagen** (`rules` je Challenge, Zeiten in Sekunden):

| Regel | Schlüssel | Kommune, 21 Tage | Kurztest vor Ort | Demo |
|---|---|---|---|---|
| Kacheln | `tiles` | nur bebautes Gebiet | alle im Kreis | nur bebautes Gebiet, ganze Stadt |
| Kantenlänge der Kacheln | `tile_edge_m` | 75 m | 75 m | 75 m |
| Mindestzeit je Kachel | `min_tile_seconds` | 10 Minuten | 3 Minuten | 3 Minuten |
| Topf | `pot_start`, `pot_step`, `pot_interval`, `pot_max` | Start 15, 2 je Tag, höchstens 30 | Start 15, 2 je 10 Minuten, höchstens 30 | Start 15, 1 je Tag, höchstens 30 |
| Verblassen | `fade_strong`, `fade_open` | kräftig 7 Tage, offen nach 15 | kräftig 30 Minuten, offen nach 60 | kräftig 3 Tage, offen nach 7 |
| Fenster für die Teamfarbe | `team_window` | 15 Tage | 60 Minuten | 7 Tage |
| Runde | `round_min`, `round_max`, `idle_end` | 10 Minuten bis 3 Stunden, Ende nach 20 Minuten Stillstand | 3 Minuten bis 3 Stunden, Ende nach 10 Minuten | wie Kurztest |
| Tempo | `speed_min_kmh`, `speed_max_kmh` | 0,5 bis 4 km/h | gleich | gleich |
| Sackfoto | `photo_required` | Pflicht | Pflicht, damit der Ablauf mitgetestet wird | Pflicht |
| Gegencheck | `report_after` | Konto ab 7 Tagen mit Wertungen an 3 Tagen | sofort | sofort |
| Fremde Wertungen sichtbar | `foreign_delay` | nach Rundenende, frühestens nach 30 Minuten | sofort | sofort |
| Farbe und Name öffentlich | `public_team_min` | ab 5 Mitgliedern | ab 1 | ab 3 |
| „Gerade aktiv“ | `active_min` | ab 3 Personen | ab 1 | ab 1 |
| Sichtbarkeit | `visibility` | öffentlich | mit Einladungscode | mit Einladungscode |
| Dauer ohne festes Ende | `duration_seconds` | 21 Tage | 4 Stunden | 35 Tage (14 zurück, 21 voraus) |
| Topf nach einer Wertung | `pot_after_score` | 0 | 0 | 0 |
| Topfstufen auf der Karte | `pot_level_ratios` | ab 40 und 80 % von `pot_max` | gleich | gleich |
| Lagefaktor | `location_counts`, `location_factors` | ab 3 Orten ×1,5, ab 10 ×2 | gleich | gleich |
| Stillstand, Lücke, Genauigkeit | `still_max_seconds`, `gap_max_seconds`, `accuracy_max_m` | 3 Minuten, 2 Minuten, 50 m | gleich | gleich |
| Simulierte Standorte zählen | `simulated_counts` | nein | ja, für den Simulator | ja |
| Sammelzeit je Tag | `daily_max_seconds` | 4 Stunden | gleich | gleich |
| Puffer und Sendetakt | `track_buffer_seconds`, `send_interval_seconds` | 15 Minuten, 30 Sekunden | 15 Minuten, 15 Sekunden | 15 Minuten, 15 Sekunden |
| Säcke | `bags_max`, `bags_hint_min` | bis 3, Hinweis ab 2 | gleich | gleich |
| Umkämpft | `contested_ratio` | ab 67 % der Minuten des Besitzers | gleich | gleich |
| Teamwechsel | `team_changes_max` | 1 | 3 | 3 |
| Teamfarben nur einmal | `unique_team_colors` | nein | ja | ja |
| Fremde erst nach Rundenende | `foreign_after_round_end` | ja | nein | nein |
| OSM-Stand | `osm_date` | 1.11.2026 | aktuell | aktuell |

„Demo“ ist die Vorlage für die Demo-Challenge (siehe „Demo-Challenge“): eine Karte, die nach laufendem Spiel aussieht und einige Tage nach dem Auffrischen lebendig bleibt. Das Gebiet ist wie bei einer Kommune die Stadtgrenze mit nur bebauten Kacheln, angelegt mit `scripts/stadt-challenge.ts`. Sie steht nicht in `game.rule_template` (das bräuchte eine Migration), sondern als Überschreibungen der Vorlage `kurztest` in `supabase/demo/rules.json`; in `challenge.template` steht deshalb `kurztest`. Kräftig 3 Tage, offen nach 7 und das Fenster von 7 Tagen tragen die Reviere über Tage, der Topf mit 1 je Tag hält offene Kacheln nach dem Verblassen klein und lässt unberührte bis 30 wachsen. `public_team_min` 3 entspricht dem kleinsten Demo-Team.

## Web-App

Stand 28.11.2026. Gebaut auf Branch `claude/web-app` nach [web.md](web.md), lokal gegen das lokale Supabase von Ende zu Ende geprüft, nichts in der Cloud.

- **Datenbank:** Migrationen `20261128150000` bis `20261128150500`. Tabellen `organizer`, `challenge_request`, `admin_log` und die Mail-Warteschlange `mail_outbox` im Schema `game`, an `challenge` Kommune mit Gemeindeschlüssel, ein öffentlicher Hinweis und der genannte Veranstalter (`host_name`). Schreiben nur über Funktionen, Lesen über Sichten mit RLS, wie in der App. Admins nach Art der Sitzung (`game.admin_via`): `web` mit bestätigtem zweitem Faktor, `mfa` mit Faktor, aber ohne Bestätigung, `app` ohne Faktor. Die Funktionen der Web-App verlangen `web`; Admins mit Faktor brauchen ihn auch in der App. Fristen und Löschregeln aus `web.md` als pg_cron-Job (`game.web_retention`).
- **Anlege-Job** `jobs/anlegen/` (Deno, mit dem Dienstschlüssel): holt Anfragen über `job_next_request`, rechnet die Vorschau (`preview`), legt nach der Freigabe die Challenge mit `grid.ts` und `osm.ts` an (`create`) und lädt die Umrisse in den Speicher (`tiles`). Fehler stehen über `job_fail` an der Anfrage. Er verschickt auch die Mails aus der Warteschlange per SMTP (`SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `SMTP_SECURE`, `MAIL_FROM`). `deno task start` läuft dauerhaft, `deno task once` einmal, `deno task test` und `deno task check` prüfen.
- **Web-App** `web/` (SvelteKit 2 mit Svelte 5, `adapter-node`, Supabase über `@supabase/ssr` mit Sitzung im Cookie): Seiten in [web.md](web.md) unter „Umsetzung“. Karte mit MapLibre und eigener Grundkarte als PMTiles (`web/static/karte/`, README dort), Zeichnen mit Terra Draw, Schriften lokal über `@fontsource`. Gemeindeverzeichnis für die Suche in `web/src/lib/server/gemeinden.json`. Umgebung in `web/.env.example`. `npm run dev`, `npm run check`, `npm test`.
- **Prüfungen:** `supabase/checks/web_flow.sql` (56 Prüfungen: Kontaktdaten, Anfrage, Fehler und Warnungen, Freigabe nur mit `aal2`, Job, Anlegen, Ändern, Beenden, Löschen, Mails, Sichten als Veranstalter und anonym) und `web_retention.sql` (10 Prüfungen zu Fristen und Löschregeln), beide in einer Transaktion mit Rollback, lokal wie `scoring.sql`. Dazu 18 Tests der Web-App mit Vitest.
- **Lokal einspielen:** `supabase migration up --local` scheitert, solange im lokalen Verlauf Versionen anderer Branches stehen, die im Worktree fehlen (zuletzt `20261128130000` und `20261128140000`). Dann die Dateien per `psql` im Container einspielen und die Version in `supabase_migrations.schema_migrations` vermerken.
- **Lokale Mails:** Die lokalen Mailvorlagen enthalten nur den Link, nicht den Code. In der Cloud braucht die Vorlage `{{ .Token }}` (siehe `hosting/README.md`).
- **Nicht in der Cloud:** Migrationen, Edge Function und Auth-Einstellungen (Site-URL, Weiterleitung, SMTP, TOTP) sind dort nicht eingespielt. Das braucht Timothys OK.

## iOS-App

- SwiftUI ab iOS 17 (wegen `CLLocationUpdate` und `CLBackgroundActivitySession`), Swift-6-Compiler im Sprachmodus 5. Das Projekt entsteht mit XcodeGen aus `ios/project.yml`, das erzeugte `Stadtsammeln.xcodeproj` liegt mit im Repository.
- Pakete: `supabase-swift` (Auth, Datenbank, Realtime, Speicher, Functions) und MapLibre Native, Grundkarte im Kurztest der Stil „positron“ von OpenFreeMap. Keine Rasterlogik auf dem Gerät: Die Umrisse kommen als GeoJSON aus dem Speicher (Eigenschaft `tile_key`). Welche Kachel gerade zählt, sagt nur der Server in der Antwort von `send_track`, die App rechnet nichts nach.
- **Ring zwischen zwei Antworten:** Damit die Uhr nicht im Sendetakt springt, zählt die Anzeige ab der letzten Antwort sekundenweise weiter. Das tut sie nur, wenn der Server beim letzten Stapel Sammelzeit gutgeschrieben hat (also nicht bei Stillstand, schlechter Genauigkeit oder außerhalb), höchstens bis kurz nach der nächsten erwarteten Antwort, und vor der Wertung bleibt sie eine Sekunde unter der Mindestzeit stehen. Jede Antwort setzt den Stand neu. Fehlen nur noch wenige Sekunden bis zur Mindestzeit, schickt die App den nächsten Stapel gleich danach statt erst im Takt, damit die Wertung ohne Wartezeit kommt. Gezählt und gewertet wird weiter nur auf dem Server.
- **Kacheln auf der Karte** sind regelmäßige Sechsecke, so wie sie der Server aus dem Raster zeichnet; Grenze auf der Karte und Zuordnung auf dem Server stimmen überein. Bis zur Umstellung auf das eigene Raster waren es H3-Zellen, in Werne mit Kanten von 68 bis 75 m und Innenwinkeln von 115° bis 124°, schräg zur Nordrichtung. Hervorgehobene Ränder (gewählt, umkämpft) liegen in einer eigenen Ebene über den weißen, damit Nachbarn sie nicht überdecken.
- **Kacheln in der Grundkarte** (`TileMapView`, seit 28.11.2026) liegen wie eine Flächennutzung: die Fläche über den Gebäuden und unter den Straßen, damit man sieht, welche Straßen zu einer Kachel gehören, die Ränder über den Straßen, alle Namen (Orte, Stadtteile, Straßen, Gewässer) obendrauf. Vorher lagen die Kacheln ganz oben und verdeckten die Namen. Die Ebenen erkennt die App an Typ und Quellebene des Stils (`building`, `transportation`, Symbolebenen), nicht an ihren Namen; ein eigener Stil für die PMTiles muss deshalb dem Schema von OpenMapTiles folgen. Hell bekommen alle Namen einen weißen Halo und die Fläche 75 % Deckkraft (vorher 62 %, als die Straßen noch durchscheinen mussten). Dunkel (Runde) sind Straßen und Wege zart weiß (16 %) statt fast schwarz und die Namen weiß mit dunklem Halo. Hausnummern und POI-Symbole haben beide Stile von OpenFreeMap nicht. Die Quellenangabe („i“) steht unten rechts, das MapLibre-Logo unten links. Umkämpfte Kacheln tragen auf der hellen Karte diagonale Streifen in Amber, die wandern: langsam, wenn das eigene Team führt, schnell, wenn ein anderes führt (aus `ourMinutes` und `otherMinutes` von `map_team`, wie im Kachelblatt). Die Streifen sind ein Füllmuster aus 28 Bildern, ein Display-Link tauscht das Bild unter gleichem Namen (24 Bilder je Sekunde), dadurch wird nichts neu gesetzt und die Namen bleiben ruhig. In der Runde (dunkel) und bei „Bewegung reduzieren“ stehen die Streifen still; im Simulator kostet die Bewegung etwa 10 bis 25 % CPU, auf dem Gerät noch nicht gemessen.
- **Verbindung:** `scripts/ios-config.sh` schreibt Adresse und anon-Schlüssel in `ios/Config/Secrets.xcconfig` (nicht im Repository), mit `lokal` für das lokale Supabase.
- `Info.plist`: `NSLocationWhenInUseUsageDescription`, `NSCameraUsageDescription` und der Hintergrundmodus `location`. Während der Runde zeigt iOS die blaue Standortanzeige.
- **Kamera** nur in der App (`UIImagePickerController` mit Quelle Kamera), kein Zugriff auf die Fotomediathek. Das Bild wird auf 1.280 Pixel und höchstens 900 KB verkleinert und neu gezeichnet, damit keine Metadaten wie Ort oder Gerät mitgehen. Im Simulator gibt es ein Ersatzbild.
- **Mindestzeit erreicht:** Vibration und der Hinweis „Kachel gewertet · +N“, sobald der Server die Wertung meldet. Noch nicht gebaut: Ton, lokale Mitteilung bei gesperrtem Bildschirm, später eine Live Activity.
- **Anmeldung:** beim ersten Start `signInAnonymously()`, die Sitzung liegt im Schlüsselbund. „Konto sichern“ verknüpft später eine E-Mail-Adresse per Code.
- **Bildschirme** wie im [Prototyp](../prototyp/): Erststart, Start (Kopfzeile, Karte, nächster Zug, Team, Serie, verblasst bald), Runde (Karte und Sparansicht), Sackfoto, Wohin, Ergebnis, Team, Ranglisten, Ich, Kachelblatt mit Gegencheck und für Admins „Challenge anlegen“. Was davon wie gebaut ist und wo die App vom Prototyp abweicht, steht unter „App wie im Prototyp“.

## Kachelraster

Entschieden am 28.11.2026, abgelöst H3 Auflösung 10. Timothy wollte regelmäßige Sechsecke: H3 verzerrt wegen der Projektion auf das Ikosaeder, in Werne waren die Kanten 68,1 bis 74,9 m lang und die Innenwinkel 115,0° bis 124,4°.

- **Ebene:** eine transversale Mercator-Projektion auf dem WGS-84-Ellipsoid, Ursprung und Mittelmeridian im Mittelpunkt der Challenge, Maßstab 1 dort (Krüger-Reihe, `supabase/functions/_shared/grid.ts`). Sie ist winkeltreu, der Maßstab weicht im Umkreis von 5 km um weniger als 1e-6 ab. Eine einfache Umrechnung mit festem Kosinus der Breite hätte bei 5 km Radius 5 % Maßstabsfehler gehabt, UTM 32N dreht das Raster gegen Nord (Meridiankonvergenz) und hat 0,03 % Maßstabsfehler. Die Implementierung stimmt auf 4 Nanometer mit PROJ überein (Vergleich mit `ST_Transform` in PostGIS über ±5 km).
- **Sechsecke:** Spitze nach Norden, Mittelpunkte bei `x = Kante · √3 · (q + r/2)` nach Osten und `y = Kante · 1,5 · r` nach Norden. Das Sechseck `0,0` liegt genau im Mittelpunkt der Challenge. Eine Kachel gehört zu allen Punkten, die ihrem Mittelpunkt näher liegen als jedem anderen (Rundung in Würfelkoordinaten).
- **Größe:** Kante 75 m, also 1,46 Hektar, 130 m zwischen zwei Mittelpunkten und 150 m von Ecke zu Ecke, wie im Gamification-Konzept und ähnlich H3 Auflösung 10 (1,5 Hektar). Die Größe steht als Regel `tile_edge_m` in `challenge.rules` (Vorlagen, überschreibbar). Erlaubt sind 30 bis 300 m und höchstens 12.000 Kacheln mit Ring.
- **Schlüssel:** Text `q,r` (axiale Koordinaten), eindeutig je Challenge, alle Tabellen tragen die `challenge_id`. Die Spalte heißt `tile_key` statt `h3`, in Tabellen, Sichten, RPC-Antworten, Realtime-Nutzdaten und in der App (`tileKey`). Das Umbenennen kostete eine Migration, die die betroffenen Funktionen unverändert neu anlegt (`20261128120000_tile_grid.sql`), und ein paar Zeilen in der App. Gewählt, weil `h3` im Code sonst dauerhaft in die Irre führt; nach dem Kurztest werden alle Daten gelöscht, jetzt ist der billigste Zeitpunkt. Die Bedingung `tile_key ~ '^-?[0-9]+,-?[0-9]+$'` ist `not valid` angelegt, damit alte H3-Zeilen bleiben dürfen, und wird gleich geprüft, wenn keine mehr da sind.
- **Zuordnung in SQL:** `send_track` nimmt den nächsten Mittelpunkt innerhalb von `1,2 × tile_edge_m` (bei 75 m: 90 m, wie vorher). Der Umkreis eines regelmäßigen Sechsecks ist genau die Kantenlänge, jeder Punkt in einer Kachel liegt also höchstens 75 m von ihrem Mittelpunkt entfernt; der Rest ist Spielraum. Weiter weg heißt außerhalb des Gebiets.
- **Nachweis** (Skript außerhalb des Repositorys, am Landhaus mit 500 m Radius, 85 Kacheln, Geodäsie von PostGIS): Kanten 75,000 bis 75,000 m, Innenwinkel 120,000° bis 120,000°. H3 am selben Ort: Kanten 68,13 bis 74,85 m, Winkel 114,98° bis 124,40°. Von 20.000 Zufallspunkten im Kreis weichen 24 (0,12 %) vom nächsten Mittelpunkt in `<->` ab, alle liegen weniger als 6 cm von einer Kante, weil PostGIS' `<->` auf der Kugel rechnet statt auf dem Ellipsoid; nach der Geodäsie auf dem Ellipsoid liegt der eigene Mittelpunkt in allen Fällen näher. Das ist weit unter der GPS-Genauigkeit. Die Rastermathematik prüft dauerhaft `deno test supabase/functions/_shared/grid_test.ts`.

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

Die Web-App läuft schon vor einem Umzug auf so einem Server, mit Caddy, Anlege-Job und eigener Grundkarte als PMTiles, zuerst gegen Supabase Cloud (siehe [web.md](web.md), „Betrieb“). Die Vorlagen dafür liegen in `hosting/` (Docker Compose mit `caddy`, `web` und `job`, Caddyfile, `.env.example`, Ablauf im README dort), noch nicht auf einem Server ausprobiert.

Coolify lohnt sich erst bei mehreren Diensten oder Projekten. Für einen Server ist es eine weitere Software, die selbst Updates und 1 bis 2 GB Arbeitsspeicher braucht.

## Gebaut für den Kurztest

Stand 28.11.2026, nachts. Alles in `supabase/` bis `20261128130000` ist in der Cloud eingespielt, `20261128140000_end_only_running.sql` (`admin_end_challenge` nur für laufende Challenges) und die Migrationen der Web-App ab `20261128150000` bisher nur lokal (siehe „Web-App“).

- **Migrationen** in `supabase/migrations/` (`20261128110000` und `20261128110100` zählen Teamminuten nur für die dominante Kachel, `20261128120000_tile_grid.sql` stellt auf Sechsecke um und übernimmt diese Funktionen mit dem Schlüssel `tile_key`): Schema `game` mit allen Tabellen des Kurztests und den Vorlagen, Regeln als SQL-Funktionen, die RPCs für die App (`confirm_age`, `set_profile`, `join_challenge`, `create_team`, `join_team`, `leave_team`, `start_round`, `send_track`, `end_round`, `finish_round`, `round_result` und die `admin_*`-Funktionen), die Sichten, die Buckets `bags` und `tiles`, die Realtime-Policy und der Job `stadtsammeln-tick` jede Minute.
- **Prüfung der Wertung:** `supabase/checks/scoring.sql` spielt zwei Personen mit künstlichen Koordinaten durch (27 Prüfungen, darunter die Zuordnung an den Kanten eines Sechsecks, der Schlüssel `q,r` und die Teamminuten bei Kachelwechsel, zwei Mitgliedern in einer Minute und zwei Teams um eine Kachel; alles in einer Transaktion mit Rollback), dazu `supabase/checks/team_minutes.sql` (6 Prüfungen zu Teamminuten, Teamfarbe und Teamkarte) und `supabase/checks/end_challenge.sql` (10 Prüfungen zu `admin_end_challenge`: laufende Challenge mit Runde beenden, Entwurf, geplante und beendete mit `not_running`, unbekannte, ohne Adminrechte). Beide lesen die Teamkarte als Rolle `authenticated`, wie die App; als Besitzer fiel in der Cloud nicht auf, dass `game.team_minutes` ohne Rechte-Erhöhung mit „permission denied“ scheitert. Aufruf in der Cloud mit `supabase db query --linked -f supabase/checks/scoring.sql`, lokal mit `docker exec -i supabase_db_stadtsammeln psql -U postgres -f - < supabase/checks/scoring.sql`.
- **Edge Functions** `create_challenge` und `delete_challenge`, beide prüfen das Token selbst über `is_admin()` (`verify_jwt = false` in `config.toml`).
- **Admin werden:** Die Nutzer-ID steht in der App auf dem Beitrittsbildschirm und unter „Ich“. `scripts/admin-setzen.sh <nutzer-id>` setzt die Rolle in der Cloud, `--lokal` im lokalen Supabase, `--zurueck` nimmt sie wieder weg. Ein `admin_log` gibt es noch nicht.
- **Lokal entwickeln:** `supabase start -x studio,imgproxy,vector,logflare,supavisor,mailpit` (Docker; für die Web-App ohne `mailpit`, weil die Anmeldelinks dort ankommen), dann `supabase migration up --local` und `scripts/ios-config.sh lokal`. Der Simulator erreicht das lokale Supabase unter 127.0.0.1. Stolperstein: Liegt in `supabase/.temp/rest-version` eine PostgREST-Version, die es als Image nicht gibt (zuletzt v17.1), bricht `supabase start` ab, dann die Datei für den Start beiseitelegen. Edge Functions lokal mit `supabase functions serve`.
- **Im Simulator durchgespielt** (Cloud, simulierter Spaziergang): anonym anmelden, Alter bestätigen, mit Code beitreten, Admin startet die Challenge, Runde mit Wertung nach 3 Minuten (+21 = Grundwert 5 + Topf 15,7 × 1), Runde beenden, App neu starten und die wartende Runde fortsetzen, Ersatzfoto hochladen, Menge und Wohin samt Hinweis ab zwei Säcken, Ergebnis, Team gründen, Ranglisten. Nicht geprüft: echtes iPhone, Kamera, Hintergrund bei gesperrtem Bildschirm, Realtime zwischen Geräten. Nach der Umstellung auf Sechsecke lief derselbe Ablauf am 28.11. lokal noch einmal durch (Challenge über die lokale Edge Function angelegt, 55 spielbare Sechsecke, Beitritt, Karte, Runde, Wertung nach 3 Minuten mit +21, Sackfoto, Ergebnis); die Migration wurde zusätzlich auf einem Stand mit einer H3-Challenge eingespielt, so wie sie in der Cloud ankommt.
- **Challenge für Sonntag:** „Kurztest Landhaus Holthausen“, 500 m, Vorlage `kurztest`, Ende 29.11. 12:00, als Entwurf ohne Mitglieder. Sie wurde am 28.11. mit Timothys Freigabe in der Cloud durch eine neue Challenge mit Sechsecken ersetzt (85 Kacheln, davon 55 im Kreis spielbar; die erste mit H3-Kacheln wurde über `delete_challenge` gelöscht), nachdem Migration `20261128120000` und `create_challenge` eingespielt waren. Ersteller und Mitgliedschaft des Anlegekontos sind entfernt, niemand ist Admin; wer sie starten will, setzt sich per `scripts/admin-setzen.sh` selbst. Für echte Runden ist dort `simulated_counts` abgeschaltet, nur die Vorlage erlaubt simulierte Standorte fürs Testen im Simulator. Starten in der App unter „Ich“ → Admin → „Jetzt starten“, das feste Ende bleibt.
- **Nicht gebaut** (wie geplant): Gegencheck, Topf teilen um Mitternacht, Abzeichen, E-Mail-Verknüpfung, eigene Grundkarte, Android, `admin_log`, „Gerade aktiv“ in der App, Vorschau der Kacheln vor dem Start.

## Demo-Challenge

Angelegt am 28.11.2026 in der Cloud, damit nach der Verteilung per TestFlight niemand vor einer leeren Karte steht: „AI For Good Retreat Challenge“ (bis 28.11.2026 „Demo Werne“) über ganz Werne wie eine Challenge der Kommune (Stadtgrenze aus OpenStreetMap, Gemeindeschlüssel 05978040, nur bebaute Kacheln), 5.637 Kacheln, davon 1.566 spielbar, Vorlage „Demo“ (siehe Vorlagen). Mittelpunkt ist der Ort Werne, der Kartenausschnitt reicht 5 km weit. Zuerst war die Demo ein Kreis von 1 km um das Landhaus; das sah als Sechseck aus statt wie eine Stadt. Die Sonntags-Challenge bleibt davon unberührt. Am 28.11.2026 auf Timothys Wunsch umbenannt, öffentlich geschaltet und mit `municipality` „Werne“ versehen, damit der Erststart sie per Standort und per Ortssuche findet; der Name enthält den Ort nicht. `scripts/demo.sh anlegen` legt sie so wieder an (Sichtbarkeit über `stadt-challenge.ts`, Kommune aus dessen Ausgabe).

- **Teams:** Grüne Füchse (Grün, 4), Krümelkommando (Magenta, 3), Sack & Pack (Koralle, 6), Lippe-Libellen (Blau, 5), Zangenbande (Lila, 8), dazu vier Einzelne im offenen Team. Türkis, Schiefer und Rot bleiben für echte Teams frei. Drei Demo-Konten haben der Personenrangliste nicht zugestimmt.
- **Beitreten:** mit dem Einladungscode der Challenge ins offene Team, mit einem Teamcode direkt ins Team. Beide zeigt `scripts/demo.sh codes`.
- **Karte:** Grüne Füchse und Krümelkommando haben kleine Reviere am Treffpunkt (dem Landhaus, außerhalb des Orts), die drei nächsten Kacheln dort sind zwischen beiden umkämpft. Die Zangenbande hat die Ortsmitte, Sack & Pack und Lippe-Libellen die dichtesten bebauten Stellen daneben, mit umkämpften Kacheln an ihren Grenzen (zusammen rund zehn, sichtbar nur auf der Teamkarte der beteiligten Teams). Jedes Revier hat einen kräftigen Kern, einen blassen Rand und Lücken. Die vier Einzelnen haben je sechs bis neun gesäuberte Kacheln an weiteren dichten Stellen. Der Rest der Stadt ist offen mit großem Topf, nach dem Verblassen mit kleinem. Gesäubert sind rund 10 % der Stadt. Außerhalb des Orts sind nur Kacheln mit Siedlungsfläche oder mindestens 100 m benannter Straße spielbar; am Landhaus sind das 56 im Umkreis von 1 km, genug für Runden auf den Straßen.
- **Entstehung über die Regelfunktionen:** `supabase/demo/refresh.sql` legt die Reviere aus den Daten fest (Treffpunkt, Mittelpunkt der Challenge, dann nacheinander die Kachel mit den meisten spielbaren Kacheln in 500 m, die mindestens 900 m von allen bisherigen entfernt ist), plant Besuche je Kachel, bündelt sie zu Runden der Demo-Konten (tagsüber, je Person ohne Überschneidung) und spielt sie in zeitlicher Reihenfolge nach wie `send_track`: `game.add_collect`, ab der Mindestzeit `game.score_tile` (Topf, Lagefaktor, `game.update_owner`, `game.release_due`). Danach gelten die Runden wie mit `finish_round`, nur ohne Sackfoto. Teams, Profile und Mitgliedschaften entstehen über `confirm_age`, `set_profile`, `join_challenge`, `create_team` und `admin_start_challenge` mit der Nutzer-ID in `request.jwt.claims` (`supabase/demo/setup.sql`). Von Hand gesetzt sind nur Start und Ende der Challenge und der Abschluss der Runden.
- **Vergangene Zeiten:** Die Regelfunktionen rechnen mit dem übergebenen Zeitpunkt statt `now()` (Topf, Tag, Fenster der Teamminuten, Freigabe), nur `updated_at` und die Frist von `release_due` nehmen `now()`, das schadet nicht. `game.recompute_tile` setzt eine Kachel ohne Wertungen auf den Starttopf zum Start der Challenge zurück. `supabase/demo/check.sql` rechnet das nach: Topf jeder Wertung aus der vorigen, Teamfarbe und „umkämpft“ aus `game.team_minutes` zum Zeitpunkt der letzten Wertung, öffentlicher Stand gleich dem eigenen, Wertung erst nach der Mindestzeit; am 28.11. ohne Abweichung.
- **Skript:** `scripts/demo.sh anlegen` (Demo-Konten über die Admin-API, Treffpunkt, Challenge über `scripts/stadt-challenge.ts` mit Deno, Teams, Auffrischen; gut eine Minute), `auffrischen` (alles relativ zu jetzt neu: Start vor 14, Ende in 21 Tagen), `prüfen` (Sichten als Demo-Mitglied und als frisches Konto, dazu die Nachrechnung), `codes` und `löschen` (Challenge über `delete_challenge`, dann alle Demo-Konten). Den Treffpunkt liest `anlegen` aus der Sonntags-Challenge, ohne sie braucht es `--lage BREITE,LÄNGE`; `--ags` wählt eine andere Kommune.
- **Demo-Konten:** `demo-leitung@` und `demo-01@` bis `demo-30@demo.stadtsammeln.invalid`, mit `app_metadata.demo`, ohne Passwort. Für `admin_create_challenge` und `delete_challenge` bekommt `demo-leitung` kurz die Rolle Admin und ein Zufallspasswort, danach ist es wieder Spieler und kein Mitglied. Der Treffpunkt steht in `app_metadata.meeting_point` von `demo-leitung`. Den Dienstschlüssel holt das Skript per CLI und gibt ihn nur über Prozess-Substitution an `curl`. Keine Koordinaten in Dateien oder Ausgaben: In `refresh.sql` stehen nur Abstände, Treffpunkt, Mittelpunkt und Kacheln kommen aus der Datenbank.
- **Zeilen je Abfrage:** Die API lieferte höchstens 1.000 Zeilen (`max_rows`), `map_public` hat für Werne 1.566; die übrigen Kacheln zeigte die App als offen ohne Topf. Seit 28.11. steht `max_rows` auf 10.000, in `supabase/config.toml` und in der Cloud. Eingestellt über die Management-API (`PATCH /v1/projects/{ref}/postgrest`), weil `supabase config push` die ganze Datei schreiben würde, auch die Einstellungen für die Anmeldung. Für Städte mit mehr als 10.000 spielbaren Kacheln muss die App die Karte in Seiten laden; die App tut das (siehe „App wie im Prototyp“, Laden der Karte).
- **Auffrischen löscht auch echte Runden** in der Demo-Challenge (samt Sackfotos), Teams und Mitgliedschaften echter Konten bleiben. Kurz vor dem gemeinsamen Spielen auffrischen, danach nicht mehr. Ohne Auffrischen verblasst die Karte: nach drei Tagen sind die kräftigen Kacheln blass, nach sieben ist von den Demo-Konten nichts mehr zu sehen.

## App wie im Prototyp

Stand 28.11.2026, in `main`. Die iOS-App übernimmt Aufbau, Texte, Farben, Abstände und Abläufe aus dem [Prototyp](../prototyp/) als natives SwiftUI. Regeln und Zahlen bleiben auf dem Server: Mindestzeit, Topf, Verblassen, Teamwechsel und Mengen kommen aus `challenge.rules` und den Antworten der RPCs, die App rechnet nichts nach.

- **Erststart statt Code-Eingabe** (`Views/Erststart/`): „Worum es geht“ mit drei Sätzen, dann „Welche Challenge läuft bei dir?“. Mit Freigabe ruft die App `find_challenges` mit dem auf zwei Nachkommastellen gerundeten Punkt (POST, nicht gespeichert), ohne Freigabe oder auf Wunsch sucht sie über `search_challenges` nach Ort. Treffer zeigen die Challenge-Karte mit Anteil gesäubert, sonst kommt der Leerzustand. Danach „So zählt es hier“ mit den Regeln der Challenge und der Altersbestätigung, „Mit wem sammelst du?“ (Team per Code oder Einladungslink, Team gründen, offenes Team) und „Wie heißt du im Spiel?“ mit Vorschlag von `suggest_pseudonym` und der Frage zur Personenrangliste. Der Einladungscode bleibt als Link auf jedem Erststart-Bildschirm, `challenge_by_code` prüft ihn vor dem Beitritt. Die Nutzer-ID für Admins steht zusätzlich auf dem Code-Bildschirm.
- **Start:** Kopfzeile mit Team, Platz, Anteil gesäubert und Abstand zu Platz 1, Karte in allen Kachelzuständen mit Legende, nächster Zug, große Karte. Die Karte zeigt wie im Prototyp etwa sechs Kachelreihen (Ausschnitt fünfmal `tile_edge_m` aus `challenge.rules`, höchstens das Gebiet), die Legende nennt „lange niemand da“ ab der ersten Topfstufe und alle fremden Teams, die öffentlich zu sehen sind (ab `public_team_min` Mitgliedern), das größte Revier zuerst, höchstens acht. „Willkommen, …“ nach dem Erststart steht als Zeile über der Kopfkarte statt über der Tableiste, wo sie „Dein nächster Zug“ verdeckte. Das Kachelblatt ist so hoch wie sein Inhalt.
- **Runde:** Karte um den Standort im dunklen Stil von OpenFreeMap (Zoom 16), die aktuelle Kachel weiß umrandet; sie füllt sich mit der Sammelzeit in der Teamfarbe. Ist die Kachel in einer früheren Runde schon gewertet, steht dort „heute schon gewertet“ und „Weiter zur nächsten Kachel“ wie bisher in `main`. Unten Ring, Minuten, Hinweis, „Sicherheit“ und „Runde beenden“, über den Mond-Knopf die Sparansicht ohne Karte. Danach Sackfoto mit Rahmen und Menge, „Wohin kommt der Sack?“ mit „Zurück zum Foto“ (das Foto bleibt im Speicher, ein neues ersetzt es) und das Ergebnis mit Grundwert, Topf und Abstand zu Platz 1 (auf Platz 1 „Ihr bleibt auf Platz 1.“ statt „0 → 0“).
- **Team, Ranglisten, Ich** im Aufbau des Prototyps: dunkler Teamkopf mit vier Werten, „Im Team“ aus der Personenrangliste, Code teilen; Ranglisten mit eigenem Umschalter und der eigenen Zeile in Lavendel; Ich mit Punkten, Kacheln, Säcken, Einstellungen, Spielregeln und den eigenen Runden.
- **Admin:** Beim Anlegen lässt sich die Kommune für die Ortssuche setzen (`admin_set_municipality`).
- **Abweichungen vom Prototyp,** bewusst: Systemschrift statt Inter und Space Grotesk. Ortsnamen auf der Karte kommen aus OpenFreeMap, teils englisch („Cologne“). „Code teilen“ statt „Link teilen“, weil es noch keine Domain für Einladungslinks gibt. Ohne Daten auf dem Server fehlen Teamklassen und ihr Filter in den Ranglisten, Abzeichen, Wochenserie und „Diese Woche im Team“ (stattdessen „Im Team“ mit den Punkten der Challenge). Als „kommt noch“ markiert: Vormerken und Challenge anregen im Leerzustand, Teams nach Namen suchen, Konto und Daten löschen, Konto sichern. Die Ortssuche findet nur Namen von Challenges und Kommunen, keine Postleitzahlen. Laufen am selben Ort mehrere Challenges, zeigt die App alle als Karten, der Hauptknopf nimmt die erste.
- **Im Simulator durchgespielt** (lokales Supabase mit Testdaten, simulierter Spaziergang): Erststart per Standort mit Teambeitritt per Code, per Ortssuche („Bonn“ ohne Challenge, „Köln“ mit Treffer), per Einladungscode mit Team gründen, Startbildschirm, Kachelblatt, Team, Ranglisten, Ich, Runde mit Wertung, Sparansicht, Sackfoto, Wohin und Ergebnis, dazu eine zu kurze Runde („Diese Runde zählt nicht“) und eine Runde in einer schon gewerteten Kachel. Dabei behoben: Mengen-Chips reagierten nur auf die Schrift (keine Tippfläche bei durchsichtigem Hintergrund), die Legende rutschte durch Rundung in eine zweite Zeile über den nächsten Abschnitt, „1 Kacheln“, in der Legende fehlten ab dem dritten fremden Team die Farben. Danach mit der Demo Werne im lokalen Supabase (Kopie von `scripts/demo.sh` mit Port und Container dieses Stacks, Treffpunkt die Mitte der Challenge statt aus der Cloud): Der Erststart per Standort findet sie, die Startkarte zeigt alle fünf Teams in der Legende. Dabei behoben: `scripts/stadt-challenge.ts` gab `visibility` nicht an `admin_create_challenge` weiter, die Demo entstand deshalb als `invite`, obwohl `demo.sh` `public` schickt. Jetzt reicht das Skript `"public"` oder `"invite"` durch, ohne Angabe gilt wie bisher die Vorlage. Eine schon angelegte Demo bleibt `invite`, bis sie neu angelegt oder umgestellt wird. Offen: `municipality` bleibt leer, dann steht kein Ortsname neben „An deinem Standort“. Bildpaare App neben Prototyp liegen außerhalb des Repositorys. `supabase/checks/*.sql` lokal 53 von 53; die Ortssuche-Prüfung in `erststart.sql` verträgt jetzt weitere öffentliche Challenges in Köln. Nicht geprüft: echtes iPhone, Kamera, Hintergrund bei gesperrtem Bildschirm.
- **Laden der Karte:** Live-Meldungen auf `challenge:<id>` und `team:<id>` kommen je Kachel, bei freigegebenen Wertungen viele auf einmal. Die App sammelt sie 1,5 Sekunden und lädt dann einmal; kommt während des Ladens eine weitere, lädt sie danach genau einmal nach, statt sie zu verwerfen. Ganz geladen wird außerdem beim Start, bei Rückkehr in den Vordergrund, beim Öffnen der großen Karte und alle drei Minuten (vorher alle 30 Sekunden), weil Verblassen und wachsende Töpfe keine Meldung schicken. `map_public`, `map_team`, `map_own` und `my_today` kommen seitenweise zu 1.000 Zeilen nach `tile_key` (Range-Header), damit kein `max_rows` die Karte abschneidet. Nicht nach Kartenausschnitt und nicht nach Kachelschlüsseln aus den Meldungen: Beides brächte den Standort in die URL. Offen: nur geänderte Zeilen laden über `updated_at` in `map_public` (Filter `updated_at=gt.<Zeitpunkt>`), das braucht eine Migration der Sicht und Timothys OK.
- **Migration** `20261128130000_erststart.sql` (Erststart-Funktionen und Spalte `municipality`) ist am 28.11.2026 mit Timothys OK in die Cloud eingespielt, `supabase/checks/*.sql` dort 53 von 53. Edge Functions sind unverändert. Danach in der Cloud die Demo als „AI For Good Retreat Challenge“ öffentlich geschaltet und `municipality` auf „Werne“ gesetzt; `find_challenges` für ihren Mittelpunkt sowie `search_challenges` für „Werne“ und „retreat“ finden sie. Der Kurztest bleibt `invite`, nur per Code.

## Betrieb und Datenschutz

- **Anmeldung:** Supabase begrenzt anonyme Anmeldungen je IP-Adresse (Standard 30 je Stunde). Im WLAN einer Veranstaltung hängen alle an einer Adresse, für neun Leute reicht das, für größere Aktionen hochsetzen. E-Mail-Codes brauchen einen eigenen Versanddienst in der EU, der eingebaute von Supabase ist nur für Tests gedacht.
- **Löschjobs** per pg_cron nach der Fristentabelle in Abschnitt 4 mit den Änderungen oben.
- **Logs:** Spurpunkte gehen im Body, nie in der URL, und Funktionen schreiben keine Koordinaten ins Log.
- **Admin-Skript** aus Abschnitt 4 als SQL-Funktionen, die nur Admins aufrufen können, jeder Aufruf mit Begründung in `admin_log`.
- **Kosten:** Supabase Free genügt für den Kurztest, pausiert aber nach einer Woche ohne Nutzung, ab der Testrunde Pro für 25 $ im Monat. Dazu das Apple-Entwicklerkonto (99 $ im Jahr) und für Android einmalig 25 $ bei Google Play.

## Verteilung

- **Sonntag:** Am schnellsten installiert Xcode die App direkt auf die iPhones der Teilnehmenden, jedes Gerät wird dabei im Entwicklerkonto registriert. Die Schritte stehen im [README](../README.md#app-aufs-iphone). TestFlight für interne Tester braucht keine Prüfung durch Apple, setzt aber voraus, dass alle als Nutzer im App-Store-Connect-Team stehen. Ein öffentlicher TestFlight-Link braucht eine Beta-Prüfung, die beim ersten Build bis zu einem Tag dauern kann.
- **Öffentlich:** App Store nach der Prüfung, Android über Google Play und F-Droid.

## Fahrplan

**Kurztest am Sonntag:**

- Erledigt am 28.11. (siehe „Gebaut für den Kurztest“): Supabase-Projekt `stadtsammeln` (Irland, mit anonymer Anmeldung, PostGIS und pg_cron), per CLI eingerichtet, Schema mit `challenge`, `tile`, `tile_state`, `profile`, `team`, `round`, `track_point`, `collect_minute` und `score`, dazu die Funktionen für Start, Spur, Ende und Abschluss.
- `create_challenge` für einen Kreis mit allen Kacheln, Namen und Lagefaktor aus Overpass.
- App: Start mit Karte und Kopfzeile, Runde mit Ring, Sackfoto, Wohin, Ergebnis, Team per Code, Ranglisten und „Challenge anlegen“. Teamkarte live, alles andere beim Öffnen.
- Noch nicht: Gegencheck, Topf teilen, Abzeichen, E-Mail, eigene Grundkarte.

**Vor der ersten öffentlichen Challenge:** die Muss-Liste und Abbruchregel aus Abschnitt 8 (Datenschutzerklärung mit Verantwortlichem, Verträge, Verzeichnis, Risikoabwägung, Löschjobs, Kontolöschung, Melden an Namen), Gegencheck, Topf teilen um Mitternacht, verzögerte fremde Wertungen, eigene Grundkarte, Entscheidung übers Hosting und die Prüfung im App Store.

**Danach:** Android, die Web-App für Landingpage, Challenge-Anfragen und Freigabe ([web.md](web.md), gebaut auf `claude/web-app`, fehlt noch: Server, Domain, Mailversand, Grundkarte für Deutschland, Einspielen in die Cloud und der Link „Challenge anregen“ in der App), später mit Stadtteilbericht für den Abfallwirtschaftsbetrieb, Bildabgleich der Fotos, Live Activity. App Attest erst, wenn Betrug wirklich zum Problem wird.

## Offen

- **Hosting:** ob es nach der Folgenabschätzung bei Supabase Cloud bleibt oder zu Hetzner geht (siehe „Hosting“).
- **Apple-Entwicklerkonto:** Der Name des Kontos steht im App Store als Anbieter. Das hängt am Verantwortlichen aus den offenen Entscheidungen im Gamification-Konzept.
- **Quellcode:** wo er öffentlich unter AGPL liegt (GitHub oder Codeberg).
- **Name:** `stadtsammeln` ist der Arbeitstitel des Projektordners, einen Produktnamen gibt es noch nicht.
- **Erststart ohne Code** ist gebaut (siehe „App wie im Prototyp“, Server in `20261128130000_erststart.sql`): `find_challenges` für einen gerundeten Punkt (nur öffentliche Challenges, 1 km Puffer, nichts gespeichert, Aufruf als POST), `search_challenges` für Namen von Challenges und Kommunen, `challenge_by_code`, `suggest_pseudonym` und die Spalte `municipality` an der Challenge. Offen bleiben:
  - **Postleitzahlen:** eine statische Tabelle `place` (Postleitzahl, Ort, Gemeindeschlüssel, Mittelpunkt oder Fläche) für Vorschläge beim Tippen und die Suche nach Postleitzahl. Eine Postleitzahl kann mehrere Orte haben, ein Ort viele Postleitzahlen. Als Quelle kommen in Frage: Postleitzahlgebiete aus OpenStreetMap (ODbL wie die Kachelliste), die Postleitzahlen von GeoNames (CC BY 4.0) und für Gemeindenamen und Gemeindeschlüssel das Gemeindeverzeichnis des Statistischen Bundesamts. Die Postleitdaten der Deutschen Post sind kostenpflichtig. Lizenzen vor dem Einbau prüfen (ungeprüft). Ein fremder Geocoder kommt nur mit Timothys OK in Frage. Bis dahin sucht die App nur in Namen und sagt das.
  - **Gemeindeschlüssel an der Challenge:** heute nur der Name der Kommune als Text.
  - **Vormerken im Leerzustand:** je Konto und Gemeindeschlüssel eine Zeile ohne Standort, oder nur ein Zähler. Ob eine Mitteilung dazukommt (APNs), ist im Konzept offen. In der App „kommt noch“.
  - **Challenge anregen:** braucht eine Seite für Kommunen, auf die der Link zeigt. In der App „kommt noch“.
  - **Team per Suche:** eine Sicht auf die Teams ab `public_team_min` mit Name, Farbe und Mitgliederzahl. `join_team` nimmt heute nur einen Code, ob man ohne Code beitreten darf, ist im Konzept offen. In der App „kommt noch“.
  - **Mehrere Challenges am selben Ort:** wie die Auswahl aussehen soll, ist im Konzept offen. Die App zeigt alle Treffer als Karten.
  - **Domain für Einladungslinks:** Ohne Domain (Universal Links) teilt die App Codes statt Links. Ein eingefügter Link mit Code wird erkannt.
