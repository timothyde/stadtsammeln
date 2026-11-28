#!/usr/bin/env bash
# Demo-Challenge „Demo Werne“ in der Cloud: eine Karte, die nach laufendem Spiel aussieht,
# mit fünf ausgedachten Teams und Einzelnen im offenen Team (Demo-Konten).
#
#   scripts/demo.sh anlegen [--von CODE | --lage BREITE,LÄNGE] [--radius METER]
#       Legt 31 Demo-Konten an (Admin-API), die Challenge über die Edge Function create_challenge
#       (Mittelpunkt aus der Challenge mit dem Einladungscode CODE, Standard FDZASM, oder --lage),
#       Teams und Mitgliedschaften (supabase/demo/setup.sql) und frischt auf.
#   scripts/demo.sh auffrischen
#       Löscht alle Runden, Wertungen und Sackfotos der Demo-Challenge (auch die echter Konten) und
#       spielt zwei Wochen bis jetzt neu nach (supabase/demo/refresh.sql). Teams bleiben.
#   scripts/demo.sh prüfen
#       Liest die Sichten wie die App, als Demo-Mitglied und als frisches Konto (supabase/demo/check.sql).
#   scripts/demo.sh codes
#       Einladungscode der Challenge und Teamcodes.
#   scripts/demo.sh löschen
#       Löscht die Challenge über die Edge Function delete_challenge und alle Demo-Konten.
#
# Demo-Konten heißen demo-leitung@ und demo-01@ bis demo-30@demo.stadtsammeln.invalid, mit
# app_metadata.demo. Die Lage geht nur im Body an die Edge Function, nie in die Ausgabe.
# Der Dienstschlüssel kommt per CLI, steht nur in einer Shell-Variable und geht nur über
# Prozess-Substitution an curl, nie in eine Datei oder Ausgabe.
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="Demo Werne"
DOMAIN="demo.stadtsammeln.invalid"
LEADER_EMAIL="demo-leitung@$DOMAIN"
MEMBERS=30
RADIUS=1000
SOURCE_CODE=FDZASM
LOCATION=""

[[ -f supabase.key ]] || { echo "supabase.key fehlt." >&2; exit 1; }
export SUPABASE_ACCESS_TOKEN="$(cat supabase.key)"
REF=$(cat supabase/.temp/project-ref)
URL="https://$REF.supabase.co"
ANON=""
SERVICE=""

# SQL in der Cloud. Gibt das JSON der CLI aus, bricht bei Fehlern mit der Meldung ab.
sql() {
  local out
  if ! out=$(supabase db query --linked "$@" 2>&1); then
    echo "SQL fehlgeschlagen:" >&2
    printf '%s\n' "$out" | python3 -c '
import json, sys
t = sys.stdin.read()
try:
    print(json.loads(t[t.find("{"):])["error"]["message"])
except Exception:
    print(t)' >&2
    exit 1
  fi
  printf '%s\n' "$out"
}

# Zeilen mit Tabs als Tabelle, eingerückt (zählt Zeichen, nicht Bytes, wegen der Umlaute).
table() {
  python3 -c '
import sys
rows = [l.rstrip("\n").split("\t") for l in sys.stdin if l.strip()]
w = [max(len(r[i]) for r in rows) for i in range(len(rows[0]))] if rows else []
for r in rows:
    print("  " + "  ".join(c.ljust(w[i]) for i, c in enumerate(r)).rstrip())'
}

# Zeilen aus dem JSON von sql, Spalten in der angegebenen Reihenfolge, getrennt durch Tabs.
rows() {
  python3 -c '
import json, sys
t = sys.stdin.read()
cols = sys.argv[1:]
for r in json.loads(t[t.find("{"):]).get("rows") or []:
    print("\t".join("" if r.get(c) is None else str(r.get(c)) for c in cols))' "$@"
}

load_keys() {
  local keys
  keys=$(supabase projects api-keys --project-ref "$REF" -o json 2>/dev/null)
  ANON=$(printf '%s' "$keys" | python3 -c 'import json,sys; print(next(k["api_key"] for k in json.load(sys.stdin) if k.get("name")=="anon"))')
  SERVICE=$(printf '%s' "$keys" | python3 -c 'import json,sys; print(next(k["api_key"] for k in json.load(sys.stdin) if k.get("name")=="service_role"))')
  [[ -n "$ANON" && -n "$SERVICE" ]] || { echo "Schlüssel nicht gefunden." >&2; exit 1; }
}

