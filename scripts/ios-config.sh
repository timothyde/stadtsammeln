#!/usr/bin/env bash
# Schreibt ios/Config/Secrets.xcconfig mit Adresse und anon-Schlüssel von Supabase.
# Der Schlüssel wird nicht ausgegeben; die Datei ist in .gitignore.
#
#   scripts/ios-config.sh          Supabase auf dem Hetzner-Server (api.stadtsammeln.timothy.de)
#   scripts/ios-config.sh lokal    lokales Supabase (supabase start), für den Simulator
#   scripts/ios-config.sh cloud    altes Projekt in der Supabase Cloud (supabase/.temp/project-ref)
set -euo pipefail
cd "$(dirname "$0")/.."
out=ios/Config/Secrets.xcconfig
mode="${1:-hetzner}"

if [[ "$mode" == "hetzner" ]]; then
  # Der anon-Schlüssel steht in der .env auf dem Server (hosting/schluessel.sh).
  key=$(ssh stadtsammeln "sed -n 's/^ANON_KEY=//p' /opt/stadtsammeln/hosting/.env")
  [[ -n "$key" ]] || { echo "Schlüssel auf dem Server nicht gefunden." >&2; exit 1; }
  scheme=https
  host=api.stadtsammeln.timothy.de
elif [[ "$mode" == "lokal" ]]; then
  key=$(supabase status -o env 2>/dev/null | sed -n 's/^ANON_KEY="\(.*\)"$/\1/p')
  [[ -n "$key" ]] || { echo "Lokales Supabase läuft nicht (supabase start)." >&2; exit 1; }
  scheme=http
  host=127.0.0.1:54321
elif [[ "$mode" == "cloud" ]]; then
  # In einem Worktree liegen supabase.key und der Projekt-Link nur im Hauptcheckout.
  main=$(cd "$(git rev-parse --git-common-dir)/.." && pwd)
  keyfile=supabase.key; [[ -f $keyfile ]] || keyfile="$main/supabase.key"
  reffile=supabase/.temp/project-ref; [[ -f $reffile ]] || reffile="$main/supabase/.temp/project-ref"
  [[ -f $keyfile ]] || { echo "supabase.key fehlt." >&2; exit 1; }
  ref=$(cat "$reffile")
  key=$(SUPABASE_ACCESS_TOKEN="$(cat "$keyfile")" supabase projects api-keys --project-ref "$ref" -o json 2>/dev/null \
    | python3 -c 'import json,sys; print(next(k["api_key"] for k in json.load(sys.stdin) if k["name"]=="anon"))')
  [[ -n "$key" ]] || { echo "Schlüssel nicht gefunden." >&2; exit 1; }
  scheme=https
  host="$ref.supabase.co"
else
  echo "Aufruf: scripts/ios-config.sh [hetzner|lokal|cloud]" >&2
  exit 1
fi

umask 077
cat > "$out" <<CFG
// Erzeugt von scripts/ios-config.sh ($mode). Nicht committen.
SUPABASE_SCHEME = $scheme
SUPABASE_HOST = $host
SUPABASE_ANON_KEY = $key
CFG
echo "ios/Config/Secrets.xcconfig geschrieben ($mode: $scheme://$host)."
