# Hosting

Ein Server mit Docker Compose, ohne Coolify (`unterlagen/web.md`, „Betrieb“): Caddy für Zertifikate, Grundkarte und Reverse Proxy, die Web-App (`web/`), der Anlege-Job (`jobs/anlegen/`) und seit 28.11.2026 auch Supabase selbst (Postgres, Auth, PostgREST, Realtime, Storage, Edge Functions, Envoy als Gateway). Warum und mit welchen Entscheidungen: `unterlagen/intern/umzug-hetzner.md`.

**Stand:** 28.11.2026. Live unter https://stadtsammeln.timothy.de, Grundkarte vorerst von OpenFreeMap. Supabase läuft auf dem Server mit allen Migrationen, ganz Deutschland in `osm.*` (1,54 GB) und grünen Prüfungen (`supabase/checks/`, Ende-zu-Ende über das Gateway). Die nächtliche Sicherung läuft, die Probe-Rücksicherung ist grün. Seit 28.11.2026 abends (18:46 UTC) sprechen Web-App und Job mit Supabase auf diesem Server, die Daten der Cloud samt Retreat-Challenge sind umgezogen (`umzug-hetzner.md`, „Umzug der Daten“). Die iOS-App tut das seit TestFlight-Build 0.1.0 (2) vom 28.11.2026, 0.1.0 (1) zeigt noch auf die Cloud. Mailversand über Lettermint läuft seit 28.11.2026 abends. Seit 28.11.2026, 19:14 UTC, läuft Caddy im Netz des Hosts, und Auth zählt seine Rate Limits auch für Besucher über IPv6 und über die Web-App je echter Adresse (siehe „Adressen“).

## Server

- **Hetzner-Projekt „Stadtsammeln“:** Server `stadtsammeln`, CX33 (4 vCPU x86, 8 GB RAM, 80 GB SSD) in Nürnberg mit Debian 13, IPv4 159.69.219.229 und IPv6 2a01:4f8:1c1a:d2b8::/64. Er kostet 10,70 € brutto im Monat. Server-Backups von Hetzner sind aus (entschieden), gesichert wird nur auf dem Server selbst (siehe „Backups“).
- **Firewall `stadtsammeln`:** nur SSH (22), HTTP (80), HTTPS (443 TCP und UDP) und Ping. Postgres hört nur auf 127.0.0.1, ebenso Web-App (3000) und Gateway (8000) für Caddy, Studio nur bei Bedarf.
- **Zugang:** nur per Schlüssel (`~/.ssh/stadtsammeln_hetzner`, `ssh stadtsammeln`), Passwörter sind aus. Der API-Schlüssel des Projekts liegt am Mac in `hetzner.key` im Repository (über `*.key` von Git ausgeschlossen) und wird nie ausgegeben:

  ```bash
  curl -H @<(printf 'Authorization: Bearer %s\n' "$(cat hetzner.key)") https://api.hetzner.cloud/v1/servers
  ```

- **Eingerichtet:**
  - Docker 26 mit Compose und Buildx aus Debian (`docker.io`, `docker-cli`, `docker-compose`, `docker-buildx`), Container-Logs höchstens 3 × 10 MB.
  - `unattended-upgrades` für Sicherheitsupdates, 2 GB Swap, Zeitzone Europe/Berlin.
  - systemd-Timer `stadtsammeln-backup.timer` für die nächtliche Sicherung (Units in `systemd/`).
