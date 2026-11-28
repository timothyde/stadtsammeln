#!/usr/bin/env bash
# Demo-Challenge „AI For Good Retreat Challenge“ (bis 28.11.2026 „Demo Werne“) auf dem
# Hetzner-Server: ganz Werne (Stadtgrenze, nur bebaute Kacheln) mit einer Karte, die nach
# laufendem Spiel aussieht, fünf ausgedachten Teams und Einzelnen ohne Team
# (Demo-Konten). Regeln wie eine Challenge der Kommune (Vorlage kommune_21), nur Dauer und bebaute
# Kacheln aus supabase/demo/rules.json.
#
#   scripts/demo.sh anlegen [--von CODE | --lage BREITE,LÄNGE] [--ags SCHLÜSSEL]
#       Legt 31 Demo-Konten an (Admin-API), merkt sich den Treffpunkt (Mittelpunkt der Challenge
#       mit dem Einladungscode CODE, Standard FDZASM, oder --lage; gibt es die Challenge nicht mehr,
#       bleibt der Treffpunkt, den demo-leitung schon hat), legt die Challenge für die
#       Kommune mit dem Gemeindeschlüssel an (Standard Werne, 05978040, über
#       scripts/stadt-challenge.ts), dazu Teams und Mitgliedschaften (supabase/demo/setup.sql),
#       und frischt auf.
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
#   scripts/demo.sh --lokal <befehl> …
#       Dasselbe gegen das lokale Supabase (supabase start). Ohne --lage kommt der Treffpunkt
#       dann aus der Cloud-Challenge mit dem Code von --von (Standard FDZASM), nur über eine
#       Shell-Variable. „löschen“ braucht lokal die Edge Functions (supabase functions serve).
#   scripts/demo.sh --cloud <befehl> …
#       Dasselbe gegen das alte Projekt in der Supabase Cloud (bis 28.11.2026 der Betrieb).
#
# Ohne Schalter gilt Supabase auf dem Hetzner-Server (unterlagen/intern/umzug-hetzner.md): SQL per ssh
# und psql im Container stadtsammeln-db-1, Schlüssel aus /opt/stadtsammeln/hosting/.env, API unter
# https://api.stadtsammeln.timothy.de.
#
# Demo-Konten heißen demo-leitung@ und demo-01@ bis demo-30@demo.stadtsammeln.invalid, mit
# app_metadata.demo. Der Treffpunkt steht nur in app_metadata.meeting_point von demo-leitung,
# nie in einer Datei oder Ausgabe.
# Der Dienstschlüssel kommt per ssh oder CLI, steht nur in einer Shell-Variable und geht nur über
# Prozess-Substitution an curl, nie in eine Datei oder Ausgabe.
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="AI For Good Retreat Challenge"
DOMAIN="demo.stadtsammeln.invalid"
LEADER_EMAIL="demo-leitung@$DOMAIN"
MEMBERS=30
AGS=05978040
SOURCE_CODE=FDZASM
LOCATION=""

TARGET=hetzner
case "${1:-}" in
  --lokal) TARGET=lokal; shift ;;
  --cloud) TARGET=cloud; shift ;;
esac
LOCAL=false
[[ "$TARGET" == lokal ]] && LOCAL=true
HETZNER_HOST=stadtsammeln
HETZNER_ENV=/opt/stadtsammeln/hosting/.env

case "$TARGET" in
  lokal)
    DB_TARGET=--local
    URL="http://127.0.0.1:54321" ;;
  cloud)
    [[ -f supabase.key ]] || { echo "supabase.key fehlt." >&2; exit 1; }
    export SUPABASE_ACCESS_TOKEN="$(cat supabase.key)"
    REF=$(cat supabase/.temp/project-ref)
    DB_TARGET=--linked
    URL="https://$REF.supabase.co" ;;
  hetzner)
    DB_TARGET=""
    URL="https://api.stadtsammeln.timothy.de" ;;
esac
ANON=""
SERVICE=""

# psql im Container, SQL von stdin (nie in der Kommandozeile, auch nicht über ssh).
psql_target() {
  if [[ "$TARGET" == hetzner ]]; then
    ssh "$HETZNER_HOST" docker exec -i stadtsammeln-db-1 psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 --csv -f -
  else
    docker exec -i supabase_db_stadtsammeln psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 --csv -f -
  fi
}

