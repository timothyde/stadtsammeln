#!/usr/bin/env bash
# Bereitet den Deutschland-Auszug von OpenStreetMap auf und lädt Kacheln, Grenzen und Suche in die
# Datenbank (osm/README.md). Braucht osmium-tool, Deno und psql.
#
#   osm/aufbereiten.sh laden-auszug   Auszug von Geofabrik holen (gut 4,5 GB) und prüfen
#   osm/aufbereiten.sh rechnen        Merkmale filtern, Kacheln und Grenzen rechnen (TSV)
#   osm/aufbereiten.sh einspielen     TSV in die Datenbank, osm.take_over()
#   osm/aufbereiten.sh alles          alle drei nacheinander
#
# Umgebung:
#   OSM_DIR  Arbeitsordner (Standard ~/Library/Caches/stadtsammeln/osm), nie im Repository
#   PBF      Auszug (Standard $OSM_DIR/germany-latest.osm.pbf)
#   PSQL     psql-Aufruf; Standard die lokale Supabase im Docker. Für die Cloud etwa
#            PSQL='psql "$DATABASE_URL" -X -q -v ON_ERROR_STOP=1' (Verbindung nie ins Log)
#   TEILE    parallele Rechner für die Kacheln (Standard 8)
#   NAH      „--nah“ speichert auch Kacheln ohne Eigenes bis 400 m von einer Straße
set -euo pipefail
cd "$(dirname "$0")/.."

OSM_DIR="${OSM_DIR:-$HOME/Library/Caches/stadtsammeln/osm}"
PBF="${PBF:-$OSM_DIR/germany-latest.osm.pbf}"
PSQL="${PSQL:-docker exec -i supabase_db_stadtsammeln psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1}"
TEILE="${TEILE:-8}"
NAH="${NAH:-}"
WORK="$OSM_DIR/arbeit"
URL="https://download.geofabrik.de/europe/germany-latest.osm.pbf"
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
  osmium fileinfo -g header.option.osmosis_replication_timestamp "$PBF" | cut -c1-10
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
  "${DENO[@]}" osm/kacheln.ts teilen "$WORK/kacheln.geojsonseq" "$WORK/bloecke"
  seq 1 "$TEILE" | xargs -P "$TEILE" -I{} "${DENO[@]}" osm/kacheln.ts rechnen "$WORK/bloecke" "{}/$TEILE" $NAH
  cat "$WORK"/bloecke/kacheln-*.tsv > "$WORK/kacheln.tsv"
  echo "$(wc -l < "$WORK/kacheln.tsv" | tr -d ' ') Kacheln, $(wc -l < "$WORK/grenzen.tsv" | tr -d ' ') Grenzen nach $((SECONDS - t0)) s"
}

einspielen() {
  local s
  s="$(stand)"
  $PSQL -c "truncate osm.load_tile, osm.load_boundary, osm.load_place"
  $PSQL -c "\\copy osm.load_tile from stdin" < "$WORK/kacheln.tsv"
  $PSQL -c "\\copy osm.load_boundary from stdin" < "$WORK/grenzen.tsv"
  $PSQL -c "\\copy osm.load_place from stdin" < "$WORK/orte.tsv"
  $PSQL -c "select osm.take_over('$s', 'Geofabrik $(basename "$PBF")')"
}

case "${1:-}" in
  laden-auszug) laden_auszug ;;
  rechnen) rechnen ;;
  einspielen) einspielen ;;
  alles) laden_auszug && rechnen && einspielen ;;
  *) sed -n 2,17p "$0"; exit 2 ;;
esac