- **Domains:** `stadtsammeln.timothy.de` (Web-App) und `api.stadtsammeln.timothy.de` (Supabase), je ein A- und AAAA-Eintrag in der DNS-Zone von `timothy.de` bei IONOS (`159.69.219.229` und `2a01:4f8:1c1a:d2b8::1`).
- **Mailversand:** Lettermint, Projekt mit der Absenderdomain `stadtsammeln.timothy.de`. Dafür stehen bei IONOS drei CNAME-Einträge (`lm-bounces.stadtsammeln` sowie `lm1._domainkey.stadtsammeln` und `lm2._domainkey.stadtsammeln` für DKIM), DMARC gilt über `_dmarc.timothy.de` mit. SMTP über `smtp.lettermint.co`, Port 587 mit STARTTLS (`SMTP_SECURE=false`), Nutzer `lettermint`, Passwort ist das API-Token des Projekts (am Mac in `lettermint.key`, über `*.key` von Git ausgeschlossen). SMTP muss im Projekt bei Lettermint eingeschaltet sein. Absender `Stadtsammeln <noreply@stadtsammeln.timothy.de>`, für den Job (`MAIL_FROM`) und für Auth (`SMTP_ADMIN_EMAIL`, `SMTP_SENDER_NAME`) in der `.env`. Die Vorlagen für Anmeldung und Erstanmeldung (`supabase/templates/`, mit Code `{{ .Token }}` und Link) liefert der Dienst `vorlagen` (Caddy-Image, nur Dateiserver) nur im Docker-Netz unter `http://vorlagen:8088` an Auth aus, die Betreffzeilen und höchstens eine Mail je Adresse und Minute stehen im Compose.
- **Code auf den Server bringen:** Das Repository hat kein Remote, deshalb kopiert der Mac nur die nötigen Dateien nach `/opt/stadtsammeln`, ohne Schlüssel und `.env`. Danach auf dem Server bauen und neu starten:

  ```bash
  git ls-files -co --exclude-standard -- .dockerignore hosting web jobs supabase/functions supabase/templates osm/aufbereiten.sh \
    | grep -vE '(^|/)\.env$|\.key$' \
    | COPYFILE_DISABLE=1 tar -cz --no-xattrs -T - \
    | ssh stadtsammeln 'cd /opt/stadtsammeln && rm -rf web jobs supabase && tar -xz && chown -R root:root .dockerignore hosting web jobs supabase osm'
  ssh stadtsammeln 'cd /opt/stadtsammeln/hosting && docker compose up -d --build && docker compose restart caddy vorlagen realtime functions api-gw'
  ```

  Der Neustart am Ende ist nötig, weil tar die Dateien neu anlegt: Caddy, die Vorlagen, Realtime, Edge Functions und Envoy sähen sonst weiter die alten Fassungen ihrer eingehängten Dateien. Die Datenbank bleibt dabei unberührt.
- **`.env` auf dem Server** (`/opt/stadtsammeln/hosting/.env`, nur für root lesbar): Domains, die Geheimnisse von Supabase (erzeugt auf dem Server von `schluessel.sh`, nie ausgegeben), SMTP von Lettermint. `SUPABASE_URL`, `SUPABASE_ANON_KEY` und `SUPABASE_SERVICE_ROLE_KEY` standen dort bis zum Umschalten mit den Werten der Cloud. Seitdem fehlen sie, und Web-App und Job nehmen das Supabase auf diesem Server. Die alte `.env` liegt als `.env.cloud` daneben (Rückweg: zurückkopieren und `docker compose up -d`). Die `.env` ist in keiner Sicherung: Geht sie verloren, sind mit `JWT_SECRET` alle Schlüssel und Sitzungen ungültig, und die App braucht einen neuen Build.

## Supabase auf dem Server

Nach dem offiziellen Compose von Supabase (`supabase/supabase`, Ordner `docker/`, Stand 28.11.2026), gekürzt um Analytics, Vector, Imgproxy, Supavisor und den Test-Mailserver. Die Versionen stehen fest:

| Dienst | Image | Aufgabe |
|---|---|---|
| `db` | `supabase/postgres:17.12.0.002` | Postgres wie in der Cloud, mit PostGIS und pg_cron |
| `auth` | `supabase/gotrue:v2.199.0` | Anmeldung (anonym, Mail mit Code, TOTP) |
| `rest` | `postgrest/postgrest:v14.18` | REST-API auf `public` |
| `realtime` | `supabase/realtime:v2.177.1` | Live-Meldungen |
| `storage` | `supabase/storage-api:v1.100.0` | Sackfotos und Umrisse, auf der Platte |
| `functions` | `supabase/edge-runtime:v1.79.2` | `create_challenge`, `delete_challenge` |
| `api-gw` | `envoyproxy/envoy:v1.39.6` | Gateway wie bei Supabase (Schlüssel, Pfade), ohne Zugriffslog |
| `studio`, `meta` | `supabase/studio:2026.11.23-sha-4a73166`, `supabase/postgres-meta:v0.100.1` | nur mit Profil `studio` |

