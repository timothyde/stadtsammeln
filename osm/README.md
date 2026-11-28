# Daten aus OpenStreetMap

**Stand:** 28.11.2026, in `main`. Ganz Deutschland (Auszug vom 27.11.2026) liegt auf dem Hetzner-Server, eingespielt in 328 s, Datenbank dort 1,54 GB; `supabase/checks/osm.sql` 28 von 28. Die fertigen Tabellen sind seit 28.11.2026 nicht mehr im Repository, nur `osm/daten/stand` (entschieden, `unterlagen/intern/umzug-hetzner.md`). Vorher lag nur Nordrhein-Westfalen in der Supabase Cloud (221 MB, passte in Free), siehe „Bis 28.11.2026 in der Cloud“.

Seit 28.11.2026 fragt Stadtsammeln keinen fremden Dienst mehr nach Daten aus OpenStreetMap (vorher Overpass). Einmal im Monat bereitet ein Skript am Mac den Auszug für ganz Deutschland von Geofabrik auf, legt die fertigen Tabellen gepackt in `osm/daten/` ab (nicht im Repository, nur `stand`) und spielt sie auf dem Server in Postgres ein. Gespeichert werden keine Rohdaten von OpenStreetMap, nur drei Dinge:

| Tabelle | Inhalt | Wofür |
|---|---|---|
| `osm.tile` | je Kachel des globalen Rasters Stufe, Grundname und Zahl der Orte | Anlegen von Challenges (Edge Function, Anlege-Job, `scripts/stadt-challenge.ts`) |
| `osm.boundary` | Grenzen von Ländern, Kreisen, Gemeinden, Stadtbezirken und Stadtteilen (`admin_level` 9 und 10) und Postleitzahlgebieten, auf etwa 1 m vereinfacht | Gebiet einer Anfrage, Karte im Formular |
| `osm.place` | Suche nach Gemeinde (Name, Gemeindeschlüssel) und Postleitzahl, mit Kreis und Mittelpunkt | Formular der Web-App, später der Erststart der App |

Dazu `osm.stand` mit dem Stand des Auszugs, `osm.postal_municipality` (welche Gemeinden eine Postleitzahl berührt, mit Anteil) und Ladetabellen. Das Schema `osm` ist über die API nicht sichtbar. Gelesen wird nur über Funktionen (Migration `supabase/migrations/20261128160000_osm.sql`, Prüfungen in `supabase/checks/osm.sql`):

- `search_places(p_q, p_limit)`: Gemeinde nach Name (Umlaute gefaltet, gleich vor Wortanfang vor im Wort, kürzere zuerst) oder Gemeindeschlüssel, Postleitzahl ab zwei Ziffern. Für alle.
- `osm_zone(p_kind, p_key, p_simplify)`: Name, Gemeindeschlüssel, Mittelpunkt und Grenze als GeoJSON einer Gemeinde, eines Stadtteils (Relation) oder einer Postleitzahl, mit `p_simplify` auf etwa 10 m vereinfacht. Für alle.
- `osm_districts(p_ags)`: Stadtbezirke und Stadtteile einer Gemeinde. Für alle.
- `osm_tiles(q0, q1, r0, r1)`: Kacheln in einem Bereich als `[[q, r, Stufe, Orte, Name], …]`. Nur Admins, der Anlege-Job (`service_role`) und direkte Verbindungen.
- `osm_stand()`: Stand des Auszugs; neue Challenges tragen ihn als `osm_date`.

Bestehende Challenges ändern sich nicht: Ihre Kacheln stehen fertig in `game.tile`.

## Globales Raster

Alle neuen Challenges teilen ein Raster für ganz Deutschland (`globalGrid()` in `supabase/functions/_shared/grid.ts`): transversale Mercator-Projektion mit Ursprung 51° N, 10,5° O, regelmäßige Sechsecke mit 75 m Kante, Schlüssel `q,r`. Auf dem Boden sind die Kanten 74,91 bis 75,00 m lang, innerhalb einer Stadt gleich. Ältere Challenges haben ein eigenes Raster um ihren Mittelpunkt; `gridForTiles` erkennt an den Kacheln, welches gilt. Andere Kantenlängen als 75 m gibt es nicht mehr (`tile_edge_m`), weil die Kacheln vorab gerechnet sind.

## Stufen und Regel `tiles`

`osm/kacheln.ts` gibt jeder Kachel eine Stufe:

