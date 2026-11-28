# Daten aus OpenStreetMap

**Stand:** 28.11.2026, gebaut auf dem Branch `claude/osm-auszug`, lokal eingespielt, noch nicht in der Cloud.

Seit 28.11.2026 fragt Stadtsammeln keinen fremden Dienst mehr nach Daten aus OpenStreetMap (vorher Overpass). Einmal im Monat bereitet ein Skript am Mac den Deutschland-Auszug von Geofabrik auf und spielt das Ergebnis in Postgres ein. Gespeichert werden keine Rohdaten, nur drei Dinge:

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

Braucht `osmium-tool` (`brew install osmium-tool`), Deno und die lokale Supabase im Docker. Arbeitsordner ist `~/Library/Caches/stadtsammeln/osm` (nie im Repository).

```bash
osm/aufbereiten.sh laden-auszug   # Auszug von Geofabrik (gut 4,5 GB), Prüfsumme
osm/aufbereiten.sh rechnen        # filtern, Grenzen und Kacheln als TSV
osm/aufbereiten.sh einspielen     # in die lokale Datenbank, osm.take_over()
```

1. **Filtern:** `osmium tags-filter` mit `kacheln.filter` und `grenzen.filter`, dann `osmium export` als GeoJSON-Zeilen (`export.json`).
2. **Grenzen:** `grenzen.ts` schreibt Relationen mit `boundary=administrative` (Stufe 4 bis 10) oder `postal_code` und die Orte (`place=city` bis `quarter`) als TSV.
3. **Kacheln:** `kacheln.ts teilen` rechnet die Merkmale in Meter der Ebene um und verteilt sie auf Blöcke von 25 × 25 km mit 1 km Rand, `kacheln.ts rechnen i/n` rechnet die Blöcke parallel (`TEILE`, Standard 8).
4. **Einspielen:** Ladetabellen per `\copy`, dann `osm.take_over(stand, quelle)`. Gemeinden sind Grenzen mit achtstelligem Gemeindeschlüssel (kreisfreie Städte einmal, mit der feineren Stufe), ihr Mittelpunkt ist der Ort mit ihrem Namen darin, sonst die Mitte der Fläche. Stadtteile gehören zu der Gemeinde, in der ihr innerer Punkt liegt, Postleitzahlen zählen nur mit fünf Ziffern und innerhalb einer Gemeinde.

**In die Cloud** nur mit Timothys OK: Migration wie üblich, dann die fertigen Tabellen aus der lokalen Datenbank übertragen, statt dort neu zu rechnen (`pg_dump --data-only --schema=osm` lokal, `psql` gegen die Cloud). Die Verbindung zur Cloud nie ins Log.

> **Reihenfolge beachten:** Edge Functions (`create_challenge`), Anlege-Job und Web-App aus diesem Stand brauchen die Migration `20261128160000_osm.sql` und gefüllte Tabellen `osm.*`. Wer sie vorher aus `main` in die Cloud deployt, legt keine Challenge mehr an („Keine Daten aus OpenStreetMap geladen“) und die Suche im Formular bleibt leer. Also erst Migration, dann Daten, dann `osm_stand()` in der Cloud prüfen, erst danach Functions, Job und Web-App.

## Lizenz

Die Daten stammen von OpenStreetMap unter der Open Database License (ODbL). Die Web-App nennt das in Fußzeile, Impressum und am Formular („© OpenStreetMap-Mitwirkende“). Gespeichert werden abgeleitete Daten (Grenzen, Namen, Kachelwerte), die unter der ODbL bleiben.