- **Adressen:** Öffentlich ist nur `https://api.stadtsammeln.timothy.de` mit `/auth/v1`, `/rest/v1`, `/realtime/v1`, `/storage/v1` und `/functions/v1`, alles andere (Studio, `/pg/` von Meta) bekommt 404. Im Docker-Netz heißt das Gateway `http://api-gw:8000`.
- **Echte Besucher-Adresse für die Rate Limits von Auth:**
  - Caddy läuft im Netz des Hosts (`network_mode: host`) und lauscht selbst auf 80 und 443 (TCP und UDP). So sieht er die echte Adresse jedes Besuchers, auch über IPv6 und HTTP/3. Mit der Portweiterleitung von Docker kamen IPv6-Besucher über `docker-proxy` mit der Adresse des Docker-Netzes an, denn Docker 26 aus Debian hat IPv6-Weiterleitung (`ip6tables`) nur experimentell. Web-App und Gateway erreicht Caddy über `127.0.0.1:3000` und `127.0.0.1:8000`. Eine Admin-API hat Caddy nicht (`admin off`), neue Konfiguration per `docker compose restart caddy`.
  - Caddy setzt `X-Real-IP` auf die Adresse des Besuchers und überschreibt, was der Client schickt, für die API und für die Web-App. Auth zählt nach diesem Kopf (`GOTRUE_RATE_LIMIT_HEADER`).
  - Die Web-App spricht Supabase im Docker-Netz an (`SUPABASE_INTERNAL_URL=http://api-gw:8000`) und gibt die Adresse, die ihr Caddy mitgibt (`ADDRESS_HEADER=x-real-ip`), als `X-Real-IP` weiter (`web/src/lib/server/supabase.ts`). Sonst ginge sie über die öffentliche Adresse und `docker-proxy`, und alle Veranstalter teilten sich die Grenzen. Den Kopf selbst setzen können nur Dienste im Docker-Netz und auf dem Server, von außen erreicht man das Gateway nur über Caddy.
  - Je Adresse zählt Auth anonyme Anmeldungen (100 je Stunde), Codes anfordern und prüfen (je 30 in 5 Minuten), Token erneuern (150 in 5 Minuten) und den zweiten Faktor. Die 30 Mails je Stunde gelten für alle zusammen. Fehlt `X-Real-IP`, zählt Auth gar nicht; die Web-App schickt deshalb ohne Adresse „web“.
  - **Geprüft am 28.11.2026** mit `mitschnitt-x-real-ip.py` (gibt nur die Art der Adresse und einen Hash mit Wegwerf-Salz aus): Vorher kamen ein Test über IPv6 und ein falscher Code über die Web-App mit derselben Adresse aus dem Docker-Netz an, also im selben Topf. Nachher kamen direkte Anfragen über IPv4, IPv6 (vom Server über seine öffentliche Adresse) und HTTP/3 und dieselben Anfragen über die Web-App mit der echten Adresse an, jeweils mit gleichem Hash. Ein mitgeschicktes `X-Real-IP`, `X-Forwarded-For` oder `Sb-Forwarded-For` änderte nichts. Mit einer Adresse des Docker-Netzes stehen im Caddy-Log nur noch die Anfragen des Jobs, der über die öffentliche Adresse mit dem Dienstschlüssel arbeitet.
