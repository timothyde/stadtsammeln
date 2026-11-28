# Stadtsammeln

Native App für eine Müllsammel-Challenge in Sechseck-Kacheln (Arbeitstitel Mitmach-Challenge). Vor dem Bauen `unterlagen/technik.md` lesen (wie gebaut wird), bei Fragen zu Regeln und Zahlen `unterlagen/intern/konzept.md`. Widersprechen sich beide, gilt das technische Konzept.

- **Sprache:** Unterlagen und Texte in der App auf Deutsch mit korrekten Umlauten. Bezeichner im Code englisch (Tabellen, Funktionen, Typen), damit Postgres, die API und Swift ohne Sonderzeichen auskommen.
- **Regeln nur auf dem Server:** Kachel, Sammelzeit, Punkte, Teamfarbe und Verblassen rechnen SQL-Funktionen in Postgres. Die Apps schicken Standort, Foto und Antworten und zeigen an, was der Server zurückgibt. Keine Spielregel doppelt in Swift oder Kotlin.
- **Zahlen aus der Challenge:** Mindestzeit, Topf, Verblassen und alle anderen Werte kommen aus `challenge.rules` (Vorlagen in `technik.md`), nie als Konstanten in den Apps.
- **Schreiben nur über Funktionen:** Die App schreibt nie direkt in Tabellen, gelesen wird über Sichten mit Row Level Security.
- **Supabase:** Projekt `stadtsammeln` in Supabase Cloud (Irland, eu-west-1, Ref in `supabase/.temp/project-ref`), eingerichtet nur über die CLI und als Code in `supabase/`. Das Zugangstoken liegt in `supabase.key` und wird nur als `SUPABASE_ACCESS_TOKEN` an die CLI gegeben, nie ausgegeben, in andere Dateien kopiert oder committet. Datenbankpasswort und Projektschlüssel ebenso.
- **Standortdaten** nie in Logs, URLs, Commits oder Testdateien. Testdaten mit echten Spuren gehören nicht ins Repository.
- **Interne Unterlagen** (Gamification-Konzept, Umzug zu Hetzner, Protokoll des Rats, Recherche) liegen in `unterlagen/intern/`, einem eigenen Git-Repo, das nicht veröffentlicht wird; das Hauptrepo ignoriert den Ordner. In Worktrees fehlt er: dort im Hauptcheckout lesen und ändern (erster Eintrag von `git worktree list`) und Änderungen im Repo `unterlagen/intern/` committen. Nichts daraus in getrackte Dateien kopieren, die Dateien nie wieder ins Hauptrepo aufnehmen.
- Ändert sich eine Regel oder Entscheidung, `unterlagen/technik.md` bzw. `unterlagen/intern/konzept.md` mitpflegen und dort den **Stand** aktualisieren.
