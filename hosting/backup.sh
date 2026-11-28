#!/usr/bin/env bash
# Nächtliche Sicherung auf dem Server (unterlagen/intern/umzug-hetzner.md, „Backups“): Datenbank als
# pg_dump im Format custom, ohne die Zeilen in osm.* (kommen aus den Deutschland-Tabellen wieder),
# ohne das Protokoll von pg_cron und von Auth und ohne flüchtige Realtime-Nachrichten, dazu der
# Speicherordner (Sackfotos, Umrisse). Aufbewahrung 7 Tage, nur für root lesbar. Gestartet vom
# systemd-Timer stadtsammeln-backup.timer; Fehler stehen im Journal
# (journalctl -u stadtsammeln-backup).
#
#   /opt/stadtsammeln/hosting/backup.sh               sichern
#   /opt/stadtsammeln/hosting/backup.sh liste         vorhandene Sicherungen
#   /opt/stadtsammeln/hosting/backup.sh probe [DUMP]  Probe-Restore des neuesten (oder dieses) Dumps
#   /opt/stadtsammeln/hosting/backup.sh zurueckspielen DUMP   Ernstfall, nur in eine frische Datenbank
#
# Die Probe spielt den Dump in einen Wegwerf-Container mit demselben Image und denselben
# Init-Skripten, ohne Netz und mit eigenem Datenordner, und vergleicht die Zeilen je Tabelle mit
# dem Betrieb, dazu Eigentümer und Rechte jedes Objekts (nur Namen, Zahlen und Rechte, keine
# Inhalte). Exit 1 bei Fehlern oder anderen Rechten. Danach ist der Container weg. Mit
# BEHALTEN=1 bleibt er stehen (stadtsammeln-probe), etwa um supabase/checks/ gegen ihn laufen zu
# lassen; wegräumen dann mit „docker rm -f stadtsammeln-probe“ und dem genannten Ordner.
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

# Zeilen je Tabelle, ohne die Tabellen, deren Zeilen nicht gesichert werden.
ZAEHLEN="select s.table_schema || '.' || s.table_name, x.n from information_schema.tables s,
  lateral (select (xpath('/row/c/text()', query_to_xml(format('select count(*) as c from %I.%I',
    s.table_schema, s.table_name), false, true, '')))[1]::text::bigint as n) x
  where s.table_type = 'BASE TABLE'
    and s.table_schema not in ('pg_catalog', 'information_schema', 'osm')
    and s.table_schema || '.' || s.table_name not in ('cron.job_run_details', 'auth.audit_log_entries')
    and not (s.table_schema = 'realtime' and s.table_name like 'messages%')
  order by 1;"

