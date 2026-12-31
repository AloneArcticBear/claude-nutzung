<!-- claude -->
# Claude Nutzung

**English** · [Deutsch](README.de.md)

A small macOS menu bar app that shows your Claude usage (“Nutzung” is German for usage). No session key needed: the app asks your installed Claude Code and never reads a key or token itself.

**[Download the latest version](https://github.com/AloneArcticBear/claude-nutzung/releases/latest)** · macOS 14 or later · free and open source

![Limits, times of day, the cause of a rise and the most expensive conversations](docs/screenshots-en.png)

*Screenshots use made-up sample data.*

## Features

### Keep an eye on your limits

- Session and weekly limits with reset time and a forecast of whether they will last
- Menu bar: 9 icons, a percentage that changes color, countdown to the reset; shows the session, the week or whichever is higher
- Notifications at thresholds you choose, when your pace is too high, and when a limit is available again
- Reminds you before unused weekly limit expires, recommends when it is worth using up, and offers tasks for Claude Code that you can edit

### See where your limit goes

- **What used so much?** Click a rise in the history to see the conversation, project, model and Mac behind it
- **Most expensive conversations** in Claude Code, including their subagents
- Estimate of how much usage comes from claude.ai and other devices
- API value: roughly what the same usage would have cost through the API

### Statistics

![Tokens per day by Mac, monthly comparison and list of changes](docs/statistics-en.png)

- History over 6 hours to 30 days, tokens by day, model and project, activity by weekday and hour
- Long-term statistics with a monthly comparison, even after Claude Code has deleted its logs
- Weekly review on Sunday evening
- CSV export for Numbers or Excel

### Several Macs

- Optional syncing of all statistics and the limit history via iCloud Drive, Google Drive, Dropbox or any other shared folder
- Only one Mac needs to be on: the others fill the gaps in their history
- All statistics combined or for each Mac separately

### And more

- Updates with one click or fully automatic, with a list of changes in the app
- A keyboard shortcut that opens the window from anywhere (⌥⌘C, can be changed)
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
python3 Tools/screenshots.py   # screenshots with sample data, needs Pillow
```

## Privacy

Unless you turn on syncing, all statistics stay on your Mac. From the Claude Code logs in `~/.claude/projects`, the app only evaluates token counts, model, time, project folder, and the ID and title of conversations, never their content. History and daily totals are stored in `~/Library/Application Support/ClaudeNutzung`.

Syncing is off by default. When turned on, each Mac writes two files to the “Claude Nutzung” folder in your iCloud Drive. Instead, you can choose any folder that another app syncs, such as Google Drive or Dropbox, or a network drive; choose the same one on every Mac. The app doesn’t sign in anywhere for this. The files contain the computer name, timestamps, models, project names, token counts, API value, daily totals, IDs of responses and conversations, and the history of your limits, but neither titles nor content of conversations. Turning syncing off deletes that Mac’s file again. If the folder can’t be reached, the app writes nothing to it and shows the other Macs’ last known data.

Once a day, the app asks GitHub for new versions and their release notes. No usage data is sent; you can turn this off under “Options → General”. Updates are only installed when you click “Install now” or turn on “Install updates automatically” there. Before replacing itself, the app checks the download against the checksum published by GitHub.

The app gets the time from Apple’s time server (`time.apple.com`) once an hour, so a wrong Mac clock doesn’t affect history, forecasts and reset times. If the server is blocked, it uses the time reported by `www.apple.com`. This can be turned off in the same place. The time zone still comes from your Mac. Claude Code timestamps its logs with the Mac clock; if that clock was wrong while the app was running, the app corrects those timestamps in its statistics.

## Limitations

- The Claude Code interface used here (`get_usage`) is marked as experimental and may change.
- Token counts are only available for Claude Code, not for chats on claude.ai.
- The API value is based on API list prices from December 2026 and leaves out extras such as web search.
- The estimate of where usage comes from and the shares of a rise use these prices as weights and are only approximations.
- Individual conversations are known for the last 30 days. Their titles are only visible on the Mac they were created on.
- While ⌥⌘C is active, it no longer copies the file path in Finder. You can change or turn off the shortcut in the options.

This is not an official Anthropic product.

## License

[MIT](LICENSE)
