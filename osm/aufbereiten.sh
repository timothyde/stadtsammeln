#!/usr/bin/env bash
# Bereitet einen Auszug von OpenStreetMap (ein Land oder ganz Deutschland) auf und lädt Kacheln,
# Grenzen und Suche in die Datenbank (osm/README.md). Braucht osmium-tool, Deno und psql.
#
#   osm/aufbereiten.sh laden-auszug   Auszug von Geofabrik holen (NRW knapp 1 GB, Deutschland 4,9 GB) und prüfen
#   osm/aufbereiten.sh rechnen        Merkmale filtern, Kacheln und Grenzen rechnen, nach osm/daten/
#   osm/aufbereiten.sh einspielen     osm/daten/ in die Datenbank, osm.take_over(); braucht keinen Auszug
#   osm/aufbereiten.sh einspielen-server  osm/daten/ per rsync auf den Hetzner-Server und dort einspielen
#                                     (Supabase dort, hosting/README.md; braucht ssh stadtsammeln)
#   osm/aufbereiten.sh einspielen-cloud  dasselbe in die Supabase Cloud über die Management-API der CLI
#                                     (ohne Datenbankpasswort, mit supabase.key, aus dem Hauptordner)
#   osm/aufbereiten.sh alles          alle drei nacheinander
#
# Umgebung:
#   REGION   Name bei Geofabrik: germany (Standard, seit 28.11.2026) oder ein Land. Bei einem Land
#            bleiben nur dessen Gemeinden, Kreise und Stadtteile und die Postleitzahlen darin.
#   OSM_DIR  Arbeitsordner (Standard ~/Library/Caches/stadtsammeln/osm), nie im Repository
#   PBF      Auszug (Standard $OSM_DIR/$REGION-latest.osm.pbf)
#   STAND    Stand des Auszugs (JJJJ-MM-TT), nur nötig, wenn der Auszug keinen im Kopf trägt
#   QUELLE   Herkunft für osm.stand (Standard „Geofabrik <Datei>“)
#   DATEN    fertige Tabellen (Standard osm/daten; im Repository nur osm/daten/stand)
#   PSQL     psql-Aufruf; Standard die lokale Supabase im Docker. Für die Cloud etwa
#            PSQL='psql "$DATABASE_URL" -X -q -v ON_ERROR_STOP=1' (Verbindung nie ins Log)
#   TEILE    parallele Rechner für die Kacheln (Standard 8)
#   NAH      „--nah“ speichert auch Kacheln ohne Eigenes bis 400 m von einer Straße
set -euo pipefail
cd "$(dirname "$0")/.."

REGION="${REGION:-germany}"
OSM_DIR="${OSM_DIR:-$HOME/Library/Caches/stadtsammeln/osm}"
PBF="${PBF:-$OSM_DIR/$REGION-latest.osm.pbf}"
PSQL="${PSQL:-docker exec -i supabase_db_stadtsammeln psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1}"
TEILE="${TEILE:-8}"
DATEN="${DATEN:-osm/daten}"
NAH="${NAH:-}"
WORK="$OSM_DIR/arbeit-$REGION"
# Erste Stellen des Gemeindeschlüssels je Land, leer = ganz Deutschland.
case "$REGION" in
  germany) LAND="" ;;
  schleswig-holstein) LAND=01 ;; hamburg) LAND=02 ;; niedersachsen) LAND=03 ;; bremen) LAND=04 ;;
  nordrhein-westfalen) LAND=05 ;; hessen) LAND=06 ;; rheinland-pfalz) LAND=07 ;; baden-wuerttemberg) LAND=08 ;;
  bayern) LAND=09 ;; saarland) LAND=10 ;; berlin) LAND=11 ;; brandenburg) LAND=12 ;;
  mecklenburg-vorpommern) LAND=13 ;; sachsen) LAND=14 ;; sachsen-anhalt) LAND=15 ;; thueringen) LAND=16 ;;
  *) echo "Unbekannte REGION: $REGION" >&2; exit 2 ;;
esac
if [ "$REGION" = germany ]; then
  URL="https://download.geofabrik.de/europe/germany-latest.osm.pbf"
else
  URL="https://download.geofabrik.de/europe/germany/$REGION-latest.osm.pbf"
fi
DENO=(deno run --allow-read --allow-write --v8-flags=--max-old-space-size=6144)

