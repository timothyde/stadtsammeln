# Stadtsammeln

Arbeitstitel für die Mitmach-Challenge, entstanden auf dem AI for Good Retreat (27.–29.11.2026): wie das Stadtradeln, nur fürs Müllsammeln. Teams sammeln in Sechseck-Kacheln Punkte, wer dorthin geht, wo lange niemand war, bekommt mehr, und Kommunen vergleichen, wie viel ihres bebauten Gebiets gepflegt ist. Kostenlos und Open Source unter AGPL, zuerst als native iOS-App mit Supabase, danach Android.

**Stand:** 28.11.2026

## Inhalt

| Ordner | Inhalt |
|---|---|
| `unterlagen/` | [Gamification-Konzept](unterlagen/konzept.md) (Teams, Kacheln, Wertung, Gegencheck, Datenschutz; Fassung 2 nach einem Rat aus Verteidiger und fünf Kritikern), [technisches Konzept](unterlagen/technik.md) (Architektur, Datenmodell, Challenges, Fahrplan), [Protokoll des Rats](unterlagen/rat-protokoll.md) und [Recherche](unterlagen/recherche.md) zu ähnlichen Apps |
| `prototyp/` | Quelle des [klickbaren Prototyps des Startbildschirms](https://claude.ai/artifact/Srix2UzQBzSLTPiUT7yGSh) vom 27.11.2026 (Design-Artifact: `Main.dc.html` mit `canvas.json`) |

Der Code kommt daneben: `ios/`, später `android/`, und `supabase/` mit Schema, SQL-Funktionen und Edge Functions.

**Vor dem Veröffentlichen prüfen,** ob `unterlagen/` mit ins öffentliche Repository soll. Konzept und Protokoll sind Arbeitsstände und nennen Timothy mit Namen.

## Herkunft

Die Unterlagen lagen zuerst im Hub unter `gründungen/ai-for-good-retreat/mitmach-challenge/` und sind dort in der Git-Historie nachvollziehbar. Der Vorgang zum Retreat (`~/timothys-hub/gründungen/ai-for-good-retreat/vorgang.md`) verweist hierher.
