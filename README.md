<!-- claude -->
# Claude Nutzung

Kleine macOS-App für die Menüleiste, die deine Claude-Nutzung anzeigt. Ohne Session-Key: Die App fragt das installierte Claude Code und liest selbst weder Key noch Token.

## Funktionen

- Sitzungs- und Wochenlimit mit Reset-Zeit und Prognose, ob es bis dahin reicht
- Menüleiste: 9 Symbole, Prozentzahl mit Farbverlauf, Countdown bis zum Reset; wahlweise Sitzung, Woche oder der höhere Wert
- Mitteilungen bei einstellbaren Schwellen und wenn das Limit wieder frei ist
- Statistik: Verlauf, Tokens pro Tag, nach Modell und Projekt, Aktivität nach Wochentag und Uhrzeit
- Schätzung, welcher Anteil von claude.ai und anderen Geräten kommt
- Auf Wunsch Abgleich der Statistik mit deinen anderen Macs über iCloud Drive

## Voraussetzungen

- macOS 14 oder neuer
- [Claude Code](https://code.claude.com/docs/en/setup), angemeldet mit einem Claude-Abo

## Installieren

1. `Claude-Nutzung.zip` unter [Releases](https://github.com/AloneArcticBear/claude-nutzung/releases/latest) laden und entpacken.
2. „Claude Nutzung“ in den Ordner „Programme“ ziehen und öffnen.
3. Die App ist nicht mit einem Apple-Entwicklerkonto signiert, deshalb blockiert macOS den ersten Start. Unter **Systemeinstellungen → Datenschutz & Sicherheit** auf **Dennoch öffnen** klicken. Wer das nicht möchte, baut die App selbst.

## Selbst bauen

Nötig sind nur die Xcode Command Line Tools (`xcode-select --install`), nicht Xcode selbst.

```bash
./build.sh           # baut nach build/
./build.sh install   # baut, installiert nach /Applications und startet die App
./build.sh release   # baut für Apple Silicon und Intel und packt ein ZIP
./test.sh            # Logiktests
```

## Datenschutz

Ohne den iCloud-Abgleich bleiben alle Statistiken auf dem Mac. Aus den Claude-Code-Protokollen in `~/.claude/projects` wertet die App nur Tokenzahlen, Modell, Zeitpunkt und Projektordner aus, keine Gesprächsinhalte. Der Verlauf liegt in `~/Library/Application Support/ClaudeNutzung`.

Der Abgleich ist standardmäßig aus. Eingeschaltet legt jeder Mac eine Datei im Ordner „Claude Nutzung“ in deinem iCloud Drive ab. Darin stehen Computername, Zeitpunkte, Modelle, Projektnamen, Tokenzahlen und Antwort-IDs, aber keine Gesprächsinhalte. Beim Ausschalten wird die Datei dieses Macs wieder gelöscht.

## Grenzen

- Die verwendete Schnittstelle von Claude Code (`get_usage`) ist als experimentell gekennzeichnet und kann sich ändern.
- Tokenzahlen gibt es nur für Claude Code, nicht für Chats auf claude.ai.
- Die Herkunftsschätzung beruht auf API-Preisen als Gewichtung und ist nur ein Näherungswert.

Dies ist kein offizielles Produkt von Anthropic.

## Lizenz

[MIT](LICENSE)
