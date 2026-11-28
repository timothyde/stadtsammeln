#!/usr/bin/env bash
# Erzeugt die Geheimnisse für Supabase auf dem Server und trägt fehlende in .env ein. Vorhandene
# Werte bleiben unverändert, ausgegeben wird nur, welche Namen neu sind. Läuft auf dem Server:
#
#   ssh stadtsammeln 'cd /opt/stadtsammeln/hosting && ./schluessel.sh'
#
# anon- und Dienstschlüssel sind HS256-JWTs über JWT_SECRET, 5 Jahre gültig, wie bei Supabase.
# Ändert sich JWT_SECRET, sind alle Schlüssel und Sitzungen ungültig: dann ANON_KEY und
# SERVICE_ROLE_KEY aus .env löschen und das Skript erneut laufen lassen.
set -euo pipefail
cd "$(dirname "$0")"
umask 077
ENV=.env
[ -f "$ENV" ] || { echo "$ENV fehlt (cp .env.example .env)." >&2; exit 1; }
chmod 600 "$ENV"

wert() { sed -n "s/^$1=//p" "$ENV" | tail -n 1; }
neu=()
setze() {  # Name, Wert: nur, wenn der Name fehlt oder leer ist
  local name="$1" value="$2"
  [ -n "$(wert "$name")" ] && return 0
  if grep -q "^$name=" "$ENV"; then
    # Leere Zeile ersetzen, ohne den Wert in die Kommandozeile zu schreiben.
    NAME="$name" VALUE="$value" python3 -I -c '
import os
n, v = os.environ["NAME"], os.environ["VALUE"]
lines = open(".env").read().splitlines()
lines = [f"{n}={v}" if l == f"{n}=" else l for l in lines]
open(".env", "w").write("\n".join(lines) + "\n")'
  else
    printf '%s=%s\n' "$name" "$value" >> "$ENV"
  fi
  neu+=("$name")
}
zufall() { openssl rand -hex "$1"; }

setze POSTGRES_PASSWORD "$(zufall 24)"
setze JWT_SECRET "$(zufall 32)"
setze SECRET_KEY_BASE "$(zufall 32)"
setze REALTIME_DB_ENC_KEY "$(zufall 8)"          # 16 Zeichen, AES-128
setze PG_META_CRYPTO_KEY "$(zufall 16)"
setze DASHBOARD_PASSWORD "$(zufall 16)"
setze S3_PROTOCOL_ACCESS_KEY_ID "$(zufall 16)"
setze S3_PROTOCOL_ACCESS_KEY_SECRET "$(zufall 32)"

jwt() {  # Rolle; das Geheimnis kommt über die Umgebung, nicht über die Kommandozeile
  JWT_SECRET="$(wert JWT_SECRET)" ROLE="$1" python3 -I -c '
import base64, hashlib, hmac, json, os, time
b = lambda d: base64.urlsafe_b64encode(d).rstrip(b"=")
now = int(time.time())
head = b(json.dumps({"alg": "HS256", "typ": "JWT"}, separators=(",", ":")).encode())
body = b(json.dumps({"role": os.environ["ROLE"], "iss": "supabase", "iat": now,
                     "exp": now + 5 * 365 * 86400}, separators=(",", ":")).encode())
sig = b(hmac.new(os.environ["JWT_SECRET"].encode(), head + b"." + body, hashlib.sha256).digest())
print((head + b"." + body + b"." + sig).decode())'
}
setze ANON_KEY "$(jwt anon)"
setze SERVICE_ROLE_KEY "$(jwt service_role)"

if [ ${#neu[@]} -eq 0 ]; then
  echo "Alle Geheimnisse waren schon da, nichts geändert."
else
  echo "Neu in $ENV: ${neu[*]}"
fi