- **2 bebaut:** Mittelpunkt in einer Wohn-, Gewerbe-, Handels-, Dorfanger-, Freizeit-, Kirchen-, Schul- oder Baufläche, einer Freizeitanlage (Park, Spielplatz, Sportplatz, Garten), einem Platz oder einer Schule oder einem Parkplatz, oder mindestens 100 m benannte Straße in der Kachel. Dazu Kacheln mit mindestens 50 m begehbarem Weg, wenn höchstens zwei Ringe weiter (etwa 260 m) eine solche Kachel liegt: Ufer von Seen und Flüssen, Wege in Grünanlagen und am Ortsrand. Der See selbst bleibt draußen, weil dort kein Weg ist.
- **1 begehbar:** mindestens 50 m Weg in der Kachel, weiter draußen (Feld- und Waldwege).
- **0** sonst, und immer, wenn der Mittelpunkt in einer gesperrten Fläche liegt (Gleisanlage, Industrie, Steinbruch, Deponie, Militär, Friedhof) oder höchstens 10 m von Autobahn oder Gleis.

Begehbar sind alle Wege außer Autobahnen, Kraftfahrstraßen und Wegen mit `access=private` oder `no`, mit und ohne Namen. Welche Stufe spielbar ist, legt die Challenge fest: `tiles = walkable` nimmt Stufe 1 und 2, also jede Kachel mit Weg (Standard seit 28.11.2026: Vorlagen `kommune_21` und `kurztest`, Demo, und wenn die Regel fehlt), `built` nur Stufe 2, `all` alle Kacheln im Gebiet.

Namen und Lagefaktor wie vorher beim Anlegen über Overpass: auffälligster benannter Ort, sonst Kreuzung, sonst längste Straße, sonst „Am <Gewässer>“, sonst „Kachel bei <Straße bis 400 m>“, sonst „Kachel ohne Straße“. Gleiche Namen unterscheidet erst das Anlegen nach der Himmelsrichtung vom Mittelpunkt der Challenge. Unterschiede zu vorher: Autobahn und Gleis sperren jetzt nur Kacheln, deren Mittelpunkt höchstens 10 m daneben liegt (vorher prüfte das Overpass-Ergebnis sie versehentlich als Fläche), Friedhöfe sind gesperrt, und die Wege der Stufe 2 sind neu.

## Monatlich aufbereiten

Braucht `osmium-tool` (`brew install osmium-tool`), Deno und die lokale Supabase im Docker. Auszug und Zwischenstände liegen im Arbeitsordner `~/Library/Caches/stadtsammeln/osm` (nie im Repository), die fertigen Tabellen in `osm/daten/` (gut 250 MB für ganz Deutschland, von Git ausgeschlossen; im Repository nur `osm/daten/stand`). Auf dem Server liegen sie in `/opt/stadtsammeln/osm-daten`, dort braucht sie auch das Zurückspielen einer Sicherung (`hosting/README.md`, „Backups“).

```bash
osm/aufbereiten.sh laden-auszug       # Auszug von Geofabrik (Deutschland 4,9 GB), Prüfsumme
osm/aufbereiten.sh rechnen            # filtern, Grenzen und Kacheln rechnen, nach osm/daten/
osm/aufbereiten.sh einspielen         # osm/daten/ in die lokale Datenbank, osm.take_over()
osm/aufbereiten.sh einspielen-server  # osm/daten/ per rsync auf den Server und dort einspielen
```

Danach `osm/daten/stand` committen. `einspielen-server` braucht das aktuelle Skript auf dem Server (Deploy in `hosting/README.md`) und dauert für Deutschland gut 5 Minuten; Web-App, Job und App laufen dabei weiter, `osm.take_over()` tauscht die Tabellen in einer Transaktion. Die Region wählt `REGION` (Name bei Geofabrik, Standard seit 28.11.2026 `germany`, sonst ein Land wie `nordrhein-westfalen`). Bei einem Land bleiben nur dessen Gemeinden, Kreise und das Land selbst (erste Stellen des Gemeindeschlüssels), dazu Stadtteile und Postleitzahlen, die in einer dieser Gemeinden liegen; die Suche findet also nur dieses Land. `einspielen` braucht keinen Auszug und kein osmium, nur `osm/daten/` und `psql`, und geht so auch von einem anderen Rechner oder Server aus.

