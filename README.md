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
| **Volume & brightness HUD** | The volume and brightness keys show their level inside the notch instead of the big system pop-up. |
| **Live activities** | While the panel is closed, small indicators sit beside the notch: artwork and a waveform while music plays, a countdown while a timer runs. |

| Closed, music playing | Volume HUD |
|---|---|
| ![](docs/screenshots/collapsed-music.png) | ![](docs/screenshots/collapsed-volume-hud.png) |

| Clipboard | Timer |
|---|---|
| ![](docs/screenshots/expanded-clipboard.png) | ![](docs/screenshots/expanded-timer.png) |

Macs without a notch, and external displays, get a small "virtual notch" at the top centre of the screen.

### Also on Windows

**NotchDeck for Windows** brings the same idea to PCs: a black island at the top centre of the screen that opens when you rest the pointer there, with Now Playing, Calendar, File shelf, Clipboard history, Timer and Battery. It also adds a **macro recorder** (record keyboard and mouse, replay with a shortcut, edit steps in Macro Studio), built so AI-driven workflows can be added later. See [windows/README.md](windows/README.md).

## Requirements

- macOS 14 Sonoma or later. Apple silicon or Intel.
- To build from source: Swift 6 (the Xcode **Command Line Tools** are enough; full Xcode is not needed) and, for Now Playing, `cmake`.

## Build and run

```bash
git clone --recursive https://github.com/AIvanov971/NotchDeck.git
cd NotchDeck
brew install cmake        # builds the Now Playing helper
make run                  # builds build/NotchDeck.app and opens it
```

If you cloned without `--recursive`, run `git submodule update --init` first.

Other targets: `make build` (just compile), `make app` (build the `.app`), `make previews` (re-render the screenshots in `docs/screenshots`), `make clean`.

To keep it, copy `build/NotchDeck.app` to `/Applications` and turn on **Launch at login** in Settings.

## Permissions

NotchDeck only asks for a permission when you use the feature that needs it:

| Permission | Used for |
|---|---|
| Calendars | Reading your events. Nothing is changed or sent anywhere. |
| Accessibility | Catching the volume and brightness keys for the notch HUD. You can turn the HUD off in Settings → Widgets. |
| Automation (Music, Spotify) | Only used by the fallback music backend, when the system Now Playing helper can't run. |
| Notifications | The alert when a timer finishes. |

Settings → Permissions shows what's granted and has buttons that open the right System Settings page.

> **Tip:** Builds are signed ad hoc by default. Because the signature changes on every rebuild, macOS may ask for Accessibility again after you rebuild. To avoid that, create a self-signed "Code Signing" certificate in Keychain Access and build with `SIGN_IDENTITY="Your Cert Name" make app`.

## How it works

- **The notch window** is a borderless panel that sits above the menu bar on every Space ([NotchWindow.swift](Sources/NotchDeck/Notch/NotchWindow.swift)). The notch's position comes from `NSScreen.safeAreaInsets` and the auxiliary top-left/right areas. While the panel is closed, clicks pass straight through it, so the menu bar keeps working.
- **Opening and closing** is driven by global mouse-move monitors. When the pointer enters the notch area, the panel opens with a spring animation. After it has been outside the panel for a short delay (configurable), the panel closes. Dragging a file to the notch opens the File shelf.
- **Now Playing:** since macOS 15.4, Apple only lets its own apps use the private MediaRemote framework. NotchDeck bundles [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), which runs through the system's `/usr/bin/perl` (allowed to use the framework) and streams JSON updates. If its self-test fails, NotchDeck falls back to AppleScript for Apple Music and Spotify.
- **Volume and brightness** use a `CGEventTap` together with CoreAudio and the DisplayServices framework.

## Project layout

```
Sources/NotchDeck/
  App/        entry point, settings model, preview renderer
  Notch/      window, hover logic, island shape and views
  Widgets/    Calendar, NowPlaying, Shelf, Clipboard, Timer, Battery, MediaKeys
  Settings/   Settings window
Scripts/      bundle.sh (builds the .app), make-icon.swift
Vendor/       mediaremote-adapter (git submodule)
```

## Contributing

Pull requests are welcome. Widget ideas, bug fixes and screenshots from other MacBook models are especially useful. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

NotchDeck is released under the [MIT License](LICENSE).
It bundles [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) by Jonas van den Berg, under the BSD 3-Clause License.
NotchDeck is not affiliated with Apple.
