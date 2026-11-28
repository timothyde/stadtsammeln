#!/usr/bin/env bash
# Nächtliche Sicherung auf dem Server (unterlagen/umzug-hetzner.md, „Backups“): Datenbank als
# pg_dump im Format custom, ohne die Zeilen in osm.* (kommen aus den Deutschland-Tabellen wieder),
# ohne das Protokoll von pg_cron und von Auth und ohne flüchtige Realtime-Nachrichten, dazu der
# Speicherordner (Sackfotos, Umrisse). Aufbewahrung 7 Tage, nur für root lesbar. Gestartet vom
# systemd-Timer stadtsammeln-backup.timer; Fehler stehen im Journal
# (journalctl -u stadtsammeln-backup).
#
#   /opt/stadtsammeln/hosting/backup.sh          sichern
#   /opt/stadtsammeln/hosting/backup.sh liste    vorhandene Sicherungen
set -euo pipefail
umask 077
cd "$(dirname "$0")"
ZIEL="${ZIEL:-/opt/stadtsammeln/backup}"
DATEN="${DATEN:-/opt/stadtsammeln/daten}"
TAGE="${TAGE:-7}"
mkdir -p "$ZIEL"
chmod 700 "$ZIEL"

if [ "${1:-}" = liste ]; then
  ls -lh "$ZIEL"
  exit 0
fi

stamp="$(date -u +%Y%m%dT%H%MZ)"
dump="$ZIEL/stadtsammeln-$stamp.dump"
speicher="$ZIEL/stadtsammeln-$stamp-speicher.tar.gz"

docker compose exec -T db pg_dump -U supabase_admin -d postgres -Fc -Z 6 \
  --exclude-table-data='osm.*' \
  --exclude-table-data='cron.job_run_details' \
  --exclude-table-data='auth.audit_log_entries' \
  --exclude-table-data='realtime.messages*' \
  > "$dump.part"
# Lesbar und vollständig? pg_restore --list scheitert an einem abgebrochenen Dump.
docker compose exec -T db pg_restore --list < "$dump.part" > /dev/null
mv "$dump.part" "$dump"

tar -C "$DATEN" -czf "$speicher.part" storage
mv "$speicher.part" "$speicher"

find "$ZIEL" -maxdepth 1 -type f -name 'stadtsammeln-*' -mtime "+$((TAGE - 1))" -delete
echo "Gesichert: $(basename "$dump") ($(du -h "$dump" | cut -f1)), $(basename "$speicher") ($(du -h "$speicher" | cut -f1))"