1. **Filtern:** `osmium tags-filter` mit `kacheln.filter` und `grenzen.filter`, dann `osmium export` als GeoJSON-Zeilen (`export.json`).
2. **Grenzen:** `grenzen.ts` schreibt Relationen mit `boundary=administrative` (Stufe 4 bis 10) oder `postal_code` und die Orte (`place=city` bis `quarter`) als TSV.
3. **Kacheln:** `kacheln.ts teilen` rechnet die Merkmale in Meter der Ebene um und verteilt sie auf Blöcke von 25 × 25 km mit 1 km Rand, `kacheln.ts rechnen i/n` rechnet die Blöcke parallel (`TEILE`, Standard 8).
4. **Ablegen:** Kacheln, Grenzen und Orte als `kacheln.tsv.gz`, `grenzen.tsv.gz` und `orte.tsv.gz` nach `osm/daten/` (gepackt ohne Zeitstempel, gleiche Daten ergeben dieselbe Datei), dazu `stand` mit Stand, Region, Quelle und Zeilen.
5. **Einspielen:** Ladetabellen per `\copy` aus `osm/daten/`, dann `osm.take_over(stand, quelle)`. Gemeinden sind Grenzen mit achtstelligem Gemeindeschlüssel (kreisfreie Städte einmal, mit der feineren Stufe), ihr Mittelpunkt ist der Ort mit ihrem Namen darin, sonst die Mitte der Fläche. Stadtteile gehören zu der Gemeinde, in der ihr innerer Punkt liegt, Postleitzahlen zählen nur mit fünf Ziffern und innerhalb einer Gemeinde.

### Bis 28.11.2026 in der Cloud

**In die Cloud** nur mit Timothys OK, aus dem Hauptordner (dort liegen `supabase.key` und die Verknüpfung): Migration wie üblich mit `supabase db push --linked`, dann `osm/aufbereiten.sh einspielen-cloud`. Das braucht kein Datenbankpasswort: Es schickt die Zeilen über die Management-API der CLI (`supabase db query --linked`) in Stücken von 1,5 MB, weil die API Anfragen ab etwa 2 bis 3 MB ablehnt (413), und ruft danach `osm.take_over` in der Cloud. Mit einem Datenbankpasswort ginge auch `einspielen` mit `PSQL` gegen die Cloud (siehe Kopf des Skripts). NRW passt in Free, ganz Deutschland erst mit Pro (siehe „Größe“). Vorher in der Cloud die Größe der Datenbank ansehen, damit sie mit den Daten unter 500 MB bleibt. Die Verbindung zur Cloud nie ins Log.

Am 28.11.2026 so eingespielt (NRW): Migration (der erste Versuch brach ab, weil `geometry` ohne Schema `extensions` stand; korrigiert, nichts war halb angelegt), dann NRW in 270 s (Kacheln in 43 Stücken, Grenzen in 40, Übernahme gut eine Minute), Ergebnis wie lokal. Danach in der Cloud geprüft: `supabase/checks/osm.sql` 28 von 28, Suche als Gast über die API, Kacheln für Gäste abgelehnt, Werne über `area.ts` mit 2.351 bebauten und 2.526 Kacheln mit Weg wie lokal. Erst dann `create_challenge` deployt. Die Retreat-Challenge behält ihre Kacheln und Regeln (`tiles` = `built`).

### Auf dem Server

Seit 28.11.2026 läuft Supabase auf dem Hetzner-Server (`hosting/README.md`). Ganz Deutschland dort am 28.11.2026: Dateien per rsync nach `/opt/stadtsammeln/osm-daten` (die Verbindung brach mehrmals ab, `rsync --partial` setzte fort), dann `einspielen` mit psql im Container in 328 s: 14.556.567 Kacheln, 39.702 Grenzen (die 41.101 Zeilen enthalten Doppelte, `take_over` nimmt je Schlüssel eine), 19.107 Einträge für die Suche (10.936 Gemeinden und 8.171 Postleitzahlen), 10.936 Gemeinden, 20.287 Stadtteile, 8.171 Postleitzahlen. Danach `osm.sql` 28 von 28, alle anderen Prüfungen grün, Suche findet etwa München und Görlitz, `osm_districts` die Stadtbezirke von München, und `create_challenge` legt über das Gateway eine Challenge mit Kacheln und Namen aus `osm.*` an.

> **Reihenfolge beachten:** Edge Functions (`create_challenge`), Anlege-Job und Web-App aus diesem Stand brauchen die Migration `20261128160000_osm.sql` und gefüllte Tabellen `osm.*`. Wer sie vorher aus `main` in die Cloud deployt, legt keine Challenge mehr an („Keine Daten aus OpenStreetMap geladen“) und die Suche im Formular bleibt leer. Also erst Migration, dann Daten, dann `osm_stand()` in der Cloud prüfen, erst danach Functions, Job und Web-App.

## Erster Lauf