- **Schlüssel:** `schluessel.sh` trägt fehlende Geheimnisse in die `.env` ein und erzeugt daraus anon- und Dienstschlüssel (HS256-JWTs, 5 Jahre gültig). Es gibt nur die Namen aus. Der anon-Schlüssel steckt in App und Web-App, der Dienstschlüssel nur im Job und in den Edge Functions.
- **Daten:** Datenbank in `/opt/stadtsammeln/daten/db`, Speicher in `/opt/stadtsammeln/daten/storage`, beides nur für root. Im Volume `stadtsammeln_db-config` liegt `pgsodium_root.key` für den Vault (bisher ungenutzt, 0 Geheimnisse); das Volume nie löschen.
- **Migrationen** vom Mac über einen SSH-Tunnel, das Passwort nur in einer Variable:

  ```bash
  ssh -f -N -o ExitOnForwardFailure=yes -L 54329:127.0.0.1:5432 stadtsammeln
  PGPASSWORD="$(ssh stadtsammeln "sed -n 's/^POSTGRES_PASSWORD=//p' /opt/stadtsammeln/hosting/.env")" \
    supabase db push --db-url 'postgresql://postgres@127.0.0.1:54329/postgres?sslmode=disable' --yes
  kill "$(lsof -t -iTCP:54329 -sTCP:LISTEN)"
  ```

  `sslmode=disable` ist richtig: Die Verbindung läuft durch den Tunnel, Postgres selbst spricht kein TLS.
- **Edge Functions** liegen als Dateien in `/opt/stadtsammeln/supabase/functions` (Deploy oben), der Router aus dem offiziellen Compose in `supabase/functions/main/`. Nach einer Änderung `docker compose restart functions`.
- **Prüfungen** (`supabase/checks/`, alles in Transaktionen mit Rollback) laufen vom Mac über ssh. Jede Zeile mit `f` ist ein Fehler:

  ```bash
  for f in supabase/checks/*.sql; do
    printf '%s: ' "$f"
    ssh stadtsammeln 'docker exec -i stadtsammeln-db-1 psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 -A -F "|" -f -' < "$f" | grep -c '|f|'
  done
  ```

  Am 28.11.2026 waren alle 181 Prüfungen grün, dazu Ende-zu-Ende über das Gateway mit einem Wegwerfkonto: anlegen über die Admin-API, anmelden, PostgREST, `create_challenge` mit Kacheln aus `osm.*` und Umrissen im Speicher, `delete_challenge`, Konto löschen.
- **Skripte** sprechen ohne Schalter den Server an (`scripts/demo.sh`, `scripts/admin-setzen.sh`, `scripts/ios-config.sh`). SQL geht dabei über stdin an psql im Container, nie über die Kommandozeile. `--cloud` bzw. `cloud` nimmt das alte Projekt, `--lokal` das lokale Supabase.
- **Studio** nur bei Bedarf, danach wieder stoppen:

  ```bash
  ssh stadtsammeln 'cd /opt/stadtsammeln/hosting && docker compose --profile studio up -d studio'
  ssh -N -L 54323:127.0.0.1:54323 stadtsammeln    # dann http://localhost:54323
  ssh stadtsammeln 'cd /opt/stadtsammeln/hosting && docker compose --profile studio stop studio meta'
  ```

- **Logs:** Auth, Storage und Realtime nur Warnungen, Postgres nur fatale Fehler (sonst stünden die Abfragen von Realtime im Log). Envoy schreibt kein Zugriffslog, das einzige schreibt Caddy, gekürzt (siehe „Daten und Logs“).
- **Bekannte Grenze:** Im WLAN einer Veranstaltung hängen alle an einer Adresse und teilen sich die Rate Limits. Für größere Aktionen `GOTRUE_RATE_LIMIT_ANONYMOUS_USERS` vorher hochsetzen.

## Backups

- **Nächtlich um 3:40 UTC** (`stadtsammeln-backup.timer`, nach dem Fristenjob um 3:20 UTC) schreibt `backup.sh` nach `/opt/stadtsammeln/backup`, nur für root lesbar:
  - die Datenbank als `pg_dump` im Format custom, ohne die Zeilen in `osm.*` (kommen aus den Deutschland-Tabellen wieder), ohne das Protokoll von pg_cron und Auth und ohne flüchtige Realtime-Nachrichten,
  - den Speicherordner als `tar.gz`.