# Admin-API von Supabase Auth mit dem Dienstschlüssel. Body von stdin.
admin_api() {
  local out
  if ! out=$(curl -sS --fail-with-body -X "$1" "$URL$2" \
      -H @<(printf 'apikey: %s\nAuthorization: Bearer %s\nContent-Type: application/json\n' "$SERVICE" "$SERVICE") \
      --data-binary @-); then
    echo "$1 $2 fehlgeschlagen: $out" >&2
    return 1
  fi
  printf '%s' "$out"
}

challenge_id() {
  sql "select c.id from game.challenge c join auth.users u on u.id = c.created_by
       where u.email = '$LEADER_EMAIL'" | rows id
}

leader_id() {
  sql "select id from auth.users where email = '$LEADER_EMAIL'" | rows id
}

leader_role() {
  sql "update game.profile set role = '$1' where user_id = (select id from auth.users where email = '$LEADER_EMAIL')" >/dev/null
}

# Zugangstoken für demo-leitung: neues Zufallspasswort über die Admin-API, dann anmelden.
leader_token() {
  local id pw
  id=$(leader_id)
  pw=$(openssl rand -hex 24)
  printf '{"password":"%s"}' "$pw" | admin_api PUT "/auth/v1/admin/users/$id" >/dev/null
  printf '{"email":"%s","password":"%s"}' "$LEADER_EMAIL" "$pw" \
    | curl -sS --fail-with-body -X POST "$URL/auth/v1/token?grant_type=password" \
        -H @<(printf 'apikey: %s\nContent-Type: application/json\n' "$ANON") --data-binary @- \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])'
}

# Edge Function mit dem Token von demo-leitung. Body von stdin.
edge() {
  curl -sS -X POST "$URL/functions/v1/$1" \
    -H @<(printf 'apikey: %s\nAuthorization: Bearer %s\nContent-Type: application/json\n' "$ANON" "$2") \
    --data-binary @-
}

ensure_accounts() {
  local existing email n created=0
  existing=$(sql "select email from auth.users where email like '%@$DOMAIN'" | rows email)
  for n in leitung $(seq -w 1 "$MEMBERS"); do
    email="demo-$n@$DOMAIN"
    grep -qx "$email" <<<"$existing" && continue
    printf '{"email":"%s","email_confirm":true,"app_metadata":{"demo":"demo-werne"}}' "$email" \
      | admin_api POST /auth/v1/admin/users >/dev/null
    created=$((created + 1))
  done
  echo "Demo-Konten: $created neu, $(( MEMBERS + 1 - created )) schon da."
}

remove_photos() {
  local id=$1 names
  names=$(printf '{"prefix":"%s/","limit":1000}' "$id" | admin_api POST /storage/v1/object/list/bags \
    | python3 -c 'import json,sys; print(json.dumps([sys.argv[1] + "/" + f["name"] for f in json.load(sys.stdin) if f.get("id")]))' "$id")
  if [[ "$names" != "[]" ]]; then
    printf '{"prefixes":%s}' "$names" | admin_api DELETE /storage/v1/object/bags >/dev/null
    echo "Sackfotos gelöscht: $(python3 -c 'import json,sys; print(len(json.loads(sys.argv[1])))' "$names")"
  fi
}

refresh() {
  sql -f supabase/demo/refresh.sql | rows what value | table
}

show_codes() {
  local id=$1
  sql "select case when t.is_open then 'Offenes Team, Einladungscode' else t.name end as team,
              case when t.is_open then c.invite_code else t.code end as code,
              (select count(*) from game.team_member m where m.team_id = t.id and m.until is null) as members
       from game.team t join game.challenge c on c.id = t.challenge_id
       where c.id = '$id' order by t.is_open desc, t.name" \
    | rows team code members | sed 's/$/ Mitglieder/' | table
}

