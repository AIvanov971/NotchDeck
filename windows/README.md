# NotchDeck for Windows

The Windows version of [NotchDeck](../README.md). PCs don't have a notch, so NotchDeck puts a small black **island** at the top centre of your screen. Rest the pointer there and it opens with your music, calendar and tools. Move away and it tucks back into a slim handle. It also adds a **macro recorder**: record your keyboard and mouse once, then replay it with a click or a shortcut.

## Features

| | |
|---|---|
| **Now Playing** | Track, artwork, progress and play/pause/skip for anything that shows up in Windows' media controls: Spotify, browsers, the Media Player app and others. |
| **Calendar** | Today's and tomorrow's events from one or more iCal links (Google Calendar, Outlook.com and iCloud all provide one). Recurring events included. |
| **File shelf** | Drag files to the top of the screen to park them, then drag them out again wherever you need them. |
| **Clipboard history** | The last 25 pieces of text you copied, in memory only. Copies that password managers mark as private are skipped. |
| **Timer** | One-click countdowns. The time left shows on the closed island, and you get a notification when it ends. |
| **Battery** | Level in the header, plus a short charging indicator when you plug in. |
| **Macros** | Record keyboard and mouse, replay at any speed, repeat or loop, assign a global shortcut, edit steps in Macro Studio, and import/export as JSON. |
| **Live activities** | While closed, the island shows what's going on: music playing, a running timer, a recording in progress (always shown), a macro playing. |

The island is click-through while it's closed, so browser tabs and title bars under it keep working. It hides over full-screen games and videos, but not over maximised windows.

## Macros

1. Open the island, go to the **Macros** tab (the lightning bolt) and click **Record**, or press **Ctrl+Alt+R** anywhere.
2. Do the task. The island shows a red **REC** with the elapsed time.
3. Press **Ctrl+Alt+R** again, or open the island and click **Stop and save**.

The trip to the Stop button and the stop shortcut aren't recorded. Every key or button still held when you stop gets a matching release, so playback never leaves keys stuck.

- **Play** from the list, or press **Ctrl+Alt+P** to replay the last macro. **Esc** stops playback at any time.
- **Macro Studio** (tray icon → Macro Studio, or the edit button on a macro):
  - rename a macro, set its speed (0.25×–4×), repeat count or loop, and give it its own shortcut (e.g. `Ctrl+Alt+1`);
  - change any step's delay, delete or reorder steps;
  - add steps by hand: **type text**, **press shortcut**, **wait**, **open an app / file / URL**. These don't depend on where windows are, so they're sturdier than recorded clicks.
- Macros are saved as JSON in `%APPDATA%\NotchDeck\Macros`. Use Export/Import to share them. The format is documented in [docs/automation.md](docs/automation.md).

**Good to know**

- Recorded clicks use screen coordinates. If windows move or your display layout changes, clicks land somewhere else. Prefer the typed-text and shortcut steps where you can.
- Windows doesn't let a normal app send input to an app running **as administrator**. To automate one, run NotchDeck as administrator too.
- Recording uses standard Windows keyboard and mouse hooks. It only runs while you're recording (or, for Esc, while a macro plays), and nothing ever leaves your PC.

## AI automation (planned)

The macro engine is built so AI can drive it later. A provider will take a request like *"open Notepad and type today's date"* and produce a macro in the same JSON format, which the existing player runs. The interface (`IAutomationProvider`), the validated JSON schema and a prompt-ready description of the format are already in place. See [docs/automation.md](docs/automation.md).

## Requirements

- Windows 10 (version 2004 or later) or Windows 11, x64 or ARM64.
- The release downloads are self-contained: no .NET install needed.

## Install

Download `NotchDeck-Windows-v…-x64-Setup.exe` (or `-arm64-Setup.exe` for ARM PCs) from the [Releases page](https://github.com/AIvanov971/NotchDeck/releases) and run it. It installs for your user only (no administrator rights) into `%LocalAppData%\NotchDeck` and starts NotchDeck. The builds aren't code-signed yet, so SmartScreen may say "Windows protected your PC". Click **More info → Run anyway**. Turn on **Launch when I sign in** in Settings to keep it running.

Prefer not to install? `NotchDeck-Windows-v…-x64.zip` is a portable copy: unzip it anywhere and run `NotchDeck.exe`.

**Updates:** the installed copy and the portable copy (from v0.3.0 on) check GitHub once a day, download a new version in the background and install it the next time NotchDeck starts. **Restart to update** in the tray menu installs it right away. Settings → Updates turns automatic checks off or adds beta versions. Your settings and macros in `%APPDATA%\NotchDeck` are kept. Coming from v0.1.0 (a single `NotchDeck.exe`)? Quit it, run the Setup once, and delete the old exe; launch at sign-in moves to the installed copy by itself.

## Build from source

You need the [.NET 10 SDK](https://dotnet.microsoft.com/download). It builds on Windows, and also compiles (but doesn't run) on macOS and Linux.

```powershell
cd windows/NotchDeck
dotnet run                    # build and start
dotnet publish -c Release -r win-x64 --self-contained -p:PublishSingleFile=true
dotnet test ../NotchDeck.Tests   # settings + module tests (also run on macOS and Linux)
```

## Project layout

```
windows/NotchDeck/
  App.xaml(.cs)   startup, single instance, tray, windows
  Island/         the island window (hover, click-through, animation, drops) and its view model
  Widgets/        Now Playing, Calendar, Clipboard, Shelf, Timer, Battery (models + views)
  Macros/         recorder, player, library, service, Macros tab, Macro Studio
  Automation/     the AI seam: IAutomationProvider and the JSON workflow schema
  Interop/        Win32: low-level hooks, SendInput, hotkeys, message window
  Settings/       Settings window
  Core/           settings, logging, MVVM helpers, converters, tray icon, updates
  Themes/         island styles
windows/NotchDeck.Core/   no WPF: module catalog and host, settings store and migration
windows/NotchDeck.Tests/  xUnit tests for NotchDeck.Core
shared/modules.json       the module list both apps are checked against
```

## Troubleshooting

Settings → **Open log file** shows `%APPDATA%\NotchDeck\log.txt`. Settings live in `%APPDATA%\NotchDeck\settings.json`. If that file can't be read, NotchDeck starts with default settings and keeps the old file as `settings.corrupt-<date>.json`. Updating from v0.3.0 or earlier keeps a copy of your old settings as `settings.v1.json`. If a shortcut is already taken by another app, Settings says so in red.
