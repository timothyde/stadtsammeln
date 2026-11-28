# Grundkarte

Die Web-App lädt die Grundkarte nur vom eigenen Server, beim Besuch kommt nichts von Dritten.

- `dev.pmtiles`: kleiner Auszug für die Entwicklung (etwa 20 MB, Umgebung von Werne und Selm bis Zoom 15), nicht im Git. Neu erzeugen mit dem `pmtiles`-Werkzeug aus dem täglichen Build von Protomaps:

  ```bash
  pmtiles extract https://build.protomaps.com/20261127.pmtiles static/karte/dev.pmtiles --bbox=7.35,51.58,7.80,51.76 --maxzoom=15
  ```

  Auf dem Server liegt stattdessen der Auszug für Deutschland, den Caddy unter derselben Adresse ausliefert (`PUBLIC_BASEMAP`, siehe `hosting/`).
- `fonts/`: Glyphen der Schrift Noto Sans (SIL Open Font License) aus `protomaps/basemaps-assets`, nur die Bereiche für Latein und Satzzeichen.
- `sprites/`: Symbole des Stils „light“ aus `protomaps/basemaps-assets`.

Kartendaten © OpenStreetMap-Mitwirkende (ODbL).
