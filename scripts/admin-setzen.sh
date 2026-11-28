#!/usr/bin/env bash
# Macht eine Person zum Admin (oder mit --zurueck wieder zur Spielerin).
# Die Nutzer-ID steht in der App unter „Ich“ und auf dem Beitrittsbildschirm.
#
#   scripts/admin-setzen.sh <nutzer-id>            auf dem Hetzner-Server (per ssh und psql)
#   scripts/admin-setzen.sh <nutzer-id> --lokal    im lokalen Supabase
#   scripts/admin-setzen.sh <nutzer-id> --cloud    im alten Projekt in der Supabase Cloud
#   scripts/admin-setzen.sh <nutzer-id> --zurueck  Rolle wieder auf player
set -euo pipefail
cd "$(dirname "$0")/.."
id="${1:-}"
[[ "$id" =~ ^[0-9a-fA-F-]{36}$ ]] || { echo "Aufruf: scripts/admin-setzen.sh <nutzer-id> [--lokal|--cloud] [--zurueck]" >&2; exit 1; }
target=hetzner
role=admin
for arg in "${@:2}"; do
  case "$arg" in
    --lokal) target=--local ;;
    --cloud) target=--linked ;;
    --zurueck) role=player ;;
    *) echo "Unbekannt: $arg" >&2; exit 1 ;;
  esac
done
query="update game.profile set role = '$role' where user_id = '$(echo "$id" | tr 'A-F' 'a-f')' returning pseudonym, role"

if [[ "$target" == hetzner ]]; then
  printf '%s;\n' "$query" \
    | ssh stadtsammeln docker exec -i stadtsammeln-db-1 psql -U postgres -d postgres -X -q -At -F ' ' -v ON_ERROR_STOP=1 -f - \
    | python3 -c '
import sys
rows = [l.split(" ", 1) for l in sys.stdin.read().splitlines() if l.strip()]
for pseudonym, role in rows:
    print(pseudonym, "ist jetzt", role + ".")
if not rows:
    print("Keine Person mit dieser ID gefunden.")'
  exit 0
fi

if [[ "$target" == --linked ]]; then
  export SUPABASE_ACCESS_TOKEN="$(cat supabase.key)"
fi
supabase db query "$target" "$query" \
  | python3 -c '
import json, sys
t = sys.stdin.read()
rows = json.loads(t[t.find("{"):]).get("rows") or []
for r in rows:
    print(r["pseudonym"], "ist jetzt", r["role"] + ".")
if not rows:
    print("Keine Person mit dieser ID gefunden.")'
