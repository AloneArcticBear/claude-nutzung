<!-- claude -->
# Claude Nutzung

[English](README.md) · **Deutsch**

Kleine macOS-App für die Menüleiste, die deine Claude-Nutzung anzeigt. Ohne Session-Key: Die App fragt das installierte Claude Code und liest selbst weder Key noch Token.

**[Neueste Version laden](https://github.com/AloneArcticBear/claude-nutzung/releases/latest)** · macOS 14 oder neuer · kostenlos und quelloffen

![Limits, Uhrzeiten, Ursache eines Anstiegs und teuerste Gespräche](docs/screenshots-de.png)

*Screenshots mit erfundenen Beispieldaten.*

## Funktionen

### Limits im Blick

- Sitzungs- und Wochenlimit mit Reset-Zeit und Prognose, ob es bis dahin reicht
- Menüleiste: 9 Symbole, Prozentzahl mit Farbverlauf, Countdown bis zum Reset; wahlweise Sitzung, Woche oder der höhere Wert
- Mitteilungen bei einstellbaren Schwellen, bei zu hohem Tempo und wenn das Limit wieder frei ist
- Erinnert daran, bevor übriges Wochenlimit verfällt, empfiehlt, ab wann sich das Aufbrauchen lohnt, und bietet Aufträge für Claude Code an, die du anpassen kannst

### Verstehen, wohin das Limit geht

- **Was hat so viel verbraucht?** Ein Klick auf einen Anstieg im Verlauf zeigt Gespräch, Projekt, Modell und Mac dazu
- **Teuerste Gespräche** in Claude Code, Subagenten eingerechnet
- Schätzung, welcher Anteil von claude.ai und anderen Geräten kommt
- Gegenwert: was dieselbe Nutzung über die API etwa gekostet hätte

### Statistik

![Tokens pro Tag nach Mac, Monatsvergleich und Änderungsliste](docs/statistics-de.png)

- Verlauf über 6 Stunden bis 30 Tage, Tokens nach Tag, Modell und Projekt, Aktivität nach Wochentag und Uhrzeit
- Langzeit-Statistik mit Monatsvergleich, auch wenn Claude Code seine Protokolle längst gelöscht hat
- Wochenrückblick am Sonntagabend
- CSV-Export für Numbers oder Excel

### Mehrere Macs

- Auf Wunsch Abgleich aller Statistiken und des Limit-Verlaufs über iCloud Drive, Google Drive, Dropbox oder einen anderen gemeinsamen Ordner
- Es reicht, wenn ein Mac an ist: Die anderen füllen ihre Lücken im Verlauf
- Alle Statistiken zusammen oder für jeden Mac einzeln

### Und sonst

- Updates mit einem Klick oder ganz automatisch, mit Änderungsliste in der App
- Tastenkürzel, das das Fenster von überall öffnet (⌥⌘C, änderbar)
- 10 Sprachen: Deutsch, Englisch, Spanisch, Französisch, Italienisch, Portugiesisch (Brasilien), Niederländisch, Polnisch, Türkisch und Japanisch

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
python3 Tools/screenshots.py   # Screenshots mit Beispieldaten, braucht Pillow
```

## Datenschutz

Ohne den Abgleich bleiben alle Statistiken auf dem Mac. Aus den Claude-Code-Protokollen in `~/.claude/projects` wertet die App nur Tokenzahlen, Modell, Zeitpunkt, Projektordner sowie Kennung und Titel der Gespräche aus, nicht ihren Inhalt. Verlauf und Tagessummen liegen in `~/Library/Application Support/ClaudeNutzung`.

Der Abgleich ist standardmäßig aus. Eingeschaltet legt jeder Mac zwei Dateien im Ordner „Claude Nutzung“ in deinem iCloud Drive ab. Stattdessen kannst du jeden Ordner wählen, den ein anderes Programm abgleicht, etwa Google Drive oder Dropbox, oder ein Netzlaufwerk; auf jedem Mac denselben. Die App meldet sich dafür nirgends an. Darin stehen Computername, Zeitpunkte, Modelle, Projektnamen, Tokenzahlen, Gegenwert, Tagessummen, Kennungen von Antworten und Gesprächen und der Verlauf deiner Limits, aber weder Titel noch Inhalte der Gespräche. Beim Ausschalten wird die Datei dieses Macs wieder gelöscht. Ist der Ordner gerade nicht erreichbar, schreibt die App nichts hinein und zeigt den letzten Stand der anderen Macs.

Einmal am Tag fragt die App bei GitHub nach neuen Versionen und ihren Änderungen. Dabei werden keine Nutzungsdaten übertragen; abschalten lässt sich das unter „Optionen → Allgemein“. Installiert wird nur, wenn du auf „Jetzt installieren“ klickst oder dort „Updates automatisch installieren“ einschaltest. Bevor die App sich ersetzt, vergleicht sie den Download mit der Prüfsumme von GitHub.

Die Uhrzeit holt die App stündlich von Apples Zeitserver (`time.apple.com`), damit eine falsch gehende Mac-Uhr Verlauf, Prognosen und Reset-Zeiten nicht verfälscht. Ist er gesperrt, gilt die Zeit aus der Antwort von `www.apple.com`. Auch das lässt sich dort abschalten. Die Zeitzone kommt weiter vom Mac. Claude Code schreibt seine Protokolle mit der Mac-Uhr; ging sie falsch, während die App lief, stellt die App diese Zeitstempel in ihrer Statistik richtig.

## Grenzen

- Die verwendete Schnittstelle von Claude Code (`get_usage`) ist als experimentell gekennzeichnet und kann sich ändern.
- Tokenzahlen gibt es nur für Claude Code, nicht für Chats auf claude.ai.
- Der Gegenwert beruht auf den API-Listenpreisen vom Dezember 2026, ohne Zusatzkosten wie die Websuche.
- Die Herkunftsschätzung und die Anteile an einem Anstieg nutzen diese Preise als Gewichtung und sind nur Näherungswerte.
- Einzelne Gespräche sind für die letzten 30 Tage bekannt. Ihre Titel sind nur auf dem Mac zu sehen, auf dem sie entstanden sind.
- Solange ⌥⌘C aktiv ist, kopiert dieses Kürzel im Finder nicht mehr den Dateipfad. In den Optionen lässt es sich ändern oder ausschalten.

Dies ist kein offizielles Produkt von Anthropic.

## Lizenz

[MIT](LICENSE)
