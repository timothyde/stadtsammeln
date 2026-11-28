# Hosting

Ein Server mit Docker Compose, ohne Coolify (`unterlagen/web.md`, „Betrieb“): Caddy für Zertifikate, Grundkarte und Reverse Proxy, die Web-App (`web/`) und der Anlege-Job (`jobs/anlegen/`). Supabase läuft zunächst in der Cloud.

**Stand:** 28.11.2026. Live unter https://stadtsammeln.timothy.de: Caddy mit Zertifikat von Let's Encrypt, Web-App und Anlege-Job laufen gegen die Supabase Cloud, Grundkarte vorerst von OpenFreeMap. In Supabase stehen Site-URL und Weiterleitung auf der Domain. Der Mailversand über Lettermint ist im Job und in Supabase Auth eingetragen, mit deutschen Vorlagen mit Code und Link. Er läuft, sobald Lettermint das Konto geprüft hat und SMTP im Projekt eingeschaltet ist (am 28.11. lehnte Lettermint die Anmeldung deshalb noch ab). Bis dahin bleiben Mails des Jobs in der Warteschlange.

## Server

- **Hetzner-Projekt „Stadtsammeln“:** Server `stadtsammeln`, CX23 (2 vCPU x86, 4 GB RAM, 40 GB SSD) in Nürnberg mit Debian 13, IPv4 159.69.219.229 und IPv6 2a01:4f8:1c1a:d2b8::/64. Er kostet 7,13 € brutto im Monat und läuft ohne Backup, weil auf ihm keine eigenen Daten liegen.
- **Firewall `stadtsammeln`:** nur SSH (22), HTTP (80), HTTPS (443 TCP und UDP) und Ping.
- **Zugang:** nur per Schlüssel (`~/.ssh/stadtsammeln_hetzner`, `ssh stadtsammeln`), Passwörter sind aus. Der API-Schlüssel des Projekts liegt am Mac in `hetzner.key` im Repository (über `*.key` von Git ausgeschlossen) und wird nie ausgegeben:

  ```bash
  curl -H @<(printf 'Authorization: Bearer %s\n' "$(cat hetzner.key)") https://api.hetzner.cloud/v1/servers
  ```

- **Eingerichtet:**
  - Docker 26 mit Compose und Buildx aus Debian (`docker.io`, `docker-cli`, `docker-compose`, `docker-buildx`), Container-Logs höchstens 3 × 10 MB.
  - `unattended-upgrades` für Sicherheitsupdates, 2 GB Swap, Zeitzone Europe/Berlin.
- **Domain:** `stadtsammeln.timothy.de`, A- und AAAA-Eintrag in der DNS-Zone von `timothy.de` bei IONOS (`159.69.219.229` und `2a01:4f8:1c1a:d2b8::1`).
- **Mailversand:** Lettermint, Projekt mit der Absenderdomain `stadtsammeln.timothy.de`. Dafür stehen bei IONOS drei CNAME-Einträge (`lm-bounces.stadtsammeln` sowie `lm1._domainkey.stadtsammeln` und `lm2._domainkey.stadtsammeln` für DKIM), DMARC gilt über `_dmarc.timothy.de` mit. SMTP über `smtp.lettermint.co`, Port 587 mit STARTTLS (`SMTP_SECURE=false`), Nutzer `lettermint`, Passwort ist das API-Token des Projekts (am Mac in `lettermint.key`, über `*.key` von Git ausgeschlossen). SMTP muss im Projekt bei Lettermint eingeschaltet sein. Absender `Stadtsammeln <noreply@stadtsammeln.timothy.de>`:
  - für den Job in der `.env` auf dem Server,
  - für Anmeldemails in den Auth-Einstellungen der Supabase Cloud (Management-API, `PATCH /v1/projects/<ref>/config/auth` mit `smtp_*`), dort auch höchstens 30 Mails je Stunde und die Vorlagen aus `supabase/templates/` für Anmeldung (`magic_link`) und Erstanmeldung (`confirmation`). Ändert sich eine Vorlage, beide Felder `mailer_templates_*_content` neu setzen.
- **Code auf den Server bringen:** Das Repository hat kein Remote, deshalb kopiert der Mac nur die nötigen Ordner nach `/opt/stadtsammeln`, ohne Schlüssel und `.env`. Danach auf dem Server bauen und neu starten:

  ```bash
  git ls-files -co --exclude-standard -- .dockerignore hosting web jobs supabase/functions/_shared \
    | grep -vE '(^|/)\.env$|\.key$' \
    | COPYFILE_DISABLE=1 tar -cz --no-xattrs -T - \
    | ssh stadtsammeln 'cd /opt/stadtsammeln && rm -rf web jobs supabase && tar -xz'
  ssh stadtsammeln 'cd /opt/stadtsammeln/hosting && docker compose up -d --build'
  ```

