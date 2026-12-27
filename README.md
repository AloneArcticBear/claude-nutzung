<!-- claude -->
# Claude Nutzung

Kleine macOS-App für die Menüleiste, die deine Claude-Nutzung anzeigt. Ohne Session-Key: Die App fragt das installierte Claude Code und liest selbst weder Key noch Token.

## Funktionen

- Sitzungs- und Wochenlimit mit Reset-Zeit und Prognose, ob es bis dahin reicht
- Menüleiste: 9 Symbole, Prozentzahl mit Farbverlauf, Countdown bis zum Reset; wahlweise Sitzung, Woche oder der höhere Wert
- Mitteilungen bei einstellbaren Schwellen und wenn das Limit wieder frei ist
- Statistik: Verlauf, Tokens pro Tag, nach Modell und Projekt, Aktivität nach Wochentag und Uhrzeit
- Schätzung, welcher Anteil von claude.ai und anderen Geräten kommt

## Voraussetzungen

- macOS 14 oder neuer
- [Claude Code](https://code.claude.com/docs/en/setup), angemeldet mit einem Claude-Abo
- Xcode Command Line Tools (`xcode-select --install`), Xcode selbst ist nicht nötig

## Bauen

```bash
./build.sh           # baut nach build/
./build.sh install   # baut, installiert nach /Applications und startet die App
./test.sh            # Logiktests
```

## Datenschutz

Alles bleibt auf dem Mac. Aus den Claude-Code-Protokollen in `~/.claude/projects` wertet die App nur Tokenzahlen, Modell, Zeitpunkt und Projektordner aus, keine Gesprächsinhalte. Der Verlauf liegt in `~/Library/Application Support/ClaudeNutzung`.

## Grenzen

- Die verwendete Schnittstelle von Claude Code (`get_usage`) ist als experimentell gekennzeichnet und kann sich ändern.
- Tokenzahlen gibt es nur für Claude Code auf diesem Mac, nicht für Chats auf claude.ai.
- Die Herkunftsschätzung beruht auf API-Preisen als Gewichtung und ist nur ein Näherungswert.

Dies ist kein offizielles Produkt von Anthropic.
