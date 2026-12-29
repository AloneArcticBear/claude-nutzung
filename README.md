<!-- claude -->
# Claude Nutzung

**English** · [Deutsch](README.de.md)

A small macOS menu bar app that shows your Claude usage (“Nutzung” is German for usage). No session key needed: the app asks your installed Claude Code and never reads a key or token itself.

![Limits, projects, history, times of day and monthly comparison](docs/screenshots-en.png)

*Screenshots use made-up sample data.*

## Features

- Session and weekly limits with reset time and a forecast of whether they will last
- Menu bar: 9 icons, a percentage that changes color, countdown to the reset; shows the session, the week or whichever is higher
- Notifications at thresholds you choose, when your pace is too high, and when a limit is available again
- Weekly review on Sunday evening
- Statistics: history, tokens by day, model and project, activity by weekday and hour
- Long-term statistics with a monthly comparison, even after Claude Code has deleted its logs
- API value: roughly what the same usage would have cost through the API
- Estimate of how much usage comes from claude.ai and other devices
- CSV export for Numbers or Excel
- Optional syncing of all statistics and the limit history with your other Macs via iCloud Drive, Google Drive, Dropbox or any other shared folder, with a breakdown by Mac
- Updates with one click or fully automatic, with a list of changes in the app
- A keyboard shortcut that opens the window from anywhere (⌥⌘C, can be changed)
- Tells you when a new version is out
- Reminds you before unused weekly limit expires, recommends when it is worth using up, and offers tasks for Claude Code that you can edit
- 10 languages: English, German, Spanish, French, Italian, Portuguese (Brazil), Dutch, Polish, Turkish and Japanese

## Requirements

- macOS 14 or later
- [Claude Code](https://code.claude.com/docs/en/setup), signed in with a Claude subscription

## Install

1. Download `Claude-Nutzung.zip` from [Releases](https://github.com/AloneArcticBear/claude-nutzung/releases/latest) and unzip it.
2. Drag “Claude Nutzung” into your Applications folder and open it.
3. The app is not signed with an Apple developer account, so macOS blocks the first launch. Go to **System Settings → Privacy & Security** and click **Open Anyway**. If you would rather not do that, build the app yourself.

## Build it yourself

You only need the Xcode Command Line Tools (`xcode-select --install`), not Xcode itself.

```bash
./build.sh           # builds into build/
./build.sh install   # builds, installs to /Applications and starts the app
./build.sh release   # builds for Apple Silicon and Intel and creates a ZIP
./test.sh            # logic tests
```

## Privacy

Unless you turn on syncing, all statistics stay on your Mac. From the Claude Code logs in `~/.claude/projects`, the app only evaluates token counts, model, time and project folder, never the content of conversations. History and daily totals are stored in `~/Library/Application Support/ClaudeNutzung`.

Syncing is off by default. When turned on, each Mac writes two files to the “Claude Nutzung” folder in your iCloud Drive. Instead, you can choose any folder that another app syncs, such as Google Drive or Dropbox, or a network drive; choose the same one on every Mac. The app doesn’t sign in anywhere for this. It contains the computer name, timestamps, models, project names, token counts, API value, daily totals, response IDs and the history of your limits, but no conversation content. Turning syncing off deletes that Mac’s file again. If the folder can’t be reached, the app writes nothing to it and shows the other Macs’ last known data.

Once a day, the app asks GitHub for new versions and their release notes. No usage data is sent; you can turn this off under “Options → General”. Updates are only installed when you click “Install now” or turn on “Install updates automatically” there. Before replacing itself, the app checks the download against the checksum published by GitHub.

The app gets the time from Apple’s time server (`time.apple.com`) once an hour, so a wrong Mac clock doesn’t affect history, forecasts and reset times. If the server is blocked, it uses the time reported by `www.apple.com`. This can be turned off in the same place. The time zone still comes from your Mac. Claude Code timestamps its logs with the Mac clock; if that clock was wrong while the app was running, the app corrects those timestamps in its statistics.

## Limitations

- The Claude Code interface used here (`get_usage`) is marked as experimental and may change.
- Token counts are only available for Claude Code, not for chats on claude.ai.
- The API value is based on API list prices from December 2026 and leaves out extras such as web search.
- The estimate of where usage comes from uses these prices as weights and is only an approximation.
- While ⌥⌘C is active, it no longer copies the file path in Finder. You can change or turn off the shortcut in the options.

This is not an official Anthropic product.

## License

[MIT](LICENSE)