- **`.env` auf dem Server** (`/opt/stadtsammeln/hosting/.env`, nur für root lesbar): Domain, Adresse und Schlüssel der Supabase Cloud, SMTP von Lettermint. Geschrieben vom Mac per `ssh` aus `supabase projects api-keys` und `lettermint.key`, ohne die Schlüssel auszugeben (das Token über stdin, nicht in der Kommandozeile).

## Einrichten

1. **Server:** siehe oben. Für einen neuen Server dasselbe noch einmal, mit Firewall nur für 22, 80 und 443.
2. **Domain:** A- und AAAA-Eintrag auf den Server.
3. **Repository** auf den Server holen, dann in `hosting/`:

   ```bash
   cp .env.example .env && chmod 600 .env   # Werte eintragen
   ```

4. **Grundkarte:** Seit 28.11.2026 betreiben wir vorerst keine eigene. Die Web-App lädt wie die App den Stil „positron“ von OpenFreeMap (`BASEMAP` leer, die CSP in `web/svelte.config.js` erlaubt `tiles.openfreemap.org`, die Datenschutzerklärung nennt den Dienst). Für eine eigene Grundkarte später den Auszug für Deutschland als PMTiles nach `hosting/karte/deutschland.pmtiles` legen (mehrere GB, deshalb nicht im Repository), `BASEMAP=/karte/deutschland.pmtiles` setzen, OpenFreeMap aus CSP und Datenschutzerklärung nehmen und neu bauen:

   ```bash
   pmtiles extract https://build.protomaps.com/<JJJJMMTT>.pmtiles karte/deutschland.pmtiles --bbox=5.8,47.2,15.1,55.1 --maxzoom=15
   ```

   Caddy liefert sie unter `/karte/deutschland.pmtiles` aus, Glyphen und Symbole bringt die Web-App mit.
5. **Supabase Cloud:** Migrationen einspielen (`supabase db push`), die Daten aus OpenStreetMap einspielen (am Mac aufbereitet, `osm/README.md`; Server und Job brauchen dafür nichts). `osm/aufbereiten.sh einspielen` liest sie aus `osm/daten/` im Repository, `einspielen-cloud` schickt sie ohne Datenbankpasswort über die Management-API (am 28.11.2026 so für NRW). Nordrhein-Westfalen braucht 218 MB und passt in Free (500 MB), ganz Deutschland 1,52 GB, dafür Pro oder Postgres auf dem eigenen Server. **Erst danach** Edge Functions, Job und Web-App deployen: Ohne Migration `20261128160000_osm.sql` und gefüllte Tabellen `osm.*` legen sie keine Challenge an und finden keine Kommune. Dann in den Auth-Einstellungen die Site-URL `https://<Domain>` und die Weiterleitung `https://<Domain>/auth/callback` eintragen, SMTP des Mailversands hinterlegen (siehe „Mailversand“ oben) und TOTP für MFA einschalten. Die Mailvorlagen für Anmeldung und Erstanmeldung brauchen Link und Code (`{{ .Token }}`), sie liegen in `supabase/templates/`.
6. **Starten:**

   ```bash
   docker compose up -d --build
   docker compose logs -f job
   ```

## Was wo liegt

| Datei | Inhalt |
|---|---|
| `docker-compose.yml` | Dienste `caddy`, `web`, `job` |
| `Caddyfile` | HTTPS, Grundkarte, Proxy; Logs mit gekürzter IP, ohne Query und Cookies, 7 Tage |
| `.env.example` | alle Variablen ohne Werte |
| `karte/` | Grundkarte (nicht im Git) |
| `../web/Dockerfile`, `../jobs/anlegen/Dockerfile` | Images, gebaut aus dem Repository |

## Daten und Logs

- Der Dienstschlüssel steht nur in `.env` und nur im Container `job`. Die Web-App bekommt den anon-Schlüssel.
- Caddy kürzt IP-Adressen (IPv4 auf /24, IPv6 auf /48) und löscht Logs nach 7 Tagen. Web-App und Job schreiben keine Koordinaten, Flächen oder Kontaktdaten ins Log.
- Images etwa monatlich neu bauen (`docker compose build --pull && docker compose up -d`).
- Der Job fragt keinen fremden Dienst mehr: Grenzen und Kacheln liest er aus Postgres. Die Daten aus OpenStreetMap frischt Timothy etwa monatlich am Mac auf (`osm/README.md`).
