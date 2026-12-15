# NotchDeck

NotchDeck is a free, open-source app that turns the notch on your MacBook into a place to work. Move the pointer up to the notch and a black panel slides out of it. It holds your music, calendar and a few other tools. Move away and it tucks back into the notch.

![Home: Now Playing and Calendar](docs/screenshots/expanded-home.png)

## Features

| | |
|---|---|
| **Now Playing** | Shows the track, artwork and progress bar, with play/pause, skip and seek controls. It works with any app that reports what it's playing: Apple Music, Spotify, YouTube in a browser, podcasts and so on. |
| **Calendar** | Today's and tomorrow's events, with what's happening now highlighted. |
| **File shelf** | Drag files onto the notch to park them, then drag them out again or AirDrop them. |
| **Clipboard history** | The last 25 things you copied, held in memory only. Anything a password manager marks as secret is skipped. |
| **Timer** | One-click countdowns. The remaining time shows beside the notch, and you get a notification when it ends. |
| **Battery** | Battery level in the panel header, plus a short charging animation when you plug in. |
| **Workflows** | Say what you want in a sentence, in any language your model knows: "When I copy text, translate it to English and show me". A language model on your Mac turns it into steps, you check them, and NotchDeck runs them. Needs the free [Ollama](https://ollama.com) app. |
| **Macros** | Record your keyboard and mouse once, then replay it with a click or a shortcut. Change the speed, repeat or loop it, and edit the steps in Macro Studio. Macros use the same JSON files as the Windows version. |
| **Volume & brightness HUD** | The volume and brightness keys show their level inside the notch instead of the big system pop-up. |
| **Live activities** | While the panel is closed, small indicators sit beside the notch: artwork and a waveform while music plays, a countdown while a timer runs, the current step while a workflow runs, a red **REC** while a macro is recording. |

| Closed, music playing | Volume HUD |
|---|---|
| ![](docs/screenshots/collapsed-music.png) | ![](docs/screenshots/collapsed-volume-hud.png) |

| Clipboard | Timer |
|---|---|
| ![](docs/screenshots/expanded-clipboard.png) | ![](docs/screenshots/expanded-timer.png) |

| Workflows | Checking a new workflow |
|---|---|
| ![](docs/screenshots/expanded-workflows.png) | ![](docs/screenshots/expanded-workflow-review.png) |

| Macros | Recording a macro |
|---|---|
| ![](docs/screenshots/expanded-macros.png) | ![](docs/screenshots/collapsed-recording.png) |

Macs without a notch, and external displays, get a small "virtual notch" at the top centre of the screen.

### Also on Windows

**NotchDeck for Windows** brings the same idea to PCs: a black island at the top centre of the screen that opens when you rest the pointer there, with Now Playing, Calendar, File shelf, Clipboard history, Timer and Battery. It has the same macro recorder, and macros can be shared between the two. See [windows/README.md](windows/README.md).

## Workflows

1. Install [Ollama](https://ollama.com/download) and a model, e.g. `ollama pull qwen3:8b`. NotchDeck uses the models you already have; choose one in Settings → Widgets.
2. Open the notch, go to the **Workflows** tab (the wand), write what should happen and when, and click **Create**.
3. Check the steps. **Turn on** starts it, **Edit…** opens Workflow Studio, **Back** throws it away.

| It can start when | It can do |
|---|---|
| you click Run, or press a shortcut | ask the AI about the copied text or the new file |
| it's a certain time, on the days you choose | show a notification or copy the result |
| you copy text | open an app or a web address |
| a file appears in a folder (e.g. only PDFs) | start the timer |
| a meeting is about to start | run an Apple Shortcut, or play a macro |

**Good to know**

- The text goes only to Ollama on your Mac. (If you pick one of Ollama's cloud models, Ollama sends it on.)
- The AI suggests steps when you create a workflow. Once it's on, it always does the steps you approved: what the AI answers is used as text, and can't decide what gets opened or run. There is no step that runs shell commands.
- Copied passwords are skipped if your password manager marks them as secret. Anything else you copy is read by workflows that start when you copy text.
- If the Mac was asleep, a scheduled workflow still runs up to 15 minutes late; after that it's skipped. Calendar workflows need the Calendar permission.
- The AI reads text, PDF, RTF and Word files, up to 12,000 characters. Workflow Studio says so when only the beginning was used.
- Files that appear in a watched folder while that same workflow is running a Shortcut or a macro don't start it again, so it can't go round in circles.
- Workflows are saved as JSON in `~/Library/Application Support/NotchDeck/Workflows`.

## Macros

1. Open the notch, go to the **Workflows** tab (the wand), switch to **Macros** and click **Record**, or press **⌃⌥R** (Control-Option-R) anywhere.
2. Do the task. A red **REC** and the elapsed time stay beside the notch while you record.
3. Press **⌃⌥R** again, or open the notch and click **Stop and save**.

The trip to the Stop button and the stop shortcut aren't recorded. Every key or button still held when you stop gets a matching release, so playback never leaves keys stuck.

- **Play** a macro from the list, or press **⌃⌥P** to replay the last one. **Esc** stops playback at any time.
- **Macro Studio** (menu bar icon → Macro Studio, or the pencil next to a macro):
  - rename a macro, set its speed (0.25×–4×), repeat count or loop, and give it its own shortcut (e.g. `Ctrl+Alt+1`);
  - change any step's delay, delete or reorder steps;
  - add steps by hand: **type text**, **press shortcut**, **wait**, **open an app, file or URL**. These don't depend on where windows are, so they're sturdier than recorded clicks.
- Macros are saved as JSON in `~/Library/Application Support/NotchDeck/Macros`. Import and export them in Macro Studio. The format is the one documented in [windows/docs/automation.md](windows/docs/automation.md). The Mac adds a `keyCode` field to key steps and `"platform": "macos"`, which Windows ignores.

**Good to know**

- Recording and playback need **Accessibility** permission (System Settings → Privacy & Security → Accessibility). NotchDeck asks the first time you record or play.
- Recorded clicks use screen positions. If windows move or your display layout changes, clicks land somewhere else. Prefer the typed-text and shortcut steps where you can.
- **Sharing with Windows:** typed text, waits and recorded key presses work on both. Shortcuts are taken literally: `Ctrl` is Control and `Win` is Command, so a Windows `Ctrl+S` becomes ⌃S on the Mac, not ⌘S. Change it in Macro Studio. Open steps understand common Windows names (`notepad.exe` opens TextEdit, `calc` opens Calculator). Recorded clicks from another computer will land in the wrong place.
- Recording only listens while you record (and for Esc while a macro plays). Nothing leaves your Mac.

## Requirements

- macOS 14 Sonoma or later, on **Apple silicon or Intel**. The download is a universal app that runs natively on both.
- You don't need Homebrew or any developer tools to use the app, only to build it from source.
- To build from source: Swift 6 (the Xcode **Command Line Tools** are enough; full Xcode is not needed) and, for Now Playing, `cmake`. Homebrew works on Intel Macs too (it installs to `/usr/local`).

## Install

1. Download the newest **NotchDeck-macOS-v….zip** (called NotchDeck-v….zip up to v0.2.1) from the [Releases page](https://github.com/AIvanov971/NotchDeck/releases/latest) and unzip it.
2. Move **NotchDeck.app** to your Applications folder.
3. This build isn't notarized by Apple, so macOS will block it the first time you open it. Open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.

From the first version with the updater on, NotchDeck checks for new versions once a day and installs them in place, keeping your permissions. Use **Check for Updates…** in the menu bar to look now, and **Settings → About** to turn automatic checks off or to get beta versions.

## Build and run

```bash
git clone --recursive https://github.com/AIvanov971/NotchDeck.git
cd NotchDeck
brew install cmake        # builds the Now Playing helper
make run                  # builds build/NotchDeck.app and opens it
```

If you cloned without `--recursive`, run `git submodule update --init` first.

`make app` builds a universal app (Apple silicon + Intel). For a faster Apple-silicon-only build, use `ARCHS=arm64 make app`.

Other targets: `make build` (just compile), `make test` (run the tests), `make app` (build the `.app`), `make previews` (re-render the screenshots in `docs/screenshots`), `make clean`.

To keep it, copy `build/NotchDeck.app` to `/Applications` and turn on **Launch at login** in Settings.

## Permissions

NotchDeck only asks for a permission when you use the feature that needs it:

| Permission | Used for |
|---|---|
| Calendars | Reading your events, also for workflows that start before a meeting. Nothing is changed or sent anywhere. |
| Accessibility | Catching the volume and brightness keys for the notch HUD, and recording and playing macros. You can turn either off in Settings → Widgets. |
| Automation (Music, Spotify) | Only used by the fallback music backend, when the system Now Playing helper can't run. |
| Notifications | The alert when a timer finishes, and workflows that show one. |
| Downloads, Desktop, Documents | Only if you turn on a workflow that watches one of these folders. |

Settings → Permissions shows what's granted and has buttons that open the right System Settings page.

**NotchDeck keeps asking for Accessibility even though it's switched on?** That switch is for an older version. Every new version (and every rebuild) has a new signature, so macOS no longer recognises the old permission. In System Settings → Privacy & Security → Accessibility (called *Device Control and Data Access* on macOS 27), select NotchDeck, remove it with **−**, then quit and reopen NotchDeck and allow it again. Releases from v0.2.1 on all carry the same signature, so this is needed only once when coming from v0.2.0 or earlier.

To see what macOS reports for a particular copy of the app, run it with `--diagnose-permissions`:

```bash
open -n /Applications/NotchDeck.app --args --diagnose-permissions ~/Desktop/notchdeck-permissions.txt
```

The file lists the app's signature and whether Accessibility is granted (`accessibilityTrusted=true`).

> **Building it yourself? Run `Scripts/setup-signing.sh` once.** Without it, builds are signed ad hoc: macOS then identifies the app only by the exact bytes of each build, so after every rebuild it forgets Accessibility and the other permissions. The script creates a local "NotchDeck Local Signing" certificate in its own keychain (it doesn't touch your login keychain or trust settings), and `make app` / `make run` pick it up automatically. Grant the permissions once more after setting it up; after that they survive rebuilds. `Scripts/setup-signing.sh --remove` undoes it. You can also sign with any identity of your own: `SIGN_IDENTITY="Your Cert Name" make app`.

## How it works

- **The notch window** is a borderless panel that sits above the menu bar on every Space ([NotchWindow.swift](Sources/NotchDeck/Notch/NotchWindow.swift)). The notch's position comes from `NSScreen.safeAreaInsets` and the auxiliary top-left/right areas. While the panel is closed, clicks pass straight through it, so the menu bar keeps working.
- **Opening and closing** is driven by global mouse-move monitors. When the pointer enters the notch area, the panel opens with a spring animation. After it has been outside the panel for a short delay (configurable), the panel closes. Dragging a file to the notch opens the File shelf.
- **Now Playing:** since macOS 15.4, Apple only lets its own apps use the private MediaRemote framework. NotchDeck bundles [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), which runs through the system's `/usr/bin/perl` (allowed to use the framework) and streams JSON updates. If its self-test fails, NotchDeck falls back to AppleScript for Apple Music and Spotify.
- **Volume and brightness** use a `CGEventTap` together with CoreAudio and the DisplayServices framework.
- **Macros** record with a `CGEventTap` and replay by posting `CGEvent`s from a background thread. Every posted event is tagged, so playback is never recorded again. Global shortcuts use Carbon's `RegisterEventHotKey`, which needs no extra permission.
- **Workflows** are plain data: one trigger and a list of steps ([WorkflowModels.swift](Sources/NotchDeck/Workflows/WorkflowModels.swift)). The model has to answer in a fixed JSON schema, and the result is checked before it can be turned on. Other model providers plug in through `AIModel` in [WorkflowAI.swift](Sources/NotchDeck/Workflows/WorkflowAI.swift).

## Project layout

```
Sources/NotchDeck/
  App/        entry point, settings model, preview renderer
  Notch/      window, hover logic, island shape and views
  Widgets/    Calendar, NowPlaying, Shelf, Clipboard, Timer, Battery, MediaKeys
  Macros/     models + JSON, recorder, player, shortcuts, Macros tab, Macro Studio
  Workflows/  models + rules, Ollama client, triggers, runner, Workflows tab, Workflow Studio
  Settings/   Settings window
Tests/        macro, workflow, settings and updater tests (swift test)
Scripts/      bundle.sh (builds the universal .app), set-version.sh, setup-signing.sh, make-icon.swift
docs/         ROADMAP.md, RELEASING.md (how releases are built and signed)
.github/      build.yml (every push), release.yml (version tags)
windows/      NotchDeck for Windows
Vendor/       mediaremote-adapter (git submodule)
```

## Roadmap

Where NotchDeck is heading (modules, auto-updates, multiple monitors, more calendars, new modules) is in [docs/ROADMAP.md](docs/ROADMAP.md).

## Contributing

Pull requests are welcome. Widget ideas, bug fixes and screenshots from other MacBook models are especially useful. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

NotchDeck is released under the [MIT License](LICENSE).
It bundles [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) by Jonas van den Berg, under the BSD 3-Clause License, and [Sparkle](https://sparkle-project.org) for updates, under the MIT License.
NotchDeck is not affiliated with Apple.