# SQL lokal, auf dem Hetzner-Server oder in der Cloud. Gibt das JSON der CLI aus, bricht bei
# Fehlern mit der Meldung ab.
sql() {
  local out err src
  # Lokal führt die CLI nur eine Anweisung je Aufruf aus. Dateien laufen dort über psql im
  # Container, das Ergebnis der letzten Abfrage kommt als dasselbe JSON zurück wie bei der CLI.
  # Auf dem Hetzner-Server läuft alles über psql.
  if { $LOCAL && [[ "${1:-}" == "-f" ]]; } || [[ "$TARGET" == hetzner ]]; then
    err=$(mktemp)
    if [[ "${1:-}" == "-f" ]]; then src="$(cat "$2")"; else src="$1"; fi
    if ! out=$(printf '%s\n' "$src" | psql_target 2>"$err"); then
      echo "SQL fehlgeschlagen:" >&2
      cat "$err" >&2
      rm -f "$err"
      exit 1
    fi
    rm -f "$err"
    printf '%s\n' "$out" | python3 -c '
import csv, io, json, sys
rows = list(csv.DictReader(io.StringIO(sys.stdin.read())))
conv = lambda v: {"t": True, "f": False}.get(v, None if v == "" else v)
print(json.dumps({"rows": [{k: conv(v) for k, v in r.items()} for r in rows]}))'
    return
  fi
  if ! out=$(supabase db query "$DB_TARGET" "$@" 2>&1); then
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
  if [[ "$TARGET" == hetzner ]]; then
    ANON=$(ssh "$HETZNER_HOST" "sed -n 's/^ANON_KEY=//p' $HETZNER_ENV")
    SERVICE=$(ssh "$HETZNER_HOST" "sed -n 's/^SERVICE_ROLE_KEY=//p' $HETZNER_ENV")
    [[ -n "$ANON" && -n "$SERVICE" ]] || { echo "Schlüssel auf dem Server nicht gefunden." >&2; exit 1; }
    return
  fi
  if $LOCAL; then
    keys=$(supabase status -o json 2>/dev/null)
    ANON=$(printf '%s' "$keys" | python3 -c 'import json,sys; t=sys.stdin.read(); print(json.loads(t[t.find("{"):]).get("ANON_KEY", ""))')
    SERVICE=$(printf '%s' "$keys" | python3 -c 'import json,sys; t=sys.stdin.read(); print(json.loads(t[t.find("{"):]).get("SERVICE_ROLE_KEY", ""))')
    [[ -n "$ANON" && -n "$SERVICE" ]] || { echo "Lokales Supabase läuft nicht (supabase start)." >&2; exit 1; }
    return
  fi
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
  sql "select case when t.is_open then 'Ohne Team, Einladungscode' when t.join_without_code then t.name || ' (offen)'
                   else t.name end as team,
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
        --ags) AGS="$2"; shift 2 ;;
        *) echo "Unbekannt: $1" >&2; exit 1 ;;
      esac
    done
    if [[ -n "$(challenge_id)" ]]; then
      echo "Die Demo-Challenge gibt es schon: scripts/demo.sh auffrischen oder erst löschen." >&2
      exit 1
    fi
    load_keys
    ensure_accounts

    # Lokal gibt es die Sonntags-Challenge nicht: Treffpunkt aus der Cloud-Challenge holen, nur in
    # eine Variable, nie in eine Datei oder Ausgabe.
    if $LOCAL && [[ -z "$LOCATION" ]]; then
      [[ -f supabase.key ]] || { echo "supabase.key fehlt, Treffpunkt mit --lage angeben." >&2; exit 1; }
      [[ "$SOURCE_CODE" =~ ^[A-Z0-9-]+$ ]] || { echo "--von braucht einen Einladungscode." >&2; exit 1; }
      LOCATION=$(SUPABASE_ACCESS_TOKEN="$(cat supabase.key)" supabase db query --linked \
          "select extensions.st_y(c.center::extensions.geometry) as lat,
                  extensions.st_x(c.center::extensions.geometry) as lon
           from game.challenge c where c.invite_code = '$SOURCE_CODE'" 2>/dev/null \
        | rows lat lon | tr '\t' ',')
      [[ -n "$LOCATION" ]] || { echo "Challenge $SOURCE_CODE in der Cloud nicht gefunden, Treffpunkt mit --lage angeben." >&2; exit 1; }
      ORIGIN="$SOURCE_CODE in der Cloud"
    fi

    # Treffpunkt in app_metadata von demo-leitung, ohne Umweg über die Shell, wenn er aus einer
    # Challenge kommt.
    if [[ -n "$LOCATION" ]]; then
      [[ "$LOCATION" =~ ^-?[0-9]+(\.[0-9]+)?,-?[0-9]+(\.[0-9]+)?$ ]] || { echo "--lage braucht BREITE,LÄNGE." >&2; exit 1; }
      point="jsonb_build_object('lat', ${LOCATION%,*}::float8, 'lon', ${LOCATION#*,}::float8)"
      from=""
      origin="${ORIGIN:---lage}"
    else
      point="jsonb_build_object('lat', extensions.st_y(c.center::extensions.geometry), 'lon', extensions.st_x(c.center::extensions.geometry))"
      from="from game.challenge c where c.invite_code = '$SOURCE_CODE' and"
      origin="$SOURCE_CODE"
      [[ "$SOURCE_CODE" =~ ^[A-Z0-9-]+$ ]] || { echo "--von braucht einen Einladungscode." >&2; exit 1; }
      # Die Sonntags-Challenge (FDZASM) ist seit 28.11.2026 gelöscht: Dann bleibt der Treffpunkt,
      # den demo-leitung schon hat (fehlt nach „löschen“, dann --lage).
      if [[ -z "$(sql "select 1 as x from game.challenge where invite_code = '$SOURCE_CODE'" | rows x)" ]] \
         && [[ -n "$(sql "select 1 as x from auth.users where email = '$LEADER_EMAIL' and raw_app_meta_data ? 'meeting_point'" | rows x)" ]]; then
        point="u.raw_app_meta_data -> 'meeting_point'"
        from=""
        origin="dem gespeicherten Treffpunkt von demo-leitung"
      fi
    fi
    set_point="update auth.users u set raw_app_meta_data = coalesce(u.raw_app_meta_data, '{}'::jsonb)
                 || jsonb_build_object('meeting_point', $point)
               ${from:-where} u.email = '$LEADER_EMAIL' returning u.id"
    [[ -n "$(sql "$set_point" | rows id)" ]] \
      || { echo "Challenge $SOURCE_CODE nicht gefunden, Treffpunkt mit --lage angeben." >&2; exit 1; }
    unset LOCATION point set_point

    leader_role admin
    trap 'leader_role player' EXIT
    token=$(leader_token)
    body=$(NAME="$NAME" AGS="$AGS" python3 -c '
import json, os
from datetime import datetime, timedelta, timezone
now = datetime.now(timezone.utc).replace(microsecond=0)
print(json.dumps({
  "name": os.environ["NAME"],
  "ags": os.environ["AGS"],
  "template": "kommune_21",
  "visibility": "public",
  "overrides": json.load(open("supabase/demo/rules.json")),
  "starts_at": (now - timedelta(days=14)).isoformat(),
  "ends_at": (now + timedelta(days=21)).isoformat(),
}))')
    echo "Lege „$NAME“ für das Gebiet $AGS an (Treffpunkt aus $origin) …"
    created=$(printf '%s' "$body" \
      | SUPABASE_URL="$URL" SUPABASE_ANON_KEY="$ANON" ADMIN_TOKEN="$token" SUPABASE_SERVICE_ROLE_KEY="$SERVICE" \
          deno run --quiet --allow-net --allow-env scripts/stadt-challenge.ts 2> >(sed 's/^/  /' >&2))
    unset body
    [[ -n "$created" ]] || { echo "stadt-challenge.ts ist fehlgeschlagen." >&2; exit 1; }
    printf '%s' "$created" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("  {city}: {tiles} Kacheln, {playable} spielbar, {named} mit Namen aus OpenStreetMap".format(**d))
if d.get("warning"): print("  Hinweis:", d["warning"])'
    # Kommune für die Anzeige und die Ortssuche im Erststart: Der Name der Challenge enthält den
    # Ort nicht, ohne municipality fände „Werne“ sie nicht. stadt-challenge.ts setzt sie nicht.
    read -r cid city < <(printf '%s' "$created" | python3 -c 'import json, sys; d = json.load(sys.stdin); print(d["id"], d["city"])')
    [[ "$cid" =~ ^[0-9a-f-]{36}$ ]] || { echo "Keine Challenge-ID von stadt-challenge.ts." >&2; exit 1; }
    city_sql=$(printf '%s' "$city" | sed "s/'/''/g")
    sql "update game.challenge set municipality = '$city_sql' where id = '$cid' returning id" >/dev/null
    echo "  Kommune: $city"
    unset created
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
