# Stadtsammeln

Arbeitstitel für die Mitmach-Challenge, entstanden auf dem AI for Good Retreat (27.–29.11.2026): wie das Stadtradeln, nur fürs Müllsammeln. Teams sammeln in Sechseck-Kacheln Punkte, wer dorthin geht, wo lange niemand war, bekommt mehr, und Kommunen vergleichen, wie viel ihres bebauten Gebiets gesäubert ist. Kostenlos und Open Source unter AGPL, zuerst als native iOS-App mit Supabase, danach Android.

**Stand:** 28.11.2026, erste Version gebaut, Ziel ist jetzt eine Produktivversion statt eines Kurztests: Die Retreat-Challenge spielt mit den Regeln einer Kommune, die Sonntags-Challenge ist gelöscht. Web-App gebaut und an die Cloud angebunden (läuft noch auf keinem Server), Teams offen oder nur mit Code

## Inhalt

| Ordner | Inhalt |
|---|---|
| `unterlagen/` | [Gamification-Konzept](unterlagen/konzept.md) (Teams, Kacheln, Wertung, Gegencheck, Datenschutz; Fassung 2 nach einem Rat aus Verteidiger und fünf Kritikern), [technisches Konzept](unterlagen/technik.md) (Architektur, Datenmodell, Challenges, Fahrplan), [Web-App](unterlagen/web.md) (Landingpage, Challenge-Anfragen, Freigabe, Betrieb auf Hetzner), [Protokoll des Rats](unterlagen/rat-protokoll.md) und [Recherche](unterlagen/recherche.md) zu ähnlichen Apps |
| `prototyp/` | Quelle des [klickbaren Prototyps](https://claude.ai/artifact/Srix2UzQBzSLTPiUT7yGSh) (Design-Artifact mit `canvas.json`): Seite „Startbildschirm“ vom 27.11.2026 (`Main.dc.html`) und Seite „Erststart“ vom 28.11.2026 (`Erststart.dc.html` zum Durchklicken, dazu je Bildschirm eine Tafel `E*.dc.html`); in `prototyp/web/` die Quelle des [Mockups der Web-App](https://claude.ai/artifact/5wP5N1TNdus4BrWTXw5sFQ) vom 28.11.2026 (Landingpage, Challenge anfragen, Freigabe, alle Challenges verwalten, Meine Challenges) |
| `supabase/` | Migrationen (Schema `game`, Regeln als SQL, Sichten, Speicher, Cron), Edge Functions `create_challenge` und `delete_challenge`, Prüfungen in `checks/` (Wertung, Teamminuten, Web-App, Löschfristen), Demo-Challenge in `demo/` |
| `web/` | Web-App (SvelteKit): Landingpage, Challenge-Seiten, Anmeldung, Anfragen, Meine Challenges, Freigabe und Verwaltung für den Super-Admin |
| `jobs/anlegen/` | Anlege-Job (Deno): Vorschau, Anlegen und Umrisse für Anfragen aus der Web-App, verschickt die Mails |
| `hosting/` | Vorlagen für den Server: Docker Compose mit Caddy, Web-App und Anlege-Job, Umgebung ohne Werte |
| `ios/` | SwiftUI-App (XcodeGen-Projekt `project.yml`, erzeugtes `Stadtsammeln.xcodeproj`) |
| `scripts/` | `ios-config.sh` (Verbindung für die App), `admin-setzen.sh` (Admin-Rolle), `demo.sh` (Demo-Challenge anlegen, auffrischen, prüfen, löschen), `stadt-challenge.ts` (Challenge für eine ganze Kommune, Stadtgrenze aus OpenStreetMap) |

Wie gebaut wird, was steht und was bis zur ersten öffentlichen Challenge fehlt: [technisches Konzept](unterlagen/technik.md), Abschnitte „Gebaut für die erste Version“ und „Fahrplan“.

**Vor dem Veröffentlichen prüfen,** ob `unterlagen/` mit ins öffentliche Repository soll. Konzept und Protokoll sind Arbeitsstände und nennen Timothy mit Namen.

## App aufs iPhone

Einmal am Mac:

1. `scripts/ios-config.sh` ausführen. Es schreibt Adresse und Schlüssel des Cloud-Projekts nach `ios/Config/Secrets.xcconfig` (nicht im Repository).
2. `ios/Stadtsammeln.xcodeproj` in Xcode öffnen. Unter Target „Stadtsammeln“ → „Signing & Capabilities“ das eigene Team wählen (eingetragen ist `FAE33P42H2`). Die Pakete lädt Xcode beim ersten Öffnen.

Für jedes iPhone (auch die der anderen):

1. iPhone per Kabel anschließen, entsperren, „Diesem Computer vertrauen“.
2. Auf dem iPhone den Entwicklermodus einschalten: Einstellungen → Datenschutz & Sicherheit → Entwicklermodus, dann Neustart. Der Schalter erscheint erst, nachdem das iPhone einmal an Xcode hing.
3. In Xcode oben das iPhone als Ziel wählen und ⌘R drücken. Xcode registriert das Gerät im Entwicklerkonto. Mit einem kostenlosen Apple-Konto geht das für höchstens drei Geräte, und die App läuft nur sieben Tage.
4. Beim ersten Start auf dem iPhone: Einstellungen → Allgemein → VPN & Geräteverwaltung → Entwickler-App → „Vertrauen“.

Für andere ohne Kabel geht es über TestFlight: `scripts/ios-testflight.sh` baut die App gegen die Cloud, prüft das Archiv und lädt es mit der nächsten freien Build-Nummer zu App Store Connect hoch (`--probe` baut und prüft nur). Den API-Schlüssel liest es aus `~/.config/factory/asc_api_key.json`. Interne Tester müssen im App-Store-Connect-Team stehen und brauchen keine Prüfung durch Apple. Sie stehen in App Store Connect unter Stadtsammeln → TestFlight in der internen Gruppe „Team“, die jeden neuen Build bekommt, und installieren die App über die App TestFlight.

Öffentliche Challenges findet die App beim ersten Start über den Standort oder den Ort, für private braucht es den Einladungscode („Ich habe einen Einladungscode“). Admin wird man, indem man die Nutzer-ID aus der App (Code-Bildschirm im Erststart oder „Ich“) an `scripts/admin-setzen.sh <nutzer-id>` gibt.

## Demo-Challenge

„AI For Good Retreat Challenge“ (bis 28.11.2026 „Demo Werne“) ist eine öffentliche Challenge über ganz Werne (Stadtgrenze, nur bebaute Kacheln), die der Erststart per Standort und unter „Werne“ findet, mit fünf ausgedachten Teams und zwei Wochen Spiel, damit die Karte nach der Verteilung nicht leer ist, dazu drei leere Teams für echte Teilnehmende (Türkise Tüten, Kippenjäger, Pfandpiraten). Seit 28.11.2026 abends gelten die Regeln einer Kommune: 10 Minuten je Kachel, fremde Wertungen erst nach Rundenende und frühestens nach 30 Minuten, Farbe und Name nur bei Teams ab fünf Mitgliedern, simulierte Standorte zählen nicht. Die drei leeren Teams, Grüne Füchse und Krümelkommando sind offen: Sie stehen in der Teamliste der App, und man tritt ohne Code bei. Zangenbande, Sack & Pack und Lippe-Libellen nehmen nur mit Code auf. Zwei Reviere liegen am Treffpunkt, dem Landhaus. Beitreten mit dem Einladungscode, direkt in ein Team mit dessen Teamcode:

```
scripts/demo.sh codes          # Einladungscode und Teamcodes
scripts/demo.sh auffrischen    # direkt vor dem Spielen: zwei Wochen bis jetzt neu nachspielen
scripts/demo.sh prüfen         # Sichten wie die App lesen und Regeln nachrechnen
scripts/demo.sh löschen        # Challenge und alle Demo-Konten entfernen
scripts/demo.sh anlegen        # neu anlegen (Deno), Treffpunkt von demo-leitung oder --lage BREITE,LÄNGE
```

Auffrischen löscht auch Runden echter Konten in der Demo-Challenge, Teams und Mitgliedschaften bleiben. Einzelheiten im [technischen Konzept](unterlagen/technik.md#demo-challenge).

## Lokal entwickeln

```
supabase start -x studio,imgproxy,vector,logflare,supavisor,mailpit
supabase migration up --local
scripts/ios-config.sh lokal
```

Danach baut Xcode gegen das lokale Supabase, der Simulator erreicht es unter 127.0.0.1. Mit `scripts/ios-config.sh` geht es zurück zur Cloud. Die Prüfung der Wertung: `supabase db query --linked -f supabase/checks/scoring.sql` (Cloud) bzw. über `psql` im Container `supabase_db_stadtsammeln` (lokal).

Für die Web-App `supabase start` ohne `mailpit` im `-x` (dort kommen die Anmeldelinks an, http://127.0.0.1:54324), dann:

```
cd web && cp .env.example .env && npm install   # in .env Adresse und anon-Schlüssel aus `supabase status`
cd web && npm run dev                           # http://localhost:5173
cd jobs/anlegen && deno task start              # mit SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY und WEB_URL in der Umgebung
```

Für die Karte einmal den kleinen Auszug der Grundkarte laden (`web/static/karte/README.md`). Super-Admin wird man wie in der App mit `scripts/admin-setzen.sh <nutzer-id> --lokal`, die Web-App verlangt dann beim ersten Öffnen von „Freigabe“ einen zweiten Faktor. Prüfen: `npm run check` und `npm test` in `web/`, `deno task test` in `jobs/anlegen/`, dazu `supabase/checks/web_flow.sql` und `web_retention.sql`.

## Herkunft

Die Unterlagen lagen zuerst im Hub unter `gründungen/ai-for-good-retreat/mitmach-challenge/` und sind dort in der Git-Historie nachvollziehbar. Der Vorgang zum Retreat (`~/timothys-hub/gründungen/ai-for-good-retreat/vorgang.md`) verweist hierher.