laden_auszug() {
  mkdir -p "$OSM_DIR"
  # Geofabrik bricht lange Downloads gern ab: fortsetzen statt neu anfangen, bis zu 30 Versuche.
  local i
  for i in $(seq 1 30); do
    curl -sSL --fail -C - --speed-limit 20000 --speed-time 60 --connect-timeout 30 -o "$PBF.part" "$URL" && break
    [ "$i" -lt 30 ] || { echo "Download nach 30 Versuchen abgebrochen, $PBF.part bleibt zum Fortsetzen liegen." >&2; exit 1; }
    echo "Download unterbrochen, Versuch $((i + 1)) setzt fort ($(du -h "$PBF.part" | cut -f1))" >&2
    sleep 10
  done
  curl -sSL --fail -o "$PBF.md5" "$URL.md5"
  local sum
  sum="$(md5 -q "$PBF.part" 2>/dev/null || md5sum "$PBF.part" | cut -d' ' -f1)"
  if [ "$sum" != "$(cut -d' ' -f1 "$PBF.md5")" ]; then
    echo "Prüfsumme stimmt nicht, Auszug verworfen." >&2
    rm -f "$PBF.part"
    exit 1
  fi
  mv "$PBF.part" "$PBF"
  echo "Auszug geladen: $(stand)"
}