- **Aufbewahrung 7 Tage, nur auf dem Server** (entschieden, ohne Kopie woanders). Fällt der Server aus, sind die Spieldaten weg. Vor der ersten öffentlichen Challenge neu entscheiden.
- **Nachsehen:** `systemctl list-timers stadtsammeln-backup.timer`, `journalctl -u stadtsammeln-backup`, `/opt/stadtsammeln/hosting/backup.sh liste`.
- **Probe-Restore** einmal im Quartal und nach jedem Update von Supabase:

  ```bash
  ssh stadtsammeln /opt/stadtsammeln/hosting/backup.sh probe
  ```

  Spielt den neuesten Dump in einen Wegwerf-Container (dasselbe Image, ohne Netz, eigener Datenordner) und vergleicht mit dem Betrieb die Zeilen je Tabelle sowie Eigentümer und Rechte jedes Objekts. Ausgegeben werden nur Namen, Zahlen und Rechte. Exit 1 bei Fehlern oder abweichenden Rechten. Mit `BEHALTEN=1` bleibt der Container `stadtsammeln-probe` stehen, dann lassen sich die Prüfungen gegen ihn laufen (im Befehl oben `stadtsammeln-db-1` durch `stadtsammeln-probe` ersetzen).

  **Zuletzt am 28.11.2026,** nach dem Umschalten mit den umgezogenen Daten: 0 Fehler, 64 Tabellen und alle 1139 Objekte gleich. Bei der Probe davor liefen auch alle 181 Prüfungen gegen die Probe grün. Die erste Probe fand eine Lücke: pg_dump schreibt Rechte nur als Abweichung vom eingebauten Standard. Mit den Standardrechten des Images bekam anon nach einem schlichten `pg_restore --clean` wieder EXECUTE auf Funktionen, die die Migrationen zurückgenommen hatten. `backup.sh` legt deshalb die Erweiterungen vorab an, leert die Standardrechte und lässt Erweiterungen und vorhandene Schemas aus der Liste, die zurückgespielt wird.
- **Zurückspielen im Ernstfall** (auf demselben Server, die `.env` bleibt):

  ```bash
  cd /opt/stadtsammeln/hosting
  docker compose down                                  # Volumes bleiben, auch db-config
  mv ../daten/db ../daten/db.alt                       # erst löschen, wenn alles wieder läuft
  docker compose up -d db                              # frische Datenbank, nur die Init des Images
  ./backup.sh zurueckspielen /opt/stadtsammeln/backup/stadtsammeln-<JJJJMMTT>T<HHMM>Z.dump
  cd /opt/stadtsammeln && DATEN=/opt/stadtsammeln/osm-daten \
    PSQL="docker exec -i stadtsammeln-db-1 psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1" \
    bash osm/aufbereiten.sh einspielen                 # gut 5 Minuten
  cd hosting && docker compose up -d
  ```

  `zurueckspielen` verweigert eine Datenbank, in der es das Schema `game` schon gibt. Ist `daten/storage` leer, entpackt es den Speicher aus der Sicherung derselben Nacht. Danach die Prüfungen laufen lassen.

## Pflege

- **Supabase etwa monatlich:** Änderungen der Images lesen, Tags im Compose heben, `docker compose pull && docker compose up -d`, danach Prüfungen und Probe-Restore. Ein großes Postgres-Update (18) nur mit eigenem Plan.
- **Web-App und Job** etwa monatlich neu bauen (`docker compose build --pull && docker compose up -d web job`).
- **Daten aus OpenStreetMap** etwa monatlich am Mac aufbereiten und auf dem Server einspielen (`osm/README.md`).
- **Ausfallüberwachung:** vorerst keine (entschieden). Ein Ausfall fällt erst auf, wenn jemand App oder Website benutzt.

## Einrichten

1. **Server:** siehe oben. Für einen neuen Server dasselbe noch einmal, mit Firewall nur für 22, 80 und 443.
2. **Domains:** A- und AAAA-Eintrag für die Web-App und für `api.` auf den Server.
3. **Code** auf den Server bringen (siehe oben), dann in `hosting/`:

   ```bash
   cp .env.example .env && chmod 600 .env   # Domains, SMTP und Betreiber (Impressum) eintragen
   ./schluessel.sh                          # Geheimnisse von Supabase, gibt nur Namen aus
   docker compose up -d db auth rest realtime storage functions api-gw vorlagen
   ```