# Eigentümer und Rechte je Funktion, Tabelle, Sicht, Sequenz und Schema, dazu die Standardrechte.
# Rechte sortiert und NULL als Standard des Eigentümers, damit nur echte Unterschiede auffallen.
RECHTE="select k, o, a from (
  select 'f' as k, n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as o,
         p.proowner::regrole::text || ' ' || (select coalesce(string_agg(x::text, ',' order by x::text), '-') from unnest(coalesce(p.proacl, acldefault('f', p.proowner))) x) as a
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname not in ('pg_catalog', 'information_schema')
  union all
  select 'r', n.nspname || '.' || c.relname,
         c.relowner::regrole::text || ' ' || (select coalesce(string_agg(x::text, ',' order by x::text), '-') from unnest(coalesce(c.relacl, acldefault(case c.relkind when 'S' then 's' else 'r' end::\"char\", c.relowner))) x)
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where c.relkind in ('r', 'p', 'v', 'm', 'S', 'f') and n.nspname not in ('pg_catalog', 'information_schema')
      and n.nspname !~ '^pg_toast' and not (n.nspname = 'realtime' and c.relname ~ '^messages_')
  union all
  select 'n', n.nspname, n.nspowner::regrole::text || ' ' || (select coalesce(string_agg(x::text, ',' order by x::text), '-') from unnest(coalesce(n.nspacl, acldefault('n', n.nspowner))) x)
    from pg_namespace n where n.nspname !~ '^pg_' and n.nspname <> 'information_schema'
  union all
  select 'd', d.defaclrole::regrole::text || '/' || coalesce(nullif(d.defaclnamespace, 0)::regnamespace::text, '*')
           || '/' || d.defaclobjtype::text, (select coalesce(string_agg(x::text, ',' order by x::text), '-') from unnest(d.defaclacl) x)
    from pg_default_acl d
) x order by 1, 2;"

# Spielt einen Dump in die frische Datenbank im Container $1 (nur die Init des Images ist gelaufen,
# kein anderer Dienst hat sie schon benutzt). Setzt RESTORE_FEHLER auf die Zahl der Fehler von
# pg_restore. Nicht in $(…) aufrufen, dort bricht set -e nicht ab.
zurueckspielen() {
  local c="$1" dump="$2" schemas liste protokoll
  sql() { docker exec -i -e PGOPTIONS="-c client_min_messages=warning" "$c" psql -U supabase_admin -d postgres -X -q -At -v ON_ERROR_STOP=1 "$@"; }
  # 1. Diese Rolle legt sonst erst der Realtime-Dienst bei seinem ersten Start an.
  sql > /dev/null <<'SQL'
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'supabase_realtime_admin') then
    create role supabase_realtime_admin with noinherit nologin noreplication;
  end if;
end $$;
grant anon, authenticated, service_role to supabase_realtime_admin;
SQL
  # 2. Erweiterungen wie im Betrieb vorab anlegen, solange Event-Trigger und Standardrechte des
  #    Images greifen: Was die beim Anlegen vergeben, schreibt pg_dump nicht mit.
  docker exec -i "$c" pg_restore --section=pre-data -f - < "$dump" | grep '^CREATE EXTENSION' | sql > /dev/null
  # 3. Standardrechte leeren, der Dump legt genau die des Betriebs wieder an. pg_dump schreibt Rechte
  #    nur als Abweichung vom eingebauten Standard: Mit den Standardrechten des Images bekämen neu
  #    angelegte Funktionen und Tabellen in public und storage Rechte für anon, die die Migrationen
  #    zurückgenommen hatten, und später angelegte ebenso (am 28.11.2026 bei der ersten Probe gefunden).
  sql > /dev/null <<'SQL'
do $$ declare r record; begin
  for r in select distinct d.defaclrole::regrole::text as role, d.defaclnamespace as nsp,
                  case d.defaclobjtype when 'r' then 'tables' when 'S' then 'sequences' when 'f' then 'functions'
                    when 'T' then 'types' when 'n' then 'schemas' end as what,
                  case when a.grantee = 0 then 'public' else a.grantee::regrole::text end as grantee
             from pg_default_acl d, aclexplode(d.defaclacl) a
  loop
    execute format('alter default privileges for role %s %s revoke all on %s from %s', r.role,
      case when r.nsp = 0 then '' else 'in schema ' || r.nsp::regnamespace::text end, r.what, r.grantee);
  end loop;
  if exists (select 1 from pg_default_acl) then raise exception 'Standardrechte nicht leer'; end if;
end $$;
SQL
  # 4. Liste ohne Erweiterungen und ohne die Schemas, die es schon gibt: --clean würde sie sonst
  #    löschen und ohne die Rechte aus Schritt 2 und der Init neu anlegen.
  schemas=$(sql -c "select string_agg(nspname, '|') from pg_namespace" < /dev/null)
  liste=$(mktemp)
  docker exec -i "$c" pg_restore -l < "$dump" \
    | grep -v -E "^[0-9]+; [0-9]+ [0-9]+ (EXTENSION - |COMMENT - EXTENSION |SCHEMA - ($schemas) )" > "$liste"
  docker cp -q "$dump" "$c:/tmp/zurueck.dump"
  docker cp -q "$liste" "$c:/tmp/zurueck.liste"
  rm -f "$liste"
  protokoll=$(mktemp)
  docker exec "$c" pg_restore -U supabase_admin -d postgres --clean --if-exists -L /tmp/zurueck.liste /tmp/zurueck.dump \
    > "$protokoll" 2>&1 || true
  docker exec "$c" rm -f /tmp/zurueck.dump /tmp/zurueck.liste
  RESTORE_FEHLER=$(grep -c '^pg_restore: error' "$protokoll" || true)
  # Nur die Fehlermeldung, nie DETAIL oder CONTEXT (dort können Zeileninhalte stehen).
  grep '^pg_restore: error' "$protokoll" | sed 's/DETAIL.*//; s/CONTEXT.*//' | cut -c1-200 | sort | uniq -c | head -n 15 >&2 || true
  rm -f "$protokoll"
}

if [ "${1:-}" = probe ]; then
  dump="${2:-$(ls -1t "$ZIEL"/stadtsammeln-*Z.dump | head -n 1)}"
  [ -f "$dump" ] || { echo "Kein Dump gefunden." >&2; exit 1; }
  name=stadtsammeln-probe
  image="$(docker inspect -f '{{.Config.Image}}' "$(docker compose ps -q db)")"
  ordner="$(mktemp -d /opt/stadtsammeln/probe.XXXXXX)"
  umgebung="$ordner.env"
  pw="$(openssl rand -hex 16)"
  printf 'POSTGRES_PASSWORD=%s\nPGPASSWORD=%s\nPOSTGRES_DB=postgres\nPGDATABASE=postgres\nJWT_EXP=3600\nPOSTGRES_HOST=/var/run/postgresql\nPGPORT=5432\nPOSTGRES_PORT=5432\n' \
    "$pw" "$pw" > "$umgebung"
  aufraeumen() {
    rm -f "$umgebung"
    if [ "${BEHALTEN:-0}" = 1 ]; then
      echo "Container $name bleibt, Daten in $ordner."
    else
      docker rm -f "$name" > /dev/null 2>&1 || true
      rm -rf "$ordner"
    fi
  }
  trap aufraeumen EXIT
  t0=$(date +%s)
  docker rm -f "$name" > /dev/null 2>&1 || true
  docker run -d --name "$name" --network none --env-file "$umgebung" --shm-size 256m \
    -v "$PWD/supabase/db/realtime.sql:/docker-entrypoint-initdb.d/migrations/99-realtime.sql:ro" \
    -v "$PWD/supabase/db/roles.sql:/docker-entrypoint-initdb.d/init-scripts/99-roles.sql:ro" \
    -v "$PWD/supabase/db/jwt.sql:/docker-entrypoint-initdb.d/init-scripts/99-jwt.sql:ro" \
    -v "$ordner:/var/lib/postgresql/data" \
    "$image" postgres -c config_file=/etc/postgresql/postgresql.conf -c log_min_messages=fatal > /dev/null
  # Fertig ist die Init erst, wenn Postgres auf TCP hört (der Init-Server hört nur am Socket).
  for _ in $(seq 1 90); do
    docker exec "$name" pg_isready -U postgres -h localhost -q 2> /dev/null && break
    sleep 2
  done
  docker exec "$name" pg_isready -U postgres -h localhost -q || { echo "Probe-Container startet nicht." >&2; exit 1; }
  zurueckspielen "$name" "$dump"
  fehler=$RESTORE_FEHLER
  # Jobs von pg_cron in der Probe anhalten, damit sie während des Vergleichs nichts verändern.
  docker exec -i "$name" psql -U supabase_admin -d postgres -X -q -c "update cron.job set active = false" < /dev/null > /dev/null
  zeilen_betrieb=$(docker compose exec -T db psql -U supabase_admin -d postgres -X -At -F ' ' -c "$ZAEHLEN" < /dev/null)
  zeilen_probe=$(docker exec -i "$name" psql -U supabase_admin -d postgres -X -At -F ' ' -c "$ZAEHLEN" < /dev/null)
  rechte_betrieb=$(docker compose exec -T db psql -U supabase_admin -d postgres -X -At -F '|' -c "$RECHTE" < /dev/null)
  rechte_probe=$(docker exec -i "$name" psql -U supabase_admin -d postgres -X -At -F '|' -c "$RECHTE" < /dev/null)
  echo "Probe-Restore von $(basename "$dump") in $(( $(date +%s) - t0 )) s: $fehler Fehler bei pg_restore."
  FEHLER="$fehler" python3 -I - <(printf '%s\n' "$zeilen_betrieb") <(printf '%s\n' "$zeilen_probe") \
    <(printf '%s\n' "$rechte_betrieb") <(printf '%s\n' "$rechte_probe") <<'PY'
import os, sys
def read(path, sep):
    out = {}
    for line in open(path).read().splitlines():
        if not line.strip():
            continue
        if sep == " ":
            key, value = line.rsplit(" ", 1)
        else:
            kind, name, value = line.split("|", 2)
            key = kind + " " + name
        out[key] = value
    return out
rows_live, rows_probe = read(sys.argv[1], " "), read(sys.argv[2], " ")
acl_live, acl_probe = read(sys.argv[3], "|"), read(sys.argv[4], "|")
def diff(a, b):
    return [(k, a.get(k, "fehlt"), b.get(k, "fehlt")) for k in sorted(set(a) | set(b)) if a.get(k) != b.get(k)]
rows, acls = diff(rows_live, rows_probe), diff(acl_live, acl_probe)
print(f"Zeilen: {len(rows_live) - len(rows)} Tabellen gleich, {len(rows)} anders "
      "(im Betrieb kann seit dem Dump etwas dazugekommen sein).")
for t, a, b in rows:
    print(f"  anders: {t}: Betrieb {a}, Probe {b}")
print(f"Eigentümer und Rechte: {len(acl_live) - len(acls)} Objekte gleich, {len(acls)} anders.")
for t, a, b in acls[:20]:
    print(f"  anders: {t}: Betrieb {a}, Probe {b}")
sys.exit(1 if acls or int(os.environ["FEHLER"]) else 0)
PY
  exit $?
fi

# Ernstfall: nur in eine frische Datenbank (Ablauf in hosting/README.md, „Zurückspielen“).
if [ "${1:-}" = zurueckspielen ]; then
  dump="${2:?Aufruf: backup.sh zurueckspielen DUMP}"
  [ -f "$dump" ] || { echo "$dump fehlt." >&2; exit 1; }
  c="$(docker compose ps -q db)"
  [ -n "$c" ] || { echo "Der Dienst db läuft nicht (docker compose up -d db)." >&2; exit 1; }
  if [ "$(docker exec -i "$c" psql -U supabase_admin -d postgres -X -At -c "select count(*) from pg_namespace where nspname = 'game'" < /dev/null)" != 0 ]; then
    echo "Die Datenbank ist nicht frisch (Schema game vorhanden), nichts geändert." >&2
    exit 1
  fi
  zurueckspielen "$c" "$dump"
  fehler=$RESTORE_FEHLER
  echo "Zurückgespielt: $(basename "$dump"), $fehler Fehler bei pg_restore."
  speicher="${dump%.dump}-speicher.tar.gz"
  if [ -f "$speicher" ] && [ -z "$(ls -A "$DATEN/storage" 2> /dev/null)" ]; then
    tar -C "$DATEN" -xzf "$speicher"
    echo "Speicher aus $(basename "$speicher") entpackt."
  fi
  echo "Weiter: osm/aufbereiten.sh einspielen (Zeilen in osm.* sind nicht gesichert), dann docker compose up -d."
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