stand() {
  local s
  s="$(osmium fileinfo -g header.option.osmosis_replication_timestamp "$PBF" | cut -c1-10)"
  s="${s:-${STAND:-}}"
  if ! [[ "$s" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    echo "Der Auszug trägt keinen Stand im Kopf, bitte STAND=JJJJ-MM-TT setzen." >&2
    exit 1
  fi
  echo "$s"
}

rechnen() {
  mkdir -p "$WORK"
  local t0=$SECONDS
  echo "Stand des Auszugs: $(stand)"
  osmium tags-filter -O --progress -o "$WORK/kacheln.osm.pbf" "$PBF" -e osm/kacheln.filter
  osmium tags-filter -O --progress -o "$WORK/grenzen.osm.pbf" "$PBF" -e osm/grenzen.filter
  osmium export -O -c osm/export.json -f geojsonseq -o "$WORK/kacheln.geojsonseq" "$WORK/kacheln.osm.pbf"
  osmium export -O -c osm/export.json -f geojsonseq --geometry-types=point,polygon -o "$WORK/grenzen.geojsonseq" "$WORK/grenzen.osm.pbf"
  echo "Gefiltert und exportiert nach $((SECONDS - t0)) s"
  "${DENO[@]}" osm/grenzen.ts "$WORK/grenzen.geojsonseq" "$WORK/grenzen.tsv" "$WORK/orte.tsv"
  if [ -n "$LAND" ]; then
    # Nur das Land: Gemeinden, Kreise und das Land selbst nach Schlüssel (Spalten ags und rs). Stadtteile
    # und Postleitzahlen ohne Schlüssel bleiben, take_over behält nur die in einer Gemeinde.
    awk -F'\t' -v land="$LAND" '$3 == "postal_code" || $2 == 9 || $2 == 10 || index($5, land) == 1 || index($6, land) == 1' \
      "$WORK/grenzen.tsv" > "$WORK/grenzen.land.tsv"
    mv "$WORK/grenzen.land.tsv" "$WORK/grenzen.tsv"
  fi
  "${DENO[@]}" osm/kacheln.ts teilen "$WORK/kacheln.geojsonseq" "$WORK/bloecke"
  seq 1 "$TEILE" | xargs -P "$TEILE" -I{} "${DENO[@]}" osm/kacheln.ts rechnen "$WORK/bloecke" "{}/$TEILE" $NAH
  cat "$WORK"/bloecke/kacheln-*.tsv > "$WORK/kacheln.tsv"
  local kacheln grenzen f
  kacheln="$(wc -l < "$WORK/kacheln.tsv" | tr -d ' ')"
  grenzen="$(wc -l < "$WORK/grenzen.tsv" | tr -d ' ')"
  # Fertige Tabellen ins Repository, gepackt ohne Zeitstempel (gleiche Daten, gleiche Datei).
  mkdir -p "$DATEN"
  for f in kacheln grenzen orte; do gzip -n -6 -c "$WORK/$f.tsv" > "$DATEN/$f.tsv.gz"; done
  printf 'stand=%s\nregion=%s\nquelle=%s\nkacheln=%s\ngrenzen=%s\n' \
    "$(stand)" "$REGION" "${QUELLE:-Geofabrik $(basename "$PBF")}" "$kacheln" "$grenzen" > "$DATEN/stand"
  echo "$kacheln Kacheln, $grenzen Grenzen nach $((SECONDS - t0)) s, in $DATEN: $(du -sh "$DATEN" | cut -f1)"
}

einspielen() {
  local s q
  s="$(sed -n 's/^stand=//p' "$DATEN/stand")"
  q="$(sed -n 's/^quelle=//p' "$DATEN/stand" | tr -d "'")"
  [[ "$s" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "Kein Stand in $DATEN/stand." >&2; exit 1; }
  $PSQL -c "truncate osm.load_tile, osm.load_boundary, osm.load_place"
  gzip -dc "$DATEN/kacheln.tsv.gz" | $PSQL -c "\\copy osm.load_tile from stdin"
  gzip -dc "$DATEN/grenzen.tsv.gz" | $PSQL -c "\\copy osm.load_boundary from stdin"
  gzip -dc "$DATEN/orte.tsv.gz" | $PSQL -c "\\copy osm.load_place from stdin"
  $PSQL -c "select osm.take_over('$s', '$q')"
}

# Auf den Hetzner-Server: Dateien nach /opt/stadtsammeln/osm-daten (rsync setzt Abbrüche fort, bis zu
# fünf Versuche), dann dort einspielen mit psql im Container. Das Skript auf dem Server muss aktuell
# sein (Deploy in hosting/README.md).
einspielen_server() {
  local i
  for i in 1 2 3 4 5; do
    rsync -a --partial --timeout=60 "$DATEN/" stadtsammeln:/opt/stadtsammeln/osm-daten/ && break
    [ "$i" = 5 ] && { echo "rsync auf den Server gescheitert." >&2; exit 1; }
    sleep 5
  done
  ssh stadtsammeln 'cd /opt/stadtsammeln && DATEN=/opt/stadtsammeln/osm-daten PSQL="docker exec -i stadtsammeln-db-1 psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1" bash osm/aufbereiten.sh einspielen'
}

# Die Management-API nimmt höchstens gut 2 MB je Anfrage: Zeilen in Stücke von 1,5 MB, jedes als
# INSERT mit den Zeilen als Text. Die Tabellen enthalten außer \N keine Escapes (rechnen schreibt keine).
api_sql() {
  local out
  if ! out="$(supabase db query --linked "$@" 2>&1)" || grep -q '"_tag":"Error"' <<< "$out"; then
    echo "Management-API: $(grep -o '"message":"[^"]*"' <<< "$out" | head -1 | cut -c1-300)" >&2
    exit 1
  fi
  printf '%s\n' "$out"
}

api_laden() {  # Ladetabelle, Spalten aus f[1..n], gepackte TSV
  local tabelle="$1" spalten="$2" datei="$3" teile f n=0
  teile="$(mktemp -d)"
  gzip -dc "$datei" | LC_ALL=C awk -v dir="$teile" -v max=1500000 '
    { n = length($0) + 1; if (size + n > max && size > 0) { close(f); i++; size = 0 }
      f = sprintf("%s/teil-%05d", dir, i); print > f; size += n }'
  for f in "$teile"/teil-*; do
    { printf 'insert into %s select %s from (select string_to_array(l, E%s) f from unnest(string_to_array($osm$' \
        "$tabelle" "$spalten" "'\\t'"
      cat "$f"
      printf '$osm$, E%s)) l where l <> %s) s;\n' "'\\n'" "''"
    } > "$f.sql"
    api_sql -f "$f.sql" > /dev/null
    n=$((n + 1))
  done
  rm -rf "$teile"
  echo "$tabelle: $(gzip -dc "$datei" | wc -l | tr -d ' ') Zeilen in $n Stücken"
}

einspielen_cloud() {
  local s q t0=$SECONDS
  [ -n "${SUPABASE_ACCESS_TOKEN:-}" ] || export SUPABASE_ACCESS_TOKEN="$(cat supabase.key)"
  s="$(sed -n 's/^stand=//p' "$DATEN/stand")"
  q="$(sed -n 's/^quelle=//p' "$DATEN/stand" | tr -d "'")"
  [[ "$s" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "Kein Stand in $DATEN/stand." >&2; exit 1; }
  api_sql "truncate osm.load_tile, osm.load_boundary, osm.load_place" > /dev/null
  api_laden osm.load_tile "f[1]::int, f[2]::int, f[3]::smallint, f[4]::smallint, nullif(f[5], '\\N')" "$DATEN/kacheln.tsv.gz"
  api_laden osm.load_boundary "f[1]::bigint, nullif(f[2], '\\N')::smallint, f[3], nullif(f[4], '\\N'), nullif(f[5], '\\N'), nullif(f[6], '\\N'), nullif(f[7], '\\N'), f[8]" "$DATEN/grenzen.tsv.gz"
  api_laden osm.load_place "nullif(f[1], '\\N'), f[2], f[3]::float8, f[4]::float8" "$DATEN/orte.tsv.gz"
  echo "Hochgeladen nach $((SECONDS - t0)) s, übernehme …"
  api_sql "select osm.take_over('$s', '$q')::text as ergebnis" | grep '"ergebnis"' | sed 's/^ *//'
  echo "Fertig nach $((SECONDS - t0)) s"
}

case "${1:-}" in
  laden-auszug) laden_auszug ;;
  rechnen) rechnen ;;
  einspielen) einspielen ;;
  einspielen-cloud) einspielen_cloud ;;
  einspielen-server) einspielen_server ;;
  alles) laden_auszug && rechnen && einspielen ;;
  *) sed -n 2,19p "$0"; exit 2 ;;
esac
