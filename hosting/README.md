# Hosting

Ein Server mit Docker Compose, ohne Coolify (`unterlagen/web.md`, „Betrieb“): Caddy für Zertifikate, Grundkarte und Reverse Proxy, die Web-App (`web/`) und der Anlege-Job (`jobs/anlegen/`). Supabase läuft zunächst in der Cloud.

**Stand:** 28.11.2026, Vorlage, noch nicht auf einem Server ausprobiert. Server, Domain und Mailversand sind nicht bestellt.

## Einrichten

1. **Server:** ein kleiner Hetzner-Server in der EU (Debian), Docker mit Compose-Plugin, `unattended-upgrades`. Firewall: nur 22, 80 und 443.
2. **Domain:** A- und AAAA-Eintrag auf den Server.
3. **Repository** auf den Server holen, dann in `hosting/`:

   ```bash
   cp .env.example .env && chmod 600 .env   # Werte eintragen
   ```

4. **Grundkarte:** den Auszug für Deutschland als PMTiles nach `hosting/karte/deutschland.pmtiles` legen, etwa mit dem `pmtiles`-Werkzeug aus dem täglichen Build von Protomaps (mehrere GB, deshalb nicht im Repository):

   ```bash
   pmtiles extract https://build.protomaps.com/<JJJJMMTT>.pmtiles karte/deutschland.pmtiles --bbox=5.8,47.2,15.1,55.1 --maxzoom=15
   ```

   Caddy liefert sie unter `/karte/deutschland.pmtiles` aus, Glyphen und Symbole bringt die Web-App mit.
5. **Supabase Cloud:** Migrationen einspielen (`supabase db push`), die Daten aus OpenStreetMap einspielen (am Mac aufbereitet, `osm/README.md`; Server und Job brauchen dafür nichts). `osm/aufbereiten.sh einspielen` liest sie aus `osm/daten/` im Repository. Nordrhein-Westfalen braucht 218 MB und passt in Free (500 MB), ganz Deutschland 1,52 GB, dafür Pro oder Postgres auf dem eigenen Server. **Erst danach** Edge Functions, Job und Web-App deployen: Ohne Migration `20261128160000_osm.sql` und gefüllte Tabellen `osm.*` legen sie keine Challenge an und finden keine Kommune. Dann in den Auth-Einstellungen die Site-URL `https://<Domain>` und die Weiterleitung `https://<Domain>/auth/callback` eintragen, SMTP des Mailversands hinterlegen und TOTP für MFA einschalten. Die Mailvorlage für den Magic Link sollte Link und Code (`{{ .Token }}`) enthalten.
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
