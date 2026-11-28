#!/usr/bin/env bash
# Macht eine Person zum Admin (oder mit --zurueck wieder zur Spielerin).
# Die Nutzer-ID steht in der App unter „Ich“ und auf dem Beitrittsbildschirm.
#
#   scripts/admin-setzen.sh <nutzer-id>            in der Cloud
#   scripts/admin-setzen.sh <nutzer-id> --lokal    im lokalen Supabase
#   scripts/admin-setzen.sh <nutzer-id> --zurueck  Rolle wieder auf player
set -euo pipefail
cd "$(dirname "$0")/.."
id="${1:-}"
[[ "$id" =~ ^[0-9a-fA-F-]{36}$ ]] || { echo "Aufruf: scripts/admin-setzen.sh <nutzer-id> [--lokal] [--zurueck]" >&2; exit 1; }
target=--linked
role=admin
for arg in "${@:2}"; do
  case "$arg" in
    --lokal) target=--local ;;
    --zurueck) role=player ;;
    *) echo "Unbekannt: $arg" >&2; exit 1 ;;
  esac
done
if [[ "$target" == --linked ]]; then
  export SUPABASE_ACCESS_TOKEN="$(cat supabase.key)"
fi
supabase db query "$target" \
  "update game.profile set role = '$role' where user_id = '$(echo "$id" | tr 'A-F' 'a-f')' returning pseudonym, role" \
  | python3 -c '
import json, sys
t = sys.stdin.read()
rows = json.loads(t[t.find("{"):]).get("rows") or []
for r in rows:
    print(r["pseudonym"], "ist jetzt", r["role"] + ".")
if not rows:
    print("Keine Person mit dieser ID gefunden.")'