cmd="${1:-}"
shift || true
case "$cmd" in
  anlegen)
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --von) SOURCE_CODE="$2"; shift 2 ;;
        --lage) LOCATION="$2"; shift 2 ;;
        --radius) RADIUS="$2"; shift 2 ;;
        *) echo "Unbekannt: $1" >&2; exit 1 ;;
      esac
    done
    if [[ -n "$(challenge_id)" ]]; then
      echo "Die Demo-Challenge gibt es schon: scripts/demo.sh auffrischen oder erst löschen." >&2
      exit 1
    fi
    load_keys
    ensure_accounts

    if [[ -n "$LOCATION" ]]; then
      LAT="${LOCATION%,*}"
      LON="${LOCATION#*,}"
    else
      read -r LAT LON < <(sql "select extensions.st_y(center::extensions.geometry) as lat,
                                      extensions.st_x(center::extensions.geometry) as lon
                               from game.challenge where invite_code = '$SOURCE_CODE'" | rows lat lon) || true
      [[ -n "${LAT:-}" ]] || { echo "Challenge $SOURCE_CODE nicht gefunden, Lage mit --lage angeben." >&2; exit 1; }
    fi

    leader_role admin
    trap 'leader_role player' EXIT
    token=$(leader_token)
    body=$(LAT="$LAT" LON="$LON" NAME="$NAME" RADIUS="$RADIUS" python3 -c '
import json, os
from datetime import datetime, timedelta, timezone
now = datetime.now(timezone.utc).replace(microsecond=0)
print(json.dumps({
  "name": os.environ["NAME"],
  "lat": float(os.environ["LAT"]), "lon": float(os.environ["LON"]),
  "radius_m": int(os.environ["RADIUS"]),
  "template": "kurztest",
  "overrides": json.load(open("supabase/demo/rules.json")),
  "starts_at": (now - timedelta(days=14)).isoformat(),
  "ends_at": (now + timedelta(days=21)).isoformat(),
}))')
    unset LAT LON
    echo "Lege „$NAME“ an (Radius $RADIUS m, Lage aus ${LOCATION:+Argument}${LOCATION:-$SOURCE_CODE}) …"
    printf '%s' "$body" | edge create_challenge "$token" | python3 -c '
import json, sys
d = json.load(sys.stdin)
if "id" not in d:
    sys.exit("create_challenge: " + str(d.get("error", d)))
tiles, playable, named = d["tiles"], d["playable"], d.get("named", 0)
print(f"  {tiles} Kacheln, {playable} spielbar, {named} mit Namen aus OpenStreetMap"
      + ("" if d.get("osm", True) else " (ohne OpenStreetMap)"))
if d.get("warning"): print("  Hinweis:", d["warning"])'
    unset body
    echo "Teams und Mitgliedschaften …"
    sql -f supabase/demo/setup.sql | rows team code members | sed 's/$/ Mitglieder/' | table
    leader_role player
    trap - EXIT
    echo "Spiel der letzten zwei Wochen nachspielen …"
    refresh
    ;;

  auffrischen)
    id=$(challenge_id)
    [[ -n "$id" ]] || { echo "Keine Demo-Challenge. Erst scripts/demo.sh anlegen." >&2; exit 1; }
    load_keys
    remove_photos "$id"
    refresh
    ;;

  prüfen|pruefen)
    result=$(sql -f supabase/demo/check.sql | rows n who ok name detail \
      | awk -F'\t' '{ printf "%2s %-9s %-5s %s\n               %s\n", $1, $2, ($3 == "True" ? "ok" : "FEHLT"), $4, $5 }')
    printf '%s\n' "$result"
    if grep -q "FEHLT" <<<"$result"; then exit 1; fi
    ;;

  codes)
    id=$(challenge_id)
    [[ -n "$id" ]] || { echo "Keine Demo-Challenge." >&2; exit 1; }
    show_codes "$id"
    ;;

  löschen|loeschen)
    load_keys
    id=$(challenge_id)
    if [[ -n "$id" ]]; then
      leader_role admin
      trap 'leader_role player' EXIT
      token=$(leader_token)
      printf '{"challenge_id":"%s"}' "$id" | edge delete_challenge "$token" | python3 -c '
import json, sys
d = json.load(sys.stdin)
if "deleted" not in d:
    sys.exit("delete_challenge: " + str(d.get("error", d)))
print("Challenge gelöscht: {members} Mitglieder, {rounds} Runden, {scores} Wertungen, "
      "{tiles} Kacheln, {photos} Fotos.".format(**d))'
      trap - EXIT
    fi
    ids=$(sql "select id from auth.users where email like '%@$DOMAIN'" | rows id)
    n=0
    for uid in $ids; do
      admin_api DELETE "/auth/v1/admin/users/$uid" </dev/null >/dev/null
      n=$((n + 1))
    done
    echo "Demo-Konten gelöscht: $n."
    left=$(sql "select (select count(*) from auth.users where email like '%@$DOMAIN') as users,
                       (select count(*) from game.challenge c where c.name = '$NAME') as challenges" | rows users challenges)
    echo "Übrig: $(cut -f1 <<<"$left") Demo-Konten, $(cut -f2 <<<"$left") Challenges „$NAME“."
    ;;

  *)
    sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
    ;;
esac