4. **Migrationen** per Tunnel (siehe „Supabase auf dem Server“), dann die Daten aus OpenStreetMap nach `/opt/stadtsammeln/osm-daten` kopieren und einspielen (`osm/README.md`). **Erst danach** Web-App und Job starten: Ohne Migration `20261128160000_osm.sql` und gefüllte Tabellen `osm.*` legen sie keine Challenge an und finden keine Kommune.
5. **Grundkarte:** Seit 28.11.2026 betreiben wir vorerst keine eigene. Die Web-App lädt wie die App den Stil „positron“ von OpenFreeMap (`BASEMAP` leer, die CSP in `web/svelte.config.js` erlaubt `tiles.openfreemap.org`, die Datenschutzerklärung nennt den Dienst). Für eine eigene Grundkarte später den Auszug für Deutschland als PMTiles nach `hosting/karte/deutschland.pmtiles` legen (mehrere GB, deshalb nicht im Repository), `BASEMAP=/karte/deutschland.pmtiles` setzen, OpenFreeMap aus CSP und Datenschutzerklärung nehmen und neu bauen:

   ```bash
   pmtiles extract https://build.protomaps.com/<JJJJMMTT>.pmtiles karte/deutschland.pmtiles --bbox=5.8,47.2,15.1,55.1 --maxzoom=15
   ```

   Caddy liefert sie unter `/karte/deutschland.pmtiles` aus, Glyphen und Symbole bringt die Web-App mit.
6. **Starten** und Backups einschalten:

   ```bash
   docker compose up -d --build
   cp systemd/stadtsammeln-backup.* /etc/systemd/system/ && systemctl daemon-reload
   systemctl enable --now stadtsammeln-backup.timer
   ./backup.sh && ./backup.sh probe
   ```

## Was wo liegt

| Datei | Inhalt |
|---|---|
| `docker-compose.yml` | Caddy (im Netz des Hosts), Mailvorlagen (`vorlagen`), Web-App, Job, Supabase; Studio und Meta im Profil `studio` |
| `Caddyfile` | HTTPS, Grundkarte, Proxy für Web-App und API mit `X-Real-IP`; Logs mit gekürzter IP, ohne Query und Cookies, 7 Tage |
| `.env.example` | alle Variablen ohne Werte |
| `schluessel.sh` | erzeugt die Geheimnisse von Supabase auf dem Server |
| `backup.sh` | Sicherung, Probe-Restore, Zurückspielen |
| `mitschnitt-x-real-ip.py` | zeigt, mit welcher Art von Adresse Anfragen bei Auth ankommen, ohne Adressen auszugeben |
| `systemd/` | Timer und Dienst für die nächtliche Sicherung |
| `supabase/api/` | Envoy aus dem offiziellen Compose, ohne Zugriffslog |
| `supabase/db/` | Init-Skripte der Datenbank (ohne `webhooks.sql` und die Teile für Analytics und Supavisor) |
| `supabase/functions/main/`, `supabase/realtime/` | Router der Edge Functions und Start von Realtime, unverändert aus dem offiziellen Compose |
| `karte/` | Grundkarte (nicht im Git) |
| `../web/Dockerfile`, `../jobs/anlegen/Dockerfile` | Images, gebaut aus dem Repository |

## Daten und Logs

- Auf dem Server liegen alle Daten des Spiels: Konten, Spuren, Runden, Sackfotos, Anfragen der Web-App. Zugang nur per Schlüssel, Datenbank und Studio nicht öffentlich.
- Der Dienstschlüssel steht nur in `.env` und in den Containern `job`, `storage`, `functions`, `api-gw` und `studio`. Die Web-App bekommt den anon-Schlüssel.
- Caddy kürzt IP-Adressen (IPv4 auf /24, IPv6 auf /48), entfernt Query, Cookies, Schlüssel und `X-Real-IP` und löscht Logs nach 7 Tagen. Envoy schreibt kein Zugriffslog. Web-App, Job und Edge Functions schreiben keine Koordinaten, Flächen oder Kontaktdaten ins Log.
- Der Job fragt keinen fremden Dienst mehr: Grenzen und Kacheln liest er aus Postgres.