**Nordrhein-Westfalen,** 28.11.2026: aus dem Deutschland-Auszug vom 27.11.2026 mit `osmium extract` ausgeschnitten (Landesgrenze mit 3 km Rand, Strategie `smart` mit vollständigen Grenzen; 948 MB, 37 s), damit die Kacheln an der Landesgrenze ihre Nachbarn sehen. Filtern und Export 64 s, Kacheln und Grenzen 32 s, Einspielen 10 s: 1.827.399 Kacheln, 396 Gemeinden (alle in NRW), 2.225 Stadtteile, 865 Postleitzahlen, 31 Kreise. Werne ergibt dieselben Kacheln wie mit ganz Deutschland. Künftige Läufe laden den Länderauszug direkt von Geofabrik. Ob der an der Grenze genug Rand hat, ist ungeprüft: beim ersten Monatslauf an einer Grenzgemeinde (etwa Gronau oder Aachen) die Stufen der Kacheln am Rand gegen diesen Stand vergleichen, sonst wieder aus dem Deutschland-Auszug schneiden.

**Ganz Deutschland,** zum Vergleich einmal lokal, mit dem Auszug vom 27.11.2026 auf dem MacBook, `TEILE` 8:

| Schritt | Dauer | Ergebnis |
|---|---|---|
| Laden | gut 1,5 Stunden, mit Abbrüchen | 4,89 GB; `laden-auszug` setzt abgebrochene Downloads fort |
| Filtern und Export | 257 s | 27,5 Mio. Merkmale, davon 19,3 Mio. in 701 Blöcken |
| Kacheln und Grenzen | 332 s | 14.556.567 Kacheln, 41.101 Grenzen, 47.611 Orte |
| Einspielen | 263 s | 10.936 Gemeinden, 20.287 Stadtteile, 8.171 Postleitzahlen |

Der Arbeitsordner wächst dabei auf gut 15 GB (der GeoJSON-Export allein 12 GB), ein einzelner Prozess brauchte höchstens 3,6 GB Speicher.

Stufen über ganz Deutschland: 7.493.277 Kacheln mit Stufe 2, davon 3.791.476 nur über einen Weg nahe der Bebauung, 5.317.652 mit Stufe 1, 1.745.638 mit Stufe 0 (die übrigen Kacheln haben keinen Eintrag). Werne (`05978040`) zum Vergleich mit der alten Demo über Overpass: 5.621 Kacheln im Gebiet, spielbar mit `built` 2.351 statt 1.566, mit `walkable` 2.526, mit `all` 5.211; am Stadtsee alle 11 Ufer-Kacheln statt 3 von 10. Grenze und Kacheln von Werne lesen dauert lokal zusammen unter 0,2 s.

## Größe

Geometrie gibt es nur bei den Grenzen; eine Kachel ist nur ihr Schlüssel `q,r` mit Stufe, Zahl der Orte und Name, Mittelpunkt und Umriss rechnet `grid.ts`.

| | Datenbank | davon Kacheln | davon Grenzen | `osm/daten/` |
|---|---|---|---|---|
| Nordrhein-Westfalen | 218 MB | 152 MB | 25 MB | 28 MB |
| ganz Deutschland | 1,52 GB lokal, 1,54 GB auf dem Server | 1,21 GB | 0,30 GB | 0,25 GB |

- **Supabase Free** erlaubt 500 MB Datenbank, über der Grenze schaltet Supabase das Projekt auf nur lesen. NRW passte, ganz Deutschland erst mit Pro (8 GB inklusive). Deshalb seit 28.11.2026 der eigene Server (`hosting/`), dort ohne solche Grenze; die Platte hat 80 GB.
- **Kleiner** ginge es noch ohne Kacheln der Stufe 0 (12 % der Zeilen, dann fehlen nur bei `tiles = all` die Namen) oder mit Namen in einer eigenen Tabelle.
- **Nicht im Repository** (seit 28.11.2026): Jeder Monatslauf wären gut 250 MB mehr in der Git-Historie. Im Repository steht nur `osm/daten/stand` mit Stand, Region, Quelle und Zeilen; die Dateien liegen am Mac und auf dem Server.
- `NAH=--nah` ist nicht nötig: Es speichert nur zusätzlich Kacheln ohne Eigenes nahe einer Straße für schönere Namen bei `tiles = all`.

## Lizenz

Die Daten stammen von OpenStreetMap unter der Open Database License (ODbL). Die Web-App nennt das in Fußzeile, Impressum und am Formular („© OpenStreetMap-Mitwirkende“). Gespeichert werden abgeleitete Daten (Grenzen, Namen, Kachelwerte), die unter der ODbL bleiben, auch die Tabellen in `osm/daten/`: Wer sie weitergibt, nennt OpenStreetMap und gibt sie unter der ODbL weiter.
